--[[
Reviewing: one card at a time, as a ticket on a stack of the cards still to go.

The question side is shown with the answer side face down (the card's back, in
the deck's colour); a tap on it, Show answer or the page forward key turns it
over. Then four answers, each saying when the card would come back: Again, Hard,
Good (the page forward key) and Easy. Write first turns the face-down half into a
pad to write the answer on before looking; shown, the answer sits beside it.

A cover card hides its parts on the question side, the one asked in the deck's
colour; turned over, that part shows, framed. A card asked both ways shows its
answer side as the question the other way. The last answer can be taken back.
When nothing is left, a summary: how many, how many remembered, the time, the
streak.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("ink/l10n")
local Accent = require("ink/accent")
local Base = require("ink/cards/ui/base")
local FSRS = require("ink/cards/fsrs")
local Log = require("ink/cards/log")
local Look = require("ink/cards/look")
local Deck = require("ink/cards/deck")
local Theme = require("ink/ui/theme")

local S = Look.S
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local Review = Base:extend{
    name = "inkaway_cards_review",
    wants_pan = true,
    no_hold_tap = true,
    session = nil,     -- ink/cards/session.lua
    title = nil,
    flash_open = true,
}

-- When a card would come back, in short: "<1 min", "10 min", "3 h", "4 d", "2 mo".
local function short(secs)
    if secs < 60 then return _("<1 min") end
    if secs < 3600 then return string.format(_("%d min"), floor(secs / 60 + 0.5)) end
    if secs < 86400 then return string.format(_("%d h"), floor(secs / 3600 + 0.5)) end
    if secs < 86400 * 30 then return string.format(_("%d d"), floor(secs / 86400 + 0.5)) end
    if secs < 86400 * 365 then return string.format(_("%d mo"), floor(secs / (86400 * 30) + 0.5)) end
    return string.format(_("%.1f y"), secs / (86400 * 365))
end
Review.short = short

function Review:setup()
    self.state = "front"
    self.undos = {}
    self.started = os.time()
    self.remembered, self.answered = 0, 0
    self:nextCard()
end

-- The next question, or the summary.
function Review:nextCard()
    self:dropPad()
    local now = os.time()
    local guard = 0
    while true do
        guard = guard + 1
        local e, info = self.session:next(now)
        if not e then
            self.item, self.entry = nil, nil
            self.state = "done"
            self.comes_back = info
            return
        end
        local it = self.host:cardsItem(e)
        if it then
            self.entry, self.item = e, it
            self.state = "front"
            self.shown_at = now
            self.kind = info
            return
        end
        -- (the card is gone: its page was deleted or its deck moved) skip it
        self.session:answered(e, { st = "review", due = now + 86400 * 365 }, FSRS.GOOD, now)
        self.session.done = self.session.done - 1
        if guard > 2000 then self.state = "done"; return end
    end
end

------------------------------------------------------------------------------
-- Drawing
------------------------------------------------------------------------------

function Review:draw(bb, x, y, keeps)
    local sw, sh, pad = self.sw, self.sh, self.pad
    local left = self.session:left()
    local sub
    if self.state ~= "done" then
        sub = string.format(_("%d to go"), left.all) .. "  \u{00B7}  " .. string.format(_("%d done"), self.session.done)
    end
    local acts = {}
    if self.state ~= "done" and #self.undos > 0 then
        acts[1] = { nil, function() self:undo() end, icon = "undo" }
    end
    self:topBar(bb, x, y, self.title or _("Review"), acts, function() self:close() end, keeps, sub)
    -- how far along: a bar under the top bar
    local total = self.session.done + left.all
    if total > 0 then
        local fw = floor(sw * self.session.done / total)
        if fw > 0 then
            Accent.paintBar(bb, x, y + self.top_h - 1, fw, S(5))
            if Accent.get().custom then keeps[#keeps + 1] = { x, y + self.top_h - 1, fw, S(5), 0 } end
        end
    end
    if self.state == "done" then return self:drawDone(bb, x, y, keeps) end
    local it = self.item
    local bar_h = S(118)
    local cx, cy = x + pad + S(4), y + self.top_h + S(22)
    local cw = sw - 2 * pad - S(14)
    local ch = sh - self.top_h - S(22) - bar_h - S(36)
    -- the stack: the cards to go peek out under it
    local behind = min(2, max(0, left.all - 1))
    local step = S(7)
    ch = ch - behind * step
    for k = behind, 1, -1 do
        local bx, by = cx + k * floor(step / 2), cy + k * step
        Look.rounded(bb, bx, by + S(4), cw - k * step, ch, S(22), Look.EDGE)
        Look.rounded(bb, bx + S(2), by + S(4), cw - k * step - S(4), ch - S(2), S(20), k == 1 and Look.WHITE or Look.PANEL)
    end
    local c = it.colour
    local band = Look.bandHeight(ch)
    -- "g<group>" asks a group of parts; "m<part>" is a question saved before
    -- groups existed
    local k1 = it.key:sub(1, 1)
    local cover = (k1 == "g" or k1 == "m") and it.group ~= nil
    local tag
    if self.kind == "new" or it.state.st == "new" then tag = _("New")
    elseif it.state.st == "learn" or it.state.st == "relearn" then tag = _("Learning")
    else tag = _("Review") end
    if it.rev then tag = tag .. " \u{21C4}" end
    local src_label = self.host:cardsSourceLabel(it.src)
    local foot = { left = src_label and ("\u{2197} " .. src_label) or nil }
    local face_w = cw - S(24)
    local out
    if cover then
        -- writing first: the picture on the top half, the pad (then what was
        -- written) on the bottom half
        local split = (self.state == "front" and self.wpad) or (self.state == "back" and self.pad_used)
        local face_h = split and floor((ch - band - S(26) - S(24)) / 2) or (ch - band - S(24) - S(26))
        local front, _b, scale = self.host:cardsFaces(it.doc, it.page, face_w, face_h)
        local o = { c = c, title = it.name, tag = tag, front = front, keeps = keeps, bg = Look.WHITE, foot = foot }
        if split then o.back = false end   -- (an empty bottom half)
        out = Look.card(bb, cx, cy, cw, ch, o)
        if out.front and scale then self:drawMasks(bb, out.front, scale, keeps) end
        if split and out.back_box then
            if self.state == "front" then self:drawPad(bb, out.back_box)
            else self:drawCompare(bb, out.back_box, nil, keeps) end
        end
    else
        local face_h = floor((ch - band - S(26) - S(24)) / 2)
        local front, back = self.host:cardsFaces(it.doc, it.page, face_w, face_h)
        if it.rev then front, back = back, front end
        -- (nothing under the pad or the side by side view: they are drawn there)
        local shown_back = false
        if self.state == "front" then
            if not self.wpad then shown_back = "covered" end
        elseif not self.pad_used then
            shown_back = back
        end
        out = Look.card(bb, cx, cy, cw, ch, { c = c, title = it.name, tag = tag, front = front, back = shown_back,
            letter = Look.initial(it.name), reveal = _("Tap to see the answer"), keeps = keeps, bg = Look.WHITE,
            foot = foot })
        self.back_box = out.back_box
        if self.state == "front" and not self.wpad then
            self:hit(out.back_box, function() self:show() end)
        end
        if self.wpad and self.state == "front" then self:drawPad(bb, out.back_box) end
        if self.state == "back" and self.pad_used then self:drawCompare(bb, out.back_box, back, keeps) end
    end
    if out.foot_left and it.src then
        self:hit(out.foot_left, function() self.host:cardsGoSource(it.src, it.doc.path, self) end)
    end
    self.card_rect = { x = cx, y = cy, w = cw, h = ch }
    -- the bottom bar
    local by = y + sh - bar_h - S(10)
    if self.state == "front" then self:drawFrontBar(bb, x, by, bar_h, keeps)
    else self:drawGrades(bb, x, by, bar_h, keeps) end
end

-- The hidden parts of a cover card on its question side.
--
-- Every part of the group being asked is hidden (or framed, on the answer side)
-- together: the group is one question, not one question per part.
function Review:drawMasks(bb, face, scale, keeps)
    local it = self.item
    local c = it.colour
    local asked_g = it.group and it.group.g
    for _i, m in ipairs(it.masks or {}) do
        local mx, my = face.ox + floor(m.x * scale), face.oy + floor(m.y * scale)
        local mw, mh = max(6, floor(m.w * scale)), max(6, floor(m.h * scale))
        local asked = asked_g ~= nil and tostring(Deck.groupOf(m)) == tostring(asked_g)
        if self.state == "front" then
            if asked then Look.mask(bb, mx, my, mw, mh, true, c, keeps)
            elseif it.mode == "all" then Look.mask(bb, mx, my, mw, mh, false, c) end
        else
            if asked then Look.maskFrame(bb, mx, my, mw, mh, c, keeps)
            elseif it.mode == "all" then Look.mask(bb, mx, my, mw, mh, false, c) end
        end
    end
end

function Review:drawFrontBar(bb, x, y, h, keeps)
    local pad = self.pad
    local bh = S(58)
    local by = y + floor((h - bh) / 2)
    local gap = S(12)
    local w = self.sw - 2 * pad
    local lw = floor(w * 0.36)
    local label = self.wpad and _("Stop writing") or _("Write first")
    self:hit(Look.pill(bb, x + pad, by, lw, bh, label, "outline", nil, 16), function() self:togglePad() end)
    self:hit(Look.pill(bb, x + pad + lw + gap, by, w - lw - gap, bh, _("Show answer"), "accent", nil, 18, keeps),
        function() self:show() end)
end

-- Four answers, each with when the card would come back.
function Review:drawGrades(bb, x, y, h, keeps)
    local pad = self.pad
    local now = os.time()
    local it = self.item
    local due = FSRS.preview(it.state, now, FSRS.fuzzOf(it.doc.path .. "|" .. tostring(it.page.id) .. it.key))
    local labels = { _("Again"), _("Hard"), _("Good"), _("Easy") }
    local gap = S(10)
    local bw = floor((self.sw - 2 * pad - 3 * gap) / 4)
    local bh = S(76)
    local by = y + floor((h - bh) / 2)
    local dots = Look.colourScreen() and { { 0xC6, 0x28, 0x28 }, { 0xD0, 0x8A, 0x00 }, nil, { 0x24, 0x57, 0xD6 } } or {}
    for g = 1, 4 do
        local bx = x + pad + (g - 1) * (bw + gap)
        local r = { x = bx, y = by, w = bw, h = bh }
        Look.rounded(bb, bx, by, bw, bh, S(18), Look.EDGE)
        if g == 3 then
            Accent.paintRounded(bb, bx, by, bw, bh, S(18))
            if Accent.get().custom then keeps[#keeps + 1] = { bx, by, bw, bh, S(18) } end
        else
            Look.rounded(bb, bx + S(2), by + S(2), bw - S(4), bh - S(4), S(16), Look.WHITE)
        end
        local fg = g == 3 and Accent.get().text or Look.BLACK
        Look.text(bb, labels[g], bx + bw / 2, by + bh * 0.38, 17, fg, { align = "center", bold = true, max_w = bw - S(8) })
        Look.text(bb, short((due[g] or now) - now), bx + bw / 2, by + bh * 0.72, 13,
            g == 3 and fg or Look.MUTED, { align = "center", max_w = bw - S(8) })
        local dc = dots[g]
        if dc then
            local col = Blitbuffer.ColorRGB32(dc[1], dc[2], dc[3], 0xFF)
            Look.disc(bb, bx + S(14), by + S(14), S(5), col, true)
            keeps[#keeps + 1] = { bx + S(8), by + S(8), S(12), S(12), 0 }
        end
        self:hit(r, function() self:grade(g) end)
    end
end

------------------------------------------------------------------------------
-- The summary
------------------------------------------------------------------------------

function Review:drawDone(bb, x, y, keeps)
    local sw, sh, pad = self.sw, self.sh, self.pad
    local c = Look.colour(nil)
    local w = floor(min(sw, sh) * 0.46)
    local h = floor(w * 0.72)
    local sx = x + floor((sw - w) / 2)
    local sy = y + self.top_h + floor((sh - self.top_h) * 0.08)
    -- a stack with a tick on its back
    for k = 2, 1, -1 do
        Look.rounded(bb, sx + k * S(8), sy + (2 - k) * S(8), w - 2 * S(8), h - 2 * S(8), S(16), Look.EDGE)
        Look.rounded(bb, sx + k * S(8) + S(2), sy + (2 - k) * S(8) + S(2), w - 2 * S(8) - S(4), h - 2 * S(8) - S(4),
            S(14), Look.WHITE)
    end
    local tx, ty, tw, th = sx, sy + 2 * S(8), w - 2 * S(8), h - 2 * S(8)
    Look.rounded(bb, tx, ty, tw, th, S(16), Look.EDGE)
    Look.rounded(bb, tx + S(2), ty + S(2), tw - S(4), th - S(4), S(14), Look.WHITE)
    Look.cardBack(bb, tx + S(4), ty + S(4), tw - S(8), th - S(8), c, "\u{2713}", nil, keeps)
    local ly = sy + h + S(40)
    local done = self.session.done
    local heading = done > 0 and _("All done for now") or _("Nothing to review")
    Look.text(bb, heading, x + sw / 2, ly, 24, Look.BLACK, { align = "center", bold = true })
    ly = ly + S(44)
    -- the numbers, in three tiles
    if done > 0 then
        local secs = os.time() - self.started
        local kept = done > 0 and floor((done - self.session.again) / done * 100 + 0.5) or 0
        local tiles = {
            { tostring(done), done == 1 and _("card") or _("cards") },
            { kept .. "%", _("remembered") },
            { string.format("%d:%02d", floor(secs / 60), secs % 60), _("minutes") },
        }
        local gap = S(12)
        local tw2 = floor((sw - 2 * pad - 2 * gap) / 3)
        local th2 = S(92)
        for i, t in ipairs(tiles) do
            local bx = x + pad + (i - 1) * (tw2 + gap)
            Look.rounded(bb, bx, ly, tw2, th2, S(16), Look.PANEL)
            Look.text(bb, t[1], bx + tw2 / 2, ly + th2 * 0.42, 28, Look.BLACK, { align = "center", bold = true })
            Look.text(bb, t[2], bx + tw2 / 2, ly + th2 * 0.78, 13, Look.MUTED, { align = "center", max_w = tw2 - S(8) })
        end
        ly = ly + th2 + S(26)
        local streak = Log.streak()
        if streak > 0 then
            Look.text(bb, string.format(streak == 1 and _("%d day in a row") or _("%d days in a row"), streak),
                x + sw / 2, ly, 16, Look.BLACK, { align = "center" })
            ly = ly + S(30)
        end
    end
    if self.comes_back then
        local mins = max(1, floor((self.comes_back - os.time()) / 60 + 0.5))
        Look.text(bb, string.format(_("Cards you are still learning come back in %d min."), mins), x + sw / 2, ly, 15,
            Look.MUTED, { align = "center", max_w = sw - 2 * pad })
    end
    local bw = Look.pillWidth(_("Done"), 18, S(200))
    self:hit(Look.pill(bb, x + floor((sw - bw) / 2), y + sh - S(110), bw, S(56), _("Done"), "accent", nil, 18, keeps),
        function() self:close() end)
end

------------------------------------------------------------------------------
-- Answering
------------------------------------------------------------------------------

function Review:show()
    if self.state ~= "front" then return end
    self.state = "back"
    self.pad_used = self.wpad and self.wpad.strokes > 0 or false
    self:refresh("ui")
end

function Review:grade(g)
    if self.state ~= "back" or not self.item then return end
    local now = os.time()
    local secs = now - (self.shown_at or now)
    local e, it = self.entry, self.item
    local st, undo = self.host:cardsAnswer(it, g, secs, now)
    undo.entry = e
    self.undos[#self.undos + 1] = undo
    if #self.undos > 20 then table.remove(self.undos, 1) end
    self.session:answered(e, st, g, now)
    self:nextCard()
    -- a full flash now and then clears what e-ink leaves behind
    self.turns = (self.turns or 0) + 1
    local flash = not (self.host.colourPanel and self.host:colourPanel()) and self.turns % 8 == 0
    self:refresh(flash and "full" or "ui")
end

function Review:undo()
    local u = table.remove(self.undos)
    if not u then return end
    local now = os.time()
    self.host:cardsUndo(u, now)
    local e = self.session:undo()
    if e then
        local it = self.host:cardsItem(e)
        if it then
            self.entry, self.item = e, it
            self.state, self.shown_at = "front", now
        end
    end
    self:dropPad()
    self:refresh("ui")
end

function Review:onKeyFwd()
    if self.state == "front" then self:show()
    elseif self.state == "back" then self:grade(FSRS.GOOD)
    else self:close() end
end

function Review:onKeyPrev()
    if self.state == "back" then self:grade(FSRS.AGAIN) end
end

function Review:onSwipe(dir)
    if self.state == "front" and (dir == "north" or dir == "west") and not self.wpad then self:show() end
end

------------------------------------------------------------------------------
-- Write first: a pad on the face-down half
------------------------------------------------------------------------------

function Review:togglePad()
    if self.wpad then self:dropPad() else
        self.wpad = { strokes = 0 }
    end
    self:refresh("ui")
end

function Review:dropPad()
    if self.wpad and self.wpad.bb then self.wpad.bb:free() end
    if self.wpad and self.wpad._mask then self.wpad._mask:free() end
    self.wpad, self.pad_used, self._shot = nil, false, nil
    if self._shot_bb then self._shot_bb:free(); self._shot_bb = nil end
end

-- The pad's area: faint lines to write on, and a Clear pill.
function Review:drawPad(bb, box)
    local p = self.wpad
    if not (p.bb and p.w == box.w and p.h == box.h) then
        if p.bb then p.bb:free() end
        if p._mask then p._mask:free(); p._mask = nil end
        p.bb = Blitbuffer.new(box.w, box.h, Blitbuffer.TYPE_BB8)
        p.bb:fill(Blitbuffer.COLOR_WHITE)
        p.w, p.h = box.w, box.h
        p.strokes = 0
    end
    p.x, p.y = box.x, box.y
    Look.rounded(bb, box.x, box.y, box.w, box.h, S(12), Look.TILE)
    Look.rounded(bb, box.x + S(2), box.y + S(2), box.w - S(4), box.h - S(4), S(10), Look.WHITE)
    local line = S(44)
    for ly = box.y + line, box.y + box.h - S(10), line do
        bb:paintRect(box.x + S(16), ly, box.w - S(32), 1, Look.LINE)
    end
    -- what was written, over the lines
    if p.strokes > 0 then bb:colorblitFrom(self:padMask(), box.x, box.y, 0, 0, box.w, box.h, Blitbuffer.COLOR_BLACK) end
    if p.strokes == 0 then
        Look.text(bb, _("Write your answer here, then show the answer."), box.x + box.w / 2, box.y + S(26), 13,
            Look.SOFT, { align = "center", max_w = box.w - S(40) })
    end
    local cw = Look.pillWidth(_("Clear"), 13, S(64))
    self:hit(Look.pill(bb, box.x + box.w - cw - S(10), box.y + S(10), cw, S(30), _("Clear"), "grey", nil, 13), function()
        p.bb:fill(Blitbuffer.COLOR_WHITE)
        if p._mask then p._mask:fill(Blitbuffer.COLOR_BLACK) end
        p.strokes = 0
        self:refresh("ui")
    end)
    self.pad_rect = { x = box.x, y = box.y, w = box.w, h = box.h }
end

-- Shown: what was written and the answer, side by side.
function Review:drawCompare(bb, box, back, keeps)
    local p = self.wpad
    if not back then
        -- (a cover card: the answer is the picture above)
        Look.text(bb, _("Yours"), box.x + S(8), box.y + S(12), 12, Look.MUTED, { bold = true })
        local top = box.y + S(24)
        local bh = box.h - S(26)
        if p and p.bb then
            local RenderImage = require("ui/renderimage")
            local s = min(box.w / p.w, bh / p.h)
            local w2, h2 = max(1, floor(p.w * s)), max(1, floor(p.h * s))
            local small = RenderImage:scaleBlitBuffer(p.bb, w2, h2, false)
            bb:blitFrom(small, box.x + floor((box.w - w2) / 2), top + floor((bh - h2) / 2), 0, 0, w2, h2)
            if small ~= p.bb then small:free() end
        end
        return
    end
    local half = floor((box.w - S(12)) / 2)
    Look.text(bb, _("Yours"), box.x + S(8), box.y + S(12), 12, Look.MUTED, { bold = true })
    Look.text(bb, _("Answer"), box.x + half + S(20), box.y + S(12), 12, Look.MUTED, { bold = true })
    local top = box.y + S(24)
    local bh = box.h - S(26)
    bb:paintRect(box.x + half + S(6), top, 1, bh, Look.LINE)
    if p and p.bb then
        local RenderImage = require("ui/renderimage")
        local s = min(half / p.w, bh / p.h)
        local w2, h2 = max(1, floor(p.w * s)), max(1, floor(p.h * s))
        local small = RenderImage:scaleBlitBuffer(p.bb, w2, h2, false)
        bb:blitFrom(small, box.x + floor((half - w2) / 2), top + floor((bh - h2) / 2), 0, 0, w2, h2)
        if small ~= p.bb then small:free() end
    end
    if back then
        local RenderImage = require("ui/renderimage")
        local s = min(half / back:getWidth(), bh / back:getHeight())
        local w2, h2 = max(1, floor(back:getWidth() * s)), max(1, floor(back:getHeight() * s))
        local small = RenderImage:scaleBlitBuffer(back, w2, h2, false)
        local ax, ay = box.x + half + S(12) + floor((half - w2) / 2), top + floor((bh - h2) / 2)
        bb:blitFrom(small, ax, ay, 0, 0, w2, h2)
        keeps[#keeps + 1] = { ax, ay, w2, h2, 0 }
        if small ~= back then small:free() end
    end
end

local function inPad(self, pos)
    local r = self.pad_rect
    return self.wpad and self.state == "front" and r and pos and pos.x >= r.x and pos.x < r.x + r.w
        and pos.y >= r.y and pos.y < r.y + r.h
end

-- A dot of the pen at (x, y) in the pad.
local function stamp(self, px, py)
    local p = self.wpad
    local r = max(2, S(2))
    local x, y = floor(px - p.x), floor(py - p.y)
    for dy = -r, r do
        local half = floor(math.sqrt(r * r - dy * dy) + 0.5)
        local yy = y + dy
        if yy >= 0 and yy < p.h then
            local x0, x1 = max(0, x - half), min(p.w - 1, x + half)
            if x1 >= x0 then
                p.bb:paintRect(x0, yy, x1 - x0 + 1, 1, Blitbuffer.COLOR_BLACK)
                -- (the mask follows the ink as it goes, so it is never made again)
                p._mask:paintRect(x0, yy, x1 - x0 + 1, 1, Blitbuffer.COLOR_WHITE)
            end
        end
    end
end

-- A line of the pen from the last point to (x, y), drawn on the screen at once.
function Review:padTo(pos)
    local p = self.wpad
    self:padMask()   -- (made once; stamp keeps it up to date)
    local last = p.last
    p.last = { x = pos.x, y = pos.y }
    if not last then
        stamp(self, pos.x, pos.y)
        last = pos
    end
    local dx, dy = pos.x - last.x, pos.y - last.y
    local n = max(1, floor(max(abs(dx), abs(dy)) / max(1, S(1))))
    for i = 1, n do stamp(self, last.x + dx * i / n, last.y + dy * i / n) end
    local r = S(4)
    local x0, y0 = min(last.x, pos.x) - r, min(last.y, pos.y) - r
    local rect = Geom:new{ x = floor(x0), y = floor(y0), w = floor(abs(dx) + 2 * r + 1), h = floor(abs(dy) + 2 * r + 1) }
    -- only this part of the pad is painted again (see paintTo)
    local d = self._pad_dirty
    if d then
        local x1, y1 = max(d.x + d.w, rect.x + rect.w), max(d.y + d.h, rect.y + rect.h)
        d.x, d.y = min(d.x, rect.x), min(d.y, rect.y)
        d.w, d.h = x1 - d.x, y1 - d.y
    else
        self._pad_dirty = { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
    end
    UIManager:setDirty(self, function() return "fast", rect end)
end

function Review:onCdTouch(_, ges)
    if inPad(self, ges.pos) then
        self.wpad.last = nil
        self.wpad.strokes = self.wpad.strokes + 1
        self:padTo(ges.pos)
        -- the first stroke: the whole pad once, without the hint under the ink
        if self.wpad.strokes == 1 then
            self._pad_full = true
            local r = self.pad_rect
            local g = Geom:new{ x = r.x, y = r.y, w = r.w, h = r.h }
            UIManager:setDirty(self, function() return "ui", g end)
        end
        return true
    end
end

function Review:onCdPan(_, ges)
    if self.wpad and self.wpad.last and inPad(self, ges.pos) then self:padTo(ges.pos); return true end
end
Review.onCdHoldPan = Review.onCdPan

function Review:onCdPanRel()
    if self.wpad then self.wpad.last = nil end
    return true
end
Review.onCdHoldRel = Review.onCdPanRel

-- While writing, only the pad is drawn again: the rest of the screen is kept.
function Review:paintTo(bb, x, y)
    local d = self._pad_dirty
    if d and self._shot_bb and self.wpad and self.wpad.bb and not self._pad_full then
        -- a few pen samples: only the part they touched, the screen kept from the
        -- last whole paint under it and the pad's ink over it
        self._pad_dirty = nil
        local p = self.wpad
        local x0, y0 = max(d.x, p.x), max(d.y, p.y)
        local x1, y1 = min(d.x + d.w, p.x + p.w), min(d.y + d.h, p.y + p.h)
        if x1 > x0 and y1 > y0 then
            bb:blitFrom(self._shot_bb, x + x0, y + y0, x0, y0, x1 - x0, y1 - y0)
            bb:colorblitFrom(self:padMask(), x + x0, y + y0, x0 - p.x, y0 - p.y, x1 - x0, y1 - y0,
                Theme.invert() and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK)
        end
        return
    end
    self._pad_dirty, self._pad_full = nil, nil
    Base.paintTo(self, bb, x, y)
    -- kept for the pad's quick redraws
    if self.wpad and self.state == "front" then
        if self._shot_bb and (self._shot_bb:getWidth() ~= self.sw or self._shot_bb:getHeight() ~= self.sh) then
            self._shot_bb:free(); self._shot_bb = nil
        end
        self._shot_bb = self._shot_bb or Blitbuffer.new(self.sw, self.sh, bb:getType())
        self._shot_bb:blitFrom(bb, 0, 0, x, y, self.sw, self.sh)
    elseif self._shot_bb then
        self._shot_bb:free(); self._shot_bb = nil
    end
end

-- The pad's ink as a mask (ink 0xFF, paper 0) for colorblitFrom.
-- Made from the ink once; the pen's stamps then paint both, so a pen sample
-- never copies the whole pad.
function Review:padMask()
    local p = self.wpad
    if not (p._mask and p._mask:getWidth() == p.w and p._mask:getHeight() == p.h) then
        if p._mask then p._mask:free() end
        p._mask = Blitbuffer.new(p.w, p.h, Blitbuffer.TYPE_BB8)
        p._mask:blitFrom(p.bb, 0, 0, 0, 0, p.w, p.h)
        p._mask:invertRect(0, 0, p.w, p.h)
    end
    return p._mask
end

function Review:cleanup()
    self:dropPad()
    if self.on_done then pcall(self.on_done, self.session.done) end
end

return Review
