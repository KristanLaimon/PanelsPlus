--[[
Hiding parts of a card (a cover card, as Anki's image occlusion): the card's
question side large, and a box dragged over each part to hide; a tap on a box
takes it away. Saved, the card asks the boxes; with none left, it asks its
question side as before.

Each box starts as a question of its own. Holding a box opens a small list of
groups: boxes that share a group are hidden and shown together and count as one
question, so a diagram whose parts belong together can be asked as a whole. The
boxes of a group are numbered alike -- the number is the group's place among the
groups, 1..n, not something a group keeps: a group is kept by an id of its own,
which never changes, so what it knows stays with it (see Deck.groupsOf). A box
moved to another group follows that group. "Join into 1 question" puts every box
in one group in a single tap.

In review the group asked is covered in the deck's colour, the others shown
("One at a time") or covered in grey ("Hide all").
]]

local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local _ = require("ink/l10n")
local Base = require("ink/cards/ui/base")
local Look = require("ink/cards/look")

local S = Look.S
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local Cover = Base:extend{
    name = "inkaway_cards_cover",
    wants_pan = true,
    no_hold_tap = true,
    doc = nil,
    page = nil,
    on_saved = nil,     -- function() once saved
    on_cancel = nil,    -- function() when left without saving
}

function Cover:setup()
    local card = type(self.page.card) == "table" and self.page.card or {}
    self.rects = {}
    for _i, m in ipairs(card.masks or {}) do
        -- `g` is the group: parts sharing one are asked together, as one question
        self.rects[#self.rects + 1] = { x = m.x, y = m.y, w = m.w, h = m.h, id = m.id, g = m.g or m.id }
    end
    self.mode = card.mode == "all" and "all" or "one"
    self.history = {}
    self.colour = self.host:cardsColour(self.doc.nb.deck)
    -- The title bar carries a second line of help here (how to group), so it is
    -- taller than elsewhere. Only this screen, not Base:topBar's callers.
    self.top_h = S(100)
end

-- Page rect to screen rect, and back.
function Cover:toScreen(r)
    local f = self.face
    return { x = f.ox + floor(r.x * f.s), y = f.oy + floor(r.y * f.s), w = max(4, floor(r.w * f.s)),
        h = max(4, floor(r.h * f.s)) }
end
function Cover:toPage(r)
    local f = self.face
    return { x = (r.x - f.ox) / f.s, y = (r.y - f.oy) / f.s, w = r.w / f.s, h = r.h / f.s }
end

function Cover:draw(bb, x, y, keeps)
    local sw, sh, pad = self.sw, self.sh, self.pad
    local acts = {}
    if #self.history > 0 then acts[1] = { nil, function() self:undo() end, icon = "undo" } end
    local room = self:topBar(bb, x, y, _("Hide parts"), acts, function() self:cancel() end, keeps,
        _("Drag over what to hide. Tap a part to take it away."))
    -- The help lines under the title: how grouping works, and what moving a part
    -- does to what it is asked on. topBar drew the title and the first line; these
    -- start at the same x, which is the left padding plus the back arrow's box
    -- (topBar does x + pad + S(42) when it draws a back arrow), and step down a
    -- line each from the same first line.
    local help_x = x + pad + S(42)
    local help_y = y + self.top_h / 2 + S(13) + S(19)
    Look.text(bb, _("Hold to group. Parts with the same number are one question."),
        help_x, help_y, 12, Look.MUTED, { max_w = room })
    Look.text(bb, _("Memory goes with the group: a moved part takes the new group's."),
        help_x, help_y + S(20), 12, Look.MUTED, { max_w = room })
    local bar_h = S(150)
    local top = y + self.top_h + pad
    local area_h = sh - self.top_h - bar_h - 2 * pad
    local area_w = sw - 2 * pad
    local front, _b, scale = self.host:cardsFaces(self.doc, self.page, area_w, area_h)
    if not front then
        Look.text(bb, _("Could not draw this card."), x + sw / 2, top + area_h / 2, 16, Look.MUTED, { align = "center" })
        return
    end
    -- the question side on a card-like panel
    local fw, fh = front:getWidth(), front:getHeight()
    local fx, fy = x + floor((sw - fw) / 2), top + floor((area_h - fh) / 2)
    Look.shadow(bb, fx - S(8), fy - S(8), fw + S(16), fh + S(16), S(14), S(5))
    Look.rounded(bb, fx - S(8), fy - S(8), fw + S(16), fh + S(16), S(14), Look.EDGE)
    Look.rounded(bb, fx - S(6), fy - S(6), fw + S(12), fh + S(12), S(12), Look.WHITE)
    bb:blitFrom(front, fx, fy, 0, 0, fw, fh)
    keeps[#keeps + 1] = { fx, fy, fw, fh, 0 }
    self.face = { ox = fx, oy = fy, s = scale, w = fw, h = fh }
    -- The parts, marked with their group: parts sharing a group are asked as one
    -- question. Tap a part to take it away; hold it to move it to a group.
    --
    -- The number shown is the group's place among the groups (1..n), as the part
    -- numbers were places, not ids: a group keeps its own id for what it knows, so
    -- no id has to move when one is taken away.
    local numbers = self:groupNumbers()
    local group_count = self:groupCount()
    for i, r in ipairs(self.rects) do
        local s = self:toScreen(r)
        Look.mask(bb, s.x, s.y, s.w, s.h, true, self.colour, keeps)
        -- The number only says something when there is more than one group.
        local gnum = numbers[tonumber(r.g)]
        if group_count > 1 and gnum then
            -- Same disc and glyph size as the numbered parts always had: the
            -- radius is scaled for the screen, the font size is not (S() on the
            -- point size would blow it up on a high-DPI screen).
            local r_disc = S(9)
            local cap = floor(min(s.w, s.h) / 2)
            if cap < r_disc then r_disc = cap end
            if r_disc >= S(5) then
                -- At the part's top-left corner, as the part numbers were.
                local cx = s.x + r_disc
                local cy = s.y + r_disc
                Look.disc(bb, cx, cy, r_disc, Look.WHITE)
                Look.text(bb, tostring(gnum), cx, cy, 10, Look.BLACK, { align = "center" })
            end
        end
        self:hit(s, function() self:remove(i) end, function() self:askGroup(i) end)
    end
    if self.drag then
        local d = self.drag
        local r = { x = min(d.x0, d.x1), y = min(d.y0, d.y1), w = abs(d.x1 - d.x0), h = abs(d.y1 - d.y0) }
        bb:paintBorder(r.x, r.y, max(2, r.w), max(2, r.h), max(2, S(2)), Look.BLACK, S(4))
    end
    -- the choices
    local by = y + sh - bar_h
    local seg_h = S(48)
    local half = floor((sw - 2 * pad - S(8)) / 2)
    local modes = { { "one", _("One at a time") }, { "all", _("Hide all, ask one") } }
    for i, m in ipairs(modes) do
        local on = self.mode == m[1]
        self:hit(Look.pill(bb, x + pad + (i - 1) * (half + S(8)), by, half, seg_h, m[2], on and "accent" or "outline",
            nil, 15, keeps), function() self.mode = m[1]; self:refresh() end)
    end
    local note = self.mode == "one" and _("Each part is asked on its own; the others stay shown.")
        or _("Every part stays hidden; one is asked at a time.")
    Look.text(bb, note, x + sw / 2, by + seg_h + S(16), 12, Look.MUTED, { align = "center", max_w = sw - 2 * pad })
    local bh = S(52)
    local yb = y + sh - bh - S(14)
    local gap = S(10)
    -- One button puts every part in a single group, so a card drawn with many
    -- parts asks one question without holding each part in turn.
    if group_count > 1 then
        local w3 = floor((sw - 2 * pad - 2 * gap) / 3)
        self:hit(Look.pill(bb, x + pad, yb, w3, bh, _("Cancel"), "outline", nil, 16),
            function() self:cancel() end)
        self:hit(Look.pill(bb, x + pad + w3 + gap, yb, w3, bh, _("Join into 1 question"), "outline", nil, 14),
            function() self:joinAll() end)
        self:hit(Look.pill(bb, x + pad + 2 * (w3 + gap), yb, w3, bh,
            string.format(_("Save %d questions"), group_count), "accent", nil, 14, keeps),
            function() self:save() end)
        return
    end
    local bw = floor((sw - 2 * pad - S(12)) / 2)
    self:hit(Look.pill(bb, x + pad, yb, bw, bh, _("Cancel"), "outline", nil, 16), function() self:cancel() end)
    local save
    if #self.rects == 0 then
        save = _("Save")
    else
        save = _("Save as 1 question")
    end
    self:hit(Look.pill(bb, x + pad + bw + S(12), yb, bw, bh, save, "accent", nil, 16, keeps),
        function() self:save() end)
end

-- What group `g` knows: its own state, the one every part of it shares. A part
-- with no group yet is a question of its own, which is what the card asks for it.
local function groupState(self, g)
    local Deck = require("ink/cards/deck")
    return Deck.stateOf(self.page, "g" .. tostring(g))
end

-- Do groups `a` and `b` know the same thing? Two gaps between answers that are
-- close enough not to be worth telling anyone about count as the same.
local function sameState(a, b)
    if a.st ~= b.st then return false end
    if a.st == "new" then return true end
    local da, db = a.due or 0, b.due or 0
    return math.abs(da - db) < 60 and (a.reps or 0) == (b.reps or 0)
end

-- How many questions this card asks (one per group).
function Cover:groupCount()
    local seen, n = {}, 0
    for i, r in ipairs(self.rects) do
        local g = tonumber(r.g) or -i      -- a part with no group yet stands alone
        if not seen[g] then seen[g] = true; n = n + 1 end
    end
    return n
end

-- The distinct groups, by their ids: a group made later has a higher id than one
-- made before, so this is the order a person reads them in, and the order the
-- review screen names them (Deck.groupsOf).
function Cover:groupList()
    local seen, out = {}, {}
    for i, r in ipairs(self.rects) do
        local g = tonumber(r.g) or -i
        if not seen[g] then seen[g] = true; out[#out + 1] = g end
    end
    table.sort(out, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na and nb then return na < nb end
        if na then return true end
        if nb then return false end
        return tostring(a) < tostring(b)
    end)
    return out
end

-- The number each group is read as: its id mapped to its place in the order the
-- groups appear (1, 2, ...), so taking one away leaves no gap to look at while the
-- ids, which are what a group's memory is kept under, stay as they are.
function Cover:groupNumbers()
    local map = {}
    for n, g in ipairs(self:groupList()) do map[g] = n end
    return map
end

-- Put every part in one group: the card then asks a single question.
function Cover:joinAll()
    if #self.rects < 2 then return end
    local g = self.rects[1] and self.rects[1].g or 1
    for _, r in ipairs(self.rects) do r.g = g end
    self:refresh()
end

-- Put part `i` in another group. Choosing an existing one merges it there;
-- starting a new one leaves it as a question of its own. The choice is Ink Away's
-- own sheet (see ink/view/sheetkit.lua), the one the other Cards screens open,
-- not KOReader's dialog.
function Cover:askGroup(i)
    local r = self.rects[i]
    if not r then return end
    local groups = self:groupList()
    local numbers = self:groupNumbers()
    local host = self.host
    local function pick(g, is_new)
        -- A part moved to another group follows that group: what the group knows is
        -- what the part will be asked on, and it brings nothing of its own. A part
        -- made a group of its own starts afresh, as a new question. Say so when what
        -- it is asked on is not what it was asked on before; when the two agree --
        -- both new, both due the same -- there is nothing to say.
        local here, there = groupState(self, r.g), groupState(self, g)
        local differing = not sameState(here, there)
        r.g = g
        self:refresh()
        if differing then
            if is_new then
                host:showNotice(_("Moved, this part takes the new group's memory."), 3)
            else
                host:showNotice(string.format(_("Moved, this part takes group %d's memory."), numbers[g] or g), 3)
            end
        end
    end
    -- A group made now gets an id of its own, one past every id there has been (the
    -- counter `gid` is kept with the card, as `mid` is for parts): an id is never
    -- given to two groups one after the other. Its number, the one a person reads,
    -- is simply the next place in the list.
    local fresh_id = max(tonumber(self.page.card and self.page.card.gid) or 1, 1)
    for _k, g in ipairs(groups) do
        if tonumber(g) and g >= fresh_id then fresh_id = g + 1 end
    end
    -- a new group first, on its own row: with many groups it must not be pushed
    -- off the end of the list
    local rows = { { { string.format(_("New group %d"), #groups + 1),
        function() pick(fresh_id, true) end, true } } }
    -- the numbers are short, so six fit in a row once there are many groups; with
    -- a handful four reads better
    local per_row = #groups > 8 and 6 or 4
    local row = {}
    for _k, g in ipairs(groups) do
        local target = g
        row[#row + 1] = { tostring(numbers[g] or g), function() pick(target) end }
        if #row == per_row then rows[#rows + 1] = row; row = {} end
    end
    if #row > 0 then rows[#rows + 1] = row end
    host:openActionSheet("_cards_group", _("Put this part in group"), nil, rows)
end

function Cover:remove(i)
    local r = table.remove(self.rects, i)
    if r then
        self.history[#self.history + 1] = { add = r, at = i, g = r.g }
    end
    self:refresh()
end

function Cover:undo()
    local h = table.remove(self.history)
    if not h then return end
    if h.add then
        h.add.g = h.g          -- back to the group it had
        table.insert(self.rects, h.at, h.add)
    else
        table.remove(self.rects, h.at)
    end
    self:refresh()
end

local function onFace(self, p)
    local f = self.face
    return f and p and p.x >= f.ox and p.x < f.ox + f.w and p.y >= f.oy and p.y < f.oy + f.h
end

local function clampToFace(self, p)
    local f = self.face
    return { x = max(f.ox, min(f.ox + f.w - 1, p.x)), y = max(f.oy, min(f.oy + f.h - 1, p.y)) }
end

function Cover:onCdTouch(_, ges)
    local p = ges and ges.pos
    if onFace(self, p) and not self:hitAt(p) then
        self.drag = { x0 = p.x, y0 = p.y, x1 = p.x, y1 = p.y }
    else
        self.drag = nil
    end
end

function Cover:onCdPan(_, ges)
    local d = self.drag
    if not d then return end
    local p = clampToFace(self, ges.pos)
    local ox0, oy0, ox1, oy1 = min(d.x0, d.x1), min(d.y0, d.y1), max(d.x0, d.x1), max(d.y0, d.y1)
    d.x1, d.y1 = p.x, p.y
    local nx0, ny0, nx1, ny1 = min(d.x0, d.x1), min(d.y0, d.y1), max(d.x0, d.x1), max(d.y0, d.y1)
    local m = S(6)
    local r = Geom:new{ x = min(ox0, nx0) - m, y = min(oy0, ny0) - m,
        w = max(ox1, nx1) - min(ox0, nx0) + 2 * m, h = max(oy1, ny1) - min(oy0, ny0) + 2 * m }
    UIManager:setDirty(self, function() return "fast", r end)
    return true
end
Cover.onCdHoldPan = Cover.onCdPan

-- A pen's drag is often taken for a swipe (fast and far enough), which does not
-- end a pan: the box being dragged would be left behind and never kept. A swipe
-- during a drag finishes it where the drag last was, as a pan release would.
function Cover:onSwipe()
    if self.drag then return self:onCdPanRel(nil) end
    return true
end

function Cover:onCdPanRel(_, ges)
    local d = self.drag
    self.drag = nil
    if not d then return true end
    -- (where the finger came up: the last move seen may be short of it)
    if ges and ges.pos then
        local p = clampToFace(self, ges.pos)
        d.x1, d.y1 = p.x, p.y
    end
    local r = { x = min(d.x0, d.x1), y = min(d.y0, d.y1), w = abs(d.x1 - d.x0), h = abs(d.y1 - d.y0) }
    if r.w >= S(12) and r.h >= S(10) then
        local pr = self:toPage(r)
        -- a new part is its own group: drawing 5 parts gives 5 questions until
        -- they are grouped together
        local next_g = 1
        for _, other in ipairs(self.rects) do
            next_g = max(next_g, (tonumber(other.g) or 0) + 1)
        end
        pr.g = next_g
        self.rects[#self.rects + 1] = pr
        self.history[#self.history + 1] = { at = #self.rects }
    end
    self:refresh()
    return true
end
Cover.onCdHoldRel = Cover.onCdPanRel

function Cover:save()
    local Deck = require("ink/cards/deck")
    Deck.setMasks(self.page, self.rects, self.mode)
    self.saved = true
    self.host:cardsSave(self.doc, { self.page })
    self:close()
    if self.on_saved then self.on_saved(#self.rects) end
end

function Cover:cancel()
    self:close()
end

function Cover:cleanup()
    if not self.saved and self.on_cancel then pcall(self.on_cancel) end
end

-- Leaving with Back is cancelling.
function Cover:goBack() self:cancel() end

return Cover
