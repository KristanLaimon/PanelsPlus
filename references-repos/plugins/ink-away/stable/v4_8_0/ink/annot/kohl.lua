--[[
KOReader's own highlights, as the annotations browser lists them beside the ink:
the passage, its colour and how it is drawn (lit, underlined, struck out or
inverted), its chapter, page, date and note. Read from the book open (its live
list), or for a book that is not open from its metadata file, kept here until
that file changes; and the books read lately that have some.

An entry looks like an ink annotation (kinds "highlight", its colour in cols) so
the filters count it, with `kohl` set and the passage in `words`.
]]

local AnnIndex = require("ink/reader/annindex")
local Storage = require("ink/storage")

local Kohl = {}

local NAMED = {
    red = "FF3300", orange = "FF8800", yellow = "FFFF33", green = "00AA66", olive = "88FF77",
    cyan = "00FFEE", blue = "0066FF", purple = "EE00FF", gray = "BBBBBB",
}

-- A highlight's colour { r, g, b }: its name (or the reader's own colour of that
-- name), or yellow when none is set.
function Kohl.rgbOf(name)
    local hex
    if type(name) == "string" then
        local G = rawget(_G, "G_reader_settings")
        local custom = G and G.readSetting and G:readSetting("highlight_custom_colors")
        local c = custom and custom[name]
        hex = (c and c.code and c.code:gsub("#", "")) or NAMED[name:lower()] or name:match("^#?(%x%x%x%x%x%x)$")
    end
    hex = hex or NAMED.yellow
    return { tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16) }
end

-- KOReader's annotations (`list`) that are highlights, as entries. `chis`: a
-- chapter's title to its place in the contents, so they go under the same
-- heading as the ink; `pageOf(item)`: its page now, if known.
function Kohl.entries(list, chis, pageOf)
    local out = {}
    for i, it in ipairs(list or {}) do
        if type(it) == "table" and it.drawer and it.text and it.text ~= "" then
            local rgb = Kohl.rgbOf(it.color)
            local page = (pageOf and pageOf(it)) or it.pageno or (type(it.page) == "number" and it.page) or nil
            local ch = it.chapter
            out[#out + 1] = {
                kohl = true,
                kinds = "highlight",
                cols = { AnnIndex.colourKey(rgb) },
                brs = {},
                keys = {},
                rgb = rgb,
                drawer = it.drawer,
                page = page,
                xp = type(it.page) == "string" and it.page or nil,
                pos0 = it.pos0,
                words = (it.text:gsub("%s+", " ")),
                full_text = it.text,
                note = it.note,
                dt = it.datetime,
                ch = ch,
                chi = ch and chis and chis[ch] or nil,
                order = i,
            }
        end
    end
    return out
end

------------------------------------------------------------------------------
-- Books not open
------------------------------------------------------------------------------

local cache = {}   -- metadata file -> { mt, list, title, authors }

local function sidecarOf(file)
    local ok, DocSettings = pcall(require, "docsettings")
    if not ok then return nil end
    local ok2, p = pcall(DocSettings.findSidecarFile, DocSettings, file)
    return ok2 and p or nil
end

-- A book's highlights as KOReader saved them, and its title: { list, title,
-- authors }, or nil when it has none.
function Kohl.ofFile(file)
    local p = sidecarOf(file)
    if not p then return nil end
    local mt = Storage.mtime(p)
    local c = cache[p]
    if c and c.mt == mt then return c.list and c or nil end
    local chunk = loadfile(p)
    local ok, stored = false, nil
    if chunk then ok, stored = pcall(chunk) end
    c = { mt = mt }
    if ok and type(stored) == "table" then
        local list = {}
        for _i, it in ipairs(stored.annotations or {}) do
            if type(it) == "table" and it.drawer and it.text and it.text ~= "" then list[#list + 1] = it end
        end
        if #list > 0 then
            local props = stored.doc_props or {}
            c.list, c.title, c.authors = list, props.title, props.authors
        end
    end
    cache[p] = c
    return c.list and c or nil
end

-- The books read lately (KOReader's history) that have highlights: { { file,
-- t }, ... }, last read first.
function Kohl.books()
    local ok, ReadHistory = pcall(require, "readhistory")
    if not ok or not ReadHistory.hist then return {} end
    local out = {}
    for _i, h in ipairs(ReadHistory.hist) do
        if h.file and not h.dim and Storage.exists(h.file) and Kohl.ofFile(h.file) then
            out[#out + 1] = { file = h.file, t = h.time }
        end
    end
    return out
end

-- Merge `hl` into `ink` (both in reading order) by page: a new list.
function Kohl.merge(ink, hl)
    if #hl == 0 then return ink end
    local out, i, j = {}, 1, 1
    while i <= #ink or j <= #hl do
        local a, b = ink[i], hl[j]
        if b and (not a or (b.page or 0) < (a.page_now or a.page or 0)) then
            out[#out + 1] = b; j = j + 1
        else
            out[#out + 1] = a; i = i + 1
        end
    end
    return out
end

return Kohl
