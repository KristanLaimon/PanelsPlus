--[[
The annotations index of the book open (see ink/reader/annindex.lua), kept up to
date as its ink changes. Mixed into Book (ink/reader/book.lua).

  * Writing on a page: when the annotation mode hands a page's ink back
    (Book:setPageOps), that page's items are grouped again from where they are
    on the screen right then, so the index is exact and costs no extra drawing.
    The file is written with the ink (Book:save).
  * Ink no annotation has yet (from an older Ink Away, or brought by sync): grouped
    a page at a time while the reader is idle, from where the book says its words
    are (Book:annBackfill). A page shown before that is grouped at once from the
    screen (Book:annSeen).
  * "Ink over the book" pictures: a crop of the page under each annotation, taken
    from the page as drawn (Book:annCrops), only when that setting is on.

A fixed-page book's ink is grouped in its pages' own units, so neither zoom nor
the page's place on the screen matters.
]]

local Device = require("device")
local logger = require("logger")
local AnnIndex = require("ink/reader/annindex")
local Canvas = require("ink/canvas")
local Place = require("ink/reader/place")

local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local Ann = {}

-- Settings
Ann.CROPS_KEY = "inkaway_annot_crops"     -- true: "ink over the book" previews

local function setting(k)
    local G = rawget(_G, "G_reader_settings")
    return G and G.readSetting and G:readSetting(k)
end

------------------------------------------------------------------------------
-- What the index needs from KOReader
------------------------------------------------------------------------------

local function kindOf(op) return AnnIndex.kindOf(op) end
Ann.kindOf = kindOf

local function box(op)
    local x0, y0, x1, y1 = Canvas.opBox(op)
    if not x0 then return nil end
    return { x0, y0, x1, y1 }
end

local function opOrigin(op)
    local x0, y0 = Canvas.opBox(op)
    return x0, y0
end

-- How near two items are to be one annotation: about two lines of text.
local function gapFor(pw)
    return max(8, floor((pw or Screen:getWidth()) * 0.035))
end

local function settingsDir()
    local ok, DataStorage = pcall(require, "datastorage")
    return ok and DataStorage:getSettingsDir() or "."
end

------------------------------------------------------------------------------
-- Book methods
------------------------------------------------------------------------------

local M = {}

-- The index, read the first time it is needed.
function M:annIndex()
    if not self._ann_idx then
        self._ann_idx = self.sidecar and AnnIndex.load(self.sidecar) or AnnIndex.new()
        self._ann_keycache = setmetatable({}, { __mode = "k" })
    end
    return self._ann_idx
end

-- The keys of the book's items: keys, by_key, of (item -> key); kept until the ink changes.
function M:annKeys()
    local data = self:data()
    local c = self._ann_keys
    if c and c.rev == self.rev and c.items == data.items then return c.keys, c.by_key, c.of end
    self:annIndex()
    local keys, by_key, of = AnnIndex.keys(data.items, self._ann_keycache)
    self._ann_keys = { rev = self.rev, items = data.items, keys = keys, by_key = by_key, of = of }
    return keys, by_key, of
end

-- The index read against the ink: entries, missing items. Writes it back when
-- it changed (ink erased, or the book's file changed elsewhere).
function M:annState()
    local idx = self:annIndex()
    local data = self:data()
    if self._ann_state and self._ann_state.rev == self.rev and self._ann_state.items == data.items then
        return idx.entries, self._ann_state.missing
    end
    self:annKeys()
    local entries, missing, _by_key, changed = AnnIndex.reconcile(idx, data.items, self._ann_keycache)
    self._ann_state = { rev = self.rev, items = data.items, missing = missing }
    local set = {}
    for _i, it in ipairs(missing) do set[it] = true end
    self._ann_missing = #missing > 0 and set or nil
    if changed then self._ann_dirty = true end
    return entries, missing
end

-- What the book says about a page: { page, pages, pw, ph, ch, chi }.
function M:annPageInfo(page)
    local ui = self.ui
    local info = { page = page, t = os.time() }
    pcall(function() info.pages = ui.document:getPageCount() end)
    if ui.paging then
        local ok, d = pcall(ui.document.getNativePageDimensions, ui.document, page)
        if ok and d then info.pw, info.ph = floor(d.w + 0.5), floor(d.h + 0.5) end
    else
        info.pw, info.ph = Screen:getWidth(), Screen:getHeight()
    end
    if ui.toc then
        pcall(function()
            info.ch = ui.toc:getTocTitleByPage(page)
            info.chi = ui.toc:getTocIndexByPage(page)
        end)
        if info.ch == "" then info.ch = nil end
    end
    return info
end

-- The book's words an annotation sits on, and a few either side.
function M:annWords(group, page)
    local ui, doc = self.ui, self.ui.document
    if ui.paging then
        if not doc.getPageTextBoxes then return nil end
        local cache = self._ann_textboxes
        if not (cache and cache.page == page) then
            local ok, boxes = pcall(doc.getPageTextBoxes, doc, page)
            cache = { page = page, boxes = ok and boxes or nil }
            self._ann_textboxes = cache
        end
        if not cache.boxes then return nil end
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for _i, p in ipairs(group) do
            local b = p.box
            x0, y0, x1, y1 = min(x0, b[1]), min(y0, b[2]), max(x1, b[3]), max(y1, b[4])
        end
        local g = gapFor(group.pw) / 2
        local out = {}
        for _l, line in ipairs(cache.boxes) do
            -- a line the annotation reaches: its words (all of them, for the context)
            local ly0, ly1 = math.huge, -math.huge
            for _w, w in ipairs(line) do ly0, ly1 = min(ly0, w.y0 or ly0), max(ly1, w.y1 or ly1) end
            if ly1 >= y0 - g and ly0 <= y1 + g then
                local words = {}
                for _w, w in ipairs(line) do if w.word then words[#words + 1] = w.word end end
                out[#out + 1] = table.concat(words, " ")
            end
            if #out >= 6 then break end
        end
        local s = table.concat(out, " ")
        return s ~= "" and s:sub(1, 400) or nil
    end
    -- a reflowing book: from the first word under the ink to the last
    local first, last
    for _i, p in ipairs(group) do
        local a = p.item.a
        for _j, xp in ipairs({ a.xp0, a.xp1 }) do
            if xp then
                if not first then first, last = xp, xp
                else
                    local ok, c = pcall(doc.compareXPointers, doc, first, xp)
                    if ok and c == -1 then first = xp end
                    ok, c = pcall(doc.compareXPointers, doc, last, xp)
                    if ok and c == 1 then last = xp end
                end
            end
        end
    end
    if not first then return nil end
    local a, b = first, last
    pcall(function()
        for _i = 1, 2 do local p = doc:getPrevVisibleWordStart(a); if p then a = p end end
        for _i = 1, 8 do local n = doc:getNextVisibleWordEnd(b); if n then b = n end end
    end)
    local ok, s = pcall(doc.getTextFromXPointers, doc, a, b)
    if not ok or type(s) ~= "string" then return nil, first end
    s = s:gsub("%s+", " ")
    return s:sub(1, 400), first
end

-- The annotations of one page, from its placed items ({ key, item, op, box, kind }).
function M:annEntries(page, placed)
    if #placed == 0 then return {} end
    local info = self:annPageInfo(page)
    local groups = AnnIndex.group(placed, gapFor(info.pw))
    local out = {}
    for _i, g in ipairs(groups) do
        g.pw = info.pw
        local words, first = self:annWords(g, page)
        info.words, info.xp = words, first
        if not first then
            for _j, p in ipairs(g) do if p.item.a.pxp then info.xp = p.item.a.pxp; break end end
        end
        out[#out + 1] = AnnIndex.entry(g, info, opOrigin)
    end
    return out
end

-- The items of a fixed-page book's page, in its own units.
local function placePaging(page_items, of)
    local placed = {}
    for _i, item in ipairs(page_items) do
        local a = item.a
        local k = kindOf(item.op)
        if k and a.page then
            local op = Place.moved(item.op, a.x, a.y, 1)
            local b = box(op)
            if b then placed[#placed + 1] = { key = of[item], item = item, op = op, box = b, kind = k } end
        end
    end
    return placed
end

-- Screen ops of the page shown (from the annotation mode, or the reader's own
-- painting) and their items, as placed.
local function placeScreen(ops, items_of, of)
    local placed = {}
    for i, op in ipairs(ops) do
        local item = items_of(op, i)
        local k = item and kindOf(op)
        if k then
            local b = box(op)
            if b then placed[#placed + 1] = { key = of[item], item = item, op = op, box = b, kind = k } end
        end
    end
    return placed
end

-- Where the book says a reflowing page's words are, for a page not shown: the
-- place.lua adapter, from xpointer positions (a word's height is a line's).
function M:annOfflineDoc(page)
    local cre = self.ui.document
    local margins = cre:getPageMargins() or {}
    local header = cre.getHeaderHeight and cre:getHeaderHeight() or 0
    local top = cre._document:getPageStartY(page)
    local line = (cre.getFontSize and cre:getFontSize() or 20) * 1.25
    local W, H = Screen:getWidth(), Screen:getHeight()
    local d = { kind = "rolling" }
    function d.width() return W end
    function d.size() return W, H end
    function d.pageCount() return cre:getPageCount() end
    function d.pageOf(_, xp)
        local ok, p = pcall(cre.getPageFromXPointer, cre, xp)
        return ok and p or nil
    end
    function d.boxOf(_, xp0, xp1)
        local ok, y0, x0 = pcall(cre.getPosFromXPointer, cre, xp0)
        if not (ok and y0) then return nil end
        local ok1, y1, x1 = pcall(cre.getPosFromXPointer, cre, xp1)
        local w = (ok1 and y1 == y0 and x1 and x1 > x0) and (x1 - x0) or line
        return { x = x0 + (margins.left or 0), y = y0 - top + (margins.top or 0) + header, w = w, h = line }
    end
    return d
end

-- Group again the pages `pages` (a set) of the book, from where the book says
-- the ink is (`shown`: { [page] = placed } for pages already placed from the screen;
-- `by_page`, the items of each page, when the caller has found them already).
function M:annGroupPages(pages, shown, by_page)
    local data = self:data()
    local _keys, _by, of = self:annKeys()
    local ui = self.ui
    if not by_page then
        if ui.paging then
            by_page = Place.index(data.items, { kind = "paging" })
        else
            by_page = self._index
            if not by_page then
                local ok, idx = pcall(Place.index, data.items, self:readerDoc())
                by_page = ok and idx or {}
            end
        end
    end
    local fresh, keys = {}, {}
    for page in pairs(pages) do
        local placed = shown and shown[page]
        if not placed then
            local items = by_page[page] or {}
            if ui.paging then
                placed = placePaging(items, of)
            else
                local ok, doc = pcall(self.annOfflineDoc, self, page)
                placed = {}
                if ok then
                    for _i, item in ipairs(items) do
                        local k = kindOf(item.op)
                        local pok, op = pcall(Place.place, item, doc)
                        local b = k and pok and op and box(op)
                        if b then placed[#placed + 1] = { key = of[item], item = item, op = op, box = b, kind = k } end
                    end
                end
            end
        end
        for _i, p in ipairs(placed) do keys[p.key] = true end
        local ok, entries = pcall(self.annEntries, self, page, placed)
        if ok then
            for _i, e in ipairs(entries) do fresh[#fresh + 1] = e end
        else
            logger.warn("Ink Away: could not index page", page, entries)
        end
    end
    -- the items of these pages that were erased: in no annotation any more
    local idx = self:annIndex()
    AnnIndex.replace(idx, keys, fresh)
    self._ann_dirty = true
    self._ann_state = nil
    return fresh
end

-- The annotation mode gave back the ink of the pages shown (Book:setPageOps):
-- `ops` on the screen, `map` op -> item.
function M:annPagesChanged(ops, map)
    if self.surface or not self.sidecar then
        -- (a viewer plugin's page: grouped from where the book says the ink is)
        local pages = {}
        for _i, p in ipairs(self:visiblePages() or {}) do pages[p] = true end
        self:annGroupPages(pages)
        return
    end
    local pages = {}
    for _i, p in ipairs(self:readerPages() or {}) do pages[p] = true end
    local shown
    if not self.ui.paging then
        local _keys, _by, of = self:annKeys()
        local doc = self:readerDoc()
        local placed = placeScreen(ops, function(op) return map[op] end, of)
        shown = {}
        for p in pairs(pages) do shown[p] = {} end
        for _i, p in ipairs(placed) do
            local pg = Place.pageOf(p.item, doc)
            if pg and shown[pg] then table.insert(shown[pg], p) end
        end
    end
    local fresh = self:annGroupPages(pages, shown)
    if setting(Ann.CROPS_KEY) then self:annCrops(fresh, ops, function(i) return map[ops[i]] end) end
end

-- Write the index (after the ink was saved), and the book's line in the list of
-- every book with annotations.
function M:annSave()
    if not (self._ann_dirty and self.sidecar) then return end
    self._ann_dirty = nil
    local idx = self:annIndex()
    local entries, missing = self:annState()
    idx.pending = #missing > 0 and #missing or nil
    -- (when the ink was written: ink changed after it is read against it again)
    idx.mt = require("ink/storage").mtime(require("ink/reader/bookink").path(self.sidecar))
    local ok = pcall(AnnIndex.save, self.sidecar, idx)
    if not ok then logger.warn("Ink Away: could not save the annotations index") end
    self:annRegister(#entries)
end

function M:annRegister(n)
    local ui = self.ui
    local file = ui.document and ui.document.file
    if not file then return end
    local props = ui.doc_props or {}
    local title = props.display_title or props.title
    if not title or title == "" then title = file:match("([^/]+)%.[^./]*$") or file end
    pcall(AnnIndex.note, settingsDir(), file, {
        title = title, authors = props.authors, n = n, sidecar = self.sidecar, t = os.time() })
    -- its cover for the Books tab, if KOReader keeps none (a moment later, not
    -- while writing); and none kept once nothing is left
    local Covers = require("ink/annot/covers")
    if n == 0 then
        Covers.forget(file)
    elseif not self._cover_checked then
        self._cover_checked = true
        require("ui/uimanager"):scheduleIn(2, function()
            if not self._closed then Covers.capture(ui) end
        end)
    end
end

-- The pages shown now were painted (Book:paintInk): any of their items with no
-- annotation yet are grouped from the screen, exactly.
function M:annSeen(placed)
    if not (self._ann_missing and placed and not self.surface and self.sidecar) then return end
    local hit = false
    for _i, item in ipairs(placed.items or {}) do if self._ann_missing[item] then hit = true; break end end
    if not hit then return end
    local pages = {}
    for _i, p in ipairs(placed.pages or {}) do pages[p] = true end
    if self.ui.paging then
        self:annGroupPages(pages)
    else
        local _keys, _by, of = self:annKeys()
        local doc = self:readerDoc()
        local list = placeScreen(placed.ops, function(_op, i) return placed.items[i] end, of)
        local shown = {}
        for p in pairs(pages) do shown[p] = {} end
        for _i, p in ipairs(list) do
            local pg = Place.pageOf(p.item, doc)
            if pg and shown[pg] then table.insert(shown[pg], p) end
        end
        self:annGroupPages(pages, shown)
    end
    self:annState()
    self:annSave()
end

-- Ink no annotation has: grouped a few pages at a time while the reader is idle.
-- `done()` is called once it is all indexed (or at once when nothing is missing).
function M:annBackfill(done)
    local _entries, missing = self:annState()
    if #missing == 0 or not self.sidecar then
        if self._ann_dirty then self:annSave() end
        if done then done() end
        return
    end
    -- which page each item is on, found once: every page grouped below uses it
    local by_page
    if self.ui.paging then
        by_page = Place.index(self:data().items, { kind = "paging" })
    else
        by_page = self._index
        if not by_page then
            local ok, idx = pcall(Place.index, self:data().items, self:readerDoc())
            by_page = ok and idx or {}
        end
    end
    local want = {}
    for _i, item in ipairs(missing) do want[item] = true end
    local list = {}
    for p, items in pairs(by_page) do
        for _j, item in ipairs(items) do
            if want[item] then list[#list + 1] = p; break end
        end
    end
    table.sort(list)
    local UIManager = require("ui/uimanager")
    local time = require("ui/time")
    local i = 1
    local token = {}
    local rev = self.rev
    self._ann_backfill = token
    local function step()
        if self._ann_backfill ~= token or self._closed then return end
        -- (not while writing on the book: it would fight for the same pages)
        if self._view then return UIManager:scheduleIn(2, step) end
        -- the ink changed meanwhile: start again from it as it is now
        if self.rev ~= rev then return self:annBackfill(done) end
        -- a page at a time, for a moment at most, then the reader answers taps
        -- again: a page's words take a while to read on an e-reader, and a whole
        -- book at once held it for a minute
        local t0 = time.now()
        repeat
            pcall(self.annGroupPages, self, { [list[i]] = true }, nil, by_page)
            i = i + 1
        until i > #list or time.to_s(time.since(t0)) > 0.04
        if i <= #list then
            UIManager:scheduleIn(0.05, step)
        else
            self._ann_backfill = nil
            self._ann_state = nil
            self:annState()
            self:annSave()
            if done then done() end
        end
    end
    UIManager:scheduleIn(0.2, step)
end

------------------------------------------------------------------------------
-- "Ink over the book": the page under each annotation
------------------------------------------------------------------------------

-- A short name for a file, from a key.
local function hashName(str)
    local h = 5381
    for i = 1, #str do h = (h * 33 + str:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

-- Where each of `entries` is on the screen now: the box of its items' ops there
-- (`ops`, screen ops of the pages shown, with `itemOf(i)` the item of the i-th).
-- Returns { [entry] = { x, y, w, h, s } }: s, screen pixels per unit of the annotation.
function M:annScreenRects(entries, ops, itemOf)
    local _keys, _by, of = self:annKeys()
    local entry_of = {}
    for _i, e in ipairs(entries) do for _j, k in ipairs(e.keys) do entry_of[k] = e end end
    local boxes = {}
    for i, op in ipairs(ops) do
        local item = itemOf(i)
        local e = item and entry_of[of[item]]
        if e then
            local a, b, c, d = Canvas.opBox(op)
            if a then
                local r = boxes[e]
                if not r then r = { math.huge, math.huge, -math.huge, -math.huge }; boxes[e] = r end
                r[1], r[2], r[3], r[4] = min(r[1], a), min(r[2], b), max(r[3], c), max(r[4], d)
            end
        end
    end
    local out = {}
    for e, r in pairs(boxes) do
        out[e] = { x = r[1], y = r[2], w = r[3] - r[1], h = r[4] - r[2], s = (r[3] - r[1]) / max(1, e.w) }
    end
    return out
end

-- Take the page pictures of `entries` from the page shown, drawn without its ink.
function M:annCrops(entries, ops, itemOf)
    if #entries == 0 or not self.sidecar or self.surface then return 0 end
    local rects = self:annScreenRects(entries, ops, itemOf)
    if not next(rects) then return 0 end
    local n = 0
    local ok, err = pcall(function()
        local Blitbuffer = require("ffi/blitbuffer")
        local W, H = Screen:getWidth(), Screen:getHeight()
        local bb = Blitbuffer.new(W, H, Screen.bb and Screen.bb:getType() or Blitbuffer.TYPE_BB8)
        if not self:snapshot(bb, false) then bb:free(); return end
        local dir = self.sidecar .. "/" .. AnnIndex.CROPS
        require("ink/storage").ensureDir(dir)
        for e, r in pairs(rects) do
            -- the ink with the page around it: at least half the page wide and a
            -- few lines tall, centred on it, kept on the screen
            local pw = max(r.w + 2 * Screen:scaleBySize(40), W * 0.5)
            local ph = max(r.h + 2 * Screen:scaleBySize(30), H * 0.16)
            pw, ph = min(pw, W), min(ph, H)
            local x0 = max(0, min(W - pw, floor(r.x + r.w / 2 - pw / 2)))
            local y0 = max(0, min(H - ph, floor(r.y + r.h / 2 - ph / 2)))
            local x1, y1 = floor(x0 + pw), floor(y0 + ph)
            if x1 > x0 + 4 and y1 > y0 + 4 then
                local cw, ch = x1 - x0, y1 - y0
                local k = min(1, 480 / max(cw, ch))
                local crop = Blitbuffer.new(cw, ch, bb:getType())
                crop:blitFrom(bb, 0, 0, x0, y0, cw, ch)
                local out = crop
                if k < 1 then
                    out = crop:scale(max(1, floor(cw * k)), max(1, floor(ch * k)))
                    crop:free()
                end
                local name = hashName(table.concat(e.keys, "\n")) .. ".png"
                local wrote = pcall(out.writePNG, out, dir .. "/" .. name)
                out:free()
                if wrote then
                    -- where the picture is, in the annotation's own units
                    e.crop = name
                    e.cx, e.cy = (x0 - r.x) / r.s, (y0 - r.y) / r.s
                    e.cs = k * r.s
                    e.css = r.s   -- (as big as it was on the screen)
                    n = n + 1
                end
            end
        end
        bb:free()
    end)
    if not ok then logger.warn("Ink Away: could not take the annotation pictures:", err) end
    if n > 0 then self._ann_dirty = true end
    return n
end

-- Is "Ink over the book" on (and this book's pictures can be taken)?
function M:annCropsOn()
    return setting(Ann.CROPS_KEY) and self.sidecar ~= nil and not self.surface and not self._view or false
end

-- The pages shown were painted: their annotations with no page picture yet get
-- one ("Ink over the book" on), a moment later, if the page is still shown and
-- nothing is being written.
function M:annCropsSeen(placed)
    if not setting(Ann.CROPS_KEY) or self._view or self.surface or not self.sidecar then return end
    local entries = self:annState()
    local _keys, _by, of = self:annKeys()
    local here = {}
    for _i, it in ipairs(placed.items or {}) do local k = of[it]; if k then here[k] = true end end
    local need = {}
    for _i, e in ipairs(entries) do
        if not e.crop and here[e.keys[1]] then need[#need + 1] = e end
    end
    if #need == 0 then return end
    if self:annCrops(need, placed.ops, function(i) return placed.items[i] end) > 0 then self:annSave() end
end

------------------------------------------------------------------------------
-- From the browser
------------------------------------------------------------------------------

-- Remove the items with these keys (a set) from the book. Returns whether it was saved.
function M:annDelete(gone)
    local data = self:data()
    if data.read_only then return false end
    local keys = self:annKeys()
    local items = {}
    for i, item in ipairs(data.items) do if not gone[keys[i]] then items[#items + 1] = item end end
    data.items = items
    self.rev = self.rev + 1
    self._index, self._placed = nil, nil
    AnnIndex.dropKeys(self:annIndex(), gone)
    self._ann_state = nil
    self._ann_dirty = true
    local saved = self:save()
    require("ui/uimanager"):setDirty(self.ui.dialog, "ui")
    return saved
end

-- Go to annotation `e` and outline it for a moment.
function M:annGoto(e)
    local ui = self.ui
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    pcall(function() ui.link:addCurrentLocationToStack() end)
    if ui.rolling and e.xp then
        ui:handleEvent(Event:new("GotoXPointer", e.xp, e.xp))
    else
        ui:handleEvent(Event:new("GotoPage", e.page))
    end
    local set = {}
    for _i, k in ipairs(e.keys or {}) do set[k] = true end
    local flash = { keys = set }
    self._ann_flash = flash
    UIManager:setDirty(ui.dialog, "ui")
    UIManager:scheduleIn(2.5, function()
        if self._ann_flash ~= flash then return end
        self._ann_flash = nil
        if not self._closed then UIManager:setDirty(ui.dialog, "ui", flash.rect) end
    end)
end

-- Outline the annotation gone to (Book:annGoto), over the ink just painted.
function M:annPaintFlash(bb, placed)
    local f = self._ann_flash
    if not (f and placed) then return end
    local _keys, _by, of = self:annKeys()
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for i, op in ipairs(placed.ops) do
        local it = placed.items[i]
        if it and f.keys[of[it]] then
            local a, b, c, d = Canvas.opBox(op)
            if a then x0, y0, x1, y1 = min(x0, a), min(y0, b), max(x1, c), max(y1, d) end
        end
    end
    if x0 == math.huge then return end
    local Blitbuffer = require("ffi/blitbuffer")
    local pad, t = Screen:scaleBySize(10), max(2, floor(Screen:scaleBySize(3)))
    local x, y = floor(x0 - pad), floor(y0 - pad)
    local w, h = floor(x1 - x0 + 2 * pad), floor(y1 - y0 + 2 * pad)
    local r = Screen:scaleBySize(12)
    bb:paintBorder(x - t, y - t, w + 2 * t, h + 2 * t, t, Blitbuffer.COLOR_WHITE, r + t)
    bb:paintBorder(x, y, w, h, t, Blitbuffer.COLOR_BLACK, r)
    f.rect = require("ui/geometry"):new{ x = x - 2 * t, y = y - 2 * t, w = w + 4 * t, h = h + 4 * t }
end

function Ann.into(Book)
    for k, f in pairs(M) do Book[k] = f end
end

return Ann
