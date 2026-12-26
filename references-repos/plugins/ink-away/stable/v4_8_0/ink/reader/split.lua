--[[
Beside the book (#98): the screen shared between the book and an Ink Away view,
the notes (ink/reader/notesview.lua) or a board (ink/board/view.lua). Which part
is whose, the band between them that a hold and a drag move, the side the
toolbar is on, and whose touch is whose. Both views share the layout: a reader
who moved the line finds it where it was left.
Mixed into a view class with Split.into(Class); the view has `split` ("right",
"left" or "bottom": the view's side; nil when it has the screen), `book`, `_panel` (its part of the screen)
and setSplit(side, force), which lays it out again.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local UIManager = require("ui/uimanager")

local Screen = Device.screen

-- The settings: the layout last chosen ("bottom": the book above, "right": the
-- book on the left, "left": on the right, for the left-handed), the book's share
-- of the screen in each (with "_bottom", "_right" or "_left" after it), the side
-- the toolbar is on, and the side last chosen side by side.
local Split = {
    SIDE = "inkaway_notes_split",
    FRAC = "inkaway_notes_split_frac",
    BAR = "inkaway_notes_split_bar",
    -- with a document beside the book too: the toolbar along the divider, the
    -- screen's whole width (or height), over the document and the notes both
    WIDE = "inkaway_notes_split_bar_wide",
    LR = "inkaway_notes_split_lr",
}
local FRAC_MIN, FRAC_MAX = 0.25, 0.75

-- The book's share of the screen beside its notes in layout `side`: half,
-- unless the line between them was dragged (in each layout on its own).
function Split:splitFrac(side)
    local f = tonumber(self:getSetting(Split.FRAC .. "_" .. (side or self.split or "bottom")))
    if not f then return 0.5 end
    return math.max(FRAC_MIN, math.min(FRAC_MAX, f))
end

-- The band between the book and its notes: its line, and the grip a hold drags.
function Split:dividerSize()
    return Screen:scaleBySize(14)
end

-- Beside the book: the book's part of the screen, the notes' and the band
-- between them, for layout `side` and the book's share `frac`. The book is at
-- the top left, but with the view on the left (it is then drawn moved, see
-- ink/reader/shift.lua).
function Split:splitRects(side, frac)
    local W, H = self.screen_w, self.screen_h
    local D = self:dividerSize()
    frac = frac or self:splitFrac(side)
    if (side or self.split) == "bottom" then
        local bh = math.floor((H - D) * frac)
        return { x = 0, y = 0, w = W, h = bh }, { x = 0, y = bh + D, w = W, h = H - bh - D },
            { x = 0, y = bh, w = W, h = D }
    end
    local bw = math.floor((W - D) * frac)
    if (side or self.split) == "left" then
        local nw = W - bw - D
        return { x = nw + D, y = 0, w = bw, h = H }, { x = 0, y = 0, w = nw, h = H },
            { x = nw, y = 0, w = D, h = H }
    end
    return { x = 0, y = 0, w = bw, h = H }, { x = bw + D, y = 0, w = W - bw - D, h = H },
        { x = bw, y = 0, w = D, h = H }
end

-- The side of the notes the toolbar is on beside the book: the one chosen, else
-- across the top of notes under the book and down the side of notes beside it
-- that is next to the book.
function Split:splitBarSide(side)
    local saved = self:getSetting(Split.BAR)
    if saved == "top" or saved == "bottom" or saved == "left" or saved == "right" then return saved end
    side = side or self.split
    if side == "bottom" then return "top" end
    return side == "left" and "right" or "left"
end

-- The layout beside the book: the one last chosen, else the notes on the right
-- on a landscape screen and under the book on a portrait one.
function Split:splitSide()
    local saved = self:getSetting(Split.SIDE)
    if saved == "right" or saved == "left" or saved == "bottom" then return saved end
    return self.screen_w > self.screen_h and "right" or "bottom"
end

-- The side of the book the view goes on side by side: the one last chosen there.
function Split:splitLR()
    return self:getSetting(Split.LR) == "left" and "left" or "right"
end

-- The band between the book and its notes (with the book's share `frac`, the
-- current one by default): light, a line down its middle and a grip at its
-- centre; `dragging` draws it dark, where the line would go.
function Split:paintDivider(bb, x, y, frac, dragging)
    local _book, _panel, band = self:splitRects(nil, frac)
    local bx, by = x + band.x, y + band.y
    bb:paintRect(bx, by, band.w, band.h, dragging and Blitbuffer.Color8(0x44) or Blitbuffer.Color8(0xEE))
    local t = math.max(1, Screen:scaleBySize(1))
    local gl, gw = Screen:scaleBySize(44), Screen:scaleBySize(5)
    local ink = dragging and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    if band.w > band.h then
        bb:paintRect(bx, by + math.floor(band.h / 2), band.w, t, dragging and ink or Blitbuffer.Color8(0x99))
        bb:paintRoundedRect(bx + math.floor((band.w - gl) / 2), by + math.floor((band.h - gw) / 2), gl, gw, ink,
            math.floor(gw / 2))
    else
        bb:paintRect(bx + math.floor(band.w / 2), by, t, band.h, dragging and ink or Blitbuffer.Color8(0x99))
        bb:paintRoundedRect(bx + math.floor((band.w - gw) / 2), by + math.floor((band.h - gl) / 2), gw, gl, ink,
            math.floor(gw / 2))
    end
end

-- The band between them, a little wider to the touch.
function Split:dividerHit(pos)
    if not (self.split and pos) then return false end
    local _book, _panel, band = self:splitRects()
    local slack = Screen:scaleBySize(6)
    if self.split == "bottom" then return pos.y >= band.y - slack and pos.y < band.y + band.h + slack end
    return pos.x >= band.x - slack and pos.x < band.x + band.w + slack
end

-- The book's share for a drag that reached `pos`.
function Split:fracAt(pos)
    local D = self:dividerSize()
    local total, at
    if self.split == "bottom" then total, at = self.screen_h - D, pos.y - D / 2
    else total, at = self.screen_w - D, pos.x - D / 2 end
    local f = at / total
    if self.split == "left" then f = 1 - f end   -- (the book is on the line's right)
    return math.max(FRAC_MIN, math.min(FRAC_MAX, f))
end

-- Where the line would be with the book's share `frac`, while it is dragged.
function Split:showDividerAt(frac)
    local old = self._divider_frac
    self._divider_frac = frac
    local W, H = self.screen_w, self.screen_h
    local function rectFor(f)
        if not f then return nil end
        local _b, _p, band = self:splitRects(nil, f)
        return band
    end
    local a, b = rectFor(old), rectFor(frac)
    local r = a or b
    if a and b then
        local x0, y0 = math.min(a.x, b.x), math.min(a.y, b.y)
        r = { x = x0, y = y0, w = math.max(a.x + a.w, b.x + b.w) - x0, h = math.max(a.y + a.h, b.y + b.h) - y0 }
    end
    if not r then return end
    local Geom = require("ui/geometry")
    UIManager:setDirty("all", function()
        return "fast", Geom:new{ x = math.max(0, r.x - 2), y = math.max(0, r.y - 2),
            w = math.min(W, r.w + 4), h = math.min(H, r.h + 4) }
    end)
end

-- A touch on the band: a hold takes the line, a drag moves it, the lift lays
-- the book and its notes out at the new share. Returns whether it was the band's.
function Split:dividerGesture(ev)
    local g = ev.ges
    if g == "touch" then
        self._divider_touch = self:dividerHit(ev.pos) or nil
        return self._divider_touch ~= nil
    end
    -- (a hold with no touch before it: whose it is from where it is)
    if g == "hold" and self._divider_touch == nil and self:dividerHit(ev.pos) then self._divider_touch = true end
    if not self._divider_touch then return false end
    if g == "hold" then
        self._divider_drag = true
        self:showDividerAt(self:fracAt(ev.pos))
    elseif (g == "hold_pan" or g == "pan") and self._divider_drag then
        local now = self:nowMs()
        if not self._divider_at or now - self._divider_at > 120 then
            self._divider_at = now
            self:showDividerAt(self:fracAt(ev.pos))
        end
    elseif g == "hold_release" or g == "pan_release" or g == "tap" or g == "swipe" then
        local frac = self._divider_drag and self:fracAt(ev.pos or {}) or nil
        self._divider_touch, self._divider_drag, self._divider_at, self._divider_frac = nil, nil, nil, nil
        if frac and ev.pos then
            self:setSetting(Split.FRAC .. "_" .. self.split, frac)
            self:setSplit(self.split, true)
        else
            self._paint_all = true
            UIManager:setDirty("all", "ui")
        end
    end
    return true
end

-- The gestures that end a contact: the next one decides afresh whose it is.
local ENDS = { tap = true, double_tap = true, hold_release = true, pan_release = true, swipe = true,
    two_finger_tap = true, two_finger_swipe = true, two_finger_pan_release = true, two_finger_hold_release = true,
    multiswipe = true, spread = true, pinch = true, rotate = true }

-- A touch that starts on the book's part is the book's, to its end: it goes to
-- the reader (turning pages, its menus, selecting text); one on the line between
-- them resizes them. Returns whether the gesture was one of these.
function Split:splitGesture(ev)
    if not (self.split and ev and ev.pos and self.book and self.book.ui) then return false end
    if self:dividerGesture(ev) then return true end
    -- whose the contact is: decided where it starts (its touch, or the gesture
    -- itself when no touch came first), never left over from the one before,
    -- which would send a tap on this view's toolbar to the book
    if ev.ges == "touch" or self._book_touch == nil then
        local p, r = ev.pos, self._panel
        self._book_touch = not (r and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h)
    end
    local to_book = self._book_touch
    -- the writing hand resting on the book: with the pen down, hovering or just
    -- lifted (or a palm seen), a finger contact on the book is kept from it for
    -- its whole length, as on the view; the pen working the book still reaches
    -- it (see fingerRejected)
    if to_book and (ev.ges == "touch" or self._book_palm == nil) then
        self._book_palm = self:fingerRejected(ev.pos)
    end
    local palm = to_book and (self._book_palm or self:fingerRejected(ev.pos))
    if ENDS[ev.ges] then self._book_touch, self._book_palm = nil, nil end
    if palm then return true end
    if not to_book then return false end
    local Event = require("ui/event")
    -- (with the view on the left the book is drawn moved: its touches moved back)
    local dx = self.book.readerX and self.book:readerX() or 0
    if dx ~= 0 then ev = require("ink/reader/shift").gesture(ev, dx) end
    self.book.ui:handleEvent(Event:new("Gesture", ev))
    return true
end

-- The Layout rows of a split sheet: Stacked or Side by side, and side by side,
-- which side the view is on (`side_label`). `relay(fn)` wraps a change so the
-- view is laid out again; returns the rows (one or two), to be spaced by the sheet.
function Split:splitLayoutRows(content_w, relay, side_label)
    local _ = require("ink/l10n")
    local stacked = self.split == "bottom"
    local rows = { self:labelledRow(_("Layout"),
        { { "bottom", _("Stacked") }, { "side", _("Side by side") } }, stacked and "bottom" or "side", content_w,
        relay(function(v)
            if v == "side" then v = self:splitLR() end
            self:setSetting(Split.SIDE, v); self.split = v
        end)) }
    if not stacked then
        -- (the left for the left-handed: the arm then lies over the view, not
        -- over the book)
        rows[#rows + 1] = self:labelledRow(side_label,
            { { "left", _("Left") }, { "right", _("Right") } }, self.split, content_w,
            relay(function(v)
                self:setSetting(Split.LR, v); self:setSetting(Split.SIDE, v); self.split = v
            end))
    end
    return rows
end

-- Add these to a view class.
function Split.into(Class)
    for k, f in pairs(Split) do
        if type(f) == "function" and k ~= "into" then Class[k] = f end
    end
end

return Split
