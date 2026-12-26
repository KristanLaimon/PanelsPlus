--[[
Light and dark: Ink Away's own controls (the toolbars, the sheets, the bars, the
floating buttons, the library) can be shown dark. The page and the canvas never
are, nor anything in a colour the reader chose (the theme colour, swatches, pen
samples, paper previews, thumbnails).

Dark is drawn as KOReader draws its night mode: everything is painted as in
light, then the control's area is inverted, and the parts that keep their
colours (marked with Theme.keep) are inverted back, so they come out exactly as
painted. An accent that is not a colour (black, the default) is inverted with the
rest and becomes white: the active tool, Done and the switches stay as easy to
read on a dark control as black ones are on a light one.

The mode is Light, Dark or System; System, the default, follows KOReader's night mode. When
KOReader's night mode is on it already inverts the whole screen, so the controls
are inverted here only when that would not give the look chosen.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")

local Theme = {}

Theme.SETTING = "inkaway_ui_mode"
Theme.MODES = { "light", "dark", "system" }

local function setting(k)
    local G = rawget(_G, "G_reader_settings")
    return G and G.readSetting and G:readSetting(k)
end

-- "light", "dark" or "system" (the default: the controls go dark with KOReader's
-- night mode, as the rest of KOReader does).
function Theme.mode()
    local m = setting(Theme.SETTING)
    if m == "light" or m == "dark" then return m end
    return "system"
end

-- Is KOReader's night mode on (the whole screen inverted)?
function Theme.nightMode()
    local s = Device.screen
    if s and s.night_mode ~= nil then return s.night_mode == true end
    local G = rawget(_G, "G_reader_settings")
    return G ~= nil and G.isTrue ~= nil and G:isTrue("night_mode") or false
end

-- Should the controls look dark?
function Theme.dark()
    local m = Theme.mode()
    if m == "system" then return Theme.nightMode() end
    return m == "dark"
end

-- Do previews of the page (a pen's sample, a sticker's picture) show it as
-- KOReader's night mode shows the page (#89): dark, with the colours turned as
-- the ink on it is (see Paint.nightInk)? By day, and with Keep colours in night
-- mode off, they show the page as it is, kept light in dark.
function Theme.nightPreview()
    return Theme.nightMode() and setting("inkaway_night_colours") ~= false
end

-- Must the controls be inverted here to look as chosen? (KOReader's night mode
-- inverts them already.)
function Theme.invert()
    return Theme.dark() ~= Theme.nightMode()
end

-- Mark a widget whose colours are kept in dark and in KOReader's night mode (see
-- Theme.restore); `r` is its corner radius, so the panel shows round its corners
-- as everywhere else. KOReader turns a picture for night mode by inverting its
-- whole rectangle, which left square corners round a rounded button and a
-- transparent picture: the pictures in a kept part leave that to Theme.restore,
-- which turns the part inside its rounded shape.
function Theme.keep(w, r)
    if not w then return w end
    w._ia_keep, w._ia_keep_r = true, r or 0
    local seen = {}
    local function own(t)
        if type(t) ~= "table" or seen[t] then return end
        seen[t] = true
        if t.original_in_nightmode ~= nil and (t.image ~= nil or t.file ~= nil) then t.original_in_nightmode = false end
        for k, c in pairs(t) do
            if type(c) == "table" and k ~= "parent" and k ~= "show_parent" and k ~= "dimen" then own(c) end
        end
    end
    own(w)
    return w
end

-- Must the kept parts be inverted, after the control's own inversion (if any), to
-- show as painted? KOReader's night mode inverts them with the screen, and the
-- control's inversion here does too; they come out right when the look is dark
-- (in day mode Ink Away inverts the control, in night mode KOReader does).
function Theme.keepInverted()
    return Theme.dark()
end

-- How far apart two pixels' colours are (0 to 765).
local function pixelDistance(a, b)
    a, b = a:getColorRGB32(), b:getColorRGB32()
    return math.abs(a.r - b.r) + math.abs(a.g - b.g) + math.abs(a.b - b.b)
end

-- Where the painted shape starts in a corner row: looking at the few pixels
-- round `g` (the edge of a true quarter circle) from the outside in, the first
-- one about as far from the row's background (the pixel just outside the
-- rect) as the shape's solid edge is; `g` itself when nothing there stands
-- out. KOReader
-- draws its rounded corners with its own circle, which lands a pixel off a true
-- one here and there: inverting by the true circle left single background
-- pixels inverted (white dots round a kept button in dark) or edge pixels of
-- the shape not (a light rim round a dark panel's corners). A smoothed edge's
-- pixels before it are blended into the inverted edge instead (inverting one
-- would invert its share of the background too: grey dots round the corner).
local SNAP = 6        -- how far inside the true circle the painted edge may start
local SNAP_OUT = 5    -- and how far outside it, where a shallow arc smooths over a few pixels
local function snapEdge(bb, row, x_at, g, half)
    -- the background: the pixel just outside the rect, or, at the screen's
    -- edge, the row's outermost one where the circle leaves it out
    local first, bg = 0
    local out = x_at(-1)
    if out >= 0 and out < bb:getWidth() then
        bg = bb:getPixel(out, row)
    elseif g >= 1 then
        bg, first = bb:getPixel(x_at(0), row), 1
    else
        return g
    end
    local lo, hi = math.max(first, g - SNAP_OUT), math.min(half - 1, g + SNAP)
    local d, most = {}, 0
    for i = lo, hi do
        d[i] = pixelDistance(bb:getPixel(x_at(i), row), bg)
        if d[i] > most then most = d[i] end
    end
    if most < 24 then return g end
    -- the inversion starts at the shape's first solid pixel; the pixels before
    -- it that stand out at all were its edge smoothed into the background
    local start = g
    for i = lo, hi do
        if 10 * d[i] >= 9 * most then start = i; break end
    end
    -- smoothed into what the inverted edge will be instead
    if start > lo then
        local edge
        for i = start, hi do if d[i] == most then edge = bb:getPixel(x_at(i), row):getColorRGB32(); break end end
        local b = bg:getColorRGB32()
        for i = lo, start - 1 do
            if d[i] > 0 and edge then
                local a = d[i] / most
                local function mix(c0, c1) return math.floor(c0 + a * ((255 - c1) - c0) + 0.5) end
                local x = x_at(i)
                local blend = Blitbuffer.ColorRGB32(mix(b.r, edge.r), mix(b.g, edge.g), mix(b.b, edge.b), 0xFF)
                -- (not inverted with the rest: the rect's inversion starts after it)
                bb:setPixel(x, row, blend)
            end
        end
    end
    return start
end

-- Invert the rect, leaving out what lies outside its rounded corners of radius
-- r (the page around a rounded panel or button stays as it is). The corners
-- follow the edge that was painted (see snapEdge), unless `exact`.
function Theme.invertRounded(bb, x, y, w, h, r, exact)
    x, y, w, h = math.floor(x), math.floor(y), math.floor(w), math.floor(h)
    if w <= 0 or h <= 0 then return end
    r = math.floor(math.min(r or 0, w / 2, h / 2))
    if r <= 0 then bb:invertRect(x, y, w, h); return end
    local snap = not exact and r >= 2 and x >= 0 and y >= 0
        and x + w <= bb:getWidth() and y + h <= bb:getHeight()
    local function row(yy, g)
        local a, b = g, g
        if snap then
            local half = math.floor(w / 2)
            a = snapEdge(bb, yy, function(i) return x + i end, g, half)
            b = snapEdge(bb, yy, function(i) return x + w - 1 - i end, g, half)
        end
        local span = w - a - b
        if span > 0 then bb:invertRect(x + a, yy, span, 1) end
    end
    for j = 0, r - 1 do
        -- the row's half-width inside the corner's quarter circle
        local dy = r - j - 0.5
        local inset = math.ceil(r - math.sqrt(math.max(0, r * r - dy * dy)) - 0.5)
        if inset < 0 then inset = 0 end
        row(y + j, inset)
        row(y + h - 1 - j, inset)
    end
    bb:invertRect(x, y + r, w, h - 2 * r)
end

-- KOReader's text buttons flash on a tap by painting themselves alone in their
-- light colours, which would leave a light button on a dark panel; on a dark
-- panel the button flashes by inverting what is shown instead (as KOReader's
-- icon buttons do), and back. A kept button flashes as it always has.
local function flip(b)
    local f = b[1]
    local d = f and f.dimen
    if not (d and d.w) then return end
    local Size = require("ui/size")
    Theme.invertRounded(Device.screen.bb, d.x, d.y, d.w, d.h, f.radius or Size.radius.button, true)
    require("ui/uimanager"):setDirty(nil, "fast", d)
end
local function darkFlash(b)
    if rawget(b, "_ia_flash") then return end
    b._ia_flash = true
    local orig_do, orig_undo = b._doFeedbackHighlight, b._undoFeedbackHighlight
    b._doFeedbackHighlight = function(self)
        self._ia_flipped = Theme.invert()
        if self._ia_flipped then flip(self) else orig_do(self) end
    end
    b._undoFeedbackHighlight = function(self, ...)
        if self._ia_flipped then self._ia_flipped = nil; flip(self) else orig_undo(self, ...) end
    end
end

-- Invert back every kept widget under `root` that was painted inside the rect
-- (x, y, w, h), so it shows as painted. The buttons on the way learn to flash on
-- a dark panel (see darkFlash).
function Theme.restore(bb, root, x, y, w, h)
    local seen = {}
    -- (x0, y0)-(x1, y1): what is shown of the widget's part of the screen (a
    -- scrolled list shows only its window)
    local function walk(t, x0, y0, x1, y1)
        if type(t) ~= "table" or seen[t] then return end
        seen[t] = true
        if t._ia_keep and t.dimen and t.dimen.w and t.dimen.w > 0 then
            local d = t.dimen
            local ax, ay = math.max(x0, d.x), math.max(y0, d.y)
            local bx, by = math.min(x1, d.x + d.w), math.min(y1, d.y + d.h)
            if bx > ax and by > ay then
                -- whole and rounded, or the part shown
                if ax == d.x and ay == d.y and bx == d.x + d.w and by == d.y + d.h then
                    Theme.invertRounded(bb, d.x, d.y, d.w, d.h, t._ia_keep_r or 0)
                else
                    bb:invertRect(ax, ay, bx - ax, by - ay)
                end
            end
            return
        end
        if t._doFeedbackHighlight and t._undoFeedbackHighlight then darkFlash(t) end
        if t._is_scrollable and t.dimen and t.dimen.x then
            local d = t.dimen
            local sx = d.x + (t._crop_dx or 0)
            x0, y0 = math.max(x0, sx), math.max(y0, d.y)
            x1 = math.min(x1, sx + (t._crop_w or d.w))
            y1 = math.min(y1, d.y + (t._crop_h_limited or t._crop_h or d.h))
        end
        for k, c in pairs(t) do
            if type(c) == "table" and k ~= "show_parent" and k ~= "parent" and k ~= "dimen"
                    and k ~= "build" and not (type(k) == "string" and k:sub(1, 1) == "_") then
                walk(c, x0, y0, x1, y1)
            end
        end
    end
    walk(root, x, y, x + w, y + h)
end

-- Dark for a control painted at (x, y, w, h) with corner radius r: invert it
-- when the screen does not already, and give back the kept parts of `root` (see
-- Theme.keepInverted). Returns whether the control was inverted here.
function Theme.apply(bb, root, x, y, w, h, r)
    local inv = Theme.invert()
    if inv then Theme.invertRounded(bb, x, y, w, h, r) end
    if root and Theme.keepInverted() then Theme.restore(bb, root, x, y, w, h) end
    return inv
end

return Theme
