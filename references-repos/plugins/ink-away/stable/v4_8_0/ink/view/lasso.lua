--[[
The lasso: loop around anything on the page (pen strokes, shapes, fills,
pictures, text boxes) to select it, and a lasso tap pastes what was cut or
copied, on any page of any document. What a loop selects is handled by
ink/view/selection.lua: its frame, handles and menu.
Part of InkAwayView (see ink/view.lua).
]]

local GeomUI = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Device = require("device")
local _ = require("ink/l10n")
local Canvas = require("ink/canvas")
local Clipboard = require("ink/clipboard")
local Clips = require("ink/clips")
local Cut = require("ink/cut")
local InkGeom = require("ink/geom")

local opInPoly = Canvas.opInPoly

local Screen = Device.screen

local InkAwayView = {}

------------------------------------------------------------------------------
-- Lasso select. A drawing and a notebook page are both op lists, so it works the
-- same on either.
------------------------------------------------------------------------------

-- How close (canvas px) to the lasso's line writing still counts as inside it:
-- about 2.5 mm on screen, whatever the zoom.
function InkAwayView:lassoSlop()
    return Screen:scaleBySize(16) / ((self.view and self.view.zoom) or 1)
end

-- Pick every op the lasso loop holds (canvas coords; see Canvas.opInPoly), as
-- it shows. A notebook or a drawing without layers keeps its eraser strokes
-- over the ink, so ink partly rubbed out is cut where they went first (as one
-- quiet undo step, see Canvas:pushHistory) and only the pieces in the loop are
-- taken; ink rubbed out whole is not taken at all (#102). Otherwise a copy, a
-- move or Bring to front would carry the rubbed-out ink out from under them.
function InkAwayView:computeSelection(poly)
    local c = self.canvas
    local ops = c.ops
    local slop = self:lassoSlop()
    local hidden = function(op) return not self:editableOp(op) end
    local erasers = Cut.erasers(ops, self.view.canvas_w, self.view.canvas_h, hidden)
    local last = erasers[#erasers] and erasers[#erasers].i or 0
    -- the loop's box: an op whose box misses it cannot be in the loop
    local lx0, ly0, lx1, ly1 = InkGeom.bounds(poly)
    lx0, ly0, lx1, ly1 = lx0 - slop, ly0 - slop, lx1 + slop, ly1 + slop
    local idxs, cuts = {}, {}
    -- picks made by the centre alone, and whether anything was picked outright
    local by_centre, outright = {}, false
    local function picks(i, op)
        local hit, why = opInPoly(op, poly, slop)
        if hit and why == "centre" then by_centre[i] = true elseif hit then outright = true end
        return hit
    end
    for i, op in ipairs(ops) do
        if op.kind ~= "erase" and op.kind ~= "smudge" and self:editableOp(op) then
            local seen
            if i < last then
                local x0, y0, x1, y1 = Canvas.opBox(op)
                if x0 and x1 >= lx0 and x0 <= lx1 and y1 >= ly0 and y0 <= ly1 then
                    seen = Cut.asSeen(ops, i, erasers)
                end
            end
            if not seen then
                if picks(i, op) then idxs[#idxs + 1] = i end
            else
                local took = {}
                for k, piece in ipairs(seen) do
                    if opInPoly(piece, poly, slop) then took[k] = true; outright = true end
                end
                if next(took) then
                    idxs[#idxs + 1] = i
                    cuts[i] = { pieces = seen, took = took }
                end
            end
        end
    end
    -- A loop drawn inside a big shape, round something that lies in it (a word in
    -- a box): the loop holds the shape's centre too, but the shape is not what was
    -- looped. So when something is picked outright, a pick made by the centre
    -- alone is set aside if the loop lies wholly inside its box. A loop round the
    -- empty middle of a shape still takes the shape.
    if outright and next(by_centre) then
        local bx0, by0, bx1, by1 = InkGeom.bounds(poly)
        local kept = {}
        for _, i in ipairs(idxs) do
            local keep = true
            if by_centre[i] then
                local x0, y0, x1, y1 = Canvas.opBox(ops[i])
                keep = not (x0 and x0 <= bx0 and y0 <= by0 and x1 >= bx1 and y1 >= by1)
            end
            if keep then kept[#kept + 1] = i end
        end
        idxs = kept
    end
    if next(cuts) then
        -- a sticker's other parts come along whole, as they show
        idxs = require("ink/stickers").expand(ops, idxs)
        for _, i in ipairs(idxs) do
            if not cuts[i] and i < last then
                local seen = Cut.asSeen(ops, i, erasers)
                if seen then cuts[i] = { pieces = seen } end
            end
        end
        idxs = self:cutToSeen(idxs, cuts)
    end
    return self:selectOps(idxs, "lasso")
end

-- Put the pieces in `cuts` (index -> { pieces, took }; took = nil for all of
-- them) in place of the ops they were cut from, as one quiet undo step, and
-- return the indices of `idxs` as they are now, the cut ones by the pieces taken.
function InkAwayView:cutToSeen(idxs, cuts)
    local c = self.canvas
    local want = {}
    for _, i in ipairs(idxs) do want[i] = true end
    c:pushHistory(true)
    local new, out = {}, {}
    for i, op in ipairs(c.ops) do
        local cut = cuts[i]
        if cut then
            for k, piece in ipairs(cut.pieces) do
                new[#new + 1] = piece
                if want[i] and (not cut.took or cut.took[k]) then out[#out + 1] = #new end
            end
        else
            new[#new + 1] = op
            if want[i] then out[#out + 1] = #new end
        end
    end
    c.ops = new
    c.rev = c.rev + 1
    self:markDirty()
    return out
end

-- Close the lasso loop, select what it encircled, and show its frame and menu.
function InkAwayView:lassoFinish()
    self.lassoing = false
    local scr = self.lasso_scr
    self.lasso_scr = nil
    if not scr or #scr < 6 then    -- need at least 3 points for an area
        self:redraw()
        return
    end
    local poly = {}
    for i = 1, #scr, 2 do
        local cx, cy = InkGeom.toCanvas(self.view, scr[i], scr[i + 1])
        poly[#poly + 1] = cx; poly[#poly + 1] = cy
    end
    local got = self:computeSelection(poly)
    self:redraw()
    if got then
        self:openSelectionMenu()
    else
        self:showNotice(_("Nothing inside the loop."), 2)
    end
end

-- Paste the clipboard: centred on screen point `pos`, or where it was cut from.
-- The pasted ops become the selection, ready to be dragged into place.
function InkAwayView:pasteAt(pos)
    if Clipboard.count() == 0 then return end
    local cx, cy
    if pos then cx, cy = InkGeom.toCanvas(self.view, pos.x, pos.y) end
    self:flushPending()
    self:layerReady()
    self.canvas:pushHistory()
    local idxs = {}
    local taken = Clipboard.take(cx, cy)
    require("ink/stickers").rekey(taken)   -- (a pasted sticker is a new one)
    for _, op in ipairs(taken) do
        -- a screen clip goes into the page as a copy of its own, so it outlasts the clips folder
        if op.kind == "image" then op.path = Clips.keep(op.path) end
        local _op, at = self.canvas:placeOp(op)   -- (onto the active layer)
        idxs[#idxs + 1] = at
    end
    if self.tool ~= "lasso" then self.tool = "lasso"; self:refreshToolLabels() end
    self:selectOps(idxs, "lasso")
    self:markDirty()
    self:composeCanvas(); self:renderView()
    self:refresh(self, "full")
    self:openSelectionMenu()
end

-- A lasso tap on empty canvas with something on the clipboard: offer to paste
-- it there.
function InkAwayView:openPasteMenu(pos)
    self:openActionSheet("_paste_dialog", _("Paste"),
        string.format(_("%d item(s) on the clipboard"), Clipboard.count()), {
            { { _("Paste here"), function() self:pasteAt(pos) end, true },
              { _("Paste where it was"), function() self:pasteAt(nil) end } },
        })
end

-- Gesture entry points for the lasso tool, dispatched from the main handlers. A
-- touch on a selection is the selection's (see onIaTouch); any other starts a
-- loop.
function InkAwayView:lassoTouch(pos)
    self.lassoing = true
    self.lasso_scr = { pos.x, pos.y }
    return true
end

function InkAwayView:lassoPan(pos)
    if self.lassoing and self.lasso_scr then
        self.lasso_scr[#self.lasso_scr + 1] = pos.x
        self.lasso_scr[#self.lasso_scr + 1] = pos.y
        -- refresh only a small box around the new point (a whole segment of a
        -- fast stroke is huge and floods the panel); earlier points stay shown
        if self:onAndroid() then
            self:liveBox("fast", pos.x - 14, pos.y - 14, pos.x + 14, pos.y + 14)
        else
            UIManager:setDirty(self, "fast", GeomUI:new{ x = pos.x - 14, y = pos.y - 14, w = 28, h = 28 })
        end
    end
    return true
end

-- A loop that never strayed past the pen's tap slop from where it began is a
-- tap. The pen reaches the lasso only as touch, moves and a lift (never as a
-- tap gesture), and with palm rejection on a finger's tap navigates, so this is
-- how the pen pastes and picks a picture, shape or text box out.
function InkAwayView:lassoWasTap()
    local scr = self.lasso_scr
    if not scr then return false end
    local slop = self:penTapSlop()
    for i = 3, #scr - 1, 2 do
        local dx, dy = scr[i] - scr[1], scr[i + 1] - scr[2]
        if dx * dx + dy * dy > slop * slop then return false end
    end
    return true
end

function InkAwayView:lassoRelease(pos)
    if self.lassoing then
        if pos then self.lasso_scr[#self.lasso_scr + 1] = pos.x; self.lasso_scr[#self.lasso_scr + 1] = pos.y end
        if self:lassoWasTap() then
            local scr = self.lasso_scr
            self.lassoing, self.lasso_scr = false, nil
            if #scr > 4 then self:redraw() end   -- the dots its moves left
            return self:lassoTap({ x = scr[1], y = scr[2] })
        end
        self:lassoFinish()
    end
    return true
end

function InkAwayView:lassoTap(pos)
    local scr = self.lasso_scr
    if self.lassoing and scr and #scr >= 6 then self:lassoFinish(); return true end
    self.lassoing, self.lasso_scr = false, nil   -- a tap, not a loop
    if pos and self:selectAt(pos, true) then return true end
    if pos and Clipboard.count() > 0 then self:openPasteMenu(pos) end
    return true
end

-- Select the picture, shape or text box at screen `pos`, if there is one, and
-- open its menu: a tap or hold with the lasso picks one out as a hold with Pan
-- does (over a book, where there is no Pan, this is how they are picked again).
function InkAwayView:selectAt(pos)
    if not (pos and self:inArea(pos.x, pos.y)) then return false end
    -- the one on top where they overlap (a text box over a filled shape, say)
    local hit
    for _, h in ipairs({ self:hitTestImage(pos.x, pos.y) or false, self:hitTestShape(pos.x, pos.y) or false,
                         self:hitTestText(pos.x, pos.y) or false }) do
        if h and (not hit or h.idx > hit.idx) then hit = h end
    end
    if not (hit and self:selectOps({ hit.idx }, "lasso")) then return false end
    self:redraw()
    self:openSelectionMenu()
    return true
end

-- The lasso loop being drawn.
function InkAwayView:paintLassoLoop(bb, x, y)
    local v = self.view
    local pts = self.lasso_scr
    if not pts then return end
    local BLACKC = self:textInk()   -- black, white on a dark paper
    local ax0, ay0 = x + v.area_x, y + v.area_y
    local ax1, ay1 = ax0 + v.area_w, ay0 + v.area_h
    local function dot(px, py)
        if px >= ax0 and px < ax1 - 3 and py >= ay0 and py < ay1 - 3 then
            bb:paintRect(px, py, 3, 3, BLACKC)
        end
    end
    dot(pts[1], pts[2])
    for i = 3, #pts, 2 do           -- draw each segment as a connected line
        local x0s, y0s = pts[i - 2], pts[i - 1]
        local dxs, dys = pts[i] - x0s, pts[i + 1] - y0s
        local steps = math.max(1, math.floor(math.max(math.abs(dxs), math.abs(dys)) / 3))
        for s = 1, steps do
            dot(math.floor(x0s + dxs * s / steps), math.floor(y0s + dys * s / steps))
        end
    end
end

return InkAwayView
