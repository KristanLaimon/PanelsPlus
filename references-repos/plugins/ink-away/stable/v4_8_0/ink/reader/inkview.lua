--[[
Annotating a book: the Ink Away canvas laid over the page being read. It is the
canvas itself (every pen, the eraser, shapes, text, pictures, the lasso, palm
rejection, gestures), started lean and laid out for a book:

  * its page is the screen at 1:1, its background the book's page as the reader
    draws it, and its ops the ink already on that page (ink/reader/book.lua);
  * a narrow toolbar runs down the left side, with the highlighter as a tool of
    its own and the book's page turns;
  * no zoom or pan: the book's own zoom is used;
  * the eraser takes whole strokes away, or (Erase whole strokes off) cuts the
    strokes it crosses into the parts left outside it (ink/cut.lua): ink on a
    book is kept as separate strokes anchored to its words, so a rubbed-out part
    cannot be a mask that would stay put while its stroke follows its word;
  * saving puts the page's ink back into the book, anchored (the canvas's
    autosave does it every few seconds of rest, a page turn and closing too).
Closing it leaves nothing running: the canvas's own close frees its buffers,
timers and input hooks.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("logger")
local _ = require("ink/l10n")
local Canvas = require("ink/canvas")
local InkAwayView = require("ink/view")
local InkGeom = require("ink/geom")
local Carry = require("ink/reader/hlcarry")
local Underline = require("ink/reader/underline")
local ToggleRow = require("ink/ui/controls").ToggleRow
local VBar = require("ink/reader/vbar")
local HLColour = require("ink/reader/hlcolour")
local RoomsUI = require("ink/reader/roomsui")

local Screen = Device.screen

local ReaderInkView = InkAwayView:extend{
    name = "inkaway_reader_view",
    reader_mode = true,
    over_book = true,    -- opened over a book: the reader keeps its orientation
    book = nil,          -- ink/reader/book.lua
    -- beside its notes (#98): `bounds`, the part of the screen the view keeps to
    -- (at the top left), the notes showing beside it; `page_rect`, the book's
    -- part, where it draws; `bar_side` and `bar_thick`, its toolbar in the notes'
    -- toolbar's place, which the notes lend it (bounds then reach over it)
    bounds = nil,
    page_rect = nil,
    bar_side = nil,
    bar_thick = nil,
}
VBar.into(ReaderInkView)
HLColour.into(ReaderInkView)
RoomsUI.into(ReaderInkView)

------------------------------------------------------------------------------
-- Start and layout
------------------------------------------------------------------------------

-- Beside the notes, the view is the size of the book's part: its page, toolbar,
-- corners and touches are those of that part, and the notes beside it are
-- left as they are (painted by themselves, no touch reaching them).
function ReaderInkView:viewSize()
    local b = self.bounds
    if b then return b.w, b.h end
    return InkAwayView.viewSize(self)
end

-- Beside the notes nothing is painted round the page: the band between them and
-- the notes are theirs, and the toolbar covers its place.
function ReaderInkView:paintSurround(bb, x, y)
    if self.page_rect then
        -- (in the notes' toolbar's place: their buttons cleared from under it;
        --  inside the book: on white, as over the whole screen)
        if self.toolbar and not self._toolbar_hidden then
            local sz = self.toolbar:getSize()
            bb:paintRect(x + (self._bar_x or 0), y + (self._bar_y or 0), sz.w, sz.h, Blitbuffer.COLOR_WHITE)
        end
        return
    end
    return InkAwayView.paintSurround(self, bb, x, y)
end

-- The reader decides the orientation.
function ReaderInkView:applyStartupOrientation() end
function ReaderInkView:orientationSupported() return false end

-- The side the toolbar runs along: down the left (the default) or right, or
-- across the top or bottom.
local SIDES = { left = true, right = true, top = true, bottom = true }
function ReaderInkView:toolbarSide()
    if self.bar_side then return self.bar_side end
    local s = self:getSetting("inkaway_book_toolbar_side", "left")
    s = SIDES[s] and s or "left"
    -- (beside the notes, on a part narrower than tall: a bar across it would
    -- squeeze its buttons, so it runs down the left)
    local b = self.bounds
    if b and b.w < b.h and (s == "top" or s == "bottom") then return "left" end
    return s
end

-- The toolbar along its side, the area beside it, the page at 1:1 under them:
-- a canvas point is the screen point, so ink lands exactly on the book's words.
function ReaderInkView:initLayout(W, H)
    self._bar_side = self:toolbarSide()
    self:buildToolbar()
    self.view = { canvas_w = W, canvas_h = H, zoom = 1 }
    self.zoom_min = 1
    -- hidden last time: start hidden
    self._toolbar_hidden = self:getSetting("inkaway_book_toolbar_hidden", false) and true or false
    self:placeToolbar()
end

-- Put the toolbar on its side (unless it is hidden) and the drawing area beside
-- it; the canvas is panned to the area's corner, so it stays 1:1 with the screen.
function ReaderInkView:placeToolbar()
    local v, W, H = self.view, self.screen_w, self.screen_h
    local side, t = self._bar_side, self._vb_thick or 0
    v.area_x, v.area_y, v.area_w, v.area_h = 0, 0, W, H
    self._bar_x, self._bar_y = 0, 0
    if not self._toolbar_hidden then
        if side == "left" then v.area_x, v.area_w = t, W - t
        elseif side == "right" then v.area_w = W - t; self._bar_x = W - t
        elseif side == "top" then v.area_y, v.area_h = t, H - t
        else v.area_h = H - t; self._bar_y = H - t end
    end
    -- (beside the notes: only the book's part, not the band between them)
    local pr = self.page_rect
    if pr then
        local x1, y1 = math.min(v.area_x + v.area_w, pr.x + pr.w), math.min(v.area_y + v.area_h, pr.y + pr.h)
        v.area_x, v.area_y = math.max(v.area_x, pr.x), math.max(v.area_y, pr.y)
        v.area_w, v.area_h = math.max(1, x1 - v.area_x), math.max(1, y1 - v.area_y)
    end
    v.pan_x, v.pan_y = v.area_x, v.area_y
    if self.book and self.book.surface then self:fitSurface() else self._reader_viewport = nil end
    if self._toolbar_hidden then self[1] = nil else self[1] = self.toolbar end
end

-- On a viewer plugin's page (see ink/integration.lua): the viewer is told the
-- room the toolbar leaves (it may fit its page into it, and says so), and the
-- drawing area is its page's part of the screen (its controls and margins stay
-- out of it). The text edit buttons keep to the toolbar-free room.
function ReaderInkView:fitSurface()
    local v, surface = self.view, self.book.surface
    self._reader_viewport = { area_x = v.area_x, area_y = v.area_y, area_w = v.area_w, area_h = v.area_h }
    if surface.setViewport then
        local ok, changed = pcall(surface.setViewport, surface, { x = v.area_x, y = v.area_y, w = v.area_w, h = v.area_h },
            function(reflow)
                if self.closing or self.book._view ~= self then return end
                self:flushPending()
                self:prepareSurfaceLayout()
                reflow()
                self._surface_layout_changed = true
                self:loadBookPage()
                self:composeCanvas()
                self:renderView()
                UIManager:setDirty(self, "ui")
            end)
        if not ok then self.book.integration:report(surface, changed) end
        self._surface_layout_changed = self._surface_layout_changed or (ok and changed) or nil
    end
    -- (a viewer laid out again has new widgets, whose place its snapshot settles first)
    local cok, clip = true, nil
    if not self._surface_layout_changed then cok, clip = pcall(surface.clip, surface) end
    if cok and clip then
        local right = math.min(v.area_x + v.area_w, clip.x + clip.w)
        local bottom = math.min(v.area_y + v.area_h, clip.y + clip.h)
        v.area_x, v.area_y = math.max(v.area_x, clip.x), math.max(v.area_y, clip.y)
        v.area_w, v.area_h = math.max(1, right - v.area_x), math.max(1, bottom - v.area_y)
        v.pan_x, v.pan_y = v.area_x, v.area_y
    elseif not cok then
        self.book.integration:report(surface, clip)
    end
end

-- Before a viewer plugin changes where its page is: what is in hand is finished
-- and kept, with the old geometry. Nothing on the reader's own page.
function ReaderInkView:prepareSurfaceLayout()
    local surface = self.book and self.book.surface
    if not (surface and surface.setViewport) then return end
    self:cancelShape()
    if self.editing_text then self:finishTextEdit(true) end
    self:resetLasso()
    self:saveDocument()
end

-- After the toolbar moved or hid: a new on-screen buffer for the area, drawn.
function ReaderInkView:areaChanged()
    if self._surface_layout_changed then   -- (a viewer plugin laid its page out again)
        self:loadBookPage()
        self:composeCanvas()
    end
    if self.area_bb then self.area_bb:free() end
    self.area_bb = self:newAreaBuffer()
    self:renderView()
    self._area_only = false
    self._paint_all = true
    UIManager:setDirty(self, "ui")
end

-- Move the toolbar to another side (from the book's settings).
function ReaderInkView:setToolbarSide(side)
    if not SIDES[side] or side == self._bar_side then return end
    self:flushPending()
    self:prepareSurfaceLayout()
    self:setSetting("inkaway_book_toolbar_side", side)
    self._bar_side = side
    self:buildToolbar()
    self:placeToolbar()
    self:areaChanged()
end

-- What the canvas would open (the last document) is the book's page here.
function ReaderInkView:openStartDocument()
    self.symmetry = "off"
    self.grid_on = false
    self.text_grid_snap = false  -- no ruling over a book (for this visit)
    self.snap_grid = false       -- no grid over a book (for this visit; the canvas keeps its setting)
    if self.pen_style == "smudge" then self:choosePenType("solid") end
    self:loadBookPage()
end

-- The page shown by the reader (or the viewer plugin showing it), and its ink.
function ReaderInkView:loadBookPage()
    local W, H = self.view.canvas_w, self.view.canvas_h
    local surface = self.book.surface
    if surface and surface.setViewport then
        -- (a turn may have given the viewer new widgets though the room is the
        -- same: its snapshot settles where they are before its clip is asked)
        self._surface_layout_changed = true
        self:placeToolbar()
    end
    if not self.bg_bb then self.bg_bb = Blitbuffer.new(W, H, Screen.bb:getType()) end
    self.book:snapshot(self.bg_bb)
    if surface then
        self._surface_layout_changed = nil
        self:placeToolbar()
        if self.area_bb then self.area_bb:free(); self.area_bb = self:newAreaBuffer() end
    end
    local placed = self.book:pageOps()
    local ops, from = {}, {}
    for i, op in ipairs(placed and placed.ops or {}) do
        local c = Canvas.cloneOp(nil, op)
        ops[i] = c
        from[c] = placed.items[i]
    end
    self._came_from = from
    self._shown = placed and placed.items or {}
    self.canvas:setOps(ops)
    self._committed_rev = self.canvas.rev
    self._anchored_rev = self.canvas.rev   -- (just placed from the book: nothing to anchor)
    self.dirty = false
end

------------------------------------------------------------------------------
-- Saving into the book
------------------------------------------------------------------------------

function ReaderInkView:docChanged()
    return self.canvas ~= nil and self.canvas.rev ~= self._committed_rev
end

-- Every change is anchored to the book at once (in memory; the file is written
-- by the autosave): anchoring reads the book's layout, which a turned screen
-- changes before anything here hears of it.
function ReaderInkView:markDirty()
    InkAwayView.markDirty(self)
    if self.book and self.canvas and self.canvas.rev ~= self._anchored_rev then
        local ok, map, shown = pcall(self.book.setPageOps, self.book, self.canvas.ops, self._came_from, self._shown)
        if ok then self._came_from, self._shown = map, shown end
        self._anchored_rev = self.canvas.rev
    end
end

function ReaderInkView:saveDocument()
    if not (self.book and self.canvas) or not self:docChanged() then return true end
    local ok, err = pcall(function()
        self._came_from, self._shown = self.book:setPageOps(self.canvas.ops, self._came_from, self._shown)
        self.book:save()
    end)
    if not ok then logger.warn("Ink Away: could not keep the page's ink:", err) end
    self._committed_rev = self.canvas.rev
    self.dirty = false
    return ok
end

------------------------------------------------------------------------------
-- The smart highlighter
------------------------------------------------------------------------------

-- A highlighter stroke along a line of text becomes the reader's own highlight
-- (unless the setting is off): the stroke goes, the highlight shows, and undo
-- and redo take it away and put it back like any stroke.
function ReaderInkView:takeStroke(op)
    -- (the words the preview already looked up: the highlight is made from the
    -- same ones, so the lift is quick and takes what the underline showed)
    local memo = self._hlp and self._hlp.memo or nil
    self._hlp, self._hlc = nil, nil
    -- the preview goes with no refresh of its own: a highlight draws the page
    -- again whole (pageChanged), which takes it away in the same update; a
    -- separate refresh of its box would show as a flash of its own
    local strips = self:clearHighlightPreview(true)
    self._page_redrawn = false
    local r = self:takeStrokeNow(op, memo)
    if strips and not self._page_redrawn then self:refreshStrips(strips, "ui") end
    return r
end

function ReaderInkView:takeStrokeNow(op, memo)
    -- a highlight carried over the page: ended by this highlighter stroke if it
    -- starts on the page's first line (back: ends on its last), else its words
    -- are a highlight on their own (after this stroke leaves the history)
    local carried, earlier = self._hl_carry, nil
    if carried then
        self:dropCarry()
        local hl = op.kind == "ink" and op.style == "highlighter"
        if hl and self.book:continuesCarry(carried, op, self:writableArea()) then
            earlier = carried.sels
            carried = nil
        end
    end
    if carried then
        -- (the stroke is the canvas's last step: the carried highlight's mark goes under it)
        self:finishCarry(carried, true)
    end
    if op.kind == "erase" then return self:cutWithEraser(op) end
    if not (op.kind == "ink" and op.style == "highlighter") then return false end
    -- on a viewer plugin's page the highlighter draws see-through ink, as in a
    -- notebook: the reader's highlights are drawn by its own view, which the
    -- viewer is not, so one made there would not show
    if self.book.surface then return false end
    -- a single tap with the highlighter on text already highlighted: its colour
    -- sheet, not a new mark (the tap goes as if never made)
    if self:isTapStroke(op) and #self:highlightsUnder({ x = op.pts[1], y = op.pts[2] }) > 0 then
        self.canvas:undo()
        self.canvas.redo_stack = {}
        self:pageChanged()
        return self:highlightTap({ x = op.pts[1], y = op.pts[2] })
    end
    if self:getSetting("inkaway_snap_text", true) == false then return false end
    local ok, item = pcall(self.book.highlight, self.book, op, earlier, memo)
    if not (ok and item) then
        if not ok then logger.warn("Ink Away: highlight failed:", item) end
        return false
    end
    -- the stroke, out of the history as if never drawn; the highlight in its place
    self.canvas:undo()
    self.canvas.redo_stack = {}
    self.canvas:pushMark({ item = item })
    self:pageChanged()
    -- once: where its colour and its ends are changed (#95)
    if not self:getSetting("inkaway_hl_ends_hint") then
        self:setSetting("inkaway_hl_ends_hint", true)
        self:showNotice(_("Tap a highlight to change its colour or move its start and end."), 3)
    end
    return true
end

-- While a highlighter stroke is drawn, the text it would become the highlight
-- of is underlined, as the reader shows what is being selected (#95), so a
-- stroke that is about to take a word too many or too few can be carried on or
-- taken back before the lift. Asked at most every PREVIEW_MS, and only once the
-- stroke has grown since; the words under the points already asked are
-- remembered for the stroke (see Book:highlightPreview).
local PREVIEW_MS = 300

-- Is the underline on (the setting; off, a highlight shows only at the lift,
-- as before 4.6)?
function ReaderInkView:highlightPreviewOn()
    return self:getSetting("inkaway_hl_preview", true) ~= false
end

function ReaderInkView:wantsHighlightPreview()
    return self.capturing and self.tool == "pen" and self.pen_style == "highlighter"
        and not self.book.surface and self:getSetting("inkaway_snap_text", true) ~= false
        and self.book.highlightPreview ~= nil and self:highlightPreviewOn()
end

-- Does a pen lift wait a moment before the stroke is taken (see
-- InkAwayView:penUp)? For a highlighter stroke that becomes a highlight: a pen
-- can lose the glass for a frame or two when it moves slowly and lightly, and
-- each piece was a highlight of its own, words apart or the same word twice. A
-- highlight never needs a lift for its letters to stay apart, as writing does.
function ReaderInkView:penBridgesLift()
    return self.capturing and self.tool == "pen" and self.pen_style == "highlighter"
        and not self.book.surface and self:getSetting("inkaway_snap_text", true) ~= false
end

function ReaderInkView:beginStroke(sx, sy)
    self:clearHighlightPreview()
    self._hlp, self._hlc = nil, nil
    local r = InkAwayView.beginStroke(self, sx, sy)
    if self:wantsHighlightPreview() then self._hlp = { memo = {}, n = 0, at = self:nowMs() } end
    -- (a highlighter stroke may carry its highlight over the page: see carryHighlight)
    if self:wantsHighlightCarry() then
        self._hlc = { away = false }
    elseif self.tool == "pen" and self.pen_style == "highlighter" and not self._hlc_said then
        self._hlc_said = true   -- (once a visit: why a highlight can't go on over the page here)
        local book = self.book
        logger.info("Ink Away #60: highlights can't go on over the page here:", "surface", tostring(book.surface ~= nil),
            "snap", tostring(self:getSetting("inkaway_snap_text", true)),
            "can", tostring(book.canCarryHighlight and book:canCarryHighlight()))
    end
    return r
end

function ReaderInkView:addScreenPoint(sx, sy, fresh, lift)
    InkAwayView.addScreenPoint(self, sx, sy, fresh, lift)
    local c = self._hlc
    if c and not lift then
        local a = self:writableArea()
        local dir = Carry.zone(sx, sy, a, self.screen_w, self.screen_h)
        if not dir then
            c.away = true
        elseif c.away then
            c.away = false   -- (once per visit to the corner)
            logger.info("Ink Away #60: the highlighter reached", dir == 1 and "the page's end" or "the page's start",
                "at", sx, sy, "area", a.x, a.y, a.w, a.h)
            if self:carryHighlight(dir) then return end
        end
    end
    local p = self._hlp
    if not p or lift then return end
    self:highlightPreviewStep(p)
end

-- The preview of stroke `p`, when it has grown since it was last asked and
-- PREVIEW_MS has gone by. Asked too soon, it is asked once more when that time
-- is up, so a pen that stops still has the underline reach where it stopped.
function ReaderInkView:highlightPreviewStep(p)
    if self._hlp ~= p or not self:wantsHighlightPreview() then return end
    local live = self.canvas.live
    if not (live and live.pts) or #live.pts <= p.n then return end
    local now = self:nowMs()
    if now - p.at < PREVIEW_MS then
        if not p.trail then
            p.trail = function() p.trail = nil; self:highlightPreviewStep(p) end
            UIManager:scheduleIn((PREVIEW_MS - (now - p.at)) / 1000 + 0.01, p.trail)
        end
        return
    end
    p.n, p.at = #live.pts, now
    local ok, boxes = pcall(self.book.highlightPreview, self.book, live, p.memo)
    self:showHighlightPreview(ok and boxes or nil)
end

------------------------------------------------------------------------------
-- A highlight carried over a page turn (#60): the highlighter, as the
-- highlight tool or picked as a pen, by the rules of ink/reader/hlcarry.lua
------------------------------------------------------------------------------

-- The part of the screen the page can be written on: beside the toolbar and
-- above the reader's status bar (where the page number takes a touch).
function ReaderInkView:writableArea()
    local v = self.view
    local a = { x = v.area_x, y = v.area_y, w = v.area_w, h = v.area_h }
    local p = self:pageNumberRect()
    if p and p.y < a.y + a.h then a.h = math.max(1, p.y - a.y) end
    return a
end

-- Does the stroke drawn make the reader's highlight (and may carry it on)?
function ReaderInkView:wantsHighlightCarry()
    return self.capturing and self.tool == "pen" and self.pen_style == "highlighter"
        and not self.book.surface and self:getSetting("inkaway_snap_text", true) ~= false
        and self.book.carryAtCorner ~= nil and self.book:canCarryHighlight()
end

-- The highlighter stroke came into corner `dir` (1: the bottom right, -1: the
-- top left). If it ran along the page's last line (or first), the page turns
-- with its words kept, the stroke goes and the rest of the touch counts for
-- nothing; the next highlighter stroke ends the highlight (see takeStroke).
-- Returns whether it did.
function ReaderInkView:carryHighlight(dir)
    local live = self.canvas.live
    if not (live and live.pts) then return false end
    local pts = {}
    for i, v in ipairs(live.pts) do pts[i] = v end
    local op = { kind = "ink", style = "highlighter", width = live.width, color = live.color, pts = pts }
    local book = self.book
    -- a stroke ending one carried highlight that turns again goes on with it
    local earlier
    local pending = self._hl_carry
    if pending then
        self:dropCarry()
        if pending.sels and book:continuesCarry(pending, op, self:writableArea()) then
            earlier = pending.sels
        else
            self:finishCarry(pending)
        end
    end
    local ok, carry = pcall(book.carryAtCorner, book, op, dir, earlier, function(c)
        -- (on this page, before it turns: the stroke goes; a fixed page's
        -- highlight is made here and undone here)
        self:dropLiveStroke()
        if c.item then self.canvas:pushMark({ item = c.item }) end
    end, self:writableArea(), function(d)
        -- the annotation mode's own turn: this page's ink kept, the next one's shown
        self._carry_turning = true
        local okt, err = pcall(self.turnPage, self, d)
        self._carry_turning = nil
        if not okt then error(err) end
        -- (an e-ink update of the stroke still under way could leave the panel
        -- showing the new page in the stroke's box alone: no live refresh is
        -- left pending, and the whole page is sent once more a moment later)
        self:liveDrop()
        UIManager:scheduleIn(0.3, function()
            if self.closing then return end
            self._blit_rect, self._area_only, self._paint_all = nil, false, true
            UIManager:setDirty(self, "partial")
        end)
    end)
    if not (ok and carry) then
        if not ok then logger.warn("Ink Away: carry the highlight:", carry) end
        -- (the turn did not happen: a pending one goes back as it was)
        if earlier then self._hl_carry = pending end
        return false
    end
    self._hlc = nil
    self._swallow = true
    carry.timer = function() if self._hl_carry == carry then self:dropCarry(); self:finishCarry(carry) end end
    self._hl_carry = carry
    UIManager:scheduleIn(Carry.WAIT_S, carry.timer)
    -- the same touch goes on over the new page (a reflowing book): the
    -- highlight runs from the page's top to where it lifts
    self._carry_touch = { carry = carry, left = false, at = 0 }
    return true
end

-- The rest of the touch that turned the page (see InkAwayView:onIaPan): once it
-- has left the corner, the text from the new page's top to the word under it
-- is underlined, as the highlight it will end.
function ReaderInkView:swallowedPan(pos)
    local t = self._carry_touch
    if not (t and pos) then return end
    if self._hl_carry ~= t.carry then self._carry_touch = nil; return end
    local a = self:writableArea()
    if not t.left then
        if Carry.zone(pos.x, pos.y, a, self.screen_w, self.screen_h) then return end
        t.left = true
    end
    t.x, t.y = pos.x, pos.y
    self:carryPreviewStep(t)
end

-- The underline of touch `t` going on with a carried highlight, at most every
-- PREVIEW_MS; asked too soon, once more when that time is up (with where the
-- touch is then), so it reaches where the pen stopped.
function ReaderInkView:carryPreviewStep(t)
    if self._carry_touch ~= t or self._hl_carry ~= t.carry or not t.left or not self:highlightPreviewOn() then return end
    local now = self:nowMs()
    if now - t.at < PREVIEW_MS then
        if not t.trail then
            t.trail = function() t.trail = nil; self:carryPreviewStep(t) end
            UIManager:scheduleIn((PREVIEW_MS - (now - t.at)) / 1000 + 0.01, t.trail)
        end
        return
    end
    if t.shown_x == t.x and t.shown_y == t.y then return end
    t.at, t.shown_x, t.shown_y = now, t.x, t.y
    local ok, boxes = pcall(self.book.carryRunBoxes, self.book, t.carry, t.x, t.y)
    self:showHighlightPreview(ok and boxes or nil)
end

-- That touch lifted: if it left the corner, the highlight ends at the word
-- where it lifted; else it waits for the next stroke (see takeStroke).
function ReaderInkView:swallowedLift(pos)
    local t = self._carry_touch
    self._carry_touch = nil
    if not t then return end
    local strips = self:clearHighlightPreview(true)
    self._page_redrawn = false
    self:endCarryTouch(t, pos)
    if strips and not self._page_redrawn then self:refreshStrips(strips, "fast") end
end

function ReaderInkView:endCarryTouch(t, pos)
    if self._hl_carry ~= t.carry then return end
    local a = self:writableArea()
    if pos and not (t.left or not Carry.zone(pos.x, pos.y, a, self.screen_w, self.screen_h)) then return end
    local x, y = (pos and pos.x) or t.x, (pos and pos.y) or t.y
    if not x then return end
    local book = self.book
    local ok, run = pcall(book.carryRunTo, book, t.carry, x, y)
    if not (ok and run) then
        logger.info("Ink Away #60: the touch lifted on no word at", x, y, "- the next stroke can end the highlight")
        return
    end
    self:dropCarry()
    local item = book:finishCarryWith(t.carry, run)
    if item then
        self.canvas:pushMark({ item = item })
        self:pageChanged()
        logger.info("Ink Away #60: the highlight ends where the touch lifted")
    end
end

-- Let the stroke being drawn go, as if never begun (the page is drawn again).
function ReaderInkView:dropLiveStroke()
    if not self.capturing then return end
    UIManager:unschedule(self._finalize)
    self.pending_lift = nil
    self.capturing = false
    self:clearHighlightPreview()
    self._hlp = nil
    self.canvas:cancelStroke()
    self.last_cx, self.last_cy = nil, nil
    self._hw_stroke, self._hw_rect = false, nil
    self:recompose()
end

-- The carried highlight no longer waits.
function ReaderInkView:dropCarry()
    local c = self._hl_carry
    if c then UIManager:unschedule(c.timer) end
    self._hl_carry = nil
end

-- A carried highlight that got no end: its words are the highlight, undone
-- like any (a fixed page's was made at the turn).
function ReaderInkView:finishCarry(c, under)
    local ok, item = pcall(self.book.finishCarry, self.book, c)
    if ok and item then
        if under then self.canvas:pushMarkUnder({ item = item }) else self.canvas:pushMark({ item = item }) end
        self:pageChanged()
    end
end

-- The preview underline's thickness (px).
local function underlineT() return math.max(2, Screen:scaleBySize(3)) end

-- The underline strips of `boxes` (see ink/reader/underline.lua), kept to the
-- page area.
function ReaderInkView:underlineStrips(boxes)
    local v = self.view
    return Underline.strips(boxes, underlineT(), v.area_x, v.area_y, v.area_x + v.area_w, v.area_y + v.area_h)
end

-- Blit and refresh the screen boxes `rects` ({ x0, y0, x1, y1 }) grown by a
-- pixel or two: each on its own, so lines apart are never one big refresh.
function ReaderInkView:refreshStrips(rects, mode)
    local v, pad = self.view, 2
    for _i, r in ipairs(rects or {}) do
        local x0, y0 = math.max(v.area_x, r.x0 - pad), math.max(v.area_y, r.y0 - pad)
        local x1, y1 = math.min(v.area_x + v.area_w, r.x1 + pad), math.min(v.area_y + v.area_h, r.y1 + pad)
        if x1 > x0 and y1 > y0 then
            self._blit_rect = InkGeom.growRect(self._blit_rect, x0 - v.area_x, y0 - v.area_y, x1 - v.area_x, y1 - v.area_y)
            self._area_only = true
            self:refreshAreaBox(mode, x0, y0, x1, y1)
        end
    end
end

-- Show `boxes` (nil: none) as the preview: only the parts of the underlines
-- that changed are blitted again and refreshed, and the underlines are drawn
-- over them (see drawFabs). Unchanged, nothing is sent.
function ReaderInkView:showHighlightPreview(boxes)
    local strips = boxes and self:underlineStrips(boxes) or nil
    if strips and #strips == 0 then strips, boxes = nil, nil end
    local changed = Underline.changed(self._hl_strips, strips)
    self._hl_preview, self._hl_strips, self._hl_strips_of = boxes, strips, boxes
    self:refreshStrips(changed, "fast")
end

-- The preview goes. `quiet` (the page is about to be drawn again whole): no
-- refresh of its own; its strips are returned, for the caller to refresh if
-- the page is not drawn again after all.
function ReaderInkView:clearHighlightPreview(quiet)
    if not self._hl_preview then return nil end
    if not quiet then
        self:showHighlightPreview(nil)
        return nil
    end
    local strips = self._hl_strips
    self._hl_preview, self._hl_strips = nil, nil
    return strips
end

-- A thick black line under each box of the preview (black: the live refresh
-- shows only black and white), kept to the page area: a line of text that runs
-- under the toolbar is underlined only beside it, since only the area is
-- blitted again when the preview changes or goes.
function ReaderInkView:paintHighlightPreview(bb)
    -- (the strips of the boxes shown: worked out again if those were set some other way)
    if self._hl_strips_of ~= self._hl_preview then
        self._hl_strips = self._hl_preview and self:underlineStrips(self._hl_preview) or nil
        self._hl_strips_of = self._hl_preview
    end
    for _i, s in ipairs(self._hl_strips or {}) do
        bb:paintRect(s.x0, s.y0, s.x1 - s.x0, s.y1 - s.y0, Blitbuffer.COLOR_BLACK)
    end
end

-- Clip part of the page (ink/reader/capture.lua): outlined, confirmed, then on
-- the clipboard as a picture, to paste with the lasso.
function ReaderInkView:startPageClip()
    local ok, err = pcall(function() require("ink/reader/capture").open(self.book) end)
    if not ok then logger.warn("Ink Away: could not start the page clip:", err) end
end

-- A stroke of the eraser (not taking whole strokes): the strokes it crosses are
-- cut into the parts outside it, each anchored on its own when saved. One undo
-- step, as the stroke was.
function ReaderInkView:cutWithEraser(op)
    local Cut = require("ink/cut")
    self.canvas:undo()            -- the eraser's own stroke, as if never drawn
    self.canvas.redo_stack = {}
    local before = {}
    for i, o in ipairs(self.canvas.ops) do before[i] = o end
    local ops, changed = Cut.ops(self.canvas.ops, op.pts, (op.width or 1) / 2,
        { text = not self.text_erase_protect, pictures = self.erase_bg })
    -- the reader's highlights it crossed go too, in the same undo step (#21)
    local hls = self.book.highlightsAt and self.book:highlightsAt(op.pts, (op.width or 1) / 2) or {}
    if #hls > 0 then
        if changed then self.canvas.ops = ops end
        self:removeHighlights(hls, changed and before or nil, changed and ops or nil)
        return true
    end
    if changed then
        self.canvas:pushHistory()
        self.canvas.ops = ops
    end
    self:composeCanvas()
    self:renderView()
    UIManager:setDirty(self, "ui")
    return true
end

function ReaderInkView:undoMark(mark)
    if mark.recolour then return self:applyRecolour(mark.recolour, true) end
    if mark.ends then return self:applyEnds(mark.ends, true) end
    if mark.erased then   -- highlights an eraser or a hold took away: back, with the ink
        for i, it in ipairs(mark.erased) do
            local back = self.book:restoreHighlight(it)
            if back then mark.erased[i] = back end
        end
        if mark.before then self.canvas.ops = mark.before end
        self:pageChanged()
        return
    end
    if mark.item and self.book:removeHighlight(mark.item) then self:pageChanged() end
end

function ReaderInkView:redoMark(mark)
    if mark.recolour then return self:applyRecolour(mark.recolour, false) end
    if mark.ends then return self:applyEnds(mark.ends, false) end
    if mark.erased then
        for _i, it in ipairs(mark.erased) do self.book:removeHighlight(it) end
        if mark.after then self.canvas.ops = mark.after end
        self:pageChanged()
        return
    end
    if not mark.item then return end
    local item = self.book:restoreHighlight(mark.item)
    if item then mark.item = item; self:pageChanged() end
end

-- Take the reader's highlights `items` off the book (#21: the eraser only
-- worked on ink, and a highlight could only go from KOReader's own menu once
-- Ink Away was closed): one undo step, with the ink the same stroke changed
-- (`before` and `after`, the page's ops then) when it did. Returns whether
-- anything went.
function ReaderInkView:removeHighlights(items, before, after)
    local gone = {}
    for _i, it in ipairs(items) do
        if self.book:removeHighlight(it) then gone[#gone + 1] = it end
    end
    if #gone == 0 and not before then return false end
    self.canvas.redo_stack = {}
    self.canvas:pushMark({ erased = gone, before = before, after = after })
    self:pageChanged()
    return #gone > 0
end

-- The whole-stroke eraser over a book: the highlights along its path go too,
-- in the same undo step as the strokes it took.
function ReaderInkView:wipeEnd()
    local w = self._wipe
    local path, removed = w and w.path, w and w.removed or 0
    InkAwayView.wipeEnd(self)
    if not (path and #path >= 2 and self.book.highlightsAt) then return end
    local hls = self.book:highlightsAt(path, (self.eraser_width or 1) / 2)
    if #hls == 0 then return end
    local before, after
    local top = removed > 0 and self.canvas.undo_stack[#self.canvas.undo_stack]
    if top and top.snap then
        table.remove(self.canvas.undo_stack)
        before = top.snap
        after = {}
        for i, o in ipairs(self.canvas.ops) do after[i] = o end
    end
    self:removeHighlights(hls, before, after)
end

-- A hold on a highlight with nothing of the ink under it (a navigating finger,
-- or the lasso): offer to take it away (#32's long press).
function ReaderInkView:highlightPromptAt(pos)
    if not (pos and self.book.highlightsAt) then return false end
    local items = self.book:highlightsAt({ pos.x, pos.y }, Screen:scaleBySize(3))
    if #items == 0 then return false end
    -- the highlighted words, cut short
    local quote
    if #items == 1 then
        local words, n = {}, 0
        for ch in tostring(items[1].text or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            n = n + 1
            if n > 80 then words[#words + 1] = "\u{2026}"; break end
            words[#words + 1] = ch
        end
        quote = "\u{201C}" .. table.concat(words) .. "\u{201D}"
    end
    self:ask{ title = #items == 1 and _("Remove this highlight?") or _("Remove these highlights?"),
        text = quote, ok_text = _("Remove"), ok_icon = "trash",
        on_ok = function() self:removeHighlights(items) end }
    return true
end

-- The strip where the reader shows the page number (its footer, at the bottom of
-- the screen), or nil when the footer is off. A press there is a control like the
-- floating buttons, so it works with any tool in hand and never starts a stroke.
function ReaderInkView:pageNumberRect()
    local footer = self.book and self.book.ui and self.book.ui.view and self.book.ui.view.footer
    if not (footer and self.book.ui.view.footer_visible and footer.getHeight) then return nil end
    local h = footer:getHeight()
    if not h or h <= 0 then return nil end
    return { x = 0, y = self.screen_h - h, w = self.screen_w, h = h }
end

-- A tap on the page number does nothing (it sits where a hand rests); a long press
-- toggles KOReader's own bookmark on the page shown.
function ReaderInkView:fabAction(kind)
    if kind == "pagenum" then return end
    if kind == "dogear" then return self:toggleBookmark() end
    return InkAwayView.fabAction(self, kind)
end

-- The page bookmarked, with the toolbar over the corner where the reader draws
-- its dog-ear (at the top, or on the right): a small fold at the page's own
-- corner instead, so a tap there shows what it did (#95).
function ReaderInkView:paintDogear(bb)
    local d = self:dogearRect()
    local view = self.book and self.book.ui and self.book.ui.view
    if not (d and view and view.dogear_visible) then return end
    if d.y <= 0 and d.x + d.w >= self.screen_w then return end   -- (the reader's own shows)
    local s = Screen:scaleBySize(22)
    local x1, y0 = d.x + d.w, d.y
    for i = 0, s - 1 do
        bb:paintRect(x1 - s + i, y0 + i, s - i, 1, Blitbuffer.COLOR_BLACK)
    end
end

-- The page's top right corner, where a tap toggles the dog-ear as it does in
-- the reader (#95: a bookmark without closing the toolbar). As small as the
-- reader's own bookmark zone or 64 px (scaled), whichever is smaller, so the
-- corner keeps room for writing; a stroke that starts there still draws (it is
-- a floating control, see penFabFrame). nil on a viewer plugin's page.
function ReaderInkView:dogearRect()
    local v = self.view
    if not v or self.book.surface then return nil end
    -- (an open text box's Done and Format, and a selection's handles, can sit there)
    if self.editing_text or self.selection then return nil end
    local zone_w, zone_h = 0.1, 0.1
    local G = rawget(_G, "G_defaults")
    local z = G and G.readSetting and G:readSetting("DTAP_ZONE_BOOKMARK")
    if type(z) == "table" and tonumber(z.w) and tonumber(z.h) then zone_w, zone_h = z.w, z.h end
    local cap = Screen:scaleBySize(64)
    local w = math.max(Screen:scaleBySize(24), math.min(cap, math.floor(self.screen_w * zone_w)))
    local h = math.max(Screen:scaleBySize(24), math.min(cap, math.floor(self.screen_h * zone_h)))
    return { x = v.area_x + v.area_w - w, y = v.area_y, w = w, h = h }
end

function ReaderInkView:fabHold(kind)
    if kind ~= "pagenum" then return end
    self:toggleBookmark()
end

-- Bookmark the page shown, or take its bookmark away, in the reader's own list.
function ReaderInkView:toggleBookmark()
    local ui = self.book and self.book.ui
    local bookmark = ui and ui.bookmark
    if not (bookmark and bookmark.onToggleBookmark) then return false end
    if not pcall(function() bookmark:onToggleBookmark() end) then return false end
    local on = ui.view and ui.view.dogear_visible
    self:pageChanged()   -- the page again, with or without its dog-ear
    self:showNotice(on and _("Bookmark added") or _("Bookmark removed"), 2)
    return true
end

function ReaderInkView:holdMenuAt(pos)
    if self:hitTestImage(pos.x, pos.y) or self:hitTestShape(pos.x, pos.y) or self:hitTestText(pos.x, pos.y) then
        return InkAwayView.holdMenuAt(self, pos)
    end
    self:highlightPromptAt(pos)
end

function ReaderInkView:selectAt(pos, tap)
    if InkAwayView.selectAt(self, pos) then return true end
    -- a tap with the lasso offers the colours, a hold offers to remove it
    if tap and self:highlightTap(pos) then return true end
    return self:highlightPromptAt(pos)
end

-- The book's page changed under the ink (a highlight added or taken away):
-- draw it again, and the canvas over it.
function ReaderInkView:pageChanged()
    self._page_redrawn = true
    self.book:snapshot(self.bg_bb)
    self:composeCanvas()
    self:renderView()
    UIManager:setDirty(self, "ui")
end

------------------------------------------------------------------------------
-- Turning the book's pages
------------------------------------------------------------------------------

function ReaderInkView:turnPage(dir)
    if self.book.surface then return self:turnSurfacePage(dir) end
    -- (a turn by hand ends a highlight carried over the page: its words alone)
    if self._hl_carry and not self._carry_turning then
        local c = self._hl_carry
        self:dropCarry()
        self:finishCarry(c)
    end
    self:flushPending()
    self:cancelShape()
    if self.editing_text then self:finishTextEdit(true) end
    self:resetLasso()
    self:saveDocument()
    self.book:turn(dir)
    self:loadBookPage()
    self:composeCanvas()
    self:renderView()
    -- the whole page is new: no part-of-the-area paint left from before (a
    -- highlighter's underline going away marks only its own box, and a turn in
    -- the middle of a stroke showed the new page in that box alone)
    self._hl_preview, self._hl_strips = nil, nil
    self._blit_rect, self._area_only, self._paint_all = nil, false, true
    UIManager:setDirty(self, "partial")
end

-- While a viewer plugin turns its page (it may animate it): its live picture is
-- shown with the toolbar, and nothing is drawn or tapped until it is done. These
-- stand in for the view's own only then (see surfaceNavigating).
local function navigatingPaintTo(self, bb, x, y)
    self.book:snapshot(bb, true, true)
    if not self._toolbar_hidden then
        local tx, ty = x + (self._bar_x or 0), y + (self._bar_y or 0)
        local size = self.toolbar:getSize()
        bb:paintRect(tx, ty, size.w, size.h, Blitbuffer.COLOR_WHITE)
        self:paintBarMarks(bb, tx, ty)
        self.toolbar:paintTo(bb, tx, ty)
        self:paintBarIcons(bb, tx, ty)
        self:darkToolbar(bb, tx, ty)
    end
    self:drawFabs(bb)
end
local function navigatingHandleEvent(self, event)
    if event.handler == "onGesture" or event.handler == "onKeyPress" then return true end
    return ReaderInkView.handleEvent(self, event)
end
local function navigatingInArea() return false end

function ReaderInkView:surfaceNavigating(on)
    self._surface_navigating = on or nil
    if on then
        self.paintTo, self.handleEvent, self.inArea = navigatingPaintTo, navigatingHandleEvent, navigatingInArea
        -- (a Boox's firmware would ink the old page's place while the new one comes:
        -- not until the view paints itself again, which asks for its region anew)
        if self._boox_ink then pcall(function() require("ink/booxdrive").want(self, nil) end) end
    else
        self.paintTo, self.handleEvent, self.inArea = nil, nil, nil   -- (the view's own again)
    end
end

-- A turn on a viewer plugin's page: what is in hand kept first, then the
-- viewer turns, and the new page and its ink come once it says it is done.
function ReaderInkView:turnSurfacePage(dir)
    if self._surface_navigating then return end
    self:flushPending()
    self:cancelShape()
    if self.editing_text then self:finishTextEdit(true) end
    self:resetLasso()
    self:saveDocument()
    local function loaded()
        if self.closing then return end
        self:surfaceNavigating(false)
        self:loadBookPage()
        self:composeCanvas()
        self:renderView()
        UIManager:setDirty(self, "partial")
    end
    self:surfaceNavigating(true)
    local ok, err = pcall(self.book.turn, self.book, dir, loaded, function()
        if not self.closing and self._surface_navigating then UIManager:setDirty(self, "partial") end
    end)
    if not ok then
        logger.warn("Ink Away: the viewer could not turn its page:", err)
        loaded()
    end
end

-- The toolbar's arrows: left and right on the screen, so on a viewer plugin's
-- right-to-left page (manga) the left one goes forward. On the reader's own
-- page, back and forward as always.
function ReaderInkView:turnArrow(side)
    local rtl = self.book:readingDirection() == "rtl"
    if side == "left" then self:turnPage(rtl and 1 or -1) else self:turnPage(rtl and -1 or 1) end
end

-- The canvas's page turns (a finger swipe with Finger on the page set to
-- Navigate, a two-finger swipe, the gestures) turn the book's pages (the other
-- way on a viewer plugin's right-to-left page).
function ReaderInkView:nbGo(dir)
    if self.book.surface and self.book:readingDirection() == "rtl" then dir = -dir end
    self:turnPage(dir)
end
function ReaderInkView:pageSwipes() return true end
function ReaderInkView:sidewaysRoom() return false end

-- No zoom or pan over a book: the reader's own zoom is used.
function ReaderInkView:setZoom() return false end
function ReaderInkView:pinchZoom() end
function ReaderInkView:panByScreen() end

-- Gestures that mean pages or documents act on the book.
function ReaderInkView:runAction(id)
    if id == "next_page" then self:turnPage(1); return true end
    if id == "prev_page" then self:turnPage(-1); return true end
    if id == "browse" or id == "library" then self:openBookNotes(); return true end
    if id == "toolbar" then self:setToolbarHidden(not self._toolbar_hidden); return true end
    if id == "pan" or id == "fit" then return false end
    return InkAwayView.runAction(self, id)
end

-- Gestures named for what they do over a book; moving or fitting the page is
-- the reader's, so not offered.
function ReaderInkView:actionLabel(id)
    if id == "browse" or id == "library" then return _("Book notes") end
    return InkAwayView.actionLabel(self, id)
end

function ReaderInkView:actionOffered(id)
    return id ~= "pan" and id ~= "fit" and id ~= "library"
end

-- Sheets open beside the toolbar, so it stays in reach: right of it, left of
-- it, or under it.
function ReaderInkView:sheetLeftX()
    if self._toolbar_hidden or self._bar_side ~= "left" then return nil end
    return self._vb_thick
end

function ReaderInkView:sheetRightX()
    if self._toolbar_hidden or self._bar_side ~= "right" then return nil end
    return self.screen_w - (self._vb_thick or 0)
end

function ReaderInkView:sheetTopY()
    local t = (not self._toolbar_hidden and self._bar_side == "top") and (self._vb_thick or 0) or 0
    return t + Screen:scaleBySize(6)
end

-- Above a toolbar along the bottom.
function ReaderInkView:sheetBottomY()
    if self._toolbar_hidden or self._bar_side ~= "bottom" then return nil end
    return self.screen_h - (self._vb_thick or 0) - Screen:scaleBySize(6)
end

-- A new text box over a book starts where it was tapped (beside the toolbar,
-- at the least) and runs to the page's right edge; a tap too far right starts
-- it further left, so it is never a sliver.
function ReaderInkView:newTextAt(pos)
    local Text = require("ink/text")
    local v = self.view
    local cx, cy = self:toCanvasClamped(pos.x, pos.y)
    local margin = math.max(6, math.floor(v.canvas_w * 0.02))
    local left, right = v.area_x + margin, v.area_x + v.area_w - margin
    local x = math.max(left, math.floor(cx))
    local min_w = math.floor((right - left) * 0.45)
    if right - x < min_w then x = math.max(left, right - min_w) end
    local size = self.text_size or math.max(16, math.floor(v.canvas_w / 32))
    local op = Text.new{ x = x, y = cy, w = right - x, size = size,
        font = self.text_font, align = "left" }
    self._text_tap_at = { op = op, x = math.floor(cx), y = cy }   -- where a turn on end starts it
    self:startTextEdit(op, { p = 1, o = 0 }, true, nil)
end

-- The book's notes (see ink/reader/booknotes.lua): leave the book's ink saved
-- and open them over the book.
function ReaderInkView:openBookNotes()
    local book = self.book
    self:closeCanvas()
    if book and book.openNotes then book:openNotes() end
end

-- A turned screen lays the book out again: keep the ink and leave.
function ReaderInkView:onSetDimensions()
    self:closeCanvas()
end

function ReaderInkView:onCloseWidget()
    if self._surface_navigating then self:surfaceNavigating(false) end
    -- a highlight still carried over the page: its words are the highlight
    local carried = self._hl_carry
    if carried then
        self:dropCarry()
        pcall(self.book.finishCarry, self.book, carried)
    end
    -- the book lets go of this view first, so nothing that fails while closing
    -- can leave it thinking annotation mode is still open
    local book = self.book
    local owned = book and book._view == self
    if owned then book._view = nil end
    local ok, err = pcall(InkAwayView.onCloseWidget, self)
    -- (a viewer plugin's surface let go and those listening told, after the ink is kept)
    if owned then book:finishAnnotation() end
    if book then book:repaint() end
    -- (beside the notes: they are painted whole again, under where this was)
    local notes = self.bounds and book and book._notes_view
    if notes and not notes.closing then
        notes._bar_lent = nil
        notes._paint_all = true
        UIManager:setDirty(notes, "ui")
    end
    if not ok then error(err) end
end

------------------------------------------------------------------------------
-- The toolbar, down the left side
------------------------------------------------------------------------------

-- The highlighter is a tool of its own here: the pen with the highlighter's
-- settings. The Pen goes back to the pen in hand before it, also when another
-- tool came in between (the highlighter is still the pen in hand then).
function ReaderInkView:highlighterActive()
    return self.tool == "pen" and self.pen_style == "highlighter"
end

function ReaderInkView:buildToolbar()
    local specs = {
        { id = "pen", icon = "pen", tool = true, cb = function()
            if self.pen_style == "highlighter" then
                if not self:swapPen() then self:choosePenType("solid") end
                self:setTool("pen"); self:refreshToolLabels()
            elseif self.tool == "pen" then self:openPenSettings()
            else self:setTool("pen") end
        end },
        { id = "highlight", icon = "highlighter", tool = true, cb = function()
            if self:highlighterActive() then self:openPenSettings()
            else self:choosePenType("highlighter"); self:setTool("pen"); self:refreshToolLabels() end
        end },
        { id = "erase", icon = "eraser", tool = true, cb = function()
            if self.tool == "erase" then self:openEraserSettings() else self:setTool("erase") end
        end },
        -- a group of two (the badge in its corner): the Lasso or Make room, whichever
        -- was picked last; a hold chooses (ink/reader/roomsui.lua). The Lasso tapped
        -- again: its sheet.
        { id = "lasso", icon = self:lassoGroupTool() == "room" and "room" or "lasso", tool = true,
            badge = self:canMakeRoom(), cb = function()
            if self:lassoGroupTool() == "room" then self:startRoomTool()
            elseif self.tool == "lasso" then self:openLassoMenu() else self:setTool("lasso") end
        end, hold = function()
            if self:canMakeRoom() then self:openLassoGroup()
            elseif self.tool == "lasso" then self:openLassoMenu() else self:setTool("lasso") end
        end },
        { id = "shape", icon = "shape", tool = true, cb = function()
            if self.tool == "shape" then self:openShapePicker() else self:setTool("shape") end
        end },
        { id = "text", icon = "text", tool = true, cb = function()
            if self.editing_text then self:finishTextEdit(true)
            elseif self.tool == "text" then self:openTextSettings()
            else self:setTool("text") end
        end },
        { id = "image", icon = "image", cb = function() self:chooseImage() end },
        { id = "sticker", icon = "sticker", cb = function() self:openStickers() end },
        { id = "undo", icon = "undo", cb = function() self:undo() end },
        { id = "redo", icon = "redo", cb = function() self:redo() end },
        { id = "prev", icon = "nav_prev", cb = function() self:turnArrow("left") end },
        { id = "next", icon = "nav_next", cb = function() self:turnArrow("right") end },
        { id = "menu", icon = "menu", cb = function() self:openReaderSettings() end },
        -- (beside the notes: back to them, the book's ink kept)
        -- (beside the notes: the notes' own write-on-the-book button, shown on,
        --  a tap on it is back to the notes)
        { id = "exit", icon = self.bounds and "pdfpen" or "exit", on = self.bounds ~= nil,
          cb = function() self:closeCanvas() end },
    }
    if not self:stickersInToolbar() then
        for i, s in ipairs(specs) do if s.id == "sticker" then table.remove(specs, i); break end end
    end
    local across = self._bar_side == "top" or self._bar_side == "bottom"
    self:buildVBar(specs, across and self.screen_w or self.screen_h, self._bar_side, self:toolbarFit())
end

-- A selection can be pinned to its page: it then stays at its spot on that page
-- number when the text reflows (see Place.pinned).
function ReaderInkView:canPinSelection()
    local book = self.book
    return book ~= nil and type(book.canPin) == "function" and book:canPin() == true
end

-- The Stickers button comes or goes, or a button shows another tool: the
-- toolbar is built again.
function ReaderInkView:stickersBarChanged()
    self:flushPending()
    self:buildToolbar()
    self:placeToolbar()
    self:areaChanged()
end

-- Is the toolbar sized to the book's margin (Book ink settings, off by default)?
function ReaderInkView:fitsMargin()
    return self:getSetting("inkaway_book_toolbar_fit", false) == true
end

-- The book's margin on `side`, in screen px, as the reader lays the text out:
-- its own margin setting, with the header above the text at the top and the
-- status bar under it at the bottom. nil for a book without margins of its
-- own (a PDF or a comic, whose margins are part of the page).
function ReaderInkView:bookMargin(side)
    local ui = self.book and self.book.ui
    local doc = ui and ui.document
    if not (doc and ui.rolling and doc.getPageMargins) then return nil end
    local ok, m = pcall(doc.getPageMargins, doc)
    if not (ok and type(m) == "table" and tonumber(m[side])) then return nil end
    local px = tonumber(m[side])
    if side == "top" and doc.getHeaderHeight then
        local okh, hh = pcall(doc.getHeaderHeight, doc)
        if okh and tonumber(hh) then px = px + tonumber(hh) end
    end
    return px
end

-- The toolbar's thickness when it fits the margin on its side, a little short of
-- the text (VBar.fitGap), or nil for the usual size (the setting off, or a book
-- without margins).
function ReaderInkView:toolbarFit()
    if self.bar_thick then return self.bar_thick end
    if not self:fitsMargin() then return nil end
    local m = self:bookMargin(self._bar_side or "left")
    return m and VBar.fitThickness(m - VBar.fitGap()) or nil
end

-- Turn the margin fit on or off (from the book's settings).
function ReaderInkView:setToolbarFit(on)
    self:flushPending()
    self:prepareSurfaceLayout()
    self:setSetting("inkaway_book_toolbar_fit", on and true or false)
    self:buildToolbar()
    self:placeToolbar()
    self:areaChanged()
end

-- The highlighter has its own button here.
function ReaderInkView:vbarActive()
    if self:highlighterActive() then return "highlight" end
    return VBar.vbarActive(self)
end

------------------------------------------------------------------------------
-- Hiding the toolbar
------------------------------------------------------------------------------

-- Over a book the only floating control is the toolbar's tab: a small chevron
-- beside the toolbar (it slides the toolbar away) or at that edge of the
-- screen once it is hidden (it brings it back): near the top of a side
-- toolbar, near the right end of one across the top or bottom. No zoom or Pan
-- buttons.
function ReaderInkView:fabRect(which)
    if self.page_rect and which == "bar" then return nil end   -- (beside the notes it stays)
    if which ~= "bar" or not self.view then return nil end
    local W, H = self.screen_w, self.screen_h
    local gap, len, wid, inset = Screen:scaleBySize(2), Screen:scaleBySize(40), Screen:scaleBySize(24), Screen:scaleBySize(8)
    local t = self._toolbar_hidden and 0 or (self._vb_thick or 0)
    local side = self._bar_side or "left"
    if side == "right" then return { x = W - t - gap - wid, y = inset, w = wid, h = len } end
    if side == "top" then return { x = W - inset - len, y = t + gap, w = len, h = wid } end
    if side == "bottom" then return { x = W - inset - len, y = H - t - gap - wid, w = len, h = wid } end
    return { x = t + gap, y = inset, w = wid, h = len }
end

function ReaderInkView:fabHit(px, py)
    if not (self._bar_toggle_hidden or self.editing_text) then
        local r = self:fabRect("bar")
        if r and px >= r.x and px < r.x + r.w and py >= r.y and py < r.y + r.h then return "bar" end
    end
    -- the page number: a long press bookmarks (see pageNumberRect)
    local p = self:pageNumberRect()
    if p and InkGeom.inRect(px, py, p) then return "pagenum" end
    -- the top right corner: a tap toggles the dog-ear (see dogearRect)
    local d = self:dogearRect()
    if d and InkGeom.inRect(px, py, d) then return "dogear" end
    return nil
end

-- The tab: a light rounded tab with a chevron pointing where the toolbar goes.
function ReaderInkView:drawFabs(bb)
    self:paintDogear(bb)
    if self._hl_preview then
        -- (only while the stroke is drawn, or the touch that turned the page
        -- goes on over the new one: one called off leaves none behind)
        if self.capturing or self._carry_touch then self:paintHighlightPreview(bb) else self._hl_preview, self._hl_strips = nil, nil end
    end
    if self._bar_toggle_hidden or self.editing_text then return end
    local r = self:fabRect("bar")
    if not r then return end
    local fill, edge = Blitbuffer.Color8(0xF0), Blitbuffer.Color8(0xB4)
    bb:paintRoundedRect(r.x, r.y, r.w, r.h, edge, Screen:scaleBySize(8))
    local b = Screen:scaleBySize(1)
    bb:paintRoundedRect(r.x + b, r.y + b, r.w - 2 * b, r.h - 2 * b, fill, Screen:scaleBySize(7))
    -- the chevron: two short strokes pointing to the toolbar's side while it is
    -- shown (hide it there) and away from it once hidden (bring it back)
    local cx, cy = r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2)
    local s = Screen:scaleBySize(6)
    local t = math.max(2, Screen:scaleBySize(2))
    local side = self._bar_side or "left"
    local toward = (side == "left" or side == "top") and -1 or 1   -- the toolbar's side: - left/up, + right/down
    local dir = self._toolbar_hidden and -toward or toward
    local across = side == "top" or side == "bottom"
    for i = 0, s do
        local a = -dir * math.floor(s / 2) + dir * i
        if across then
            bb:paintRect(cx - s + i, cy + a, t, t, Blitbuffer.COLOR_BLACK)
            bb:paintRect(cx + s - i - t + 1, cy + a, t, t, Blitbuffer.COLOR_BLACK)
        else
            bb:paintRect(cx + a, cy - s + i, t, t, Blitbuffer.COLOR_BLACK)
            bb:paintRect(cx + a, cy + s - i - t + 1, t, t, Blitbuffer.COLOR_BLACK)
        end
    end
end

-- Slide the toolbar away (or back): the page then fills the screen.
function ReaderInkView:setToolbarHidden(hidden)
    if (self._toolbar_hidden or false) == hidden then return end
    self:flushPending()
    self:prepareSurfaceLayout()
    self._toolbar_hidden = hidden
    self:setSetting("inkaway_book_toolbar_hidden", hidden)
    self:placeToolbar()
    self:areaChanged()
end

------------------------------------------------------------------------------
-- The book's settings
------------------------------------------------------------------------------

function ReaderInkView:openReaderSettings()
    if self:rebuildSheet("_settings_dialog") then return end
    self:ensureUserIcons()
    local content_w = self:sheetWidth()
    local function closeSelf() self:closeSheet("_settings_dialog") end
    local build = function(menu)
        local content = VerticalGroup:new{ align = "left" }
        local function add(w) table.insert(content, w) end
        add(self:sheetTitle(_("Book ink"), content_w, _("Done"), closeSelf, nil, {
            { icon = "cloud", cb = function() closeSelf(); self:openSync() end },
            { icon = "appearance", cb = function() closeSelf(); self:openAppearance() end },
            { label = _("Guide"), cb = function() self:openGuide() end } }))
        add(VerticalSpan:new{ width = Screen:scaleBySize(12) })
        add(ToggleRow:new{ label = _("Show ink while reading"), is_on = self:getSetting("inkaway_book_ink", true) ~= false,
            width = content_w, parent = menu,
            callback = function(on) self:setSetting("inkaway_book_ink", on) end })
        add(VerticalSpan:new{ width = Screen:scaleBySize(10) })
        add(ToggleRow:new{ label = _("Highlighter snaps to the text"),
            is_on = self:getSetting("inkaway_snap_text", true) ~= false,
            width = content_w, parent = menu,
            callback = function(on) self:setSetting("inkaway_snap_text", on) end })
        add(VerticalSpan:new{ width = Screen:scaleBySize(4) })
        add(self:sheetHint(_("Over text it makes a real highlight; elsewhere it stays ink."), content_w))
        add(VerticalSpan:new{ width = Screen:scaleBySize(10) })
        add(ToggleRow:new{ label = _("Underline the words while highlighting"), is_on = self:highlightPreviewOn(),
            width = content_w, parent = menu,
            callback = function(on) self:setSetting("inkaway_hl_preview", on) end })
        add(VerticalSpan:new{ width = Screen:scaleBySize(4) })
        add(self:sheetHint(_("Shows what you'll highlight. Off is faster on slow readers."), content_w))
        add(VerticalSpan:new{ width = Screen:scaleBySize(14) })
        add(self:sheetLabel(_("Toolbar")))
        add(VerticalSpan:new{ width = Screen:scaleBySize(6) })
        add(self:segmentedRow({ { "left", _("Left") }, { "right", _("Right") }, { "top", _("Top") },
                { "bottom", _("Bottom") } }, self._bar_side, content_w,
            function(side) closeSelf(); self:setToolbarSide(side); self:openReaderSettings() end))
        add(VerticalSpan:new{ width = Screen:scaleBySize(10) })
        add(ToggleRow:new{ label = _("Fit the toolbar in the margin"), is_on = self:fitsMargin(),
            width = content_w, parent = menu,
            callback = function(on) self:setToolbarFit(on) end })
        add(VerticalSpan:new{ width = Screen:scaleBySize(4) })
        add(self:sheetHint(_("Sized to the book's margin, clear of the text. Not for PDFs."), content_w))
        -- (Pen and input is in the Pen sheet, where the pen is)
        add(VerticalSpan:new{ width = Screen:scaleBySize(14) })
        add(self:actionButton(_("Stickers\u{2026}"), content_w, function()
            closeSelf(); self:openStickerOptions() end))
        add(VerticalSpan:new{ width = Screen:scaleBySize(10) })
        add(self:actionButton(_("Export\u{2026}"), content_w, function()
            closeSelf(); self:openExport() end, nil, nil, "export"))
        add(VerticalSpan:new{ width = Screen:scaleBySize(10) })
        add(self:actionButton(_("Gestures and pen buttons"), content_w, function()
            closeSelf(); self:openGestureSettings() end))
        add(VerticalSpan:new{ width = Screen:scaleBySize(10) })
        add(self:actionButton(_("Refresh the screen"), content_w, function()
            closeSelf(); self:refreshScreen() end))
        if self.book and self.book:hasInk() then
            add(VerticalSpan:new{ width = Screen:scaleBySize(10) })
            add(self:actionButton(_("Delete all annotations on this book\u{2026}"), content_w, function()
                closeSelf(); self:confirmDeleteBookInk() end))
        end
        return content
    end
    self:showSheet("_settings_dialog", build)
end

-- Deleting every annotation on the book takes two confirmations; they then
-- wait in Ink Away's trash for 30 days.
function ReaderInkView:confirmDeleteBookInk()
    self:ask{ field = "_delete_ink", title = _("Delete all annotations?"),
        text = _("Everything you drew, wrote and placed on this book goes, on every page. Highlights the highlighter turned into the reader's own stay, and so do the book's notes."),
        ok_text = _("Continue"), on_ok = function()
            self:ask{ field = "_delete_ink", title = _("Are you sure?"),
                text = self:trashOn() and _("All of this book's annotations will be deleted now. They wait in Ink Away's trash for 30 days in case you want them back.")
                    or _("All of this book's annotations will be deleted now, for good."),
                ok_text = _("Delete"), ok_icon = "trash", on_ok = function() self:deleteBookInk() end }
        end }
end

-- Move the book's annotations to the trash and show the page without them; the
-- annotation mode stays open on the empty page, with nothing to undo.
function ReaderInkView:deleteBookInk()
    self:flushPending()
    self:cancelShape()
    if self.editing_text then self:finishTextEdit(true) end
    self:resetLasso()
    self:saveDocument()
    local item, err = self.book:trashInk(self:libraryDir())
    if not item then
        self:tell(_("Could not delete the annotations.\n") .. tostring(err))
        return
    end
    self:loadBookPage()
    self._anchored_rev = self.canvas.rev
    self:composeCanvas()
    self:renderView()
    UIManager:setDirty(self, "ui")
    if not self:trashOn() then
        pcall(require("ink/trash").forget, self:libraryDir(), item.id)
        self:showNotice(_("Deleted for good"))
        return
    end
    self:tell(_("This book's annotations wait in Ink Away's trash for 30 days. To put them back: Ink Away's library, its menu, Trash."),
        { title = _("Moved to the trash"), field = "_delete_ink" })
end

-- The gear in the canvas's sheets opens these over a book.
function ReaderInkView:openSettings() self:openReaderSettings() end

return ReaderInkView
