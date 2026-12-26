--[[
One book's annotations, as the annotations browser (ink/annot/browser.lua) reads
them: from the book open in the reader (its live index, ink/reader/annbuild.lua),
or for a book that is not open, from the files in its KOReader folder: the index
first (small, so listing and finding are quick), its ink only once a preview of
it is drawn.

A book's index is checked against the time its ink was last written: ink changed
since (by sync, or an older Ink Away) is read at once, so what was erased is
never listed.
]]

local logger = require("logger")
local AnnIndex = require("ink/reader/annindex")
local BookInk = require("ink/reader/bookink")
local Storage = require("ink/storage")
local Kohl = require("ink/annot/kohl")

local Source = {}
Source.__index = Source

local function settingsDir()
    local ok, DataStorage = pcall(require, "datastorage")
    return ok and DataStorage:getSettingsDir() or "."
end
Source.settingsDir = settingsDir

local function titleOf(file)
    return file:match("([^/]+)%.[^./]*$") or file:match("[^/]+$") or file
end

-- The book open in a reader (a Book, ink/reader/book.lua).
function Source.fromBook(book)
    local ui = book.ui
    local file = ui.document and ui.document.file or ""
    local props = ui.doc_props or {}
    local title = props.display_title or props.title
    if not title or title == "" then title = titleOf(file) end
    return setmetatable({ book = book, file = file, title = title, authors = props.authors,
        sidecar = book.sidecar }, Source)
end

-- A book that is not open (`info` from the list of every book, if known).
function Source.fromFile(file, info)
    info = info or {}
    return setmetatable({ file = file, title = info.title or titleOf(file), authors = info.authors,
        sidecar = info.sidecar or BookInk.find(file), count = info.n }, Source)
end

-- Every book with annotations, most recently annotated first (`open`: the Book
-- open now, read live).
function Source.all(open)
    local reg = AnnIndex.loadRegistry(settingsDir())
    local out, seen = {}, {}
    if open then
        local s = Source.fromBook(open)
        out[1] = s
        seen[s.file] = true
    end
    local list = {}
    for file, info in pairs(reg) do
        if not seen[file] and Storage.exists(file) then list[#list + 1] = { file = file, info = info } end
    end
    -- (and the books read lately with highlights of KOReader's only)
    for _i, k in ipairs(Kohl.books()) do
        if not seen[k.file] and not reg[k.file] then
            local c = Kohl.ofFile(k.file)
            list[#list + 1] = { file = k.file, info = { title = c.title, authors = c.authors, t = k.t, n = 0 } }
        end
    end
    table.sort(list, function(a, b)
        local ta, tb = a.info.t or 0, b.info.t or 0
        if ta ~= tb then return ta > tb end
        return a.file < b.file
    end)
    for _i, l in ipairs(list) do
        local s = Source.fromFile(l.file, l.info)
        local c = Kohl.ofFile(l.file)
        s.ink_n = l.info.n or 0
        s.hl_n = c and #c.list or 0
        if c then s.count = (s.count or 0) + #c.list end
        out[#out + 1] = s
    end
    return out
end

-- Has this book got annotations, as far as the list of every book knows?
local reg_cache
function Source.listed(file)
    local p = settingsDir() .. "/" .. AnnIndex.REGISTRY
    local mt = Storage.mtime(p)
    if not reg_cache or reg_cache.mt ~= mt then reg_cache = { mt = mt, reg = AnnIndex.loadRegistry(settingsDir()) } end
    local e = reg_cache.reg[file]
    return e ~= nil and (e.n or 0) > 0
end

------------------------------------------------------------------------------

-- The book's ink (read the first time a preview needs it).
function Source:data()
    if self.book then return self.book:data() end
    if not self._data then
        local p = BookInk.path(self.sidecar)
        self._data = p and BookInk.read(p) or BookInk.new()
    end
    return self._data
end

-- The annotations, in reading order, each with `src` set; and how many items
-- have none yet.
function Source:entries()
    if self._entries then return self._entries, self._pending or 0 end
    local entries, pending
    if self.book then
        local list, missing = self.book:annState()
        pending = #missing
        entries = {}
        -- (a reflowing book laid out otherwise since: its pages now)
        local ui = self.book.ui
        local doc = ui.document
        for i, e in ipairs(list) do
            entries[i] = e
            if ui.rolling and e.xp then
                local ok, p = pcall(doc.getPageFromXPointer, doc, e.xp)
                if ok and p then e.page_now = p end
            end
        end
    elseif self.sidecar then
        local idx = AnnIndex.load(self.sidecar)
        local mt = Storage.mtime(BookInk.path(self.sidecar))
        if idx.mt ~= mt then
            -- the ink changed since it was indexed: read against it
            local ok, err = pcall(function()
                local _list, missing, by_key = AnnIndex.reconcile(idx, self:data().items)
                self._by_key = by_key
                idx.pending = #missing > 0 and #missing or nil
                idx.mt = mt
                AnnIndex.save(self.sidecar, idx)
            end)
            if not ok then logger.warn("Ink Away: could not read the book's annotations:", err) end
        end
        entries, pending = idx.entries, idx.pending or 0
    else
        entries, pending = {}, 0
    end
    entries = Kohl.merge(entries, self:highlights(entries))
    for _i, e in ipairs(entries) do
        e.src = self
        e.book_title = self.title
    end
    self._entries, self._pending = entries, pending
    self.count = #entries
    local hl = 0
    for _i, e in ipairs(entries) do if e.kohl then hl = hl + 1 end end
    self.ink_n, self.hl_n = #entries - hl, hl
    return entries, pending
end

-- KOReader's highlights in the book, as entries (`ink`: its ink's, for their
-- chapters' places in the contents).
function Source:highlights(ink)
    local chis = {}
    for _i, e in ipairs(ink) do if e.ch and e.chi then chis[e.ch] = e.chi end end
    local ok, list = pcall(function()
        if self.book then
            local ui = self.book.ui
            local items = ui.annotation and ui.annotation.annotations
            if not items then return {} end
            local doc = ui.document
            local hl = Kohl.entries(items, chis, function(it)
                if ui.rolling and type(it.page) == "string" then
                    local okp, p = pcall(doc.getPageFromXPointer, doc, it.page)
                    return okp and p or nil
                end
                return type(it.page) == "number" and it.page or nil
            end)
            -- (the open book's own contents place each one)
            if ui.toc then
                for _i, e in ipairs(hl) do
                    if e.page then
                        local okc, c = pcall(ui.toc.getTocIndexByPage, ui.toc, e.page)
                        if okc and c then e.chi = c end
                    end
                end
            end
            return hl
        end
        local c = Kohl.ofFile(self.file)
        return c and Kohl.entries(c.list, chis) or {}
    end)
    if not ok then logger.warn("Ink Away: could not read the book's highlights:", list) end
    return ok and list or {}
end

-- Read again (after a change).
function Source:reload()
    self._entries, self._pending, self._by_key = nil, nil, nil
    if not self.book then self._data = nil end
end

-- The item with this key.
function Source:item(key)
    if self.book then
        local _keys, by_key = self.book:annKeys()
        return by_key[key]
    end
    if not self._by_key then
        local _keys, by_key = AnnIndex.keys(self:data().items)
        self._by_key = by_key
    end
    return self._by_key[key]
end

-- Where a picture placed on the book is kept.
function Source:picturePath(path)
    return BookInk.picturePath(self.sidecar, path)
end

-- The page picture of an annotation ("ink over the book"), or nil.
function Source:cropPath(e)
    if not (e.crop and self.sidecar) then return nil end
    local p = self.sidecar .. "/" .. AnnIndex.CROPS .. "/" .. e.crop
    return Storage.exists(p) and p or nil
end

-- The page to show for an annotation.
function Source:pageOf(e)
    return e.page_now or e.page
end

-- Remove an annotation's ink from the book. Returns whether it was.
function Source:delete(e)
    local gone = {}
    for _i, k in ipairs(e.keys) do gone[k] = true end
    if self.book then
        return self.book:annDelete(gone)
    end
    if not self.sidecar then return false end
    local data = BookInk.load(self.sidecar)
    if data.read_only then return false end
    local keys = AnnIndex.keys(data.items)
    local items = {}
    for i, item in ipairs(data.items) do if not gone[keys[i]] then items[#items + 1] = item end end
    data.items = items
    if not BookInk.save(self.sidecar, data) then return false end
    local idx = AnnIndex.load(self.sidecar)
    AnnIndex.dropKeys(idx, gone)
    idx.mt = Storage.mtime(BookInk.path(self.sidecar))
    AnnIndex.save(self.sidecar, idx)
    pcall(AnnIndex.note, settingsDir(), self.file, { title = self.title, authors = self.authors,
        n = #idx.entries, sidecar = self.sidecar, t = os.time() })
    if #idx.entries == 0 then pcall(function() require("ink/annot/covers").forget(self.file) end) end
    self:reload()
    return true
end

return Source
