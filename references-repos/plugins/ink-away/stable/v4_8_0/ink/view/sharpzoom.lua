--[[
Sharp ink when zoomed in (Settings, Screen; off unless turned on, #44).

The page on screen is the 1:1 master (canvas_bb) scaled up, which is what keeps
zoom and pan cheap, but from about 1.5x its pixels show. With this on, once the
page has rested for SETTLE_SEC the part in view is drawn again from the saved
ops at the zoom: the strokes, shapes, erasers and text boxes come out smooth,
and the scaled page stays only while a finger is moving it. Nothing saved
changes: the ops are copied, moved into the area's pixels and drawn into a
scratch buffer, which is copied onto area_bb when it is complete.

What keeps its pixels, so a page looks the same as before, only smoother:
  * the paper, ruling, background picture and PDF page: scaled as before;
  * a pen's grain: picked from the page's own pixels (Raster.setGrainMap), so
    Pencil's grain is the grain it has at 1:1, only with a smooth edge;
  * placed pictures and stickers: the page-size picture, scaled;
  * a paint bucket fill: its own pixel runs, each pixel a block.
A page that shows a smudge, or a see-through pen drawn with symmetry, stays
as it is scaled (they read or mirror whole-page pixels).

Only the drawing and notebook view does this (not the annotation mode, the notes
beside a book or the Board), and never while something is being drawn, moved,
typed or exported: it waits until that is done.
Part of InkAwayView (see ink/view.lua).
]]

local Blitbuffer = require("ffi/blitbuffer")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local Canvas = require("ink/canvas")
local InkGeom = require("ink/geom")
local Raster = require("ink/raster")
local Transform = require("ink/transform")
local Wash = require("ink/wash")

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local SHARP_MIN_ZOOM = 1.25   -- below this the scaled page is already sharp enough
local SETTLE_SEC = 0.35       -- the page must rest this long before it is drawn again
local SLOW_SEC = 3            -- a redraw slower than this stops it for the open page
local MAX_FAILS = 3           -- errors in a row before it gives up for the session
local WHITE = Blitbuffer.COLOR_WHITE

local InkAwayView = {}

-- Is it turned on in Settings?
function InkAwayView:sharpZoomOn()
    return self:getSetting("inkaway_sharp_zoom") == true
end

-- Turn it on or off (Settings, Screen). Turned off, a sharp page goes back to
-- the scaled one, so the screen always shows what the setting says.
function InkAwayView:setSharpZoom(on)
    self:setSetting("inkaway_sharp_zoom", on and true or false)
    self._sharp_slow, self._sharp_fails = nil, nil
    if on then
        self:sharpSchedule()
    else
        self:sharpCancel()
        if self._sharp_shown then self:redraw() end
    end
end

-- Can this view draw sharp now: on, zoomed in, in the drawing or notebook view?
function InkAwayView:sharpEligible()
    if self.name ~= "inkaway_view" or self.book then return false end
    if self._sharp_slow or (self._sharp_fails or 0) >= MAX_FAILS then return false end
    local v = self.view
    if not (v and v.zoom and self.area_bb and self.canvas_bb and self.canvas) then return false end
    if v.zoom < SHARP_MIN_ZOOM then return false end
    return self:sharpZoomOn()
end

-- Is something going on that draws into area_bb itself, or would be drawn over?
-- The redraw waits for it.
function InkAwayView:sharpBusy()
    return self.capturing or (self.canvas and self.canvas.live) or self._lifted or self.shape_preview
        or self.editing_text or self._pan_map or self._view_stale or self.lassoing
        or self._export_job or self._live_preview or self._sharp_running
end

-- Ask for a sharp redraw of the area-local rect r (nil: the whole area) once the
-- page has rested. Called after every scaled render (see renderView and
-- renderViewRect); cheap when it is off.
function InkAwayView:sharpSchedule(r)
    if r == nil then self._sharp_shown = nil end
    if not self:sharpEligible() then
        if self._sharp_cb then self:sharpCancel() end
        return
    end
    if r == nil then
        self._sharp_all = true
    else
        self._sharp_rect = InkGeom.growRect(self._sharp_rect, r.x0, r.y0, r.x1, r.y1)
    end
    if not self._sharp_cb then self._sharp_cb = function() self:sharpRun() end end
    UIManager:unschedule(self._sharp_cb)
    UIManager:scheduleIn(SETTLE_SEC, self._sharp_cb)
end

-- Forget a redraw still waiting (the view closes, or the setting goes off).
function InkAwayView:sharpCancel()
    if self._sharp_cb then UIManager:unschedule(self._sharp_cb) end
    self._sharp_all, self._sharp_rect = nil, nil
end

-- The redraw itself, from the timer.
function InkAwayView:sharpRun()
    if self.closing then return self:sharpCancel() end
    if not self:sharpEligible() then return self:sharpCancel() end
    if self:sharpBusy() then
        UIManager:scheduleIn(SETTLE_SEC, self._sharp_cb)
        return
    end
    local v = self.view
    local r
    if self._sharp_all then
        r = { x0 = 0, y0 = 0, x1 = v.area_w, y1 = v.area_h }
    else
        r = self._sharp_rect
    end
    self._sharp_all, self._sharp_rect = nil, nil
    r = r and self:sharpDo(r)
    if r then self:refreshAreaBox("ui", v.area_x + r.x0, v.area_y + r.y0, v.area_x + r.x1, v.area_y + r.y1) end
end

-- Draw the area-local rect r sharp now, if that is on, for a caller about to
-- refresh it anyway (a stroke just committed, see renderCommittedOp): the new
-- stroke shows sharp at once rather than scaled and then sharp.
function InkAwayView:sharpNow(r)
    if self.closing or not self:sharpEligible() then return end
    if self._lifted or self._sharp_running or self.editing_text then return end
    local done = self:sharpDo(r)
    local p = self._sharp_rect
    if done and p and not self._sharp_all and p.x0 >= done.x0 and p.y0 >= done.y0
            and p.x1 <= done.x1 and p.y1 <= done.y1 then
        self._sharp_rect = nil   -- (nothing left waiting)
    end
end

-- Draw r (clamped to the area) sharp, timed and guarded: an error is logged and
-- leaves the scaled page; one too slow turns it off for this page. Returns the
-- rect drawn, or nil.
function InkAwayView:sharpDo(r)
    local v = self.view
    r = { x0 = max(0, floor(r.x0)), y0 = max(0, floor(r.y0)),
          x1 = min(v.area_w, ceil(r.x1)), y1 = min(v.area_h, ceil(r.y1)) }
    if r.x1 <= r.x0 or r.y1 <= r.y0 then return nil end
    local t0 = self:nowMs()
    self._sharp_running = true
    local ok, drawn = pcall(self.sharpDraw, self, r)
    self._sharp_running = nil
    if not ok then
        self._sharp_fails = (self._sharp_fails or 0) + 1
        logger.warn("Ink Away: sharp zoom failed:", drawn)
        return nil
    end
    self._sharp_fails = nil
    local secs = (self:nowMs() - t0) / 1000
    logger.dbg("Ink Away: sharp zoom", drawn and "drawn" or "kept scaled", string.format("%.3f s", secs))
    if secs > SLOW_SEC then
        -- too slow for this reader on this page: keep the scaled page until it is
        -- opened again, rather than holding up the pen after every pan
        self._sharp_slow = true
        logger.info("Ink Away: sharp zoom too slow here, off for this page:", secs)
    end
    if not drawn then return nil end
    if r.x0 == 0 and r.y0 == 0 and r.x1 == v.area_w and r.y1 == v.area_h then self._sharp_shown = true end
    return r
end

-- Where the scaled page puts the canvas, exactly as renderView does: the crop
-- (sx, sy, sw, sh), its size on screen (dw, dh), where it lands (ox, oy) and how
-- much of it fits (bw, bh). A canvas point (x, y) is at (x - sx) * zoom + ox.
local function viewGeom(v)
    local W, H = v.canvas_w, v.canvas_h
    local g = {}
    g.sx = max(0, min(W - 1, floor(v.pan_x)))
    g.sy = max(0, min(H - 1, floor(v.pan_y)))
    g.sw = max(1, min(W - g.sx, ceil(v.area_w / v.zoom)))
    g.sh = max(1, min(H - g.sy, ceil(v.area_h / v.zoom)))
    g.dw = max(1, floor(g.sw * v.zoom))
    g.dh = max(1, floor(g.sh * v.zoom))
    g.ox = max(0, floor((g.sx - v.pan_x) * v.zoom))
    g.oy = max(0, floor((g.sy - v.pan_y) * v.zoom))
    g.bw = min(g.dw, v.area_w - g.ox)
    g.bh = min(g.dh, v.area_h - g.oy)
    g.z = v.zoom
    return g
end
InkAwayView._sharpViewGeom = viewGeom   -- (for the tests)

-- A paint bucket fill's runs in area pixels: each page pixel a block. Rows that
-- land outside the area are left out, except for a mirrored fill, whose copies
-- can come from anywhere.
local function fillRuns(runs, g, aw, ah, mirrored)
    local z, sx, sy, ox, oy = g.z, g.sx, g.sy, g.ox, g.oy
    local out, n = {}, 0
    for i = 1, #runs - 2, 3 do
        local x, y, len = runs[i], runs[i + 1], runs[i + 2]
        local ay0 = floor((y - sy) * z + oy)
        local ay1 = floor((y + 1 - sy) * z + oy)
        local ax0 = floor((x - sx) * z + ox)
        local ax1 = floor((x + len - sx) * z + ox)
        if not mirrored then
            ay0, ay1 = max(0, ay0), min(ah, ay1)
            ax0, ax1 = max(0, ax0), min(aw, ax1)
        end
        if ax1 > ax0 then
            for ay = ay0, ay1 - 1 do
                out[n + 1], out[n + 2], out[n + 3] = ax0, ay, ax1 - ax0
                n = n + 3
            end
        end
    end
    return out
end

-- The ops that reach the canvas rect c, copied and moved into area pixels (see
-- viewGeom), or nil when one of them cannot be drawn sharp (the page then stays
-- scaled). The saved ops are never changed.
function InkAwayView:sharpOps(g, c)
    local z = g.z
    local aw, ah = self.view.area_w, self.view.area_h
    local lifted = self._lifted
    local out = {}
    local map = { z = z, sx = g.sx, sy = g.sy, ox = g.ox, oy = g.oy }
    local function ax(x) return (x - g.sx) * z + g.ox end
    local function ay(y) return (y - g.sy) * z + g.oy end
    for _, op in ipairs(self:drawnOps()) do
        local k = op.kind
        local mirrored = op.sym and op.sym ~= "off"
        if k ~= "link" and not op.hidden and not (lifted and lifted[op]) then
            local x0, y0, x1, y1 = Canvas.opBox(op)
            local seen = mirrored or not x0
                or (x0 < c.x1 and c.x0 < x1 and y0 < c.y1 and c.y0 < y1)
            if seen then
                if k == "smudge" then return nil end
                local wash = Wash.isWash(op)
                if wash and mirrored then return nil end
                local s
                if k == "fill" then
                    s = {}
                    for key, val in pairs(op) do s[key] = val end
                    s.runs = fillRuns(op.runs or {}, g, aw, ah, mirrored)
                elseif k == "image" then
                    s = {}
                    for key, val in pairs(op) do s[key] = val end
                    s.x, s.y, s.w, s.h = ax(op.x), ay(op.y), op.w * z, op.h * z
                    s._sharp_src, s._sharp_map = op, map
                elseif k == "text" then
                    s = Canvas:cloneOp(op)
                    s.x, s.y = ax(op.x), ay(op.y)
                    s.w = (op.w or 0) * z
                    if op.h then s.h = op.h * z end
                    s._sharp_zoom = z
                else
                    s = Canvas:cloneOp(op)
                    Canvas.translateOp(s, -g.sx, -g.sy)
                    Transform.scale(s, 0, 0, z)
                    Canvas.translateOp(s, g.ox, g.oy)
                end
                s._sharp = true
                out[#out + 1] = s
            end
        end
    end
    return out
end

-- The canvas-size buffer src (a page's paper or picture, nil for white) as the
-- scaled page shows it: an area-size buffer of type typ.
local function scaledBase(src, g, aw, ah, typ)
    local b = Blitbuffer.new(aw, ah, typ)
    b:fill(WHITE)
    if src and g.bw > 0 and g.bh > 0 then
        local sub = src:viewport(g.sx, g.sy, g.sw, g.sh)
        local sc = RenderImage:scaleBlitBuffer(sub, g.dw, g.dh, false)
        b:blitFrom(sc, g.ox, g.oy, 0, 0, g.bw, g.bh)
        if sc ~= sub and sc.free then sc:free() end
    end
    return b
end

-- Draw the area-local rect r again from the ops at the zoom, into area_bb.
-- Returns true when it did, false when the page stays scaled.
function InkAwayView:sharpDraw(r)
    local v = self.view
    local g = viewGeom(v)
    if g.bw < 1 or g.bh < 1 then return false end
    -- only the page: the margins around a page smaller than the area stay white
    r = { x0 = max(r.x0, g.ox), y0 = max(r.y0, g.oy), x1 = min(r.x1, g.ox + g.bw), y1 = min(r.y1, g.oy + g.bh) }
    if r.x1 <= r.x0 or r.y1 <= r.y0 then return false end
    local z = g.z
    local W, H = v.canvas_w, v.canvas_h
    -- the canvas rect behind r, with a pixel to spare
    local c = { x0 = g.sx + (r.x0 - g.ox) / z - 1, y0 = g.sy + (r.y0 - g.oy) / z - 1,
                x1 = g.sx + (r.x1 - g.ox) / z + 1, y1 = g.sy + (r.y1 - g.oy) / z + 1 }
    local ops = self:sharpOps(g, c)
    if not ops then return false end
    -- what the page is drawn on, as composeCanvas has it
    local base_src
    if self.notebook then
        base_src = self._paper_bb
        if not base_src then return false end
    else
        base_src = self.bg_bb or self:plainPaperBB()
    end
    local found = Canvas.scanOps(ops)
    local bare_src = found.hard_erase and self:barePaperBB() or nil
    local aw, ah = v.area_w, v.area_h
    local typ = self.canvas_bb:getType()
    local base = scaledBase(base_src, g, aw, ah, typ)
    local bare
    if bare_src then bare = (bare_src == base_src) and base or scaledBase(bare_src, g, aw, ah, typ) end
    local dst = Blitbuffer.new(aw, ah, typ)
    dst:blitFrom(base, 0, 0, 0, 0, aw, ah)
    -- the mirror lines of a symmetric stroke, the canvas's middle in area pixels
    -- (see Symmetry.canvasRefs)
    local kx = floor((W - 2 * (g.sx - g.ox / z)) * z + 0.5)
    local ky = floor((H - 2 * (g.sy - g.oy / z)) * z + 0.5)
    local refs = { function(x, len) return kx - x - len end, function(y) return ky - 1 - y end }
    -- composeInto works in the canvas's size: for the moment that is the area's
    v.canvas_w, v.canvas_h = aw, ah
    Raster.setGrainMap(1 / z, g.sx - g.ox / z, g.sy - g.oy / z)
    local ok, err = pcall(self.composeInto, self, dst, ops, base, nil, nil, nil, false, bare, r, nil, refs)
    Raster.setGrainMap(nil)
    v.canvas_w, v.canvas_h = W, H
    if ok then
        self.area_bb:blitFrom(dst, r.x0, r.y0, r.x0, r.y0, r.x1 - r.x0, r.y1 - r.y0)
        self._blit_rect = InkGeom.growRect(self._blit_rect, r.x0, r.y0, r.x1, r.y1)
    end
    dst:free()
    if bare and bare ~= base then bare:free() end
    base:free()
    if not ok then error(err, 0) end
    return true
end

-- A placed picture in a sharp redraw (see blitImageInto): the page-size picture,
-- the part of it in `region` (area pixels) scaled to the zoom.
function InkAwayView:blitImageSharp(dst, op, region)
    local src, m = op._sharp_src, op._sharp_map
    local bb, ox, oy = self:imageRendered(src)
    if not bb then return end
    if self:nightPictures() then bb = self:imageNight(src, bb) end
    local r = region or { x0 = 0, y0 = 0, x1 = dst:getWidth(), y1 = dst:getHeight() }
    local dx, dy = floor(ox + 0.5), floor(oy + 0.5)
    local pw, ph = bb:getWidth(), bb:getHeight()
    local cx0 = max(dx, floor((r.x0 - m.ox) / m.z + m.sx))
    local cy0 = max(dy, floor((r.y0 - m.oy) / m.z + m.sy))
    local cx1 = min(dx + pw, ceil((r.x1 - m.ox) / m.z + m.sx))
    local cy1 = min(dy + ph, ceil((r.y1 - m.oy) / m.z + m.sy))
    if cx1 <= cx0 or cy1 <= cy0 then return end
    local ax0 = floor((cx0 - m.sx) * m.z + m.ox + 0.5)
    local ay0 = floor((cy0 - m.sy) * m.z + m.oy + 0.5)
    local tw = max(1, floor((cx1 - m.sx) * m.z + m.ox + 0.5) - ax0)
    local th = max(1, floor((cy1 - m.sy) * m.z + m.oy + 0.5) - ay0)
    local sub = bb:viewport(cx0 - dx, cy0 - dy, cx1 - cx0, cy1 - cy0)
    local ok, sc = pcall(function() return RenderImage:scaleBlitBuffer(sub, tw, th, false) end)
    if not (ok and sc) then return end
    local px0, py0 = max(r.x0, ax0), max(r.y0, ay0)
    local w = min(ax0 + sc:getWidth(), r.x1) - px0
    local h = min(ay0 + sc:getHeight(), r.y1) - py0
    if w > 0 and h > 0 then
        pcall(function() dst:alphablitFrom(sc, px0, py0, px0 - ax0, py0 - ay0, w, h) end)
    end
    if sc ~= sub and sc.free then sc:free() end
end

return InkAwayView
