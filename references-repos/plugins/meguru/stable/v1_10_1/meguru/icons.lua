-- The bottom menu's tab icons are meguru.* names, resolved by the wrap below.
-- Keep fill/stroke on each path; root-level attrs may render blank on device.
local FS = require("meguru/fs")
local Paths = require("meguru/paths")

local Icons = {}

-- The stock icon each tab wears when its own SVG is not shipped.
local FALLBACK = {
    reading  = "appbar.pageview",
    page     = "appbar.crop",
    rotation = "appbar.rotation",
    tone     = "appbar.contrast",
    info     = "info",
}

-- Page fraction for the info button's ring; nil keeps the plain info glyph.
local progress = nil

-- Same page/total ratio as the Info popup's bar; invalid input clears it.
function Icons.setProgress(page, total)
    page, total = tonumber(page), tonumber(total)
    if page and total and total > 0 then
        progress = math.max(0, math.min(1, page / total))
    else
        progress = nil
    end
end

-- Pixel coverage from a signed distance in pixels (negative is inside).
local function coverage(sd)
    local c = 0.5 - sd
    if c <= 0 then
        return 0
    elseif c >= 1 then
        return 1
    end
    return c
end

local function segmentDistance(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    if len2 <= 0 then
        return math.sqrt((px - ax) ^ 2 + (py - ay) ^ 2)
    end
    local t = ((px - ax) * dx + (py - ay) * dy) / len2
    if t < 0 then
        t = 0
    elseif t > 1 then
        t = 1
    end
    local qx, qy = ax + t * dx, ay + t * dy
    return math.sqrt((px - qx) ^ 2 + (py - qy) ^ 2)
end

-- Rendered from pixels: the menu bar takes only an icon name, not a widget.
function Icons.ring(percent, width, height)
    if type(percent) ~= "number" or percent ~= percent
        or type(width) ~= "number" or type(height) ~= "number"
        or width < 1 or height < 1 then
        return nil
    end
    percent = math.max(0, math.min(1, percent))

    local Blitbuffer = require("ffi/blitbuffer")
    local Screen = require("device").screen
    local bb = Blitbuffer.new(width, height, Screen.bb:getType())
    bb:fill(Blitbuffer.COLOR_WHITE)

    -- Every coordinate below is in 24-unit icon space, like the SVG artwork.
    local unit = math.min(width, height) / 24
    local cx, cy = width / 2, height / 2
    local radius = 10 * unit
    local track_half = 0.5 * unit
    local arc_half = track_half
    local track_gray = 0xB0
    local sweep = percent * 2 * math.pi
    local full = sweep >= 2 * math.pi - 1e-6
    local start_x, start_y = cx, cy - radius
    local end_x = cx + radius * math.cos(-math.pi / 2 + sweep)
    local end_y = cy + radius * math.sin(-math.pi / 2 + sweep)
    local stem_top_y = cy
    local stem_bottom_y = cy + 4 * unit
    local stem_half = 0.5 * unit
    local dot_y = cy - 4 * unit
    local dot_half = 0.5 * unit

    for y = 0, height - 1 do
        local py = y + 0.5
        for x = 0, width - 1 do
            local px = x + 0.5
            local dx, dy = px - cx, py - cy
            local dist = math.sqrt(dx * dx + dy * dy)
            local value = 255

            -- Grey track, then the black arc over where it has been read.
            local track = coverage(math.abs(dist - radius) - track_half)
            if track > 0 then
                value = value * (1 - track) + track_gray * track
            end

            if sweep > 0 then
                local arc_sd
                if dist > radius - arc_half - 1
                    and dist < radius + arc_half + 1 then
                    local angle = (math.atan2(dy, dx) + math.pi / 2)
                        % (2 * math.pi)
                    if full or angle <= sweep then
                        arc_sd = math.abs(dist - radius) - arc_half
                    else
                        local d1 = math.sqrt((px - start_x) ^ 2
                            + (py - start_y) ^ 2)
                        local d2 = math.sqrt((px - end_x) ^ 2
                            + (py - end_y) ^ 2)
                        arc_sd = math.min(d1, d2) - arc_half
                    end
                end
                if arc_sd then
                    local arc = coverage(arc_sd)
                    if arc > 0 then
                        value = value * (1 - arc)
                    end
                end
            end

            local stem_sd = segmentDistance(px, py, cx, stem_top_y,
                cx, stem_bottom_y) - stem_half
            local stem = coverage(stem_sd)
            if stem > 0 then
                value = value * (1 - stem)
            end

            local dot_sd = math.sqrt(dx * dx + (py - dot_y) ^ 2) - dot_half
            local dot = coverage(dot_sd)
            if dot > 0 then
                value = value * (1 - dot)
            end

            if value < 254.5 then
                bb:setPixel(x, y, Blitbuffer.Color8(math.floor(value + 0.5)))
            end
        end
    end
    return bb
end

-- nil is ordinary: pluginDir may not be handed over yet, and art is optional.
function Icons.file(kind)
    if type(kind) ~= "string" then
        return nil
    end
    local path = Paths.asset("icons/" .. kind .. ".svg")
    if path and FS.exists(path) then
        return path
    end
    return nil
end

-- Same call site either way; the name is what the wrap below keys on.
function Icons.tab(kind)
    if Icons.file(kind) then
        return "meguru." .. kind
    end
    return FALLBACK[kind] or "appbar.pageview"
end

local installed = false

-- Wrap the class: IconWidget is built per tab from a name, none to hang on.
-- main.lua installs this before any book can be opened.
function Icons.install()
    if installed then
        return
    end
    local ok, IconWidget = pcall(require, "ui/widget/iconwidget")
    if not ok or type(IconWidget) ~= "table" or type(IconWidget.init) ~= "function" then
        return
    end
    installed = true
    local orig_init = IconWidget.init
    IconWidget.init = function(self)
        local kind = type(self.icon) == "string"
            and self.icon:match("^meguru%.(%a+)$")
        if kind then
            local ring = kind == "info" and progress ~= nil
                and Icons.ring(progress, self.width, self.height)
            if ring then
                self.image = ring
                -- Dialog clears its children and repaints from this image.
                self.image_disposable = false
                return
            end
            local path = Icons.file(kind)
            if path then
                -- IconWidget uses self.file before its own name lookup.
                self.file = path
                return
            end
            -- Artwork gone after the tab was named: use the stock name.
            self.icon = FALLBACK[kind] or "appbar.pageview"
        end
        return orig_init(self)
    end
end

return Icons
