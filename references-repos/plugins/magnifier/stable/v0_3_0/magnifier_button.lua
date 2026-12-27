-- Round on/off button floating above the reader's bottom menu.

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local Zoom = require("magnifier_zoom")

local Screen = Device.screen

local SIZE = Screen:scaleBySize(56)
local BORDER = math.max(1, Screen:scaleBySize(2))
local MARGIN = Screen:scaleBySize(8)
local GAP = Screen:scaleBySize(8)
local ICON = math.floor(SIZE * 0.5)
local CHIP = math.floor(SIZE * 0.72)
local CHIP_R = math.floor(CHIP / 2)
local ORBIT = math.floor(SIZE * 1.12)
local CHIP_GAP = math.max(2, Screen:scaleBySize(6))

local function clamp01(v)
    return v < 0 and 0 or (v > 1 and 1 or v)
end

-- paintRoundedRect has no edge smoothing, so the disc is blitted from here.
local function renderDisc(size, fill, ring, ring_w)
    local bb = Blitbuffer.new(size, size, Blitbuffer.TYPE_BB8A)
    local c = size / 2
    for py = 0, size - 1 do
        for px = 0, size - 1 do
            local dx, dy = px + 0.5 - c, py + 0.5 - c
            local d = math.sqrt(dx * dx + dy * dy)
            local cover = clamp01(c - d + 0.5)
            if cover > 0 then
                local ring_mix = clamp01(d - (c - ring_w) + 0.5)
                local value = fill * (1 - ring_mix) + ring * ring_mix
                bb:setPixel(px, py, Blitbuffer.Color8A(
                    math.floor(value + 0.5), math.floor(cover * 255 + 0.5)))
            end
        end
    end
    return bb
end

local MagnifierButton = InputContainer:extend{
    name = "MagnifierButton",
}

function MagnifierButton:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = SIZE, h = SIZE }
    self.zoom_open = false
    self.zooms = self.zooms or Zoom.list()
    self.zoom = tonumber(self.zoom) or Zoom.DEFAULT
    self.hover = nil
    self.ges_events.TapToggle = {
        GestureRange:new{
            ges = "tap",
            range = self.dimen,
        },
    }
    self.ges_events.HoldZoom = {
        GestureRange:new{
            ges = "hold",
            range = self.dimen,
        },
    }
    -- Sliding between chips leaves the circle, so these match any position.
    self.ges_events.HoldPanZoom = {
        GestureRange:new{ ges = "hold_pan" },
    }
    self.ges_events.HoldEnd = {
        GestureRange:new{ ges = "hold_release" },
    }
    self.icon = ImageWidget:new{
        file = self.assets_dir .. "/search-sparkles.svg",
        width = ICON,
        height = ICON,
        alpha = true,
        is_icon = true,
    }
    self.face = Font:getFace("cfont", 16)
    self.labels = {}
    self.labels_on = {}
    for i = 1, #self.zooms do
        self:buildLabel(i)
    end
    self.disc_on = renderDisc(SIZE, 0x00, 0xFF, BORDER)
    self.disc_off = renderDisc(SIZE, 0xFF, 0x00, BORDER)
end

function MagnifierButton:buildLabel(i)
    if self.labels[i] then
        self.labels[i]:free()
        self.labels_on[i]:free()
    end
    local text = string.format("%g×", self.zooms[i])
    self.labels[i] = TextWidget:new{ text = text, face = self.face }
    self.labels_on[i] = TextWidget:new{
        text = text,
        face = self.face,
        fgcolor = Blitbuffer.COLOR_WHITE,
    }
end

-- The slots changed (edited elsewhere): rebuild only the labels that differ.
function MagnifierButton:setZooms(zooms)
    for i = 1, #self.zooms do
        if zooms[i] and self.zooms[i] ~= zooms[i] then
            self.zooms[i] = zooms[i]
            self:buildLabel(i)
        end
    end
end

-- The zoom chips are rendered on first use: most menu openings never need them.
function MagnifierButton:ensureChips()
    if self.chip_sel then
        return
    end
    self.chip_sel = renderDisc(CHIP, 0x00, 0x00, BORDER)
    self.chip_norm = renderDisc(CHIP, 0xFF, 0x00, BORDER)
    self.chip_hover = renderDisc(CHIP, 0xCC, 0x00, BORDER)
end

function MagnifierButton:free(full)
    for i = 1, #self.labels do
        self.labels[i]:free()
        self.labels_on[i]:free()
    end
    self.icon:free()
    self.disc_on:free()
    self.disc_off:free()
    if self.chip_sel then
        self.chip_sel:free()
        self.chip_norm:free()
        self.chip_hover:free()
        self.chip_sel, self.chip_norm, self.chip_hover = nil, nil, nil
    end
    InputContainer.free(self, full)
end

function MagnifierButton:setOn(on)
    self.on = on == true
end

function MagnifierButton:setZoom(value)
    self.zoom = tonumber(value) or self.zoom
end

-- An arc above the button when there is room, otherwise a row to its left.
function MagnifierButton:chipCenters()
    local cx = self.dimen.x + math.floor(self.dimen.w / 2)
    local cy = self.dimen.y + math.floor(self.dimen.h / 2)
    local centers = {}
    local max_dy = cy - MARGIN - CHIP_R
    if max_dy >= ORBIT then
        local angles = { 180, 135, 90 }
        for i = 1, #self.zooms do
            local angle = math.rad(angles[i])
            centers[i] = {
                x = cx + math.floor(ORBIT * math.cos(angle) + 0.5),
                y = cy - math.floor(ORBIT * math.sin(angle) + 0.5),
            }
            if centers[i].x - CHIP_R < MARGIN then
                centers[i].x = MARGIN + CHIP_R
            end
        end
    else
        local step = CHIP + CHIP_GAP
        local right = self.dimen.x - CHIP_GAP - CHIP_R
        for i = 1, #self.zooms do
            centers[i] = {
                x = right - (#self.zooms - i) * step,
                y = cy,
            }
        end
        local shift = MARGIN - (centers[1].x - CHIP_R)
        if shift > 0 then
            for i = 1, #self.zooms do
                centers[i].x = centers[i].x + shift
            end
        end
    end
    return centers
end

function MagnifierButton:region()
    local region = Geom:new{
        x = self.dimen.x,
        y = self.dimen.y,
        w = self.dimen.w,
        h = self.dimen.h,
    }
    if self.zoom_open then
        local centers = self:chipCenters()
        for i = 1, #centers do
            local c = centers[i]
            region = region:combine(Geom:new{
                x = c.x - CHIP_R,
                y = c.y - CHIP_R,
                w = CHIP,
                h = CHIP,
            })
        end
    end
    return region
end

function MagnifierButton:chipAt(pos)
    if not (self.zoom_open and pos) then
        return nil
    end
    local centers = self:chipCenters()
    for i = 1, #centers do
        local c = centers[i]
        local dx = pos.x - c.x
        local dy = pos.y - c.y
        if dx * dx + dy * dy <= CHIP_R * CHIP_R then
            return i
        end
    end
end

function MagnifierButton:zoomAt(pos)
    local index = self:chipAt(pos)
    return index and self.zooms[index] or nil
end

function MagnifierButton:requestRepaint(old_region)
    if self.on_repaint then
        self.on_repaint(old_region:combine(self:region()))
    end
end

function MagnifierButton:setHover(value)
    if self.hover == value then
        return
    end
    self.hover = value
    if self.on_repaint then
        self.on_repaint(self:region())
    end
end

function MagnifierButton:selectZoom(value)
    self.zoom = value
    self.hover = nil
    if self.on_zoom then
        self.on_zoom(value)
    end
    if self.on_repaint then
        self.on_repaint(self:region())
    end
end

function MagnifierButton:closeZoomMenu()
    local old_region = self:region()
    self.zoom_open = false
    self.hover = nil
    self:requestRepaint(old_region)
end

function MagnifierButton:onTapToggle()
    if self.zoom_open then
        self:closeZoomMenu()
        return true
    end
    if self.on_toggle then
        self.on_toggle()
    end
    return true
end

function MagnifierButton:onHoldZoom()
    local old_region = self:region()
    self.hold_active = true
    self.zoom_open = not self.zoom_open
    self.hover = nil
    self:requestRepaint(old_region)
    return true
end

function MagnifierButton:onHoldPanZoom(arg, ev)
    -- Only a hold that began on the button slides between chips.
    if not (self.hold_active and self.zoom_open) then
        return false
    end
    self:setHover(self:zoomAt(ev.pos))
    return true
end

function MagnifierButton:onHoldEnd(arg, ev)
    local active = self.hold_active
    self.hold_active = false
    -- A hold that began on a chip is an edit, not a pick.
    if not (active and self.zoom_open) then
        return active
    end
    local value = ev and ev.pos and self:zoomAt(ev.pos)
    if value then
        self:selectZoom(value)
    end
    return true
end

function MagnifierButton:onGesture(ev)
    if self.zoom_open and ev.ges == "tap" then
        local value = self:zoomAt(ev.pos)
        if value then
            self:selectZoom(value)
            return true
        end
    elseif self.zoom_open and ev.ges == "hold" then
        -- Long-press a chip to set its own level.
        local index = self:chipAt(ev.pos)
        if index then
            if self.on_edit then
                self.on_edit(index, self.zooms[index])
            end
            return true
        end
    end
    return InputContainer.onGesture(self, ev)
end

function MagnifierButton:paintZoomMenu(bb)
    self:ensureChips()
    local centers = self:chipCenters()
    for i = 1, #centers do
        local c = centers[i]
        local x = c.x - CHIP_R
        local y = c.y - CHIP_R
        local label = self.labels[i]
        local disc = self.chip_norm
        if self.zoom == self.zooms[i] then
            disc = self.chip_sel
            label = self.labels_on[i]
        elseif self.hover == self.zooms[i] then
            disc = self.chip_hover
        end
        bb:alphablitFrom(disc, x, y, 0, 0, CHIP, CHIP)
        local size = label:getSize()
        label:paintTo(bb,
            c.x - math.floor(size.w / 2),
            c.y - math.floor(size.h / 2))
    end
end

-- A 45-degree band clipped to the disc, with anti-aliased edges.
function MagnifierButton:paintSlash(bb, x, y, thickness, value, full)
    local cx = x + SIZE / 2
    local cy = y + SIZE / 2
    local radius = SIZE * 0.43
    local half = thickness / math.sqrt(2)
    local top = y
    local right = x + SIZE - 1
    for py = top, y + SIZE - 1 do
        local center = right - (py - top)
        local lo = math.floor(center - half - 0.5)
        local hi = math.ceil(center + half + 0.5)
        for px = lo, hi do
            local cov = half + 0.5 - math.abs(px + 0.5 - center)
            if cov > 0 then
                local dx = px + 0.5 - cx
                local dy = py + 0.5 - cy
                local inside = radius + 0.5 - math.sqrt(dx * dx + dy * dy)
                if inside < cov then
                    cov = inside
                end
                if cov >= 1 then
                    bb:setPixel(px, py, full)
                elseif cov > 0 then
                    bb:setPixelBlend(px, py, Blitbuffer.Color8A(
                        value, math.floor(cov * 255 + 0.5)))
                end
            end
        end
    end
end

function MagnifierButton:paintButton(bb)
    local x, y = self.dimen.x, self.dimen.y
    local ix = x + math.floor((SIZE - ICON) / 2)
    local iy = y + math.floor((SIZE - ICON) / 2)
    if self.on then
        bb:alphablitFrom(self.disc_on, x, y, 0, 0, SIZE, SIZE)
        -- A white glyph: compose black on white, then invert the patch.
        bb:paintRect(ix, iy, ICON, ICON, Blitbuffer.COLOR_WHITE)
        self.icon:paintTo(bb, ix, iy)
        bb:invertRect(ix, iy, ICON, ICON)
    else
        bb:alphablitFrom(self.disc_off, x, y, 0, 0, SIZE, SIZE)
        self.icon:paintTo(bb, ix, iy)
        self:paintSlash(bb, x, y, BORDER * 3, 0xFF,
            Blitbuffer.COLOR_WHITE)
        self:paintSlash(bb, x, y, BORDER, 0x00, Blitbuffer.COLOR_BLACK)
    end
end

-- The dialog paints us; positions are screen coordinates held in dimen.
function MagnifierButton:paintTo(bb)
    if self.zoom_open then
        self:paintZoomMenu(bb)
    end
    self:paintButton(bb)
end

function MagnifierButton:place(range)
    local size = self.dimen.w
    local x = range.x + range.w - MARGIN - size
    local y = range.y - GAP - size
    x = math.max(MARGIN, math.min(x, Screen:getWidth() - MARGIN - size))
    if y < MARGIN then
        y = MARGIN
    end
    if self.dimen.x == x and self.dimen.y == y then
        return false
    end
    self.dimen.x = x
    self.dimen.y = y
    return true
end

return MagnifierButton
