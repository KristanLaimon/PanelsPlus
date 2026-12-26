--[[
The reader drawn to the right of its notes.

Beside the book with the notes on its left (asked for by left-handed writers,
whose arm otherwise lies over the book), the reader is laid out in the right
part of the screen. KOReader's reader always works from the screen's top left:
its touches, the refresh regions it asks for and the footer it repaints on its
own are in its own coordinates. This moves it without it knowing:

- its window in UIManager's stack is drawn `dx` to the right (ReaderView and
  everything it paints honour the x it is given);
- the footer it repaints by itself (widgetRepaint at 0, 0) moves the same;
- a refresh region it asks for is refreshed both where given and moved, each
  cut to the book's part: some of its regions come from where a widget was
  last painted (already moved), others from page positions (not moved), and
  refreshing a little more is harmless where refreshing the wrong place is not;
- touches are moved back before they reach it (Shift.gesture, used by
  NotesView).

Only one reader is moved at a time. The hooks stay on UIManager while it is;
if another plugin wrapped the same functions after ours, ours stays in its
chain and only stops doing anything.
]]

local UIManager = require("ui/uimanager")

local Shift = {}

local active          -- { ui, dx, area }: the reader moved, by how much, its part of the screen
local orig_set_dirty, orig_widget_repaint
local hooked = false

local function new_rect(x, y, w, h)
    local ok, Geom = pcall(require, "ui/geometry")
    if ok and Geom and Geom.new then return Geom:new{ x = x, y = y, w = w, h = h } end
    return { x = x, y = y, w = w, h = h }
end

-- `r` cut to `a`, or nil when they do not meet.
local function cut(r, a)
    local x0, y0 = math.max(r.x, a.x), math.max(r.y, a.y)
    local x1, y1 = math.min(r.x + r.w, a.x + a.w), math.min(r.y + r.h, a.y + a.h)
    if x1 <= x0 or y1 <= y0 then return nil end
    return x0, y0, x1, y1
end

-- The region to refresh for a region `r` the reader asked for, moved `dx` to
-- the right into `area` (see above). Anything that is not a rectangle is left
-- as it is.
function Shift.region(r, dx, area)
    if type(r) ~= "table" or type(r.x) ~= "number" or type(r.w) ~= "number" then return r end
    local ax0, ay0, ax1, ay1 = cut(r, area)
    local bx0, by0, bx1, by1 = cut({ x = r.x + dx, y = r.y, w = r.w, h = r.h }, area)
    if ax0 and bx0 then
        ax0, ay0 = math.min(ax0, bx0), math.min(ay0, by0)
        ax1, ay1 = math.max(ax1, bx1), math.max(ay1, by1)
    elseif bx0 then
        ax0, ay0, ax1, ay1 = bx0, by0, bx1, by1
    elseif not ax0 then
        -- (nowhere on the book: where it would be, moved; never nil, which
        -- would refresh the whole screen)
        return new_rect(r.x + dx, r.y, r.w, r.h)
    end
    return new_rect(ax0, ay0, ax1 - ax0, ay1 - ay0)
end

-- A gesture for the moved reader: a copy with its positions moved back `dx`
-- (its `relative` is a distance and stays).
function Shift.gesture(ev, dx)
    if not dx or dx == 0 then return ev end
    local out = {}
    for k, v in pairs(ev) do
        if type(k) == "string" and k:sub(-3) == "pos" and type(v) == "table"
            and type(v.x) == "number" and type(v.y) == "number" then
            local p = new_rect(v.x - dx, v.y, v.w or 0, v.h or 0)
            out[k] = p
        else
            out[k] = v
        end
    end
    return setmetatable(out, getmetatable(ev))
end

local function set_dirty(um, widget, refreshtype, refreshregion, refreshdither)
    local s = active
    if s and widget ~= nil and widget == s.ui then
        if type(refreshtype) == "function" then
            local f = refreshtype
            refreshtype = function()
                local t, r, d = f()
                return t, Shift.region(r, s.dx, s.area), d
            end
        elseif refreshregion ~= nil then
            refreshregion = Shift.region(refreshregion, s.dx, s.area)
        end
    end
    return orig_set_dirty(um, widget, refreshtype, refreshregion, refreshdither)
end

local function widget_repaint(um, widget, x, y)
    local s = active
    if s and widget ~= nil and s.ui.view and widget == s.ui.view.footer then
        x = (x or 0) + s.dx
    end
    return orig_widget_repaint(um, widget, x, y)
end

local function window_of(ui)
    for _i, w in ipairs(UIManager._window_stack or {}) do
        if w.widget == ui then return w end
    end
end

-- Draw the reader `ui` `dx` px to the right, in `area` (its part of the screen,
-- a rectangle); dx 0 (or nil) puts it back at the top left. Returns whether the
-- reader's window was found (it is moved when it shows otherwise).
function Shift.set(ui, dx, area)
    dx = dx or 0
    if dx == 0 then
        if active then
            local w = window_of(active.ui)
            if w then w.x = 0 end
        end
        active = nil
        Shift.unhook()
        return true
    end
    active = { ui = ui, dx = dx, area = area }
    if not hooked then
        orig_set_dirty, orig_widget_repaint = UIManager.setDirty, UIManager.widgetRepaint
        UIManager.setDirty, UIManager.widgetRepaint = set_dirty, widget_repaint
        hooked = true
    end
    local w = window_of(ui)
    if w then w.x = dx end
    return w ~= nil
end

-- Take the hooks off again, where nothing wrapped them since.
function Shift.unhook()
    if not hooked then return end
    if UIManager.setDirty == set_dirty and UIManager.widgetRepaint == widget_repaint then
        UIManager.setDirty, UIManager.widgetRepaint = orig_set_dirty, orig_widget_repaint
        hooked = false
    end
end

-- The reader moved and by how much (tests).
function Shift.active() return active end

return Shift
