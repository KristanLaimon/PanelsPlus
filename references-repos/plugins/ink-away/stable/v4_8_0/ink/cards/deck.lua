--[[
A deck of flashcards is a notebook: every page on the flashcard paper is a card,
its question on the top half and its answer on the bottom half, written with any
pen. So a deck is kept, moved, synced, exported and put in the trash like any
notebook, and a card is edited by writing on its page.

A card page may carry `card`, what Ink Away knows about it besides its ink:

    card = { v = 1, t = made (time),
             kind = "basic" | "cover",
             rev = true,              -- also asked the other way round (basic)
             hid = true,              -- words of a passage hidden: never asked the other way
             masks = { { id, g, x, y, w, h }, ... },   -- cover: parts hidden; g is the
             mid = next part id, gid = next group id,  -- group (parts sharing one are a
             mode = "one" | "all",    -- question). cover: hide only the part asked, or
             sus = true,              -- all of them. paused: never asked until resumed
             src = { ... },           -- where it came from (see ink/view/cards.lua)
             s = { [key] = state } }  -- one FSRS state (ink/cards/fsrs.lua) per question

One page can ask several questions, each with its own memory: "f" (front to back),
"r" (back to front) and, for a cover card, "g<group>" for each group of hidden
parts. Each is an "item" here. Ids are given out in order and never used again, so
an id that is no longer there leaves a gap; the number a person reads is its place
among what is there (see Deck.groupsOf). A page on flashcard paper with no `card` is
a new basic card as soon as its top half holds something.

The notebook itself may carry `deck` (its settings: colour, new cards a day, how
many were started today). The deck's items in short go at the start of its file
(see Deck.summary), so the Cards screen counts what is due without reading ink.

Plain Lua, so the headless tests drive it.
]]

local FSRS = require("ink/cards/fsrs")

local Deck = {}

Deck.STYLE = "flashcards"
Deck.NEW_PER_DAY = 20
Deck.DAY_STARTS = 4 * 3600   -- a day of study ends at 4 in the morning, as in Anki

local floor, max, min = math.floor, math.max, math.min

------------------------------------------------------------------------------
-- Days
------------------------------------------------------------------------------

-- The study day `now` is in, as "YYYY-MM-DD" (it turns at 4 in the morning).
function Deck.dayKey(now)
    return os.date("%Y-%m-%d", (now or os.time()) - Deck.DAY_STARTS)
end

-- When the study day of `now` ends (the next 4 in the morning).
function Deck.dayEnd(now)
    now = now or os.time()
    local t = os.date("*t", now - Deck.DAY_STARTS)
    t.hour, t.min, t.sec = 0, 0, 0
    t.day = t.day + 1
    return os.time(t) + Deck.DAY_STARTS
end

------------------------------------------------------------------------------
-- Pages and faces
------------------------------------------------------------------------------

-- Is page i of `nb` a card (on the flashcard paper)?
function Deck.isCardPage(nb, i)
    local ok, t = pcall(nb.pageTemplate, nb, i)
    return ok and t and t.style == Deck.STYLE or false
end

-- Is `nb` a deck: has it a card page, or deck settings?
function Deck.isDeck(nb)
    if type(nb) ~= "table" or type(nb.pages) ~= "table" then return false end
    if type(nb.deck) == "table" then return true end
    if nb.template and nb.template.style == Deck.STYLE then return true end
    for _, p in ipairs(nb.pages) do if p.paper == Deck.STYLE then return true end end
    return false
end

-- The two faces of a card page of a w x h notebook: { x, y, w, h } each.
function Deck.faces(w, h)
    local half = floor(h / 2)
    return { x = 0, y = 0, w = w, h = half }, { x = 0, y = half, w = w, h = h - half }
end

-- The box an op covers on the page, roughly (a text box before it is laid out
-- counts from its corner).
function Deck.opBox(op)
    if type(op) ~= "table" then return nil end
    local k = op.kind
    if k == "text" or k == "image" or k == "link" then
        local x, y = tonumber(op.x), tonumber(op.y)
        if not (x and y) then return nil end
        local w, h = tonumber(op.w) or 0, tonumber(op.h) or (tonumber(op.size) or 20) * 1.4
        return x, y, x + w, y + h
    end
    local pts = op.pts
    if type(pts) == "table" and #pts >= 2 then
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for i = 1, #pts - 1, 2 do
            local x, y = pts[i], pts[i + 1]
            if type(x) == "number" and type(y) == "number" then
                x0, x1 = min(x0, x), max(x1, x)
                y0, y1 = min(y0, y), max(y1, y)
            end
        end
        if x0 > x1 then return nil end
        local p = (tonumber(op.width) or 2) / 2
        return x0 - p, y0 - p, x1 + p, y1 + p
    end
    if k == "fill" and type(op.runs) == "table" and #op.runs >= 3 then
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for i = 1, #op.runs - 2, 3 do
            local x, y, len = op.runs[i], op.runs[i + 1], op.runs[i + 2]
            x0, x1 = min(x0, x), max(x1, x + len)
            y0, y1 = min(y0, y), max(y1, y + 1)
        end
        return x0, y0, x1, y1
    end
    return nil
end

-- The share (0..1) of an op's box inside `r`.
local function inside(op, r)
    local x0, y0, x1, y1 = Deck.opBox(op)
    if not x0 then return 0 end
    local area = max(1, (x1 - x0)) * max(1, (y1 - y0))
    local ix = max(0, min(x1, r.x + r.w) - max(x0, r.x))
    local iy = max(0, min(y1, r.y + r.h) - max(y0, r.y))
    return (ix * iy) / area
end

-- Does face `r` hold anything (ink, text, a picture)? An erase alone is nothing.
function Deck.faceHasInk(page, r)
    for _, op in ipairs(page and page.ops or {}) do
        if op.kind ~= "erase" and inside(op, r) > 0.25 then return true end
    end
    return false
end

------------------------------------------------------------------------------
-- Items
------------------------------------------------------------------------------

-- The group a hidden part belongs to. Parts saved before groups existed have no
-- `g`: each of them was a question of its own, so its own id is its group.
function Deck.groupOf(m)
    if type(m) ~= "table" then return nil end
    return m.g or m.id
end

-- The hidden parts of a card page, grouped: an ordered list of
-- { g = group, n = its number, masks = { part, ... } }. One entry is one question.
--
-- `g` is the group's own id, which never changes: what the group knows is kept
-- under it (see Deck.keysOf), and a group made later always has a higher id than
-- one made before. `n` is the number a person reads, 1..n in that order, so a
-- group keeps the number it was given as long as it is there.
function Deck.groupsOf(page)
    local c = type(page and page.card) == "table" and page.card or nil
    if not (c and c.kind == "cover" and type(c.masks) == "table") then return {} end
    local out, by_g = {}, {}
    for _, m in ipairs(c.masks) do
        local g = Deck.groupOf(m)
        if g then
            if not by_g[g] then by_g[g] = { g = g, masks = {} }; out[#out + 1] = by_g[g] end
            table.insert(by_g[g].masks, m)
        end
    end
    table.sort(out, function(a, b)
        local na, nb = tonumber(a.g), tonumber(b.g)
        if na and nb then return na < nb end
        if na then return true end
        if nb then return false end
        return tostring(a.g) < tostring(b.g)
    end)
    for i, grp in ipairs(out) do grp.n = i end
    return out
end

-- The group `g` of a cover card ({ g, masks }), or nil.
function Deck.group(page, g)
    for _, grp in ipairs(Deck.groupsOf(page)) do
        if tostring(grp.g) == tostring(g) then return grp end
    end
    return nil
end

-- The questions a card page asks: a list of keys.
--
-- A cover card asks one question per group: every part of the group is hidden
-- together and the group has one memory of its own.
function Deck.keysOf(page, back_ink)
    local c = page.card
    if type(c) == "table" and c.kind == "cover" then
        local keys = {}
        for _, grp in ipairs(Deck.groupsOf(page)) do keys[#keys + 1] = "g" .. tostring(grp.g) end
        if #keys > 0 then return keys end
    end
    local keys = { "f" }
    if type(c) == "table" and c.rev and back_ink then keys[2] = "r" end
    return keys
end

-- Move a card's memory from where it was kept before groups ("m<id>") to where it
-- is kept now ("g<group>"). Before groups, a part was a question of its own, so a
-- part's id was the number of the group it made: "m2" is the memory of group 2,
-- and it moves to "g2". Nothing is read off a part -- the group is what keeps the
-- memory, and the part's own id is only the number it had.
--
-- Called where a deck is read (Deck.items), so a card saved before groups existed
-- keeps its progress from the first look at it, and not only from the first time
-- it is edited. A group that has a memory of its own is left alone. Returns
-- whether anything moved.
function Deck.carryGroups(page)
    local c = type(page and page.card) == "table" and page.card or nil
    if not (c and c.kind == "cover" and type(c.s) == "table" and type(c.masks) == "table") then return false end
    local moved = false
    for _, grp in ipairs(Deck.groupsOf(page)) do
        local g = tostring(grp.g)
        local k = "g" .. g
        if c.s[k] == nil then
            local old = c.s["m" .. g]
            if FSRS.valid(old) then c.s[k] = old; c.s["m" .. g] = nil; moved = true end
        end
    end
    return moved
end

-- The state of question `key` of a page (a fresh one if it was never asked).
function Deck.stateOf(page, key)
    local c = page.card
    local s = type(c) == "table" and type(c.s) == "table" and c.s[key]
    if FSRS.valid(s) then return s end
    -- A cover card's questions were kept per part ("m<id>") before they were kept
    -- per group ("g<group>"). Before groups a part was a question of its own, so its
    -- id was the number of the group it made: "m2" is what group 2 knew. A card
    -- that has not been read since (Deck.carryGroups does that when a deck is) still
    -- has it under that.
    local g = type(key) == "string" and key:match("^g(.+)$")
    if g and type(c) == "table" and type(c.s) == "table" then
        local old = c.s["m" .. tostring(g)]
        if FSRS.valid(old) then return old end
    end
    return FSRS.new()
end

-- Give question `key` of page `page` state `s` (the page gets a card table).
function Deck.setState(page, key, s, now)
    Deck.ensureCard(page, now)
    page.card.s = type(page.card.s) == "table" and page.card.s or {}
    page.card.s[key] = s
end

-- The page's card table, made when it has none.
function Deck.ensureCard(page, now)
    if type(page.card) ~= "table" then
        page.card = { v = 1, kind = "basic", t = now or os.time() }
    end
    return page.card
end

-- Every question of the deck, in page order: { { page, index, key, state, sus }, ... }.
-- Pages whose question side is empty are drafts and ask nothing.
function Deck.items(nb)
    local out = {}
    local front, back = Deck.faces(nb.w, nb.h)
    for i, page in ipairs(nb.pages) do
        if Deck.isCardPage(nb, i) and Deck.faceHasInk(page, front) then
            local c = type(page.card) == "table" and page.card or nil
            -- a card last saved before groups existed: what its parts knew is
            -- carried to their groups now, so its questions read it at once
            Deck.carryGroups(page)
            for _, key in ipairs(Deck.keysOf(page, Deck.faceHasInk(page, back))) do
                out[#out + 1] = { page = page, index = i, key = key, state = Deck.stateOf(page, key),
                    sus = c and c.sus or nil }
            end
        end
    end
    return out
end

-- The card pages of the deck, in order: { { page, index }, ... } (drafts too).
function Deck.cardPages(nb)
    local out = {}
    for i, page in ipairs(nb.pages) do
        if Deck.isCardPage(nb, i) then out[#out + 1] = { page = page, index = i } end
    end
    return out
end

------------------------------------------------------------------------------
-- The short list at the start of the file
------------------------------------------------------------------------------

-- (No key here may be "pages": the start of the file is read up to the first
-- ["pages"]=, see Search.readHead.)
-- What the Cards screen needs to know of the deck without its ink:
-- { v = 1, n = questions, np = card pages, color, list = { { p = page id,
-- k = key, st, due, sus, s = stability, l = lapses }, ... }, deck = settings }.
-- Nil for a notebook that is no deck.
function Deck.summary(nb)
    if not Deck.isDeck(nb) then return nil end
    local list = {}
    for _, it in ipairs(Deck.items(nb)) do
        local s = it.state
        list[#list + 1] = { p = it.page.id, k = it.key, st = s.st, due = s.due,
            sus = it.sus or nil, s = s.s and floor(s.s * 100 + 0.5) / 100 or nil,
            l = (s.lapses or 0) > 0 and s.lapses or nil }
    end
    local d = type(nb.deck) == "table" and nb.deck or {}
    return { v = 1, n = #list, np = #Deck.cardPages(nb), list = list, color = d.color,
        today = d.today, npd = d.new_per_day }
end

------------------------------------------------------------------------------
-- Counting
------------------------------------------------------------------------------

-- New cards still to start today in a deck with settings `d` (its summary or
-- notebook deck table).
function Deck.newLeft(d, now)
    local limit = tonumber(d and (d.npd or d.new_per_day)) or Deck.NEW_PER_DAY
    local today = d and d.today
    local started = (type(today) == "table" and today.day == Deck.dayKey(now)) and (tonumber(today.n) or 0) or 0
    return max(0, limit - started)
end

-- Counts for a summary at time `now`: { new (to start today), learn, review
-- (due today), due (all three), total, fresh (never asked), mature, paused,
-- next (when the next one is due, after today) }.
function Deck.counts(sum, now)
    now = now or os.time()
    local c = { new = 0, learn = 0, review = 0, due = 0, total = 0, fresh = 0, mature = 0, paused = 0 }
    if type(sum) ~= "table" or type(sum.list) ~= "table" then return c end
    local day_end = Deck.dayEnd(now)
    local next_due
    for _, e in ipairs(sum.list) do
        c.total = c.total + 1
        if e.sus then
            c.paused = c.paused + 1
        elseif e.st == "new" or e.st == nil then
            c.fresh = c.fresh + 1
        elseif e.st == "learn" or e.st == "relearn" then
            if (e.due or 0) < day_end then c.learn = c.learn + 1 end
        elseif e.st == "review" then
            if (e.due or 0) < day_end then c.review = c.review + 1
            elseif not next_due or e.due < next_due then next_due = e.due end
            if (e.s or 0) >= 21 then c.mature = c.mature + 1 end
        end
    end
    c.new = min(c.fresh, Deck.newLeft(sum, now))
    c.due = c.new + c.learn + c.review
    c.next = next_due
    return c
end

-- Reviews coming in each of the next `n` days (1 = today, with what is late):
-- { counts }.
function Deck.forecast(sum, now, n)
    local out = {}
    for i = 1, n do out[i] = 0 end
    if type(sum) ~= "table" or type(sum.list) ~= "table" then return out end
    local day_end = Deck.dayEnd(now)
    for _, e in ipairs(sum.list) do
        if not e.sus and e.st and e.st ~= "new" and e.due then
            local i = e.due < day_end and 1 or (floor((e.due - day_end) / 86400) + 2)
            if i >= 1 and i <= n then out[i] = out[i] + 1 end
        end
    end
    return out
end

-- Note that a new card was started today in deck settings `d` (a table that is
-- kept: the notebook's `deck`).
function Deck.noteStarted(d, now)
    local key = Deck.dayKey(now)
    if type(d.today) ~= "table" or d.today.day ~= key then d.today = { day = key, n = 0 } end
    d.today.n = (tonumber(d.today.n) or 0) + 1
end

-- Take back noteStarted (an answer undone).
function Deck.unnoteStarted(d, now)
    local key = Deck.dayKey(now)
    if type(d.today) == "table" and d.today.day == key then d.today.n = max(0, (tonumber(d.today.n) or 0) - 1) end
end

------------------------------------------------------------------------------
-- Cover cards
------------------------------------------------------------------------------

-- The mask with id `id` of a cover card, or nil.
function Deck.mask(page, id)
    local c = page.card
    if type(c) ~= "table" or type(c.masks) ~= "table" then return nil end
    for _, m in ipairs(c.masks) do if tostring(m.id) == tostring(id) then return m end end
    return nil
end

-- Set the hidden parts of a card page to `rects` ({ { x, y, w, h }, ... }, page
-- coordinates), keeping the memory of the parts that stay (matched by id, then
-- by where they are). An empty list makes it a plain card again.
function Deck.setMasks(page, rects, mode, now)
    local c = Deck.ensureCard(page, now)
    local old = type(c.masks) == "table" and c.masks or {}
    local next_id = tonumber(c.mid) or 1
    local next_gid = tonumber(c.gid) or 1
    for _, m in ipairs(old) do
        next_id = max(next_id, (tonumber(m.id) or 0) + 1)
        next_gid = max(next_gid, (tonumber(m.g) or 0) + 1, (tonumber(m.id) or 0) + 1)
    end
    local out = {}
    local used = {}
    for _, r in ipairs(rects or {}) do
        local id = r.id
        if id and not Deck.mask(page, id) then id = nil end
        local matched
        if not id then
            -- the same place as an old part: it keeps that part's memory
            for _, m in ipairs(old) do
                if not used[m.id] and math.abs(m.x - r.x) < 4 and math.abs(m.y - r.y) < 4
                    and math.abs(m.w - r.w) < 4 and math.abs(m.h - r.h) < 4 then id, matched = m.id, m end
            end
        else
            matched = Deck.mask(page, id)
        end
        if not id or used[id] then id = next_id; next_id = next_id + 1 end
        used[id] = true
        -- `g` is the group a part is in: parts sharing one are asked as one question.
        -- Without it a part is a question of its own, and gets a group of its own --
        -- a new one, numbered past every group id there has been, so an id is never
        -- given to two groups one after the other.
        local g = tonumber(r.g) or (matched and Deck.groupOf(matched))
        if not g then g = next_gid; next_gid = next_gid + 1 end
        out[#out + 1] = { id = id, g = g, x = floor(r.x), y = floor(r.y),
            w = max(4, floor(r.w)), h = max(4, floor(r.h)) }
    end

    -- A group's id is kept as it is: it is what the group knows is kept under, and
    -- what the parts of the group point at. The number a person reads is worked out
    -- from the order the groups appear in (Deck.groupsOf), so removing a group
    -- never leaves a gap to look at, and no id has to move for it.
    c.masks, c.mid, c.gid = out, next_id, next_gid
    if #out > 0 then
        c.kind, c.mode = "cover", (mode == "all" and "all" or "one")
    else
        c.kind, c.masks, c.mode = "basic", nil, nil
    end
    -- what the groups that went knew goes with them
    if type(c.s) == "table" then
        local there = {}
        for _, grp in ipairs(Deck.groupsOf(page)) do there["g" .. tostring(grp.g)] = true end
        for key in pairs(c.s) do
            if key:match("^g.") and not there[key] then c.s[key] = nil end
        end
    end
end

return Deck
