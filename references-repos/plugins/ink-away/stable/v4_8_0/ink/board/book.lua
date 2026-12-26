--[[
What a book knows of its board (ink/board/view.lua): which one it is, pinning a
passage on it from the reader's menu of selected words, the pins beside the
passages that are there, and what a tap on one shows: its card, with what was
written on it and what it is tied to.

The board is the truth. The book keeps a short list of its passages
(board_marks, in its ink file), written when the board is saved, so turning a
page never reads the board; a book without one does nothing at all.

Mixed into Book (ink/reader/book.lua): these are its methods.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("ink/l10n")
-- (the board's own files are read when they are first needed, not with every book)

local Screen = Device.screen
local floor, max, abs = math.floor, math.max, math.abs

local function S(px) return Screen:scaleBySize(px) end

local BoardBook = {}

------------------------------------------------------------------------------
-- The book's board
------------------------------------------------------------------------------

-- The file of the book's board as last shown (nil before it has one).
function BoardBook:boardPath()
    if not (self._data or self.has_file) then return nil end
    local path = self:data().board
    local ok, Portable = pcall(require, "ink/sync/portable")
    local root = ok and Portable.root and Portable.root()
    if path and root then return Portable.resolve(path, root) end
    return path
end

-- The book's passages that are on its board: { { id, pos0, page, n }, ... } (n: how many
-- strings the card has). nil for a book without any.
function BoardBook:boardMarks()
    if not (self._data or self.has_file) then return nil end
    local m = self:data().board_marks
    return m and #m > 0 and m or nil
end

-- The passages of this book on a board, as boardMarks.
function BoardBook:marksOf(model, head)
    local md5 = self:bookSum()
    local ties = {}
    for _i, s in ipairs(model.strings) do
        ties[s.a], ties[s.b] = (ties[s.a] or 0) + 1, (ties[s.b] or 0) + 1
    end
    local out = {}
    for _i, it in ipairs(model.items) do
        local src = it.k == "quote" and it.src or nil
        if src and src.pos0 and (src.md5 or (head and head.md5)) == md5 then
            local p = src.pos0
            if type(p) == "table" then p = { page = p.page or src.page, x = p.x, y = p.y } end
            out[#out + 1] = { id = it.id, pos0 = p, dt = src.hl and src.hl.dt or nil, n = ties[it.id] }
        end
    end
    return out
end

-- Its board was saved at `path`: remember it, and its passages there.
function BoardBook:linkBoard(path, model, head)
    local data = self:data()
    if data.read_only then return end
    local marks = self:marksOf(model, head)
    local Project = require("ink/project")
    local text = Project.encode(marks)
    if data.board == path and text == (self._marks_text or Project.encode(data.board_marks or {})) then return end
    self._marks_text = text
    data.board, data.board_marks = path, #marks > 0 and marks or nil
    self._pins, self._pin_pages = nil, nil
    self:save()
    self:watchPins()
    if self.ui.dialog then UIManager:setDirty(self.ui.dialog, "ui") end
end

-- The reader painted its page: a book laid out again (the board beside it, another font)
-- counts its pages again, and the board's cards say the new ones.
function BoardBook:boardLayoutSeen()
    local view = self._board_view
    if not view or view.closing or self.ui.paging then return end
    local doc = self.ui.document
    local ok, hash = pcall(doc.getDocumentRenderingHash, doc, false)
    local key = tostring(ok and hash) .. "|" .. tostring(doc:getPageCount())
    if key == self._board_layout then return end
    self._board_layout = key
    local keep = self._keep_shown
    self._keep_shown = nil
    UIManager:nextTick(function()
        if view == self._board_view and not view.closing then view:labelsChanged() end
        -- (the passage just pinned stays on the page the book narrowed to)
        if keep and os.time() - keep.at < 10 then self:keepInView(keep.src) end
    end)
end

-- Is a passage on the page shown? If not, the book goes there.
function BoardBook:keepInView(src)
    local pos = self:passagePos(src)
    if type(pos) ~= "string" then return end
    local doc = self.ui.document
    local h = (self._reader_area and self._reader_area.h) or Screen:getHeight()
    local ok, y = pcall(doc.getScreenPositionFromXPointer, doc, pos)
    if ok and y and y >= 0 and y < h - S(40) then return end
    local Event = require("ui/event")
    self.ui:handleEvent(Event:new("GotoXPointer", pos, pos))
end

-- The book's checksum, as KOReader keeps it.
function BoardBook:bookSum()
    if self._sum == nil then
        local ok, v = pcall(function() return self.ui.doc_settings:readSetting("partial_md5_checksum") end)
        self._sum = ok and v or false
    end
    return self._sum or nil
end

-- Open the book's board: over the whole screen, or with `split` beside the book as it was
-- last laid out there. One that is open is shown as asked. Returns the view.
function BoardBook:openBoard(split, o)
    local view = self._board_view
    if view and not view.closing then
        if split and not view.split then view:setSplit(view:splitSide()) end
        return view
    end
    self._board_view = nil
    if self:data().read_only then
        require("ink/view").tellAnywhere(_("This book's ink was saved by a newer Ink Away. Update Ink Away to change it."))
        return
    end
    -- (one at a time beside the book)
    if self._notes_view then pcall(function() self._notes_view:closeCanvas() end) end
    local ok, BoardView = pcall(require, "ink/board/view")
    if not ok then logger.warn("Ink Away: the board is unavailable:", BoardView); return end
    view = BoardView:new{ book = self, open_path = o and o.path or nil }
    self._board_view = view
    if split then view:setSplit(view:splitSide()) end
    UIManager:show(view)
    UIManager:setDirty(view.split and "all" or view, "full")
    return view
end

------------------------------------------------------------------------------
-- Passages
------------------------------------------------------------------------------

-- The reader's highlight a passage belongs to (it keeps its place when the book's
-- text is edited for Make room), else the place it was pinned with.
function BoardBook:passagePos(src)
    if src.hl and src.hl.dt then
        local a = self:findHighlight(src.hl)
        if a and a.pos0 then return a.pos0 end
    end
    return src.pos0
end

-- The page a passage is on now, as the reader counts them.
function BoardBook:passagePage(src)
    local pos = self:passagePos(src)
    if not pos then return nil end
    if type(pos) == "table" then return pos.page or src.page end
    local ui = self.ui
    local pm = ui.pagemap
    if pm and pm.wantsPageLabels and pm:wantsPageLabels() then
        local ok, label = pcall(pm.getXPointerPageLabel, pm, pos, true)
        if ok and label and label ~= "" then return label end
    end
    local ok, page = pcall(ui.document.getPageFromXPointer, ui.document, pos)
    return ok and page or nil
end

-- What a card says about where its words are from.
function BoardBook:passageLabel(src)
    local page = self:passagePage(src)
    local parts = {}
    if page then parts[1] = string.format(_("page %s"), tostring(page)) end
    if src.chapter and src.chapter ~= "" then parts[#parts + 1] = src.chapter end
    return table.concat(parts, "  \u{00B7}  ")
end

-- One of KOReader's highlights as a passage: { text, src }.
function BoardBook:passageOf(anno)
    local key = self:highlightKey(anno)
    local pos0, pos1 = key.pos0, key.pos1
    if type(pos0) == "table" and type(pos1) == "table" and (pos1.y or 0) < (pos0.y or 0) then pos0, pos1 = pos1, pos0 end
    local src = { md5 = self:bookSum(), pos0 = pos0, pos1 = pos1, chapter = key.chapter,
        page = type(pos0) == "table" and (pos0.page or anno.page) or nil, hl = { dt = key.dt } }
    src.label = self:passageLabel(src)
    return { text = anno.text or "", src = src }
end

function BoardBook:hasHighlights()
    for _i, a in ipairs(self.ui.annotation and self.ui.annotation.annotations or {}) do
        if a.drawer and a.text and a.text:match("%S") then return true end
    end
    return false
end

-- Every highlight of the book that has words, in the book's order.
function BoardBook:passagesOfHighlights()
    local out = {}
    for _i, a in ipairs(self.ui.annotation and self.ui.annotation.annotations or {}) do
        if a.drawer and a.text and a.text:match("%S") then out[#out + 1] = self:passageOf(a) end
    end
    return out
end

-- Show a passage in the book.
function BoardBook:goToPassage(src)
    local pos = self:passagePos(src)
    if not pos then return false end
    local Event = require("ui/event")
    pcall(function() self.ui.link:addCurrentLocationToStack() end)   -- (the reader's Back returns)
    if type(pos) == "table" then
        self.ui:handleEvent(Event:new("GotoPage", pos.page or src.page))
    else
        self.ui:handleEvent(Event:new("GotoXPointer", pos, pos))
    end
    return true
end

-- A passage to show as soon as the book with checksum `md5` is open (asked for on a
-- board that is not over that book).
local waiting
function BoardBook.goWhenOpen(file, src)
    local ReaderUI = require("apps/reader/readerui")
    local ui = ReaderUI.instance
    local book = ui and ui.document and ui.document.file == file and require("ink/reader/book").by_ui[ui]
    if book then return book:goToPassage(src) end   -- (open already, under the library)
    waiting = { src = src, at = os.time() }
    ReaderUI:showReader(file)
end
function BoardBook:arrived()
    local w = waiting
    if not w then return end
    waiting = nil
    if os.time() - w.at > 120 or w.src.md5 ~= self:bookSum() then return end
    self:goToPassage(w.src)
end

-- Pin highlight `index` of the reader's list on the book's board. With the board
-- beside the book its card lands there in view; else it is added to the file, and the
-- reading goes on. The first one ever opens the board, to show what it is.
function BoardBook:pinHighlight(index)
    local anno = self.ui.annotation and self.ui.annotation.annotations[index]
    if not anno then return end
    if self:data().read_only then return self:openBoard() end
    local p = self:passageOf(anno)
    local view = self._board_view
    if view and not view.closing then
        -- (the selection menu that just closed lay partly over the board beside
        -- the book: it is drawn again whole, or its last row stays on screen)
        UIManager:nextTick(function()
            if not view.closing then UIManager:setDirty(view, "ui") end
        end)
        return view:addPassage(p)
    end
    local path = self:boardPath()
    local root = require("ink/view").libraryDir({ getSetting = function(_s, k, d)
        local v = G_reader_settings:readSetting(k)
        if v == nil then return d end
        return v
    end })
    path = require("ink/board/file").forBook(root, path, self:notesInfo())
    if not require("ink/storage").exists(path) then
        self._keep_shown = { src = p.src, at = os.time() }
        view = self:openBoard(true)
        return view and view:addPassage(p)
    end
    local text = self:pinInFile(path, p)
    local ok, Notification = pcall(require, "ui/widget/notification")
    if ok then UIManager:show(Notification:new{ text = text }) end
end

-- Add a passage to the board at `path` without opening it. Returns what to say.
function BoardBook:pinInFile(path, p)
    local Cards = require("ink/board/cards")
    local Model = require("ink/board/model")
    local Project = require("ink/project")
    local data, err = Project.load(path)
    if not (data and Project.isBoard(data)) then
        logger.warn("Ink Away board:", err)
        return _("Could not open the board.")
    end
    local m = Model.fromData(data)
    for _i, it in ipairs(m.items) do
        if it.src and it.src.hl and it.src.hl.dt == p.src.hl.dt then return _("It is on the board already.") end
    end
    if not (type(data.book) == "table" and data.book.md5 == p.src.md5) then   -- (as BoardView:ownSource)
        p.src.title, p.src.file = self:notesInfo().title, self.ui.document and self.ui.document.file
    end
    local it = Cards.quote(m.u, p.text, p.src)
    -- beside the passage pinned last, so a reading's passages gather
    local near
    for i = #m.items, 1, -1 do if Model.isCard(m.items[i]) then near = m.items[i]; break end end
    local cx, cy = 0, 0
    if near then cx, cy = near.x + near.w / 2, near.y + near.h + it.h / 2 + 22 * m.u end
    it.x, it.y = m:freePlace(it.w, it.h, cx, cy, 22 * m.u)
    m:apply{ add = { it } }
    local ok, werr = require("ink/storage").writeAtomic(path, m:serialize(data.w, data.h, { book = data.book, export = data.export }))
    if not ok then
        logger.warn("Ink Away board: could not save:", werr)
        return _("Could not save the board.")
    end
    self:linkBoard(path, m, type(data.book) == "table" and data.book or nil)
    local sok, Sync = pcall(require, "ink/sync/manager")   -- (cloud sync: a change is waiting to be sent)
    if sok then pcall(Sync.noteChanged) end
    return _("Added to the board.")
end

------------------------------------------------------------------------------
-- The reader's menu of selected words
------------------------------------------------------------------------------

local BUTTON = "05_inkaway_board"   -- (KOReader orders by name: after the handwritten note)

function BoardBook:installBoard()
    local h = self.ui and self.ui.highlight
    if h and type(h.addToHighlightDialog) == "function" and self.ui.annotation then
        local book = self
        h:addToHighlightDialog(BUTTON, function(this, index)
            return {
                text = _("Add to board"),
                enabled = index ~= nil or this.hold_pos ~= nil,
                callback = function()
                    if index then
                        if this.highlight_dialog then UIManager:close(this.highlight_dialog) end
                        this.highlight_dialog = nil
                        this:clear()
                        book:pinHighlight(index)
                    else   -- (a highlight in the reader's usual look, nothing asked)
                        local new_index = this:saveHighlight(true)
                        this:onClose()
                        if new_index then book:pinHighlight(new_index) end
                    end
                end,
            }
        end)
    end
end

------------------------------------------------------------------------------
-- The pins in the book
------------------------------------------------------------------------------

-- Are they shown? (With the book's ink hidden they are too.)
function BoardBook:pinsShown()
    return G_reader_settings:readSetting("inkaway_book_ink") ~= false
end

-- The pins of the pages shown: { { mark, x, y }, ... }, worked out once per page.
function BoardBook:shownPins()
    local marks = self:boardMarks()
    if not marks then return nil end
    local ok, pages = pcall(self.readerPages, self)
    if not (ok and pages and pages[1]) then return nil end
    local kok, key = pcall(self.readerLayoutKey, self)
    key = (kok and key or "") .. "|" .. table.concat(pages, ",")
    if self._pins and self._pins.key == key then return self._pins end
    local out = { key = key }
    local ui = self.ui
    local doc = self:readerDoc()
    local on = {}
    for _i, p in ipairs(pages) do on[p] = true end
    local area = self._reader_area or { w = Screen:getWidth(), h = Screen:getHeight() }
    local r = S(8)
    if doc.kind == "rolling" then
        -- which page each passage is on: once per layout
        local lok, hash = pcall(ui.document.getDocumentRenderingHash, ui.document, false)
        local lkey = tostring(lok and hash) .. "|" .. tostring(ui.document:getPageCount())
        if not self._pin_pages or self._pin_pages.key ~= lkey then
            self._pin_pages = { key = lkey }
            for i, m in ipairs(marks) do self._pin_pages[i] = doc:pageOf(self:passagePos({ pos0 = m.pos0, hl = { dt = m.dt } })) or 0 end
        end
        local two = ui.document.getVisiblePageCount and ui.document:getVisiblePageCount() == 2
        for i, m in ipairs(marks) do
            if on[self._pin_pages[i]] then
                local xp = self:passagePos({ pos0 = m.pos0, hl = { dt = m.dt } })
                local pok, y, x = pcall(ui.document.getScreenPositionFromXPointer, ui.document, xp)
                if pok and y and y >= -r and y < area.h then
                    local right = two and x and x < area.w / 2 and area.w / 2 or area.w
                    out[#out + 1] = { mark = m, x = floor(right - r - S(4)), y = floor(y + S(10)) }
                end
            end
        end
    else
        for _i, m in ipairs(marks) do
            local p = m.pos0
            if type(p) == "table" and on[p.page] then
                local tok, sx, sy = pcall(doc.toScreen, doc, p.page, p.x or 0, p.y or 0)
                if tok and sx and sy >= -r and sy < area.h then
                    out[#out + 1] = { mark = m, x = floor(area.w - r - S(4)), y = floor(sy + S(6)) }
                end
            end
        end
    end
    -- two passages on one line: side by side
    table.sort(out, function(a, b) return a.y < b.y end)
    for i = 2, #out do
        local a, b = out[i - 1], out[i]
        if abs(a.y - b.y) < 2 * r and a.x == b.x then b.y = a.y + 2 * r + S(3) end
    end
    self._pins = out
    return out
end

local function disc(bb, cx, cy, rad, color)
    for dy = -rad, rad do
        local hw = floor(math.sqrt(max(0, rad * rad - dy * dy)) + 0.5)
        if hw > 0 then bb:paintRect(cx - hw, cy + dy, 2 * hw, 1, color) end
    end
end

function BoardBook:paintPins(bb, x, y)
    if self._snapshotting or self.surface then return end
    self:watchPins()
    local pins = self:shownPins()
    if not pins or #pins == 0 then return end
    local colour = Screen.isColorEnabled and Screen:isColorEnabled()
    local r = S(7)
    for _i, p in ipairs(pins) do
        local cx, cy = x + p.x, y + p.y
        if p.mark.n then   -- tied: a piece of its string hangs from it
            bb:paintRect(cx - max(1, floor(S(1))), cy, max(2, S(2)), S(17), Blitbuffer.COLOR_BLACK)
        end
        disc(bb, cx, cy, r + max(1, floor(S(1))), Blitbuffer.COLOR_WHITE)
        disc(bb, cx, cy, r, Blitbuffer.COLOR_BLACK)
        if colour and bb.paintRectRGB32 then
            local red = Blitbuffer.ColorRGB32(206, 40, 48, 255)
            for dy = -r + 1, r - 1 do
                local hw = floor(math.sqrt(max(0, (r - 1) * (r - 1) - dy * dy)) + 0.5)
                if hw > 0 then bb:paintRectRGB32(cx - hw, cy + dy, 2 * hw, 1, red) end
            end
        end
        local d = max(1, floor(r * 0.3))
        bb:paintRect(cx - floor(r * 0.45), cy - floor(r * 0.45), d, d, Blitbuffer.COLOR_WHITE)
    end
end

-- The pin a tap at (x, y) is on.
function BoardBook:pinAt(x, y)
    local best, bd
    for _i, p in ipairs(self:shownPins() or {}) do
        local dx, dy = abs(x - p.x), abs(y - p.y)
        if dx <= S(20) and dy <= S(18) and (not bd or dx + dy < bd) then best, bd = p, dx + dy end
    end
    return best
end

-- Take the taps on the pins, from the first passage on.
function BoardBook:watchPins()
    local ui = self.ui
    if self._pins_watched or not (ui.registerTouchZones and Device:isTouchDevice()) or not self:boardMarks() then return end
    self._pins_watched = true
    ui:registerTouchZones({ {
        id = "inkaway_board_pin", ges = "tap",
        screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
        overrides = { "readerhighlight_tap_select_mode", "readerhighlight_tap", "tap_link", "tap_top_left_corner",
            "tap_top_right_corner", "tap_left_bottom_corner", "tap_right_bottom_corner", "readerfooter_tap",
            "readerconfigmenu_ext_tap", "readerconfigmenu_tap", "readermenu_ext_tap", "readermenu_tap",
            "tap_forward", "tap_backward" },
        handler = function(ges)
            local p = ges and ges.pos and self:pinsShown() and self:pinAt(ges.pos.x, ges.pos.y)
            if not p then return false end
            self:openPinned(p.mark.id)
            return true
        end } })
end

-- A pinned passage's card: in the board beside the book when that is open, else in a
-- small sheet over the page.
function BoardBook:openPinned(id)
    local view = self._board_view
    if view and not view.closing then
        local it = view.model:get(id)
        if it then view:showItem(it, true); return end
    end
    local path = self:boardPath()
    local Project = require("ink/project")
    local data = path and Project.load(path)
    local model = data and Project.isBoard(data) and require("ink/board/model").fromData(data)
    if not (model and model:get(id)) then
        -- the board was changed or deleted elsewhere: its passages as they are now
        if model then self:linkBoard(path, model, data.book)
        else
            self:data().board_marks, self._pins, self._marks_text = nil, nil, nil
            self:save()
            UIManager:setDirty(self.ui.dialog or "all", "ui")
        end
        require("ink/view").tellAnywhere(_("This passage is not on the board any more."))
        return
    end
    require("ink/board/peek").open(self, model, id, data.book)
end

return BoardBook
