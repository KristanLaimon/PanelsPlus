--[[
Another document beside the book (split screen): what goes beside the book is
the notes, a document (ink/reader/sidedoc.lua), or both, the document and the
notes sharing the part beside the book (a quarter of the screen each).

The document's part has a slim strip along its top: its title and page, and
three buttons, back, on, and its menu (another document, go to page, whole page
or page width, letter size, the split screen's settings, close it). A tap on the
page turns it, on its left third back; a swipe turns it too. The notes' toolbar
stays as it was: nothing of the document is on it.

What is beside the book is kept with the book (the mode, the document and where
it was), so split screen opens as it was left. Touches on the document follow the
same palm rejection as the notes and the book: while the pen is down, near or
just lifted, a finger there does nothing for its whole length.

Mixed into NotesView with DocPane.into(NotesView).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local _ = require("ink/l10n")
local SideDoc = require("ink/reader/sidedoc")
local Storage = require("ink/storage")

local Screen = Device.screen

local DocPane = {}

DocPane.NOTES, DocPane.DOC, DocPane.BOTH = "notes", "doc", "both"
local MODES = { notes = true, doc = true, both = true }
local ENDS = { tap = true, double_tap = true, hold_release = true, pan_release = true, swipe = true,
    two_finger_tap = true, two_finger_swipe = true, two_finger_pan_release = true, two_finger_hold_release = true,
    multiswipe = true, spread = true, pinch = true, rotate = true }

local function inRect(p, r)
    return r and p and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h
end

-- What is beside the book: "notes", "doc" (a document) or "both".
function DocPane:sideMode()
    return self._side_mode or DocPane.NOTES
end

function DocPane:hasNotes() return self:sideMode() ~= DocPane.DOC end
function DocPane:docOnly() return self.split ~= nil and self:sideMode() == DocPane.DOC end

-- What was beside this book last: { mode, path, at = where the document was }.
function DocPane:savedSide()
    local s = self.book and self.book.sideDoc and self.book:sideDoc()
    if type(s) ~= "table" then return nil end
    if s.path and not Storage.exists(s.path) then s.path = nil end
    return s
end

-- The part beside the book (`other`, from splitRects) shared out: the document's
-- part and the notes' (nil for the one not shown). Both: side by side in a part
-- wider than tall, else one above the other, the document first.
function DocPane:sideRects(other)
    local mode = self:sideMode()
    if mode == DocPane.NOTES or not self._side_doc then return nil, other end
    if mode == DocPane.DOC then return other, nil end
    local g = Screen:scaleBySize(6)
    if other.w > other.h then
        local dw = math.floor((other.w - g) / 2)
        return { x = other.x, y = other.y, w = dw, h = other.h },
            { x = other.x + dw + g, y = other.y, w = other.w - dw - g, h = other.h },
            { x = other.x + dw, y = other.y, w = g, h = other.h }
    end
    local dh = math.floor((other.h - g) / 2)
    return { x = other.x, y = other.y, w = other.w, h = dh },
        { x = other.x, y = other.y + dh + g, w = other.w, h = other.h - dh - g },
        { x = other.x, y = other.y + dh, w = other.w, h = g }
end

-- The strip's height, and the part of the document's part its page takes.
local function stripH() return Screen:scaleBySize(34) end

-- Lay the document out in `r` (its whole part, strip included): the strip, its
-- buttons, and the page under it, drawn again.
function DocPane:placeDocPane(r, gap)
    self._doc_rect, self._doc_gap = r, gap
    local d = self._side_doc
    if not (d and r) then return end
    local sh = stripH()
    self._doc_strip = { x = r.x, y = r.y, w = r.w, h = sh }
    self._doc_page = { x = r.x, y = r.y + sh, w = r.w, h = math.max(1, r.h - sh) }
    local bw = sh + Screen:scaleBySize(10)
    local x1 = r.x + r.w
    self._doc_btns = {
        menu = { x = x1 - bw, y = r.y, w = bw, h = sh },
        next = { x = x1 - 2 * bw, y = r.y, w = bw, h = sh },
        prev = { x = x1 - 3 * bw, y = r.y, w = bw, h = sh },
    }
    d:resize(self._doc_page.w, self._doc_page.h)
    self:renderDocPane()
end

-- The page drawn into the part's own buffer (painted with the notes from then on).
function DocPane:renderDocPane()
    local d, p = self._side_doc, self._doc_page
    if not (d and p) then return end
    if self._doc_bb and (self._doc_bb:getWidth() ~= p.w or self._doc_bb:getHeight() ~= p.h) then
        self._doc_bb:free(); self._doc_bb = nil
    end
    self._doc_bb = self._doc_bb or Blitbuffer.new(p.w, p.h, Screen.bb:getType())
    d:draw(self._doc_bb, 0, 0)
    if self._doc_label then self._doc_label:free(); self._doc_label = nil end
end

-- The strip: the title (cut to fit) and the page, a line under it, the buttons.
function DocPane:paintDocStrip(bb, x, y)
    local s, d = self._doc_strip, self._side_doc
    bb:paintRect(x + s.x, y + s.y, s.w, s.h, Blitbuffer.COLOR_WHITE)
    local pad = Screen:scaleBySize(8)
    if not self._doc_label then
        local face = Font:getFace("cfont", 15)
        local page = TextWidget:new{ text = string.format("%d/%d", d.page, d:count()), face = face }
        local room = self._doc_btns.prev.x - s.x - 3 * pad - page:getSize().w
        self._doc_label = { title = TextWidget:new{ text = d:title(), face = face, max_width = math.max(room, pad) },
            page = page, free = function(l) l.title:free(); l.page:free() end }
    end
    local l = self._doc_label
    local th = l.title:getSize().h
    local ty = y + s.y + math.floor((s.h - th) / 2)
    l.title:paintTo(bb, x + s.x + pad, ty)
    l.page:paintTo(bb, x + self._doc_btns.prev.x - pad - l.page:getSize().w, ty)
    if not self._doc_icons then
        local IconWidget = require("ui/widget/iconwidget")
        local sz = Screen:scaleBySize(24)
        self._doc_icons = {}
        for k, icon in pairs({ prev = "chevron.left", next = "chevron.right", menu = "appbar.menu" }) do
            self._doc_icons[k] = IconWidget:new{ icon = icon, width = sz, height = sz }
        end
    end
    for k, w in pairs(self._doc_icons) do
        local b, sz = self._doc_btns[k], w:getSize()
        w:paintTo(bb, x + b.x + math.floor((b.w - sz.w) / 2), y + b.y + math.floor((b.h - sz.h) / 2))
    end
    bb:paintRect(x + s.x, y + s.y + s.h - 1, s.w, 1, Blitbuffer.COLOR_GRAY_9)
end

-- The document's part painted: the strip, the page, and the band beside the
-- notes (both shown).
function DocPane:paintDocPane(bb, x, y)
    local p = self._doc_page
    if not (self._side_doc and p and self._doc_bb) then return end
    self:paintDocStrip(bb, x, y)
    bb:blitFrom(self._doc_bb, x + p.x, y + p.y, 0, 0, p.w, p.h)
    local g = self._doc_gap
    if g then
        bb:paintRect(x + g.x, y + g.y, g.w, g.h, Blitbuffer.COLOR_WHITE)
        if g.w > g.h then
            bb:paintRect(x + g.x, y + g.y + math.floor(g.h / 2), g.w, 1, Blitbuffer.COLOR_GRAY_9)
        else
            bb:paintRect(x + g.x + math.floor(g.w / 2), y + g.y, 1, g.h, Blitbuffer.COLOR_GRAY_9)
        end
    end
end

-- After a turn: the page drawn again and only the document's part refreshed.
function DocPane:docPaneChanged()
    self:renderDocPane()
    self:rememberSide()
    self._doc_dirty = true
    -- (nothing of the notes changed: none of them is drawn again)
    if not (self._paint_all or self._full_blit or self._blit_rect) then
        self._blit_rect = { x0 = 0, y0 = 0, x1 = 0, y1 = 0 }
    end
    local r = self._doc_rect
    UIManager:setDirty(self, "partial", Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h })
end

function DocPane:turnDoc(dir)
    if self._side_doc and self._side_doc:turn(dir) then self:docPaneChanged() end
end

-- A gesture on the document's part: the strip's buttons, a tap on the page
-- (its left third back), a swipe.
function DocPane:docGesture(ev)
    local d = self._side_doc
    if not d then return end
    local g, p = ev.ges, ev.pos
    if g == "tap" then
        local b = self._doc_btns
        if inRect(p, b.prev) then return self:turnDoc(-1) end
        if inRect(p, b.next) then return self:turnDoc(1) end
        if inRect(p, b.menu) then return self:openDocMenu() end
        if inRect(p, self._doc_strip) then return self:openDocMenu() end
        local pg = self._doc_page
        if inRect(p, pg) then return self:turnDoc(p.x < pg.x + pg.w / 3 and -1 or 1) end
    elseif g == "swipe" and (ev.direction == "west" or ev.direction == "east") then
        return self:turnDoc(ev.direction == "west" and 1 or -1)
    elseif g == "swipe" and (ev.direction == "north" or ev.direction == "south") and not d.reflow then
        return self:turnDoc(ev.direction == "north" and 1 or -1)
    end
end

-- Whose a gesture is, when the document is shown: one that starts on its part
-- is its, to its end, kept from it while the pen is near (as on the book and
-- the notes, see fingerRejected). Returns whether it was the document's.
function DocPane:docPaneGesture(ev)
    if not (self.split and self._side_doc and self._doc_rect and ev and ev.pos) then return false end
    if ev.ges == "touch" or self._doc_touch == nil then
        self._doc_touch = inRect(ev.pos, self._doc_rect) and true or false
        self._doc_palm = self._doc_touch and self:fingerRejected(ev.pos) or false
    end
    local mine = self._doc_touch
    local palm = mine and (self._doc_palm or self:fingerRejected(ev.pos))
    if ENDS[ev.ges] then self._doc_touch, self._doc_palm = nil, nil end
    if not mine then return false end
    if not palm then self:docGesture(ev) end
    return true
end

-- Keep what is beside the book with the book.
function DocPane:rememberSide()
    if not (self.book and self.book.setSideDoc) then return end
    local d = self._side_doc
    local s = self:savedSide() or {}
    s.mode = self:sideMode()
    if d then
        s.path = d.path
        s.at = s.at or {}
        s.at[d.path] = d:state()
    end
    self.book:setSideDoc(s)
end

-- Open `path` as the document beside the book (closing the one shown).
-- Returns whether it opened.
function DocPane:openSideDoc(path)
    local old = self._side_doc
    if old and old.path == path then return true end
    local s = self:savedSide() or {}
    local at = s.at and s.at[path] or nil
    local r = self._doc_page or { w = math.floor(self.screen_w / 2), h = math.floor(self.screen_h / 2) }
    local same = self.book and self.book.ui and self.book.ui.document and self.book.ui.document.file
    local d, err = SideDoc.open(path, r.w, r.h, at, same)
    if not d then
        self:showNotice(_("This document can't be opened beside the book."), 3)
        require("logger").warn("Ink Away: document beside the book:", path, err)
        return false
    end
    if old then self:rememberSide(); old:close() end
    self._side_doc = d
    return true
end

-- Show `mode` beside the book ("notes", "doc" or "both"); with `path`, that
-- document. A mode with a document and none chosen asks for one first.
function DocPane:setSideMode(mode, path)
    if not MODES[mode] then return end
    if mode ~= DocPane.NOTES and not (path or self._side_doc) then
        local saved = self:savedSide()
        path = saved and saved.path
        if not path then return self:chooseSideDoc(mode) end
    end
    if path and not self:openSideDoc(path) then return end
    self:flushPending()
    self:resetLasso()
    if self.editing_text then self:finishTextEdit(true) end
    if mode == DocPane.NOTES then self:closeSideDoc() end
    self._side_mode = mode
    self:rememberSide()
    self:buildToolbar()
    if self.split then self:setSplit(self.split, true) end
end

-- The document closed (the notes beside the book alone, or nothing, from the
-- document alone: the split screen closes with it).
function DocPane:closeSideDoc()
    local d = self._side_doc
    if d then self:rememberSide(); d:close() end
    self._side_doc = nil
    if self._doc_bb then self._doc_bb:free(); self._doc_bb = nil end
    if self._doc_label then self._doc_label:free(); self._doc_label = nil end
    if self._doc_icons then
        for _k, w in pairs(self._doc_icons) do w:free() end
        self._doc_icons = nil
    end
    self._doc_rect, self._doc_page, self._doc_strip, self._doc_gap = nil, nil, nil, nil
end

-- The documents to choose from: the ones read last (this book first, for another
-- place in it), then Browse.
function DocPane:chooseSideDoc(mode)
    mode = mode or (self:sideMode() == DocPane.NOTES and DocPane.BOTH or self:sideMode())
    local function pick(path)
        if self._side_doc and self._side_doc.path ~= path then self:closeSideDoc() end
        self:setSideMode(mode, path)
    end
    local items = {}
    local here = self.book and self.book.ui and self.book.ui.document and self.book.ui.document.file
    local seen = {}
    if here then
        items[1] = { label = _("This book, another page"), icon = "reader", cb = function() pick(here) end }
        seen[here] = true
    end
    local ok, History = pcall(require, "readhistory")
    if ok and History and History.hist then
        for _i, e in ipairs(History.hist) do
            if #items >= 6 then break end
            local f = e.file
            if f and not seen[f] and Storage.exists(f) and SideDoc.opens(f) then
                seen[f] = true
                items[#items + 1] = { label = e.text or Storage.baseName(f), icon = "file", cb = function() pick(f) end }
            end
        end
    end
    items[#items + 1] = { label = _("Browse files\u{2026}"), icon = "folder", dark = true, cb = function()
        local start = here and Storage.dirName(here) or nil
        self:browseFiles{ start = start, file_icon = "file", empty = _("No documents here."),
            accept = function(name) return name:sub(-4) ~= ".sdr" and SideDoc.opens(name) end,
            on_pick = pick }
    end }
    self:chooseFromList{ field = "_side_pick", title = _("Open with the book"), items = items,
        per = 7, close_text = _("Cancel") }
end

-- The document's menu (its strip): another document, go to page, how a page is
-- fitted or the letter size, the split screen's settings, close it.
function DocPane:openDocMenu()
    local d = self._side_doc
    if not d then return end
    local field = "_doc_menu"
    local content_w, gap = self:sheetWidth()
    local half = math.floor((content_w - gap) / 2)
    local function close() self:closeSheet(field) end
    local function vspan(n) return require("ui/widget/verticalspan"):new{ width = Screen:scaleBySize(n) } end
    local function pair(a, b)
        return require("ui/widget/horizontalgroup"):new{ align = "center", a,
            require("ui/widget/horizontalspan"):new{ width = gap }, b }
    end
    local build = function()
        local g = require("ui/widget/verticalgroup"):new{ align = "left",
            self:sheetTitle(d:title(), content_w, _("Close"), close), vspan(10) }
        table.insert(g, pair(
            self:actionButton(_("Change document\u{2026}"), half, function() close(); self:chooseSideDoc() end,
                false, nil, "file"),
            self:actionButton(_("Go to page\u{2026}"), half, function()
                close()
                self:promptText{ title = string.format(_("Go to page (1\u{2013}%d)"), d:count()),
                    input = tostring(d.page), input_type = "number", ok_text = _("Go"),
                    on_ok = function(text) if d:gotoPage(tonumber(text)) then self:docPaneChanged() end end }
            end, false, nil, "page")))
        table.insert(g, vspan(12))
        if d.reflow then
            table.insert(g, self:sheetLabel(_("Text size"), true))
            table.insert(g, vspan(6))
            table.insert(g, pair(
                self:actionButton(_("Smaller"), half, function() if d:changeFont(-2) then self:docPaneChanged(); self:rebuildSheet(field) end end),
                self:actionButton(_("Larger"), half, function() if d:changeFont(2) then self:docPaneChanged(); self:rebuildSheet(field) end end)))
        else
            table.insert(g, self:labelledRow(_("Fit"),
                { { SideDoc.FIT_PAGE, _("Whole page") }, { SideDoc.FIT_WIDTH, _("Page width") } }, d.fit, content_w,
                function(v) if d:setFit(v) then self:docPaneChanged() end; self:rebuildSheet(field) end))
        end
        if self:docOnly() then
            -- (no notes' toolbar with its button: writing on the book from here)
            table.insert(g, vspan(12))
            table.insert(g, self:actionButton(_("Write on the book"), content_w, function() close(); self:writeOnBook() end,
                false, nil, "pdfpen"))
        end
        table.insert(g, vspan(12))
        table.insert(g, self:actionButton(_("Split screen settings\u{2026}"), content_w, function() close(); self:openSplitSheet() end,
            false, nil, "menu"))
        table.insert(g, vspan(10))
        table.insert(g, self:actionButton(_("Close document"), content_w, function()
                close()
                if self:sideMode() == DocPane.DOC then
                    self:closeSideDoc()
                    self._side_mode = DocPane.NOTES
                    self:rememberSide()
                    self:closeCanvas()
                else
                    self:setSideMode(DocPane.NOTES)
                end
            end, true, nil, "exit"))
        return g
    end
    self:showSheet(field, build, self:docSheetPlace())
end

-- A sheet of the document's away from it, over the book or the notes.
function DocPane:docSheetPlace()
    local r = self._doc_rect
    if not r then return nil end
    if r.y > self.screen_h / 3 then return { top = true } end
    return { bottom_y = self.screen_h - Screen:scaleBySize(8) }
end

function DocPane.into(Class)
    for k, v in pairs(DocPane) do
        if type(v) == "function" and k ~= "into" then Class[k] = v end
    end
    Class.DOC_NOTES, Class.DOC_ONLY, Class.DOC_BOTH = DocPane.NOTES, DocPane.DOC, DocPane.BOTH
end

return DocPane
