--[[
One sitting of review: which question comes next, across one deck or several.

What is asked, in order of need:
  * a card in its steps (learning, or forgotten) as soon as it is due;
  * cards due for review today and new cards, the new ones spread evenly among
    the reviews, so a sitting never ends on a wall of new cards;
  * with nothing else left, a card in its steps due within LEARN_AHEAD is shown
    early rather than leaving the reader waiting.

Two questions of one page (a card asked both ways, the parts of a cover card)
are not both asked the same day, except a card in its steps: the second waits for
the next day ("buried"), as one gives the other away.

The sitting holds only keys; the caller reads and writes the cards. `entries` is
a list of { deck = any id, p = page id, k = key, st, due, sus }, as in
Deck.summary's list with `deck` added; `new_left[deck]` is how many new cards that
deck may still start today. Plain Lua, so the headless tests drive it.
]]

local Deck = require("ink/cards/deck")
local FSRS = require("ink/cards/fsrs")

local Session = {}
Session.__index = Session

Session.LEARN_AHEAD = 20 * 60

local function key(e) return tostring(e.deck) .. "\0" .. tostring(e.p) .. "\0" .. tostring(e.k) end
local function pageKey(e) return tostring(e.deck) .. "\0" .. tostring(e.p) end

-- A sitting over `entries` at time `now`. opts: new_left = { [deck] = n },
-- limit = most reviews (nil: all), cram = true to ask every card that is not
-- paused, due or not (nothing is buried then), shuffle_new = true.
function Session.new(entries, now, opts)
    opts = opts or {}
    local s = setmetatable({ learn = {}, review = {}, new = {}, done = 0, again = 0, shown = {},
        history = {}, cram = opts.cram, started = now }, Session)
    local day_end = Deck.dayEnd(now)
    local taken_page = {}
    local new_left = {}
    for d, n in pairs(opts.new_left or {}) do new_left[d] = n end
    -- the cards in their steps first, so a page in its steps buries its siblings
    local ordered = {}
    for _, e in ipairs(entries) do
        if not e.sus then ordered[#ordered + 1] = e end
    end
    local rank = { learn = 1, relearn = 1, review = 2, new = 3 }
    table.sort(ordered, function(a, b)
        local ra, rb = rank[a.st or "new"] or 3, rank[b.st or "new"] or 3
        if ra ~= rb then return ra < rb end
        if ra == 2 then
            if (a.due or 0) ~= (b.due or 0) then return (a.due or 0) < (b.due or 0) end
            return FSRS.fuzzOf(key(a)) < FSRS.fuzzOf(key(b))
        end
        if ra == 1 then return (a.due or 0) < (b.due or 0) end
        return false   -- (new: as they come, page order, a stable sort keeps it)
    end)
    for idx, e in ipairs(ordered) do
        local st = e.st or "new"
        local pk = pageKey(e)
        if opts.cram then
            s.review[#s.review + 1] = e
        elseif st == "learn" or st == "relearn" then
            if (e.due or 0) < day_end then
                s.learn[#s.learn + 1] = e
                taken_page[pk] = true
            end
        elseif st == "review" then
            if (e.due or 0) < day_end and not taken_page[pk] then
                s.review[#s.review + 1] = e
                taken_page[pk] = true
            end
        else
            local left = new_left[e.deck]
            if left == nil then left = Deck.NEW_PER_DAY end
            if left > 0 and not taken_page[pk] then
                s.new[#s.new + 1] = e
                taken_page[pk] = true
                new_left[e.deck] = left - 1
            end
        end
        e._order = idx
    end
    if opts.limit and #s.review > opts.limit then
        for i = #s.review, opts.limit + 1, -1 do s.review[i] = nil end
    end
    if opts.shuffle_new then
        table.sort(s.new, function(a, b) return FSRS.fuzzOf(key(a) .. now) < FSRS.fuzzOf(key(b) .. now) end)
    end
    s.total_review, s.total_new = #s.review, #s.new
    return s
end

-- How many are still to go: { learn, review, new, all }.
function Session:left()
    local l, r, n = #self.learn, #self.review, #self.new
    return { learn = l, review = r, new = n, all = l + r + n }
end

-- The next question at time `now`, or nil when the sitting is over; the second
-- value, when it is over but cards in their steps come back later today, is when
-- the first of them does.
function Session:next(now)
    table.sort(self.learn, function(a, b) return (a.due or 0) < (b.due or 0) end)
    local first = self.learn[1]
    if first and (first.due or 0) <= now then return first, "learn" end
    local r, n = #self.review, #self.new
    if r > 0 or n > 0 then
        -- new cards among the reviews: one whenever they have fallen behind
        local done_r = self.total_review - r
        local done_n = self.total_new - n
        local pick_new
        if r == 0 then pick_new = true
        elseif n == 0 then pick_new = false
        else
            pick_new = (done_n + 1) / (self.total_new + 1) <= (done_r + 1) / (self.total_review + 1)
        end
        if pick_new then return self.new[1], "new" end
        return self.review[1], "review"
    end
    if first and (first.due or 0) - now <= Session.LEARN_AHEAD then return first, "learn" end
    return nil, first and first.due or nil
end

local function remove(list, e)
    for i, x in ipairs(list) do
        if x == e then table.remove(list, i); return true end
    end
    return false
end

-- Question `e` was answered and now has state `st` (from FSRS.answer) at `now`.
-- A card still in its steps today comes back in this sitting.
function Session:answered(e, st, grade, now)
    local from = remove(self.learn, e) and "learn" or (remove(self.review, e) and "review")
        or (remove(self.new, e) and "new") or nil
    self.history[#self.history + 1] = { e = e, from = from, st = e.st, due = e.due, grade = grade }
    self.done = self.done + 1
    if grade == FSRS.AGAIN then self.again = self.again + 1 end
    e.st, e.due = st.st, st.due
    if not self.cram and (st.st == "learn" or st.st == "relearn") and (st.due or 0) < Deck.dayEnd(now) then
        self.learn[#self.learn + 1] = e
    elseif self.cram and grade == FSRS.AGAIN then
        self.review[#self.review + 1] = e   -- (cramming: a miss is asked again at the end)
    end
end

-- Take back the last answer. Returns the entry and what it came from, or nil.
function Session:undo()
    local h = table.remove(self.history)
    if not h then return nil end
    local e = h.e
    remove(self.learn, e)
    remove(self.review, e)
    e.st, e.due = h.st, h.due
    if h.from == "learn" then table.insert(self.learn, 1, e)
    elseif h.from == "review" then table.insert(self.review, 1, e)
    elseif h.from == "new" then table.insert(self.new, 1, e) end
    self.done = math.max(0, self.done - 1)
    if h.grade == FSRS.AGAIN then self.again = math.max(0, self.again - 1) end
    return e, h
end

-- Can an answer be taken back?
function Session:canUndo()
    return #self.history > 0
end

return Session
