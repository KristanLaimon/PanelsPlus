--[[
One deck: its stack and what it holds (new, learning, to review, known well),
how much was remembered, the reviews of the coming week, the buttons to review
or study it, and every card in it as a small card. A tap on one shows it whole
with what can be done with it: edit it (its page in the notebook), go to where
it came from, pause it, start it again, hide parts of it, ask it both ways, or
delete it.
]]

local _ = require("ink/l10n")
local Accent = require("ink/accent")
local Base = require("ink/cards/ui/base")
local Deck = require("ink/cards/deck")
local Look = require("ink/cards/look")
local UIManager = require("ui/uimanager")

local S = Look.S
local floor, max, min = math.floor, math.max, math.min

local DeckView = Base:extend{
    name = "inkaway_cards_deck",
    path = nil,
    filter = "all",
    page = 1,
    preview = nil,     -- the card page shown whole, or nil
}

function DeckView:setup()
    self.thumbs = {}
    self:load()
end

function DeckView:load()
    self.doc = self.host:cardsDoc(self.path)
    self:freeThumbs()
    if not self.doc then return end
    local nb = self.doc.nb
    self.colour = self.host:cardsColour(nb.deck)
    self.name = require("ink/storage").stem(self.path)
    self.sum = Deck.summary(nb) or { list = {}, n = 0 }
    self.counts = Deck.counts(self.sum, os.time())
    -- each card page with what its questions say about it
    local now = os.time()
    local day_end = Deck.dayEnd(now)
    self.cards = {}
    local by_page = {}
    for _i, it in ipairs(Deck.items(nb)) do
        local c = by_page[it.page]
        if not c then
            c = { page = it.page, index = it.index, keys = {}, due = nil, new = true, lapses = 0, sus = it.sus }
            by_page[it.page] = c
            self.cards[#self.cards + 1] = c
        end
        c.keys[#c.keys + 1] = it.key
        local s = it.state
        if s.st ~= "new" then
            c.new = false
            if not c.due or (s.due or 0) < c.due then c.due = s.due end
            if s.st == "learn" or s.st == "relearn" then c.learning = true end
        end
        c.lapses = c.lapses + (s.lapses or 0)
        c.stab = max(c.stab or 0, s.s or 0)
    end
    -- the drafts: card pages whose question is not written yet
    for _i, cp in ipairs(Deck.cardPages(nb)) do
        if not by_page[cp.page] and #(cp.page.ops or {}) > 0 then
            self.cards[#self.cards + 1] = { page = cp.page, index = cp.index, keys = {}, draft = true }
        end
    end
    table.sort(self.cards, function(a, b) return a.index < b.index end)
    for _i, c in ipairs(self.cards) do c.is_due = not c.sus and not c.draft and not c.new and (c.due or 0) < day_end end
end

function DeckView:freeThumbs()
    for k, t in pairs(self.thumbs or {}) do
        if t then t:free() end
        self.thumbs[k] = nil
    end
    self.pending_thumbs = nil
end

function DeckView:cleanup()
    if self._fill then UIManager:unschedule(self._fill); self._fill = nil end
    self:freeThumbs()
end

function DeckView:shown()
    local out = {}
    for _i, c in ipairs(self.cards or {}) do
        local f = self.filter
        if f == "all" or (f == "due" and c.is_due) or (f == "new" and c.new and not c.sus and not c.draft)
            or (f == "paused" and c.sus) or (f == "hard" and (c.lapses or 0) >= 2) then
            out[#out + 1] = c
        end
    end
    if self.filter == "hard" then table.sort(out, function(a, b) return a.lapses > b.lapses end) end
    return out
end

-- When a card comes back, in words: "new", "due", "in 3 d", "paused".
local function when(c, now)
    if c.draft then return _("No question yet") end
    if c.sus then return _("Paused") end
    if c.new then return _("New") end
    local d = (c.due or now) - now
    if d <= 0 or c.is_due then return _("Due") end
    if d < 3600 then return string.format(_("in %d min"), max(1, floor(d / 60))) end
    if d < 86400 then return string.format(_("in %d h"), floor(d / 3600)) end
    if d < 86400 * 60 then return string.format(_("in %d d"), floor(d / 86400 + 0.5)) end
    if d < 86400 * 365 then return string.format(_("in %d mo"), floor(d / (86400 * 30) + 0.5)) end
    return string.format(_("in %.1f y"), d / (86400 * 365))
end
DeckView.when = when

-- A card's small picture. One already in the cache folder is shown at once; one
-- that has to be drawn is left blank, and drawn after the screen is up (fillThumbs),
-- so a deck opens without waiting for every card on the page to be drawn.
-- `rect`: where it goes, to show it there when it is ready.
function DeckView:thumbOf(c, w, h, rect)
    local key = tostring(c.page.id) .. "|" .. w .. "x" .. h .. "|" .. tostring(c.page.modified)
    if self.thumbs[key] ~= nil then return self.thumbs[key] or nil end
    local ok, t = pcall(self.host.cardsThumb, self.host, self.doc, c.page, w, h, true)
    if ok and t then
        self.thumbs[key] = t
        return t
    end
    self.pending_thumbs = self.pending_thumbs or {}
    if not self.pending_thumbs[key] then
        self._pending_n = (self._pending_n or 0) + 1
        self.pending_thumbs[key] = { c = c, w = w, h = h, rect = rect, n = self._pending_n }
    end
    return nil
end

-- Draw the waiting pictures a few at a time (as many as fit in a short while), and
-- show each batch where its cards are, until none is left.
local FILL_BUDGET = 0.12   -- seconds of drawing between two screen updates
function DeckView:fillThumbs()
    self._fill = nil
    local list = self.pending_thumbs
    if not list or not next(list) then return end
    local t0 = os.clock()
    local area
    -- (in the order they are on the screen)
    local order = {}
    for key, e in pairs(list) do order[#order + 1] = { key = key, e = e } end
    table.sort(order, function(a, b) return a.e.n < b.e.n end)
    for _i, o in ipairs(order) do
        local key, e = o.key, o.e
        list[key] = nil
        local ok, t = pcall(self.host.cardsThumb, self.host, self.doc, e.c.page, e.w, e.h)
        self.thumbs[key] = ok and t or false
        local r = e.rect
        if r then
            if area then
                local x1, y1 = max(area.x + area.w, r.x + r.w), max(area.y + area.h, r.y + r.h)
                area.x, area.y = min(area.x, r.x), min(area.y, r.y)
                area.w, area.h = x1 - area.x, y1 - area.y
            else
                area = { x = r.x, y = r.y, w = r.w, h = r.h }
            end
        end
        if os.clock() - t0 > FILL_BUDGET then break end
    end
    if area then
        local Geom = require("ui/geometry")
        local g = Geom:new(area)
        UIManager:setDirty(self, function() return "ui", g end)
    else
        self:refresh()
    end
end

-- After a paint that left pictures blank: draw them next.
function DeckView:paintTo(bb, x, y)
    Base.paintTo(self, bb, x, y)
    if self.pending_thumbs and next(self.pending_thumbs) and not self._fill then
        self._fill = function() self:fillThumbs() end
        UIManager:scheduleIn(0.05, self._fill)
    end
end

function DeckView:draw(bb, x, y, keeps)
    if not self.doc then
        self:topBar(bb, x, y, _("Deck"), nil, function() self:goBack() end, keeps)
        Look.text(bb, _("Could not open that deck."), x + self.sw / 2, y + self.sh / 2, 17, Look.MUTED, { align = "center" })
        return
    end
    if self.preview then return self:drawPreview(bb, x, y, keeps) end
    local sw, sh, pad = self.sw, self.sh, self.pad
    local folder = require("ink/storage").baseName(require("ink/storage").dirName(self.path))
    self:topBar(bb, x, y, self.name, {
        { nil, function() self.host:cardsDeckMenu(self.path, function(p) self:deckChanged(p) end, self) end, icon = "menu" },
    }, function() self:goBack() end, keeps, folder)
    local cy = y + self.top_h + pad
    -- the stack and the numbers
    local wide = sw > sh
    local stack_w = floor((sw - 2 * pad) * (wide and 0.28 or 0.38))
    local stack_h = floor(stack_w * 0.8)
    local first = self.cards[1]
    local band = max(S(24), floor((stack_h - S(12)) * 0.2))
    local thumb = first and self:thumbOf(first, stack_w - S(30), stack_h - band - S(40),
        { x = x + pad, y = cy, w = stack_w, h = stack_h }) or nil
    Look.stack(bb, x + pad, cy, stack_w, stack_h, self.colour, self.name, thumb, self.counts.due, keeps)
    local gx = x + pad + stack_w + S(20)
    local gw = sw - pad - gx + x
    local tile_gap = S(10)
    -- (on a wide screen the four numbers go in one row, the week ahead under them)
    local per_row = wide and 4 or 2
    local tw = floor((gw - (per_row - 1) * tile_gap) / per_row)
    local th = wide and floor(stack_h * 0.42) or floor((stack_h - tile_gap) / 2)
    local stats = {
        { self.counts.fresh, _("New") },
        { self.counts.learn, _("Learning") },
        { self.counts.review, _("To review") },
        { self.counts.mature, _("Known well") },
    }
    for i, st in ipairs(stats) do
        local col, row = (i - 1) % per_row, floor((i - 1) / per_row)
        local tx, ty = gx + col * (tw + tile_gap), cy + row * (th + tile_gap)
        Look.rounded(bb, tx, ty, tw, th, S(14), Look.PANEL)
        Look.text(bb, tostring(st[1]), tx + S(14), ty + th * 0.42, th > S(70) and 30 or 22, Look.BLACK, { bold = true })
        Look.text(bb, st[2], tx + S(14), ty + th * 0.78, 13, Look.MUTED, { max_w = tw - S(20) })
    end
    if wide then self:drawForecast(bb, gx, cy + th + S(10), gw, keeps) end
    cy = cy + stack_h + S(16)
    -- remembered, and the week ahead
    local Log = require("ink/cards/log")
    local ret = Log.retention(30)
    local note = {}
    if ret then note[#note + 1] = string.format(_("Remembered %d%% of reviews (30 days)"), floor(ret * 100 + 0.5)) end
    if self.counts.paused > 0 then note[#note + 1] = string.format(_("%d paused"), self.counts.paused) end
    if #note > 0 then
        Look.text(bb, table.concat(note, "  \u{00B7}  "), x + pad, cy + S(8), 14, Look.MUTED, { max_w = sw - 2 * pad })
        cy = cy + S(24)
    end
    if not wide then cy = self:drawForecast(bb, x + pad, cy, sw - 2 * pad, keeps) + S(14) end
    -- the buttons
    local bh = S(50)
    local rw = floor((sw - 2 * pad - 2 * S(10)) * 0.44)
    local ow = floor((sw - 2 * pad - 2 * S(10) - rw) / 2)
    local due = self.counts.due
    if due > 0 then
        self:hit(self:iconPill(bb, x + pad, cy, rw, bh, "refresh", string.format(_("Review %d"), due), "accent", 17, keeps),
            function() self.host:cardsStartReview({ self.path }, { from = self }) end)
    else
        self:hit(self:iconPill(bb, x + pad, cy, rw, bh, "check", _("All done today"), "grey", 16), function()
            self.host:showNotice(self.counts.next and _("Nothing is due. Study all goes through every card anyway.")
                or _("Nothing is due."))
        end)
    end
    self:hit(self:iconPill(bb, x + pad + rw + S(10), cy, ow, bh, "overview", _("Study all"), "outline", 16), function()
        self.host:cardsStartReview({ self.path }, { from = self, cram = true })
    end)
    self:hit(self:iconPill(bb, x + pad + rw + ow + S(20), cy, ow, bh, "addcard", _("Card"), "outline", 16), function()
        self.host:cardsWriteNew(self.path)
    end)
    cy = cy + bh + S(16)
    -- the filters
    local chips = { { "all", _("All") }, { "due", _("Due") }, { "new", _("New") }, { "paused", _("Paused") },
        { "hard", _("Struggling") } }
    local cx = x + pad
    for _i, ch in ipairs(chips) do
        local w = Look.pillWidth(ch[2], 14, S(56))
        if cx + w > x + sw - pad then break end
        local on = self.filter == ch[1]
        self:hit(Look.pill(bb, cx, cy, w, S(36), ch[2], on and "accent" or "outline", nil, 14, keeps), function()
            self.filter = ch[1]; self.page = 1; self:freeThumbs(); self:refresh()
        end)
        cx = cx + w + S(8)
    end
    cy = cy + S(36) + S(14)
    -- the cards
    local cols = wide and 4 or 3
    local gap = S(12)
    local cw = floor((sw - 2 * pad - (cols - 1) * gap) / cols)
    local label_h = S(24)
    local bot = y + sh - S(62)
    local rows, ch_ = Look.fitRows(bot - cy, floor(cw * 0.62), label_h, gap, floor(cw * 0.45))
    local per = rows * cols
    local list = self:shown()
    local pages = max(1, math.ceil(#list / per))
    self.page = max(1, min(self.page, pages))
    if #list == 0 then
        Look.text(bb, #self.cards == 0 and _("No cards yet. Tap + Card to write one.") or _("No cards here."),
            x + sw / 2, cy + S(50), 16, Look.MUTED, { align = "center", max_w = sw - 2 * pad })
    end
    local now = os.time()
    for slot = 0, per - 1 do
        local c = list[(self.page - 1) * per + slot + 1]
        if not c then break end
        local col, row = slot % cols, floor(slot / cols)
        local tx = x + pad + col * (cw + gap)
        local ty = cy + row * (ch_ + label_h + gap)
        local band_h = max(S(14), floor(ch_ * 0.14))
        local img = self:thumbOf(c, cw - S(10), ch_ - band_h - S(10), { x = tx, y = ty, w = cw, h = ch_ })
        Look.card(bb, tx, ty, cw, ch_, { c = self.colour, front = img, flat = true, band_h = band_h,
            radius = S(10), border = max(1, S(1)), keeps = keeps })
        if c.sus then
            -- a paused card is faded
            bb:lightenRect(tx + S(2), ty + band_h, cw - S(4), ch_ - band_h - S(2), 0.55)
        end
        local w = when(c, now)
        local col_txt = (c.is_due or c.new) and Look.BLACK or Look.MUTED
        Look.text(bb, w, tx + S(4), ty + ch_ + label_h / 2 + S(2), 13, col_txt, { bold = c.is_due, max_w = cw - S(8) })
        self:hit({ x = tx, y = ty, w = cw, h = ch_ + label_h }, function() self.preview = c; self:refresh() end)
    end
    self:pager(bb, x, y + sh - S(52), self.page, pages, function(dir)
        self.page = self.page + dir
        self:freeThumbs()
        self:refresh()
    end)
end

-- The reviews of the next seven days as bars, today first. Returns where it ends.
function DeckView:drawForecast(bb, x, y, w, keeps)
    local fc = Deck.forecast(self.sum, os.time(), 7)
    local most = 1
    for _i, n in ipairs(fc) do most = max(most, n) end
    local h = S(54)
    Look.text(bb, _("Coming up"), x, y + S(10), 13, Look.MUTED)
    local bx0 = x + S(110)
    local slot = floor((w - S(110)) / 7)
    local bw = min(S(26), slot - S(10))
    local base = y + h - S(16)
    for i, n in ipairs(fc) do
        local bh = n > 0 and max(S(4), floor((h - S(26)) * n / most)) or S(2)
        local bx = bx0 + (i - 1) * slot + floor((slot - bw) / 2)
        if i == 1 and n > 0 then
            Accent.paintRounded(bb, bx, base - bh, bw, bh, min(S(5), floor(bh / 2)))
            if Accent.get().custom then keeps[#keeps + 1] = { bx, base - bh, bw, bh, 0 } end
        else
            Look.rounded(bb, bx, base - bh, bw, bh, min(S(5), floor(bh / 2)), n > 0 and Look.EDGE or Look.LINE)
        end
        local lab = i == 1 and _("Today") or (i == 2 and "+1" or ("+" .. (i - 1)))
        Look.text(bb, n > 0 and (tostring(n)) or "", bx + bw / 2, base - bh - S(9), 11, Look.MUTED, { align = "center" })
        Look.text(bb, lab, bx + bw / 2, base + S(9), 11, Look.MUTED, { align = "center", max_w = slot })
    end
    return y + h
end

------------------------------------------------------------------------------
-- One card, whole
------------------------------------------------------------------------------

function DeckView:drawPreview(bb, x, y, keeps)
    local c = self.preview
    local sw, sh, pad = self.sw, self.sh, self.pad
    local page = c.page
    local now = os.time()
    local card = type(page.card) == "table" and page.card or {}
    local title = string.format(_("Card %d of %d"), self:indexOf(c), #self.cards)
    self:topBar(bb, x, y, title, nil, function() self.preview = nil; self:refresh() end, keeps)
    -- the card
    local bar_h = S(132)
    local ch = sh - self.top_h - bar_h - 3 * pad
    local cw = sw - 2 * pad
    -- as wide as the card's shape allows
    local nb = self.doc.nb
    local aspect = (nb.h + Look.bandHeight(ch) * 2) / nb.w
    if ch / cw > aspect then ch = floor(cw * aspect) end
    local cx = x + floor((sw - cw) / 2)
    local cy = y + self.top_h + pad
    local band = Look.bandHeight(ch)
    local face_h = floor((ch - band - S(20)) / 2)
    local front, back, scale = self.host:cardsFaces(self.doc, page, cw - S(20), face_h)
    local tag = c.draft and _("Draft") or when(c, now)
    local src_label = self.host:cardsSourceLabel(card.src)
    local out = Look.card(bb, cx, cy, cw, ch, { c = self.colour, title = self.name, tag = tag, front = front, back = back,
        keeps = keeps, foot = { left = src_label and ("\u{2197} " .. src_label) or nil,
            right = card.rev and _("Asked both ways") or nil } })
    -- the hidden parts, framed
    if card.kind == "cover" and type(card.masks) == "table" and out.front and scale then
        for _i, m in ipairs(card.masks) do
            local mx = out.front.ox + floor(m.x * scale)
            local my = out.front.oy + floor(m.y * scale)
            Look.mask(bb, mx, my, max(4, floor(m.w * scale)), max(4, floor(m.h * scale)), false, self.colour)
        end
    end
    if out.foot_left and card.src then
        self:hit(out.foot_left, function() self.host:cardsGoSource(card.src, self.path) end)
    end
    -- what can be done with it
    local by = y + sh - bar_h - pad
    local cols = 3
    local gap = S(10)
    local bw = floor((sw - 2 * pad - (cols - 1) * gap) / cols)
    local bh = S(52)
    local acts = {
        { _("Edit"), function() self.host:cardsEdit(self.path, page.id) end },
        { card.sus and _("Resume") or _("Pause"), function()
            self.host:cardsSetPaused(self.doc, page, not card.sus); self:afterChange(true) end },
        { _("Hide parts\u{2026}"), function()
            self.host:cardsCoverEdit(self.path, page.id, function() self:afterChange(true) end) end },
        { card.rev and _("Ask one way") or _("Ask both ways"), function()
            self.host:cardsSetBothWays(self.doc, page, not card.rev); self:afterChange(true) end },
        { _("Start again"), function()
            self.host:cardsResetAsk(self.doc, page, function() self:afterChange(true) end) end },
        { _("Delete\u{2026}"), function()
            self.host:cardsDeleteAsk(self.doc, page, function() self.preview = nil; self:afterChange() end) end },
    }
    if card.kind == "cover" or card.hid then table.remove(acts, 4) end
    for i, a in ipairs(acts) do
        local col, row = (i - 1) % cols, floor((i - 1) / cols)
        local r = Look.pill(bb, x + pad + col * (bw + gap), by + row * (bh + gap), bw, bh, a[1],
            i == 1 and "accent" or "outline", nil, 15, keeps)
        self:hit(r, a[2])
    end
end

-- After the deck's menu: `p` its new path, or false when it was deleted.
function DeckView:deckChanged(p)
    if p == false then
        if self.parent_screen and self.parent_screen.reload then self.parent_screen:reload() end
        return self:close()
    end
    if p then self.path = p end
    self:afterChange()
end

function DeckView:indexOf(c)
    for i, x in ipairs(self.cards) do if x == c then return i end end
    return 0
end

-- Something changed: read the deck again, keep the card shown if it still is.
function DeckView:afterChange(keep_preview)
    local id = keep_preview and self.preview and self.preview.page.id
    self:load()
    self.preview = nil
    if id then
        for _i, c in ipairs(self.cards or {}) do if c.page.id == id then self.preview = c end end
    end
    if self.parent_screen and self.parent_screen.reload then self.parent_screen:reload() end
    self:refresh()
end

function DeckView:goBack()
    if self.preview then self.preview = nil; self:refresh(); return end
    self:close()
end

function DeckView:onSwipe(dir)
    if self.preview then
        -- the next or previous card
        local i = self:indexOf(self.preview)
        local n = dir == "west" and i + 1 or (dir == "east" and i - 1 or i)
        if self.cards[n] then self.preview = self.cards[n]; self:refresh() end
        return
    end
    if dir == "west" then self.page = self.page + 1; self:freeThumbs(); self:refresh()
    elseif dir == "east" and self.page > 1 then self.page = self.page - 1; self:freeThumbs(); self:refresh() end
end
function DeckView:onKeyFwd() self:onSwipe("west") end
function DeckView:onKeyPrev() self:onSwipe("east") end

function DeckView:reload()
    self:load()
    if self.preview then
        local id = self.preview.page.id
        self.preview = nil
        for _i, c in ipairs(self.cards or {}) do if c.page.id == id then self.preview = c end end
    end
    self:refresh()
end

return DeckView
