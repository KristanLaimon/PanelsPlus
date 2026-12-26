--[[
The answers given on this reader, one line each, for the streak, the days
studied and how often reviews were remembered. Kept beside KOReader's settings
(it is about this reader, not a deck: decks travel, the log does not), and only
the last LOG_KEEP days are kept.

A line is "time grade kind seconds", kind being what the card was before the
answer (n new, l in its steps, r review). Plain Lua with the file functions
passed in, so the headless tests drive it.
]]

local Deck = require("ink/cards/deck")

local Log = {}

Log.KEEP_DAYS = 400
local KINDS = { new = "n", learn = "l", relearn = "l", review = "r" }

local path_of = nil
local cache = nil   -- { mtime, lines } of the file as last read

-- Where the log is (set once by the caller: a path beside KOReader's settings).
function Log.setPath(p)
    if p ~= path_of then path_of, cache = p, nil end
end

-- Add an answer: grade 1..4 to a card that was `st`, taking `secs` seconds.
function Log.add(now, grade, st, secs)
    if not path_of then return end
    local f = io.open(path_of, "ab")
    if not f then return end
    f:write(string.format("%d %d %s %d\n", math.floor(now), grade, KINDS[st or "new"] or "n",
        math.max(0, math.min(600, math.floor(secs or 0)))))
    f:close()
    if cache then cache.lines[#cache.lines + 1] = { math.floor(now), grade, KINDS[st or "new"] or "n", secs or 0 } end
end

-- Take back the last line (an answer undone).
function Log.dropLast()
    if not path_of then return end
    local lines = Log.lines()
    if #lines == 0 then return end
    table.remove(lines)
    Log.write(lines)
end

-- Every answer: { { time, grade, kind, secs }, ... }, oldest first.
function Log.lines()
    if not path_of then return {} end
    if cache then return cache.lines end
    local out = {}
    local f = io.open(path_of, "rb")
    if f then
        for line in f:lines() do
            local t, g, k, s = line:match("^(%d+) (%d) (%a) (%d+)")
            if t then out[#out + 1] = { tonumber(t), tonumber(g), k, tonumber(s) } end
        end
        f:close()
    end
    cache = { lines = out }
    return out
end

-- Write the lines back (older ones than KEEP_DAYS left out).
function Log.write(lines, now)
    if not path_of then return end
    local from = (now or os.time()) - Log.KEEP_DAYS * 86400
    local keep, t = {}, {}
    for _, l in ipairs(lines) do
        if l[1] >= from then
            keep[#keep + 1] = l
            t[#t + 1] = string.format("%d %d %s %d\n", l[1], l[2], l[3], l[4] or 0)
        end
    end
    local tmp = path_of .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return end
    f:write(table.concat(t))
    f:close()
    os.rename(tmp, path_of)
    cache = { lines = keep }
end

-- Drop what is older than KEEP_DAYS (now and then, not on every answer).
function Log.trim(now)
    local lines = Log.lines()
    if #lines > 0 and lines[1][1] < (now or os.time()) - Log.KEEP_DAYS * 86400 then Log.write(lines, now) end
end

-- Answers per study day: { ["YYYY-MM-DD"] = n }.
function Log.perDay()
    local out = {}
    for _, l in ipairs(Log.lines()) do
        local k = Deck.dayKey(l[1])
        out[k] = (out[k] or 0) + 1
    end
    return out
end

-- The answers on each of the last `n` days, oldest first, ending today:
-- { { key, n, wday }, ... } (wday 1 = Sunday).
function Log.lastDays(n, now)
    now = now or os.time()
    local per = Log.perDay()
    local out = {}
    for i = n - 1, 0, -1 do
        local t = now - i * 86400
        local k = Deck.dayKey(t)
        out[#out + 1] = { key = k, n = per[k] or 0, wday = tonumber(os.date("%w", t - Deck.DAY_STARTS)) + 1 }
    end
    return out
end

-- Days in a row with answers, up to today (or up to yesterday, while today has
-- none yet: the streak is not lost until the day is over).
function Log.streak(now)
    now = now or os.time()
    local per = Log.perDay()
    local n = 0
    local t = now
    if not per[Deck.dayKey(t)] then t = t - 86400 end
    while per[Deck.dayKey(t)] do
        n = n + 1
        t = t - 86400
    end
    return n
end

-- Today's answers: { n, again, secs }.
function Log.today(now)
    local key = Deck.dayKey(now)
    local out = { n = 0, again = 0, secs = 0 }
    local lines = Log.lines()
    for i = #lines, 1, -1 do
        local l = lines[i]
        if Deck.dayKey(l[1]) ~= key then break end
        out.n = out.n + 1
        if l[2] == 1 then out.again = out.again + 1 end
        out.secs = out.secs + (l[4] or 0)
    end
    return out
end

-- The share of reviews remembered in the last `days` days (0..1), or nil
-- when there were none.
function Log.retention(days, now)
    local from = (now or os.time()) - (days or 30) * 86400
    local seen, kept = 0, 0
    for _, l in ipairs(Log.lines()) do
        if l[1] >= from and l[3] == "r" then
            seen = seen + 1
            if l[2] > 1 then kept = kept + 1 end
        end
    end
    if seen == 0 then return nil end
    return kept / seen
end

return Log
