--[[
The annotations of a book, for the annotations browser (ink/annot/browser.lua):
its ink grouped into annotations (a margin note, a circled word and its arrow, a
sticker with the writing on it), each with where it is, its chapter, what kinds
of ink it has, its colours and the book's words it sits on.

It is a cache, kept as inkaway-index.lua beside the book's ink in its KOReader
folder; the ink file (ink/reader/bookink.lua) stays the one source of truth. An
annotation names its items by a key made from what they are (AnnIndex.itemKey),
so reading it back against the ink drops whatever was erased since, and finds
the items no annotation has yet (written by an older Ink Away, or brought by
sync): those are grouped the next time the book is open.

An annotation keeps no copy of its ink, only where each of its items was drawn
relative to it (`offs`), so it is a few hundred bytes whatever the ink, and its
preview is drawn from the items themselves.

  entry = { keys = { key, ... }, offs = { dx1, dy1, dx2, dy2, ... },
            page, pages, xp,              -- where: its page then, of `pages`; the first word's xpointer
            x, y, w, h,                   -- its box on the page (page-local; page units for a fixed-page book)
            pw, ph,                       -- the page's size, in the same units
            ch, chi,                      -- its chapter's title and place in the contents
            kinds = "ink,note", cols = { "rrggbb", ... },
            words, t, crop }

Plain Lua, so the headless tests drive it.
]]

local Project = require("ink/project")

local AnnIndex = {}

AnnIndex.FILE = "inkaway-index.lua"
AnnIndex.CROPS = "inkaway-index"   -- the folder of page pictures ("ink over the book")
AnnIndex.VERSION = 2   -- 2: the brushes of each annotation; only the Highlighter highlights
AnnIndex.REGISTRY = "inkaway_annotated.lua"   -- every book with annotations, in KOReader's settings folder

local floor, max, min, abs = math.floor, math.max, math.min, math.abs

-- The kinds, in the order the browser offers them.
AnnIndex.KINDS = { "ink", "highlight", "note", "sticker", "picture", "text" }

------------------------------------------------------------------------------
-- Items
------------------------------------------------------------------------------

local function r1(v) return v and floor(v * 10 + 0.5) or "" end

-- A key for an item: what it is and where, so the same item gives the same key
-- in every session and a changed or moved one a new key.
function AnnIndex.itemKey(item)
    local op, a = item.op or {}, item.a or {}
    local pts = op.pts or {}
    local n = #pts
    local c = op.color
    local parts = {
        op.kind or "", op.style or "", op.shape or "", op.stk or "", op.group or "",
        r1(op.width), op.alpha or "", c and (c[1] .. "." .. c[2] .. "." .. c[3]) or "",
        n, r1(pts[1]), r1(pts[2]), r1(pts[n - 1]), r1(pts[n]),
        r1(op.x), r1(op.y), r1(op.w), r1(op.h), op.text and #op.text or "", op.path or "",
        a.page or "", r1(a.x), r1(a.y), a.xp0 or "", a.xp1 or "", a.seg or "", r1(a.dx), r1(a.dy), r1(a.dyb),
        r1(a.ml), r1(a.mr), a.pxp or "", a.pg or "", r1(a.fx), r1(a.fy), a.room or "", r1(a.rx), r1(a.ry),
    }
    -- (a long text box or stroke: a little of its middle too)
    if n > 8 then
        local m = floor(n / 4) * 2
        parts[#parts + 1] = r1(pts[m + 1]); parts[#parts + 1] = r1(pts[m + 2])
    end
    if op.text then parts[#parts + 1] = op.text:sub(1, 24) end
    return table.concat(parts, "|")
end

-- The key of each item (an item exactly like another gets #2, #3...): keys (in
-- the items' order), by_key, of (item -> key). `cache` (item -> key, weak), when
-- given, keeps each item's key: an item is never changed, an edit makes a new one.
function AnnIndex.keys(items, cache)
    local keys, by_key, of, seen = {}, {}, {}, {}
    for i, item in ipairs(items) do
        local k = cache and cache[item]
        if not k then
            k = AnnIndex.itemKey(item)
            if cache then cache[item] = k end
        end
        local n = (seen[k] or 0) + 1
        seen[k] = n
        if n > 1 then k = k .. "#" .. n end
        keys[i] = k
        by_key[k] = item
        of[item] = k
    end
    return keys, by_key, of
end

-- What kind of annotation an op makes ("ink", "highlight", "note", "sticker",
-- "picture", "text"), or nil for what is never shown over a book.
function AnnIndex.kindOf(op)
    local k = op.kind
    if k == "erase" or k == "link" or k == "smudge" then return nil end
    -- (only the Post-its: the index card, flag and tag of the same sheet are stickers)
    if op.stk then return tostring(op.stk):match("^postit") and "note" or "sticker" end
    if k == "image" then return "picture" end
    if k == "text" then return "text" end
    -- (the Gel pen, the Marker and Watercolour are drawn as the Highlighter is,
    -- but they write)
    if k == "ink" and op.style == "highlighter" then return "highlight" end
    return "ink"
end

-- A colour as "rrggbb", coarsely (so nearly the same pens count as one: every
-- very dark pen is black).
function AnnIndex.colourKey(c)
    if type(c) ~= "table" then return "000000" end
    local r, g, b = tonumber(c[1]) or 0, tonumber(c[2]) or 0, tonumber(c[3]) or 0
    if max(r, g, b) < 72 then return "000000" end
    local function q(v) return min(255, floor(v / 48 + 0.5) * 48) end
    return string.format("%02x%02x%02x", q(r), q(g), q(b))
end

-- The colour families, in the order they are shown.
AnnIndex.FAMILIES = { "black", "grey", "brown", "red", "orange", "yellow", "green", "teal", "blue",
    "purple", "pink" }

-- The family of a colour "rrggbb" (its hue, or black, grey or brown), so many
-- near shades of one pen show as one colour until it is picked.
function AnnIndex.family(hex)
    local r = (tonumber(hex:sub(1, 2), 16) or 0) / 255
    local g = (tonumber(hex:sub(3, 4), 16) or 0) / 255
    local b = (tonumber(hex:sub(5, 6), 16) or 0) / 255
    local hi, lo = max(r, g, b), min(r, g, b)
    local d = hi - lo
    local s = hi > 0 and d / hi or 0
    if hi < 0.3 then return "black" end
    if s < 0.2 or d < 0.1 then return hi < 0.45 and "black" or "grey" end
    local h
    if hi == r then h = ((g - b) / d) % 6
    elseif hi == g then h = (b - r) / d + 2
    else h = (r - g) / d + 4 end
    h = h * 60
    if h < 15 or h >= 340 then return (hi < 0.6 and s < 0.75) and "brown" or "red" end
    if h < 42 then return hi < 0.7 and "brown" or "orange" end
    if h < 70 then return "yellow" end
    if h < 160 then return "green" end
    if h < 200 then return "teal" end
    if h < 255 then return "blue" end
    if h < 290 then return "purple" end
    -- magenta: a dark one (plum, violet) reads as purple, a bright one as pink
    return hi < 0.65 and "purple" or "pink"
end

-- Does colour "rrggbb" match `want`: a colour, or "family:<name>"?
function AnnIndex.colourIs(c, want)
    if c == want then return true end
    local fam = want:match("^family:(.+)$")
    return fam ~= nil and AnnIndex.family(c) == fam
end

------------------------------------------------------------------------------
-- Grouping
------------------------------------------------------------------------------

-- Group the items of one page into annotations. `placed`: { { key, item, op,
-- box = { x0, y0, x1, y1 }, kind }, ... } in page-local units; `gap`: how near
-- two items are to count as one annotation. A sticker or a picture joins others
-- only when they touch it (or were written on it: the same group). Returns the
-- groups (each a list of the placed), top to bottom.
function AnnIndex.group(placed, gap)
    local n = #placed
    local parent = {}
    for i = 1, n do parent[i] = i end
    local function find(i)
        while parent[i] ~= i do parent[i] = parent[parent[i]]; i = parent[i] end
        return i
    end
    local function join(i, j)
        local a, b = find(i), find(j)
        if a ~= b then parent[max(a, b)] = min(a, b) end
    end
    local order = {}
    for i = 1, n do order[i] = i end
    table.sort(order, function(i, j) return placed[i].box[2] < placed[j].box[2] end)
    local by_group = {}
    local function solid(p) return p.kind == "sticker" or p.kind == "note" or p.kind == "picture" end
    for oi = 1, n do
        local i = order[oi]
        local p = placed[i]
        local g = p.op and p.op.group
        if g then
            if by_group[g] then join(i, by_group[g]) else by_group[g] = i end
        end
        local b = p.box
        for oj = oi + 1, n do
            local j = order[oj]
            local q = placed[j]
            local c = q.box
            local d = (solid(p) or solid(q)) and gap / 4 or gap
            if c[2] > b[4] + gap then break end
            if c[1] <= b[3] + d and c[3] >= b[1] - d and c[2] <= b[4] + d and c[4] >= b[2] - d then join(i, j) end
        end
    end
    local groups, at = {}, {}
    for i = 1, n do
        local r = find(i)
        local g = at[r]
        if not g then g = {}; at[r] = g; groups[#groups + 1] = g end
        g[#g + 1] = placed[i]
    end
    local function top(g)
        local y, x = math.huge, math.huge
        for _i, p in ipairs(g) do y = min(y, p.box[2]); x = min(x, p.box[1]) end
        return y, x
    end
    for _i, g in ipairs(groups) do g.y0, g.x0 = top(g) end
    table.sort(groups, function(a, b)
        if abs(a.y0 - b.y0) > gap then return a.y0 < b.y0 end
        return a.x0 < b.x0
    end)
    return groups
end

-- An annotation from a group: `opBox(op)` gives an op's box (Canvas.opBox), `info`
-- what the caller knows of the page ({ page, pages, pw, ph, ch, chi, xp, words }).
function AnnIndex.entry(group, info, opBox)
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for _i, p in ipairs(group) do
        local b = p.box
        x0, y0, x1, y1 = min(x0, b[1]), min(y0, b[2]), max(x1, b[3]), max(y1, b[4])
    end
    local e = { keys = {}, offs = {}, kinds = nil, cols = {}, brs = {}, page = info.page, pages = info.pages,
        x = floor(x0), y = floor(y0), w = max(1, floor(x1 - x0 + 0.5)), h = max(1, floor(y1 - y0 + 0.5)),
        pw = info.pw, ph = info.ph, ch = info.ch, chi = info.chi, xp = info.xp, words = info.words,
        t = info.t }
    local kinds, cols, brs = {}, {}, {}
    for i, p in ipairs(group) do
        e.keys[i] = p.key
        -- where the item's own op is, from where it was drawn (both have the
        -- same size: the item is only moved onto the page)
        local ox, oy = opBox(p.item.op)
        e.offs[2 * i - 1] = r1(p.box[1] - (ox or 0) - x0) / 10
        e.offs[2 * i] = r1(p.box[2] - (oy or 0) - y0) / 10
        if p.kind then kinds[p.kind] = true end
        if (p.kind == "ink" or p.kind == "highlight" or p.kind == "text") then
            local c = AnnIndex.colourKey(p.op.color)
            if not cols[c] then cols[c] = true; e.cols[#e.cols + 1] = c end
        end
        if p.kind == "ink" or p.kind == "highlight" then
            local b = p.op.style or "solid"
            if not brs[b] then brs[b] = true; e.brs[#e.brs + 1] = b end
        end
    end
    local ks = {}
    for _i, k in ipairs(AnnIndex.KINDS) do if kinds[k] then ks[#ks + 1] = k end end
    e.kinds = table.concat(ks, ",")
    return e
end

-- Does this annotation have kind `k`?
function AnnIndex.hasKind(e, k)
    return ("," .. (e.kinds or "") .. ","):find("," .. k .. ",", 1, true) ~= nil
end

------------------------------------------------------------------------------
-- The file
------------------------------------------------------------------------------

local function readFile(p)
    local f = p and io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

function AnnIndex.path(sidecar) return sidecar and (sidecar .. "/" .. AnnIndex.FILE) or nil end

function AnnIndex.new() return { v = AnnIndex.VERSION, entries = {} } end

-- The book's index, or a new one (a damaged or newer file is only a cache: it is
-- built again).
function AnnIndex.load(sidecar)
    local s = readFile(AnnIndex.path(sidecar))
    if s then
        local ok, t = pcall(Project.decode, s)
        if ok and type(t) == "table" and type(t.entries) == "table" and (tonumber(t.v) or 0) == AnnIndex.VERSION then
            return t
        end
    end
    return AnnIndex.new()
end

function AnnIndex.save(sidecar, idx)
    local p = AnnIndex.path(sidecar)
    if not p then return false end
    if #idx.entries == 0 and not idx.pending then
        os.remove(p)
        return true
    end
    return require("ink/storage").writeAtomic(p, Project.encode(idx)) and true or false
end

------------------------------------------------------------------------------
-- Against the ink
------------------------------------------------------------------------------

-- Read the index against the book's items: each annotation keeps only the items
-- still there (one with none left goes), and the items no annotation has are
-- returned. Returns entries (in reading order), missing ({ item, ... }), by_key
-- (key -> item) and whether the index changed.
function AnnIndex.reconcile(idx, items, cache)
    local keys, by_key = AnnIndex.keys(items, cache)
    local used, out, changed = {}, {}, false
    -- annotations split by colour by a test build (marked cg): the whole book is
    -- grouped again by closeness, so the pieces join their neighbours
    for _i, e in ipairs(idx.entries or {}) do
        if e.cg then idx.entries, changed = {}, true; break end
    end
    for _i, e in ipairs(idx.entries or {}) do
        local ks, offs = {}, {}
        for i, k in ipairs(e.keys or {}) do
            if by_key[k] and not used[k] then
                used[k] = true
                ks[#ks + 1] = k
                offs[#offs + 1] = e.offs and e.offs[2 * i - 1] or 0
                offs[#offs + 1] = e.offs and e.offs[2 * i] or 0
            end
        end
        if #ks > 0 then
            if #ks ~= #(e.keys or {}) then e.keys, e.offs, changed = ks, offs, true; e.stale = true end
            out[#out + 1] = e
        else
            changed = true
        end
    end
    local missing = {}
    for i, k in ipairs(keys) do
        if not used[k] then missing[#missing + 1] = items[i] end
    end
    idx.entries = out
    AnnIndex.sort(out)
    return out, missing, by_key, changed
end

-- Reading order: by page, then down the page.
function AnnIndex.sort(entries)
    table.sort(entries, function(a, b)
        local pa, pb = a.page or 0, b.page or 0
        if pa ~= pb then return pa < pb end
        if (a.y or 0) ~= (b.y or 0) then return (a.y or 0) < (b.y or 0) end
        return (a.x or 0) < (b.x or 0)
    end)
end

-- Replace the annotations that have any of the items in `keys` (a set: the items
-- of the pages grouped again) with `fresh`. (By item, not by page: a book laid
-- out again has its ink on other page numbers.)
function AnnIndex.replace(idx, keys, fresh)
    local out = {}
    for _i, e in ipairs(idx.entries) do
        local hit = false
        for _j, k in ipairs(e.keys) do if keys[k] then hit = true; break end end
        if not hit then out[#out + 1] = e end
    end
    for _i, e in ipairs(fresh) do out[#out + 1] = e end
    AnnIndex.sort(out)
    idx.entries = out
end

-- Drop the items with these keys from every annotation (they were erased).
function AnnIndex.dropKeys(idx, gone)
    local out = {}
    for _i, e in ipairs(idx.entries) do
        local ks, offs = {}, {}
        for i, k in ipairs(e.keys) do
            if not gone[k] then
                ks[#ks + 1] = k
                offs[#offs + 1] = e.offs[2 * i - 1]; offs[#offs + 1] = e.offs[2 * i]
            end
        end
        if #ks > 0 then e.keys, e.offs = ks, offs; out[#out + 1] = e end
    end
    idx.entries = out
end

------------------------------------------------------------------------------
-- Finding
------------------------------------------------------------------------------

local function fold(s)
    return (s or ""):lower()
end

-- The annotations that match `f` ({ kind, colour, brush, query }; a colour may be
-- "family:<name>"), in their order.
function AnnIndex.filter(entries, f)
    if not f or (not f.kind and not f.colour and not f.brush and (not f.query or f.query == "")) then return entries end
    local q = f.query and f.query ~= "" and fold(f.query) or nil
    local out = {}
    for _i, e in ipairs(entries) do
        local ok = true
        if f.kind and not AnnIndex.hasKind(e, f.kind) then ok = false end
        if ok and f.brush then
            ok = false
            for _j, b in ipairs(e.brs or {}) do if b == f.brush then ok = true; break end end
        end
        if ok and f.colour then
            ok = false
            for _j, c in ipairs(e.cols or {}) do if AnnIndex.colourIs(c, f.colour) then ok = true; break end end
        end
        if ok and q then
            ok = fold(e.words):find(q, 1, true) ~= nil or fold(e.ch):find(q, 1, true) ~= nil
                or (e.book_title and fold(e.book_title):find(q, 1, true) ~= nil) or false
        end
        if ok then out[#out + 1] = e end
    end
    return out
end

-- How many annotations have each kind, brush and colour: { kinds = { k = n },
-- brushes = { b = n }, cols = { { c, n }, ... } most used first }.
function AnnIndex.counts(entries)
    local kinds, brushes, cols, order = {}, {}, {}, {}
    for _i, e in ipairs(entries) do
        for k in (e.kinds or ""):gmatch("[^,]+") do kinds[k] = (kinds[k] or 0) + 1 end
        for _j, b in ipairs(e.brs or {}) do brushes[b] = (brushes[b] or 0) + 1 end
        for _j, c in ipairs(e.cols or {}) do
            if not cols[c] then cols[c] = 0; order[#order + 1] = c end
            cols[c] = cols[c] + 1
        end
    end
    table.sort(order, function(a, b) if cols[a] ~= cols[b] then return cols[a] > cols[b] end return a < b end)
    local list = {}
    for _i, c in ipairs(order) do list[#list + 1] = { c, cols[c] } end
    return { kinds = kinds, brushes = brushes, cols = list }
end

------------------------------------------------------------------------------
-- Every book with annotations
------------------------------------------------------------------------------

-- { [book path] = { title, authors, n, sidecar, t } }
function AnnIndex.loadRegistry(dir)
    local s = readFile(dir .. "/" .. AnnIndex.REGISTRY)
    if s then
        local ok, t = pcall(Project.decode, s)
        if ok and type(t) == "table" then return t end
    end
    return {}
end

function AnnIndex.saveRegistry(dir, reg)
    return require("ink/storage").writeAtomic(dir .. "/" .. AnnIndex.REGISTRY, Project.encode(reg))
end

-- Note a book's count (0 takes it off the list). Returns whether it changed.
function AnnIndex.note(dir, file, info)
    local reg = AnnIndex.loadRegistry(dir)
    local old = reg[file]
    if (info.n or 0) == 0 then
        if not old then return false end
        reg[file] = nil
    else
        if old and old.n == info.n and old.title == info.title and old.sidecar == info.sidecar then return false end
        reg[file] = { title = info.title, authors = info.authors, n = info.n, sidecar = info.sidecar, t = info.t }
    end
    AnnIndex.saveRegistry(dir, reg)
    return true
end

return AnnIndex
