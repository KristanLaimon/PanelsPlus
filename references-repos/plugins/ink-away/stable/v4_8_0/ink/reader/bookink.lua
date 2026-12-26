--[[
A book's ink, kept as inkaway.lua in the book's own KOReader folder: the same
".sdr" folder as the reader's settings for the book, wherever the "Book metadata
location" setting puts it (next to the book, in KOReader's docsettings folder,
or by the book's hash). { version, items = { { op, a }, ... }, notes, rooms,
rooms_off, rooms_ready, room_marks, exact_marks, hl_notes } (see ink/reader/place.lua for the items; notes is the path of the
book's notebook, see ink/reader/booknotes.lua; rooms the space made in its text and
rooms_off whether it is hidden, rooms_ready whether the book is laid out with the
markers its exact rooms need, see ink/reader/rooms.lua, and room_marks 2 when
inline elements carry them too; exact_marks the words wrapped in the book's edited copy
for Make room on exact lines, see ink/reader/exactbook.lua; hl_notes the reader's
highlights that have a handwritten note in the book's notes, by their date and time,
with the KOReader note Ink Away gave them, see ink/reader/hlnotes.lua; board is the
path of the book's board and board_marks its passages pinned there, see ink/board/book.lua).

The folder is KOReader's. Ink Away only adds its own file to it and never
touches the reader's files, so a book that already has a folder keeps
everything in it. The previous copy is kept as inkaway.lua.old (as KOReader
keeps its own), and a new one is written through a temporary file, so neither a
power cut nor a damaged file loses the ink: a file that cannot be read is
copied to inkaway.lua.unreadable first, and that copy is never written over.
A new text that would not load is never written over the last one (it is kept as
inkaway.lua.rejected). A file from a newer Ink
Away is shown but not changed.

KOReader moves, copies and deletes the folder's own files with the book, but
not a plugin's (DocSettings.updateLocation). BookInk.installFollow makes the ink
follow the book through those too, and BookInk.locate brings it back beside the
reader's settings when they moved some other way (the location setting
changed), so no stray folder is left behind.
]]

local Project = require("ink/project")
local Rooms = require("ink/reader/rooms")
local Storage = require("ink/storage")
local logger = require("logger")

local BookInk = {}

BookInk.FILE = "inkaway.lua"
BookInk.VERSION = 1
-- A book with words wrapped for exact room is written as version 2, which an older
-- Ink Away shows but does not change (it would write the file without the marks,
-- and every place the marks moved would be lost): this one reads both.
BookInk.VERSION_EXACT = 2
BookInk.READS = 2
-- Pictures placed on the book are kept beside its ink, in this folder, and its
-- ink names them "@book/<file>" (see BookInk.keepPicture).
BookInk.PICTURES = "inkaway-pictures"
-- On disk each one ends in this, after its own name: Kobo's software imports
-- every .png and .jpg it finds as a book, and the book's folder (<book>.sdr) is
-- not hidden, so a picture named as it is showed up in Kobo's library. The ink
-- and the cloud still name it as it was ("@book/<file>.png").
BookInk.PICTURE_SUFFIX = ".inkaway"
local BOOK_REF = "@book/"

local SUFFIXES = { "", ".old" }

function BookInk.new()
    return { version = BookInk.VERSION, items = {} }
end

-- The file for a sidecar folder.
function BookInk.path(sidecar_dir)
    return sidecar_dir and sidecar_dir ~= "" and (sidecar_dir .. "/" .. BookInk.FILE) or nil
end

local function isFile(p)
    if not p then return false end
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok and lfs then return lfs.attributes(p, "mode") == "file" end
    return Storage.exists(p)
end

-- Is there ink (or its backup) in this folder?
function BookInk.exists(sidecar_dir)
    local p = BookInk.path(sidecar_dir)
    return p ~= nil and (isFile(p) or isFile(p .. ".old"))
end

-- Is there ink put aside as unreadable in this folder? BookInk.load brings back
-- what can be read now.
function BookInk.hasAside(sidecar_dir)
    local p = BookInk.path(sidecar_dir)
    if not p then return false end
    return isFile(p .. ".unreadable") or isFile(p .. ".unreadable.2") or isFile(p .. ".unreadable.3")
end

local function readFile(p)
    local f = io.open(p, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- Up to 4.7.2 a book whose head (marks, rooms...) was big enough to be split had
-- the last ")" of the head cut off where the items were joined on (#129). Nothing
-- else was wrong with the file, so both halves are read on their own. A string in
-- the file cannot hold this text: its quotes are written escaped.
local CUT = 'return t end)(["items"]='
local CUT_HEAD = "return t end)("

local function repair(s)
    local a, b = s:find(CUT, 1, true)
    if not a or s:sub(-2) ~= ",}" then return nil end
    local head = Project.decode(s:sub(1, a + #CUT_HEAD - 1) .. ")")
    local items = Project.decode("return " .. s:sub(b + 1, -3))
    if type(head) ~= "table" or type(items) ~= "table" then return nil end
    head.items = items
    return head
end

-- The file's data, and whether it had to be repaired; nil when it is not a book's ink.
local function decode(s)
    local ok, data = pcall(Project.decode, s)
    local repaired = false
    if not (ok and type(data) == "table") then
        ok, data = pcall(repair, s)
        repaired = ok and data ~= nil
    end
    if ok and type(data) == "table" and type(data.items) == "table" then
        -- (a room this version cannot read is left out, not an error)
        if data.rooms ~= nil then
            local rooms = {}
            if type(data.rooms) == "table" then
                for _i, r in ipairs(data.rooms) do if Rooms.valid(r) then rooms[#rooms + 1] = r end end
            end
            data.rooms = #rooms > 0 and rooms or nil
        end
        return data, repaired
    end
end

-- Make the folder and any missing parents (the docsettings location mirrors
-- the whole path of the book).
local function makePath(dir)
    local ok, util = pcall(require, "util")
    if ok and util and util.makePath then pcall(util.makePath, dir) end
    if Storage.ensureDir(dir) then return true end
    local parent = dir:match("^(.+)/[^/]+$")
    if parent and parent ~= dir then makePath(parent) end
    return Storage.ensureDir(dir)
end

-- `v` written with its keys in order: the same ink gives the same text however
-- its tables were built (Project writes keys in whatever order pairs gives, which
-- changes from one save to the next, so its text cannot tell two strokes apart).
local function canon(v, out)
    if type(v) ~= "table" then out[#out + 1] = Project.raw(v); return end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then return a < b end
        return type(a) == "number"
    end)
    out[#out + 1] = "{"
    for _i, k in ipairs(keys) do
        out[#out + 1] = tostring(k) .. "="
        canon(v[k], out)
        out[#out + 1] = ","
    end
    out[#out + 1] = "}"
end
local function same(v)
    local out = {}
    canon(v, out)
    return table.concat(out)
end
BookInk.key = same

-- The files beside `p` named p.<kind>, p.<kind>.2...: a list of { path, n }.
local function numbered(p, kind)
    local out, missing = {}, 0
    for n = 1, 50 do
        local path = p .. "." .. kind .. (n == 1 and "" or ("." .. n))
        if isFile(path) then out[#out + 1], missing = { path = path, n = n }, 0
        else
            missing = missing + 1
            if missing >= 3 then break end   -- (names are taken lowest first)
        end
    end
    return out
end

-- The first free such name.
local function freeName(p, kind)
    local path, n = p .. "." .. kind, 1
    while isFile(path) do n = n + 1; path = p .. "." .. kind .. "." .. n end
    return path
end

-- Keep a copy of the file at `from`, whose text is `s`, as p.<kind> (once: not
-- again when one of them already holds the same). Returns whether there is one.
local function keepCopy(p, kind, s)
    for _i, f in ipairs(numbered(p, kind)) do
        if readFile(f.path) == s then return true end
    end
    local path = freeName(p, kind)
    local ok = Storage.writeAtomic(path, s)
    if ok then logger.warn("Ink Away: a copy of the book's ink is kept as", path) end
    return ok and true or false
end

local FIELDS = { "notes", "rooms", "rooms_off", "rooms_ready", "room_marks", "exact_marks", "hl_notes", "board",
    "board_marks" }

-- Is nearly all of `old`'s ink in `data` already (then it is an earlier state of
-- the same ink, or was brought back by hand, and joining it would bring back
-- strokes erased or moved since)? Strokes are compared without their place in the
-- book, which making room changes.
local HAVE_IT = 0.9
local function already(data, old)
    if #old.items == 0 or #data.items == 0 then return false end
    local have = {}
    for _i, it in ipairs(data.items) do
        local k = same(it.op)
        have[k] = (have[k] or 0) + 1
    end
    local found = 0
    for _i, it in ipairs(old.items) do
        local k = same(it.op)
        if (have[k] or 0) > 0 then have[k] = have[k] - 1; found = found + 1 end
    end
    return found >= HAVE_IT * #old.items
end

-- Ink set aside as unreadable (inkaway.lua.unreadable, .2...) that can be read
-- now, brought back into `data`: up to 4.5.2 ink past LuaJIT's limit of 65536
-- constants could not be read (#92), and up to 4.7.2 a file with a big head was
-- written broken (#129). The newest is looked at first. The ink an older one has
-- and `data` lacks goes before the ink drawn since. Returns how many items came
-- back, and the files read, which the caller renames once `data` is saved.
local function recoverAside(p, data)
    local found = {}
    for _i, f in ipairs(numbered(p, "unreadable")) do
        local s = readFile(f.path)
        local old = s and decode(s)
        if old and (tonumber(old.version) or 1) <= BookInk.READS then
            f.data, f.mtime = old, Storage.mtime(f.path) or 0
            found[#found + 1] = f
        end
    end
    table.sort(found, function(a, b)
        if a.mtime ~= b.mtime then return a.mtime > b.mtime end
        return a.n < b.n
    end)
    local back = 0
    for i, f in ipairs(found) do
        local old = f.data
        local new_ink = not already(data, old)
        if new_ink then
            local seen = {}
            for _j, it in ipairs(data.items) do seen[same(it)] = true end
            local earlier = {}
            for _j, it in ipairs(old.items) do
                if not seen[same(it)] then earlier[#earlier + 1] = it end
            end
            back = back + #earlier
            for _j, it in ipairs(data.items) do earlier[#earlier + 1] = it end
            data.items = earlier
            if old.rooms then data.rooms = Rooms.merge(data.rooms, old.rooms) end
            if old.exact_marks then data.exact_marks = BookInk.mergeExact(old.exact_marks, data.exact_marks) end
            if old.hl_notes then data.hl_notes = BookInk.mergeMarks(old.hl_notes, data.hl_notes) end
        end
        -- (an older state of the same ink fills nothing: a room removed since stays removed)
        if new_ink or i == 1 then
            for _j, k in ipairs(FIELDS) do
                if data[k] == nil then data[k] = old[k] end
            end
        end
    end
    return back, found
end

-- The book's ink, or a fresh, empty one. A repaired file and ink brought back are
-- written at once.
function BookInk.load(sidecar_dir)
    local p = BookInk.path(sidecar_dir)
    if not p then return BookInk.new() end
    local data = BookInk.loadOnly(p)
    if data.read_only then return data end
    local ok, back, found = pcall(recoverAside, p, data)
    if not ok then
        logger.warn("Ink Away: could not bring back the ink put aside:", back)
        back, found = 0, {}
    end
    if #found > 0 or data.repaired then
        if back > 0 then data.recovered = back end
        local sok, saved = pcall(BookInk.save, sidecar_dir, data)
        if sok and saved then
            -- (only now: until it is saved, the files put aside are the ink)
            for _i, f in ipairs(found) do
                local kept = freeName(p, "recovered")
                os.rename(f.path, kept)
                logger.info("Ink Away: the book's ink put aside earlier is back:", f.path, "kept as", kept)
            end
            data.repaired = nil
        end
    end
    return data
end

-- The ink from its file, else the backup, changing nothing; a fresh one when
-- neither reads. Also returns the files there that could not be read or had to be
-- repaired: { { path, text, repaired } }.
function BookInk.read(p)
    local bad = {}
    for _i, sfx in ipairs(SUFFIXES) do
        local s = readFile(p .. sfx)
        if s then
            local data, repaired = decode(s)
            if repaired or not data then bad[#bad + 1] = { path = p .. sfx, text = s, repaired = repaired } end
            if data then
                if (tonumber(data.version) or 1) > BookInk.READS then data.read_only = true end
                if repaired then data.repaired = true end
                return data, bad
            end
        end
    end
    return BookInk.new(), bad
end

-- The same, with a copy kept of every file that did not read as it is, so the
-- next save cannot lose it. The file itself stays where it is (a missing one
-- would look deleted to the cloud sync). `unreadable` on the result is the copy's
-- folder when ink could not be read; if no copy can be made, nothing may be saved.
function BookInk.loadOnly(p)
    local data, bad = BookInk.read(p)
    for _i, b in ipairs(bad) do
        if not data.read_only then
            local kept = keepCopy(p, b.repaired and "recovered" or "unreadable", b.text)
            if not kept then data.read_only = true end
            if not b.repaired then data.unreadable = p:match("^(.*)/") or p end
        end
    end
    return data
end

-- Each item's text in the file, kept while the item lives: an item never
-- changes once made (an edit makes a new one), so saving writes out only the
-- items that are new since the last save.
local item_text = setmetatable({}, { __mode = "k" })
local item_cost = setmetatable({}, { __mode = "k" })
local function itemText(item)
    local s = item_text[item]
    if not s then
        s = Project.encode(item):sub(8)   -- without "return "
        item_text[item] = s
        item_cost[item] = Project.cost(s)
    end
    return s, item_cost[item]
end

-- The file's text: the head, then the items from their kept text. Returns it, and
-- whether it was split (see Project.assemble).
local function encode(data)
    local rooms = data.rooms and #data.rooms > 0 and data.rooms or nil
    local head = {
        version = (data.exact_marks and #data.exact_marks > 0) and BookInk.VERSION_EXACT or BookInk.VERSION, notes = data.notes, rooms = rooms,
        rooms_off = rooms and data.rooms_off or nil, rooms_ready = data.rooms_ready or nil,
        room_marks = data.rooms_ready and data.room_marks or nil,
        exact_marks = data.exact_marks and #data.exact_marks > 0 and data.exact_marks or nil,
        hl_notes = data.hl_notes and next(data.hl_notes) and data.hl_notes or nil,
        board = data.board, board_marks = data.board_marks and #data.board_marks > 0 and data.board_marks or nil }
    local parts, costs = {}, {}
    for i, item in ipairs(data.items) do parts[i], costs[i] = itemText(item) end
    return Project.assemble(head, "items", parts, costs)
end
function BookInk.encode(data) return (encode(data)) end

-- Is the file at `path` a book's ink this version can read (for the cloud sync)?
function BookInk.valid(path)
    local s = readFile(path)
    local data = s and decode(s)
    if not data then return false, "not a book's ink" end
    return true
end

-- The words wrapped in the book's edited copy (see ink/reader/exactbook.lua) of
-- two copies of its ink: every mark of both, once, by its id.
function BookInk.mergeExact(a, b)
    local out, seen = {}, {}
    for _i, list in ipairs({ a or {}, b or {} }) do
        for _j, m in ipairs(list) do
            if type(m) == "table" and m.id and not seen[m.id] then
                seen[m.id] = true
                out[#out + 1] = m
            end
        end
    end
    return #out > 0 and out or nil
end

-- Only the words wrapped in the book's edited copy, from the head of its ink file
-- (read before the book opens, so it must not read the strokes after it), or nil.
function BookInk.peekMarks(sidecar_dir)
    local p = BookInk.path(sidecar_dir)
    if not p then return nil end
    for _i, sfx in ipairs(SUFFIXES) do
        local f = io.open(p .. sfx, "rb")
        if f then
            local head = ""
            while true do
                local chunk = f:read(16384)
                if not chunk then break end
                head = head .. chunk
                if head:find('["items"]=', 1, true) then break end
            end
            f:close()
            local cut = head:find('["items"]=', 1, true)
            if cut then
                local top = head:sub(1, cut - 1)
                -- (#129: a cut head is a whole expression once its ")" is back)
                local whole = top:sub(-#CUT_HEAD) == CUT_HEAD and (top .. ")") or (top .. '["items"]={},}')
                local ok, data = pcall(Project.decode, whole)
                if ok and type(data) == "table" and type(data.exact_marks) == "table" then
                    return #data.exact_marks > 0 and data.exact_marks or nil
                end
                return nil
            end
        end
    end
    return nil
end

-- The highlights with a handwritten note in both copies (dt -> its KOReader note).
function BookInk.mergeMarks(a, b)
    local out
    for _i, t in ipairs({ a, b }) do
        if type(t) == "table" then
            for k, v in pairs(t) do out = out or {}; out[k] = v end
        end
    end
    return out
end

-- Two copies of a book's ink in one (for the cloud sync, when two readers drew on
-- the same book while apart): the items of the first file, then those only the
-- second has. Nothing is left out; a stroke erased on one reader and not on the
-- other comes back. Returns the file's text, or nil if either cannot be read or
-- is from a newer Ink Away.
function BookInk.merge(first_path, second_path)
    local a_text, b_text = readFile(first_path), readFile(second_path)
    local a, b = a_text and decode(a_text), b_text and decode(b_text)
    if not (a and b) or (tonumber(a.version) or 1) > BookInk.READS or (tonumber(b.version) or 1) > BookInk.READS then
        return nil
    end
    local seen, items = {}, {}
    for _i, it in ipairs(b.items) do
        items[#items + 1] = it
        seen[BookInk.key(it)] = true
    end
    for _i, it in ipairs(a.items) do
        local t = BookInk.key(it)
        if not seen[t] then
            items[#items + 1] = it
            seen[t] = true
        end
    end
    return BookInk.encode({ items = items, notes = b.notes or a.notes, rooms = Rooms.merge(b.rooms, a.rooms),
        rooms_off = b.rooms_off, rooms_ready = (a.rooms_ready or b.rooms_ready) or nil,
        room_marks = math.max(a.room_marks or 0, b.room_marks or 0) > 0 and math.max(a.room_marks or 0, b.room_marks or 0) or nil,
        exact_marks = BookInk.mergeExact(b.exact_marks, a.exact_marks),
        hl_notes = BookInk.mergeMarks(a.hl_notes, b.hl_notes),
        board = b.board or a.board, board_marks = b.board and b.board_marks or a.board_marks })
end

-- Is there anything to keep: ink, book notes, a board, room made in the text, the
-- markers the book was laid out with for rooms (it keeps them once it had one:
-- see ink/reader/rooms.lua), or highlights with a handwritten note?
function BookInk.empty(data)
    return #data.items == 0 and not data.notes and not data.board and not (data.rooms and #data.rooms > 0) and not data.rooms_ready
        and not (data.hl_notes and next(data.hl_notes)) and not (data.exact_marks and #data.exact_marks > 0)
end

-- Keep it. One with no ink, no book notes, no board and no room removes the files, so such
-- a book leaves none. Returns whether it is kept, and "encode" when its text would
-- not load (then the file and its backup are left as they were).
function BookInk.save(sidecar_dir, data)
    local p = BookInk.path(sidecar_dir)
    if not p or data.read_only then return false end
    if BookInk.empty(data) then
        -- (nothing was read: the file stays, so it does not look deleted to the cloud sync)
        if data.unreadable then return true end
        os.remove(p)
        os.remove(p .. ".old")
        return true
    end
    if not makePath(sidecar_dir) then return false end
    local text, split = encode(data)
    -- a split file is checked before it takes the last one's place (#129)
    if split and not Project.loads(text) then
        logger.warn("Ink Away: the book's ink would not load once written, kept as", p .. ".rejected")
        Storage.writeAtomic(p .. ".rejected", text)
        return false, "encode"
    end
    if isFile(p) then
        os.remove(p .. ".old")
        os.rename(p, p .. ".old")
    end
    local ok = Storage.writeAtomic(p, text)
    if not ok and isFile(p .. ".old") and not isFile(p) then os.rename(p .. ".old", p) end
    return ok and true or false
end

-- Keep it in the first of `dirs` that takes it. Returns that folder, or nil and
-- why (see BookInk.save).
function BookInk.saveAny(dirs, data)
    for _i, dir in ipairs(dirs) do
        local ok, kept, why = pcall(BookInk.save, dir, data)
        if ok and kept then return dir end
        if ok and why == "encode" then return nil, why end
    end
    return nil
end

------------------------------------------------------------------------------
-- Where the folder is
------------------------------------------------------------------------------

local function docSettings()
    local ok, DocSettings = pcall(require, "docsettings")
    return ok and DocSettings or nil
end

-- The folders the book's ink belongs in, best first: where KOReader keeps the
-- book's settings now, or for a book never opened where it will (next to the
-- book first, KOReader's docsettings folder if the book's storage is
-- read-only), as KOReader places its custom covers.
function BookInk.dirsFor(doc_path)
    local DocSettings = docSettings()
    if not (DocSettings and doc_path) then return {} end
    if DocSettings.getCustomLocationCandidates then
        local ok, c = pcall(DocSettings.getCustomLocationCandidates, DocSettings, doc_path)
        if ok and type(c) == "table" and c[1] then return c end
    end
    local ok, d = pcall(DocSettings.getSidecarDir, DocSettings, doc_path)
    return ok and d and d ~= "" and { d } or {}
end

-- Every folder KOReader may have kept the book's settings in, whatever the
-- location setting was then.
function BookInk.allDirsFor(doc_path)
    local DocSettings = docSettings()
    if not (DocSettings and doc_path) then return {} end
    local locs = { "doc", "dir" }
    local hok, hash = pcall(function() return DocSettings.isHashLocationEnabled() end)
    if hok and hash then locs[#locs + 1] = "hash" end
    local out, seen = {}, {}
    for _i, loc in ipairs(locs) do
        local ok, d = pcall(DocSettings.getSidecarDir, DocSettings, doc_path, loc)
        if ok and d and d ~= "" and not seen[d] then seen[d] = true; out[#out + 1] = d end
    end
    return out
end

-- The folder holding the book's ink now, or nil.
function BookInk.find(doc_path)
    for _i, d in ipairs(BookInk.dirsFor(doc_path)) do
        if BookInk.exists(d) then return d end
    end
    for _i, d in ipairs(BookInk.allDirsFor(doc_path)) do
        if BookInk.exists(d) then return d end
    end
end

-- Remove the folder if nothing is left in it, as KOReader tidies its own.
local function tidy(dir)
    local DocSettings = docSettings()
    if DocSettings and DocSettings.removeSidecarDir then pcall(DocSettings.removeSidecarDir, dir)
    else pcall(os.remove, dir) end
end

-- Two ink files as one: every item and room of both, once.
local function merge(into, from)
    local seen = {}
    for _i, item in ipairs(into.items) do seen[BookInk.key(item)] = true end
    for _i, item in ipairs(from.items) do
        if not seen[BookInk.key(item)] then into.items[#into.items + 1] = item end
    end
    if from.rooms then into.rooms = Rooms.merge(into.rooms, from.rooms) end
    if from.rooms_ready then into.rooms_ready = true end
    if (from.room_marks or 0) > (into.room_marks or 0) then into.room_marks = from.room_marks end
    into.hl_notes = BookInk.mergeMarks(into.hl_notes, from.hl_notes)
    into.exact_marks = BookInk.mergeExact(into.exact_marks, from.exact_marks)
    if not into.board then into.board, into.board_marks = from.board, from.board_marks end
    return into
end

------------------------------------------------------------------------------
-- Pictures
------------------------------------------------------------------------------

-- The book's picture folder.
function BookInk.picturesDir(sidecar_dir)
    return sidecar_dir .. "/" .. BookInk.PICTURES
end

-- A picture's file name on disk, from the name its ink gives it, and back.
function BookInk.diskName(name) return name .. BookInk.PICTURE_SUFFIX end
function BookInk.inkName(disk_name)
    local sfx = BookInk.PICTURE_SUFFIX
    if disk_name:sub(-#sfx) == sfx then return disk_name:sub(1, -#sfx - 1) end
    return disk_name   -- (as an earlier Ink Away kept it)
end

-- Give the pictures an earlier Ink Away kept under their own names (a .png, a
-- .jpg) their name on disk, so Kobo's library no longer lists them (it drops a
-- book whose file is gone at its next look). Their ink is unchanged. Returns
-- how many were renamed.
function BookInk.hidePictures(sidecar_dir)
    if not sidecar_dir then return 0 end
    local dir = BookInk.picturesDir(sidecar_dir)
    if not Storage.isDir(dir) then return 0 end
    local n = 0
    for _i, e in ipairs(Storage.list(dir)) do
        if e.mode == "file" and BookInk.inkName(e.name) == e.name then
            local to = dir .. "/" .. BookInk.diskName(e.name)
            if isFile(to) then os.remove(e.path)   -- (both: the hidden one is the same picture)
            elseif os.rename(e.path, to) then n = n + 1 end
        end
    end
    if n > 0 then logger.info("Ink Away: pictures of the book renamed out of Kobo's library:", n) end
    return n
end

-- A picture's file name in the book's folder: named by its content, so a
-- picture placed twice is kept once.
local function pictureName(path)
    local ext = (path:match("%.([%w]+)$") or "png"):lower()
    local ok, util = pcall(require, "util")
    local md5 = ok and util and util.partialMD5 and util.partialMD5(path)
    if md5 then return md5 .. "." .. ext end
    local f = io.open(path, "rb")
    local size = f and f:seek("end") or 0
    if f then f:close() end
    local stem = (path:match("([^/]+)%.[^./]*$") or "picture"):gsub("[^%w%-_]", "_")
    return string.format("%s-%d.%s", stem, size, ext)
end

-- Keep a picture with the book: copied into its folder (once), and named as
-- the book's ink names it ("@book/<file>"). A picture already there, or one
-- that cannot be copied, keeps its path.
function BookInk.keepPicture(sidecar_dir, path)
    if type(path) ~= "string" or not sidecar_dir or path:sub(1, #BOOK_REF) == BOOK_REF then return path end
    local dir = BookInk.picturesDir(sidecar_dir)
    if path:sub(1, #dir + 1) == dir .. "/" then return BOOK_REF .. BookInk.inkName(path:sub(#dir + 2)) end
    local name = pictureName(path)
    local dst = dir .. "/" .. BookInk.diskName(name)
    if not isFile(dst) then
        local old = dir .. "/" .. name   -- kept by an earlier Ink Away under its own name
        if isFile(old) then
            if not os.rename(old, dst) then return BOOK_REF .. name end
        elseif not (makePath(dir) and Storage.copyFile(path, dst)) then
            return path
        end
    end
    return BOOK_REF .. name
end

-- A picture's path on disk, from the book's ink's name for it.
function BookInk.picturePath(sidecar_dir, path)
    if type(path) == "string" and sidecar_dir and path:sub(1, #BOOK_REF) == BOOK_REF then
        local base = BookInk.picturesDir(sidecar_dir) .. "/" .. path:sub(#BOOK_REF + 1)
        local disk = BookInk.diskName(base)
        -- (one an earlier Ink Away kept, not renamed yet: see hidePictures)
        if not isFile(disk) and isFile(base) then return base end
        return disk
    end
    return path
end

-- Remove the book's pictures its ink no longer shows (and the folder, if
-- that leaves it empty).
function BookInk.prunePictures(sidecar_dir, items)
    if not sidecar_dir then return end
    -- (ink put aside may show pictures the current ink does not: all are kept)
    if BookInk.hasAside(sidecar_dir) then return end
    local dir = BookInk.picturesDir(sidecar_dir)
    if not Storage.isDir(dir) then return end
    local used = {}
    for _i, it in ipairs(items or {}) do
        local p = it.op and it.op.kind == "image" and it.op.path
        if type(p) == "string" and p:sub(1, #BOOK_REF) == BOOK_REF then used[p:sub(#BOOK_REF + 1)] = true end
    end
    for _i, e in ipairs(Storage.list(dir)) do
        if e.mode == "file" and not used[BookInk.inkName(e.name)] then os.remove(e.path) end
    end
    pcall(os.remove, dir)   -- only when empty
end

-- Move (or copy) the picture folder from one book folder to another.
local function transferPictures(src, dst, copy)
    local from, to = BookInk.picturesDir(src), BookInk.picturesDir(dst)
    if not Storage.isDir(from) then return end
    if not copy and not Storage.isDir(to) and os.rename(from, to) then return end
    makePath(to)
    for _i, e in ipairs(Storage.list(from)) do
        if e.mode == "file" then
            local target = to .. "/" .. e.name
            if not isFile(target) then
                local moved = not copy and os.rename(e.path, target)
                if not moved then Storage.copyFile(e.path, target) end
            end
            if not copy then os.remove(e.path) end
        end
    end
    if not copy then pcall(os.remove, from) end
end

-- The copies kept beside the ink (set aside, recovered, rejected) go with it, so
-- none is left behind, or comes back after its ink was taken away.
local function transferCopies(src, dst, copy)
    local from, to = BookInk.path(src), BookInk.path(dst)
    for _i, kind in ipairs({ "unreadable", "recovered", "rejected" }) do
        for _j, f in ipairs(numbered(from, kind)) do
            local target = freeName(to, kind)
            if makePath(dst) then
                local moved = not copy and os.rename(f.path, target)
                if not moved and Storage.copyFile(f.path, target) and not copy then os.remove(f.path) end
            end
        end
    end
end

-- Bring the ink in folder `src` to folder `dst` (a copy when `copy`). Ink
-- already in `dst` is kept, the two put together. Returns whether it is there.
function BookInk.transfer(src, dst, copy)
    if src == dst then return true end
    transferPictures(src, dst, copy)
    if BookInk.exists(dst) then
        local into, from = BookInk.load(dst), BookInk.load(src)
        if into.read_only or from.read_only then return false end
        if not BookInk.save(dst, merge(into, from)) then return false end
    else
        if not makePath(dst) then return false end
        for _i, sfx in ipairs(SUFFIXES) do
            local a, b = BookInk.path(src) .. sfx, BookInk.path(dst) .. sfx
            if isFile(a) then
                local moved = not copy and os.rename(a, b)
                if not moved and not Storage.copyFile(a, b) then return false end
            end
        end
    end
    transferCopies(src, dst, copy)
    if not copy then
        for _i, sfx in ipairs(SUFFIXES) do os.remove(BookInk.path(src) .. sfx) end
        tidy(src)
    end
    return true
end

-- Where the book's ink is kept: { dir = <folder>, dirs = <folders to try> }.
-- Ink left in another of the book's folders (the location setting was changed
-- since) is brought beside the reader's settings first.
function BookInk.locate(doc_path)
    local dirs = BookInk.dirsFor(doc_path)
    for _i, d in ipairs(dirs) do
        if BookInk.exists(d) then return { dir = d, dirs = dirs } end
    end
    -- (only ink an earlier version put aside: there, where load brings it back)
    for _i, d in ipairs(dirs) do
        if BookInk.hasAside(d) then return { dir = d, dirs = dirs } end
    end
    local have = BookInk.find(doc_path)
    if have then
        for _i, d in ipairs(dirs) do
            if BookInk.transfer(have, d, false) then return { dir = d, dirs = dirs } end
        end
        return { dir = have, dirs = dirs }
    end
    -- (only ink put aside, in a folder the reader no longer uses for this book)
    for _i, d in ipairs(BookInk.allDirsFor(doc_path)) do
        if BookInk.hasAside(d) and dirs[1] then
            BookInk.transfer(d, dirs[1], false)
            break
        end
    end
    return { dir = dirs[1], dirs = dirs }
end

-- Ink follows its book when KOReader moves, renames, copies or deletes it (the
-- file browser, "Move book metadata"...). Once per KOReader run.
-- The ink in folder `src` of the book at `doc_path`, which is being deleted,
-- into the trash of Ink Away's library, under the book's title. Returns
-- whether it went.
function BookInk.trashDeleted(src, doc_path)
    local G = rawget(_G, "G_reader_settings")
    local root = require("ink/library").root(G and G:readSetting("inkaway_library_dir"))
    if not root then return false end
    local name
    pcall(function()
        local props = docSettings():open(doc_path):readSetting("doc_props")
        name = props and props.title
    end)
    if not name or name == "" then name = Storage.stem(doc_path) end
    return require("ink/trash").putBookInk(root, src, { name = name, book = doc_path, gone = true }) ~= nil
end

function BookInk.installFollow()
    local DocSettings = docSettings()
    if not (DocSettings and DocSettings.updateLocation) or DocSettings._inkaway_follows then return end
    DocSettings._inkaway_follows = true
    local orig = DocSettings.updateLocation
    DocSettings.updateLocation = function(doc_path, new_doc_path, copy)
        local src
        pcall(function() src = BookInk.find(doc_path) end)
        -- deleted: the ink (and its pictures) wait in Ink Away's trash, taken
        -- out before KOReader removes the book's folder; gone with the book only
        -- if the trash can't take them
        if src and not new_doc_path then
            local ok, kept = pcall(BookInk.trashDeleted, src, doc_path)
            if not (ok and kept) then
                if not ok then logger.warn("Ink Away: the book's ink could not go to the trash:", kept) end
                for _i, sfx in ipairs(SUFFIXES) do os.remove(BookInk.path(src) .. sfx) end
                BookInk.prunePictures(src, {})
            end
        end
        local r = { orig(doc_path, new_doc_path, copy) }
        if src and new_doc_path then
            local ok, err = pcall(function()
                for _i, d in ipairs(BookInk.dirsFor(new_doc_path)) do
                    if BookInk.transfer(src, d, copy) then return end
                end
            end)
            if not ok then logger.warn("Ink Away: the book's ink could not follow it:", err) end
        end
        return unpack(r)
    end
end

return BookInk
