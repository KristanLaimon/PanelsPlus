--[[
Opening a book at one of its annotations (from the annotations browser, for a
book that is not the one open): the place is kept here, the book opened through
KOReader's reader (which closes the file browser or the book open), and once the
book is ready (InkAway:onReaderReady) the reader goes there and outlines it.
]]

local Jump = {}

local pending

-- Open `file` at annotation `e`.
function Jump.open(file, e)
    pending = { file = file, xp = e.xp, page = e.page, keys = e.keys }
    local ReaderUI = require("apps/reader/readerui")
    ReaderUI:showReader(file)
end

-- The place to go to in `file`, once (nil when none is waiting for it).
function Jump.take(file)
    local p = pending
    if p and p.file == file then
        pending = nil
        return p
    end
end

return Jump
