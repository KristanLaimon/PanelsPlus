--[[
A board on the screen: the canvas itself, with a board (ink/board/model.lua)
where the page was.

A page has a size and is kept whole in memory; a board has neither. The
canvas's own bitmap is a window here, as large as the drawing area and at the
zoom in use, and a camera says which part of the board it shows. Pens, the
eraser, hold to straighten, pressure and everything a panel needs while they
draw work on that window exactly as they work on a page; a finished stroke is
then taken off it and kept on the board, on the card it was made on. So a board
costs the same however much is on it.

Beside the book (ink/reader/split.lua) or over the whole screen. The touches
are in ink/board/touch.lua, the sheets in ink/board/sheets.lua.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local RenderImage = require("ui/renderimage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("ink/l10n")
local BoardFile = require("ink/board/file")
local Canvas = require("ink/canvas")
local Cards = require("ink/board/cards")
local Cut = require("ink/cut")
local Export = require("ink/export")
local Folder = require("ink/folder")
local InkAwayView = require("ink/view")
local InkGeom = require("ink/geom")
local Library = require("ink/library")
local Model = require("ink/board/model")
local Project = require("ink/project")
local Rope = require("ink/board/rope")
local Scene = require("ink/board/scene")
local Split = require("ink/reader/split")
local Storage = require("ink/storage")
local Transform = require("ink/transform")
local VBar = require("ink/reader/vbar")
local Wipe = require("ink/wipe")

local Screen = Device.screen
local floor, ceil, max, min, abs, huge = math.floor, math.ceil, math.max, math.min, math.abs, math.huge

local function S(px) return Screen:scaleBySize(px) end

local BoardView = InkAwayView:extend{
    name = "inkaway_board",
    board = true,        -- (what the rest of Ink Away asks: is this a board?)
    book = nil,          -- ink/reader/book.lua, when it is opened over a book
    split = nil,         -- beside the book: "right" or "bottom"
    open_path = nil,     -- the board's file; without one the book's own board
    new_dir = nil,       -- the folder for a new one that is of no book
    on_closed = nil,     -- called once it is gone
}

Split.into(BoardView)
VBar.into(BoardView)

local ZOOM_RATIO = 1.5
local ZOOM_MAX = 4
local PAST = 0.7            -- how far past the last card a board slides, of the view's size
local JOIN_SEC = 8          -- loose strokes made this soon after each other are one thing
local JOIN_GAP = 34         -- and this close (card units)
local JOIN_MAX = 80         -- strokes in one
local CAMS = "inkaway_board_places"   -- where each board was last looked at
local CAMS_MAX = 30

------------------------------------------------------------------------------
-- Opening
------------------------------------------------------------------------------

function BoardView:init()
    self.over_book = self.book ~= nil
    self.model = Model.new(Cards.unit())
    self.scene = Scene.new{ model = self.model, type = Screen.bb:getType(),
        budget = (self:colorScreen() and 20 or 6) * 1024 * 1024 }
    self.scene.put = function(bb, src, x, y, r) return self:putCard(bb, src, x, y, r) end
    self._drag_cb = function() self:dragStep() end
    self._edge_cb = function() self:edgeSlide() end
    -- what a canvas under this one set for the exporter is put back at the close
    self._was_raster = { Export.text_raster, Export.image_raster, require("ink/ui/controls").SliderRow.ask }
    InkAwayView.init(self)
    self._library_on_show, self._overview_on_show = nil, nil
    self.symmetry, self.grid_on, self.snap_grid = "off", false, false
    if self.pen_style == "smudge" then self:setPenKind("ballpoint") end   -- (moves pixels: there are none here)
    -- with a pen the finger moves things while it writes; with a finger only the
    -- board opens on moving, and on writing when it is new
    if self.tool == "pen" and not self.palm_reject and not self.model:isEmpty() then self.tool = "pan" end
    self:updateToolbarActive()
end

-- The first paint is all of it, whatever was asked of it before (a card shown at once,
-- from a search).
function BoardView:onShow()
    self._paint_all = true
    return InkAwayView.onShow(self)
end

-- Over a book the reader decides the orientation.
function BoardView:applyStartupOrientation()
    if not self.over_book then return InkAwayView.applyStartupOrientation(self) end
end
function BoardView:orientationSupported()
    return not self.over_book and InkAwayView.orientationSupported(self)
end

-- Pens whose width the canvas keeps in its px: at this board's own size on
-- another reader, and at the zoom in use.
function BoardView:unitZoom() return Cards.unit() / self.model.u end
function BoardView:penZoom() return self.cam.z / self:unitZoom() end
function BoardView:liveWidth() return InkAwayView.liveWidth(self) * self:penZoom() end

-- Nothing of a page: no ruling, no paper of its own, no layers.
function BoardView:paperRGB() return nil end
function BoardView:layersAllowed() return false end
function BoardView:layered() return false end
function BoardView:nbBarHeight() return 0 end
function BoardView:pageSwipes() return false end
function BoardView:zoomedIn() return true end
function BoardView:sidewaysRoom() return true end
function BoardView:minZoom() return 1 end
function BoardView:setToolbarHidden() end
function BoardView:setNbBarHidden() end
function BoardView:reshapeToScreen() return false end
function BoardView:penStripOn() return false end
function BoardView:shelfSnapshot() end
function BoardView:writeLastPage() end

------------------------------------------------------------------------------
-- Layout
------------------------------------------------------------------------------

-- The toolbar's side: as in the split screen beside a book, as the canvas's own
-- over the whole screen.
function BoardView:boardBarSide()
    if self.split then return self:splitBarSide() end
    return self:canvasBarSide()
end

function BoardView:initLayout()
    local W, H = self.screen_w, self.screen_h
    local panel = { x = 0, y = 0, w = W, h = H }
    if self.split then
        local _book, p = self:splitRects()
        panel = { x = p.x, y = p.y, w = p.w, h = p.h }
    end
    self._panel = panel
    self:buildToolbar()
    local side, t = self._vb_side, self._vb_thick
    local a = { x = panel.x, y = panel.y, w = panel.w, h = panel.h }
    self._bar_x, self._bar_y = panel.x, panel.y
    if side == "left" then a.x, a.w = a.x + t, a.w - t
    elseif side == "right" then self._bar_x = panel.x + panel.w - t; a.w = a.w - t
    elseif side == "bottom" then self._bar_y = panel.y + panel.h - t; a.h = a.h - t
    else a.y, a.h = a.y + t, a.h - t end
    self.view = { area_x = a.x, area_y = a.y, area_w = a.w, area_h = a.h,
        canvas_w = a.w, canvas_h = a.h, zoom = 1, pan_x = 0, pan_y = 0 }
    self.canvas.w, self.canvas.h = a.w, a.h
    self.zoom_min = 1
    self.cam = self.cam or { x = 0, y = 0, z = self:unitZoom() }
    self[1] = self.toolbar
end

function BoardView:buildToolbar()
    local function tool(id, icon, again)
        return { id = id, icon = icon, tool = true, cb = function()
            if self.tool == id then if again then again() end else self:setTool(id) end
        end }
    end
    local specs = {
        tool("pan", "pan"),
        tool("pen", "pen", function() self:openPenSettings() end),
        tool("erase", "eraser", function() self:openEraserSettings() end),
        tool("string", "string", function() self:openStringSheet() end),
        { id = "add", icon = "addcard", cb = function() self:openAddSheet() end },
        tool("lasso", "lasso"),
        { id = "undo", icon = "undo", cb = function() self:undo() end },
        { id = "redo", icon = "redo", cb = function() self:redo() end },
        { id = "whole", icon = "whole", cb = function() self:showWhole() end },
        { id = "settings", icon = "menu", cb = function() self:openBoardSheet() end },
    }
    if self.book and not self.book.surface then
        table.insert(specs, { id = "split", icon = self.split and "fullscreen" or "split",
            cb = function() self:setSplit(not self.split and self:splitSide() or nil) end })
    end
    table.insert(specs, { id = "exit", icon = "exit", cb = function() self:closeCanvas() end })
    local side = self:boardBarSide()
    local across = side == "top" or side == "bottom"
    self:buildVBar(specs, across and self._panel.w or self._panel.h, side)
end

function BoardView:sheetTopY()
    if self._vb_side == "top" and not self.split then return (self._vb_thick or 0) + S(6) end
    return S(6)
end

-- Lay it out again (the split screen, the toolbar's side, a turned screen): the
-- middle of what was looked at stays in the middle.
function BoardView:relayout()
    self:flushPending()
    self:cancelBoardTouch()
    self.screen_w, self.screen_h = Screen:getWidth(), Screen:getHeight()
    self.dimen.w, self.dimen.h = self.screen_w, self.screen_h
    self:initLayout()
    self:refreshLabels()   -- (the book beside it has other pages now)
    for _i, k in ipairs({ "canvas_bb", "area_bb", "canvas_panel_bb", "_spare_bb", "_bare_bb" }) do
        if self[k] then self[k]:free(); self[k] = nil end
    end
    self._cpanel_dirty = nil
    self.canvas_bb = Blitbuffer.new(self.view.canvas_w, self.view.canvas_h, Screen.bb:getType())
    self.area_bb = self:newAreaBuffer()
    self:clampCam()
    self:composeCanvas()
    self:renderView()
    self._area_only = false
    self._paint_all = true
end
function BoardView:recomputeArea() self:relayout() end
function BoardView:refitArea() self:relayout() end
function BoardView:fitPageAgain() end
function BoardView:handleScreenResize()
    self:relayout()
    self.orientation = self:orientationClass()
end

-- A turned screen lays the book out again: keep the board and leave.
function BoardView:onSetDimensions()
    if self.over_book then self:closeCanvas(); return end
    return InkAwayView.onSetDimensions(self)
end

-- Beside the book in layout `side`, or over the whole screen (nil).
function BoardView:setSplit(side, force)
    if self.split == side and not force then return end
    local book = self.book
    if side and not (book and book.setReaderArea) then return end
    self:flushPending()
    if side then
        local area = self:splitRects(side)
        if not book:setReaderArea(area.w, area.h, area.x) then
            self:showNotice(_("This book can't be shown beside its board."), 2)
            return
        end
        self:setSetting(Split.SIDE, side)
    else
        book:setReaderArea(nil)
    end
    self.split = side
    self.covers_fullscreen = side == nil   -- (beside it, the reader paints the book)
    self:relayout()
    UIManager:setDirty(side and "all" or self, "full")
end

function BoardView:paintSurround(bb, x, y)
    if not self.split then return InkAwayView.paintSurround(self, bb, x, y) end
    local p = self._panel
    bb:paintRect(x + p.x, y + p.y, p.w, p.h, Blitbuffer.COLOR_WHITE)
    self:paintDivider(bb, x, y, nil, false)
    if self._divider_frac then self:paintDivider(bb, x, y, self._divider_frac, true) end
end

function BoardView:setTool(id)
    if self.tool == id then return end
    self:flushPending()
    self:cancelBoardTouch()
    self:dropSelected()
    self:untie()
    if id == "pan" then self._tool_before_pan = self.tool end
    self.tool = id
    if id ~= "erase" then self:dropBare() end
    self:booxInkUpdate()
    self:refreshToolLabels()
    self:dirtyBar()
    if id == "string" and self.model:count() > 1 and not self:getSetting("inkaway_board_string_told") then
        self:setSetting("inkaway_board_string_told", true)
        self:showNotice(_("Draw from one card to another to tie them with string."), 3)
    end
end

function BoardView:dirtyBar()
    self._paint_all = true   -- (a stroke can begin before this is painted)
    local Geom = require("ui/geometry")
    local sz = self.toolbar:getSize()
    UIManager:setDirty(self, "ui", Geom:new{ x = self._bar_x, y = self._bar_y, w = sz.w, h = sz.h })
end

-- The only floating control is the zoom pill.
function BoardView:fabRect(which)
    if which ~= "zoom" then return nil end
    return InkAwayView.fabRect(self, which)
end

-- The gestures of the canvas that mean something here.
local ACTIONS = { undo = true, redo = true, pan = true, fit = true, refresh = true, eraser = true, lasso = true,
    prev_pen = true, highlighter = true, fav1 = true, fav2 = true, fav3 = true, fav4 = true }
function BoardView:runAction(id)
    if id == "fit" then self:showWhole(); return true end
    if not ACTIONS[id or ""] then return false end
    return InkAwayView.runAction(self, id)
end

-- The page turn buttons turn the book's pages beside it, else slide the board.
function BoardView:onIaKeyFwd() return self:boardKey(1) end
function BoardView:onIaKeyBack() return self:boardKey(-1) end
function BoardView:boardKey(dir)
    if self.split then
        self.book:turn(dir)
    else
        self:flushPending()
        self:panByScreen(0, -dir * floor(self.view.area_h * 0.7))
    end
    return true
end

------------------------------------------------------------------------------
-- The camera: the board point in the middle of the window, and the zoom
------------------------------------------------------------------------------

-- The px of the board at the window's top left, for the camera as it is.
function BoardView:camOrigin()
    local c, v = self.cam, self.view
    return floor(c.x * c.z - v.canvas_w / 2 + 0.5), floor(c.y * c.z - v.canvas_h / 2 + 0.5)
end

-- A screen point on the board, and back.
function BoardView:toBoard(sx, sy)
    local s, v = self.scene, self.view
    return (sx - v.area_x + s.ox) / s.z, (sy - v.area_y + s.oy) / s.z
end
function BoardView:toScreenXY(bx, by)
    local s, v = self.scene, self.view
    return bx * s.z - s.ox + v.area_x, by * s.z - s.oy + v.area_y
end

-- The part of the board that shows: x0, y0, x1, y1.
function BoardView:shownPart()
    local c, v = self.cam, self.view
    local w, h = v.canvas_w / c.z / 2, v.canvas_h / c.z / 2
    return c.x - w, c.y - h, c.x + w, c.y + h
end

-- How far the zoom goes: out until the whole board shows, and at least to a third.
function BoardView:zoomRange()
    local zu = self:unitZoom()
    local fit = Scene.fit(self.model, self.view.canvas_w, self.view.canvas_h, S(16))
    return min(zu / 3, fit), zu * ZOOM_MAX
end

-- Keep something of the board in view: it slides a little way past its last card.
function BoardView:clampCam()
    local c = self.cam
    local lo, hi = self:zoomRange()
    c.z = max(lo, min(hi, c.z))
    local x0, y0, x1, y1 = self.model:bounds(Cards.PAD * self.model.u)
    if not x0 then x0, y0, x1, y1 = -1, -1, 1, 1 end
    if self._drag then   -- (what is being dragged makes the board larger as it goes)
        for _i, e in ipairs(self._drag.items) do
            local a, b, p, q = Model.box(e.ghost)
            x0, y0, x1, y1 = min(x0, a), min(y0, b), max(x1, p), max(y1, q)
        end
    end
    local w, h = self.view.canvas_w / c.z, self.view.canvas_h / c.z
    local past = PAST - 0.5
    -- (a board smaller than the view: anywhere in it)
    local rx, ry = max(past * w, (w - (x1 - x0)) / 2), max(past * h, (h - (y1 - y0)) / 2)
    c.x = max(x0 - rx, min(x1 + rx, c.x))
    c.y = max(y0 - ry, min(y1 + ry, c.y))
end

-- Look at board point (x, y) at zoom z, and show it.
function BoardView:lookAt(x, y, z)
    self:flushPending()
    self.cam = { x = x, y = y, z = z or self.cam.z }
    self:clampCam()
    self:composeCanvas()
    self:redraw()
end

-- The whole board; a second time, back to where it was.
function BoardView:showWhole()
    self:flushPending()
    self:cancelBoardTouch()
    self:closeItemMenu()
    if self.model:isEmpty() then return end
    local v = self.view
    local z, ox, oy = Scene.fit(self.model, v.canvas_w, v.canvas_h, S(16), self:unitZoom() * 1.2)
    local was = self._before_whole
    if was and abs(self.cam.z / z - 1) < 0.01 then
        self._before_whole = nil
        return self:lookAt(was.x, was.y, was.z)
    end
    self._before_whole = { x = self.cam.x, y = self.cam.y, z = self.cam.z }
    self:lookAt((ox + v.canvas_w / 2) / z, (oy + v.canvas_h / 2) / z, z)
end

-- Bring item `it` into view (only as far as needed) and, with `select`, mark it.
function BoardView:showItem(it, select)
    local x0, y0, x1, y1 = Model.box(it)
    local pad = 24 * self.model.u
    x0, y0, x1, y1 = x0 - pad, y0 - pad, x1 + pad, y1 + pad
    local sx0, sy0, sx1, sy1 = self:shownPart()
    local zu = self:unitZoom()
    local readable = self.cam.z >= zu * 0.5
    if readable and x0 >= sx0 and y0 >= sy0 and x1 <= sx1 and y1 <= sy1 then
        if select then self:selectItems({ [it.id] = true }) end
        return
    end
    local z = readable and self.cam.z or zu
    z = min(z, self.view.canvas_w / (x1 - x0), self.view.canvas_h / (y1 - y0))
    if select then self.sel = { ids = { [it.id] = true } } end
    self:lookAt((x0 + x1) / 2, (y0 + y1) / 2, z)
end

function BoardView:setZoom(z, sx, sy)
    local v = self.view
    local lo, hi = self:zoomRange()
    z = max(lo, min(hi, z))
    local zu = self:unitZoom()
    if abs(z / zu - 1) < 0.06 then z = zu end   -- its own size, when it is nearly that
    if abs(z / self.cam.z - 1) < 1e-6 then return false end
    self:settlePan()
    sx, sy = sx or (v.area_x + v.area_w / 2), sy or (v.area_y + v.area_h / 2)
    local bx, by = self:toBoard(sx, sy)
    self._before_whole = nil
    self.cam = { x = bx - (sx - v.area_x - v.area_w / 2) / z, y = by - (sy - v.area_y - v.area_h / 2) / z, z = z }
    self:clampCam()
    self:composeCanvas()
    self:redraw()
    return true
end

function BoardView:zoomStep(dir)
    self:flushPending()
    self:setZoom(self.cam.z * (dir > 0 and ZOOM_RATIO or 1 / ZOOM_RATIO))
end

function BoardView:pinchZoom(ges, dir)
    self:flushPending()
    self:cancelBoardTouch()
    local dist = (ges and ges.distance) or 0
    local ref = min(self.screen_w, self.screen_h) * 0.6
    local factor = 1 + min(dist, ref) / ref
    local pos = ges and ges.pos
    self:setZoom(dir > 0 and self.cam.z * factor or self.cam.z / factor, pos and pos.x, pos and pos.y)
end

-- Slide the board with the finger. The camera moves at once; the window follows as
-- it is shown (see renderView), which on some panels is later than that.
function BoardView:panByScreen(dx, dy)
    local c = self.cam
    local px, py = self:camOrigin()
    c.x, c.y = c.x - dx / c.z, c.y - dy / c.z
    self:clampCam()
    local nx, ny = self:camOrigin()
    if nx == px and ny == py then return end
    self._before_whole = nil
    if self:onAndroid() then
        self._view_stale = true
        self:liveDirty("ui", { x0 = 0, y0 = 0, x1 = self.view.area_w, y1 = self.view.area_h })
        return
    end
    if self:panMapOn() then return self:panMapStep() end
    self:redraw()
end

-- The little map of a pan (colour panels): the board, and the part in view.
function BoardView:panMapRects()
    local v = self.view
    local x0, y0, x1, y1 = self.model:bounds(Cards.PAD * self.model.u)
    local a, b, c, d = self:shownPart()
    if not x0 then x0, y0, x1, y1 = a, b, c, d end
    x0, y0, x1, y1 = min(x0, a), min(y0, b), max(x1, c), max(y1, d)
    local scale = min(v.area_w, v.area_h) / 3 / max(x1 - x0, y1 - y0)
    local line = max(2, floor(S(2)))
    local w, h = max(8 * line, floor((x1 - x0) * scale)), max(8 * line, floor((y1 - y0) * scale))
    local x, y = floor((v.area_w - w) / 2), floor((v.area_h - h) / 2)
    local pad = S(8)
    return { x = x, y = y, w = w, h = h },
        { x = x + floor((a - x0) * scale), y = y + floor((b - y0) * scale),
          w = max(3 * line, floor((c - a) * scale)), h = max(3 * line, floor((d - b) * scale)) },
        line, { x = x - pad, y = y - pad, w = w + 2 * pad, h = h + 2 * pad, r = S(10) }
end

-- The card the map is on changes size as the view passes the board's edge: the last
-- one is put back too.
function BoardView:panMapStep()
    local last = self._map_card
    local _m, _i, _l, card = self:panMapRects()
    self._map_card = card
    if last then self._blit_rect = InkGeom.growRect(self._blit_rect, last.x, last.y, last.x + last.w, last.y + last.h) end
    InkAwayView.panMapStep(self)
    if last then self:liveDirty("fast", { x0 = last.x, y0 = last.y, x1 = last.x + last.w, y1 = last.y + last.h }) end
end

------------------------------------------------------------------------------
-- Drawing
------------------------------------------------------------------------------

-- How cards look on this screen, now.
function BoardView:boardLook()
    return {
        colour = self:colorScreen(),
        paper = function(c) return self:shownPaper(c) end,
        shown = function(c) return self:shownInk(c) end,
        picture = function(path, w, h) return self:cardPicture(path, w, h) end,
        invert = self:nightPictures(),
    }
end

-- A picture at a card's size; the caller frees it. (Read again for another size,
-- not kept: what is kept is the card.)
function BoardView:cardPicture(path, w, h)
    if not (path and Storage.exists(path)) then return nil end
    local ok, src = pcall(function() return RenderImage:renderImageFile(path, false) end)
    if not (ok and src) then return nil end
    local k = min(w / src:getWidth(), h / src:getHeight())
    local sw, sh = max(1, floor(src:getWidth() * k + 0.5)), max(1, floor(src:getHeight() * k + 0.5))
    if sw == src:getWidth() and sh == src:getHeight() then return src end
    local ok2, out = pcall(function() return RenderImage:scaleBlitBuffer(src, sw, sh, false) end)
    if ok2 and out and out ~= src then src:free(); return out end
    return src
end

-- The window drawn anew for the camera.
function BoardView:composeCanvas()
    if not self.canvas_bb then return end
    local s = self.scene
    s.look = self:boardLook()
    s.model = self.model
    local ox, oy = self:camOrigin()
    s:at(self.cam.z, ox, oy)
    self:dropBare()
    self:composeRegion(0, 0, self.view.canvas_w, self.view.canvas_h)
end

-- Part of it (window px): the board there, and a stroke not yet on it.
function BoardView:composeRegion(x0, y0, x1, y1)
    local v = self.view
    x0, y0 = max(0, floor(x0)), max(0, floor(y0))
    x1, y1 = min(v.canvas_w, ceil(x1)), min(v.canvas_h, ceil(y1))
    if x1 <= x0 or y1 <= y0 or not self.canvas_bb then return end
    local r = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
    self.scene:region(self.canvas_bb, r, { skip = self._skip })
    local ops = self.canvas.ops
    if #ops > 0 then
        local ink = {}
        for _i, op in ipairs(ops) do if op.kind ~= "erase" then ink[#ink + 1] = op end end
        self.scene:paintOps(self.canvas_bb, ink, nil, 0, 0, r, v.canvas_w, v.canvas_h)
    end
    self:markCanvasDirty(x0, y0, x1, y1)
end

-- The window moved with the camera: what was already drawn is copied and only the
-- strips that came into view are drawn.
function BoardView:followCam()
    local s, v = self.scene, self.view
    local ox, oy = self:camOrigin()
    local dx, dy = ox - s.ox, oy - s.oy
    if s.z ~= self.cam.z then return self:composeCanvas() end
    if dx == 0 and dy == 0 then return end
    local W, H = v.canvas_w, v.canvas_h
    if abs(dx) >= W or abs(dy) >= H then return self:composeCanvas() end
    local to = self._spare_bb or Blitbuffer.new(W, H, self.canvas_bb:getType())
    local w, h = W - abs(dx), H - abs(dy)
    to:blitFrom(self.canvas_bb, max(0, -dx), max(0, -dy), max(0, dx), max(0, dy), w, h)
    self._spare_bb, self.canvas_bb = self.canvas_bb, to
    s:at(self.cam.z, ox, oy)
    self:dropBare()
    if dy > 0 then self:composeRegion(0, H - dy, W, H) elseif dy < 0 then self:composeRegion(0, 0, W, -dy) end
    local y0, y1 = max(0, -dy), H - max(0, dy)
    if dx > 0 then self:composeRegion(W - dx, y0, W, y1) elseif dx < 0 then self:composeRegion(0, y0, -dx, y1) end
    self:markCanvasDirty(0, 0, W, H)
end

function BoardView:renderView()
    if self.canvas_bb and self.area_bb and not self._following then
        self._following = true
        self:followCam()
        self._following = nil
        self._map_card = nil
    end
    InkAwayView.renderView(self)
    -- (the view moved under something being dragged)
    if self._drag or self._tying then
        self:paintLive{ x0 = 0, y0 = 0, x1 = self.view.area_w, y1 = self.view.area_h }
    end
end

-- A card copied into `bb`. The screen's own bitmap (area_bb) can be turned in
-- software, where a plain copy is made pixel by pixel: there the card is turned once
-- and kept for as long as it is dragged (see paintDrag).
function BoardView:putCard(bb, src, x, y, r)
    local d = self._drag
    local rot = self._area_rot or 0
    if bb ~= self.area_bb or rot == 0 or not d then return Scene.put(bb, src, x, y, r) end
    d.turned = d.turned or {}
    local t = d.turned[src]
    if not t then
        t = self:newPanelBuffer(src:getWidth(), src:getHeight())
        t:blitFrom(src, 0, 0, 0, 0, src:getWidth(), src:getHeight())
        d.turned[src] = t
    end
    local x0, y0 = max(x, r.x0), max(y, r.y0)
    local x1, y1 = min(x + src:getWidth(), r.x1), min(y + src:getHeight(), r.y1)
    if x1 > x0 and y1 > y0 then self:blitPanel(bb, t, rot, x0, y0, x0 - x, y0 - y, x1 - x0, y1 - y0) end
end

-- Show the window's rect `r` as the board is now.
function BoardView:showRect(r, mode, keep)
    if not r then return end
    local v = self.view
    local x0, y0 = max(0, floor(r.x0) - 1), max(0, floor(r.y0) - 1)
    local x1, y1 = min(v.canvas_w, ceil(r.x1) + 1), min(v.canvas_h, ceil(r.y1) + 1)
    if x1 <= x0 or y1 <= y0 then return end
    self:dropBare()
    self:composeRegion(x0, y0, x1, y1)
    self:renderViewRect(x0, y0, x1, y1)
    self:blitAfterStroke({ x0 = x0, y0 = y0, x1 = x1, y1 = y1 })
    if not keep then self:refreshAreaBox(mode or "ui", v.area_x + x0, v.area_y + y0, v.area_x + x1, v.area_y + y1) end
end

local function grow(r, b)
    if not b then return r end
    if not r then return { x0 = b.x0, y0 = b.y0, x1 = b.x1, y1 = b.y1 } end
    r.x0, r.y0, r.x1, r.y1 = min(r.x0, b.x0), min(r.y0, b.y0), max(r.x1, b.x1), max(r.y1, b.y1)
    return r
end
BoardView.growBox = grow

-- The px box of what differs between the board and `was` ({ items, strings }):
-- the cards that changed, as they were and are, and the strings on them.
function BoardView:changedBox(was)
    local m, s = self.model, self.scene
    local now = { items = m.items, strings = m.strings }
    local ids, diff = {}, Model.difference(was.items, now.items)
    local r
    for _i, it in ipairs(diff) do ids[it.id] = true; r = grow(r, s:itemBox(it)) end
    if #diff == 0 and #was.items == #now.items then   -- only their order
        for i, it in ipairs(now.items) do
            if was.items[i] ~= it then r = grow(r, s:itemBox(it)) end
        end
    end
    local function strings(of, other)
        m.items, m.strings = of.items, of.strings
        local there = {}
        for _i, x in ipairs(other.strings) do there[x] = true end
        for _i, x in ipairs(of.strings) do
            if ids[x.a] or ids[x.b] or not there[x] then r = grow(r, s:stringBox(x)) end
            if not there[x] then   -- (a title or sticker has a pin only while it is tied)
                for _j, id in ipairs({ x.a, x.b }) do
                    local it = m:get(id)
                    if it and Cards.unframed(it) then r = grow(r, s:itemBox(it)) end
                end
            end
        end
    end
    if was.strings ~= now.strings or next(ids) then
        strings(was, now)
        strings(now, was)
    end
    m.items, m.strings = now.items, now.strings
    return r
end

-- Change the board (see Model:apply) and show it. `quiet`: part of the step before.
function BoardView:change(c, quiet, mode)
    local was = { items = self.model.items, strings = self.model.strings }
    local empty = self.model:isEmpty()
    self.model:apply(c, quiet)
    self:boardChanged()
    local r = self:changedBox(was)
    if empty then r = { x0 = 0, y0 = 0, x1 = self.view.canvas_w, y1 = self.view.canvas_h } end   -- (the hint goes)
    self:showRect(r, mode)
    return r
end

-- The board is another than was saved: a save follows.
function BoardView:boardChanged()
    self.canvas.rev = self.canvas.rev + 1
    self:wakeAutosave()
end

-- Marks that are no part of the board: what is selected, its handles, the card a
-- string is being tied from, and how to start on an empty one.
function BoardView:paintPageEdges(bb, x, y)
    local v = self.view
    local ox, oy = x + v.area_x, y + v.area_y
    if self.model:isEmpty() and not self.capturing and #self.canvas.ops == 0 then self:paintHint(bb, ox, oy) end
    if self._drag or self._tying then return end
    if self._tie_from then
        local it = self.model:get(self._tie_from)
        if it then self:paintFrame(bb, ox, oy, it) end
    end
    if self.sel then
        local one = self:selectedOne()
        for id in pairs(self.sel.ids) do
            local it = self.model:get(id)
            if it then self:paintFrame(bb, ox, oy, it) end
        end
        for _i, h in ipairs(one and self:handles(one) or {}) do
            local s = S(16)
            self:clipRect(bb, ox, oy, h.x - s / 2, h.y - s / 2, s, s, Blitbuffer.COLOR_BLACK)
            self:clipRect(bb, ox, oy, h.x - s / 2 + S(3), h.y - s / 2 + S(3), s - 2 * S(3), s - 2 * S(3), Blitbuffer.COLOR_WHITE)
        end
    end
end

-- A rect in window px, kept to the drawing area.
function BoardView:clipRect(bb, ox, oy, x, y, w, h, color)
    local v = self.view
    local x0, y0 = max(0, floor(x + 0.5)), max(0, floor(y + 0.5))
    local x1, y1 = min(v.area_w, floor(x + w + 0.5)), min(v.area_h, floor(y + h + 0.5))
    if x1 > x0 and y1 > y0 then bb:paintRect(ox + x0, oy + y0, x1 - x0, y1 - y0, color) end
end

-- The thick frame of a selected or aimed-at item, as a window px box.
function BoardView:frameBox(it)
    local x0, y0, x1, y1 = Model.box(it)
    if Model.isCard(it) then x0, y0, x1, y1 = it.x, it.y, it.x + it.w, it.y + it.h end
    local a, b = self.scene:px(x0, y0)
    local c, d = self.scene:px(x1, y1)
    local p = S(4)
    return { x0 = a - p, y0 = b - p, x1 = c + p, y1 = d + p }
end
function BoardView:paintFrame(bb, ox, oy, it)
    local f = self:frameBox(it)
    local t = S(3)
    self:clipRect(bb, ox, oy, f.x0 - t, f.y0 - t, f.x1 - f.x0 + 2 * t, t, Blitbuffer.COLOR_BLACK)
    self:clipRect(bb, ox, oy, f.x0 - t, f.y1, f.x1 - f.x0 + 2 * t, t, Blitbuffer.COLOR_BLACK)
    self:clipRect(bb, ox, oy, f.x0 - t, f.y0, t, f.y1 - f.y0, Blitbuffer.COLOR_BLACK)
    self:clipRect(bb, ox, oy, f.x1, f.y0, t, f.y1 - f.y0, Blitbuffer.COLOR_BLACK)
end

-- What an empty board says.
function BoardView:paintHint(bb, ox, oy)
    local v = self.view
    local w = min(v.area_w - S(32), S(420))
    if w < S(80) then return end
    if not self._hint or self._hint_w ~= w then
        if self._hint then self._hint:free() end
        local lines = { _("An empty board, as large as you need."),
            _("Hold anywhere to add a note, a title or a picture, or just write.") }
        if self.book then
            table.insert(lines, _("In the book, select a passage and choose Add to board."))
        end
        table.insert(lines, _("Then tie things together with string."))
        self._hint = TextBoxWidget:new{ text = table.concat(lines, "\n\n"), width = w, alignment = "center",
            face = Font:getFace("cfont", 18), fgcolor = Blitbuffer.Color8(0x55) }
        self._hint_w = w
    end
    local h = self._hint:getSize().h
    if h > v.area_h - S(16) then return end
    self._hint:paintTo(bb, ox + floor((v.area_w - w) / 2), oy + floor((v.area_h - h) / 2))
end

------------------------------------------------------------------------------
-- The pen: a finished stroke goes onto the board
------------------------------------------------------------------------------

function BoardView:beginStroke(sx, sy)
    if self._view_stale or self.scene.z ~= self.cam.z then self:renderView() end
    self:dropSelected()
    if self.model:isEmpty() then self:refreshArea() end   -- (the hint goes)
    return InkAwayView.beginStroke(self, sx, sy)
end

function BoardView:finalizeStroke()
    if not self.capturing then return end
    InkAwayView.finalizeStroke(self)
    self:takeInk()
end

-- Everything drawn on the window since, onto the board.
function BoardView:takeInk()
    local ops = self.canvas.ops
    if #ops == 0 then return end
    self.canvas.ops, self.canvas.undo_stack, self.canvas.redo_stack = {}, {}, {}
    for _i, op in ipairs(ops) do
        local ok, err = xpcall(function()
            if op.kind == "erase" then self:eraseAlong(op) else self:keepStroke(op) end
        end, debug.traceback)
        if not ok then
            logger.warn("Ink Away board: a stroke was not kept:", err)
            self:composeCanvas(); self:redraw()
        end
    end
end

-- An op of the window in board units, its own (0, 0) at board point (x, y).
function BoardView:opToBoard(op, x, y)
    local s = self.scene
    local c = Canvas.cloneOp(nil, op)
    Canvas.translateOp(c, s.ox, s.oy)
    if s.z ~= 1 then Transform.scale(c, 0, 0, 1 / s.z) end
    Canvas.translateOp(c, -x, -y)
    return c
end

-- The card a stroke was made on: the one under most of it (nil: the board itself).
function BoardView:cardUnder(op)
    local pts = op.pts
    if not pts then return nil end
    local s, m = self.scene, self.model
    local n = floor(#pts / 2)
    local step = max(1, floor(n / 16))
    local hits, best, total = {}, nil, 0
    local slop = 5 * m.u
    for i = 1, n, step do
        local x, y = (pts[2 * i - 1] + s.ox) / s.z, (pts[2 * i] + s.oy) / s.z
        local it = m:cardAt(x, y) or m:cardAt(x, y, slop)
        total = total + 1
        if it then
            hits[it] = (hits[it] or 0) + 1
            if not best or hits[it] > hits[best] then best = it end
        end
    end
    if best and hits[best] * 2 >= total then return best end
end

function BoardView:keepStroke(op)
    local m = self.model
    local empty = m:isEmpty()
    local x0, y0, x1, y1 = Canvas.opBox(op)
    if not x0 then return end
    local card = self:cardUnder(op)
    local now = self:nowMs()
    if not card then   -- loose: with the strokes made just before, when it is near them
        local last = m.items[#m.items]
        local l = self._loose
        if l and last and last.id == l.id and last.k == "ink" and #last.ops < JOIN_MAX and now - l.at < JOIN_SEC * 1000 then
            local a, b, c, d = Model.box(last)
            local g = JOIN_GAP * m.u
            local s = self.scene
            local ox0, oy0, ox1, oy1 = (x0 + s.ox) / s.z, (y0 + s.oy) / s.z, (x1 + s.ox) / s.z, (y1 + s.oy) / s.z
            if ox0 <= c + g and ox1 >= a - g and oy0 <= d + g and oy1 >= b - g then card = last end
        end
    end
    local item
    if card then
        local bop = self:opToBoard(op, card.x, card.y)
        item = Model.withOp(card, bop)
        m:apply{ set = { item } }
        self.scene:added(card, item, bop)
    else
        local s = self.scene
        local x, y = floor((x0 + s.ox) / s.z), floor((y0 + s.oy) / s.z)
        item = { k = "ink", x = x, y = y, ops = { self:opToBoard(op, x, y) } }
        m:apply{ add = { item } }
    end
    if item.k == "ink" then self._loose = { id = item.id, at = now } end
    self:boardChanged()
    -- the window shows it already, on top: drawn again only where something lies
    -- over it (a card above this one, a string's word)
    local box = { x0 = x0 - 1, y0 = y0 - 1, x1 = x1 + 1, y1 = y1 + 1 }
    local over = empty
    for i = m:index()[item.id] + 1, #m.items do
        if Scene.meets(self.scene:itemBox(m.items[i]), box) then over = true; break end
    end
    for _i, st in ipairs(m.strings) do
        if not over and st.t and st.t ~= "" and Scene.meets(self.scene:stringBox(st), box) then over = true end
    end
    if empty then self:refreshArea() elseif over then self:showRect(box) end
    if item.k ~= "ink" then   -- (its pin stays over the ink)
        local px, py = self.scene:px(item.x, item.y)
        local pin = Rope.PIN * m.u * self.cam.z
        local cx = px + item.w * self.cam.z / 2
        local pr = { x0 = cx - pin, y0 = py - pin, x1 = cx + pin, y1 = py + pin }
        if not over and Scene.meets(pr, box) then self:showRect(pr) end
    end
end

------------------------------------------------------------------------------
-- The eraser
------------------------------------------------------------------------------

-- The window as it is without any ink, which the eraser shows under it. Made when
-- an eraser first touches down there, gone with any change under it.
function BoardView:bareBoard()
    if self._bare_bb then return self._bare_bb end
    local v = self.view
    local bb = self._bare_keep or Blitbuffer.new(v.canvas_w, v.canvas_h, self.canvas_bb:getType())
    self._bare_keep = nil
    self.scene:region(bb, { x0 = 0, y0 = 0, x1 = v.canvas_w, y1 = v.canvas_h }, { bare = true })
    self._bare_bb = bb
    return bb
end
function BoardView:dropBare()
    -- (during a stroke it stays: the eraser is using it)
    if self.capturing or not self._bare_bb then return end
    self._bare_bb:free()
    self._bare_bb = nil
end
function BoardView:eraseRevealBB() return self:bareBoard() end
function BoardView:barePaperBB() return self:bareBoard() end

-- An eraser stroke: the ink under it is cut, on every card it crossed. When it
-- crossed none, the strings it crossed are cut.
function BoardView:eraseAlong(op)
    local s, m = self.scene, self.model
    local pts = {}
    for i = 1, #op.pts, 2 do pts[i], pts[i + 1] = (op.pts[i] + s.ox) / s.z, (op.pts[i + 1] + s.oy) / s.z end
    local er = op.width / 2 / s.z
    local x0, y0, x1, y1 = InkGeom.bounds(pts)
    x0, y0, x1, y1 = x0 - er, y0 - er, x1 + er, y1 + er
    local set, del, box = {}, {}, nil
    for _i, it in ipairs(m.items) do
        local b = Model.opsBox(it.ops)
        if b and it.x + b[1] < x1 and x0 < it.x + b[3] and it.y + b[2] < y1 and y0 < it.y + b[4] then
            local rel = {}
            for i = 1, #pts, 2 do rel[i], rel[i + 1] = pts[i] - it.x, pts[i + 1] - it.y end
            local left, changed = Cut.ops(it.ops, rel, er)
            if changed then
                local kept = {}
                for _j, o in ipairs(left) do o.cut_of = nil; kept[o] = true end
                for _j, o in ipairs(it.ops) do   -- what was cut is drawn again whole
                    if not kept[o] then
                        local a, b2, c, d = Canvas.opBox(o)
                        box = grow(box, { x0 = (it.x + a) * s.z - s.ox - 2, y0 = (it.y + b2) * s.z - s.oy - 2,
                            x1 = (it.x + c) * s.z - s.ox + 2, y1 = (it.y + d) * s.z - s.oy + 2 })
                    end
                end
                if #left == 0 and it.k == "ink" then del[#del + 1] = it.id
                else set[#set + 1] = Model.with(it, { ops = #left > 0 and left or false }) end
            end
        end
    end
    local wiped = { x0 = x0 * s.z - s.ox, y0 = y0 * s.z - s.oy, x1 = x1 * s.z - s.ox, y1 = y1 * s.z - s.oy }
    if #set + #del > 0 then
        m:apply{ set = set, del = del }
        self:boardChanged()
        self:showRect(grow(wiped, box), "ui")
        return
    end
    -- nothing was drawn there: the window is as it was, but for the strings
    local cut = self:stringsAcross(pts, er)
    if #cut > 0 then
        self:change{ cut = cut }
    end
end

-- The strings an eraser's path (board units) goes across, where they show: not those
-- it only brushed, or that lie under a card it rubbed on.
function BoardView:stringsAcross(pts, er)
    local m, cut = self.model, {}
    local len = 0
    for i = 3, #pts, 2 do len = len + math.sqrt((pts[i] - pts[i - 2]) ^ 2 + (pts[i + 1] - pts[i - 1]) ^ 2) end
    if len < 10 * m.u then return cut end
    for _i, st in ipairs(m.strings) do
        local ax, ay, bx, by = m:ends(st)
        local x0, y0, x1, y1 = Rope.box(ax, ay, bx, by, m.u)
        local ex0, ey0, ex1, ey1 = InkGeom.bounds(pts)
        if x0 < ex1 + er and ex0 - er < x1 and y0 < ey1 + er and ey0 - er < y1 then
            local curve = Rope.points(ax, ay, bx, by, m.u)
            local hit
            for i = 1, #pts - 3, 2 do
                for j = 1, #curve - 3, 2 do
                    if InkGeom.segSegDist2(pts[i], pts[i + 1], pts[i + 2], pts[i + 3],
                            curve[j], curve[j + 1], curve[j + 2], curve[j + 3]) < 0.01 then
                        local mx, my = (curve[j] + curve[j + 2]) / 2, (curve[j + 1] + curve[j + 3]) / 2
                        if not m:cardAt(mx, my) then hit = true end
                    end
                end
                if hit then break end
            end
            if hit then cut[#cut + 1] = st.id end
        end
    end
    return cut
end

-- Erase whole strokes (the Eraser sheet's setting): each stroke goes as it is touched.
function BoardView:wipeBegin(sx, sy)
    self._wipe = { path = {}, removed = 0, rows = {}, boxes = {}, areas = {} }
    self.capturing, self.pending_lift = true, nil
    self:addScreenPoint(sx, sy, true)
end

function BoardView:wipeTo(sx, sy)
    local w, s, m = self._wipe, self.scene, self.model
    local cx, cy = self:toCanvasClamped(sx, sy)
    local ax, ay = w.x or cx, w.y or cy
    w.x, w.y = cx, cy
    w.path[#w.path + 1], w.path[#w.path + 2] = (cx + s.ox) / s.z, (cy + s.oy) / s.z
    local r = self:liveWidth() / 2 / s.z
    local x0, y0 = (min(ax, cx) + s.ox) / s.z - r, (min(ay, cy) + s.oy) / s.z - r
    local x1, y1 = (max(ax, cx) + s.ox) / s.z + r, (max(ay, cy) + s.oy) / s.z + r
    for _i, it in ipairs(m.items) do
        local b = Model.opsBox(it.ops)
        if b and it.x + b[1] < x1 and x0 < it.x + b[3] and it.y + b[2] < y1 and y0 < it.y + b[4] then
            local seg = { (ax + s.ox) / s.z - it.x, (ay + s.oy) / s.z - it.y, (cx + s.ox) / s.z - it.x, (cy + s.oy) / s.z - it.y }
            local left = {}
            for _j, op in ipairs(it.ops) do
                if not Wipe.hits(op, seg, r, huge, huge, w.rows) then left[#left + 1] = op end
            end
            if #left < #it.ops then
                local c = #left == 0 and it.k == "ink" and { del = { it.id } }
                    or { set = { Model.with(it, { ops = #left > 0 and left or false }) } }
                local was = { items = m.items, strings = m.strings }
                m:apply(c, w.removed > 0)
                w.removed = w.removed + 1
                self:boardChanged()
                local box = self:changedBox(was)
                self:showRect(box, nil, true)
                self:liveDirty("ui", box, 1)
                w.flash = grow(w.flash, box)
            end
        end
    end
end

function BoardView:wipeEnd()
    local w = self._wipe
    self._wipe = nil
    if w.removed == 0 then
        local cut = self:stringsAcross(w.path, self:liveWidth() / 2 / self.scene.z)
        if #cut > 0 then self:change{ cut = cut } end
        return
    end
    if self:colourPanel() then self:liveFlush()
    elseif w.flash then self:liveDrop(); self:dirtyAreaRect(self:cleanMode(), w.flash, 2) end
    self:afterCommit()
end

function BoardView:wipeCancel()
    local w = self._wipe
    self._wipe = nil
    if w and w.removed > 0 then
        self.model:undo()
        self.model.redo_stack = {}
        self:composeCanvas()
    end
end

------------------------------------------------------------------------------
-- Undo
------------------------------------------------------------------------------

local function stepBoard(self, how, none)
    self:flushPending()
    self:cancelBoardTouch()
    self:untie()
    self:closeItemMenu()
    local m = self.model
    local was = { items = m.items, strings = m.strings }
    if not m[how](m) then
        self:showNotice(none, 1)
        return false
    end
    self:boardChanged()
    self._loose = nil
    if self.sel then   -- what is selected may be gone
        for id in pairs(self.sel.ids) do if not m:get(id) then self.sel.ids[id] = nil end end
        if not next(self.sel.ids) then self.sel = nil end
        self._full_blit = true
    end
    local r = self:changedBox(was)
    if not r then return true end
    local v = self.view
    if r.x1 <= 0 or r.y1 <= 0 or r.x0 >= v.canvas_w or r.y0 >= v.canvas_h then
        -- it was somewhere else: go there, or it would look as if nothing happened
        local s = self.scene
        self:lookAt(((r.x0 + r.x1) / 2 + s.ox) / s.z, ((r.y0 + r.y1) / 2 + s.oy) / s.z)
    elseif m:isEmpty() or #was.items == 0 then
        self:composeCanvas(); self:redraw()
    else
        self:showRect(grow(r, { x0 = r.x0 - S(12), y0 = r.y0 - S(12), x1 = r.x1 + S(12), y1 = r.y1 + S(12) }))
    end
    return true
end

function BoardView:undo() return stepBoard(self, "undo", _("Nothing to undo.")) end
function BoardView:redo() return stepBoard(self, "redo", _("Nothing to redo.")) end

------------------------------------------------------------------------------
-- The file
------------------------------------------------------------------------------

function BoardView:docKindLabel() return _("Board") end
function BoardView:docHasContent() return not self.model:isEmpty() end
function BoardView:docChanged() return self.dirty or self.model.rev ~= self._saved_rev end
function BoardView:resetSaveState()
    self._saved_rev = self.model.rev
    self._page_rev = self.canvas.rev
    self.dirty = false
end
-- (a board is not the document the canvas opens on)
function BoardView:rememberDoc() end

-- Put another board on the screen.
function BoardView:takeModel(model)
    self.model = model
    self.scene:drop()
    self.scene.model = model
    self.sel, self._loose, self._before_whole = nil, nil, nil
    self.canvas.ops = {}
    local zu = self:unitZoom()
    local at = self:savedPlace()
    if at then
        self.cam = { x = at.x, y = at.y, z = at.z * zu }
    else
        local v = self.view
        local z, ox, oy = Scene.fit(model, v.canvas_w, v.canvas_h, S(16), zu)
        z = max(z, zu * 0.5)
        self.cam = model:isEmpty() and { x = 0, y = 0, z = zu }
            or { x = (ox + v.canvas_w / 2) / z, y = (oy + v.canvas_h / 2) / z, z = z }
        if not model:isEmpty() then
            local x0, y0, x1, y1 = model:bounds()
            self.cam.x, self.cam.y = (x0 + x1) / 2, (y0 + y1) / 2
        end
    end
    self:clampCam()
    self:refreshLabels()
end

-- The pages a board's passages of this book say: as the reader counts them now (a
-- larger font, the book beside the board, another page). Not a change: no undo step,
-- nothing to save; the steps to undo say the same pages.
function BoardView:refreshLabels()
    local book, m = self.book, self.model
    if not book then return end
    local label_of, done = {}, {}
    local function relabel(list)
        if done[list] then return done[list] end
        local out = list
        for i, it in ipairs(list) do
            local src = it.k == "quote" and it.src
            if src and self:ofThisBook(src) then
                local label = label_of[src]
                if label == nil then
                    local ok, l = pcall(book.passageLabel, book, src)
                    label = ok and l ~= "" and l or false
                    label_of[src] = label
                end
                if label and label ~= src.label then
                    if out == list then out = {}; for k, v in ipairs(list) do out[k] = v end end
                    local new = {}
                    for k, v in pairs(src) do new[k] = v end
                    new.label = label
                    out[i] = Model.with(it, { src = new })
                    label_of[new] = label
                end
            end
        end
        done[list] = out
        return out
    end
    m.items = relabel(m.items)
    for _i, stack in ipairs({ m.undo_stack, m.redo_stack }) do
        for _j, e in ipairs(stack) do e.items = relabel(e.items) end
    end
end

function BoardView:labelsChanged()
    local before = self.model.items
    self:refreshLabels()
    if self.model.items ~= before and self.canvas_bb then
        self:composeCanvas()
        self:redraw()
    end
end

-- Where a board was last looked at, kept by its path: x, y and the zoom of its own
-- size. (Kept apart from the board: looking around is no change to save or send.)
function BoardView:savedPlace()
    local all = self:getSetting(CAMS)
    for _i, p in ipairs(type(all) == "table" and all or {}) do
        if p.path == self.doc_path and type(p.x) == "number" and type(p.y) == "number" and type(p.z) == "number" then
            return p
        end
    end
end
function BoardView:savePlace()
    if not (self.doc_path and self.doc_written and self.cam) then return end
    local out = { { path = self.doc_path, x = floor(self.cam.x), y = floor(self.cam.y), z = self.cam.z / self:unitZoom() } }
    local all = self:getSetting(CAMS)
    for _i, p in ipairs(type(all) == "table" and all or {}) do
        if p.path ~= self.doc_path and #out < CAMS_MAX then out[#out + 1] = p end
    end
    self:setSetting(CAMS, out)
end

function BoardView:openDocument(path)
    local data, err = Project.load(path)
    if not (data and Project.isBoard(data)) then
        self:tell(_("Could not open that file.\n") .. tostring(err or _("It is not a board.")))
        return false
    end
    if self.doc_path then self:leaveDocument() end
    self.doc_path, self.doc_written = path, true
    self.board_book = type(data.book) == "table" and data.book or nil
    self.export_opts = type(data.export) == "table" and data.export or nil
    self:takeModel(Model.fromData(data))
    self:resetSaveState()
    self:syncNoteOpened(path)
    return true
end

-- What a new board's file says of the book it is for.
function BoardView:bookHead()
    if not self.book then return nil end
    local info = self.book:notesInfo()
    local doc = self.book.ui and self.book.ui.document
    return { title = info.title, author = info.author, md5 = info.md5, file = doc and doc.file or nil }
end

-- The board to open: the one asked for, else the book's own, else a new one for it.
function BoardView:openStartDocument()
    local info = self.book and self.book:notesInfo() or nil
    local path = self.open_path
    if not path and self.book then path = BoardFile.forBook(self:libraryDir(), self.book:boardPath(), info) end
    if path and Storage.exists(path) and self:openDocument(path) then return end
    self.board_book = self:bookHead()
    self.doc_path = path or self.new_dir and Storage.uniquePath(self.new_dir, Library.defaultName(_("Board")), Project.EXT)
        or BoardFile.newPath(self:libraryDir(), Library.defaultName(_("Board")))
    self.doc_written = false
    self:takeModel(Model.new(Cards.unit()))
    self:resetSaveState()
end

function BoardView:saveDocument(force)
    if not self.doc_path then return true end
    if not (force or self:docChanged()) then return true end
    if not self.doc_written and not self:docHasContent() then return true end
    local path = self.doc_path
    if not self.doc_written then
        Storage.ensureDir(Storage.dirName(path))
        if Storage.exists(path) then path = Storage.uniquePath(Storage.dirName(path), Storage.stem(path), Project.EXT) end
    end
    local v = self.view
    local ok, err = Storage.writeAtomic(path, self.model:serialize(v.canvas_w, v.canvas_h,
        { book = self.board_book, export = self.export_opts }))
    if not ok then
        logger.warn("InkAway: saving failed:", path, err)
        if not self._save_failed then
            self._save_failed = true
            self:tell(string.format(_("Could not save:\n%s\n\n%s"), path, tostring(err)))
        end
        return false
    end
    self._save_failed = nil
    local fresh = not self.doc_written
    if fresh then Folder.update(Storage.dirName(path), function(d) Folder.add(d, Storage.baseName(path)) end) end
    self.doc_path, self.doc_written = path, true
    self:resetSaveState()
    self._save_waited = 0
    self:syncNoteSaved()
    self:linkBook()
    return true
end

-- The book remembers its board, and which of its passages are on it (for the pins
-- it shows, see ink/board/book.lua).
function BoardView:linkBook()
    local book = self.book
    if not (book and self.doc_written) then return end
    local ok, err = pcall(book.linkBoard, book, self.doc_path, self.model, self.board_book)
    if not ok then logger.warn("Ink Away board: the book was not told:", err) end
end

function BoardView:renameDocument(name)
    InkAwayView.renameDocument(self, name)
    self:linkBook()
end

-- Show a passage's place in its book: beside the board when it is this book, else the
-- book is opened there.
function BoardView:goToPassage(it)
    local src, book = it.src, self.book
    if self:ofThisBook(src) then
        self:flushPending()
        self:dropSelected()
        if not self.split then self:setSplit(self:splitSide()) end
        if self.split then
            self:showItem(self.model:get(it.id) or it, true)
            return book:goToPassage(src)
        end
        self:closeCanvas()   -- (it can't be shown beside it)
        return book:goToPassage(src)
    end
    local file = src.file or (self.board_book and (src.md5 or self.board_book.md5) == self.board_book.md5 and self.board_book.file)
    if not (file and Storage.exists(file)) then
        self:tell(src.title and string.format(_("\u{201C}%s\u{201D} is not on this reader where it was."), src.title)
            or _("The book is not on this reader where it was."))
        return
    end
    self:closeCanvas()
    -- (the canvas and the library under it go too)
    for _i, w in ipairs(self:inkAwayUnder()) do pcall(w.closeCanvas, w) end
    require("ink/reader/book").goWhenOpen(file, src)
end

-- The Ink Away screens under this one.
function BoardView:inkAwayUnder()
    local out = {}
    for _i, e in ipairs(UIManager._window_stack or {}) do
        local w = e.widget
        if w ~= self and type(w) == "table" and w.name == "inkaway_view" and w.closeCanvas then out[#out + 1] = w end
    end
    return out
end

------------------------------------------------------------------------------
-- Closing
------------------------------------------------------------------------------

function BoardView:onCloseWidget()
    local book = self.book
    if book and book._board_view == self then book._board_view = nil end
    self:cancelBoardTouch()
    self:closeItemMenu()
    if self.split and book then
        self.split = nil
        book:setReaderArea(nil)
    end
    self:savePlace()
    UIManager:unschedule(self._drag_cb)
    UIManager:unschedule(self._edge_cb)
    InkAwayView.onCloseWidget(self)
    local was = self._was_raster
    Export.text_raster, Export.image_raster = was[1], was[2]
    require("ink/ui/controls").SliderRow.ask = was[3]
    if self.on_closed then UIManager:nextTick(self.on_closed) end
end

function BoardView:free()
    self.scene:free()
    for _i, k in ipairs({ "_spare_bb", "_bare_bb" }) do
        if self[k] then self[k]:free(); self[k] = nil end
    end
    if self._hint then self._hint:free(); self._hint = nil end
    InkAwayView.free(self)
end

for _i, part in ipairs({ "touch", "sheets" }) do
    for name, fn in pairs(require("ink/board/" .. part)) do
        assert(rawget(BoardView, name) == nil, "two definitions of BoardView." .. name)
        BoardView[name] = fn
    end
end

return BoardView
