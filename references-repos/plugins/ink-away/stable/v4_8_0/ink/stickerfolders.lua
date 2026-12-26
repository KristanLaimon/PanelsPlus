--[[
Folders for the reader's own stickers (#91): the folders inside the stickers
folder (see InkAwayView:userStickersDir) hold stickers too, and the sticker
sheet's Mine shows them as tiles to go into. A folder is a plain folder, so one
made on a computer over USB, or in KOReader's file browser, shows up as well.

A place in the stickers folder is `rel`: "" for its top, else a path below it
("Animals", "Animals/Cats"). Plain Lua over ink/storage.lua, so the headless
tests drive it.
]]

local Storage = require("ink/storage")

local Folders = {}

Folders.EXT = { png = true, jpg = true, jpeg = true }

-- The folder at `rel` under `root`.
function Folders.path(root, rel)
    if not rel or rel == "" then return root end
    return Storage.join(root, rel)
end

-- The place above `rel` ("" above a top folder), or nil at the top.
function Folders.up(rel)
    if not rel or rel == "" then return nil end
    return rel:match("^(.*)/[^/]+$") or ""
end

-- The name a folder or sticker is shown under.
function Folders.label(rel)
    return (rel or ""):match("([^/]+)$") or ""
end

-- A folder name from what was typed: no slashes, no leading dots, trimmed; nil
-- when nothing is left.
function Folders.cleanName(text)
    local name = tostring(text or ""):gsub("[/\\]", " "):gsub("^[%s%.]+", ""):gsub("%s+$", "")
    return name ~= "" and name or nil
end

-- What is at `rel`: its folders { { name, rel } } and its stickers
-- { { kind = "user", path, name } }, each in name order.
function Folders.list(root, rel)
    local folders, files = {}, {}
    if not root then return folders, files end
    for _i, e in ipairs(Storage.list(Folders.path(root, rel))) do
        if e.mode == "directory" then
            if e.name:sub(1, 1) ~= "." then
                folders[#folders + 1] = { name = e.name, rel = (rel and rel ~= "") and (rel .. "/" .. e.name) or e.name }
            end
        elseif e.mode == "file" then
            local ext = e.name:match("%.(%w+)$")
            if ext and Folders.EXT[ext:lower()] then files[#files + 1] = { kind = "user", path = e.path, name = e.name } end
        end
    end
    local function byName(a, b) return a.name:lower() < b.name:lower() end
    table.sort(folders, byName)
    table.sort(files, byName)
    return folders, files
end

-- Every folder under `root`, depth first in name order: { { name, rel } }.
function Folders.all(root)
    local out = {}
    local function walk(rel)
        local folders = Folders.list(root, rel)
        for _i, f in ipairs(folders) do
            out[#out + 1] = f
            walk(f.rel)
        end
    end
    if root then walk("") end
    return out
end

-- A new folder `name` at `rel`. Returns its rel, or nil and why ("name",
-- "exists" or "failed").
function Folders.make(root, rel, name)
    name = Folders.cleanName(name)
    if not name then return nil, "name" end
    local new = (rel and rel ~= "") and (rel .. "/" .. name) or name
    local p = Folders.path(root, new)
    if Storage.exists(p) then return nil, "exists" end
    if not Storage.ensureDir(p) then return nil, "failed" end
    return new
end

-- A path in `dir` for a file called `name` that nothing uses yet.
local function freeIn(dir, name)
    local stem, ext = name:match("^(.*)%.([^.]+)$")
    if not stem then stem, ext = name, "png" end
    return Storage.uniquePath(dir, stem, ext)
end

-- Move the sticker at `path` into the folder at `rel`. Returns its new path, or nil.
function Folders.move(root, path, rel)
    local dir = Folders.path(root, rel)
    if Storage.dirName(path) == dir then return path end
    local dest = freeIn(dir, Storage.baseName(path))
    if not os.rename(path, dest) then return nil end
    return dest
end

-- Rename the folder at `rel` to `name`. Returns its new rel, or nil and why.
function Folders.rename(root, rel, name)
    name = Folders.cleanName(name)
    if not name then return nil, "name" end
    local up = Folders.up(rel) or ""
    local new = up ~= "" and (up .. "/" .. name) or name
    if new == rel then return rel end
    if Storage.exists(Folders.path(root, new)) then return nil, "exists" end
    if not os.rename(Folders.path(root, rel), Folders.path(root, new)) then return nil, "failed" end
    return new
end

-- Take the folder at `rel` away, its stickers and folders kept: they go to the
-- place above it. Returns whether it went.
function Folders.remove(root, rel)
    local up = Folders.up(rel)
    if not up then return false end
    local dir = Folders.path(root, rel)
    local folders, files = Folders.list(root, rel)
    for _i, f in ipairs(files) do Folders.move(root, f.path, up) end
    for _i, f in ipairs(folders) do
        local dest = Folders.path(root, up ~= "" and (up .. "/" .. f.name) or f.name)
        if Storage.exists(dest) then
            -- (a folder of that name is there already: what is in this one goes into it)
            local _ff, inner = Folders.list(root, f.rel)
            for _j, s in ipairs(inner) do Folders.move(root, s.path, (up ~= "" and (up .. "/") or "") .. f.name) end
            Folders.remove(root, f.rel)
        else
            os.rename(Folders.path(root, f.rel), dest)
        end
    end
    -- anything else left in it (not a sticker) stays, and so does the folder then
    os.remove(dir)
    return not Storage.exists(dir)
end

return Folders
