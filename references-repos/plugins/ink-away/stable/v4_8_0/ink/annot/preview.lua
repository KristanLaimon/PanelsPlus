--[[
An annotation's preview for the browser (ink/annot/browser.lua): its own ink,
drawn from the book's items at the size of the card, on paper ("Ink only"), or
over the picture of the page kept with it ("Ink over the book", when there is
one). Drawn once into an image the browser keeps while it is open.

The items are put back where they were relative to each other (an annotation's
`offs`, see ink/reader/annindex.lua) and scaled to fit, never bigger than one and
a half times as they were on the page, so a small tick stays small.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local logger = require("logger")
local Place = require("ink/reader/place")

local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local Preview = {}

-- The room around the ink, in the card's pixels.
local PAD = 10

-- The ops of annotation `e` scaled by k with its top-left at (ox, oy).
function Preview.ops(src, e, k, ox, oy)
    local ops = {}
    for i, key in ipairs(e.keys) do
        local item = src:item(key)
        if item then
            local dx, dy = e.offs[2 * i - 1] or 0, e.offs[2 * i] or 0
            local op = Place.moved(item.op, k * dx + ox, k * dy + oy, k)
            if op.kind == "image" and op.path then op.path = src:picturePath(op.path) end
            if op.kind ~= "erase" and op.kind ~= "link" and op.kind ~= "smudge" then ops[#ops + 1] = op end
        end
    end
    return ops
end

-- The image of annotation `e`, w x h (paper white around it). `crop`: draw it
-- over its page picture when there is one.
function Preview.render(src, e, w, h, crop)
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local pad = Screen:scaleBySize(PAD)
    -- what is framed, in the annotation's own units: the ink, or the page picture
    local fx, fy, fw, fh = 0, 0, e.w, e.h
    local pic
    local cpath = crop and src:cropPath(e)
    if cpath then
        local ok, img = pcall(function() return require("ui/renderimage"):renderImageFile(cpath, false) end)
        if ok and img then
            pic = img
            fx, fy = e.cx or 0, e.cy or 0
            fw, fh = img:getWidth() / (e.cs or 1), img:getHeight() / (e.cs or 1)
            pad = 0
        end
    end
    local real = Screen:getWidth() / max(1, e.pw or Screen:getWidth())   -- (as big as on the page)
    local k = min((w - 2 * pad) / max(1, fw), (h - 2 * pad) / max(1, fh))
    -- (never bigger than on the page: a picture of it at most as it was shown)
    if pic then k = min(k, e.css or 1) else k = min(k, 1.5 * real) end
    k = max(k, 0.01)
    local ox = floor((w - k * fw) / 2 - k * fx)
    local oy = floor((h - k * fh) / 2 - k * fy)
    if pic then
        local pw, ph = max(1, floor(k * fw + 0.5)), max(1, floor(k * fh + 0.5))
        local scaled = pic:scale(pw, ph)
        bb:blitFrom(scaled, ox + floor(k * fx), oy + floor(k * fy), 0, 0, min(pw, w), min(ph, h))
        scaled:free()
        pic:free()
    end
    local ok, err = pcall(function()
        local ops = Preview.ops(src, e, k, ox, oy)
        src._painter_host = src._painter_host or {}
        require("ink/reader/paint").ops(bb, ops, 0, 0, src._painter_host)
    end)
    if not ok then logger.warn("Ink Away: could not draw an annotation:", err) end
    return bb
end

return Preview
