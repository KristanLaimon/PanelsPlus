--[[
The decks on the reader, without the canvas: finding them in the library from
the start of each notebook file, making a new one, and adding a card to one
that is not open. The canvas (ink/view/cards.lua) and the reader's menu of
selected words (ink/reader/cardsbook.lua) both go through here.
]]

local logger = require("logger")
local Deck = require("ink/cards/deck")
local Library = require("ink/library")
local Make = require("ink/cards/make")
local Notebook = require("ink/notebook")
local Project = require("ink/project")
local Search = require("ink/search")
local Storage = require("ink/storage")

local Store = {}

Store.FOLDER = "Flashcards"
Store.LAST = "inkaway_cards_last_deck"
-- The card made last with one side only, waiting for its other side from a
-- later passage: { path, link, side ("front" | "back", the empty one), quote }.
Store.OPEN = "inkaway_cards_open_side"

-- What was read of each file, by path, while it has not changed:
-- { mtime, size, head } (head: the start of the file, or false for no deck).
local heads = {}

local function isDeckHead(head)
    return type(head) == "table" and (type(head.cards) == "table" or type(head.deck) == "table"
        or (type(head.template) == "table" and head.template.style == Deck.STYLE))
end

-- Every deck under `root`, as { path, name, dir, folder (its folder below the
-- library, "" at the top), sum (Deck.summary), deck (settings), mtime }, by
-- name. Only the start of each notebook is read, and only again once it changes.
function Store.decks(root)
    local out = {}
    local ok, entries = pcall(Search.walk, root, Library.INTERNAL)
    if not ok or type(entries) ~= "table" then return out end
    local seen = {}
    for _i, e in ipairs(entries) do
        if e.kind == "doc" and Library.isNotebookFile(e.path) then
            seen[e.path] = true
            local h = heads[e.path]
            if not (h and h.mtime == e.mtime and h.size == e.size) then
                local hok, head = pcall(Search.readHead, e.path)
                h = { mtime = e.mtime, size = e.size, head = hok and isDeckHead(head) and head or false }
                heads[e.path] = h
            end
            if h.head then
                local rel = e.dir == root and "" or e.dir:sub(#root + 2)
                out[#out + 1] = { path = e.path, name = e.name, dir = e.dir, folder = rel,
                    sum = type(h.head.cards) == "table" and h.head.cards or { list = {}, n = 0, np = 0 },
                    deck = type(h.head.deck) == "table" and h.head.deck or {}, mtime = e.mtime }
            end
        end
    end
    for p in pairs(heads) do if not seen[p] then heads[p] = nil end end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

-- Forget what was read of `path` (it was written).
function Store.forget(path)
    heads[path] = nil
end

-- The folder new decks go in: Flashcards in the library, made when needed (the
-- library itself if it cannot be).
function Store.deckDir(root)
    local dir = Storage.join(root, Store.FOLDER)
    if not Storage.isDir(dir) then
        local lfs = require("libs/libkoreader-lfs")
        pcall(lfs.mkdir, dir)
        if not Storage.isDir(dir) then return root end
    end
    return dir
end

-- A deck's file name from what was typed: trimmed, without the characters a
-- file name can't hold.
function Store.cleanName(name)
    name = tostring(name or ""):gsub("[/\\:*?\"<>|%c]", "-"):gsub("^%s+", ""):gsub("%s+$", "")
    return name
end

-- Make an empty deck called `name` in folder `dir`, of w x h pages. Returns its
-- path, or nil and what went wrong ("exists" when the name is taken).
function Store.newDeck(dir, name, w, h, settings, size, strength)
    name = Store.cleanName(name)
    if name == "" then return nil, "empty" end
    local path = Storage.join(dir, name .. "." .. Project.EXT)
    if Storage.exists(path) then return nil, "exists" end
    local nb = Make.newDeck(w, h, size, strength, settings)
    local ok, err = Project.saveNotebook(nb, path)
    if not ok then return nil, tostring(err) end
    pcall(function()
        local Folder = require("ink/folder")
        Folder.update(dir, function(d) Folder.add(d, Storage.baseName(path)) end)
    end)
    heads[path] = nil
    return path
end

-- Add a card (Make.addCard's spec) to the deck file at `path`, which is not
-- open anywhere. `show` makes the card the page the deck opens on. Returns the
-- page's index, or nil and an error.
function Store.addCard(path, spec, show)
    local data, err = Project.load(path)
    if not (data and Project.isNotebook(data)) then
        logger.warn("Ink Away cards: could not read", path, err)
        return nil, err or "not a notebook"
    end
    local nb = Notebook.fromData(data)
    local page, index = Make.addCard(nb, spec)
    if not page then return nil, index end
    if show then nb.index = index end
    local ok, werr = Project.saveNotebook(nb, path, nil, { export = data.export })
    if not ok then
        logger.warn("Ink Away cards: could not save", path, werr)
        return nil, werr
    end
    heads[path] = nil
    local sok, Sync = pcall(require, "ink/sync/manager")   -- (cloud sync: a change is waiting)
    if sok then pcall(Sync.noteChanged) end
    return index
end

return Store
