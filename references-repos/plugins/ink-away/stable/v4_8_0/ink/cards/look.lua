--[[
How a flashcard looks, and the pieces the Cards screens are drawn from.

A card is a ticket: a white body with round corners and a soft shadow, a band
across its top in the deck's colour (the theme colour unless the deck has its
own; black on a grey screen) with the deck's name, the question above a dashed
fold with a notch cut into each edge, the answer below it. Until it is shown the
answer side is the card's back: a pattern of small diamonds in the deck's colour
with a medallion of the deck's first letter. A deck is a fanned stack of them.

Everything here paints into a BlitBuffer at a given place, so the screens decide
the layout. Rounded shapes in a colour are drawn once into an image and reused
(KOReader fills a rounded colour shape pixel by pixel in Lua), and freed by
Look.free when the Cards screens close.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local Accent = require("ink/accent")

local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local WHITE = Blitbuffer.COLOR_WHITE
local BLACK = Blitbuffer.COLOR_BLACK

local Look = {}

Look.WHITE, Look.BLACK = WHITE, BLACK
Look.EDGE = Blitbuffer.Color8(0x3A)        -- a card's outline
Look.MUTED = Blitbuffer.Color8(0x66)       -- notes and labels
Look.SOFT = Blitbuffer.Color8(0x99)
Look.LINE = Blitbuffer.Color8(0xC4)
Look.PANEL = Blitbuffer.Color8(0xEE)       -- the screens' panels
Look.TILE = Blitbuffer.Color8(0xE6)
Look.SHADOW1 = Blitbuffer.Color8(0xC8)
Look.SHADOW2 = Blitbuffer.Color8(0xE2)

function Look.S(px) return Screen:scaleBySize(px) end
local S = Look.S

-- Is this a colour screen (and so the deck colours shown as colours)?
local colour_screen = nil
function Look.setColourScreen(on) colour_screen = on and true or false end
function Look.colourScreen()
    if colour_screen == nil then
        colour_screen = (Device.hasColorScreen and Device:hasColorScreen()) and true or false
    end
    return colour_screen
end

------------------------------------------------------------------------------
-- Colours
------------------------------------------------------------------------------

-- Deck colours offered besides the theme colour: deep enough for white text.
Look.DECK_COLOURS = {
    { 0x24, 0x57, 0xD6 }, { 0x0F, 0x80, 0x76 }, { 0xC6, 0x28, 0x28 }, { 0x7B, 0x3F, 0xB0 },
    { 0xD0, 0x60, 0x00 }, { 0x2E, 0x7D, 0x32 }, { 0xAD, 0x14, 0x57 }, { 0x37, 0x47, 0x4F },
}

local function lum(rgb) return 0.299 * rgb[1] + 0.587 * rgb[2] + 0.114 * rgb[3] end

-- A deck's colour, ready to paint: { rgb, fill, chromatic, text (black or white
-- on it), tint (a pale version for the card back and panels), tint_chromatic,
-- ink (the colour for lines and letters on white), key }. `rgb` nil is the
-- theme colour. On a grey screen a colour becomes a dark grey.
function Look.colour(rgb)
    if type(rgb) ~= "table" or type(rgb[1]) ~= "number" then
        local a = Accent.get()
        rgb = a.rgb
    end
    local c = {}
    if not rgb or not Look.colourScreen() then
        -- black, or on a grey screen a grey dark enough for white letters
        local g = rgb and max(0, min(0x55, floor(lum(rgb) * 0.45))) or 0
        c.rgb = { g, g, g }
        c.fill = Blitbuffer.Color8(g)
        c.chromatic = false
        c.text = WHITE
        c.tint = Blitbuffer.Color8(0xD6)
        c.tint_chromatic = false
        c.ink = c.fill
        c.key = "g" .. g
        return c
    end
    local r, g, b = floor(rgb[1]), floor(rgb[2]), floor(rgb[3])
    c.rgb = { r, g, b }
    c.chromatic = not (r == g and g == b)
    c.fill = c.chromatic and Blitbuffer.ColorRGB32(r, g, b, 0xFF) or Blitbuffer.Color8(r)
    c.text = Accent.darkText({ r, g, b }) and BLACK or WHITE
    local function mix(v, k) return floor(255 - (255 - v) * k + 0.5) end
    local tr, tg, tb = mix(r, 0.28), mix(g, 0.28), mix(b, 0.28)
    c.tint = c.chromatic and Blitbuffer.ColorRGB32(tr, tg, tb, 0xFF) or Blitbuffer.Color8(tr)
    c.tint_chromatic = c.chromatic
    -- lines and letters on white: the colour itself unless it is too light
    if lum(c.rgb) > 170 then
        local function dk(v) return floor(v * 0.55) end
        c.ink = Blitbuffer.ColorRGB32(dk(r), dk(g), dk(b), 0xFF)
    else
        c.ink = c.fill
    end
    c.key = r .. "," .. g .. "," .. b
    return c
end

------------------------------------------------------------------------------
-- Shapes
------------------------------------------------------------------------------

local images = {}

-- A rounded rectangle in `color` (a Color8 or, with `chromatic`, an RGB32).
function Look.rounded(bb, x, y, w, h, r, color, chromatic)
    if w <= 0 or h <= 0 then return end
    r = min(r or 0, floor(min(w, h) / 2))
    if not chromatic then
        bb:paintRoundedRect(x, y, w, h, color, r)
        return
    end
    local cc = color:getColorRGB32()
    local key = table.concat({ "r", cc.r, cc.g, cc.b, w, h, r }, "|")
    local img = images[key]
    if not img then
        img = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        img:paintRoundedRectRGB32(0, 0, w, h, color, r)
        images[key] = img
    end
    bb:alphablitFrom(img, x, y, 0, 0, w, h)
end

-- A plain rectangle in a colour.
function Look.rect(bb, x, y, w, h, color, chromatic)
    if w <= 0 or h <= 0 then return end
    if chromatic and bb.paintRectRGB32 then bb:paintRectRGB32(x, y, w, h, color)
    else bb:paintRect(x, y, w, h, color) end
end

-- A filled disc of radius r centred at (cx, cy), as rows.
function Look.disc(bb, cx, cy, r, color, chromatic)
    for dy = -r, r do
        local half = floor(math.sqrt(r * r - dy * dy) + 0.5)
        if half > 0 then Look.rect(bb, cx - half, cy + dy, 2 * half + 1, 1, color, chromatic) end
    end
end

-- A ring: a disc of `color` with a disc of `inner` inside, `t` thick.
function Look.ring(bb, cx, cy, r, t, color, inner, chromatic)
    Look.disc(bb, cx, cy, r, color, chromatic)
    Look.disc(bb, cx, cy, r - t, inner or WHITE, false)
end

-- A rounded outline, `t` thick.
function Look.outline(bb, x, y, w, h, r, t, color)
    bb:paintBorder(x, y, w, h, t, color, r)
end

-- A soft shadow under a box: two steps of grey, down and to the right.
function Look.shadow(bb, x, y, w, h, r, d)
    d = d or S(6)
    Look.rounded(bb, x + floor(d / 2), y + d, w, h, r, Look.SHADOW2)
    Look.rounded(bb, x + floor(d / 4), y + floor(d * 0.55), w, h, r, Look.SHADOW1)
end

------------------------------------------------------------------------------
-- Text
------------------------------------------------------------------------------

-- The interface font at `pt` points (KOReader scales it for the screen).
function Look.face(pt, bold)
    return Font:getFace(bold and "cfont" or "cfont", pt)
end

-- One line of text with its left (or centre, or right) at x and its middle at
-- cy, cut short to max_w. Returns its width and height.
function Look.text(bb, s, x, cy, pt, color, o)
    o = o or {}
    local t = TextWidget:new{ text = s or "", face = Look.face(pt), bold = o.bold, fgcolor = color or BLACK,
        max_width = o.max_w }
    local sz = t:getSize()
    local tx = x
    if o.align == "center" then tx = floor(x - sz.w / 2) elseif o.align == "right" then tx = floor(x - sz.w) end
    t:paintTo(bb, tx, floor(cy - sz.h / 2))
    t:free()
    return sz.w, sz.h
end

-- How wide one line of text is.
function Look.textWidth(s, pt, bold)
    local t = TextWidget:new{ text = s or "", face = Look.face(pt), bold = bold }
    local w = t:getSize().w
    t:free()
    return w
end

-- Text wrapped into a box w wide and at most h high (cut with an ellipsis), its
-- top at y; `bg` is what it is drawn on. Returns the height it took.
function Look.textBox(bb, s, x, y, w, h, pt, color, o)
    o = o or {}
    local t = TextBoxWidget:new{ text = s or "", face = Look.face(pt), bold = o.bold, fgcolor = color or BLACK,
        bgcolor = o.bg or WHITE, width = max(S(10), w), height = h, height_adjust = true,
        height_overflow_show_ellipsis = true, alignment = o.align or "left" }
    local sz = t:getSize()
    t:paintTo(bb, x, y)
    t:free()
    return sz.h
end

-- Letters spaced out in capitals, for small labels ("QUESTION").
function Look.caps(s)
    local up = (s or ""):upper()
    -- (only ASCII letters are spaced: other scripts keep their shape)
    if up:find("[\128-\255]") then return up end
    return (up:gsub("(.)", "%1\u{2009}"):gsub("\u{2009}$", ""))
end

------------------------------------------------------------------------------
-- Pills and badges
------------------------------------------------------------------------------

-- A pill button: `style` "accent" (filled in the theme colour), "deck" (in
-- colour c), "grey", "outline" or "white". Returns its rect.
function Look.pill(bb, x, y, w, h, text, style, c, pt, keeps)
    local r = floor(h / 2)
    local fg = BLACK
    if style == "accent" then
        Accent.paintRounded(bb, x, y, w, h, r)
        local a = Accent.get()
        fg = a.text
        if keeps and a.custom then keeps[#keeps + 1] = { x, y, w, h, r } end
    elseif style == "deck" and c then
        Look.rounded(bb, x, y, w, h, r, c.fill, c.chromatic)
        fg = c.text
        if keeps and c.chromatic then keeps[#keeps + 1] = { x, y, w, h, r } end
    elseif style == "outline" then
        Look.rounded(bb, x, y, w, h, r, Look.EDGE)
        Look.rounded(bb, x + S(2), y + S(2), w - S(4), h - S(4), r - S(2), WHITE)
    elseif style == "white" then
        Look.rounded(bb, x, y, w, h, r, WHITE)
    else
        Look.rounded(bb, x, y, w, h, r, Look.TILE)
    end
    if text and text ~= "" then
        Look.text(bb, text, x + w / 2, y + h / 2, pt or 15, fg, { align = "center", bold = true, max_w = w - S(12) })
    end
    return { x = x, y = y, w = w, h = h }
end

-- The width a pill needs for `text`.
function Look.pillWidth(text, pt, least)
    return max(least or S(84), Look.textWidth(text, pt or 15, true) + S(30))
end

-- A round badge with a number, centred at (cx, cy), in deck colour c (or black).
function Look.badge(bb, cx, cy, n, c, keeps)
    local s = n > 999 and "999+" or tostring(n)
    local pt = 13
    local tw = Look.textWidth(s, pt, true)
    local h = S(26)
    local w = max(h, tw + S(14))
    local x, y = floor(cx - w / 2), floor(cy - h / 2)
    Look.rounded(bb, x - S(2), y - S(2), w + S(4), h + S(4), floor(h / 2) + S(2), WHITE)
    local fill, chrom, fg = BLACK, false, WHITE
    if c then fill, chrom, fg = c.fill, c.chromatic, c.text end
    Look.rounded(bb, x, y, w, h, floor(h / 2), fill, chrom)
    if keeps and chrom then keeps[#keeps + 1] = { x, y, w, h, floor(h / 2) } end
    Look.text(bb, s, cx, cy, pt, fg, { align = "center", bold = true })
end

------------------------------------------------------------------------------
-- The card
------------------------------------------------------------------------------

-- The pattern of the card's back over x, y, w, h: small diamonds in rows, every
-- other row shifted half a step, in colour c's tint, framed by a thin line.
function Look.pattern(bb, x, y, w, h, c)
    local step = S(16)
    local d = max(2, S(3))
    local col, chrom = c.tint, c.tint_chromatic
    local row = 0
    local yy = y + floor(step / 2)
    while yy < y + h - d do
        local xx = x + floor(step / 2) + ((row % 2 == 1) and floor(step / 2) or 0)
        while xx < x + w - d do
            -- a diamond: three rows, wide in the middle
            Look.rect(bb, xx, yy - d, 1 + 0, 1, col, chrom)
            Look.rect(bb, xx - d + 1, yy - 1, 2 * d - 1, 1, col, chrom)
            Look.rect(bb, xx - d, yy, 2 * d + 1, 1, col, chrom)
            Look.rect(bb, xx - d + 1, yy + 1, 2 * d - 1, 1, col, chrom)
            Look.rect(bb, xx, yy + d, 1, 1, col, chrom)
            xx = xx + step
        end
        yy = yy + floor(step * 0.75)
        row = row + 1
    end
end

-- The back of a card over x, y, w, h: the pattern, an inner frame, and a
-- medallion with `letter`, with `label` under it (nil for none).
function Look.cardBack(bb, x, y, w, h, c, letter, label, keeps)
    local inset = S(10)
    local ix, iy, iw, ih = x + inset, y + inset, w - 2 * inset, h - 2 * inset
    if iw <= 0 or ih <= 0 then return end
    Look.pattern(bb, ix, iy, iw, ih, c)
    Look.outline(bb, ix, iy, iw, ih, S(12), max(1, S(1)), c.ink)
    if keeps and c.chromatic then keeps[#keeps + 1] = { ix, iy, iw, ih, S(12) } end
    local r = floor(min(iw, ih) * 0.2)
    r = max(S(18), min(r, S(54)))
    local cx, cy = x + floor(w / 2), y + floor(h / 2) - (label and S(14) or 0)
    -- the medallion: a white plate round it, a ring in the colour, the letter
    Look.disc(bb, cx, cy, r + S(10), WHITE)
    Look.ring(bb, cx, cy, r, max(2, S(3)), c.ink, WHITE, c.chromatic)
    Look.ring(bb, cx, cy, r - S(7), max(1, S(1)), c.ink, WHITE, c.chromatic)
    if letter and letter ~= "" then
        Look.text(bb, letter, cx, cy, max(14, floor(r / S(1) * 0.75)), c.ink, { align = "center", bold = true })
    end
    if label then
        local lw = Look.pillWidth(label, 14, S(60))
        local ly = cy + r + S(16)
        Look.pill(bb, floor(cx - lw / 2), ly, lw, S(32), label, "white", nil, 14)
        Look.outline(bb, floor(cx - lw / 2), ly, lw, S(32), S(16), max(1, S(1)), Look.LINE)
    end
end

-- The first letter of a name (a whole UTF-8 character), in capitals.
function Look.initial(name)
    local ch = (name or ""):match("[%z\1-\127\194-\244][\128-\191]*") or ""
    return ch:upper()
end

-- Draw a dashed line across from x0 to x1 at y.
local function dashes(bb, x0, x1, y, t, color, dash, gap)
    local x = x0
    while x < x1 do
        bb:paintRect(x, y, min(dash, x1 - x), t, color)
        x = x + dash + gap
    end
end

-- A face image `img` centred in the box x, y, w, h (smaller is left as it is).
local function centreImage(bb, img, x, y, w, h)
    local iw, ih = img:getWidth(), img:getHeight()
    local dx, dy = x + floor((w - iw) / 2), y + floor((h - ih) / 2)
    local cw, ch = min(iw, w), min(ih, h)
    bb:blitFrom(img, max(x, dx), max(y, dy), max(0, x - dx), max(0, y - dy), cw, ch)
    return { x = max(x, dx), y = max(y, dy), w = cw, h = ch, ox = dx, oy = dy }
end
Look.centreImage = centreImage

-- The header band's height for a card of height h.
function Look.bandHeight(h)
    return max(S(34), min(S(48), floor(h * 0.07)))
end

-- A card at x, y, w, h. o:
--   c        the deck's colour (Look.colour)
--   title    the deck's name, in the band
--   tag      a small label at the band's right ("QUESTION", "NEW")
--   front    image of the question side, or nil
--   back     image of the answer side, "covered" for the card's back, or nil
--            (a card that shows its question side alone, over all of it)
--   letter   the medallion's letter
--   reveal   the label on the card's back
--   bg       what is round the card (the notches are cut in its colour)
--   foot     { left = text, right = text } small notes along the bottom
--   flat     no shadow (small cards in a grid)
--   keeps    a list that gets the parts that keep their colours in dark
-- Returns { band, front, back, foot_left } rects, the faces as placed.
function Look.card(bb, x, y, w, h, o)
    local c = o.c or Look.colour(nil)
    local r = o.radius or max(S(10), min(S(22), floor(min(w, h) * 0.05)))
    local keeps = o.keeps
    if not o.flat then Look.shadow(bb, x, y, w, h, r, o.shadow) end
    -- the body: an outline, white inside
    local bw = max(1, o.border or S(2))
    Look.rounded(bb, x, y, w, h, r, Look.EDGE)
    Look.rounded(bb, x + bw, y + bw, w - 2 * bw, h - 2 * bw, r - bw, WHITE)
    -- the band, round at the top only
    local band_h = o.band_h or Look.bandHeight(h)
    Look.rounded(bb, x, y, w, band_h + r, r, c.fill, c.chromatic)
    Look.rect(bb, x + bw, y + band_h, w - 2 * bw, r, WHITE)
    Look.rect(bb, x, y + band_h, bw, r, Look.EDGE)
    Look.rect(bb, x + w - bw, y + band_h, bw, r, Look.EDGE)
    if keeps and c.chromatic then keeps[#keeps + 1] = { x, y, w, band_h, r } end
    local pad = max(S(8), floor(band_h * 0.38))
    local tag_w = 0
    local band_pt = band_h >= S(40) and 15 or 12
    if o.tag and o.tag ~= "" then
        local tg = Look.caps(o.tag)
        tag_w = Look.textWidth(tg, band_pt - 2, true) + S(18)
        local th = floor(band_h * 0.6)
        local tx, ty = x + w - pad - tag_w, y + floor((band_h - th) / 2)
        Look.rounded(bb, tx, ty, tag_w, th, floor(th / 2), WHITE)
        Look.text(bb, tg, tx + tag_w / 2, ty + th / 2, band_pt - 2, c.ink, { align = "center", bold = true })
        if keeps and c.chromatic then keeps[#keeps + 1] = { tx, ty, tag_w, th, floor(th / 2) } end
    end
    if o.title then
        Look.text(bb, Look.caps(o.title), x + pad, y + band_h / 2, band_pt, c.text,
            { bold = true, max_w = w - 2 * pad - tag_w - S(8) })
    end
    local out = { band = { x = x, y = y, w = w, h = band_h } }
    -- the faces
    local foot_h = o.foot and S(26) or 0
    local top = y + band_h + S(6)
    local bottom = y + h - bw - S(6) - foot_h
    local fx, fw = x + bw + S(6), w - 2 * bw - S(12)
    if o.back ~= nil then
        local fold = floor((top + bottom) / 2)
        if o.front then out.front = centreImage(bb, o.front, fx, top, fw, fold - top - S(4)) end
        out.front_box = { x = fx, y = top, w = fw, h = fold - top - S(4) }
        -- the fold: dashes, and a notch cut into each edge
        local nr = max(S(8), floor(min(w, h) * 0.025))
        dashes(bb, x + nr + S(10), x + w - nr - S(10), fold, max(1, S(2)), Look.SOFT, S(10), S(7))
        Look.disc(bb, x, fold, nr + bw, Look.EDGE)
        Look.disc(bb, x + w - 1, fold, nr + bw, Look.EDGE)
        Look.disc(bb, x, fold, nr, o.bg or WHITE)
        Look.disc(bb, x + w - 1, fold, nr, o.bg or WHITE)
        local by, bh = fold + S(5), bottom - fold - S(5)
        out.back_box = { x = fx, y = by, w = fw, h = bh }
        if o.back == "covered" then
            Look.cardBack(bb, fx, by, fw, bh, c, o.letter, o.reveal, keeps)
        elseif o.back then
            out.back = centreImage(bb, o.back, fx, by, fw, bh)
        end
    else
        out.front_box = { x = fx, y = top, w = fw, h = bottom - top }
        if o.front then out.front = centreImage(bb, o.front, fx, top, fw, bottom - top) end
    end
    if keeps then
        for _, f in ipairs({ out.front, out.back }) do
            if type(f) == "table" then keeps[#keeps + 1] = { f.x, f.y, f.w, f.h, 0 } end
        end
    end
    if o.foot then
        local fy = y + h - bw - foot_h / 2 - S(4)
        if o.foot.left then
            local lw = Look.text(bb, o.foot.left, x + pad, fy, 12, Look.MUTED, { max_w = floor(w * 0.6) })
            out.foot_left = { x = x + pad - S(6), y = fy - S(16), w = lw + S(12), h = S(32) }
        end
        if o.foot.right then
            Look.text(bb, o.foot.right, x + w - pad, fy, 12, Look.MUTED, { align = "right" })
        end
    end
    return out
end

-- A deck as a fanned stack of three cards in x, y, w, h: two backs behind, the
-- top card with the band, the deck's name and `thumb` (the first card's question,
-- or nil). `due` > 0 puts a badge on its corner. Returns the top card's rect.
-- The parts of rect r ({ x, y, w, h }) outside rect o, as a list of rects.
local function outside(r, o)
    local x0, y0, x1, y1 = r[1], r[2], r[1] + r[3], r[2] + r[4]
    local ox0, oy0, ox1, oy1 = o[1], o[2], o[1] + o[3], o[2] + o[4]
    if ox0 >= x1 or ox1 <= x0 or oy0 >= y1 or oy1 <= y0 then return { r } end
    local out = {}
    if oy0 > y0 then out[#out + 1] = { x0, y0, x1 - x0, oy0 - y0 } end
    if oy1 < y1 then out[#out + 1] = { x0, oy1, x1 - x0, y1 - oy1 } end
    local my0, my1 = max(y0, oy0), min(y1, oy1)
    if ox0 > x0 then out[#out + 1] = { x0, my0, ox0 - x0, my1 - my0 } end
    if ox1 < x1 then out[#out + 1] = { ox1, my0, x1 - ox1, my1 - my0 } end
    return out
end

-- Keep `r` (dark mode: its colours turned back), less what lies over it.
local function keepVisible(keeps, r, covers)
    local parts = { r }
    for _, o in ipairs(covers) do
        local next_parts = {}
        for _, p in ipairs(parts) do
            for _, q in ipairs(outside(p, o)) do
                if q[3] > 0 and q[4] > 0 then next_parts[#next_parts + 1] = q end
            end
        end
        parts = next_parts
    end
    for _, p in ipairs(parts) do keeps[#keeps + 1] = { p[1], p[2], p[3], p[4], 0 } end
end

function Look.stack(bb, x, y, w, h, c, name, thumb, due, keeps, _bg)
    local d = max(S(5), floor(min(w, h) * 0.045))
    local cw, ch = w - 2 * d, h - 2 * d
    local r = max(S(8), floor(min(cw, ch) * 0.07))
    local front_rect = { x, y + 2 * d, cw, ch }
    -- the two cards behind: the deck's back peeking out (in dark mode only what
    -- shows of them is turned back, or the overlap would be turned twice)
    for k = 2, 1, -1 do
        local bx, by = x + k * d, y + (2 - k) * d
        Look.rounded(bb, bx, by, cw, ch, r, Look.EDGE)
        Look.rounded(bb, bx + S(1), by + S(1), cw - S(2), ch - S(2), r - S(1), WHITE)
        local covers = { front_rect }
        if k == 2 then covers[2] = { x + d, y + d, cw, ch } end
        if k == 2 then
            Look.pattern(bb, bx + S(6), by + S(6), cw - S(12), ch - S(12), c)
            if keeps and c.chromatic then keepVisible(keeps, { bx + S(6), by + S(6), cw - S(12), ch - S(12) }, covers) end
        else
            Look.rounded(bb, bx + S(4), by + S(4), cw - S(8), ch - S(8), r - S(3), c.tint, c.tint_chromatic)
            if keeps and c.tint_chromatic then keepVisible(keeps, { bx + S(4), by + S(4), cw - S(8), ch - S(8) }, covers) end
        end
    end
    local tx, ty = x, y + 2 * d
    local band_h = max(S(24), floor(ch * 0.2))
    local out = Look.card(bb, tx, ty, cw, ch, { c = c, title = nil, front = nil, flat = true, radius = r,
        band_h = band_h, keeps = keeps, border = max(1, S(1)) })
    -- the deck's name in the band, on one line
    Look.text(bb, name or "", tx + S(10), ty + band_h / 2, ch > S(150) and 15 or 13, c.text,
        { bold = true, max_w = cw - S(20) })
    local fb = out.front_box
    if thumb then
        local placed = centreImage(bb, thumb, fb.x, fb.y, fb.w, fb.h)
        if keeps then keeps[#keeps + 1] = { placed.x, placed.y, placed.w, placed.h, 0 } end
    else
        -- an empty deck: its letter, faint
        Look.text(bb, Look.initial(name), fb.x + fb.w / 2, fb.y + fb.h / 2, max(18, floor(fb.h / S(1) * 0.45)),
            Look.LINE, { align = "center", bold = true })
    end
    if due and due > 0 then Look.badge(bb, tx + cw - S(6), ty + S(4), due, nil, keeps) end
    return { x = tx, y = ty, w = cw, h = ch }
end

-- Hide a part of a face (a cover card): a rounded block in colour c with a "?"
-- when it is the part asked, else a grey one.
function Look.mask(bb, x, y, w, h, asked, c, keeps)
    local r = max(2, min(S(8), floor(min(w, h) / 4)))
    if asked then
        Look.rounded(bb, x, y, w, h, r, c.fill, c.chromatic)
        if keeps and c.chromatic then keeps[#keeps + 1] = { x, y, w, h, r } end
        if h >= S(14) and w >= S(14) then
            Look.text(bb, "?", x + w / 2, y + h / 2, max(10, min(22, floor(h / S(1) * 0.6))), c.text,
                { align = "center", bold = true })
        end
    else
        Look.rounded(bb, x, y, w, h, r, Look.SOFT)
    end
end

-- Frame the part that was asked, once the answer shows.
function Look.maskFrame(bb, x, y, w, h, c, keeps)
    local t = max(2, S(3))
    local r = max(2, min(S(8), floor(min(w, h) / 4))) + t
    -- (a rounded colour outline: the colour fill, then the face put back inside)
    bb:paintBorder(x - t, y - t, w + 2 * t, h + 2 * t, t, c.chromatic and BLACK or c.fill, r)
    if c.chromatic and bb.paintBorderRGB32 then
        bb:paintBorderRGB32(x - t, y - t, w + 2 * t, h + 2 * t, t, c.fill, r)
        if keeps then keeps[#keeps + 1] = { x - t, y - t, w + 2 * t, h + 2 * t, 0 } end
    end
end

-- Free the shapes drawn in colour (when the Cards screens close).
function Look.free()
    for k, img in pairs(images) do
        img:free()
        images[k] = nil
    end
end

-- Rows of a grid in `avail` px of height, so the screen is filled rather than
-- left with a gap under the last row: items `natural` high (plus `extra` under
-- each, and `gap` between rows), shrunk to no less than `min_h` for one more
-- row, or grown a little to fill. Returns rows, item height.
function Look.fitRows(avail, natural, extra, gap, min_h)
    local rows = max(1, floor((avail + gap) / (natural + extra + gap)))
    local more = floor((avail + gap) / (rows + 1) - gap - extra)
    if more >= min_h then return rows + 1, more end
    local fill = floor((avail + gap) / rows - gap - extra)
    if fill < natural then return rows, max(floor(min_h * 0.6), fill) end
    return rows, min(fill, floor(natural * 1.15))
end

return Look
