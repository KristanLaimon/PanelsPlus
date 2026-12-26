--[[
A book's board as a file: an ordinary Ink Away file in the library's "Boards"
folder, named after the book (see ink/board/model.lua for what is in it). Its
first bytes say what it is and which book it belongs to, so looking through the
library for a book's boards reads a little of each file.
]]

local BookNotes = require("ink/reader/booknotes")
local Library = require("ink/library")
local Model = require("ink/board/model")
local Project = require("ink/project")
local Search = require("ink/search")
local Storage = require("ink/storage")

local File = {}

File.FOLDER = "Boards"
local HEAD = 2048

function File.dir(root) return Storage.join(root, File.FOLDER) end

-- The start of the file at `path`, when it is a board's.
function File.head(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read(HEAD)
    f:close()
    return Model.isBoardText(s) and s or nil
end
File.isBoard = Library.isBoardFile

-- Is the file at `path` a board of the book with checksum `md5`? (An open file's
-- head names its book before anything the reader wrote.)
function File.isOf(path, md5)
    local s = md5 and File.head(path)
    if not s then return false end
    s = s:match('^(.-)%["board"%]={') or s   -- (a passage on it can be of another book)
    return s:find('["md5"]="' .. md5 .. '"', 1, true) ~= nil
end

-- The boards of the library, and of those the ones of the book with `md5`:
-- { { path, name, mine }, ... }, the book's first, then by name.
function File.list(root, md5)
    local out = {}
    for _i, e in ipairs(Search.walk(root, Library.INTERNAL)) do
        if e.kind == "doc" and File.isBoard(e.path) then
            out[#out + 1] = { path = e.path, name = Storage.stem(e.path), mine = File.isOf(e.path, md5) }
        end
    end
    table.sort(out, function(a, b)
        if a.mine ~= b.mine then return a.mine end
        return a.name:lower() < b.name:lower()
    end)
    return out
end

-- The file of a book's board: the one it was last shown on, found again if it was
-- moved or renamed since, else another of its boards, else a name for a new one.
function File.forBook(root, linked, info)
    if linked and Storage.exists(linked) then return linked end
    if info.md5 then
        local name = linked and Storage.baseName(linked)
        local first
        for _i, b in ipairs(File.list(root, info.md5)) do
            if b.mine then
                if Storage.baseName(b.path) == name then return b.path end
                first = first or b.path
            end
        end
        if first then return first end
    end
    return File.newPath(root, info.title)
end

-- A free name for a new board.
function File.newPath(root, title)
    return Storage.uniquePath(File.dir(root), BookNotes.fileName(title), Project.EXT)
end

return File
