--[[
What the Cards screens share: a full-screen widget painted in one go, with the
places that answer a tap or a hold collected while it paints, the top bar of
Ink Away's grids (a back arrow, the title, pills, a Close pill in the theme
colour), Ink Away's dark look (painted light, inverted, the coloured parts and
the pages turned back; see ink/ui/theme.lua), and the page turn keys.

A screen sets `draw(bb, x, y, keeps)` and calls self:hit(rect, fn, hold) for
what it draws that can be tapped.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local _ = require("ink/l10n")
local Accent = require("ink/accent")
local Look = require("ink/cards/look")
local Theme = require("ink/ui/theme")

local Screen = Device.screen
local S = Look.S
local floor, max = math.floor, math.max

local Base = InputContainer:extend{
    name = "inkaway_cards",
    covers_fullscreen = true,
    stop_events_propagation = true,
    host = nil,          -- the Ink Away view under it
    on_close = nil,
    flash_open = true,
}

function Base:init()
    self.sw, self.sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
    self.top_h = S(56)
    self.pad = S(14)
    self.hits = {}
    self.icons = {}
    if Device:isTouchDevice() then
        local full = Geom:new{ x = 0, y = 0, w = self.sw, h = self.sh }
        self.ges_events = {
            CdTap = { GestureRange:new{ ges = "tap", range = full } },
            CdHold = { GestureRange:new{ ges = "hold", range = full } },
            CdSwipe = { GestureRange:new{ ges = "swipe", range = full } },
        }
        if self.wants_pan then
            self.ges_events.CdTouch = { GestureRange:new{ ges = "touch", range = full } }
            self.ges_events.CdPan = { GestureRange:new{ ges = "pan", range = full } }
            self.ges_events.CdHoldPan = { GestureRange:new{ ges = "hold_pan", range = full } }
            self.ges_events.CdPanRel = { GestureRange:new{ ges = "pan_release", range = full } }
            self.ges_events.CdHoldRel = { GestureRange:new{ ges = "hold_release", range = full } }
        end
    end
    if Device:hasKeys() then
        local g = Device.input.group
        self.key_events = { CdBack = { { g.Back } } }
        if g.PgFwd then self.key_events.CdFwd = { { g.PgFwd } } end
        if g.PgBack then self.key_events.CdPrev = { { g.PgBack } } end
    end
    if self.setup then self:setup() end
end

-- Colour shapes, faces, everything in one paint.
function Base:paintTo(bb, x, y)
    self.hits = {}
    local keeps = {}
    bb:paintRect(x, y, self.sw, self.sh, Look.WHITE)
    local ok, err = pcall(self.draw, self, bb, x, y, keeps)
    if not ok then
        require("logger").warn("Ink Away cards: drawing failed:", err)
        Look.text(bb, _("Something went wrong drawing this screen."), x + self.sw / 2, y + self.sh / 2, 16, Look.MUTED,
            { align = "center", max_w = self.sw - 2 * self.pad })
        self:hit({ x = 0, y = 0, w = self.sw, h = self.sh }, function() self:close() end)
    end
    if Theme.invert() then bb:invertRect(x, y, self.sw, self.sh) end
    if Theme.keepInverted() then
        for _i, k in ipairs(keeps) do Theme.invertRounded(bb, k[1], k[2], k[3], k[4], k[5] or 0) end
    end
end

-- Make `r` answer a tap with fn and a hold with hold (the last one drawn wins).
function Base:hit(r, fn, hold)
    if r then self.hits[#self.hits + 1] = { r = r, fn = fn, hold = hold } end
    return r
end

local function inside(r, p) return p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h end

function Base:hitAt(p)
    for i = #self.hits, 1, -1 do
        local h = self.hits[i]
        if inside(h.r, p) then return h end
    end
end

function Base:onCdTap(_, ges)
    local p = ges and ges.pos
    if not p then return true end
    local h = self:hitAt(p)
    if h and h.fn then h.fn(p) elseif self.onBlankTap then self:onBlankTap(p) end
    return true
end

function Base:onCdHold(_, ges)
    local p = ges and ges.pos
    local h = p and self:hitAt(p)
    if h and h.hold then h.hold(p) elseif h and h.fn and not self.no_hold_tap then h.fn(p) end
    return true
end

function Base:onCdSwipe(_, ges)
    local d = ges and ges.direction
    if self.onSwipe then self:onSwipe(d, ges) end
    return true
end

function Base:onCdBack() self:goBack(); return true end
function Base:onCdFwd() if self.onKeyFwd then self:onKeyFwd() end return true end
function Base:onCdPrev() if self.onKeyPrev then self:onKeyPrev() end return true end

-- Back: a screen with a step back goes there, else it closes.
function Base:goBack()
    if self.on_back then return self.on_back() end
    if self.on_back_out then return self.on_back_out() end
    self:close()
end

function Base:refresh(mode)
    UIManager:setDirty(self, mode or "ui")
end

-- A grey panel never flashes for ink underneath when a colour one would take
-- seconds (see ThumbGrid:onShow).
function Base:onShow()
    local colour = self.host and self.host.colourPanel and self.host:colourPanel()
    UIManager:setDirty(self, (self.flash_open and not colour) and "full" or "ui")
    return true
end

function Base:close()
    UIManager:close(self)
end

function Base:onCloseWidget()
    for k, im in pairs(self.icons) do
        if im then im:free() end
        self.icons[k] = nil
    end
    if self.cleanup then pcall(self.cleanup, self) end
    UIManager:setDirty("all", "ui")
    if self.on_close then self.on_close() end
end

-- Ink Away's icon `name` at size sz, in black on `bg` (a grey level), kept.
function Base:icon(name, sz, bg)
    local key = name .. "|" .. sz .. "|" .. (bg or 255)
    if self.icons[key] ~= nil then return self.icons[key] or nil end
    local path = self.host and self.host:iconPath(name)
    local ok, raw, straight = pcall(function() return RenderImage:renderSVGImageFile(path, sz, sz) end)
    local img = false
    if ok and raw then
        local w, h = raw:getWidth(), raw:getHeight()
        img = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        img:fill(Blitbuffer.Color8(bg or 255))
        if straight then img:alphablitFrom(raw, 0, 0, 0, 0, w, h) else img:pmulalphablitFrom(raw, 0, 0, 0, 0, w, h) end
        raw:free()
    end
    self.icons[key] = img
    return img or nil
end

-- Icon `name` at size sz as a mask (white where it is drawn), for colorblitFrom
-- in any colour. Kept, freed with the screen's icons.
function Base:iconMask(name, sz)
    local key = "mask|" .. name .. "|" .. sz
    if self.icons[key] ~= nil then return self.icons[key] or nil end
    local im = self:icon(name, sz, 255)
    local mask = false
    if im then
        mask = Blitbuffer.new(im:getWidth(), im:getHeight(), Blitbuffer.TYPE_BB8)
        mask:blitFrom(im, 0, 0, 0, 0, im:getWidth(), im:getHeight())
        mask:invertRect(0, 0, mask:getWidth(), mask:getHeight())
    end
    self.icons[key] = mask
    return mask or nil
end

-- A pill (Look.pill's styles) with icon `name` before its label, both centred.
-- Returns the pill's rect.
function Base:iconPill(bb, x, y, w, h, name, label, style, pt, keeps)
    local r = Look.pill(bb, x, y, w, h, "", style, nil, pt, keeps)
    local fg = style == "accent" and Accent.get().text or Look.BLACK
    local isz = S(floor((pt or 15) * 1.45))
    local gap = S(8)
    local tw = math.min(Look.textWidth(label, pt or 15, true), w - isz - gap - S(20))
    local ix = x + floor((w - isz - gap - tw) / 2)
    local mask = self:iconMask(name, isz)
    if mask then
        bb:colorblitFrom(mask, ix, y + floor((h - mask:getHeight()) / 2), 0, 0, mask:getWidth(), mask:getHeight(), fg)
    end
    Look.text(bb, label, ix + isz + gap, y + h / 2, pt or 15, fg, { bold = true, max_w = tw })
    return r
end

-- The top bar: a back arrow when `back` is set, the title, then pills from the
-- right: Close (in the theme colour), then `actions` ({ label, fn, style, icon }).
-- Returns the room the title had.
function Base:topBar(bb, x, y, title, actions, back, keeps, subtitle)
    local pill_h = S(38)
    local py = y + floor((self.top_h - pill_h) / 2)
    local right = x + self.sw - self.pad
    local cw = Look.pillWidth(_("Close"), 15)
    right = right - cw
    self:hit(Look.pill(bb, right, py, cw, pill_h, _("Close"), "accent", nil, 15, keeps), function() self:closeAll() end)
    for i = #(actions or {}), 1, -1 do
        local a = actions[i]
        local w
        if a.icon and not a[1] then w = S(52) else w = Look.pillWidth(a[1], 15, S(60)) end
        right = right - S(8) - w
        local r = Look.pill(bb, right, py, w, pill_h, a.icon and not a[1] and "" or a[1], a.style or "grey", a.c, 15, keeps)
        if a.icon and not a[1] then
            local im = self:icon(a.icon, S(24), 0xE6)
            if im then bb:blitFrom(im, right + floor((w - im:getWidth()) / 2), py + floor((pill_h - im:getHeight()) / 2),
                0, 0, im:getWidth(), im:getHeight()) end
        end
        self:hit(r, a[2], a.hold)
    end
    local tx = x + self.pad
    if back then
        local bw = S(42)
        Look.text(bb, "\u{2039}", tx + bw / 2 - S(4), y + self.top_h / 2, 32, Look.BLACK, { align = "center" })
        self:hit({ x = x, y = y, w = bw + self.pad, h = self.top_h }, back)
        tx = tx + bw
    end
    local room = max(S(40), right - S(10) - tx)
    if subtitle then
        Look.text(bb, title, tx, y + self.top_h / 2 - S(9), 19, Look.BLACK, { bold = true, max_w = room })
        Look.text(bb, subtitle, tx, y + self.top_h / 2 + S(13), 12, Look.MUTED, { max_w = room })
    else
        local pt = 22
        for _i, size in ipairs({ 22, 19, 17 }) do
            pt = size
            if Look.textWidth(title, size, true) <= room then break end
        end
        Look.text(bb, title, tx, y + self.top_h / 2, pt, Look.BLACK, { bold = true, max_w = room })
    end
    bb:paintRect(x, y + self.top_h - 1, self.sw, 1, Look.LINE)
    return room
end

-- Close this screen and the ones it was opened over (the whole of Cards).
function Base:closeAll()
    if self.on_close_all then return self.on_close_all() end
    self:close()
end

-- Paging pills along the bottom (Prev, "n / m", More), at height y.
function Base:pager(bb, x, y, page, pages, go)
    if pages <= 1 then return end
    local pw, ph = S(120), S(40)
    if page > 1 then
        self:hit(Look.pill(bb, x + self.pad, y, pw, ph, "\u{2039} " .. _("Prev"), "grey", nil, 15), function() go(-1) end)
    end
    if page < pages then
        self:hit(Look.pill(bb, x + self.sw - self.pad - pw, y, pw, ph, _("More") .. " \u{203A}", "grey", nil, 15),
            function() go(1) end)
    end
    Look.text(bb, string.format("%d / %d", page, pages), x + self.sw / 2, y + ph / 2, 15, Look.MUTED, { align = "center" })
end

-- The accent colour, for what a screen paints in it.
function Base:accent() return Accent.get() end

return Base
