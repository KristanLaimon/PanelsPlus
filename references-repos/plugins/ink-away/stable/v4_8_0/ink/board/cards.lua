--[[
The cards of a board: how big they are, how their words are broken into lines and
what they look like, at any zoom. The writing on them is ink (see
ink/board/scene.lua); this is everything under it.

Words are broken into lines once, when a card is made or edited, and the lines
are kept in the item with their widths. Every zoom, every reader and every
export then shows the same lines in the same places, whatever fonts it has, so
what was circled or underlined by hand stays on its words.

Measures are in card units; a board's `u` is how many board px one takes (see
ink/board/model.lua).
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Paint = require("ink/paint")
local Raster = require("ink/raster")
local Rope = require("ink/board/rope")

local Screen = Device.screen

local floor, max, min = math.floor, math.max, math.min

local Cards = {}

Cards.W = 250            -- a passage's width
Cards.NOTE_W, Cards.NOTE_H = 190, 150
Cards.MIN_W, Cards.MIN_H = 70, 44
Cards.PAD = 8            -- what a card draws past its edges: its shadow, its pin
Cards.STRIP = 58         -- the room to write in under a passage
Cards.MAX_CHARS = 1200   -- a longer passage is cut short (the book has all of it)

local EDGE = 12          -- from a card's side to its words
local TOP = 16           -- from its top to its words (clear of the pin)
local BORDER = 1.6
local SHADOW = 4
local FS, LH = 15, 20.5  -- the words of a passage
local SRC_FS, SRC_H = 11.5, 20
local NOTE_FS, NOTE_LH = 17, 23
local TITLE_FS, TITLE_LH = 30, 38
local FRAME = 8          -- the white around a picture
local LABEL_FS = 14

local WHITE = Blitbuffer.COLOR_WHITE
local BLACK = Blitbuffer.COLOR_BLACK
local GREY_LINE = Blitbuffer.Color8(0x88)
local GREY_BAR = Blitbuffer.Color8(0xB0)
local SHADE = Blitbuffer.Color8(0xC8)

Cards.FONT = "NotoSerif-Regular.ttf"

-- How many px one card unit is on this reader (about 1.8 on a 300 dpi one).
function Cards.unit()
    local s = Screen.scaleBySize and Screen:scaleBySize(100) or 100
    return s > 0 and s / 100 or 1
end

------------------------------------------------------------------------------
-- Words
------------------------------------------------------------------------------

-- A face at a real size in px (Font:getFace scales what it is given by the
-- screen's density and rounds it).
local faces = {}
local function faceAt(name, px)
    px = max(4, floor(px + 0.5))
    local key = name .. "@" .. px
    local f = faces[key]
    if f == nil then
        local ok
        ok, f = pcall(Font.getFace, Font, name, (px - 0.25) / Cards.unit())
        if not (ok and f) then ok, f = pcall(Font.getFace, Font, "cfont", (px - 0.25) / Cards.unit()) end
        f = ok and f or false
        faces[key] = f
    end
    return f or nil
end
Cards.faceAt = faceAt
function Cards.dropFaces() faces = {} end

local function widget(text, face, bold, rtl, color)
    local TextWidget = require("ui/widget/textwidget")
    return TextWidget:new{ text = text, face = face, bold = bold, fgcolor = color or BLACK, padding = 0,
        para_direction_rtl = rtl, auto_para_direction = rtl == nil or nil }
end

-- A line's width in px.
local function lineWidth(text, face, bold, rtl)
    if text == "" then return 0 end
    local ok, w = pcall(function()
        local tw = widget(text, face, bold, rtl)
        local n = tw:getWidth()
        tw:free()
        return n
    end)
    if ok and type(w) == "number" then return w end
    return #text * (face and face.size or 16) * 0.5
end

-- Break at the spaces: for a build (or a test) whose text box cannot say where its
-- lines end.
local function greedy(text, face, width, bold)
    local out = {}
    for para in (text .. "\n"):gmatch("([^\n]*)\n") do
        local line = ""
        for word in para:gmatch("%S+") do
            local try = line == "" and word or (line .. " " .. word)
            if line ~= "" and lineWidth(try, face, bold) > width then
                out[#out + 1] = line
                line = word
            else
                line = try
            end
        end
        out[#out + 1] = line
    end
    return out
end

-- The lines of `text` at `px` in `width` px, as KOReader breaks them (any
-- script, hyphens, a word too long for a line), and whether it runs right to left.
local function breakLines(text, name, px, width, bold)
    local face = faceAt(name, px)
    local lines, rtl
    local ok = pcall(function()
        local TextBoxWidget = require("ui/widget/textboxwidget")
        -- (one line high: the lines are worked out for all of it, only one is drawn)
        local tb = TextBoxWidget:new{ text = text, face = face, width = floor(width), height = px * 2, bold = bold,
            for_measurement_only = true, auto_para_direction = true, alignment = "left" }
        local list = tb.vertical_string_list
        local xt = tb._xtext
        if type(list) == "table" and #list > 0 and xt and xt.getText then
            lines = {}
            for i, vs in ipairs(list) do
                lines[i] = vs.end_offset and vs.end_offset >= vs.offset
                    and (xt:getText(vs.offset, vs.end_offset):gsub("%s+$", "")) or ""
            end
            rtl = list[1].para_is_rtl or nil
        end
        tb:free()
    end)
    if not (ok and lines and #lines > 0) then lines = greedy(text, face, width, bold) end
    while #lines > 1 and lines[#lines] == "" do lines[#lines] = nil end
    local widths = {}
    for i, l in ipairs(lines) do widths[i] = floor(min(width, lineWidth(l, face, bold, rtl)) + 0.5) end
    return lines, widths, rtl
end

-- Tidy a passage: no line ends from the book's own layout, no runs of spaces, not
-- longer than a card takes.
function Cards.clean(text)
    text = tostring(text or ""):gsub("\r", ""):gsub("\194\173", "")   -- (soft hyphens)
    text = text:gsub("[ \t\194\160]*\n[ \t]*", "\n"):gsub("\n\n+", "\n"):gsub("[ \t]+", " ")
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    local n, at = 0, nil
    for pos in text:gmatch("()[%z\1-\127\194-\253][\128-\191]*") do
        n = n + 1
        if n == Cards.MAX_CHARS then at = pos end
    end
    if at and n > Cards.MAX_CHARS then
        local cut = text:sub(1, at - 1):gsub("%s+%S*$", "")
        text = cut .. "\u{2026}"
    end
    return text
end

-- The words of `item` broken for its width, and its height to hold them.
-- `grow`: never less high than it is.
local function layout(item, u, fs, lh, name, bold, side, top, below)
    local px = max(4, floor(fs * u + 0.5))
    item.fs, item.lh = px, lh * u
    item.font = name
    item.b = bold or nil
    item.lines, item.lw, item.rtl = breakLines(item.t, name, px, item.w - 2 * side * u, bold)
    return (top + below) * u + #item.lines * item.lh
end

-- A passage's card (its place is the caller's). `src`: where it is from, with the
-- words under it in src.label.
function Cards.quote(u, text, src, strip)
    local it = { k = "quote", t = Cards.clean(text), w = Cards.W * u, src = src, strip = (strip or Cards.STRIP) * u }
    return Cards.relay(it, u)
end

-- A sticky note; `text`: typed words, else it is for writing on by hand.
function Cards.note(u, rgb, text, w, h)
    local it = { k = "note", c = rgb, w = w or Cards.NOTE_W * u, h = h or Cards.NOTE_H * u }
    if text and text ~= "" then it.t = text end
    return Cards.relay(it, u)
end

function Cards.title(u, text)
    return Cards.relay({ k = "title", t = text, w = 10 }, u)
end

-- A picture, at most `w` x `h` board px with its frame. `stk`: one of the reader's
-- own stickers, which lies on the board as it is, with no frame, shadow or pin (a
-- pin only while a string is tied to it, as for a title).
function Cards.image(u, path, natw, nath, w, h, stk)
    local f = stk and 0 or 2 * FRAME * u
    w, h = w or 260 * u, h or 300 * u
    local s = min((w - f) / natw, (h - f) / nath)
    return { k = "image", path = path, w = max(Cards.MIN_W * u, natw * s + f), h = max(Cards.MIN_H * u, nath * s + f),
        stk = stk or nil }
end

-- Does it lie on the board without a card (a title, a sticker): no shadow, and a
-- pin only while it is tied?
function Cards.unframed(it)
    return it.k == "title" or (it.k == "image" and it.stk == true)
end

-- Lay an item's words out again after its words or width changed (in place: for an
-- item still being made, see Model.with). Returns it.
function Cards.relay(it, u)
    u = u * (it.s or 1)   -- (a title or passage that was sized keeps its scale)
    if it.k == "quote" then
        it.h = layout(it, u, FS, LH, Cards.FONT, nil, EDGE, TOP, 6 + SRC_H) + it.strip
    elseif it.k == "note" and it.t then
        it.h = max(it.h or 0, layout(it, u, NOTE_FS, NOTE_LH, Cards.FONT, nil, EDGE, TOP + 2, 12))
    elseif it.k == "note" then
        it.lines, it.lw, it.fs, it.lh, it.font = nil, nil, nil, nil, nil
    elseif it.k == "title" then
        it.w = 4000 * u   -- (as wide as its longest line)
        it.h = layout(it, u, TITLE_FS, TITLE_LH, Cards.FONT, true, 8, 8, 4)
        local w = 0
        for _i, n in ipairs(it.lw) do w = max(w, n) end
        it.w = max(Cards.MIN_W * u, w + 16 * u)
        if it.w > 700 * u then   -- a sentence: in lines
            it.w = 700 * u
            it.h = layout(it, u, TITLE_FS, TITLE_LH, Cards.FONT, true, 8, 8, 4)
        end
    end
    return it
end

-- `it` scaled by `s` (a passage, picture or title by its corner): its words, lines
-- and writing with it, so every line stays as it was broken.
function Cards.scaled(it, s)
    local c = {}
    for k, v in pairs(it) do c[k] = v end
    c.w, c.h = it.w * s, it.h * s
    for _i, k in ipairs({ "fs", "lh", "strip" }) do if it[k] then c[k] = it[k] * s end end
    c.s = (it.s or 1) * s
    if it.lw then
        c.lw = {}
        for i, n in ipairs(it.lw) do c.lw[i] = n * s end
    end
    if it.ops then
        local Canvas = require("ink/canvas")
        local Transform = require("ink/transform")
        c.ops = {}
        for i, op in ipairs(it.ops) do c.ops[i] = Transform.scale(Canvas.cloneOp(nil, op), 0, 0, s) end
    end
    return c
end

-- How much an item was sized: its margins follow.
local function own(it) return it.s or 1 end

-- Where its words are: the first line's baseline from the card's top, and the side margin.
function Cards.firstLine(it, u)
    local k = own(it)
    local top = it.k == "title" and 8 or it.k == "note" and TOP + 2 or TOP
    return top * u * k + it.lh * 0.76, (it.k == "title" and 8 or EDGE) * u * k
end

-- Where a passage's writing room starts, from its top.
function Cards.roomTop(it, _u)
    return it.h - (it.strip or 0)
end

------------------------------------------------------------------------------
-- Drawing
------------------------------------------------------------------------------

local function rect(bb, x, y, w, h, color)
    if w > 0 and h > 0 then Paint.fillRect(bb, x, y, w, h, color, Paint.isChromatic(color)) end
end

-- One line of words with its baseline at (x, y), spread over `want` px: at another
-- zoom or with another font the letters differ a little in width, and this keeps
-- each word where it is on the card.
local function drawLine(bb, text, face, x, y, want, bold, rtl, color)
    if text == "" or not face then return end
    local tw = widget(text, face, bold, rtl, color)
    local has = tw:getWidth()
    if tw.use_xtext and tw._xtext and has > 0 then
        if not tw._xshaping then
            tw._xshaping = tw._xtext:shapeLine(tw._shape_start, tw._shape_end, tw._shape_idx_to_substitute_with_ellipsis)
        end
        local RenderText = require("ui/rendertext")
        local k = want / has
        local pen = 0
        for _i, g in ipairs(tw._xshaping) do
            local f = tw.face.getFallbackFont(g.font_num)
            local glyph = RenderText:getGlyphByIndex(f, g.glyph, bold)
            bb:colorblitFrom(glyph.bb, floor(x + pen * k + 0.5) + glyph.l + g.x_offset, y - glyph.t - g.y_offset,
                0, 0, glyph.bb:getWidth(), glyph.bb:getHeight(), color or BLACK)
            pen = pen + g.x_advance
        end
    elseif tw.paintTo then
        local base = tw.getBaseline and tw:getBaseline() or 0
        tw:paintTo(bb, floor(x + 0.5), y - (base or 0))
    end
    tw:free()
end

-- The lines of an item at zoom z; as grey bars when they would be too small to read.
local function drawWords(bb, it, u, z, side, top, color)
    if not it.lines then return end
    local k = own(it)
    local px = it.fs * z
    local x0 = side * u * k * z
    local room = it.w * z - 2 * x0
    if px < Cards.tiny() then
        local t = max(1, floor(px * 0.42 + 0.5))
        for i, w in ipairs(it.lw or {}) do
            local y = floor(top * u * k * z + (i - 1) * it.lh * z + it.lh * z * 0.32)
            local n = floor(w * z)
            if n > 0 then rect(bb, floor(it.rtl and (x0 + room - n) or x0), y, n, t, color == BLACK and GREY_BAR or color) end
        end
        return
    end
    local face = faceAt(it.font or Cards.FONT, px)
    for i, line in ipairs(it.lines) do
        local want = (it.lw and it.lw[i] or 0) * z
        local x = it.rtl and (x0 + room - want) or x0
        local y = floor(top * u * k * z + (i - 1) * it.lh * z + it.lh * z * 0.76 + 0.5)
        drawLine(bb, line, face, x, y, want, it.b, it.rtl, color)
    end
end

-- Words smaller than this (px) are drawn as bars.
function Cards.tiny() return 5.4 * Cards.unit() end

-- The border's width at zoom z.
local function borderPx(it, u, z)
    return max(1, floor(BORDER * u * own(it) * z + 0.5))
end

-- A colour as the screen shows it: `look.paper` turns it for night mode, and a
-- grey screen shows its shade.
local function tint(look, rgb, k)
    local c = rgb
    if k then c = { floor(c[1] * k), floor(c[2] * k), floor(c[3] * k) } end
    if look.paper then c = look.paper(c) or c end
    if not look.colour then
        -- (a pale colour as a pale grey, so writing on it stays clear)
        local g = Paint.lum(c)
        if not k then g = 255 - (255 - g) * 0.62 end
        return Blitbuffer.Color8(floor(g + 0.5))
    end
    return Paint.uiFill(c)
end

-- What an item looks like without its writing, into `bb` (at least w x h px, its
-- top left the card's) at zoom z. `look`: colour (the screen has it), paper
-- (turns a colour for the night), picture (fn(path, w, h): a bitmap to free, or
-- nil), invert (pictures shown as they are in night mode).
function Cards.paint(bb, it, u, z, look)
    local w, h = Cards.px(it, z)
    local k = own(it)
    if it.k == "title" then
        rect(bb, 0, 0, w, h, look.ground or WHITE)
        drawWords(bb, it, u, z, 8, 8, look.ink or BLACK)
        return
    end
    if it.k == "image" and it.stk then   -- a sticker: the picture on the board's own ground
        rect(bb, 0, 0, w, h, look.ground or WHITE)
        local pic = look.picture and look.picture(it.path, w, h)
        if pic then
            local pw, ph = min(w, pic:getWidth()), min(h, pic:getHeight())
            local px, py = floor((w - pw) / 2), floor((h - ph) / 2)
            pcall(function() bb:alphablitFrom(pic, px, py, 0, 0, pw, ph) end)
            if look.invert then bb:invertRect(px, py, pw, ph) end
            pic:free()
        end
        return
    end
    local b = borderPx(it, u, z)
    if it.k == "note" then
        local c = it.c or { 255, 236, 128 }
        rect(bb, 0, 0, w, h, tint(look, c, look.colour and 0.45 or 0.3))
        rect(bb, b, b, w - 2 * b, h - 2 * b, tint(look, c))
        drawWords(bb, it, u, z, EDGE, TOP + 2, BLACK)
        return
    end
    rect(bb, 0, 0, w, h, BLACK)
    rect(bb, b, b, w - 2 * b, h - 2 * b, WHITE)
    if it.k == "image" then
        local f = max(b, floor(FRAME * u * k * z + 0.5))
        local iw, ih = w - 2 * f, h - 2 * f
        if iw < 2 or ih < 2 then return end
        local pic = look.picture and look.picture(it.path, iw, ih)
        if pic then
            local pw, ph = min(iw, pic:getWidth()), min(ih, pic:getHeight())
            local px, py = f + floor((iw - pw) / 2), f + floor((ih - ph) / 2)
            pcall(function() bb:alphablitFrom(pic, px, py, 0, 0, pw, ph) end)
            if look.invert then bb:invertRect(px, py, pw, ph) end
            pic:free()
        else   -- the file is not there: a crossed box
            rect(bb, f, f, iw, ih, Blitbuffer.Color8(0xE4))
            local put = Paint.spanWriter(bb, w, h, GREY_LINE, nil)
            Raster.path({ f, f, f + iw, f + ih }, max(0.5, 0.8 * u * z), put)
            Raster.path({ f + iw, f, f, f + ih }, max(0.5, 0.8 * u * z), put)
        end
        return
    end
    -- a passage
    drawWords(bb, it, u, z, EDGE, TOP, BLACK)
    local ry = floor(Cards.roomTop(it, u) * z + 0.5)
    local side = floor(EDGE * u * k * z)
    local label = it.src and it.src.label
    if label and label ~= "" then
        local px = SRC_FS * u * k * z
        local y = ry - floor(SRC_H * u * k * z * 0.36 + 0.5)
        if px < Cards.tiny() then
            rect(bb, side, y - floor(px * 0.5), floor((w - 2 * side) * 0.4), max(1, floor(px * 0.4)), GREY_LINE)
        else
            local face = faceAt("NotoSans-Bold.ttf", px)
            local TextWidget = require("ui/widget/textwidget")
            local tw = TextWidget:new{ text = label, face = face, fgcolor = Blitbuffer.Color8(0x33), padding = 0,
                max_width = max(10, w - 2 * side) }
            tw:getSize()
            tw:paintTo(bb, side, y - (tw.getBaseline and tw:getBaseline() or 0))
            tw:free()
        end
    end
    if (it.strip or 0) > 0 and ry < h - b then   -- dots above the room to write in
        local t = max(1, floor(1.2 * u * k * z + 0.5))
        local step = max(3, floor(5 * u * k * z + 0.5))
        for x = b, w - b - t, step do bb:paintRect(x, ry, t, t, GREY_LINE) end
    end
end

-- An item's size on screen at zoom z.
function Cards.px(it, z)
    return max(1, floor(it.w * z + 0.5)), max(1, floor(it.h * z + 0.5))
end

-- The shadow a card at (x, y) px throws on the board, kept to `r` {x0, y0, x1, y1}.
function Cards.shadow(bb, it, u, z, x, y, r)
    if Cards.unframed(it) then return end
    local w, h = Cards.px(it, z)
    local s = floor(SHADOW * u * own(it) * z + 0.5)
    if s < 1 then return end
    local function clip(x0, y0, x1, y1)
        x0, y0, x1, y1 = max(x0, r.x0), max(y0, r.y0), min(x1, r.x1), min(y1, r.y1)
        if x1 > x0 and y1 > y0 then bb:paintRect(x0, y0, x1 - x0, y1 - y0, SHADE) end
    end
    clip(x + s, y + h, x + w + s, y + h + s)
    clip(x + w, y + s, x + w + s, y + h)
end

-- A filled disc, kept to `r`.
local function disc(bb, cx, cy, rad, color, r)
    local chroma = Paint.isChromatic(color)
    for y = max(r.y0, floor(cy - rad)), min(r.y1 - 1, floor(cy + rad)) do
        local dy = y + 0.5 - cy
        local d = rad * rad - dy * dy
        if d > 0 then
            local hw = math.sqrt(d)
            local x0, x1 = max(r.x0, floor(cx - hw + 0.5)), min(r.x1, floor(cx + hw + 0.5))
            if x1 > x0 then Paint.fillRect(bb, x0, y, x1 - x0, 1, color, chroma) end
        end
    end
end

-- The pin holding an item at (x, y) px: red on colour, black on grey.
function Cards.pin(bb, it, u, z, x, y, r, look)
    local w = Cards.px(it, z)
    local cx = x + w / 2
    local cy = y + min(Rope.PIN_Y * u, it.h / 2) * z
    local rad = max(2.5, Rope.PIN * u * z / 2)
    if cx + rad < r.x0 or cx - rad > r.x1 or cy + rad < r.y0 or cy - rad > r.y1 then return end
    disc(bb, cx, cy, rad, look.colour and tint(look, { 90, 12, 18 }) or BLACK, r)
    if look.colour and rad > 3 then disc(bb, cx, cy, rad * 0.82, tint(look, { 206, 40, 48 }), r) end
    if rad > 3.5 then disc(bb, cx - rad * 0.28, cy - rad * 0.3, rad * 0.3, WHITE, r) end
end

-- The string's colours: what is drawn, wide to narrow, and the colour of its turns.
function Cards.twine(look, rgb)
    if not look.colour then return { { 1, BLACK } }, WHITE end
    local c = rgb or { 200, 38, 48 }
    local light = {}
    for i = 1, 3 do light[i] = floor(c[i] + (255 - c[i]) * 0.45) end
    return { { 1, tint(look, c, 0.62) }, { 0.66, tint(look, c) } }, tint(look, light)
end

-- The runs of a curve (flat px points) whose segments come within `m` of the box
-- `c`, so a long string crossing a small part of the screen is drawn only there.
-- Whole segments are kept, so the pixels are the ones the whole curve would give.
local function near(pts, c, m)
    if not c then return { pts } end
    local x0, y0, x1, y1 = c.x0 - m, c.y0 - m, c.x1 + m, c.y1 + m
    local runs, cur = {}, nil
    for i = 1, #pts - 3, 2 do
        local ax, ay, bx, by = pts[i], pts[i + 1], pts[i + 2], pts[i + 3]
        if (ax < bx and ax or bx) <= x1 and (ax > bx and ax or bx) >= x0
            and (ay < by and ay or by) <= y1 and (ay > by and ay or by) >= y0 then
            if not cur then cur = { ax, ay }; runs[#runs + 1] = cur end
            local n = #cur
            cur[n + 1], cur[n + 2] = bx, by
        else
            cur = nil
        end
    end
    return runs
end
Cards.near = near

-- A string along `pts` (px), kept to `put`s of the caller: `writer(color)` gives a
-- span writer. With `clip` (a px box), only what can show in it is drawn.
function Cards.string(pts, rgb, u, z, look, writer, clip)
    local w = max(1.6, Rope.WIDTH * u * z)
    local layers, turn = Cards.twine(look, rgb)
    local runs = near(pts, clip, w + 2)
    for _i, l in ipairs(layers) do
        local put = writer(l[2])
        for _j, run in ipairs(runs) do Raster.path(run, max(0.5, w * l[1] / 2), put) end
    end
    if w >= 3.4 and #runs > 0 then
        local put = writer(turn)
        for _i, seg in ipairs(Rope.turns(pts, w * 0.72, w * 1.9, clip)) do Raster.path(seg, max(0.5, w * 0.11), put) end
    end
end

-- The word on a string: its box around (cx, cy) px, and a function that draws it
-- into a bitmap at a place.
function Cards.label(text, u, z)
    local px = max(Cards.tiny(), LABEL_FS * u * z)
    local face = faceAt("NotoSans-Regular.ttf", px)
    local TextWidget = require("ui/widget/textwidget")
    local tw = TextWidget:new{ text = text, face = face, fgcolor = BLACK, padding = 0, max_width = floor(220 * u * max(z, 0.5)) }
    local sz = tw:getSize()
    local pad = max(3, floor(px * 0.45))
    local w, h = sz.w + 2 * pad, floor(px * 1.6)
    return w, h, function(bb, x, y)
        local b = max(1, floor(BORDER * u * z * 0.8 + 0.5))
        bb:paintRect(x, y, w, h, BLACK)
        bb:paintRect(x + b, y + b, w - 2 * b, h - 2 * b, WHITE)
        local base = tw.getBaseline and tw:getBaseline() or 0
        tw:paintTo(bb, x + pad, y + floor(h / 2 + px * 0.36) - (base or 0))
    end, function() tw:free() end
end

return Cards
