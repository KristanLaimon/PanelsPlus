--[[
The annotations browser: the ink written on a book (or on every book) as cards,
each a preview of the annotation itself with its chapter, page and the book's
words it sits on. Grouped under chapters (or books), found by kind, pen colour
and words, a tap goes there (opening the book if need be) and outlines it.

Opened from the reader's Ink Away menu, a gesture, a long press on a book in the
file browser, and the Ink Away library's menu (see InkAway:openAnnotations in
main.lua). It reads only the annotations index (ink/annot/source.lua), so it opens
at once; a card's preview is drawn the first time it is shown and kept while the
browser is open.

It is drawn as the Cards screens are (ink/cards/ui/base.lua): one paint, Ink
Away's top bar and pills, pages turned by swipe or the page keys.
]]

local UIManager = require("ui/uimanager")
local _ = require("ink/l10n")
local AnnIndex = require("ink/reader/annindex")
local Base = require("ink/cards/ui/base")
local Look = require("ink/cards/look")
local Preview = require("ink/annot/preview")
local Covers = require("ink/annot/covers")
local Source = require("ink/annot/source")

local S = Look.S
local floor, max, min = math.floor, math.max, math.min

local CROPS_KEY = "inkaway_annot_crops"

local KIND_LABEL = {
    ink = function() return _("Handwriting") end,
    highlight = function() return _("Highlights") end,
    note = function() return _("Post-its") end,
    sticker = function() return _("Stickers") end,
    picture = function() return _("Pictures") end,
    text = function() return _("Text") end,
}
local FAMILY_LABEL = {
    black = function() return _("Black") end,
    grey = function() return _("Grey") end,
    brown = function() return _("Brown") end,
    red = function() return _("Red") end,
    orange = function() return _("Orange") end,
    yellow = function() return _("Yellow") end,
    green = function() return _("Green") end,
    teal = function() return _("Teal") end,
    blue = function() return _("Blue") end,
    purple = function() return _("Purple") end,
    pink = function() return _("Pink") end,
}

-- Each colour family's plain colour, for its dot when it holds several shades.
local SWATCH = { black = "000000", grey = "909090", brown = "8b4513", red = "d82020", orange = "f08000",
    yellow = "f0d000", green = "20a030", teal = "00a0a0", blue = "2050e0", purple = "8030c0", pink = "f060b0" }

-- How light a colour "rrggbb" looks.
local function lightness(hex)
    return 0.299 * tonumber(hex:sub(1, 2), 16) + 0.587 * tonumber(hex:sub(3, 4), 16)
        + 0.114 * tonumber(hex:sub(5, 6), 16)
end

-- The filter funnel, `size` square at (x, y), in `color`: a wide top that
-- narrows to a short stem.
local function funnel(bb, x, y, size, color)
    local cone = floor(size * 0.55)
    local stem = max(2, floor(size * 0.28))
    for row = 0, size - 1 do
        local w
        if row < cone then
            w = floor(size - (size - stem) * row / cone + 0.5)
        else
            w = stem
        end
        bb:paintRect(x + floor((size - w) / 2), y + row, w, 1, color)
    end
end

-- Is `e` a highlight, shown as its passage: one of KOReader's, or Ink Away's
-- highlighter alone over the book's words.
local function isPassage(e)
    return e.kohl or (e.kinds == "highlight" and e.words ~= nil and e.words ~= "")
end

-- A passage on the Highlights tab: its size, and at most this many lines.
local PASSAGE_PT, PASSAGE_LINES = 15, 4

local KIND_ICON = { ink = "pen", highlight = "highlighter", note = "booknotes", sticker = "sticker",
    picture = "image", text = "text" }

local plugin_dir = (debug.getinfo(1, "S").source:match("^@(.*/)ink/annot/browser%.lua$") or "./")

-- What the Cards screens ask of the Ink Away view, for a browser opened without one.
local Host = {}
function Host:iconPath(name) return plugin_dir .. "ink/icons/" .. name .. ".svg" end
function Host:colourPanel() return Look.colourScreen() end

local function setting(k)
    local G = rawget(_G, "G_reader_settings")
    return G and G.readSetting and G:readSetting(k)
end

local Browser = Base:extend{
    name = "inkaway_annotations",
    sources = nil,     -- { Source, ... }
    scope = "book",    -- "book": one book, grouped by chapter; "all": every book
    tab = "books",     -- every book: "books" (their covers) or "cards" (every annotation)
    book_src = nil,    -- the book chosen on the Books tab (its view has a way back)
    bpage = 1,         -- the Books tab's screen
    book = nil,        -- the Book open in the reader, if any
    file = nil,        -- the one book shown, when not open
    kind = nil,        -- the kind of annotation shown, or all
    colour = nil,      -- the pen colour shown, or all
    brush = nil,       -- the pen (its style) shown, or all
    chapter = nil,     -- the chapter (or, of every book, the book) shown, or all
    query = nil,       -- words searched
    page = 1,
    no_hold_tap = true,
}

-- Ink Away's own sheets (lists, questions, a line to type), as the quick menu
-- shows them over a book: a stand-in view that has the sheet methods.
function Browser:sheets()
    if not self._sheets then
        self._sheets = require("ink/launcher").newHost()
        pcall(self._sheets.ensureUserIcons, self._sheets)
    end
    return self._sheets
end

function Browser:onCloseWidget()
    local h = self._sheets
    for field in pairs(h and h._sheet_fields or {}) do pcall(h.closeSheet, h, field) end
    return Base.onCloseWidget(self)
end

function Browser:setup()
    self.host = self.host or Host
    self.thumbs = {}
    self:load()
end

-- Read the books' annotations (again).
function Browser:load()
    if self.scope == "all" then
        self.sources = Source.all(self.book)
    elseif self.book_src then
        self.sources = { self.book_src }
    elseif self.book then
        self.sources = { Source.fromBook(self.book) }
    else
        self.sources = { Source.fromFile(self.file) }
    end
    self.entries, self.pending = {}, 0
    -- (the Books tab needs only each book's count: the list of every book has it)
    local books_only = self.scope == "all" and self.tab == "books"
    for _i, src in ipairs(self.sources) do
        if books_only and not src.book then goto continue end
        local list, pending = src:entries()
        for _j, e in ipairs(list) do self.entries[#self.entries + 1] = e end
        self.pending = self.pending + (pending or 0)
        ::continue::
    end
    if books_only then self.entries, self.pending = {}, 0 end
    self.counts = AnnIndex.counts(self.entries)
    if self.kind and not self.counts.kinds[self.kind] then self.kind = nil end
    if self.brush and not self.counts.brushes[self.brush] then self.brush = nil end
    self.layout_for = nil
    -- the open book: its ink not grouped yet is grouped now, and the cards follow
    if self.book and self.scope ~= "all" and not self.book_src and self.pending > 0 and not self._filling then
        self._filling = true
        self.book:annBackfill(function()
            self._filling = false
            if self._closed then return end
            for _i, src in ipairs(self.sources) do src:reload() end
            self:freeThumbs()
            self:load()
            self:refresh()
        end)
    end
end

function Browser:freeThumbs()
    for k, t in pairs(self.thumbs or {}) do
        if t then t:free() end
        self.thumbs[k] = nil
    end
end

function Browser:cleanup()
    self._closed = true
    self:freeThumbs()
    Look.free()
end

-- The annotations that pass every filter but `skip` ("kind", "colour", "brush"
-- or "chapter"): each filter's choices are counted within the others.
function Browser:matching(skip)
    local list = AnnIndex.filter(self.entries, {
        kind = skip ~= "kind" and self.kind or nil,
        colour = skip ~= "colour" and self.colour or nil,
        brush = skip ~= "brush" and self.brush or nil,
        query = self.query,
    })
    if self.chapter and skip ~= "chapter" then
        local out = {}
        for _i, e in ipairs(list) do if self:headOf(e) == self.chapter then out[#out + 1] = e end end
        list = out
    end
    return list
end

-- The annotations shown, with the filters.
function Browser:shown() return self:matching(nil) end

-- Is any filter on (the words searched too)?
function Browser:filtered()
    return (self.kind or self.colour or self.brush or self.chapter or (self.query and self.query ~= "")) and true or false
end

-- Every filter off: all annotations, as the browser opens.
function Browser:resetFilters()
    self.kind, self.colour, self.brush, self.chapter, self.query = nil, nil, nil, nil, nil
    self.page = 1
end

-- Set one filter (`what` = value); a choice that leaves nothing with the others
-- lets the others go, so a filter never empties the screen.
function Browser:setFilter(what, value)
    self[what] = value
    if value ~= nil and #self:shown() == 0 then
        local q = self.query
        self:resetFilters()
        self[what], self.query = value, q
        if #self:shown() == 0 then self.query = nil end
    end
    self.page = 1
    self:refresh()
end

------------------------------------------------------------------------------
-- Layout: headings and rows of cards, cut into screens
------------------------------------------------------------------------------

-- The cards' sizes: as many rows as fit `avail` (the height for cards), each
-- preview about half as tall as the card is wide.
function Browser:grid(avail)
    local sw, sh = self.sw, self.sh
    local gap = S(16)
    if self:passagesOnly() then return self:passageGrid(avail) end
    -- (cards about S(170) wide at least: three across a reader held upright)
    local cols = max(2, min(5, floor((sw - 2 * self.pad + gap) / (S(170) + gap))))
    local cell_w = floor((sw - 2 * self.pad - (cols - 1) * gap) / cols)
    local cap_h = S(58)
    local head_h = S(44)
    local room = (avail or sh) - head_h
    -- (as many rows as fit with previews at least 0.42 of a card's width: two
    --  across a reader turned sideways)
    local rows = max(1, floor(room / (floor(cell_w * 0.42) + cap_h + gap)))
    local prev_h = floor(room / rows) - cap_h - gap
    prev_h = max(floor(cell_w * 0.34), min(floor(cell_w * 0.62), prev_h))
    return { cols = cols, gap = gap, cell_w = cell_w, prev_h = prev_h, cap_h = cap_h, cell_h = prev_h + cap_h,
        head_h = head_h }
end

-- Passages (the Highlights tab, or only highlights shown): one a row, the whole
-- width, each as tall as its passage needs.
function Browser:passageGrid()
    local gap = S(16)
    local cols = 1
    local cell_w = self.sw - 2 * self.pad
    return { cols = cols, gap = gap, cell_w = cell_w, prev_h = 0, cap_h = 0, cell_h = S(120), head_h = S(44),
        passages = true }
end

-- Is every annotation shown a highlight shown as its passage (the Highlights
-- tab, or a book with only highlights)?
function Browser:passagesOnly()
    if self.kind == "highlight" then return true end
    local list = self:shown()
    if #list == 0 then return false end
    for _i, e in ipairs(list) do if not isPassage(e) then return false end end
    return true
end

-- The heading an annotation goes under.
function Browser:headOf(e)
    if self.scope == "all" then return e.src.file, e.src.title end
    return tostring(e.chi or e.ch or ""), e.ch
end

function Browser:layout(top, bottom)
    local key = table.concat({ top, bottom, self.kind or "", self.colour or "", self.brush or "", self.chapter or "",
        self.query or "", #self.entries }, "|")
    if self.layout_for == key then return self.screens end
    local g = self:grid(bottom - top)
    local list = self:shown()
    local blocks = {}
    local row, last_head
    for _i, e in ipairs(list) do
        local hk, title = self:headOf(e)
        if hk ~= last_head then
            last_head = hk
            row = nil
            if title and title ~= "" then
                local sub
                if self.scope == "all" then sub = e.src end
                blocks[#blocks + 1] = { head = title, src = sub, h = g.head_h }
            end
        end
        if not row or #row.cards >= g.cols then
            row = { cards = {}, h = g.passages and 0 or (g.cell_h + g.gap) }
            blocks[#blocks + 1] = row
        end
        row.cards[#row.cards + 1] = e
        if g.passages then row.h = max(row.h, self:passageHeight(e, g) + g.gap) end
    end
    -- cut into screens; a heading never ends one
    local screens, cur, used = {}, {}, 0
    local room = bottom - top
    for i, b in ipairs(blocks) do
        local need = b.h
        if b.head and blocks[i + 1] then need = need + blocks[i + 1].h end
        if used + need > room and #cur > 0 then
            screens[#screens + 1] = cur
            cur, used = {}, 0
        end
        cur[#cur + 1] = b
        used = used + b.h
    end
    if #cur > 0 then screens[#screens + 1] = cur end
    self.screens, self.layout_for, self.g = screens, key, g
    self.page = max(1, min(self.page, max(1, #screens)))
    if self.start_at then
        -- the screen with the first annotation from the page being read
        for si, sc in ipairs(screens) do
            for _j, b in ipairs(sc) do
                for _k, e in ipairs(b.cards or {}) do
                    if (e.src:pageOf(e) or 0) >= self.start_at then self.page = si; self.start_at = nil; break end
                end
                if not self.start_at then break end
            end
            if not self.start_at then break end
        end
        self.start_at = nil
    end
    return screens
end

------------------------------------------------------------------------------
-- Drawing
------------------------------------------------------------------------------

-- A book's authors on one line ("A, B"), or nil.
local function authorsOf(src)
    local a = src and src.authors
    if type(a) == "table" then a = table.concat(a, ", ") end
    if type(a) ~= "string" then return nil end
    a = a:gsub("%s*\n%s*", ", "):gsub("^%s+", ""):gsub("%s+$", "")
    return a ~= "" and a or nil
end

function Browser:title()
    if self.scope == "all" then return _("Annotations"), nil end
    local src = self.sources[1]
    local by = authorsOf(src)
    return _("Annotations"), src and (by and (src.title .. "  \u{00B7}  " .. by) or src.title)
end

function Browser:draw(bb, x, y, keeps)
    local sw, sh, pad = self.sw, self.sh, self.pad
    local title, subtitle = self:title()
    local actions = { { nil, function() self:askSearch() end, icon = "search" } }
    if not (self.scope == "all" and self.tab == "books") then
        actions[#actions + 1] = { nil, function() self:previewSheet() end, icon = "sliders" }
    end
    -- the book being read, and every book
    if self.scope == "all" and self.book then
        table.insert(actions, 1, { _("This book"), function() self:setScope("book") end })
    elseif self.scope ~= "all" and not self.book_src then
        table.insert(actions, 1, { _("All books"), function() self:setScope("all") end })
    end
    local back = self.book_src and function() self:backToBooks() end or nil
    self:topBar(bb, x, y, title, actions, back, keeps, subtitle)
    local cy = y + self.top_h + S(12)
    if self.scope == "all" then
        cy = self:drawTabs(bb, x, cy, keeps) + S(14)
        if self.tab == "books" then return self:drawBooks(bb, x, cy, keeps) end
    end
    if #self.entries == 0 then return self:drawEmpty(bb, x, cy) end
    cy = self:drawChips(bb, x, cy, keeps) + S(12)
    local bottom = y + sh - S(62)
    local screens = self:layout(cy, bottom)
    if #screens == 0 then
        Look.text(bb, _("No annotations match."), x + sw / 2, cy + S(60), 17, Look.MUTED, { align = "center" })
        local label = _("Reset filters")
        local pw = Look.pillWidth(label, 15, S(180))
        self:hit(Look.pill(bb, x + floor((sw - pw) / 2), cy + S(100), pw, S(40), label, "outline", nil, 15, keeps),
            function() self:resetFilters(); self:refresh() end)
        return
    end
    local g = self.g
    for _i, b in ipairs(screens[self.page] or {}) do
        if b.head then
            self:drawHead(bb, x + pad, cy, sw - 2 * pad, b)
        else
            for c, e in ipairs(b.cards) do
                local tx = x + pad + (c - 1) * (g.cell_w + g.gap)
                self:drawCard(bb, tx, cy, g, e, keeps, b.h - g.gap)
            end
        end
        cy = cy + b.h
    end
    if self.pending > 0 then
        local msg = self._filling and _("Finding the rest of this book's annotations\u{2026}")
            or (self.scope == "all" and _("Some books have ink not listed yet. Open them once to list it.")
                or _("Some of this book's ink is not listed yet. Open the book once to list it."))
        Look.text(bb, msg, x + sw / 2, y + sh - S(70), 13, Look.MUTED, { align = "center", max_w = sw - 2 * pad })
    end
    self:pager(bb, x, y + sh - S(52), self.page, #screens, function(dir) self:turn(dir) end)
end

function Browser:drawHead(bb, x, y, w, b)
    local cy = y + floor(b.h / 2) + S(2)
    local tw
    if b.src then
        -- (how many of the book's are shown: with a filter on, those it lets through)
        local n = b.src.count or 0
        if self:filtered() then
            n = 0
            for _i, e in ipairs(self:shown()) do if e.src == b.src then n = n + 1 end end
        end
        local count = n == 1 and _("1 annotation") or string.format(_("%d annotations"), n)
        local cw = Look.textWidth(count, 13)
        local room = w - cw - S(24)
        local by = authorsOf(b.src)
        -- the title, then its author, muted (the title first gets the room)
        local by_w = by and min(Look.textWidth(by, 14) + S(14), floor(room * 0.4)) or 0
        tw = Look.text(bb, b.head, x, cy, 17, Look.BLACK, { bold = true, max_w = room - by_w })
        if by and room - tw > S(60) then
            Look.text(bb, by, x + tw + S(14), cy + S(1), 14, Look.MUTED, { max_w = room - tw - S(14) })
        end
        Look.text(bb, count, x + w, cy, 13, Look.MUTED, { align = "right" })
    else
        tw = Look.text(bb, b.head, x, cy, 16, Look.BLACK, { bold = true, max_w = w })
    end
    local lx = x + tw + S(12)
    if not b.src and lx < x + w then bb:paintRect(lx, cy, x + w - lx, 1, Look.LINE) end
end

-- A card: the preview, its page on a tab, its kinds and colours; under it the
-- chapter and the book's words.
function Browser:drawCard(bb, x, y, g, e, keeps, row_h)
    if g.passages then return self:drawPassageCard(bb, x, y, g, e, keeps, row_h) end
    local w, ph = g.cell_w, g.prev_h
    local r = S(14)
    Look.shadow(bb, x, y, w, g.cell_h - S(4), r, S(5))
    Look.rounded(bb, x, y, w, g.cell_h - S(4), r, Look.EDGE)
    Look.rounded(bb, x + 1, y + 1, w - 2, g.cell_h - S(4) - 2, r - 1, Look.WHITE)
    -- the preview
    local inset = S(6)
    local tw, th = w - 2 * inset, ph - inset
    if isPassage(e) then
        -- a highlight: its passage, lit in its own colour
        self:drawPassage(bb, x + S(14), y + S(40), tw - S(16), th - S(44), e, 12, keeps)
    else
        local thumb = self:thumbOf(e, tw, th)
        if thumb then bb:blitFrom(thumb, x + inset, y + inset, 0, 0, tw, th) end
    end
    bb:paintRect(x + inset, y + ph, tw, 1, Look.LINE)
    -- its page, on a tab at the top left
    local page = e.src:pageOf(e)
    if page then
        local label = string.format(_("p. %d"), page)
        local lw = Look.textWidth(label, 12, true) + S(16)
        Look.rounded(bb, x + S(8), y + S(8), lw, S(24), S(12), Look.PANEL)
        Look.text(bb, label, x + S(8) + lw / 2, y + S(20), 12, Look.BLACK, { align = "center", bold = true })
    end
    -- its kinds, small, at the top right
    local ix = x + w - S(10)
    local isz = S(18)
    for k in (e.kinds or ""):gmatch("[^,]+") do
        local mask = self:iconMask(KIND_ICON[k] or "pen", isz)
        if mask then
            ix = ix - isz - S(4)
            bb:colorblitFrom(mask, ix, y + S(11), 0, 0, mask:getWidth(), mask:getHeight(), Look.MUTED)
        end
    end
    -- under it: the chapter (or the book), and the words it is on
    local ty = y + ph + S(18)
    local line1, line2 = e.ch, e.words
    -- (under its chapter's heading, the chapter again would only repeat it: the
    --  words it is on, on two lines)
    -- (and a book without chapters: its words alone, on two lines too)
    local no_ch = not e.ch or e.ch == ""
    local quote = (no_ch or self.scope ~= "all") and e.words and e.words ~= ""
    local note = e.note and e.note ~= "" and ("\u{270E} " .. e.note) or nil
    local day = e.dt and tostring(e.dt):sub(1, 10) or nil
    if isPassage(e) then
        -- (its words are above; under them, of every book its chapter, and its
        --  note or its day)
        quote = false
        if self.scope == "all" and not no_ch then
            line1, line2 = e.ch, note or day
        else
            line1, line2 = note or day or e.src.title, note and day or nil
        end
    end
    if quote and not isPassage(e) then line1 = nil
    elseif not isPassage(e) and (not line1 or line1 == "") then
        -- (a book without chapters: its words alone)
        line1, line2 = line2 and ("\u{201C}" .. line2 .. "\u{201D}") or e.src.title, nil
    elseif not isPassage(e) and line2 and line2 ~= "" then
        line2 = "\u{201C}" .. line2 .. "\u{201D}"
    end
    -- its colours as dots: those the colour filter picked first, at most four,
    -- else three and how many more ("+297")
    local dots = {}
    for _i, c in ipairs(e.cols or {}) do
        if self.colour and AnnIndex.colourIs(c, self.colour) then dots[#dots + 1] = c end
    end
    for _i, c in ipairs(e.cols or {}) do
        if not (self.colour and AnnIndex.colourIs(c, self.colour)) then dots[#dots + 1] = c end
    end
    local more = #dots > 4 and ("+" .. (#dots - 3)) or nil
    local n_dots = more and 3 or #dots
    local more_w = more and (Look.textWidth(more, 11, true) + S(4)) or 0
    local dots_w = n_dots * S(16) + more_w
    if quote then
        Look.textBox(bb, "\u{201C}" .. e.words .. "\u{201D}", x + S(12), ty - S(10), w - S(24) - dots_w,
            g.cap_h - S(14), 12, Look.BLACK)
    else
        Look.text(bb, line1, x + S(12), ty, 13, Look.BLACK, { bold = e.ch ~= nil and line1 == e.ch, max_w = w - S(24) - dots_w })
    end
    if more then
        Look.text(bb, more, x + w - S(10) - more_w + S(4), ty, 11, Look.MUTED, { bold = true })
    end
    for i = 1, n_dots do
        local c = dots[n_dots - i + 1]   -- (right to left, so the first is leftmost)
        local cx = x + w - S(14) - more_w - (i - 1) * S(16)
        local rgb = { tonumber(c:sub(1, 2), 16), tonumber(c:sub(3, 4), 16), tonumber(c:sub(5, 6), 16) }
        local col = Look.colour(rgb)
        Look.disc(bb, cx, ty, S(6), col.fill, col.chromatic)
        if col.chromatic then keeps[#keeps + 1] = { cx - S(6), ty - S(6), S(13), S(13), S(6) } end
    end
    if line2 and not quote then
        Look.text(bb, line2, x + S(12), ty + S(22), 12, Look.MUTED, { max_w = w - S(24) })
    end
    self:hit({ x = x, y = y, w = w, h = g.cell_h }, function() self:goTo(e) end, function() self:cardMenu(e) end)
end

-- A passage card on the Highlights tab: where it is (chapter, page), the
-- passage lit as in the book, its note, and the book and the day.
function Browser:drawPassageCard(bb, x, y, g, e, keeps, row_h)
    local w, h = g.cell_w, (row_h or g.cell_h) + S(4)
    local r = S(14)
    Look.shadow(bb, x, y, w, h - S(4), r, S(5))
    Look.rounded(bb, x, y, w, h - S(4), r, Look.EDGE)
    Look.rounded(bb, x + 1, y + 1, w - 2, h - S(4) - 2, r - 1, Look.WHITE)
    local ix, iw = x + S(18), w - S(36)
    -- the top line: the chapter, and the page on a tab at the right
    local page = e.src:pageOf(e)
    local pw = 0
    if page then
        local label = string.format(_("p. %d"), page)
        pw = Look.textWidth(label, 12, true) + S(16)
        Look.rounded(bb, x + w - S(12) - pw, y + S(12), pw, S(26), S(13), Look.PANEL)
        Look.text(bb, label, x + w - S(12) - pw / 2, y + S(25), 12, Look.BLACK, { align = "center", bold = true })
    end
    -- (under its chapter's heading: the day; of every book, under the book's
    --  heading: its chapter, and the day at the bottom)
    local cx_left = x + w - S(12) - pw - (pw > 0 and S(8) or 0) - Look.pillWidth(_("Copy"), 12, S(64))
    local day = e.dt and tostring(e.dt):sub(1, 10) or nil
    local where = day
    local foot = {}
    local has_ch = self.scope == "all" and e.ch and e.ch ~= ""
    if has_ch then
        where = e.ch
        foot[#foot + 1] = day
    end
    if where and where ~= "" then
        Look.text(bb, where, ix, y + S(25), 12, has_ch and Look.BLACK or Look.MUTED,
            { bold = has_ch, max_w = cx_left - ix - S(8) })
    end
    local note = e.note and e.note ~= "" and e.note or nil
    local fy = y + h - S(4) - S(24)
    if #foot > 0 then
        Look.text(bb, table.concat(foot, "  \u{00B7}  "), ix, fy, 11, Look.MUTED, { max_w = iw })
        fy = fy - S(26)
    end
    if note then
        Look.rect(bb, ix, fy - S(11), S(3), S(22), Look.LINE)
        Look.text(bb, note, ix + S(12), fy, 12, Look.BLACK, { max_w = iw - S(12) })
        fy = fy - S(26)
    end
    -- the passage, between them
    local ty = y + S(48)
    self:drawPassage(bb, ix, ty, iw, fy + S(10) - ty, e, PASSAGE_PT, keeps)
    self:hit({ x = x, y = y, w = w, h = h }, function() self:goTo(e) end, function() self:cardMenu(e) end)
    -- Copy, left of the page: the whole passage, not only the lines shown
    local label = _("Copy")
    local cw = Look.pillWidth(label, 12, S(64))
    local cx = x + w - S(12) - pw - (pw > 0 and S(8) or 0) - cw
    local b = Look.pill(bb, cx, y + S(12), cw, S(26), label, "outline", nil, 12, keeps)
    -- (a finger's room around the small button)
    self:hit({ x = b.x - S(6), y = b.y - S(8), w = b.w + S(12), h = b.h + S(16) }, function() self:copyPassage(e) end)
    self.hits[#self.hits].tag = "copy"
end

-- Put a passage's whole text on the clipboard, and say so.
function Browser:copyPassage(e)
    local text = e.full_text or e.words or ""
    local ok = pcall(function() require("device").input.setClipboardText(text) end)
    if not ok then return end
    require("ui/widget/notification"):notify(_("Copied to clipboard"))
    self._copied = text
end

-- The words of `e` wrapped in w at `pt`, as many lines as fit in h (the last cut
-- with an ellipsis), each lit, underlined, struck out or inverted in the
-- highlight's colour, as the book shows it.
-- The height of one line of a passage at `pt`.
function Browser:passageLine(pt)
    return floor(Look.face(pt).size * 1.55)
end

-- The words of `e` wrapped in w at `pt`, at most `max_lines` (the last cut with
-- an ellipsis): { { text, w }, ... }, kept with the entry.
function Browser:wrapPassage(e, w, pt, max_lines)
    local key = w .. "|" .. pt .. "|" .. max_lines
    e._wrap = e._wrap or {}
    if e._wrap[key] then return e._wrap[key] end
    local RenderText = require("ui/rendertext")
    local face = Look.face(pt)
    local function width(t) return RenderText:sizeUtf8Text(0, false, face, t, true, false).x end
    local lines = {}
    local cur = ""
    for word in (e.words or ""):gmatch("%S+") do
        local try = cur == "" and word or (cur .. " " .. word)
        if cur ~= "" and width(try) > w - S(10) then
            lines[#lines + 1] = cur
            cur = word
        else
            cur = try
        end
        if #lines > max_lines then break end
    end
    if cur ~= "" then lines[#lines + 1] = cur end
    if #lines > max_lines then
        local last = lines[max_lines]
        while last ~= "" and width(last .. "\u{2026}") > w - S(10) do last = last:gsub("%s*%S+$", "") end
        lines[max_lines] = last .. "\u{2026}"
        for i = #lines, max_lines + 1, -1 do lines[i] = nil end
    end
    for i, l in ipairs(lines) do lines[i] = { text = l, w = width(l) } end
    e._wrap[key] = lines
    return lines
end

-- How tall a passage card is: its passage (four lines at most: a tap goes to
-- the rest in the book), its note and
-- its last line.
function Browser:passageHeight(e, g)
    local n = #self:wrapPassage(e, g.cell_w - S(36), PASSAGE_PT, PASSAGE_LINES)
    local h = S(48) + n * self:passageLine(PASSAGE_PT) + S(14)
    if e.note and e.note ~= "" then h = h + S(26) end
    if self.scope == "all" and e.ch and e.ch ~= "" then h = h + S(26) end
    return h + S(14)
end

function Browser:drawPassage(bb, x, y, w, h, e, pt, keeps)
    local lh = self:passageLine(pt)
    local lines = self:wrapPassage(e, w, pt, max(1, floor(h / lh)))
    local rgb = e.rgb or (e.cols and e.cols[1] and { tonumber(e.cols[1]:sub(1, 2), 16),
        tonumber(e.cols[1]:sub(3, 4), 16), tonumber(e.cols[1]:sub(5, 6), 16) }) or { 255, 255, 51 }
    local drawer = e.drawer or "lighten"
    local lit = Look.colour({ floor(rgb[1] * 0.6 + 102), floor(rgb[2] * 0.6 + 102), floor(rgb[3] * 0.6 + 102) })
    local ink = Look.colour(rgb)
    local fg = Look.BLACK
    for i, l in ipairs(lines) do
        local ly = y + (i - 1) * lh
        local bw = l.w + S(8)
        if drawer == "lighten" then
            Look.rect(bb, x - S(4), ly + S(2), bw, lh - S(4), lit.fill, lit.chromatic)
            if lit.chromatic then keeps[#keeps + 1] = { x - S(4), ly + S(2), bw, lh - S(4), 0 } end
        elseif drawer == "invert" then
            Look.rect(bb, x - S(4), ly + S(2), bw, lh - S(4), Look.BLACK)
            fg = Look.WHITE
        end
        Look.text(bb, l.text, x, ly + lh / 2, pt, fg)
        if drawer == "underscore" or drawer == "strikeout" then
            local t = max(2, S(3))
            local yy = drawer == "underscore" and (ly + lh - S(6)) or floor(ly + lh / 2 - S(3))
            Look.rect(bb, x, yy, l.w, t, ink.fill, ink.chromatic)
            if ink.chromatic then keeps[#keeps + 1] = { x, yy, l.w, t, 0 } end
        end
    end
end

function Browser:thumbOf(e, w, h)
    local crop = setting(CROPS_KEY) and true or false
    local key = tostring(e) .. "|" .. w .. "|" .. h .. "|" .. tostring(crop)
    local t = self.thumbs[key]
    if t == nil then
        local ok, bb = pcall(Preview.render, e.src, e, w, h, crop)
        t = ok and bb or false
        self.thumbs[key] = t
    end
    return t or nil
end

-- The filters, each counted within the others: the kinds; then one row with the
-- pen, the chapter (or book), the colour families, the words searched and Reset
-- filters; then the shades of the family picked.
function Browser:drawChips(bb, x, y, keeps)
    local pad, h = self.pad, S(38)
    self._bb, self._keeps = bb, keeps
    local cx, room = x + pad, x + self.sw - pad
    local function hit(r, fn, tag)
        self:hit(r, fn)
        if r and tag then self.hits[#self.hits].tag = tag end
        return r
    end
    -- the kinds
    local in_others = self:matching("kind")
    local kinds = AnnIndex.counts(in_others).kinds
    local chips = { { key = nil, label = string.format("%s  %d", _("All"), #in_others) } }
    for _i, k in ipairs(AnnIndex.KINDS) do
        local n = kinds[k] or (self.counts.kinds[k] and 0) or nil
        if n then chips[#chips + 1] = { key = k, label = string.format("%s  %d", KIND_LABEL[k](), n) } end
    end
    local pt = 14
    local total = 0
    for _i, c in ipairs(chips) do total = total + Look.pillWidth(c.label, pt, S(50)) + S(8) end
    if total > room - cx then pt = 12 end
    for _i, c in ipairs(chips) do
        local w = Look.pillWidth(c.label, pt, S(50))
        if cx + w > room then break end
        local on = self.kind == c.key
        hit(Look.pill(bb, cx, y, w, h, c.label, on and "accent" or "outline", nil, pt, keeps),
            function() self:setFilter("kind", c.key) end, "kind:" .. (c.key or "all"))
        cx = cx + w + S(8)
    end
    y = y + h + S(10)
    -- then one row (wrapping when full): the pen and the chapter (or book), the
    -- colour families, the words searched and Reset filters
    local items = {}
    local brushes = 0
    for _b in pairs(self.counts.brushes) do brushes = brushes + 1 end
    if brushes > 1 or self.brush then
        items[#items + 1] = self:filterButton(self.brush and self:brushName(self.brush) or _("All pens"),
            self.brush ~= nil, function() self:brushMenu() end, "brush")
    end
    if #self:headings(self.entries) > 1 or self.chapter then
        local all = self.scope == "all" and _("All books") or _("All chapters")
        items[#items + 1] = self:filterButton(self.chapter and self:headingTitle(self.chapter) or all,
            self.chapter ~= nil, function() self:chapterMenu() end, "chapter")
    end
    local fams = self:families()
    local picked = self:pickedFamily()
    if #fams > 1 or self.colour then
        for _i, f in ipairs(fams) do
            local key = "family:" .. f.name
            items[#items + 1] = self:colourDot(f.swatch, picked == f.name, S(15), function()
                self:setFilter("colour", (picked ~= f.name) and key or nil)
            end, "colour:" .. key)
        end
    end
    if self.query and self.query ~= "" then
        local label = "\u{201C}" .. self.query .. "\u{201D}  \u{2715}"
        local w = min(Look.pillWidth(label, 14, S(80)), room - x - pad)
        items[#items + 1] = { w = w, draw = function(ix, iy)
            hit(Look.pill(bb, ix, iy, w, h, label, "accent", nil, 14, keeps), function()
                self.query = nil; self.page = 1; self:refresh()
            end, "query")
        end }
    end
    if self:filtered() then
        local label = "\u{2715}  " .. _("Reset filters")
        local w = Look.pillWidth(label, 13, S(60))
        items[#items + 1] = { w = w, draw = function(ix, iy)
            hit(Look.pill(bb, ix, iy, w, h, label, "grey", nil, 13, keeps),
                function() self:resetFilters(); self:refresh() end, "reset")
        end }
    end
    if #items == 0 then return y - S(10) end
    y = self:flow(items, x + pad, room, y, h)
    -- the shades of the family picked, when it has more than one
    local fam = picked and self:familyOf(fams, picked)
    if fam and #fam.shades > 1 then
        y = y + S(10)
        local shades = {
            { w = Look.textWidth(FAMILY_LABEL[fam.name]() .. ":", 13, true) + S(4), draw = function(ix, iy)
                Look.text(bb, FAMILY_LABEL[fam.name]() .. ":", ix, iy + h / 2, 13, Look.BLACK, { bold = true })
            end },
        }
        for _i, sh in ipairs(fam.shades) do
            shades[#shades + 1] = self:colourDot(sh[1], self.colour == sh[1], S(13), function()
                self:setFilter("colour", (self.colour ~= sh[1]) and sh[1] or ("family:" .. fam.name))
            end, "colour:" .. sh[1])
        end
        y = self:flow(shades, x + pad, room, y, h, x + pad + shades[1].w + S(8))
    end
    return y
end

-- Lay out `items` ({ w, draw(x, y) }) left to right from `x0`, wrapping at
-- `room`, later rows from `wrap_x` (or `x0`); returns the bottom of the last row.
function Browser:flow(items, x0, room, y, h, wrap_x)
    local cx = x0
    for _i, it in ipairs(items) do
        if cx > x0 and cx + it.w > room then
            cx, y = wrap_x or x0, y + h + S(10)
        end
        it.draw(cx, y)
        cx = cx + it.w + S(8)
    end
    return y + h
end

-- A filter that opens a list: a squarer button with a funnel, its choice and a
-- small arrow, so it does not read as one of the kinds above.
function Browser:filterButton(label, on, fn, tag)
    local pt, h = 14, S(38)
    local icon = S(16)
    local text = label .. "  \u{25BE}"
    local w = min(Look.textWidth(text, pt, true) + icon + S(34), floor(self.sw * 0.42))
    return { w = w, draw = function(ix, iy)
        local bb, keeps = self._bb, self._keeps
        local r = S(8)
        local fg = Look.BLACK
        if on then
            local Accent = require("ink/accent")
            Accent.paintRounded(bb, ix, iy, w, h, r)
            local a = Accent.get()
            fg = a.text
            if a.custom then keeps[#keeps + 1] = { ix, iy, w, h, r } end
        else
            Look.rounded(bb, ix, iy, w, h, r, Look.EDGE)
            Look.rounded(bb, ix + S(2), iy + S(2), w - S(4), h - S(4), r - S(2), Look.WHITE)
        end
        funnel(bb, ix + S(12), floor(iy + (h - icon) / 2), icon, fg)
        Look.text(bb, text, ix + S(12) + icon + S(8), iy + h / 2, pt, fg,
            { bold = true, max_w = w - icon - S(30) })
        self:hit({ x = ix, y = iy, w = w, h = h }, fn)
        self.hits[#self.hits].tag = tag
    end }
end

-- A round colour to pick, `rr` across half; ringed when picked.
function Browser:colourDot(hex, on, rr, fn, tag)
    local h = S(38)
    return { w = 2 * rr, draw = function(ix, iy)
        local bb, keeps = self._bb, self._keeps
        local rgb = { tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16) }
        local col = Look.colour(rgb)
        local mx, my = ix + rr, floor(iy + h / 2)
        if on then Look.ring(bb, mx, my, rr + S(2), S(3), Look.BLACK, Look.WHITE) end
        Look.disc(bb, mx, my, rr - S(3), col.fill, col.chromatic)
        if col.chromatic then keeps[#keeps + 1] = { mx - rr, my - rr, 2 * rr, 2 * rr, rr } end
        self:hit({ x = ix, y = iy, w = 2 * rr, h = h }, fn)
        self.hits[#self.hits].tag = tag
    end }
end

-- The colour families among the annotations (within the other filters): { {
-- name, n, swatch, shades = { { "rrggbb", n }, ... } dark to light }, ... } in
-- AnnIndex.FAMILIES order.
function Browser:families()
    local by = {}
    for _i, c in ipairs(AnnIndex.counts(self:matching("colour")).cols) do
        local f = AnnIndex.family(c[1])
        by[f] = by[f] or { name = f, n = 0, shades = {} }
        by[f].n = by[f].n + c[2]
        by[f].shades[#by[f].shades + 1] = c
    end
    local out = {}
    for _i, name in ipairs(AnnIndex.FAMILIES) do
        local f = by[name]
        if f then
            -- one shade: that pen's own colour; more: the family's plain colour
            f.swatch = #f.shades == 1 and f.shades[1][1] or SWATCH[name]
            table.sort(f.shades, function(a, b)
                local la, lb = lightness(a[1]), lightness(b[1])
                if la ~= lb then return la < lb end
                return a[1] < b[1]
            end)
            out[#out + 1] = f
        end
    end
    return out
end

function Browser:familyOf(fams, name)
    for _i, f in ipairs(fams) do if f.name == name then return f end end
end

-- The family picked: the one chosen, or the one of the shade chosen.
function Browser:pickedFamily()
    if not self.colour then return nil end
    return self.colour:match("^family:(.+)$") or AnnIndex.family(self.colour)
end

-- A pen's name: a kind of pen in the reader's language, or a brush's own name.
function Browser:brushName(b)
    return require("ink/penset").display({ style = b }, _)
end

-- The chapters (or books) of `list` in order: { { key, title }, ... }.
function Browser:headings(list)
    local out, seen = {}, {}
    for _i, e in ipairs(list) do
        local k, t = self:headOf(e)
        if not seen[k] then
            seen[k] = { k, t ~= "" and t or nil, 0 }
            out[#out + 1] = seen[k]
        end
        seen[k][3] = seen[k][3] + 1
    end
    return out
end

function Browser:headingTitle(key)
    for _i, h in ipairs(self:headings(self.entries)) do
        if h[1] == key then return h[2] or _("No chapter") end
    end
    return _("No chapter")
end

-- A list to choose one from: "All ..." first, then each with its count; the one
-- chosen is ticked.
function Browser:pickMenu(title, all_label, items, current, choose)
    local function row(label, value)
        return { label = (current == value and "\u{2713} " or "") .. label, dark = current == value,
            cb = function() choose(value) end }
    end
    local list = { row(all_label, nil) }
    for _i, it in ipairs(items) do list[#list + 1] = row(string.format("%s  (%d)", it[2], it[3]), it[1]) end
    self:sheets():chooseFromList{ title = title, items = list, field = "_annot_pick" }
end

function Browser:brushMenu()
    local counts = AnnIndex.counts(self:matching("brush")).brushes
    local items = {}
    for b, n in pairs(counts) do items[#items + 1] = { b, self:brushName(b), n } end
    table.sort(items, function(a, b) if a[3] ~= b[3] then return a[3] > b[3] end return a[2] < b[2] end)
    self:pickMenu(_("Written with"), _("All pens"), items, self.brush, function(v) self:setFilter("brush", v) end)
end

function Browser:chapterMenu()
    local items = {}
    for _i, h in ipairs(self:headings(self:matching("chapter"))) do
        items[#items + 1] = { h[1], h[2] or _("No chapter"), h[3] }
    end
    local all = self.scope == "all" and _("All books") or _("All chapters")
    self:pickMenu(self.scope == "all" and _("Book") or _("Chapter"), all, items, self.chapter,
        function(v) self:setFilter("chapter", v) end)
end

function Browser:drawEmpty(bb, x, y)
    local sw, pad = self.sw, self.pad
    local msg
    if self.pending > 0 then
        msg = self._filling and _("Finding this book's annotations\u{2026}")
            or _("This book's ink is not listed yet. Open the book once to list it.")
    elseif self.scope == "all" then
        msg = _("No annotations yet. Write on a book's pages with Ink Away's pen, and they show here, book by book.")
    else
        msg = _("No annotations in this book yet. Write on its pages with Ink Away's pen, and they show here.")
    end
    Look.textBox(bb, msg, x + pad * 3, y + S(60), sw - 6 * pad, S(160), 17, Look.MUTED, { align = "center" })
    local icon = self:iconMask("pen", S(64))
    if icon then
        bb:colorblitFrom(icon, x + floor((sw - icon:getWidth()) / 2), y + S(230), 0, 0, icon:getWidth(), icon:getHeight(),
            Look.SOFT)
    end
end

------------------------------------------------------------------------------
-- Doing
------------------------------------------------------------------------------

function Browser:turn(dir)
    if self.scope == "all" and self.tab == "books" then
        local p = max(1, min(self.book_screens or 1, self.bpage + dir))
        if p == self.bpage then return end
        self.bpage = p
        self:freeThumbs()
        return self:refresh()
    end
    local n = self.screens and #self.screens or 1
    local p = max(1, min(n, self.page + dir))
    if p == self.page then return end
    self.page = p
    self:freeThumbs()
    self:refresh()
end

function Browser:onSwipe(dir)
    if dir == "west" then self:turn(1) elseif dir == "east" then self:turn(-1)
    elseif dir == "south" then self:close() end
end
function Browser:onKeyFwd() self:turn(1) end
function Browser:onKeyPrev() self:turn(-1) end

function Browser:setScope(scope)
    self.scope = scope
    self.book_src, self.on_back = nil, nil
    if scope == "all" then self.tab = "books" end
    self:resetFilters()
    self:freeThumbs()
    self:load()
    self:refresh()
end

function Browser:askSearch()
    self:sheets():promptText{
        title = _("Search your annotations"),
        input = self.query or "",
        hint = _("Words of the book, or a chapter"),
        ok_text = _("Search"),
        field = "_annot_search",
        on_ok = function(q)
            self.query = (q and q:match("%S")) and q:gsub("^%s+", ""):gsub("%s+$", "") or nil
            self.page = 1
            -- (from the Books tab: the search is of every annotation)
            if self.scope == "all" and self.tab == "books" and self.query then
                self.tab = "cards"
                self:load()
            end
            self:refresh()
        end,
    }
end

-- How the previews look: ink only, or ink over the book (and what that costs).
function Browser:previewSheet()
    local on = setting(CROPS_KEY) and true or false
    local function pick(v)
        if v ~= on then
            G_reader_settings:saveSetting(CROPS_KEY, v or nil)
            self:freeThumbs()
            self:refresh()
        end
    end
    self:sheets():chooseFromList{
        title = _("Card previews"),
        note = _("Ink only: just your ink. Opens at once.") .. "\n"
            .. _("Ink over the book: your ink on its page (a small picture kept for each)."),
        field = "_annot_preview",
        items = {
            { label = (on and "" or "\u{2713} ") .. _("Ink only"), dark = not on, cb = function() pick(false) end },
            { label = (on and "\u{2713} " or "") .. _("Ink over the book"), dark = on, cb = function() pick(true) end },
        },
    }
end

-- Go to an annotation: in the book open, or opening its book.
function Browser:goTo(e)
    local src = e.src
    self:closeAll()
    if self.before_go then pcall(self.before_go) end
    if src.book then
        src.book:annGoto(e)
        return
    end
    require("ink/annot/jump").open(src.file, e)
end

function Browser:cardMenu(e)
    local page = e.src:pageOf(e)
    local title = e.ch or e.src.title
    if page then title = (title and (title .. " \u{00B7} ") or "") .. string.format(_("p. %d"), page) end
    local items = { { label = _("Go to the annotation"), cb = function() self:goTo(e) end } }
    if not e.kohl then
        items[2] = { label = _("Delete the annotation"), cb = function() self:confirmDelete(e) end }
    end
    self:sheets():chooseFromList{ title = title or _("Annotations"), items = items, field = "_annot_card" }
end

function Browser:confirmDelete(e)
    self:sheets():ask{
        title = _("Delete the annotation"),
        text = _("Delete this annotation? Its ink is removed from the book's pages."),
        ok_text = _("Delete"),
        field = "_annot_delete",
        on_ok = function()
            local ok, done = pcall(e.src.delete, e.src, e)
            if not (ok and done) then
                require("ink/view").tellAnywhere(_("The annotation could not be deleted."))
            end
            e.src:reload()
            self:freeThumbs()
            self:load()
            self:refresh()
        end,
    }
end

------------------------------------------------------------------------------
-- Every book: the Books tab
------------------------------------------------------------------------------

-- The two tabs of every book: their covers, or every annotation.
function Browser:drawTabs(bb, x, y, keeps)
    local h = S(40)
    local cx = x + self.pad
    for _i, t in ipairs({ { "books", _("Books") }, { "cards", _("All annotations") } }) do
        local w = Look.pillWidth(t[2], 15, S(110))
        local on = self.tab == t[1]
        self:hit(Look.pill(bb, cx, y, w, h, t[2], on and "accent" or "grey", nil, 15, keeps), function()
            if self.tab == t[1] then return end
            self.tab = t[1]
            self:resetFilters()
            self:freeThumbs()
            self:load()
            self:refresh()
        end)
        cx = cx + w + S(10)
    end
    return y + h
end

-- The books with annotations: the open one first, then the most recently written in.
-- The books with annotations, or (`which`, else the Books tab's choice) only
-- those with ink, or with KOReader's highlights.
local BOOKS_KEY = "inkaway_annot_books"
function Browser:books(which)
    which = which or self:booksShown()
    local out = {}
    for _i, src in ipairs(self.sources) do
        local n = src.count
        if src.book and n == nil then src:entries(); n = src.count end
        local ink, hl = src.ink_n or n or 0, src.hl_n or 0
        if (n or 0) > 0 and (which == "all" or (which == "ink" and ink > 0) or (which == "highlights" and hl > 0)) then
            out[#out + 1] = src
        end
    end
    return out
end

-- Which books the Books tab lists: "all", "ink" or "highlights" (kept).
function Browser:booksShown()
    local v = setting(BOOKS_KEY)
    return (v == "ink" or v == "highlights") and v or "all"
end

-- The Books tab's choice: every book, those with ink, those with highlights
-- (shown when some books have one and not the other). Returns the bottom.
function Browser:drawBooksChoice(bb, x, y, keeps)
    local n_all, n_ink, n_hl = #self:books("all"), #self:books("ink"), #self:books("highlights")
    if n_ink == n_all and n_hl == n_all and self:booksShown() == "all" then return y end
    local h = S(38)
    local cx = x + self.pad
    local cur = self:booksShown()
    for _i, c in ipairs({ { "all", _("All"), n_all }, { "ink", _("With ink"), n_ink },
            { "highlights", _("With highlights"), n_hl } }) do
        local label = string.format("%s  %d", c[2], c[3])
        local w = Look.pillWidth(label, 14, S(50))
        self:hit(Look.pill(bb, cx, y, w, h, label, cur == c[1] and "accent" or "outline", nil, 14, keeps), function()
            local G = rawget(_G, "G_reader_settings")
            if G then G:saveSetting(BOOKS_KEY, c[1] ~= "all" and c[1] or nil) end
            self.bpage = 1
            self:refresh()
        end)
        self.hits[#self.hits].tag = "books:" .. c[1]
        cx = cx + w + S(8)
    end
    return y + h + S(14)
end

function Browser:drawBooks(bb, x, y, keeps)
    local sw, sh, pad = self.sw, self.sh, self.pad
    y = self:drawBooksChoice(bb, x, y, keeps)
    local list = self:books()
    if #list == 0 then return self:drawEmpty(bb, x, y) end
    local gap = S(18)
    local cols = max(3, min(6, floor((sw - 2 * pad + gap) / (S(120) + gap))))
    local cell_w = floor((sw - 2 * pad - (cols - 1) * gap) / cols)
    local cover_h = floor(cell_w * 1.45)
    local cap_h = S(80)   -- (its title on two lines, its author, its count)
    local avail = (sh - S(62)) - y
    local rows = max(1, floor((avail + gap) / (cover_h + cap_h + gap)))
    if rows * (cover_h + cap_h + gap) - gap > avail then
        cover_h = max(S(60), floor((avail + gap) / rows) - cap_h - gap)
    end
    local per = cols * rows
    self.book_screens = max(1, math.ceil(#list / per))
    self.bpage = max(1, min(self.bpage, self.book_screens))
    for slot = 0, per - 1 do
        local src = list[(self.bpage - 1) * per + slot + 1]
        if not src then break end
        local col, row = slot % cols, floor(slot / cols)
        local tx = x + pad + col * (cell_w + gap)
        local ty = y + row * (cover_h + cap_h + gap)
        self:drawBook(bb, tx, ty, cell_w, cover_h, src, keeps)
        self:hit({ x = tx, y = ty, w = cell_w, h = cover_h + cap_h }, function() self:openBookView(src) end)
    end
    self:pager(bb, x, self.sh - S(52), self.bpage, self.book_screens, function(dir) self:turn(dir) end)
end

-- A book: its cover standing on the shelf line (or a tile with its initial),
-- its title and how many annotations it has.
function Browser:drawBook(bb, x, y, w, h, src, keeps)
    local key = "cover|" .. src.file .. "|" .. w .. "|" .. h
    local img = self.thumbs[key]
    if img == nil then
        local ok, c = pcall(Covers.load, src.file, w, h)
        img = ok and c or false
        self.thumbs[key] = img
    end
    if img then
        local iw, ih = img:getWidth(), img:getHeight()
        local ix, iy = x + floor((w - iw) / 2), y + h - ih
        Look.shadow(bb, ix, iy, iw, ih, S(4), S(5))
        bb:blitFrom(img, ix, iy, 0, 0, iw, ih)
        bb:paintBorder(ix, iy, iw, ih, 1, Look.LINE, 0)
    else
        local c = Look.colour(nil)
        Look.shadow(bb, x, y, w, h, S(8), S(5))
        Look.rounded(bb, x, y, w, h, S(8), Look.EDGE)
        Look.rounded(bb, x + 1, y + 1, w - 2, h - 2, S(8) - 1, Look.WHITE)
        Look.cardBack(bb, x, y, w, h, c, Look.initial(src.title), nil, keeps)
    end
    local ty = y + h + S(8)
    Look.textBox(bb, src.title or "", x, ty, w, S(36), 13, Look.BLACK, { bold = true })
    local n = src.count or 0
    local count = n == 1 and _("1 annotation") or string.format(_("%d annotations"), n)
    local by = authorsOf(src)
    if by then Look.text(bb, by, x, ty + S(46), 12, Look.BLACK, { max_w = w }) end
    Look.text(bb, count, x, ty + (by and S(68) or S(46)), 12, Look.MUTED, { max_w = w })
end

-- A book chosen on the Books tab: its annotations, by chapter, with a way back.
function Browser:openBookView(src)
    self.scope, self.book_src = "book", src
    self:resetFilters()
    self.on_back = function() self:backToBooks() end
    self:freeThumbs()
    self:load()
    self:refresh()
end

function Browser:backToBooks()
    self.scope, self.tab, self.book_src, self.on_back = "all", "books", nil, nil
    self:resetFilters()
    self:freeThumbs()
    self:load()
    self:refresh()
end

-- Open the browser. o: { book (the Book open), file (a book not open), scope,
-- start_at (the page being read: the browser opens at its annotations),
-- before_go (called before going to an annotation: an Ink Away view over the
-- book closes) }.
function Browser.open(o)
    local b = Browser:new{ book = o.book, file = o.file, scope = o.scope or "book", start_at = o.start_at,
        before_go = o.before_go }
    UIManager:show(b)
    return b
end

return Browser
