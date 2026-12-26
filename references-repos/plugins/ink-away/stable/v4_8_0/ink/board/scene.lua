--[[
A board drawn into a bitmap, or any part of it: what the board view shows, what
its thumbnails and its exported pages are made of. Nothing is ever drawn bigger
than what is asked for, so a board costs what is on the screen, however large it is.

    scene = Scene.new{ model = <board>, type = <bitmap type>, look = { ... }, budget = <bytes> }
    scene:at(z, ox, oy)                  -- zoom, and the board px at the bitmap's top left
    scene:region(bb, { x0, y0, x1, y1 }) -- draw that part of the bitmap

Cards are kept as small bitmaps at the zoom in use, within `budget`, those used
longest ago let go first. Moving a card, or the board, copies them.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Canvas = require("ink/canvas")
local Export = require("ink/export")
local Paint = require("ink/paint")
local Transform = require("ink/transform")
local Wash = require("ink/wash")
local Cards = require("ink/board/cards")
local Model = require("ink/board/model")
local Rope = require("ink/board/rope")

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local Scene = {}
Scene.__index = Scene

function Scene.new(o)
    o.cache, o.bytes, o.tick = {}, 0, 0
    o.budget = o.budget or 6 * 1024 * 1024
    o.sheets = setmetatable({}, { __mode = "k" })
    o.z, o.ox, o.oy = 1, 0, 0
    o.look = o.look or {}
    return setmetatable(o, Scene)
end

-- Look at the board at zoom z with the (whole) px ox, oy at the top left.
function Scene:at(z, ox, oy)
    if z ~= self.z then
        self:drop()
        self.z = z
    end
    self.ox, self.oy = floor(ox + 0.5), floor(oy + 0.5)
end

-- Where a board point is in the bitmap.
function Scene:px(x, y) return floor(x * self.z + 0.5) - self.ox, floor(y * self.z + 0.5) - self.oy end

-- Forget the bitmaps (another zoom, other colours, closing).
function Scene:drop()
    for _id, e in pairs(self.cache) do
        if e.bb then e.bb:free() end
        if e.base then e.base:free() end
    end
    self.cache, self.bytes = {}, 0
    self.sheets = setmetatable({}, { __mode = "k" })
end

------------------------------------------------------------------------------
-- Ink
------------------------------------------------------------------------------

local function scaledOp(op, z)
    if z == 1 then return op end
    return Transform.scale(Canvas.cloneOp(nil, op), 0, 0, z)
end

-- An item's ink at this zoom, as a sheet: the ops moved so that none is above or
-- left of 0 (see-through pens need that), and where the sheet's corner is from the
-- item's. Kept while the ops are the same and the zoom is.
function Scene:sheet(ops)
    local s = self.sheets[ops]
    if s then return s end
    local z = self.z
    local b = Model.opsBox(ops)
    if not b then return nil end
    local dx, dy = floor(b[1] * z) - 3, floor(b[2] * z) - 3
    s = { dx = dx, dy = dy, w = ceil(b[3] * z) + 4 - dx, h = ceil(b[4] * z) + 4 - dy, ops = {}, boxes = {} }
    for i, op in ipairs(ops) do
        local c = Canvas.cloneOp(nil, op)
        if z ~= 1 then Transform.scale(c, 0, 0, z) end
        Canvas.translateOp(c, -dx, -dy)
        s.ops[i] = c
        local x0, y0, x1, y1 = Canvas.opBox(c)
        s.boxes[i] = x0 and { x0 - 1, y0 - 1, x1 + 1, y1 + 1 } or { 0, 0, s.w, s.h }
    end
    self.sheets[ops] = s
    return s
end

-- The colour of ink on this screen.
function Scene:ink(rgb)
    local l = self.look
    return l.shown and l.shown(rgb) or rgb
end

-- Draw ops whose own (0, 0) is at (x, y) px, kept to `r`. `boxes`: each one's box.
function Scene:paintOps(bb, ops, boxes, x, y, r, W, H)
    local x0, y0, x1, y1 = r.x0, r.y0, r.x1, r.y1
    for i, op in ipairs(ops) do
        local b = boxes and boxes[i]
        if not b or (b[1] + x < x1 and x0 < b[3] + x and b[2] + y < y1 and y0 < b[4] + y) then
            local wash, st = Wash.isWash(op)
            if wash then
                local m = Wash.cachedMask(op, st, W, H)
                if m then
                    local shown = op
                    local c = self:ink(op.color)
                    if c ~= op.color then shown = setmetatable({ color = c }, { __index = op }) end
                    Wash.blendBB(bb, setmetatable({ ox = m.ox + x, oy = m.oy + y }, { __index = m }), shown, st,
                        x0, y0, x1, y1)
                end
            elseif op.kind == "ink" or op.kind == "shape" or op.kind == "fill" then
                local function writer(color)
                    local chroma = Paint.isChromatic(color)
                    return function(sx, sy, len)
                        sx, sy = sx + x, sy + y
                        if sy < y0 or sy >= y1 then return end
                        if sx < x0 then len = len - (x0 - sx); sx = x0 end
                        if sx + len > x1 then len = x1 - sx end
                        if len > 0 then Paint.fillRect(bb, sx, sy, len, 1, color, chroma) end
                    end
                end
                local put = writer(Paint.displayColor(self:ink(op.color), op.alpha or 255))
                local fill_put
                if op.kind == "shape" and op.fill_color and not op.fill then
                    fill_put = writer(Paint.displayColor(self:ink(op.fill_color), op.fill_alpha or 255))
                end
                Export.paintGeom(op, put, fill_put, { x0 = x0 - x, y0 = y0 - y, x1 = x1 - x, y1 = y1 - y })
            end
        end
    end
end

-- An item's ink, the item's corner at (x, y) px, kept to `r`.
function Scene:paintInk(bb, item, x, y, r)
    local s = item.ops and self:sheet(item.ops)
    if s then self:paintOps(bb, s.ops, s.boxes, x + s.dx, y + s.dy, r, s.w, s.h) end
end

-- Does an item's ink run over its card's edge?
local function overflows(item)
    local b = Model.opsBox(item.ops)
    return b and (b[1] < 0 or b[2] < 0 or b[3] > item.w or b[4] > item.h) or false
end
Scene.overflows = overflows

------------------------------------------------------------------------------
-- Cards
------------------------------------------------------------------------------

-- Does a kept bitmap still show this item? (A card that only moved is another
-- table with the same face.)
local FACE = { "k", "w", "h", "t", "lines", "fs", "strip", "src", "c", "path" }
local function sameFace(a, b)
    if a == b then return true end
    for _i, k in ipairs(FACE) do if a[k] ~= b[k] then return false end end
    return true
end

local function freeEntry(self, id, e)
    if e.bb then e.bb:free() end
    if e.base then e.base:free() end
    self.bytes = self.bytes - e.bytes
    self.cache[id] = nil
end

-- Make room for `bytes` more.
function Scene:trim(bytes)
    while self.bytes + bytes > self.budget do
        local old_id, old
        for id, e in pairs(self.cache) do
            if e.used < self.tick and (not old or e.used < old.used) then old_id, old = id, e end
        end
        if not old then return end   -- (all of them are in this drawing)
        freeEntry(self, old_id, old)
    end
end

local function size(bb) return tonumber(bb.stride) * bb.h end

function Scene:newBase(item)
    local w, h = Cards.px(item, self.z)
    local bb = Blitbuffer.new(w, h, self.type)
    Cards.paint(bb, item, self.model.u, self.z, self.look)
    return bb
end

-- The bitmap of a card: with its ink (when that stays inside its edges), or with
-- `bare` without. The cache's own: never freed by the caller.
function Scene:card(item, bare)
    local e = self.cache[item.id]
    if e and not sameFace(e.of, item) then
        freeEntry(self, item.id, e)
        e = nil
    end
    local inked = not bare and item.ops and #item.ops > 0 and not overflows(item)
    if not e then
        local base = self:newBase(item)
        self:trim(size(base))
        e = { of = item, base = base, bytes = size(base), used = 0 }
        self.cache[item.id] = e
        self.bytes = self.bytes + e.bytes
    end
    e.used = self.tick
    if not inked then
        if not e.base then   -- (only the one with ink was kept)
            e.base = self:newBase(item)
            local n = size(e.base)
            e.bytes, self.bytes = e.bytes + n, self.bytes + n
        end
        return e.base
    end
    if e.bb and e.ops == item.ops then return e.bb end
    if e.bb then
        local n = size(e.bb)
        e.bytes, self.bytes = e.bytes - n, self.bytes - n
        e.bb:free(); e.bb = nil
    end
    -- the ink goes on the card's own bitmap; the one without it is made again if an
    -- eraser asks
    local bb = e.base or self:newBase(item)
    if not e.base then local n = size(bb); e.bytes, self.bytes = e.bytes + n, self.bytes + n end
    e.base, e.bb, e.ops, e.of = nil, bb, item.ops, item
    local w, h = Cards.px(item, self.z)
    self:paintInk(bb, item, 0, 0, { x0 = 0, y0 = 0, x1 = w, y1 = h })
    return bb
end

-- A stroke was added to an item (`old` is the item before it): stamped on the
-- bitmap kept, so the card is not drawn again.
function Scene:added(old, item, op)
    -- (ink drawn as it is, loose or over a card's edge: its sheet grows by the stroke)
    local s = old.ops and self.sheets[old.ops]
    if s then
        self.sheets[old.ops] = nil
        local c = Canvas.cloneOp(nil, op)
        if self.z ~= 1 then Transform.scale(c, 0, 0, self.z) end
        Canvas.translateOp(c, -s.dx, -s.dy)
        local x0, y0, x1, y1 = Canvas.opBox(c)
        if x0 and x0 >= 2 and y0 >= 2 then
            s.ops[#s.ops + 1], s.boxes[#s.boxes + 1] = c, { x0 - 1, y0 - 1, x1 + 1, y1 + 1 }
            s.w, s.h = max(s.w, ceil(x1) + 2), max(s.h, ceil(y1) + 2)
            self.sheets[item.ops] = s
        end
    end
    local e = self.cache[item.id]
    if not (e and sameFace(e.of, old)) then return end
    if overflows(item) then return end
    local had = old.ops and #old.ops > 0
    if had and not (e.bb and e.ops == old.ops) then return end
    if not had and not e.base then return end
    -- (the other one is of before: its ink undone, or none)
    local bb, other = e.base, e.bb
    if had then bb, other = other, bb end
    if other then
        local n = size(other)
        e.bytes, self.bytes = e.bytes - n, self.bytes - n
        other:free()
    end
    e.base, e.bb, e.ops, e.of = nil, bb, item.ops, item
    if Wash.isWash(op) or op.kind ~= "ink" then   -- (a see-through pen needs its sheet)
        self:paintOne(bb, op)
    else
        local c = scaledOp(op, self.z)
        self:paintOps(bb, { c }, nil, 0, 0, { x0 = 0, y0 = 0, x1 = bb:getWidth(), y1 = bb:getHeight() }, bb:getWidth(), bb:getHeight())
    end
end

function Scene:paintOne(bb, op)
    local w, h = bb:getWidth(), bb:getHeight()
    self:paintInk(bb, { ops = { op } }, 0, 0, { x0 = 0, y0 = 0, x1 = w, y1 = h })
end

------------------------------------------------------------------------------
-- The whole
------------------------------------------------------------------------------

-- The px box of everything an item draws (its shadow and pin too).
function Scene:itemBox(item)
    local x0, y0, x1, y1 = Model.box(item)
    local pad = Cards.PAD * self.model.u * self.z * (item.s and max(1, item.s) or 1) + 3
    if item.k == "ink" then pad = 3 end
    local z = self.z
    return { x0 = floor(x0 * z - self.ox - pad), y0 = floor(y0 * z - self.oy - pad),
        x1 = ceil(x1 * z - self.ox + pad), y1 = ceil(y1 * z - self.oy + pad) }
end

-- A string's points in px, with `at(item)` giving a card's place while it is dragged.
function Scene:stringPoints(s, at)
    local ax, ay, bx, by = self.model:ends(s, at)
    if not ax then return nil end
    return self:curve(ax, ay, bx, by)
end

-- The curve between two board points in px.
function Scene:curve(ax, ay, bx, by)
    local u, z = self.model.u, self.z
    local pts = Rope.points(ax, ay, bx, by, u, z)
    for i = 1, #pts, 2 do pts[i], pts[i + 1] = pts[i] * z - self.ox, pts[i + 1] * z - self.oy end
    return pts
end

-- Where a string's word goes, in px.
function Scene:wordAt(s, at)
    local ax, ay, bx, by, a, b = self.model:ends(s, at)
    if not ax then return nil end
    local mx, my = Rope.middle(ax, ay, bx, by, self.model.u, a, b)
    return mx * self.z - self.ox, my * self.z - self.oy
end

-- The px box of a string and its word.
function Scene:stringBox(s, at)
    local ax, ay, bx, by = self.model:ends(s, at)
    if not ax then return nil end
    local u, z = self.model.u, self.z
    local x0, y0, x1, y1 = Rope.box(ax, ay, bx, by, u)
    local r = { x0 = floor(x0 * z - self.ox) - 3, y0 = floor(y0 * z - self.oy) - 3,
        x1 = ceil(x1 * z - self.ox) + 3, y1 = ceil(y1 * z - self.oy) + 3 }
    if s.t and s.t ~= "" then
        local mx, my = self:wordAt(s, at)
        local w, h = self:labelSize(s.t)
        r.x0, r.y0 = min(r.x0, floor(mx - w / 2) - 2), min(r.y0, floor(my - h / 2) - 2)
        r.x1, r.y1 = max(r.x1, ceil(mx + w / 2) + 2), max(r.y1, ceil(my + h / 2) + 2)
    end
    return r
end

-- A string's word is a small bitmap of its own, kept by its text.
function Scene:labelBitmap(text)
    local k = "label:" .. text
    local e = self.cache[k]
    if not e then
        local w, h, draw, free = Cards.label(text, self.model.u, self.z)
        local bb = Blitbuffer.new(w, h, self.type)
        draw(bb, 0, 0)
        free()
        self:trim(size(bb))
        e = { of = {}, base = bb, bytes = size(bb), used = 0 }
        self.cache[k] = e
        self.bytes = self.bytes + e.bytes
    end
    e.used = self.tick
    return e.base
end
function Scene:labelSize(text)
    local bb = self:labelBitmap(text)
    return bb:getWidth(), bb:getHeight()
end

local function meets(a, r) return a and a.x0 < r.x1 and r.x0 < a.x1 and a.y0 < r.y1 and r.y0 < a.y1 end
Scene.meets = meets

-- A span writer into bb kept to `r`, and off the boxes in `behind` (cards a string
-- passes under).
local function clipped(bb, r, behind)
    return function(color)
        local chroma = Paint.isChromatic(color)
        local function put(x, y, len, from)
            for i = from, behind and #behind or 0 do
                local b = behind[i]
                if y >= b.y0 and y < b.y1 and x < b.x1 and b.x0 < x + len then
                    if x < b.x0 then put(x, y, b.x0 - x, i + 1) end
                    if x + len > b.x1 then put(b.x1, y, x + len - b.x1, i + 1) end
                    return
                end
            end
            Paint.fillRect(bb, x, y, len, 1, color, chroma)
        end
        return function(x, y, len)
            if y < r.y0 or y >= r.y1 then return end
            if x < r.x0 then len = len - (r.x0 - x); x = r.x0 end
            if x + len > r.x1 then len = r.x1 - x end
            if len > 0 then put(x, y, len, 1) end
        end
    end
end

function Scene:paintString(bb, pts, rgb, r, behind)
    Cards.string(pts, rgb, self.model.u, self.z, self.look, clipped(bb, r, behind), r)
end

local function blit(bb, src, x, y, r)
    local x0, y0 = max(x, r.x0), max(y, r.y0)
    local x1, y1 = min(x + src:getWidth(), r.x1), min(y + src:getHeight(), r.y1)
    if x1 > x0 and y1 > y0 then bb:blitFrom(src, x0, y0, x0 - x, y0 - y, x1 - x0, y1 - y0) end
end
Scene.put = blit   -- (a view may give its scene a faster one for a turned screen)

function Scene:paintLabel(bb, text, mx, my, r)
    local l = self:labelBitmap(text)
    self.put(bb, l, floor(mx - l:getWidth() / 2 + 0.5), floor(my - l:getHeight() / 2 + 0.5), r)
end

-- One item with its corner at (x, y) px: its shadow, its card, its ink, its pin.
function Scene:paintItem(bb, item, x, y, r, bare)
    if item.k == "ink" then
        if not bare then self:paintInk(bb, item, x, y, r) end
        return
    end
    local u, z = self.model.u, self.z
    Cards.shadow(bb, item, u, z, x, y, r)
    self.put(bb, self:card(item, bare), x, y, r)
    if not bare and item.ops and overflows(item) then self:paintInk(bb, item, x, y, r) end
    self:paintPin(bb, item, x, y, r)
end

function Scene:paintPin(bb, item, x, y, r)
    if not Cards.unframed(item) or self:isTied(item.id) then
        Cards.pin(bb, item, self.model.u, self.z, x, y, r, self.look)
    end
end

function Scene:isTied(id)
    local m = self.model
    if self._tied_of ~= m.strings then
        local t = {}
        for _i, s in ipairs(m.strings) do t[s.a], t[s.b] = true, true end
        self._tied, self._tied_of = t, m.strings
    end
    return self._tied[id] == true
end

-- Draw the part `r` of the bitmap. opts: bare (without any ink: what an eraser
-- shows), skip (ids left out, with the strings on them).
function Scene:region(bb, r, opts)
    opts = opts or {}
    r = { x0 = max(0, floor(r.x0)), y0 = max(0, floor(r.y0)),
        x1 = min(bb:getWidth(), ceil(r.x1)), y1 = min(bb:getHeight(), ceil(r.y1)) }
    if r.x1 <= r.x0 or r.y1 <= r.y0 then return end
    self.tick = self.tick + 1
    local skip = opts.skip
    local ground = self.look.ground or Blitbuffer.COLOR_WHITE
    Paint.fillRect(bb, r.x0, r.y0, r.x1 - r.x0, r.y1 - r.y0, ground, Paint.isChromatic(ground))
    local m, z = self.model, self.z
    -- the board's part that shows, to leave out what is far away cheaply
    local bx0, by0 = (r.x0 + self.ox) / z, (r.y0 + self.oy) / z
    local bx1, by1 = (r.x1 + self.ox) / z, (r.y1 + self.oy) / z
    local words = {}
    for _i, s in ipairs(m.strings) do
        if not (skip and (skip[s.a] or skip[s.b])) then
            local ax, ay, ex, ey = m:ends(s)
            if ax then
                local x0, y0, x1, y1 = Rope.box(ax, ay, ex, ey, m.u)
                if x0 < bx1 and bx0 < x1 and y0 < by1 and by0 < y1 then
                    self:paintString(bb, self:curve(ax, ay, ex, ey), s.c, r)
                end
                if s.t and s.t ~= "" and not self.look.no_words then
                    -- (the word sits on the curve: far from it, the word is too)
                    local lw, lh = self:labelSize(s.t)
                    local px, py = (lw / 2 + 4) / z, (lh / 2 + 4) / z
                    if x0 - px < bx1 and bx0 < x1 + px and y0 - py < by1 and by0 < y1 + py
                        and meets(self:stringBox(s), r) then words[#words + 1] = s end
                end
            end
        end
    end
    local pad = Cards.PAD * m.u * 2 + 4 / z
    for _i, it in ipairs(m.items) do
        if not (skip and skip[it.id]) then
            local x0, y0, x1, y1 = Model.box(it)
            if x0 - pad < bx1 and bx0 < x1 + pad and y0 - pad < by1 and by0 < y1 + pad and meets(self:itemBox(it), r) then
                local x, y = self:px(it.x, it.y)
                self:paintItem(bb, it, x, y, r, opts.bare)
            end
        end
    end
    for _i, s in ipairs(words) do
        local mx, my = self:wordAt(s)
        self:paintLabel(bb, s.t, mx, my, r)
    end
end

-- The px boxes of the cards a string passes behind (all but `skip`), for drawing one
-- over a scene already drawn.
function Scene:cardBoxes(skip, r)
    local out = {}
    for _i, it in ipairs(self.model.items) do
        if Model.isCard(it) and not (skip and skip[it.id]) then
            local x, y = self:px(it.x, it.y)
            local w, h = Cards.px(it, self.z)
            local b = { x0 = x, y0 = y, x1 = x + w, y1 = y + h }
            if not r or meets(b, r) then out[#out + 1] = b end
        end
    end
    return out
end

function Scene:free() self:drop() end

-- A whole board fitted into a w x h bitmap (a thumbnail, the map while it slides):
-- the zoom and the px at the top left.
function Scene.fit(model, w, h, pad, zmax)
    local x0, y0, x1, y1 = model:bounds(Cards.PAD * model.u)
    if not x0 then return 1, 0, 0 end
    pad = pad or 0
    local z = min((w - 2 * pad) / max(1, x1 - x0), (h - 2 * pad) / max(1, y1 - y0))
    if zmax then z = min(z, zmax) end
    return z, (x0 + x1) / 2 * z - w / 2, (y0 + y1) / 2 * z - h / 2
end

return Scene
