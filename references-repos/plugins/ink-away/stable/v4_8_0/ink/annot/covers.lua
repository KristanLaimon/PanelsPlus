--[[
Book covers for the annotations browser's Books tab, kept small and once.

KOReader's own cover cache comes first: the cover browser's (the mosaic and list
views keep every book's cover there), read as it is, never copied. Only a book it
has no cover for gets one of Ink Away's own: taken while the book is open
(Covers.capture, when its annotations are listed: the document is already
loaded, so it costs no opening), scaled to at most 240 x 360 and kept as a small
PNG named from the book's path; taken again when the book gets a newer custom
cover. A book with neither shows a tile with its title, and its cover is taken
the next time it is opened. The browser reads only the covers of the screen
shown, each once while it is open.
]]

local Device = require("device")
local logger = require("logger")
local Storage = require("ink/storage")

local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local Covers = {}

Covers.W, Covers.H = 240, 360

local function dir()
    local ok, DataStorage = pcall(require, "datastorage")
    return (ok and DataStorage:getSettingsDir() or ".") .. "/inkaway-covers"
end

local function hashName(str)
    local h = 5381
    for i = 1, #str do h = (h * 33 + str:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

-- Where `file`'s cover is kept.
function Covers.path(file)
    return dir() .. "/" .. hashName(file) .. ".png"
end

local function mtime(p) return p and Storage.mtime(p) or nil end

-- A custom cover the reader set for the book, if any.
local function customCover(file)
    local ok, DocSettings = pcall(require, "docsettings")
    if not ok then return nil end
    local cok, p = pcall(DocSettings.findCustomCoverFile, DocSettings, file)
    return cok and p or nil
end

-- Scaled to fit Covers.W x Covers.H and written. Frees `bb`. Returns whether it was.
local function keep(file, bb)
    local w, h = bb:getWidth(), bb:getHeight()
    local k = min(1, Covers.W / w, Covers.H / h)
    local out = bb
    if k < 1 then
        out = require("ui/renderimage"):scaleBlitBuffer(bb, max(1, floor(w * k)), max(1, floor(h * k)), true)
    end
    Storage.ensureDir(dir())
    local p = Covers.path(file)
    local ok = pcall(out.writePNG, out, p .. ".tmp")
    out:free()
    if ok then ok = os.rename(p .. ".tmp", p) ~= nil end
    return ok
end

-- The cover browser's cover of `file` (a BlitBuffer the caller may scale, freed
-- by the garbage collector), or nil.
local function fromCoverBrowser(file)
    local ok, BIM = pcall(require, "bookinfomanager")
    if not (ok and BIM and BIM.getBookInfo) then return nil end
    local iok, info = pcall(BIM.getBookInfo, BIM, file, true)
    if iok and info and info.cover_bb and info.has_cover then return info.cover_bb end
end

-- Does the book need a cover of Ink Away's own (KOReader has none, none kept, or
-- the book has a newer custom cover)?
function Covers.stale(file)
    local have = mtime(Covers.path(file))
    if not have then return fromCoverBrowser(file) == nil end
    local custom = customCover(file)
    local cm = custom and mtime(custom)
    return cm ~= nil and cm > have
end

-- Take the cover of the book open in `ui`, if it needs it.
function Covers.capture(ui)
    local doc = ui and ui.document
    local file = doc and doc.file
    if not file or not Covers.stale(file) then return end
    local ok, err = pcall(function()
        local BookInfo = require("apps/filemanager/filemanagerbookinfo")
        local bb = BookInfo:getCoverImage(doc, file)   -- (the custom cover when there is one)
        if bb then keep(file, bb) end
    end)
    if not ok then logger.warn("Ink Away: could not keep the book's cover:", err) end
end

-- The cover of `file` fitted into w x h (a new BlitBuffer the caller frees), or
-- nil: Ink Away's own when it has one (taken for a reason: KOReader had none, or
-- a newer custom cover), else KOReader's.
function Covers.load(file, w, h)
    local RenderImage = require("ui/renderimage")
    local img, own
    local p = Covers.path(file)
    if Storage.exists(p) then
        local ok, im = pcall(RenderImage.renderImageFile, RenderImage, p, false)
        if ok and im then img, own = im, true end
    end
    if not img then img = fromCoverBrowser(file) end
    if not img then return nil end
    local iw, ih = img:getWidth(), img:getHeight()
    local k = min(w / iw, h / ih)
    local tw, th = max(1, floor(iw * k + 0.5)), max(1, floor(ih * k + 0.5))
    local ok, out = pcall(RenderImage.scaleBlitBuffer, RenderImage, img, tw, th, own == true)
    if ok and out then
        if out == img and not own then out = img:copy() end   -- (KOReader's own stays KOReader's)
        return out
    end
    if own then img:free() end
    return nil
end

-- The book has no annotations any more: its cover goes.
function Covers.forget(file)
    os.remove(Covers.path(file))
end

Covers.screenScale = function(px) return Screen:scaleBySize(px) end

return Covers
