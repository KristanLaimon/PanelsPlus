--[[
A board: cards, loose ink and the strings between cards, on a surface with no
edges. Positions are in board units, which are the pixels of the reader the
board was made on (`u` is that reader's card unit: how many of them one unit of
a card's measures takes), and can be negative.

    board = { u = <px per card unit>, items = { ... bottom to top ... },
              strings = { { id, a, b, c = {r,g,b} or nil, t = "a word" }, ... },
              next = <next free id>, cam = { x, y, z } }   -- where it was last looked at

An item:
    { id, k, x, y, w, h,        -- its box (a loose stroke has no w and h)
      ops = { ... },            -- what was written on it, relative to its x, y
      k = "quote"               -- a passage of a book: t its words, lines, fs, lh, font
                                --   (see ink/board/cards.lua), strip the room to write
                                --   in under them, src where it is from
        | "note"                -- a sticky note: c {r,g,b}, and typed words as above
        | "title"               -- large words without a card
        | "image"               -- a picture: path
        | "ink" }               -- strokes on the board itself

An item is never changed: an edit puts a changed copy in its place, so undo keeps
the old list, a saved item's text and a card's picture are kept as long as the
item itself, and moving a card with a page of writing on it changes two numbers.
Plain Lua, so the headless tests drive it.
]]

local Canvas = require("ink/canvas")
local Project = require("ink/project")
local Rope = require("ink/board/rope")

local Model = {}
Model.__index = Model

local floor, max, min, huge = math.floor, math.max, math.min, math.huge

Model.VERSION = 1
Model.CARDS = { quote = true, note = true, title = true, image = true }
local KINDS = { quote = true, note = true, title = true, image = true, ink = true }
local HISTORY_MAX = 40   -- an entry is two lists of references, so many are cheap

function Model.new(u)
    return setmetatable({ u = u or 1, items = {}, strings = {}, next = 1, cam = nil,
        undo_stack = {}, redo_stack = {}, rev = 0, strange = nil }, Model)
end

function Model.isCard(item) return item ~= nil and Model.CARDS[item.k] == true end

-- A copy of an item with `changes` (false takes a field away).
function Model.with(item, changes)
    local c = {}
    for k, v in pairs(item) do c[k] = v end
    for k, v in pairs(changes) do if v == false then c[k] = nil else c[k] = v end end
    return c
end

------------------------------------------------------------------------------
-- Finding things
------------------------------------------------------------------------------

-- Where each item is in the list, by id; made again when the list is another.
function Model:index()
    if self._index_of ~= self.items then
        local idx = {}
        for i, it in ipairs(self.items) do idx[it.id] = i end
        self._index, self._index_of = idx, self.items
    end
    return self._index
end

function Model:get(id)
    local i = id and self:index()[id]
    return i and self.items[i] or nil
end

-- The box (relative to its item) of a list of ops, kept as long as the list.
local op_boxes = setmetatable({}, { __mode = "k" })
local function opsBox(ops)
    if not ops or #ops == 0 then return nil end
    local b = op_boxes[ops]
    if b == nil then
        local x0, y0, x1, y1 = huge, huge, -huge, -huge
        for _i, op in ipairs(ops) do
            local a0, b0, a1, b1 = Canvas.opBox(op)
            if a0 then x0, y0, x1, y1 = min(x0, a0), min(y0, b0), max(x1, a1), max(y1, b1) end
        end
        b = x1 >= x0 and { x0, y0, x1, y1 } or false
        op_boxes[ops] = b
    end
    return b or nil
end
Model.opsBox = opsBox

-- A copy of `item` with one more stroke on it. (The list's box is worked out from
-- the last one: a card with a page of writing on it takes the next stroke as fast
-- as an empty one.)
function Model.withOp(item, op)
    local ops = {}
    for i, o in ipairs(item.ops or {}) do ops[i] = o end
    ops[#ops + 1] = op
    local b = opsBox(item.ops)
    local x0, y0, x1, y1 = Canvas.opBox(op)
    if b and x0 then
        op_boxes[ops] = { min(b[1], x0), min(b[2], y0), max(b[3], x1), max(b[4], y1) }
    end
    return Model.with(item, { ops = ops })
end

-- Everything an item draws: its card and the writing that runs over its edge.
function Model.box(item)
    local x0, y0, x1, y1 = huge, huge, -huge, -huge
    if item.w then x0, y0, x1, y1 = item.x, item.y, item.x + item.w, item.y + item.h end
    local b = opsBox(item.ops)
    if b then
        x0, y0 = min(x0, item.x + b[1]), min(y0, item.y + b[2])
        x1, y1 = max(x1, item.x + b[3]), max(y1, item.y + b[4])
    end
    if x1 < x0 then return item.x, item.y, item.x, item.y end
    return x0, y0, x1, y1
end

-- The two pins of a string: ax, ay, bx, by, and its two cards; nil when a card of it is missing.
-- `at(item)` may give an item's place while it is dragged.
function Model:ends(s, at)
    local a, b = self:get(s.a), self:get(s.b)
    if not (a and b) then return nil end
    if at then a, b = at(a), at(b) end
    local ax, ay = Rope.pin(a, self.u)
    local bx, by = Rope.pin(b, self.u)
    return ax, ay, bx, by, a, b
end

-- The box around everything on the board, strings with their sag and words
-- included (`pad` more on every side); nil for an empty one.
function Model:bounds(pad)
    local x0, y0, x1, y1 = huge, huge, -huge, -huge
    for _i, it in ipairs(self.items) do
        local a0, b0, a1, b1 = Model.box(it)
        x0, y0, x1, y1 = min(x0, a0), min(y0, b0), max(x1, a1), max(y1, b1)
    end
    for _i, s in ipairs(self.strings) do
        local ax, ay, bx, by, a, b = self:ends(s)
        if ax then
            local a0, b0, a1, b1 = Rope.box(ax, ay, bx, by, self.u)
            if s.t then
                local mx, my = Rope.middle(ax, ay, bx, by, self.u, a, b)
                local lw, lh = Model.labelSize(s.t, self.u)
                a0, b0 = min(a0, mx - lw / 2), min(b0, my - lh / 2)
                a1, b1 = max(a1, mx + lw / 2), max(b1, my + lh / 2)
            end
            x0, y0, x1, y1 = min(x0, a0), min(y0, b0), max(x1, a1), max(y1, b1)
        end
    end
    if x1 < x0 then return nil end
    pad = pad or 0
    return x0 - pad, y0 - pad, x1 + pad, y1 + pad
end

-- About how much room a string's word takes (the view measures it exactly).
function Model.labelSize(t, u)
    local n = select(2, t:gsub("[^\128-\191]", ""))
    return (n * 9 + 18) * u, 24 * u
end

-- The topmost card at a point, `slop` around it counting; `skip` (ids) left out.
function Model:cardAt(x, y, slop, skip)
    slop = slop or 0
    for i = #self.items, 1, -1 do
        local it = self.items[i]
        if Model.CARDS[it.k] and not (skip and skip[it.id])
                and x >= it.x - slop and x <= it.x + it.w + slop and y >= it.y - slop and y <= it.y + it.h + slop then
            return it
        end
    end
end

-- The topmost loose ink within `slop` of a point.
function Model:inkAt(x, y, slop)
    local Wipe = require("ink/wipe")
    for i = #self.items, 1, -1 do
        local it = self.items[i]
        if it.k == "ink" then
            local x0, y0, x1, y1 = Model.box(it)
            if x >= x0 - slop and x <= x1 + slop and y >= y0 - slop and y <= y1 + slop then
                local seg = { x - it.x, y - it.y, x - it.x, y - it.y }
                for _j, op in ipairs(it.ops) do
                    if Wipe.hits(op, seg, slop, huge, huge, {}) then return it end
                end
            end
        end
    end
end

-- The nearest string within `slop` of a point.
function Model:stringAt(x, y, slop)
    local best, best_d = nil, slop * slop
    for _i, s in ipairs(self.strings) do
        local ax, ay, bx, by = self:ends(s)
        if ax then
            local x0, y0, x1, y1 = Rope.box(ax, ay, bx, by, self.u)
            if x >= x0 - slop and x <= x1 + slop and y >= y0 - slop and y <= y1 + slop then
                local d = Rope.dist2(Rope.points(ax, ay, bx, by, self.u), x, y)
                if d <= best_d then best, best_d = s, d end
            end
        end
    end
    return best
end

-- The string between two cards, whichever way it was tied.
function Model:tied(a, b)
    for _i, s in ipairs(self.strings) do
        if (s.a == a and s.b == b) or (s.a == b and s.b == a) then return s end
    end
end

-- The strings on any of `ids` (a set): those with one end there, and those with both.
function Model:stringsOf(ids)
    local one, both = {}, {}
    for _i, s in ipairs(self.strings) do
        local a, b = ids[s.a], ids[s.b]
        if a and b then both[#both + 1] = s elseif a or b then one[#one + 1] = s end
    end
    return one, both
end

-- The cards a card is tied to: { { card, string }, ... } in the order tied.
function Model:neighbours(id)
    local out = {}
    for _i, s in ipairs(self.strings) do
        local other = s.a == id and s.b or s.b == id and s.a or nil
        local card = other and self:get(other)
        if card then out[#out + 1] = { card = card, string = s } end
    end
    return out
end

function Model:count()
    local n = 0
    for _i, it in ipairs(self.items) do if Model.CARDS[it.k] then n = n + 1 end end
    return n
end

function Model:isEmpty() return #self.items == 0 and not self.strange end

------------------------------------------------------------------------------
-- Changing it
------------------------------------------------------------------------------

function Model:newId()
    local id = self.next
    self.next = id + 1
    return id
end

local function copy(list) return table.move(list, 1, #list, 1, {}) end

-- One change, one undo step. `c` may hold
--   add = { items (given ids when they have none) }, on top
--   set = { changed copies of items }
--   del = { ids }                        (their strings go with them)
--   front = ids (a set), back = ids (a set)
--   tie = { { a, b, c, t } }, retie = { changed copies }, cut = { string ids }
-- `quiet` joins the change to the step before it.
function Model:apply(c, quiet)
    if not quiet or #self.undo_stack == 0 then
        local u = self.undo_stack
        u[#u + 1] = { items = self.items, strings = self.strings }
        if #u > HISTORY_MAX then table.remove(u, 1) end
    end
    self.redo_stack = {}
    self.rev = self.rev + 1
    local index = self:index()
    local items = copy(self.items)
    for _i, it in ipairs(c.set or {}) do
        local i = index[it.id]
        if i then items[i] = it end
    end
    if c.del and #c.del > 0 then
        local gone = {}
        for _i, id in ipairs(c.del) do gone[id] = true end
        local kept = {}
        for _i, it in ipairs(items) do if not gone[it.id] then kept[#kept + 1] = it end end
        items = kept
        local strings = {}
        for _i, s in ipairs(self.strings) do
            if not (gone[s.a] or gone[s.b]) then strings[#strings + 1] = s end
        end
        if #strings ~= #self.strings then self.strings = strings end
    end
    if c.front or c.back then
        local pick, low, high = c.front or c.back, {}, {}
        for _i, it in ipairs(items) do
            if pick[it.id] then high[#high + 1] = it else low[#low + 1] = it end
        end
        if c.back then low, high = high, low end
        for _i, it in ipairs(high) do low[#low + 1] = it end
        items = low
    end
    for _i, it in ipairs(c.add or {}) do
        if not it.id then it.id = self:newId() end
        items[#items + 1] = it
    end
    self.items = items
    if c.tie or c.cut or c.retie then
        local drop, new = {}, {}
        for _i, id in ipairs(c.cut or {}) do drop[id] = true end
        for _i, s in ipairs(c.retie or {}) do new[s.id] = s end
        local strings = {}
        for _i, s in ipairs(self.strings) do
            if not drop[s.id] then strings[#strings + 1] = new[s.id] or s end
        end
        for _i, s in ipairs(c.tie or {}) do
            if not s.id then s.id = self:newId() end
            strings[#strings + 1] = s
        end
        self.strings = strings
    end
end

local function step(self, from, to)
    local e = table.remove(from)
    if not e then return false end
    to[#to + 1] = { items = self.items, strings = self.strings }
    self.items, self.strings = e.items, e.strings
    self.rev = self.rev + 1
    return true
end
function Model:undo() return step(self, self.undo_stack, self.redo_stack) end
function Model:redo() return step(self, self.redo_stack, self.undo_stack) end

-- What is different between two lists of the board (before and after an undo, say),
-- as the items and strings to draw again: those in one and not in the other.
function Model.difference(items_a, items_b)
    local in_a, in_b, out = {}, {}, {}
    for _i, it in ipairs(items_a) do in_a[it] = true end
    for _i, it in ipairs(items_b) do in_b[it] = true; if not in_a[it] then out[#out + 1] = it end end
    for _i, it in ipairs(items_a) do if not in_b[it] then out[#out + 1] = it end end
    return out
end

-- Copies of the items `ids` (a set) moved by dx, dy, with the strings between them:
-- the change for apply.
function Model:duplicate(ids, dx, dy)
    local add, new_id = {}, {}
    for _i, it in ipairs(self.items) do
        if ids[it.id] then
            local c = Model.with(it, { x = it.x + dx, y = it.y + dy })
            c.id = self:newId()
            -- (a copy of a passage is no second mark in the book: see src.hl)
            new_id[it.id] = c.id
            add[#add + 1] = c
        end
    end
    local tie = {}
    local _one, both = self:stringsOf(ids)
    for _i, s in ipairs(both) do tie[#tie + 1] = { a = new_id[s.a], b = new_id[s.b], c = s.c, t = s.t } end
    return { add = add, tie = #tie > 0 and tie or nil }, new_id
end

-- The items of `ids` moved by dx, dy: the change for apply.
function Model:moved(ids, dx, dy, to_front)
    local set = {}
    for _i, it in ipairs(self.items) do
        if ids[it.id] then set[#set + 1] = Model.with(it, { x = it.x + dx, y = it.y + dy }) end
    end
    return { set = set, front = to_front and ids or nil }
end

------------------------------------------------------------------------------
-- Room for something new
------------------------------------------------------------------------------

-- The free place for a card w x h nearest to (cx, cy), its centre, `gap` from every
-- other card, inside `view` {x0, y0, x1, y1} when there is room in it. `also`: more
-- boxes {x, y, w, h} to keep clear of. Returns its top left corner.
function Model:freePlace(w, h, cx, cy, gap, view, also)
    local boxes = {}
    for _i, it in ipairs(self.items) do
        if Model.CARDS[it.k] then boxes[#boxes + 1] = it
        elseif it.k == "ink" and it.ops and it.ops[1] and it.ops[1].stk then
            -- (a sticker is a thing on the board too; loose writing may be written over)
            local x0, y0, x1, y1 = Model.box(it)
            boxes[#boxes + 1] = { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
        end
    end
    for _i, b in ipairs(also or {}) do boxes[#boxes + 1] = b end
    local function free(x, y)
        for _i, b in ipairs(boxes) do
            if x < b.x + b.w + gap and b.x < x + w + gap and y < b.y + b.h + gap and b.y < y + h + gap then
                return false
            end
        end
        return true
    end
    local function look(inside)
        local best_x, best_y, best_d = nil, nil, huge
        local function try(x, y)
            if inside and view and (x < view.x0 or y < view.y0 or x + w > view.x1 or y + h > view.y1) then return end
            local dx, dy = x + w / 2 - cx, y + h / 2 - cy
            local d = dx * dx + dy * dy
            if d < best_d and free(x, y) then best_x, best_y, best_d = x, y, d end
        end
        try(cx - w / 2, cy - h / 2)
        if view and inside then   -- along the inside of the view too
            try(view.x0, view.y0); try(view.x1 - w, view.y0); try(view.x0, view.y1 - h); try(view.x1 - w, view.y1 - h)
        end
        -- the places that touch another card's side are the ones worth trying
        local near = {}
        for _i, b in ipairs(boxes) do
            local dx = max(0, max(b.x - cx, cx - b.x - b.w))
            local dy = max(0, max(b.y - cy, cy - b.y - b.h))
            near[#near + 1] = { b = b, d = dx * dx + dy * dy }
        end
        table.sort(near, function(p, q) return p.d < q.d end)
        for i = 1, min(#near, inside and 40 or 160) do
            local b = near[i].b
            local xs = { b.x, b.x + b.w - w, cx - w / 2 }
            local ys = { b.y, b.y + b.h - h, cy - h / 2 }
            for k = 1, 3 do
                try(xs[k], b.y + b.h + gap); try(xs[k], b.y - gap - h)
                try(b.x + b.w + gap, ys[k]); try(b.x - gap - w, ys[k])
            end
            if best_x and near[i].d > best_d * 4 then break end
        end
        return best_x, best_y
    end
    local x, y = nil, nil
    if view then x, y = look(true) end
    if not x then x, y = look(false) end
    if not x then   -- (walled in: right of everything)
        local _x0, y0, x1 = self:bounds()
        x, y = (x1 or 0) + gap, y0 or 0
    end
    return floor(x + 0.5), floor(y + 0.5)
end

-- The places of `sizes` ({ {w, h}, ... }) in columns of one width, each in the column
-- that is shortest, starting at (x, y): a list of {x, y} and the whole's size.
function Model.columns(sizes, x, y, cols, gap)
    local cw = 0
    for _i, s in ipairs(sizes) do cw = max(cw, s[1]) end
    local tall, out = {}, {}
    for i = 1, cols do tall[i] = 0 end
    for i, s in ipairs(sizes) do
        local c = 1
        for k = 2, cols do if tall[k] < tall[c] then c = k end end
        out[i] = { x + (c - 1) * (cw + gap), y + tall[c] }
        tall[c] = tall[c] + s[2] + gap
    end
    local h = 0
    for i = 1, cols do h = max(h, tall[i] - gap) end
    return out, cols * (cw + gap) - gap, max(0, h)
end

------------------------------------------------------------------------------
-- The file
------------------------------------------------------------------------------

-- Each item's text from the last save: only what changed is written out again.
local texts = setmetatable({}, { __mode = "k" })
local function itemText(it)
    local t = texts[it]
    if not t then
        local s = Project.encode(it):sub(8)   -- (without its "return ")
        t = { s = s, n = Project.cost(s) }
        texts[it] = t
    end
    return t.s, t.n
end

-- The file's text. It begins with its kind, so that telling a board from a drawing
-- reads a few bytes, and has no ops or pages: an earlier version says it cannot open
-- it, rather than opening it and saving a drawing over it.
function Model:serialize(w, h, extra)
    local head = { v = Model.VERSION, w = w or 0, h = h or 0, n = self:count() }
    for k, v in pairs(extra or {}) do head[k] = v end
    local rest = { u = self.u, next = self.next, cam = self.cam, strings = self.strings }
    local parts, costs, total = {}, {}, 0
    local function put(it)
        local s, n = itemText(it)
        parts[#parts + 1], costs[#costs + 1] = s, n
        total = total + n
    end
    for _i, it in ipairs(self.items) do put(it) end
    for _i, it in ipairs(self.strange or {}) do put(it) end
    local rest_text = Project.encode(rest):sub(8)
    local out = { 'return {["kind"]="board",', Project.raw(head):sub(2, -2), '["board"]=', rest_text, ',["items"]=' }
    if total + Project.cost(rest_text) <= Project.ROOM then
        out[#out + 1] = "{" .. table.concat(parts, ",") .. "}"
    else
        out[#out + 1] = Project.listOf(parts, costs)
    end
    out[#out + 1] = ",}"
    return table.concat(out)
end

-- Is the text (or its start) that of a board's file?
function Model.isBoardText(s)
    return type(s) == "string" and s:sub(1, 64):find('^%s*return%s*{%["kind"%]="board"') ~= nil
end

local function good(n) return type(n) == "number" and n == n and n > -1e9 and n < 1e9 end

-- A board from a file's data (Project.load). What cannot be read is left out, except
-- items of a kind this version does not know: those are kept for the next save.
function Model.fromData(data)
    local d = type(data) == "table" and type(data.board) == "table" and data.board or {}
    local b = Model.new(good(d.u) and d.u > 0 and d.u or 1)
    local top, seen = 0, {}
    for _i, it in ipairs(type(data) == "table" and type(data.items) == "table" and data.items or {}) do
        if type(it) == "table" and good(it.id) and not seen[it.id] then
            seen[it.id] = true
            top = max(top, it.id)
            local ok = good(it.x) and good(it.y)
            if not KINDS[it.k] then
                b.strange = b.strange or {}
                b.strange[#b.strange + 1] = it
            elseif ok and it.k == "ink" then
                if type(it.ops) == "table" and #it.ops > 0 then b.items[#b.items + 1] = it end
            elseif ok and good(it.w) and good(it.h) and it.w > 0 and it.h > 0 then
                if type(it.ops) ~= "table" then it.ops = nil end
                b.items[#b.items + 1] = it
            end
        end
    end
    local index = b:index()
    for _i, s in ipairs(type(d.strings) == "table" and d.strings or {}) do
        if type(s) == "table" and good(s.id) and index[s.a] and index[s.b] and s.a ~= s.b then
            b.strings[#b.strings + 1] = s
            top = max(top, s.id)
        end
    end
    b.next = max(good(d.next) and d.next or 1, top + 1)
    local c = d.cam
    if type(c) == "table" and good(c.x) and good(c.y) and good(c.z) and c.z > 0 then b.cam = { x = c.x, y = c.y, z = c.z } end
    return b
end

-- Every word on the board, for the search: passages, notes, titles and strings' words.
function Model:words()
    local t = {}
    for _i, it in ipairs(self.items) do
        if type(it.t) == "string" and it.t ~= "" then t[#t + 1] = { id = it.id, t = it.t } end
    end
    for _i, s in ipairs(self.strings) do   -- (a string's word is found at one of its cards)
        if type(s.t) == "string" and s.t ~= "" then t[#t + 1] = { id = s.a, t = s.t } end
    end
    return t
end

return Model
