--[[
What a finger or a pen does on a board: moving the cards (with their strings,
which hang from them all the way), tying them, sizing them, looping around several,
sliding the board and finding out what was tapped. The pen tools are the canvas's
own (ink/view/stroke.lua).

A touch is kept in self._bt until it ends:
    { kind, x, y (where it began), lx, ly (where it is), hit (the item under it),
      string, handle, moved }
kind: "press" (not known yet), "drag", "slide", "size", "loop", "tie" or "over" (nothing more).
Part of BoardView (see ink/board/view.lua).
]]

local Device = require("device")
local UIManager = require("ui/uimanager")
local _ = require("ink/l10n")
local Canvas = require("ink/canvas")
local Cards = require("ink/board/cards")
local InkAwayView = require("ink/view")
local InkGeom = require("ink/geom")
local Model = require("ink/board/model")
local Rope = require("ink/board/rope")
local Scene = require("ink/board/scene")
local Transform = require("ink/transform")

local Screen = Device.screen
local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs

local function S(px) return Screen:scaleBySize(px) end

local EDGE_SEC, EDGE_FIRST_SEC = 0.6, 0.45   -- a card held at the edge slides the board this often

local BoardView = {}

------------------------------------------------------------------------------
-- Which touches are the board's
------------------------------------------------------------------------------

-- What a touch on the board does: "move" things (the Move tool, or a finger while the
-- pen writes), "string", "lasso", "nothing", or nil: the pen or eraser in hand.
function BoardView:boardHand()
    local finger = self:fingerOnPage()
    if finger == "nothing" then return "nothing" end
    if self.tool == "string" then return "string" end   -- (the pen's and the finger's)
    if finger or self.tool == "pan" then return "move" end
    if self.tool == "lasso" then return "lasso" end
    return nil
end

function BoardView:onGesture(ev)
    if self:splitGesture(ev) then return true end
    local base = InkAwayView.onGesture
    return base and base(self, ev)
end

-- How far a touch may wander and still be a tap. More for a finger while a pen is
-- used: the hand that writes rests on the board.
function BoardView:boardSlop()
    if self._pen_feeding then return max(S(5), self:penTapSlop()) end
    return self.palm_reject and S(12) or S(7)
end

-- Everything a touch begins on is worked out from the window as it is shown.
function BoardView:boardSettled()
    self:settlePan()
    if self._view_stale then self:liveFlush() end
    if self.scene.z ~= self.cam.z then self:renderView() end
end

function BoardView:onIaTouch(arg, ges)
    local pos = ges and ges.pos
    local hand = self:boardHand()
    if not hand and self._bt then self:cancelBoardTouch() end   -- (a pen landing while a finger moves something)
    if not hand or not pos or self.capturing then return InkAwayView.onIaTouch(self, arg, ges) end
    if self:fingerRejected(pos) then self:holdReject(); return true end
    if not self._pen_feeding and self._raw and self._raw.ignore_slot ~= nil then return true end
    self._fab_press, self._finger_nav, self._swallow = nil, nil, nil
    self:cancelBoardTouch()
    if not self:inArea(pos.x, pos.y) then return false end
    local fab = not self._pen_fab_stroke and self:fabHit(pos.x, pos.y)
    if fab then self._fab_press = fab; return true end
    local menu = self._item_menu
    if menu and menu.movable and menu.movable.dimen and InkGeom.inRect(pos.x, pos.y, menu.movable.dimen) then return true end
    self:flushPending()
    if hand == "nothing" then
        self._bt = { kind = "over", x = pos.x, y = pos.y }
        return true
    end
    self:boardSettled()
    local t = { kind = "press", x = pos.x, y = pos.y, lx = pos.x, ly = pos.y, hand = hand }
    local one = self:selectedOne()
    t.handle = one and self:handleAt(one, pos.x, pos.y) or nil
    t.hit = t.handle and one or self:itemAt(pos.x, pos.y)
    if not t.hit then
        local bx, by = self:toBoard(pos.x, pos.y)
        t.string = self.model:stringAt(bx, by, S(13) / self.scene.z)
    end
    if hand == "lasso" and not (t.hit and self.sel and self.sel.ids[t.hit.id]) then
        t.kind = "loop"
        self:dropSelected()
        self:lassoTouch(pos)
    end
    self._bt = t
    return true
end

function BoardView:onIaPan(arg, ges)
    local t = self._bt
    if not t then return InkAwayView.onIaPan(self, arg, ges) end
    local pos = ges and ges.pos
    if self:fingerRejected(pos) then self:holdReject(); return true end
    if not pos or t.kind == "over" then return true end
    if t.kind == "loop" then
        self:fabProximity(pos.x, pos.y)
        return self:lassoPan(pos)
    end
    if t.kind == "press" then
        local dx, dy = pos.x - t.x, pos.y - t.y
        local slop = self:boardSlop()
        if dx * dx + dy * dy <= slop * slop then return true end
        self:beginMove(t)
    end
    if t.kind == "slide" then
        self:panByScreen(pos.x - t.lx, pos.y - t.ly)
    end
    t.lx, t.ly = pos.x, pos.y
    if t.kind == "drag" or t.kind == "size" or t.kind == "tie" then self:queueStep() end
    return true
end
BoardView.onIaHoldPan = BoardView.onIaPan

-- A touch went past a tap: what it moves.
function BoardView:beginMove(t)
    self:closeItemMenu(true)
    if t.handle then
        t.kind = "size"
        self:beginSize(t)
    elseif t.hand == "string" and Model.isCard(t.hit) then
        t.kind = "tie"
        self:untie()
        self:dropSelected()
        self._tying = { from = t.hit }
    elseif t.hit and t.hand ~= "string" then
        t.kind = "drag"
        self:beginDrag(t.hit)
    else
        t.kind = "slide"
    end
end

function BoardView:onIaPanRelease(arg, ges)
    local t = self._bt
    if not t then return InkAwayView.onIaPanRelease(self, arg, ges) end
    local pos = ges and ges.pos
    if self:fingerRejected(pos) then self:cancelBoardTouch(); return true end
    return self:boardRelease(pos)
end
BoardView.onIaHoldRel = BoardView.onIaPanRelease

function BoardView:onIaSwipe(arg, ges)
    local t = self._bt
    if not t then return InkAwayView.onIaSwipe(self, arg, ges) end
    if self:diagonalGesture(ges) then self:cancelBoardTouch(); return false end
    if self:fingerRejected(ges and ges.pos) then self:cancelBoardTouch(); return true end
    return self:boardRelease(ges and (ges.end_pos or ges.pos))
end
BoardView.onIaMultiSwipe = BoardView.onIaSwipe

-- The end of a touch, at `pos` (a quick one may come with no moves before it).
function BoardView:boardRelease(pos)
    local t = self._bt
    if not t then return true end
    if t.kind == "loop" then
        self._bt = nil
        return self:lassoRelease(pos)
    end
    if pos and t.kind ~= "over" then self:onIaPan(nil, { pos = pos }) end
    if self._bt ~= t then return true end
    if self._step_queued then   -- (where it was let go, before it ends: a quick flick)
        UIManager:unschedule(self._drag_cb)
        self:dragStep()
    end
    self._bt = nil
    if t.kind == "press" then
        if t.held then   -- (let go where it was held: its menu)
            if t.held_item then self:openItemMenu() end
            return true
        end
        return self:boardTap({ x = t.x, y = t.y }, t)
    elseif t.kind == "slide" then
        self.pan_last = nil
        if self._view_stale then self:liveFlush() end
    elseif t.kind == "drag" then
        self:endDrag()
    elseif t.kind == "size" then
        self:endSize()
    elseif t.kind == "tie" then
        self:endTie()
    end
    return true
end

function BoardView:onIaTap(arg, ges)
    local t = self._bt
    if not t then return InkAwayView.onIaTap(self, arg, ges) end
    if self:fingerRejected(ges and ges.pos) then self:cancelBoardTouch(); return true end
    return self:boardRelease(nil)
end

function BoardView:onIaHold(arg, ges)
    local t = self._bt
    if not t then return InkAwayView.onIaHold(self, arg, ges) end
    if self:fingerRejected(ges and ges.pos) then self:cancelBoardTouch(); return true end
    if t.kind == "loop" and self:lassoWasTap() then   -- a hold with the lasso picks as a tap does
        self.lassoing, self.lasso_scr = false, nil
        t.kind = "press"
    end
    if t.kind ~= "press" or t.held then return true end
    t.held = true
    if t.hit then
        if not (self.sel and self.sel.ids[t.hit.id]) then
            self:closeItemMenu(true)
            self:selectItems({ [t.hit.id] = true })
        end
        t.held_item = true   -- dragged on it moves; let go it opens its menu
    elseif t.string then
        self._bt = nil
        self:openStringMenu(t.string, t.x, t.y)
    else
        self._bt = nil
        self:dropSelected()
        self:openAddSheet(self:boardPoint(t.x, t.y))
    end
    return true
end

function BoardView:boardPoint(sx, sy)
    local x, y = self:toBoard(sx, sy)
    return { x = x, y = y }
end

-- Two fingers move and zoom whatever one had begun.
function BoardView:onIaTwoPan(arg, ges)
    if not self:fingerRejected() then self:cancelBoardTouch() end
    return InkAwayView.onIaTwoPan(self, arg, ges)
end
function BoardView:onIaTwoTap(arg, ges)
    if not self:fingerRejected() then self:cancelBoardTouch() end
    return InkAwayView.onIaTwoTap(self, arg, ges)
end
function BoardView:onIaTwoSwipe(_arg, ges)
    if self:diagonalGesture(ges) then return false end
    if self:fingerRejected() then return true end
    self:cancelBoardTouch()
    self.pan_last = nil
    if self._view_stale then self:liveFlush() end
    return true   -- (it slid the board on its way)
end

-- Drop a touch that is under way, and what it had lifted.
function BoardView:cancelBoardTouch()
    local t = self._bt
    self._bt = nil
    if self.lassoing then
        self.lassoing, self.lasso_scr = false, nil
        self._full_blit = true
        self:refreshArea()
    end
    if self._drag then self:endDrag(true) end
    if self._sizing then self:endSize(true) end
    if self._tying then self:endTie(true) end
    return t ~= nil
end

------------------------------------------------------------------------------
-- What is under a point
------------------------------------------------------------------------------

-- The topmost card or loose ink at a screen point.
function BoardView:itemAt(sx, sy)
    local m = self.model
    local x, y = self:toBoard(sx, sy)
    local z = self.scene.z
    local card = m:cardAt(x, y)
    local ink = m:inkAt(x, y, S(9) / z)
    if card and ink then
        local index = m:index()
        return index[ink.id] > index[card.id] and ink or card
    end
    return card or ink or m:cardAt(x, y, S(6) / z)
end

-- The grips of a selected item (window px): its bottom right corner, and for a
-- passage the room to write in under it.
function BoardView:handles(it)
    local f = self:frameBox(it)
    local out = { { x = f.x1, y = f.y1, id = "corner" } }
    if it.k == "quote" and f.x1 - f.x0 > S(80) then out[2] = { x = (f.x0 + f.x1) / 2, y = f.y1, id = "room" } end
    return out
end
function BoardView:handleAt(it, sx, sy)
    local v = self.view
    local x, y = sx - v.area_x, sy - v.area_y
    local r = S(22)
    for _i, h in ipairs(self:handles(it)) do
        if abs(x - h.x) <= r and abs(y - h.y) <= r then
            -- (on a small card most of a grip's reach is the card: there it moves it)
            local f = self:frameBox(it)
            if not (x < f.x1 - S(14) and y < f.y1 - S(14)) then return h.id end
        end
    end
end

------------------------------------------------------------------------------
-- Selecting
------------------------------------------------------------------------------

-- The item selected, when it is one.
function BoardView:selectedOne()
    if not self.sel then return nil end
    local id = next(self.sel.ids)
    if not id or next(self.sel.ids, id) then return nil end
    return self.model:get(id)
end

-- The window px box around what is selected, with its frame and grips.
function BoardView:selectedBox()
    local r
    for id in pairs(self.sel and self.sel.ids or {}) do
        local it = self.model:get(id)
        if it then r = self.growBox(r, self:frameBox(it)) end
    end
    if not r then return nil end
    local p = S(12)
    return { x0 = r.x0 - p, y0 = r.y0 - p, x1 = r.x1 + p, y1 = r.y1 + p }
end

-- Select `ids` (a set; nil for none) and show it.
function BoardView:selectItems(ids)
    local box = self:selectedBox()
    self.sel = ids and next(ids) and { ids = ids } or nil
    box = self.growBox(box, self:selectedBox())
    self:overlayDirty(box)
end
function BoardView:dropSelected()
    if self.sel then self:selectItems(nil) end
end

-- Marks over the board changed inside window box `r`.
function BoardView:overlayDirty(r, mode)
    if not r then return end
    local v = self.view
    self._full_blit = true
    self:refreshAreaBox(mode or "ui", v.area_x + floor(r.x0), v.area_y + floor(r.y0), v.area_x + ceil(r.x1), v.area_y + ceil(r.y1))
end

------------------------------------------------------------------------------
-- A tap
------------------------------------------------------------------------------

function BoardView:boardTap(pos, t)
    local hit = t and t.hit or self:itemAt(pos.x, pos.y)
    if self._tie_from then
        local from = self._tie_from
        self:untie()
        if Model.isCard(hit) and hit.id ~= from then return self:tie(from, hit.id) end
        if hit or self.tool ~= "string" then return true end
    end
    if t and t.hand == "string" then
        if Model.isCard(hit) then
            self._tie_from = hit.id
            self:overlayDirty(self:tieFromBox())
            return true
        end
        if t.string then return self:openStringMenu(t.string, pos.x, pos.y) end
        return true
    end
    if hit then
        if not (self.sel and self.sel.ids[hit.id]) then self:selectItems({ [hit.id] = true }) end
        self:openItemMenu()
        return true
    end
    if t and t.string then return self:openStringMenu(t.string, pos.x, pos.y) end
    self:dropSelected()
    return true
end

-- The card a string was begun from with a tap.
function BoardView:tieFromBox()
    local it = self._tie_from and self.model:get(self._tie_from)
    if not it then return nil end
    local f, p = self:frameBox(it), S(5)
    return { x0 = f.x0 - p, y0 = f.y0 - p, x1 = f.x1 + p, y1 = f.y1 + p }
end
function BoardView:untie()
    if not self._tie_from then return end
    local box = self:tieFromBox()
    self._tie_from = nil
    self:overlayDirty(box)
end

------------------------------------------------------------------------------
-- A drag, a step at a time. Each step is drawn over the window as it is without
-- what was lifted, so it costs what it covers.
------------------------------------------------------------------------------

-- Steps are joined while one is being shown: the last place the finger was counts.
function BoardView:queueStep()
    if self._step_queued then return end
    self._step_queued = true
    UIManager:nextTick(self._drag_cb)
end

function BoardView:dragStep()
    self._step_queued = nil
    local t = self._bt
    if not t or self.closing then return end
    if self._drag then self:dragTo(t.lx - t.x, t.ly - t.y); self:edgeWatch(t)
    elseif self._sizing then self:sizeTo(t.lx, t.ly)
    elseif self._tying then self:tieTo(t.lx, t.ly); self:edgeWatch(t) end
end

-- What is under a finger at the area's edge slides in by itself.
function BoardView:edgeWatch(t)
    local v, e = self.view, S(30)
    local x, y = t.lx - v.area_x, t.ly - v.area_y
    local dx = x < e and -1 or x > v.area_w - e and 1 or 0
    local dy = y < e and -1 or y > v.area_h - e and 1 or 0
    if dx == 0 and dy == 0 then
        if self._edge then UIManager:unschedule(self._edge_cb); self._edge = nil end
        return
    end
    local fresh = not self._edge
    self._edge = { dx, dy }
    if fresh then UIManager:scheduleIn(EDGE_FIRST_SEC, self._edge_cb) end
end

function BoardView:edgeSlide()
    local e = self._edge
    if not (e and self._bt and (self._drag or self._tying)) or self.closing then self._edge = nil; return end
    local v, c = self.view, self.cam
    local x, y = c.x, c.y
    c.x, c.y = c.x + e[1] * 0.32 * v.area_w / c.z, c.y + e[2] * 0.32 * v.area_h / c.z
    self:clampCam()
    if abs(c.x - x) + abs(c.y - y) < 1 / c.z then self._edge = nil; return end
    local d = self._drag
    if d then   -- it stays under the finger
        d.cx, d.cy = d.cx + (c.x - x), d.cy + (c.y - y)
        self:placeLifted()
    end
    self:renderView()
    self:refreshArea()
    UIManager:scheduleIn(EDGE_SEC, self._edge_cb)
end

-- Whatever a touch has lifted, drawn over the window inside box `r`.
function BoardView:paintLive(r)
    local v = self.view
    r = { x0 = max(0, floor(r.x0)), y0 = max(0, floor(r.y0)), x1 = min(v.area_w, ceil(r.x1)), y1 = min(v.area_h, ceil(r.y1)) }
    if r.x1 <= r.x0 or r.y1 <= r.y0 then return end
    if self._drag then self:paintLifted(r) end
    if self._tying then self:paintTying(r) end
end

-- Show box `r` of the window again with what is lifted over it.
function BoardView:liveStep(r)
    self:renderViewRect(r.x0, r.y0, r.x1, r.y1)
    self:paintLive(r)
    self._blit_rect = InkGeom.growRect(self._blit_rect, r.x0, r.y0, r.x1, r.y1)
    self:liveDirty("fast", r)
end

-- Lift `hit` (or all that is selected, when it is among it).
function BoardView:beginDrag(hit)
    local m = self.model
    local ids = self.sel and self.sel.ids[hit.id] and self.sel.ids or { [hit.id] = true }
    if not (self.sel and self.sel.ids == ids) then self:dropSelected() end
    local d = { ids = ids, dx = 0, dy = 0, cx = 0, cy = 0, items = {}, by_id = {} }
    for _i, it in ipairs(m.items) do
        if ids[it.id] then
            local ghost = setmetatable({ x = it.x, y = it.y }, { __index = it })
            d.items[#d.items + 1] = { it = it, ghost = ghost }
            d.by_id[it.id] = ghost
        end
    end
    local one, both = m:stringsOf(ids)
    d.strings = {}
    for _i, s in ipairs(one) do d.strings[#d.strings + 1] = s end
    for _i, s in ipairs(both) do d.strings[#d.strings + 1] = s end
    d.at = function(it) return d.by_id[it.id] or it end
    self._drag = d
    d.box = self:liftedBox()
    d.swept = self.growBox(nil, d.box)
    self._skip = ids
    self:composeRegion(d.box.x0, d.box.y0, d.box.x1, d.box.y1)
    local p = S(14)   -- (its frame and grips go)
    self:liveStep({ x0 = d.box.x0 - p, y0 = d.box.y0 - p, x1 = d.box.x1 + p, y1 = d.box.y1 + p })
end

function BoardView:placeLifted()
    local d, z = self._drag, self.cam.z
    for _i, e in ipairs(d.items) do
        e.ghost.x, e.ghost.y = e.it.x + d.dx / z + d.cx, e.it.y + d.dy / z + d.cy
    end
end

-- The window px box of what is lifted, with the strings that hang from it.
function BoardView:liftedBox()
    local d, s, r = self._drag, self.scene, nil
    for _i, e in ipairs(d.items) do r = self.growBox(r, s:itemBox(e.ghost)) end
    for _i, st in ipairs(d.strings) do r = self.growBox(r, s:stringBox(st, d.at)) end
    return r
end

function BoardView:dragTo(dx, dy)
    local d = self._drag
    if dx == d.dx and dy == d.dy then return end
    d.dx, d.dy = dx, dy
    self:placeLifted()
    local old, new = d.box, self:liftedBox()
    d.box = new
    d.swept = self.growBox(d.swept, new)
    self:liveStep(self.growBox(self.growBox(nil, old), new))
end

-- The lifted things: the strings behind the cards that lie there, the pins they hang
-- from over those, then the cards and the words.
function BoardView:paintLifted(r)
    local d, s, m, bb = self._drag, self.scene, self.model, self.area_bb
    s.tick = s.tick + 1
    local behind, ends
    for _i, st in ipairs(d.strings) do
        local box = s:stringBox(st, d.at)
        if box and Scene.meets(box, r) then
            behind = behind or s:cardBoxes(d.ids, r)
            s:paintString(bb, s:stringPoints(st, d.at), st.c, r, behind)
            ends = ends or {}
            for _j, id in ipairs({ st.a, st.b }) do if not d.ids[id] then ends[id] = true end end
        end
    end
    for id in pairs(ends or {}) do
        local it = m:get(id)
        local x, y = s:px(it.x, it.y)
        s:paintPin(bb, it, x, y, r)
    end
    for _i, e in ipairs(d.items) do
        if Scene.meets(s:itemBox(e.ghost), r) then
            local x, y = s:px(e.ghost.x, e.ghost.y)
            s:paintItem(bb, e.ghost, x, y, r)
        end
    end
    for _i, st in ipairs(d.strings) do
        if st.t and st.t ~= "" and Scene.meets(s:stringBox(st, d.at), r) then
            local mx, my = s:wordAt(st, d.at)
            s:paintLabel(bb, st.t, mx, my, r)
        end
    end
end

local function dropTurned(d)
    for _src, bb in pairs(d.turned or {}) do bb:free() end
    d.turned = nil
end

-- Put it down where it is (or, with `cancel`, back where it was).
function BoardView:endDrag(cancel)
    local d = self._drag
    if not d then return end
    UIManager:unschedule(self._edge_cb)
    self._edge = nil
    self._drag, self._skip = nil, nil
    dropTurned(d)
    self:liveDrop()
    local z = self.cam.z
    local dx, dy = d.dx / z + d.cx, d.dy / z + d.cy
    local box = d.swept
    if not cancel and (dx ~= 0 or dy ~= 0) then
        local m = self.model
        local was = { items = m.items, strings = m.strings }
        m:apply(m:moved(d.ids, dx, dy, true))
        self._loose = nil
        self:boardChanged()
        box = self.growBox(box, self:changedBox(was))
    end
    if d.cx ~= 0 or d.cy ~= 0 then   -- (the board slid meanwhile)
        self:composeCanvas()
        self:redraw()
        return
    end
    local p = S(14)
    self:showRect({ x0 = box.x0 - p, y0 = box.y0 - p, x1 = box.x1 + p, y1 = box.y1 + p })
end

------------------------------------------------------------------------------
-- Tying
------------------------------------------------------------------------------

-- The string from the card under way to the finger, or to the card it would land on.
function BoardView:tieTo(sx, sy)
    local t = self._tying
    local x, y = self:toBoard(sx, sy)
    local over = self.model:cardAt(x, y, S(8) / self.scene.z)
    if over and over.id == t.from.id then over = nil end
    t.x, t.y, t.over = x, y, over
    local new = self:tyingBox()
    local r = self.growBox(self.growBox(nil, t.box or new), new)
    t.swept = self.growBox(t.swept, new)
    t.box = new
    self:liveStep(r)
end

function BoardView:tyingEnds()
    local t, u = self._tying, self.model.u
    local ax, ay = Rope.pin(t.from, u)
    local bx, by = t.x, t.y
    if t.over then bx, by = Rope.pin(t.over, u) end
    return ax, ay, bx, by
end

function BoardView:tyingBox()
    local t, s = self._tying, self.scene
    local x0, y0, x1, y1 = Rope.box(self:tyingEnds())
    local pad = Rope.PIN * self.model.u * s.z + 3
    local r = { x0 = x0 * s.z - s.ox - pad, y0 = y0 * s.z - s.oy - pad, x1 = x1 * s.z - s.ox + pad, y1 = y1 * s.z - s.oy + pad }
    for _i, it in ipairs({ t.from, t.over }) do
        local f, p = self:frameBox(it), S(5)
        r = self.growBox(r, { x0 = f.x0 - p, y0 = f.y0 - p, x1 = f.x1 + p, y1 = f.y1 + p })
    end
    return r
end

function BoardView:paintTying(r)
    local t, s, bb = self._tying, self.scene, self.area_bb
    if not t.x then return end
    local ax, ay, bx, by = self:tyingEnds()
    self:paintFrame(bb, 0, 0, t.from)
    if t.over then self:paintFrame(bb, 0, 0, t.over) end
    s:paintString(bb, s:curve(ax, ay, bx, by), nil, r)
    -- the pin in hand
    local ghost = { w = 0, h = 2 * Rope.PIN_Y * self.model.u }
    local px, py = s:px(bx, by)
    Cards.pin(bb, ghost, self.model.u, s.z, px, py - floor(Rope.PIN_Y * self.model.u * s.z), r, s.look)
end

function BoardView:endTie(cancel)
    local t = self._tying
    if not t then return end
    UIManager:unschedule(self._edge_cb)
    self._edge = nil
    self._tying = nil
    self:liveDrop()
    if t.swept then self:showRect(t.swept) end
    if cancel or not t.x then return end
    if t.over then return self:tie(t.from.id, t.over.id) end
    if t.x >= t.from.x and t.x <= t.from.x + t.from.w and t.y >= t.from.y and t.y <= t.from.y + t.from.h then return end
    -- over the empty board: a new note there, hanging from the string
    local u = self.model.u
    local note = Cards.note(u, self:noteColour())
    note.x, note.y = floor(t.x - note.w / 2), floor(t.y - Rope.PIN_Y * u)
    note.id = self.model:newId()
    self:change{ add = { note }, tie = { { a = t.from.id, b = note.id } } }
end

-- Tie two cards.
function BoardView:tie(a, b)
    if self.model:tied(a, b) then
        self:showNotice(_("These two are tied already."), 2)
        return true
    end
    self:change{ tie = { { a = a, b = b } } }
    return true
end

------------------------------------------------------------------------------
-- Sizing: an outline while it is dragged, the card itself once let go
------------------------------------------------------------------------------

function BoardView:beginSize(t)
    local it = t.hit
    self._sizing = { it = it, handle = t.handle, w = it.w, h = it.h, s = 1 }
    local f = self:frameBox(it)
    self._sizing.gx, self._sizing.gy = t.x - self.view.area_x - f.x1, t.y - self.view.area_y - f.y1
    if it.k == "ink" then
        local x0, y0, x1, y1 = Model.box(it)
        self._sizing.w, self._sizing.h = x1 - x0, y1 - y0
    end
end

-- The item as it would be with the grip at screen (sx, sy).
function BoardView:sizedItem(sx, sy)
    local z, it, v, u = self._sizing, self._sizing.it, self.view, self.model.u
    local k = self.scene.z
    local f = self:frameBox(it)
    local x0, y0 = f.x0 + S(4), f.y0 + S(4)
    local w = (sx - v.area_x - z.gx - S(4) - x0) / k
    local h = (sy - v.area_y - z.gy - S(4) - y0) / k
    if z.handle == "room" then
        local room = max(0, min(600 * u, it.strip + h - it.h))
        if room < 12 * u then room = 0 end
        return Model.with(it, { strip = room, h = it.h - it.strip + room })
    end
    if it.k == "note" then
        local c = Model.with(it, { w = max(Cards.MIN_W * u, min(900 * u, w)), h = max(Cards.MIN_H * u, min(1200 * u, h)) })
        return c, true
    end
    local s = max(w / z.w, h / z.h)
    if it.k == "ink" then
        s = max(0.2, min(6, s))
        local bx, by = Model.box(it)
        local ops = {}
        for i, op in ipairs(it.ops) do
            ops[i] = Transform.scale(Canvas.cloneOp(nil, op), bx - it.x, by - it.y, s)
        end
        return Model.with(it, { ops = ops })
    end
    s = max(max(0.4 / (it.s or 1), Cards.MIN_W * 0.6 * u / it.w), min(4 / (it.s or 1), s))
    return Cards.scaled(it, s)
end

function BoardView:sizeTo(sx, sy)
    local z = self._sizing
    z.sx, z.sy = sx, sy
    local c = self:sizedItem(sx, sy)
    local f = self:frameBox(c)
    local old = z.frame or self:frameBox(z.it)
    z.frame = f
    z.swept = self.growBox(self.growBox(z.swept, old), f)
    local p = S(12)
    local r = self.growBox(self.growBox(nil, old), f)
    r = { x0 = r.x0 - p, y0 = r.y0 - p, x1 = r.x1 + p, y1 = r.y1 + p }
    self:renderViewRect(r.x0, r.y0, r.x1, r.y1)
    self:paintFrame(self.area_bb, 0, 0, c)
    self._blit_rect = InkGeom.growRect(self._blit_rect, r.x0, r.y0, r.x1, r.y1)
    self:liveDirty("fast", r)
end

function BoardView:endSize(cancel)
    local z = self._sizing
    if not z then return end
    self._sizing = nil
    self:liveDrop()
    local box = z.swept and { x0 = z.swept.x0 - S(12), y0 = z.swept.y0 - S(12), x1 = z.swept.x1 + S(12), y1 = z.swept.y1 + S(12) }
    if box then self:renderViewRect(box.x0, box.y0, box.x1, box.y1) end
    if not cancel and z.sx then
        self._sizing = z
        local c, relay = self:sizedItem(z.sx, z.sy)
        self._sizing = nil
        if relay then Cards.relay(c, self.model.u) end
        self:change{ set = { c } }
    end
    self:overlayDirty(box)
end

------------------------------------------------------------------------------
-- The lasso: a loop around cards and ink
------------------------------------------------------------------------------

function BoardView:lassoTap(pos)
    self.lassoing, self.lasso_scr = false, nil
    if pos then return self:boardTap(pos) end
    return true
end

function BoardView:lassoFinish()
    self.lassoing = false
    local scr = self.lasso_scr
    self.lasso_scr = nil
    self:redraw()
    if not scr or #scr < 6 then return end
    local poly = {}
    for i = 1, #scr, 2 do poly[i], poly[i + 1] = self:toBoard(scr[i], scr[i + 1]) end
    local ids = self:itemsInLoop(poly)
    if not next(ids) then
        self:showNotice(_("Nothing inside the loop."), 2)
        return
    end
    self:selectItems(ids)
    self:openItemMenu()
end

-- What a loop (board points) holds: cards with their middle in it, and ink with most
-- of its strokes in it.
function BoardView:itemsInLoop(poly)
    local ids = {}
    for _i, it in ipairs(self.model.items) do
        if Model.isCard(it) then
            if InkGeom.pointInPoly(it.x + it.w / 2, it.y + it.h / 2, poly) then ids[it.id] = true end
        else
            local rel, n = {}, 0
            for i = 1, #poly, 2 do rel[i], rel[i + 1] = poly[i] - it.x, poly[i + 1] - it.y end
            for _j, op in ipairs(it.ops) do if Canvas.opInPoly(op, rel, 0) then n = n + 1 end end
            if n * 2 > #it.ops then ids[it.id] = true end
        end
    end
    return ids
end


return BoardView
