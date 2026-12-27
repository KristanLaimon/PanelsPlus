-- Native bubble geometry and painting for the selected panel region.
local Device = require("device")
local Screen = Device.screen
local Bubble = {}

function Bubble.bubbleSpan()
    local width, height = Screen:getWidth(), Screen:getHeight()
    return math.max(1, math.floor(width * 0.7)),
        math.max(1, math.floor(height * 0.35)),
        math.max(1, Screen:scaleBySize(2))
end

function Bubble.placeBubble(pos, width, height)
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local gap = Screen:scaleBySize(12)
    local x = math.max(0, math.min(sw - width, math.floor(pos.x - width / 2)))
    local y = pos.y > sh / 2 and math.floor(pos.y - height - gap) or math.floor(pos.y + gap)
    return x, math.max(0, math.min(sh - height, y))
end

function Bubble.paintTile(bb, x, y, tile, box, invert, dither, frame)
    local bx, by = x + box.x, y + box.y
    local border = box.border
    bb:paintRect(bx, by, box.w, box.h, frame)
    local blit = dither and bb.ditherblitFrom or bb.blitFrom
    blit(bb, tile, bx + border, by + border, 0, 0, tile:getWidth(), tile:getHeight())
    if invert then
        bb:invertRect(bx + border, by + border, tile:getWidth(), tile:getHeight())
    end
end

return Bubble
