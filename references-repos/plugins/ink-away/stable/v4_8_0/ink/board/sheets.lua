--[[
What a board offers: the small menu beside a card, a string's, what can be added,
the settings, and the book's highlights to pick from. Built from the same sheets
and buttons as the rest of Ink Away.
Part of BoardView (see ink/board/view.lua).
]]

local Device = require("device")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("ink/l10n")
local BoardExport = require("ink/board/export")
local BoardFile = require("ink/board/file")
local Cards = require("ink/board/cards")
local Clips = require("ink/clips")
local IconMenu = require("ink/ui/iconmenu")
local InkGeom = require("ink/geom")
local Model = require("ink/board/model")
local Paint = require("ink/paint")
local Rope = require("ink/board/rope")
local Split = require("ink/reader/split")
local Stickers = require("ink/stickers")
local Storage = require("ink/storage")

local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local function S(px) return Screen:scaleBySize(px) end
local function vspan(px) return VerticalSpan:new{ width = S(px) } end

local BoardView = {}

local NOTE_COLOUR = "inkaway_board_note_colour"
local NOTES = Stickers.COLOURS.pastel
-- strings' colours on a colour screen (the first: what a string is without one)
local STRINGS = { { 200, 38, 48 }, { 40, 96, 190 }, { 34, 130, 70 }, { 226, 130, 20 }, { 122, 62, 168 }, { 40, 40, 40 } }

local function sameRGB(a, b) return a and b and a[1] == b[1] and a[2] == b[2] and a[3] == b[3] or false end

local function row(list, gap)
    local hg = HorizontalGroup:new{ align = "center" }
    for i, w in ipairs(list) do
        if i > 1 then table.insert(hg, HorizontalSpan:new{ width = gap }) end
        table.insert(hg, w)
    end
    return hg
end

-- The colour of the next note: the one last picked.
function BoardView:noteColour()
    local c = self:getSetting(NOTE_COLOUR)
    for _i, rgb in ipairs(NOTES) do if sameRGB(rgb, c) then return rgb end end
    return NOTES[1]
end

-- The notes' colours as a row of swatches; on a grey screen those that look alike there
-- are left out.
function BoardView:noteSwatches(current, w, gap, on_pick)
    local list = NOTES
    if not self:colorScreen() then
        list = {}
        local seen = {}
        for _i, c in ipairs(NOTES) do
            local g = floor(Paint.lum(c) / 14)
            if not seen[g] then seen[g] = true; list[#list + 1] = c end
        end
    end
    local tw = min(S(56), floor((w - (#list - 1) * gap) / #list))
    local tiles = {}
    for i, rgb in ipairs(list) do
        tiles[i] = self:swatchTile(rgb, sameRGB(rgb, current), tw, function() on_pick(rgb) end, nil, S(38))
    end
    return row(tiles, gap)
end

------------------------------------------------------------------------------
-- A menu beside something on the board
------------------------------------------------------------------------------

-- `box()`: the window px box to sit beside; build(menu, w, gap) its content;
-- on_close(pos): closed with a tap at pos (nil: Back).
function BoardView:floatMenu(box, build, on_close)
    self:closeItemMenu(true)
    local gap = S(8)
    local content_w = floor(min(min(Screen:getWidth(), Screen:getHeight()) * 0.62, self._panel.w - S(56)))
    local v = self.view
    local menu
    menu = IconMenu:new{
        build = function(m) return build(m, content_w, gap) end,
        flash = false,
        on_uncover = function() self:uncovered() end,
        anchor = function()
            local r = box()
            if not r then return nil end
            -- (what shows of it: a card can be larger than the window)
            local x0, y0 = max(0, r.x0), max(0, r.y0)
            local x1, y1 = min(v.area_w, r.x1), min(v.area_h, r.y1)
            return { x = v.area_x + x0, y = v.area_y + y0, w = max(1, x1 - x0), h = max(1, y1 - y0), gap = S(18), top = S(4) }
        end,
        on_close = function()
            if self._item_menu ~= menu then return end
            self._item_menu = nil
            self:setSelectionActive(false)
            self._bt = nil   -- (the touch was this tap's)
            if on_close then on_close(menu.tap_pos) end
        end,
    }
    self._item_menu = menu
    self:setSelectionActive(true)   -- the card can be dragged with its menu open
    UIManager:show(menu)
    return true
end

-- Close it; what is selected stays with `keep`.
function BoardView:closeItemMenu(keep)
    local m = self._item_menu
    self._item_menu = nil
    if m then
        m.on_close = nil
        self:setSelectionActive(false)
        pcall(function() UIManager:close(m) end)
    end
    if not keep and m then self:dropSelected() end
end

-- After a tap away from a menu: on the board it does what a tap there does.
function BoardView:tapAfterMenu(pos)
    if not (pos and self:inArea(pos.x, pos.y)) then self:dropSelected(); return end
    local hit = self:itemAt(pos.x, pos.y)
    if hit and self.sel and self.sel.ids[hit.id] then return end   -- (its menu closes, it stays selected)
    self:dropSelected()
    if hit and self:boardHand() ~= nil then
        UIManager:nextTick(function()
            if not self.closing and not self._item_menu then self:boardTap(pos) end
        end)
    end
end

------------------------------------------------------------------------------
-- A card's menu, or that of several
------------------------------------------------------------------------------

function BoardView:openItemMenu()
    if not self.sel then return end
    return self:floatMenu(function() return self:selectedBox() end, function(_m, w, gap)
        return self:itemMenuContent(w, gap)
    end, function(pos) self:tapAfterMenu(pos) end)
end

function BoardView:itemMenuContent(w, gap)
    local m = self.model
    local ids = self.sel and self.sel.ids or {}
    local one = self:selectedOne()
    local third = floor((w - 2 * gap) / 3)
    local half = floor((w - gap) / 2)
    local g = VerticalGroup:new{ align = "left" }
    local function add(x)
        if #g > 0 then table.insert(g, VerticalSpan:new{ width = gap }) end
        table.insert(g, x)
    end
    local function act(label, bw, fn, dark, icon) return self:actionButton(label, bw, fn, dark, "small", icon) end
    local function closing(fn) return function() self:closeItemMenu(true); fn() end end
    local notes = {}
    for id in pairs(ids) do
        local it = m:get(id)
        if it and it.k == "note" then notes[#notes + 1] = it end
    end
    if one and one.k == "quote" and one.src then
        add(act(self:passageLabel(one), w, closing(function() self:goToPassage(one) end), true, "open"))
    end
    if one then
        local near = m:neighbours(one.id)
        if #near > 0 then
            add(act(#near == 1 and _("Follow the string") or string.format(_("Follow the string (%d)"), #near), w,
                closing(function() self:followString(one, near) end), false, "string"))
        end
        local words = { quote = _("Edit words"), title = _("Edit words"), note = one.t and _("Edit words") or _("Type on it") }
        local list = {}
        if words[one.k] then list[1] = act(words[one.k], half, closing(function() self:editWords(one) end), false, "text") end
        if Model.isCard(one) and m:count() > 1 then
            list[#list + 1] = act(_("Tie to\u{2026}"), half, closing(function() self:startTie(one) end), false, "string")
        end
        if #list == 1 then list[1] = nil end
        if #list == 0 then
            if words[one.k] then
                add(act(words[one.k], w, closing(function() self:editWords(one) end), false, "text"))
            elseif Model.isCard(one) and m:count() > 1 then
                add(act(_("Tie to\u{2026}"), w, closing(function() self:startTie(one) end), false, "string"))
            end
        else
            add(row(list, gap))
        end
    end
    if #notes > 0 then
        add(self:noteSwatches(#notes == 1 and notes[1].c or nil, w, S(6), function(rgb) self:paintNotes(notes, rgb) end))
    end
    if one and (one.k == "quote" or one.k == "note") and type(one.t) == "string" and one.t:match("%S") then
        add(act(_("Flashcard"), w, closing(function() self:cardFromItem(one) end), false, "cards"))
    end
    if not one then
        add(act(_("Tidy up"), w, closing(function() self:tidyUp() end), false, "grid"))
    end
    add(row({ act(_("Duplicate"), third, function() self:duplicateSelected() end),
        act(_("To front"), third, function() self:change{ front = ids } end),
        act(_("To back"), third, function() self:change{ back = ids } end) }, gap))
    add(row({ act("\u{2715} " .. _("Delete"), half, function() self:deleteSelected() end),
        act(_("Done"), half, function() self:closeItemMenu() end, true) }, gap))
    return g
end

-- A flashcard of a card's words: a passage keeps its place in the book, a note
-- the board it is on.
function BoardView:cardFromItem(it)
    local src
    if it.k == "quote" and type(it.src) == "table" then
        src = {}
        for k, v in pairs(it.src) do src[k] = v end
        src.kind = "book"
        if self:ofThisBook(it.src) then
            local info = self.book:notesInfo()
            src.title = src.title or info.title
            src.file = src.file or (self.book.ui.document and self.book.ui.document.file)
        elseif not src.file and self.board_book then
            src.file = self.board_book.file
        end
        if not src.label and self.book and self:ofThisBook(it.src) then
            pcall(function() src.label = self.book:passageLabel(src) end)
        end
    elseif self.doc_path then
        src = { kind = "board", path = self.doc_path, name = Storage.stem(self.doc_path) }
    end
    local plugin = self.book and self.book.plugin
    require("ink/reader/cardsbook").choose(self, {
        text = it.t, src = src, label = it.k == "quote" and src and src.title or nil,
        add = function(path, spec, show)
            -- (the deck open in a canvas under the board is changed there, or it would save over the card)
            for _i, w in ipairs(self:inkAwayUnder()) do
                if w.doc_path == path and w.notebook then
                    local index = w:cardsAddTo(path, spec)
                    w:cardsDone()
                    return index
                end
            end
            return require("ink/cards/store").addCard(path, spec, show)
        end,
        open = plugin and function(path) plugin:openCanvas(nil, path) end,
    })
end

-- "Go to page 52", or to another book.
function BoardView:passageLabel(it)
    local src = it.src
    if self:ofThisBook(src) then
        local page = self.book:passagePage(src) or src.page
        if page then return string.format(_("Go to page %s"), tostring(page)) end
        return _("Go there in the book")
    end
    return src.title and string.format(_("Open \u{201C}%s\u{201D}"), src.title) or _("Open the book")
end

function BoardView:ofThisBook(src)
    local md5 = self.board_book and self.board_book.md5
    return self.book ~= nil and src ~= nil and (src.md5 or md5) == self.book:notesInfo().md5
end

function BoardView:paintNotes(notes, rgb)
    self:setSetting(NOTE_COLOUR, { rgb[1], rgb[2], rgb[3] })
    local set = {}
    for _i, n in ipairs(notes) do
        local now = self.model:get(n.id)
        if now then set[#set + 1] = Model.with(now, { c = { rgb[1], rgb[2], rgb[3] } }) end
    end
    self:change{ set = set }
    if self._item_menu then self._item_menu:rebuild() end
end

function BoardView:duplicateSelected()
    local d = 22 * self.model.u
    local c, new_id = self.model:duplicate(self.sel.ids, d, d)
    local ids = {}
    for _old, id in pairs(new_id) do ids[id] = true end
    self:closeItemMenu(true)
    self:change(c)
    self:selectItems(ids)
    self:openItemMenu()
end

function BoardView:deleteSelected()
    local ids = {}
    for id in pairs(self.sel and self.sel.ids or {}) do ids[#ids + 1] = id end
    self:closeItemMenu()
    if #ids > 0 then self:change{ del = ids } end
end

-- Tie this card to the next one tapped.
function BoardView:startTie(it)
    self:dropSelected()
    self._tie_from = it.id
    self:overlayDirty(self:tieFromBox())
    self:showNotice(_("Tap the card to tie it to."), 2)
end

-- Go along a card's string to the card at its other end.
function BoardView:followString(it, near)
    local function go(card)
        self:showItem(card, true)
        self:openItemMenu()
    end
    if #near == 1 then return go(near[1].card) end
    local items = {}
    for _i, n in ipairs(near) do
        local name = self:cardName(n.card)
        if n.string.t and n.string.t ~= "" then name = n.string.t .. ": " .. name end
        items[#items + 1] = { label = name, cb = function() go(n.card) end }
    end
    self:chooseFromList{ title = _("Tied to"), note = self:cardName(it), items = items }
end

-- A few words to know a card by in a list.
function BoardView:cardName(it)
    local t = it.t and it.t:gsub("%s+", " ") or nil
    if t and t ~= "" then return t end
    if it.k == "image" then return _("Picture") end
    if it.k == "note" then return _("Handwritten note") end
    return _("Card")
end

function BoardView:editWords(it)
    local titles = { quote = _("Passage"), note = _("Note"), title = _("Title") }
    self:promptText{ title = titles[it.k], input = it.t or "", ok_text = _("Save"), lines = it.k == "title" and 2 or 5,
        on_ok = function(text)
            local now = self.model:get(it.id)
            if not now then return end
            text = Cards.clean(text)
            if text == (now.t or "") then return end
            if text == "" and it.k ~= "note" then return end   -- (a card without words is nothing: Delete is for that)
            local c = Model.with(now, { t = text ~= "" and text or false, h = now.h })
            if it.k == "note" and now.t then c.h = min(now.h, Cards.NOTE_H * self.model.u * (now.s or 1)) end
            Cards.relay(c, self.model.u)
            self:change{ set = { c } }
        end }
end

-- The selected cards in tidy columns where they are, in reading order.
function BoardView:tidyUp()
    local m, list = self.model, {}
    for id in pairs(self.sel and self.sel.ids or {}) do
        local it = m:get(id)
        if Model.isCard(it) then list[#list + 1] = it end
    end
    if #list < 2 then return end
    local x0, y0, x1, area = math.huge, math.huge, -math.huge, 0
    local tallest = 0
    for _i, it in ipairs(list) do
        x0, y0, x1 = min(x0, it.x), min(y0, it.y), max(x1, it.x + it.w)
        area = area + it.w * it.h
        tallest = max(tallest, it.h)
    end
    -- (read as rows of about a card's height)
    local band = tallest * 0.5
    table.sort(list, function(a, b)
        local ra, rb = floor((a.y - y0) / band), floor((b.y - y0) / band)
        if ra ~= rb then return ra < rb end
        if a.x ~= b.x then return a.x < b.x end
        return a.id < b.id
    end)
    local sizes, cw = {}, 0
    for i, it in ipairs(list) do sizes[i] = { it.w, it.h }; cw = max(cw, it.w) end
    local gap = 26 * m.u
    local cols = max(1, min(#list, floor(math.sqrt(area * 1.25) / (cw + gap) + 0.5)))
    local places = Model.columns(sizes, x0, y0, cols, gap)
    local set = {}
    for i, it in ipairs(list) do
        if it.x ~= places[i][1] or it.y ~= places[i][2] then
            set[#set + 1] = Model.with(it, { x = places[i][1], y = places[i][2] })
        end
    end
    if #set > 0 then self:change{ set = set } end
    self:overlayDirty(self:selectedBox())
    self:openItemMenu()
end

------------------------------------------------------------------------------
-- A string
------------------------------------------------------------------------------

function BoardView:openStringMenu(s, sx, sy)
    self:dropSelected()
    local v = self.view
    local p = S(14)
    local function box()
        local x, y = sx - v.area_x, sy - v.area_y
        return { x0 = x - p, y0 = y - p, x1 = x + p, y1 = y + p }
    end
    return self:floatMenu(box, function(_m, w, gap)
        local now
        for _i, x in ipairs(self.model.strings) do if x.id == s.id then now = x end end
        now = now or s
        local half = floor((w - gap) / 2)
        local g = VerticalGroup:new{ align = "left" }
        if self:colorScreen() then
            local tw = floor((w - (#STRINGS - 1) * S(6)) / #STRINGS)
            local tiles = {}
            for i, rgb in ipairs(STRINGS) do
                tiles[i] = self:swatchTile(rgb, sameRGB(rgb, now.c or STRINGS[1]), tw, function()
                    local c = Model.with(now, { c = i > 1 and { rgb[1], rgb[2], rgb[3] } or false })
                    self:change{ retie = { c } }
                    if self._item_menu then self._item_menu:rebuild() end
                end, nil, S(38))
            end
            table.insert(g, row(tiles, S(6)))
            table.insert(g, VerticalSpan:new{ width = gap })
        end
        table.insert(g, row({
            self:actionButton(now.t and _("Change the word") or _("Write a word on it"), w - half, function()
                self:closeItemMenu(true); self:editStringWord(now)
            end, false, "small", "text"),
            self:actionButton(_("Cut it"), w - (w - half) - gap, function()
                self:closeItemMenu(true); self:change{ cut = { s.id } }
            end, false, "small", "crop") }, gap))
        return g
    end, function(pos) self:tapAfterMenu(pos) end)
end

function BoardView:editStringWord(s)
    self:promptText{ title = _("A word on the string"), input = s.t or "", hint = _("brother of, owes money to, leads to\u{2026}"),
        ok_text = _("Save"), on_ok = function(text)
            text = (text or ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
            if text == (s.t or "") then return end
            self:change{ retie = { Model.with(s, { t = text ~= "" and text or false }) } }
        end }
end

-- A second tap on the String tool: how it works.
function BoardView:openStringSheet()
    local content_w = self:sheetWidth()
    self:showSheet("_string_sheet", function()
        local g = VerticalGroup:new{ align = "left",
            self:sheetTitle(_("String"), content_w, _("Close"), function() self:closeSheet("_string_sheet") end) }
        for _i, t in ipairs({
            _("Draw from one card to another, or tap one and then the other, to tie them."),
            _("Let go over the empty board and a new note hangs there."),
            _("Tap a string to write a word on it or to cut it. The eraser cuts it too."),
        }) do
            table.insert(g, vspan(10))
            table.insert(g, self:sheetHint(t, content_w, 16))
        end
        return g
    end)
end

------------------------------------------------------------------------------
-- Adding things
------------------------------------------------------------------------------

-- What can be added; `at`: where it was asked for (a hold on the board), else the
-- free place nearest the middle of the view.
function BoardView:openAddSheet(at)
    self:closeItemMenu()
    self:untie()
    local field = "_add_sheet"
    local content_w, gap = self:sheetWidth()
    local function close() self:closeSheet(field) end
    local function pick(fn) return function() close(); fn() end end
    local half = floor((content_w - gap) / 2)
    self:showSheet(field, function()
        local g = VerticalGroup:new{ align = "left",
            self:sheetTitle(_("Add to the board"), content_w, _("Close"), close), vspan(12) }
        local function act(label, icon, fn, dark) return self:actionButton(label, half, pick(fn), dark, nil, icon) end
        table.insert(g, row({ act(_("Sticky note"), "sticker", function() self:addNote(at) end, true),
            act(_("Typed note"), "text", function() self:addTyped(at) end) }, gap))
        table.insert(g, VerticalSpan:new{ width = gap })
        table.insert(g, row({ act(_("Title"), "rename", function() self:addTitle(at) end),
            act(_("Picture"), "image", function() self._add_at = at; self:chooseImage() end) }, gap))
        table.insert(g, VerticalSpan:new{ width = gap })
        table.insert(g, self:actionButton(_("Stickers"), content_w,
            pick(function() self._add_at = at; self:openStickers() end), false, nil, "sticker"))
        table.insert(g, vspan(12))
        table.insert(g, self:noteSwatches(self:noteColour(), content_w, gap, function(rgb)
            self:setSetting(NOTE_COLOUR, { rgb[1], rgb[2], rgb[3] })
            self:rebuildSheet(field)
        end))
        if self.book and self.book:hasHighlights() then
            table.insert(g, vspan(12))
            table.insert(g, self:actionButton(_("The book's highlights\u{2026}"), content_w,
                pick(function() self:openHighlights() end), false, nil, "highlighter"))
        end
        if self.book and self.model:count() == 0 then
            table.insert(g, vspan(8))
            table.insert(g, self:sheetHint(_("To pin a passage, select it in the book and choose Add to board."), content_w, 14))
        end
        return g
    end)
end

-- Put a new card on the board: at `at`, else in free room near the middle of what is
-- looked at. Returns it as it is there.
function BoardView:place(it, at, tie_to)
    local m, u = self.model, self.model.u
    if at then
        it.x, it.y = floor(at.x - it.w / 2), floor(at.y - Rope.PIN_Y * u)
    else
        local x0, y0, x1, y1 = self:shownPart()
        local p = 14 * u
        it.x, it.y = m:freePlace(it.w, it.h, self.cam.x, self.cam.y, 22 * u, { x0 = x0 + p, y0 = y0 + p, x1 = x1 - p, y1 = y1 - p })
    end
    it.id = m:newId()
    self:change{ add = { it }, tie = tie_to and { { a = tie_to, b = it.id } } or nil }
    return it
end

function BoardView:addNote(at)
    local it = self:place(Cards.note(self.model.u, self:noteColour()), at)
    self:showItem(it)
    -- a pen writes on it at once; with a finger only, the pen is what comes next
    if not self.palm_reject then self:setTool("pen") end
end

function BoardView:addTyped(at)
    self:promptText{ title = _("Note"), ok_text = _("Add"), lines = 5, on_ok = function(text)
        text = Cards.clean(text)
        if text == "" then return end
        self:showItem(self:place(Cards.note(self.model.u, self:noteColour(), text, nil, 60 * self.model.u), at), true)
    end }
end

function BoardView:addTitle(at)
    self:promptText{ title = _("Title"), ok_text = _("Add"), lines = 2, on_ok = function(text)
        text = Cards.clean(text)
        if text == "" then return end
        self:showItem(self:place(Cards.title(self.model.u, text), at), true)
    end }
end

-- One of the reader's own stickers: kept as the page keeps it (see
-- ink/view/stickers.lua), then put on as a sticker, not a framed picture.
function BoardView:placeUserSticker(path)
    self._add_stk = true
    require("ink/view").placeUserSticker(self, path)
    self._add_stk = nil
end

-- (what the picture sheets call with the picture chosen, and the sticker sheet
-- with one of Mine)
function BoardView:insertImage(path)
    local at, stk = self._add_at, self._add_stk
    self._add_at, self._add_stk = nil, nil
    path = Clips.keep(path)
    local bb = self:decodeCapped(path)
    if not bb then
        self:tell(_("Could not open that image."))
        return
    end
    local w, h = bb:getWidth(), bb:getHeight()
    bb:free()
    local u = self.model.u
    local it = self:place(stk and Cards.image(u, path, w, h, Cards.NOTE_W * u, Cards.NOTE_W * u, true)
        or Cards.image(u, path, w, h), at)
    self:showItem(it, true)
    self:openItemMenu()
end

-- A built-in sticker from the sticker sheet (`s`, in `body` colour): its shapes as
-- loose ink, about a sticky note's width, where the board was held or in free
-- room, selected with its menu open, to move, size or recolour like any ink. (The
-- reader's own stickers are pictures, and come through insertImage.)
function BoardView:placeSticker(s, body)
    local m, u = self.model, self.model.u
    local w = Cards.NOTE_W * u
    if s.h > s.w then w = w * s.w / s.h end   -- (a tall one no taller than wide)
    local ops, h = Stickers.build(s.id, body, 0, 0, w)
    if not ops then return end
    local at = self._add_at
    self._add_at = nil
    local x, y
    if at then
        x, y = floor(at.x - w / 2), floor(at.y - h / 2)
    else
        local x0, y0, x1, y1 = self:shownPart()
        local p = 14 * u
        x, y = m:freePlace(w, h, self.cam.x, self.cam.y, 22 * u, { x0 = x0 + p, y0 = y0 + p, x1 = x1 - p, y1 = y1 - p })
    end
    local it = { k = "ink", x = x, y = y, ops = ops, id = m:newId() }
    self:change{ add = { it } }
    self:setSetting("inkaway_sticker_last", s.id)
    self:showItem(it, true)
    self:openItemMenu()
end

-- Its source as this board keeps it: a passage of another book than the board's own
-- says which one.
function BoardView:ownSource(src)
    local b = self.board_book
    local now = self:bookHead()
    if now and not (b and b.md5 == src.md5) then src.title, src.file = now.title, now.file end
    return src
end

-- A passage of the book: { text, src }. Returns its card; one that is there already is
-- only shown.
function BoardView:addPassage(p)
    self:flushPending()
    self:cancelBoardTouch()
    for _i, it in ipairs(self.model.items) do
        if it.src and it.src.hl and it.src.hl.dt == p.src.hl.dt then
            self:showItem(it, true)
            return it
        end
    end
    self:ownSource(p.src)
    local it = self:place(Cards.quote(self.model.u, p.text, p.src))
    self:showItem(it, true)
    return it
end

-- Several at once, in tidy columns clear of what is there.
function BoardView:addPassages(list)
    local m, u = self.model, self.model.u
    if #list == 1 then return self:addPassage(list[1]) end
    local cards, sizes = {}, {}
    for i, p in ipairs(list) do
        cards[i] = Cards.quote(u, p.text, self:ownSource(p.src))
        sizes[i] = { cards[i].w, cards[i].h }
    end
    local gap = 26 * u
    local cols = max(2, min(5, floor(math.sqrt(#list) + 0.5)))
    local _places, w, h = Model.columns(sizes, 0, 0, cols, gap)
    local x, y = m:freePlace(w, h, self.cam.x, self.cam.y, 40 * u)
    local places = Model.columns(sizes, x, y, cols, gap)
    for i, c in ipairs(cards) do c.x, c.y = places[i][1], places[i][2] end
    self:change{ add = cards }
    local z = min(self:unitZoom(), self.view.canvas_w / (w + 2 * gap), self.view.canvas_h / (h + 2 * gap))
    self:lookAt(x + w / 2, y + h / 2, z)
end

------------------------------------------------------------------------------
-- The book's highlights
------------------------------------------------------------------------------

function BoardView:openHighlights()
    local list = self.book:passagesOfHighlights()
    -- those on the board already are marked so
    local there = {}
    for _i, it in ipairs(self.model.items) do
        local hl = it.src and it.src.hl
        if hl and hl.dt then there[hl.dt] = true end
    end
    local picked, n = {}, 0
    for i, p in ipairs(list) do
        p.there = p.src.hl and there[p.src.hl.dt] or false
        if not p.there then picked[i] = true; n = n + 1 end
    end
    local field, page = "_highlights_sheet", 0
    local content_w, gap = self:sheetWidth()
    local function close() self:closeSheet(field) end
    local per = max(3, min(8, floor((Screen:getHeight() * 0.82 - S(190)) / S(68))))
    self:showSheet(field, function()
        local pages = max(1, math.ceil(#list / per))
        page = max(0, min(pages - 1, page))
        local g = VerticalGroup:new{ align = "left",
            self:sheetTitle(_("The book's highlights"), content_w, _("Close"), close) }
        local half = floor((content_w - gap) / 2)
        table.insert(g, vspan(10))
        table.insert(g, row({
            self:actionButton(_("Pick all"), half, function()
                n = 0
                for i, p in ipairs(list) do picked[i] = not p.there or nil; if picked[i] then n = n + 1 end end
                self:rebuildSheet(field)
            end, false, "small"),
            self:actionButton(_("Pick none"), half, function() picked, n = {}, 0; self:rebuildSheet(field) end, false, "small") }, gap))
        for i = page * per + 1, min(#list, (page + 1) * per) do
            local p = list[i]
            table.insert(g, vspan(8))
            local note = p.there and _("On the board") or p.src.label
            table.insert(g, self:listRow(picked[i] and "check" or "uncheck", (p.text:gsub("%s+", " ")), { note }, content_w, function()
                picked[i] = not picked[i] or nil
                n = n + (picked[i] and 1 or -1)
                self:rebuildSheet(field)
            end))
        end
        if pages > 1 then
            table.insert(g, vspan(10))
            table.insert(g, self:pagerRow(page, pages, content_w, gap, function(d) page = page + d; self:rebuildSheet(field) end))
        end
        table.insert(g, vspan(12))
        table.insert(g, self:actionButton(n > 0 and string.format(_("Add to the board (%d)"), n) or _("Nothing picked"), content_w, function()
            if n == 0 then return end
            local out = {}
            for i, p in ipairs(list) do if picked[i] then out[#out + 1] = p end end
            close()
            self:addPassages(out)
        end, n > 0, nil, "board"))
        return g
    end)
end

------------------------------------------------------------------------------
-- Exporting
------------------------------------------------------------------------------

function BoardView:exportOptions()
    if not (self.export_opts and self.export_opts.fmt) then self.export_opts = { fmt = "pages" } end
    return self.export_opts
end
function BoardView:exportHasContent() return not self.model:isEmpty() end

-- (what every Export button of Ink Away opens)
function BoardView:openExport() return self:openBoardExport() end
function BoardView:openBoardExport()
    self:flushPending()
    self:dropSelected()
    if self.model:isEmpty() then
        self:showNotice(_("There is nothing to export yet."), 2)
        return
    end
    local field = "_save_dialog"
    local content_w = self:sheetWidth()
    local o = self:exportOptions()
    local pages   -- (worked out once)
    local function close() self:closeSheet(field) end
    self:showSheet(field, function()
        local g = VerticalGroup:new{ align = "left", self:sheetTitle(_("Export the board"), content_w, _("Cancel"), close) }
        local function add(w, space) table.insert(g, vspan(space or 10)); table.insert(g, w) end
        add(self:segmentedRow({ { "pages", _("PDF pages") }, { "sheet", _("One large page") }, { "png", _("Picture") } },
            o.fmt, content_w, function(v) o.fmt = v; self:rebuildSheet(field) end), 14)
        local hint
        if o.fmt == "pages" then
            if not pages then pages = BoardExport.pageCount(self.model) end
            hint = pages == 1 and _("Everything fits on one page.")
                or string.format(_("An overview of the whole board, then %d pages where every card is whole and as large as on the reader. Strings say on which page they go on."), pages - 1)
        elseif o.fmt == "sheet" then
            local w, h = BoardExport.sheetSize(self.model)
            hint = string.format(_("The whole board on a single page of %d \u{00D7} %d cm, sharp when you zoom in. Best on a computer, a tablet or a phone."),
                math.ceil(w / 72 * 2.54), math.ceil(h / 72 * 2.54))
        else
            local w, h, z = BoardExport.pngSize(self.model)
            hint = string.format(_("A PNG of %d \u{00D7} %d pixels."), w, h)
            if z < 0.5 then hint = hint .. " " .. _("The board is large, so small words may be hard to read in it. A PDF keeps them clear.") end
        end
        add(self:sheetHint(hint, content_w, 15), 8)
        add(self:actionButton(o.fmt == "png" and _("Export PNG") or _("Export PDF"), content_w, function()
            close()
            local ext = o.fmt == "png" and "png" or "pdf"
            self:askExportPath{ title = ext == "png" and _("Export as PNG") or _("Export as PDF"),
                name = o.name or self:docName(), default = self:docName(), dir = self:exportDir(), ext = ext,
                on_dir = function(d) o.dir = d end,
                on_path = function(path)
                    o.name = Storage.stem(path)
                    self:writeBoard(path, o.fmt)
                end }
        end, true, nil, "export"), 16)
        add(self:actionButton(_("Send to phone or computer (Wi-Fi)\u{2026}"), content_w, function()
            close(); self:saveDocument(); self:openSend()
        end, nil, nil, "qr"))
        return g
    end, { top = self.split == "bottom" })
end

function BoardView:writeBoard(path, fmt)
    if fmt == "pages" then return self:runPdfJob(path, (BoardExport.pages(self.model, self:docName()))) end
    local job, n
    if fmt == "sheet" then
        job, n = BoardExport.sheetJob(self.model, path, Storage.settingsDir())
        if not job then return self:tell(_("Could not export PDF.\n") .. tostring(n)) end
    else
        job, n = BoardExport.pngJob(self.model, path), 1
    end
    self:runExportJob(job, { path = path, n = n, pdf = fmt == "sheet",
        title = _("Exporting the board"), stop = _("Stop exporting? The file will not be saved.") })
end

------------------------------------------------------------------------------
-- Settings, and the book's other boards
------------------------------------------------------------------------------

function BoardView:openBoardSheet()
    self:closeItemMenu()
    self:untie()
    local field = "_board_sheet"
    local content_w, gap = self:sheetWidth()
    local function close() self:closeSheet(field) end
    local half = floor((content_w - gap) / 2)
    local function relay(fn)
        return function(v) close(); fn(v); if self.split then self:setSplit(self.split, true) else self:relayout(); UIManager:setDirty(self, "full") end end
    end
    self:showSheet(field, function()
        local g = VerticalGroup:new{ align = "left", self:sheetTitle(self:docName(), content_w, _("Close"), close) }
        local function add(w, space) table.insert(g, vspan(space or 10)); table.insert(g, w) end
        local function act(label, icon, fn, dark) return self:actionButton(label, half, function() close(); fn() end, dark, nil, icon) end
        add(self:sheetLabel(self:boardCount()), 4)
        add(row({ act(_("Export\u{2026}"), "export", function() self:openBoardExport() end, true),
            act(_("Rename\u{2026}"), "rename", function() self:promptRename() end) }, gap), 12)
        if self.book then
            add(row({ act(_("Other boards\u{2026}"), "board", function() self:chooseBoard() end),
                act(_("Pens and input\u{2026}"), "pen", function() self:openPenInput() end) }, gap))
        else
            add(self:actionButton(_("Pens and input\u{2026}"), content_w, function() close(); self:openPenInput() end, false, nil, "pen"))
        end
        if self.split then
            for i, w in ipairs(self:splitLayoutRows(content_w, relay, _("Board side"))) do add(w, i == 1 and 16 or 12) end
        end
        add(self:sheetLabel(_("Toolbar side"), true), 12)
        if self.split then
            add(self:segmentedRow({ { "top", _("Top") }, { "left", _("Left") }, { "right", _("Right") }, { "bottom", _("Bottom") } },
                self:splitBarSide(), content_w, relay(function(v) self:setSetting(Split.BAR, v) end)), 6)
        else
            add(self:segmentedRow({ { "top", _("Top") }, { "left", _("Left") }, { "right", _("Right") } },
                self:canvasBarSide(), content_w, relay(function(v) self:setSetting("inkaway_toolbar_side", v) end)), 6)
        end
        add(self:labelledRow(_("Zoom buttons"), { { "right", _("Right") }, { "left", _("Left") }, { "hidden", _("Hidden") } },
            self.fab_side, content_w, function(side)
                self.fab_side = side
                self:setSetting("inkaway_fab_side", side)
                self._paint_all = true
                UIManager:setDirty(self, "ui")
                self:rebuildSheet(field)
            end), 12)
        if self.split then
            add(self:sheetHint(_("Hold the line between the book and the board, then drag it to give either more room."), content_w, 14), 8)
            add(self:actionButton(_("Equal halves"), content_w,
                relay(function() self:setSetting(Split.FRAC .. "_" .. self.split, nil) end), false, nil, "split"), 12)
        end
        return g
    end, { top = self.split == "bottom" })
end

function BoardView:boardCount()
    local cards, strings = self.model:count(), #self.model.strings
    return string.format(_("Cards: %d"), cards) .. "  \u{00B7}  " .. string.format(_("Strings: %d"), strings)
end

-- This book's boards, the library's others, and a new one.
function BoardView:chooseBoard()
    self:flushPending()
    self:saveDocument()
    local info = self.book and self.book:notesInfo() or {}
    local items = {}
    for _i, b in ipairs(BoardFile.list(self:libraryDir(), info.md5)) do
        if b.path ~= self.doc_path then
            items[#items + 1] = { label = b.name, icon = b.mine and "pin" or "board", cb = function() self:useBoard(b.path) end }
        end
    end
    self:chooseFromList{ title = _("Boards"), items = items, empty = _("No other boards yet."),
        note = info.title and string.format(_("A pin marks the boards of \u{201C}%s\u{201D}."), info.title) or nil,
        footer = { { label = _("New board"), icon = "addcard", dark = true, cb = function() self:useBoard(nil) end } } }
end

-- Show the board at `path`, or a new one, in place of this.
function BoardView:useBoard(path)
    self:flushPending()
    self:cancelBoardTouch()
    self:savePlace()
    self:saveDocument()
    if not (path and self:openDocument(path)) then
        self:leaveDocument()
        local info = self.book and self.book:notesInfo() or nil
        self.board_book = self:bookHead()
        self.doc_path = BoardFile.newPath(self:libraryDir(), info and info.title or _("Board"))
        self.doc_written = false
        self:takeModel(Model.new(Cards.unit()))
        self:resetSaveState()
    end
    self:linkBook()
    self:composeCanvas()
    self:redraw()
end

-- Is screen point (x, y) on the menu that is open?
function BoardView:onItemMenu(x, y)
    local m = self._item_menu
    local d = m and m.movable and m.movable.dimen
    return d ~= nil and InkGeom.inRect(x, y, d)
end

return BoardView
