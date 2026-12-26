--[[
The Cards screen: what is due today across every deck, with one button to
review it all and the last week's study, then the decks, each a fanned stack of
cards with what it has due on its corner. The decks are notebooks, so their
folders are the collections: chips along the top show all decks, the ones with
something due, or one folder's.
]]

local _ = require("ink/l10n")
local Accent = require("ink/accent")
local Base = require("ink/cards/ui/base")
local Deck = require("ink/cards/deck")
local Log = require("ink/cards/log")
local Look = require("ink/cards/look")

local S = Look.S
local floor, max, min = math.floor, math.max, math.min

local Home = Base:extend{
    name = "inkaway_cards_home",
    decks = nil,       -- from host:cardsDecks()
    filter = "all",    -- "all", "due" or a folder (its path below the library)
    page = 1,
}

function Home:setup()
    self.thumbs = {}
    self:load()
end

-- Read the decks again (after a change) and count each one's cards.
function Home:load()
    local now = os.time()
    self.decks = self.host:cardsDecks()
    local total = { due = 0, new = 0, learn = 0, review = 0, decks = 0, cards = 0 }
    self.folders = {}
    local seen = {}
    for _i, d in ipairs(self.decks) do
        d.counts = Deck.counts(d.sum, now)
        d.colour = Look.colour(d.deck and d.deck.color)
        total.due = total.due + d.counts.due
        total.new = total.new + d.counts.new
        total.learn = total.learn + d.counts.learn
        total.review = total.review + d.counts.review
        total.cards = total.cards + (d.sum.n or 0)
        total.decks = total.decks + 1
        if d.folder ~= "" and not seen[d.folder] then
            seen[d.folder] = true
            self.folders[#self.folders + 1] = d.folder
        end
    end
    table.sort(self.folders, function(a, b) return a:lower() < b:lower() end)
    self.total = total
    if self.filter ~= "all" and self.filter ~= "due" and not seen[self.filter] then self.filter = "all" end
    self:freeThumbs()
end

function Home:freeThumbs()
    for k, t in pairs(self.thumbs or {}) do
        if t then t:free() end
        self.thumbs[k] = nil
    end
end

function Home:cleanup()
    self:freeThumbs()
end

-- The decks the chips choose.
function Home:shown()
    local out = {}
    for _i, d in ipairs(self.decks) do
        local f = self.filter
        if f == "all" or (f == "due" and d.counts.due > 0) or f == d.folder then out[#out + 1] = d end
    end
    if self.filter == "due" then
        table.sort(out, function(a, b) return a.counts.due > b.counts.due end)
    end
    return out
end

-- The first card's question, small, for a deck's top card (kept while shown).
function Home:thumbOf(d, w, h)
    local key = d.path .. "|" .. w .. "x" .. h
    if self.thumbs[key] ~= nil then return self.thumbs[key] or nil end
    local img = false
    local first = d.sum.list and d.sum.list[1]
    if first then
        local doc = self.host:cardsDoc(d.path)
        local page = doc and self.host:cardsPage(doc, first.p)
        if page then
            local ok, t = pcall(self.host.cardsThumb, self.host, doc, page, w, h)
            img = ok and t or false
        end
    end
    self.thumbs[key] = img
    return img or nil
end

-- "12 due" or "all done", and the deck's size.
local function deckLine(d)
    local n = d.sum.n or 0
    local cards = n == 1 and _("1 card") or string.format(_("%d cards"), n)
    if n == 0 then return _("Empty") end
    if d.counts.due > 0 then return string.format(_("%d due"), d.counts.due) .. "  \u{00B7}  " .. cards end
    return cards
end

function Home:draw(bb, x, y, keeps)
    local sw, sh, pad = self.sw, self.sh, self.pad
    self:topBar(bb, x, y, _("Cards"), {
        { "+ " .. _("Deck"), function() self.host:cardsNewDeckPrompt(function() self:load(); self:refresh() end) end },
        { nil, function() self.host:cardsGuide() end, icon = "contents" },
    }, nil, keeps)
    local cy = y + self.top_h + pad
    if #self.decks == 0 then return self:drawEmpty(bb, x, cy, keeps) end
    cy = self:drawToday(bb, x, cy, keeps) + S(18)
    -- the collections
    Look.text(bb, _("Collections"), x + pad, cy + S(12), 18, Look.BLACK, { bold = true })
    cy = cy + S(30)
    cy = self:drawChips(bb, x, cy, keeps) + S(14)
    -- the decks
    local wide = sw > sh
    local cols = wide and 4 or 2
    if sw >= S(900) and not wide then cols = 3 end
    local bot = y + sh - S(62)
    local gap = S(18)
    local cell_w = floor((sw - 2 * pad - (cols - 1) * gap) / cols)
    local info_h = S(52)
    local rows, stack_h = Look.fitRows(bot - cy, floor(cell_w * 0.78), info_h, gap, floor(cell_w * 0.5))
    local cell_h = stack_h + info_h
    local per = cols * rows
    local list = self:shown()
    local pages = max(1, math.ceil(#list / per))
    self.page = max(1, min(self.page, pages))
    if #list == 0 then
        Look.text(bb, self.filter == "due" and _("Nothing is due. Well done!") or _("No decks here."),
            x + sw / 2, cy + S(60), 17, Look.MUTED, { align = "center" })
    end
    for slot = 0, per - 1 do
        local d = list[(self.page - 1) * per + slot + 1]
        if not d then break end
        local col, row = slot % cols, floor(slot / cols)
        local tx = x + pad + col * (cell_w + gap)
        local ty = cy + row * (cell_h + gap)
        local band = max(S(24), floor((stack_h - 2 * S(6)) * 0.2))
        local thumb_w = cell_w - S(30)
        local thumb_h = stack_h - band - S(40)
        local thumb = thumb_h > S(20) and self:thumbOf(d, thumb_w, thumb_h) or nil
        Look.stack(bb, tx, ty, cell_w, stack_h, d.colour, d.name, thumb, d.counts.due, keeps)
        local ny = ty + stack_h + S(14)
        Look.text(bb, deckLine(d), tx + S(2), ny, 14, Look.MUTED, { max_w = cell_w })
        -- how much of it is known well
        local n = d.sum.n or 0
        if n > 0 then
            local bw = cell_w - S(4)
            local by = ny + S(16)
            Look.rounded(bb, tx + S(2), by, bw, S(8), S(4), Look.TILE)
            local known = d.counts.mature   -- (known for three weeks or more)
            local fw = floor(bw * known / n)
            if fw >= S(8) then
                Accent.paintBar(bb, tx + S(2), by, fw, S(8))
                if Accent.get().custom then keeps[#keeps + 1] = { tx + S(2), by, fw, S(8), S(4) } end
            end
        end
        self:hit({ x = tx, y = ty, w = cell_w, h = cell_h }, function() self.host:openCardsDeck(d.path, self) end,
            function() self.host:cardsDeckMenu(d.path, function() self:load(); self:refresh() end, self) end)
    end
    self:pager(bb, x, y + sh - S(52), self.page, pages, function(dir)
        self.page = self.page + dir
        self:freeThumbs()
        self:refresh()
    end)
end

-- The panel at the top: today's count and the button for all of it, the
-- streak and the last seven days. Returns where it ends.
function Home:drawToday(bb, x, y, keeps)
    local pad = self.pad
    local w = self.sw - 2 * pad
    local h = S(168)
    local px = x + pad
    local t = self.total
    local now = os.time()
    Look.shadow(bb, px, y, w, h, S(20), S(5))
    Look.rounded(bb, px, y, w, h, S(20), Look.EDGE)
    Look.rounded(bb, px + S(2), y + S(2), w - S(4), h - S(4), S(18), Look.WHITE)
    -- a band down the left in the theme colour
    Accent.paintRounded(bb, px, y, S(18) + S(20), h, S(20))
    if Accent.get().custom then keeps[#keeps + 1] = { px, y, S(18), h, 0 } end
    Look.rect(bb, px + S(18), y + S(2), S(22), h - S(4), Look.WHITE)
    local lx = px + S(40)
    -- the number, and what it is made of
    local big = tostring(t.due)
    local bw = Look.text(bb, big, lx, y + S(48), 44, Look.BLACK, { bold = true })
    Look.text(bb, t.due == 1 and _("card to review today") or _("cards to review today"), lx + bw + S(12), y + S(48), 16,
        Look.MUTED, { max_w = w - bw - S(260) })
    local parts = {}
    if t.new > 0 then parts[#parts + 1] = string.format(_("%d new"), t.new) end
    if t.learn > 0 then parts[#parts + 1] = string.format(_("%d learning"), t.learn) end
    if t.review > 0 then parts[#parts + 1] = string.format(_("%d to review"), t.review) end
    local line = #parts > 0 and table.concat(parts, "  \u{00B7}  ") or _("All caught up")
    Look.text(bb, line, lx, y + S(92), 15, Look.BLACK, { max_w = w - S(260) })
    -- the streak, and the last seven days as bars
    local streak = Log.streak(now)
    local sline = streak > 0 and string.format(streak == 1 and _("%d day in a row") or _("%d days in a row"), streak)
        or _("Start a streak today")
    Look.text(bb, sline, lx, y + S(132), 14, Look.MUTED, { max_w = floor(w * 0.45) })
    local days = Log.lastDays(7, now)
    local most = 1
    for _i, dd in ipairs(days) do most = max(most, dd.n) end
    local bar_w, bar_gap = S(12), S(6)
    local bars_x = px + w - S(24) - 7 * bar_w - 6 * bar_gap
    local base = y + h - S(18)
    local tall = S(34)
    for i, dd in ipairs(days) do
        local bh = dd.n > 0 and max(S(4), floor(tall * dd.n / most)) or S(3)
        local bx = bars_x + (i - 1) * (bar_w + bar_gap)
        if i == 7 then
            Accent.paintRounded(bb, bx, base - bh, bar_w, bh, min(S(4), floor(bh / 2)))
            if Accent.get().custom then keeps[#keeps + 1] = { bx, base - bh, bar_w, bh, 0 } end
        else
            Look.rounded(bb, bx, base - bh, bar_w, bh, min(S(4), floor(bh / 2)), dd.n > 0 and Look.EDGE or Look.LINE)
        end
    end
    -- the button
    local rw = Look.pillWidth(_("Review all"), 17, S(170))
    local rh = S(52)
    local rx, ry = px + w - S(24) - rw, y + S(26)
    if t.due > 0 then
        self:hit(Look.pill(bb, rx, ry, rw, rh, _("Review all"), "accent", nil, 17, keeps),
            function() self.host:cardsStartReview(nil, { from = self }) end)
    else
        self:hit(Look.pill(bb, rx, ry, rw, rh, _("Study ahead"), "grey", nil, 17), function()
            self.host:cardsStartReview(nil, { from = self, cram = true })
        end)
    end
    return y + h
end

-- The collection chips: All decks, Due, then each folder; those that do not
-- fit go behind a "More" chip. Returns where they end.
function Home:drawChips(bb, x, y, keeps)
    local pad = self.pad
    local h = S(38)
    local chips = {
        { label = string.format("%s  %d", _("All decks"), self.total.decks), key = "all" },
        { label = string.format("%s  %d", _("Due"), self:countDue()), key = "due" },
    }
    for _i, f in ipairs(self.folders) do chips[#chips + 1] = { label = f, key = f } end
    local cx = x + pad
    local room = x + self.sw - pad
    local more_w = Look.pillWidth(_("More\u{2026}"), 14, S(70))
    for i, c in ipairs(chips) do
        local w = Look.pillWidth(c.label, 14, S(60))
        local last = i == #chips
        if cx + w > room - (last and 0 or more_w + S(8)) then
            local hidden = {}
            for k = i, #chips do hidden[#hidden + 1] = chips[k] end
            local sel = false
            for _k, hc in ipairs(hidden) do if hc.key == self.filter then sel = true end end
            local r = Look.pill(bb, cx, y, more_w, h, _("More\u{2026}"), sel and "accent" or "outline", nil, 14, keeps)
            self:hit(r, function() self:chooseFolder(hidden) end)
            break
        end
        local on = c.key == self.filter
        local r = Look.pill(bb, cx, y, w, h, c.label, on and "accent" or "outline", nil, 14, keeps)
        self:hit(r, function() self.filter = c.key; self.page = 1; self:freeThumbs(); self:refresh() end)
        cx = cx + w + S(8)
    end
    return y + h
end

function Home:countDue()
    local n = 0
    for _i, d in ipairs(self.decks) do if d.counts.due > 0 then n = n + 1 end end
    return n
end

-- The folders that did not fit, in a list.
function Home:chooseFolder(chips)
    self.host:cardsPickFrom(_("Collections"), chips, function(c)
        self.filter = c.key
        self.page = 1
        self:freeThumbs()
        self:refresh()
    end)
end

-- No deck yet: a stack of blank cards and how to start.
function Home:drawEmpty(bb, x, y, keeps)
    local sw, sh = self.sw, self.sh
    local w = floor(min(sw, sh) * 0.5)
    local h = floor(w * 0.75)
    local sx = x + floor((sw - w) / 2)
    local sy = y + floor((sh - y) * 0.12)
    Look.stack(bb, sx, sy, w, h, Look.colour(nil), _("Flashcards"), nil, 0, keeps)
    local ty = sy + h + S(40)
    Look.text(bb, _("No flashcards yet"), x + sw / 2, ty, 22, Look.BLACK, { align = "center", bold = true })
    local tw = floor(sw * 0.8)
    local th = Look.textBox(bb,
        _("Lasso some writing on any page and choose Make card. Or start a deck and write cards on flashcard paper: the question on the top half, the answer below. In a book, select a passage and choose Flashcard."),
        x + floor((sw - tw) / 2), ty + S(28), tw, S(160), 15, Look.MUTED, { align = "center" })
    local bw = Look.pillWidth(_("New deck"), 17, S(180))
    self:hit(Look.pill(bb, x + floor((sw - bw) / 2), ty + S(40) + th, bw, S(52), _("New deck"), "accent", nil, 17, keeps),
        function() self.host:cardsNewDeckPrompt(function() self:load(); self:refresh() end) end)
end

function Home:onSwipe(dir)
    if dir == "west" then self.page = self.page + 1; self:freeThumbs(); self:refresh()
    elseif dir == "east" and self.page > 1 then self.page = self.page - 1; self:freeThumbs(); self:refresh() end
end
function Home:onKeyFwd() self:onSwipe("west") end
function Home:onKeyPrev() self:onSwipe("east") end

-- Back again from a deck or a review: counts may have changed.
function Home:reload()
    self:load()
    self:refresh()
end

return Home
