--[[
When a card comes back: the FSRS model (version 5, the one Anki uses), with its
published default weights, plus learning steps for new and forgotten cards.

A card's memory is two numbers: its stability S (days until the chance of
remembering it falls to 90%) and its difficulty D (1 to 10). Each answer moves
them; the next review is set for when the chance has fallen to the retention
asked for (90% by default), which for 90% is S days away.

A new card first goes through short steps (a minute, then ten) before it gets
days; a card forgotten in a review goes through one ten minute step again. The
state of one card is a plain table, so it saves in the deck's notebook:

    { st = "new"|"learn"|"review"|"relearn", s, d, due, last, reps, lapses, step }

`due` and `last` are os.time() seconds. Plain Lua, so the headless tests drive it.
]]

local FSRS = {}

-- The FSRS-5 default weights (w[1] .. w[19] here; w0 .. w18 in the papers).
FSRS.W = { 0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575,
    0.1192, 1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621 }

FSRS.AGAIN, FSRS.HARD, FSRS.GOOD, FSRS.EASY = 1, 2, 3, 4

local DECAY = -0.5
local FACTOR = 19 / 81          -- so that R(S, S) = 0.9
local DAY = 86400
local MIN = 60

-- The steps, in seconds: a new card's, and a forgotten one's.
FSRS.LEARN_STEPS = { 1 * MIN, 10 * MIN }
FSRS.RELEARN_STEPS = { 10 * MIN }
FSRS.MAX_DAYS = 36500
FSRS.RETENTION = 0.9

local exp, max, min, floor = math.exp, math.max, math.min, math.floor
local W = FSRS.W

local function clampD(d) return max(1, min(10, d)) end

-- The chance of remembering after `t` days with stability `s`.
function FSRS.retrievability(t, s)
    if not s or s <= 0 then return 0 end
    return (1 + FACTOR * max(0, t) / s) ^ DECAY
end

-- Days until the chance falls to `r` (FSRS.RETENTION by default).
function FSRS.interval(s, r)
    r = r or FSRS.RETENTION
    return s / FACTOR * (r ^ (1 / DECAY) - 1)
end

local function initS(g) return max(0.1, W[g]) end
local function initD(g) return clampD(W[5] - exp(W[6] * (g - 1)) + 1) end

-- Difficulty after answer g: a step towards harder or easier, smaller near the
-- ends, and a little pull back towards the difficulty of an easy new card.
local function nextD(d, g)
    local delta = -W[7] * (g - 3)
    local d2 = d + delta * (10 - d) / 9
    return clampD(W[8] * initD(4) + (1 - W[8]) * d2)
end

-- Stability after remembering it with answer g (2..4) at chance r.
local function recallS(d, s, r, g)
    local hard = g == 2 and W[16] or 1
    local easy = g == 4 and W[17] or 1
    return s * (1 + exp(W[9]) * (11 - d) * s ^ (-W[10]) * (exp(W[11] * (1 - r)) - 1) * hard * easy)
end

-- Stability after forgetting it at chance r.
local function forgetS(d, s, r)
    local f = W[12] * d ^ (-W[13]) * ((s + 1) ^ W[14] - 1) * exp(W[15] * (1 - r))
    return min(f, s)
end

-- Stability after an answer the same day (in the steps).
local function shortS(s, g)
    return s * exp(W[18] * (g - 3 + W[19]))
end

-- Whole days for stability s, at least `least`, at most the maximum, with a little
-- spread (`fuzz`, 0..1, the same for a card every time) so cards made together
-- do not all come back on one day.
local function days(s, least, fuzz)
    local d = FSRS.interval(s)
    if d >= 2.5 and fuzz then
        local spread = d < 7 and 0.15 or (d < 20 and 0.1 or 0.05)
        d = d * (1 - spread + 2 * spread * fuzz)
    end
    d = floor(d + 0.5)
    return max(least or 1, min(FSRS.MAX_DAYS, d))
end

-- A fresh card.
function FSRS.new()
    return { st = "new", reps = 0, lapses = 0 }
end

-- Is `c` a card state this module can use (a damaged file gets a fresh one)?
function FSRS.valid(c)
    if type(c) ~= "table" then return false end
    if c.st == "new" then return true end
    if c.st ~= "learn" and c.st ~= "review" and c.st ~= "relearn" then return false end
    return type(c.s) == "number" and c.s > 0 and c.s == c.s and type(c.d) == "number" and c.d == c.d
        and type(c.due) == "number"
end

local function copy(c)
    local o = {}
    for k, v in pairs(c) do o[k] = v end
    return o
end

-- The card after answer `g` at time `now`. `fuzz` (0..1) spreads long intervals.
-- Returns a new table; the old one is untouched.
function FSRS.answer(card, g, now, fuzz)
    local c = FSRS.valid(card) and copy(card) or FSRS.new()
    g = max(1, min(4, floor(tonumber(g) or 3)))
    local elapsed = c.last and max(0, (now - c.last) / DAY) or 0
    c.reps = (c.reps or 0) + 1
    if c.st == "new" then
        c.s, c.d = initS(g), initD(g)
        if g == FSRS.EASY then
            c.st, c.step, c.due = "review", nil, now + days(c.s, 1, fuzz) * DAY
        else
            c.st = "learn"
            local steps = FSRS.LEARN_STEPS
            if g == FSRS.AGAIN then c.step = 1
            elseif g == FSRS.HARD then c.step = 1
            else c.step = 2 end
            if c.step > #steps then
                c.st, c.step, c.due = "review", nil, now + days(c.s, 1, fuzz) * DAY
            else
                -- Hard on the first step waits halfway between the first two
                local wait = steps[c.step]
                if g == FSRS.HARD then wait = floor((steps[1] + (steps[2] or steps[1] * 2)) / 2) end
                c.due = now + wait
            end
        end
    elseif c.st == "learn" or c.st == "relearn" then
        local steps = c.st == "learn" and FSRS.LEARN_STEPS or FSRS.RELEARN_STEPS
        if elapsed >= 1 then
            local r = FSRS.retrievability(elapsed, c.s)
            c.s = g == 1 and forgetS(c.d, c.s, r) or recallS(c.d, c.s, r, g)
        else
            c.s = shortS(c.s, g)
        end
        c.d = nextD(c.d, g)
        local step = c.step or 1
        if g == FSRS.AGAIN then
            c.step, c.due = 1, now + steps[1]
        elseif g == FSRS.HARD then
            c.step = step
            local wait = steps[step] or steps[#steps]
            if step == 1 and #steps == 1 then wait = floor(wait * 1.5) end
            c.due = now + wait
        elseif g == FSRS.GOOD and step < #steps then
            c.step, c.due = step + 1, now + steps[step + 1]
        else
            local least = g == FSRS.EASY and 2 or 1
            c.st, c.step, c.due = "review", nil, now + days(c.s, least, fuzz) * DAY
        end
    else   -- review
        local r = FSRS.retrievability(elapsed, c.s)
        if g == FSRS.AGAIN then
            c.s = forgetS(c.d, c.s, r)
            c.d = nextD(c.d, g)
            c.lapses = (c.lapses or 0) + 1
            c.st, c.step, c.due = "relearn", 1, now + FSRS.RELEARN_STEPS[1]
        else
            c.d = nextD(c.d, g)
            local old = c.s
            -- the three answers always give three different intervals
            local sh = recallS(c.d, old, r, 2)
            local sg = recallS(c.d, old, r, 3)
            local se = recallS(c.d, old, r, 4)
            local ih = days(sh, 1, fuzz)
            local ig = max(days(sg, 1, fuzz), ih + 1)
            local ie = max(days(se, 1, fuzz), ig + 1)
            local pick = g == 2 and ih or (g == 3 and ig or ie)
            c.s = g == 2 and sh or (g == 3 and sg or se)
            c.st, c.step, c.due = "review", nil, now + pick * DAY
        end
    end
    c.last = now
    return c
end

-- What each answer would do: { [1] = due, [2] = due, ... } (seconds), for the
-- buttons to say when the card would come back.
function FSRS.preview(card, now, fuzz)
    local out = {}
    for g = 1, 4 do out[g] = FSRS.answer(card, g, now, fuzz).due end
    return out
end

-- A fuzz value 0..1 for a card, the same every time (from its key).
function FSRS.fuzzOf(key)
    local h = 5381
    key = tostring(key)
    for i = 1, #key do h = (h * 33 + key:byte(i)) % 2147483647 end
    return (h % 1000) / 1000
end

-- Is it known well (a month or more)?
function FSRS.mature(c)
    return type(c) == "table" and c.st == "review" and (c.s or 0) >= 21
end

return FSRS
