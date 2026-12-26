--[[
A highlight carried over a page turn (#60), the part that is plain Lua: where
the corners that turn the page are, and where a stroke starts and ends.

As a finger's selection does in the reader, a highlighter stroke that comes
into the bottom right corner (back: the top left) turns the page, keeping what
it highlighted so far; the way into the corner snaps to nothing (see
Book:carryAtCorner). The same touch then goes on over the new page and the
highlight ends at the word where it lifts (from the page's top, see
Book:carryRunTo). A touch that lifts in the corner leaves the highlight
waiting for the next highlighter stroke, which ends it if it starts in the new
page's top part; else the first page's words are the highlight on their own.

Corners are those of the part of the screen that can be written on (see
ReaderInkView:writableArea) or the screen's own.
]]

local Carry = {}

-- How long a highlight carried over waits for the stroke that ends it (a
-- turn of the page by hand, closing, or a stroke anywhere else ends it sooner).
Carry.WAIT_S = 20

-- The corner a point at (x, y) is in of a W x H area at (x0, y0) (the screen,
-- or the part of it a toolbar leaves): 1 (the bottom right, the next page), -1
-- (the top left, the page before) or nil.
function Carry.corner(x, y, W, H, x0, y0)
    x, y = x - (x0 or 0), y - (y0 or 0)
    if x > W * 7 / 8 and y > H * 7 / 8 then return 1 end
    if x < W / 8 and y < H / 8 and x >= 0 and y >= 0 then return -1 end
    return nil
end

-- Where a stroke turns the page (1: forward, -1: back, or nil), as the
-- reader's own selection does: the corner of the area that can be written on
-- `a`, or the screen's own corner (W x H).
function Carry.zone(x, y, a, W, H)
    return Carry.corner(x, y, a.w, a.h, a.x, a.y) or Carry.corner(x, y, W, H)
end

-- Is height `y` in the part of area `a` a stroke ending a carried highlight
-- starts in (dir 1: its top 40%) or ends in (dir -1: its bottom 40%)?
function Carry.nearEdge(y, dir, a)
    if y == nil then return false end
    if dir == 1 then return y <= a.y + a.h * 0.4 end
    return y >= a.y + a.h * 0.6
end

-- The middle of a flat point list's heights {x1,y1,...} over points `i0`..`i1`
-- (all by default), or nil.
local function median(pts, i0, i1)
    local ys = {}
    i0, i1 = i0 or 1, i1 or math.floor(#pts / 2)
    for i = i0, i1 do ys[#ys + 1] = pts[2 * i] end
    if #ys == 0 then return nil end
    table.sort(ys)
    return ys[math.floor((#ys + 1) / 2)]
end

-- The height of where a stroke starts (its first third), to tell which line it
-- begins on.
function Carry.startY(pts)
    local n = math.floor(#pts / 2)
    return median(pts, 1, math.max(1, math.ceil(n / 3)))
end

-- The height of where a stroke ends (its last third).
function Carry.endY(pts)
    local n = math.floor(#pts / 2)
    return median(pts, math.max(1, n - math.ceil(n / 3) + 1), n)
end

return Carry
