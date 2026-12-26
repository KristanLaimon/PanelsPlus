--[[
Making a card: putting what it shows on a page of a deck.

The question goes on the top half of a new page on the flashcard paper and the
answer on the bottom half, each taken from wherever it was (a lasso on a page, a
passage of a book, a card of a board) and fitted to its half: as large as fits
with a margin, up to MAX_GROW times its size (a few words are made readable, not
huge), and centred. Parts hidden on a cover card move with the ink.

The ops are copied, so the card keeps what it shows when its source changes or
goes. Plain Lua (the text of a passage is laid out when it is drawn), so the
headless tests drive it.
]]

local Canvas = require("ink/canvas")
local Deck = require("ink/cards/deck")
local Notebook = require("ink/notebook")
local Text = require("ink/text")
local Transform = require("ink/transform")

local Make = {}

Make.MAX_GROW = 2.5
Make.MARGIN = 0.07     -- of the face's shorter side

local floor, max, min, huge = math.floor, math.max, math.min, math.huge

-- The box of a list of ops ({ x0, y0, x1, y1 }), `extent` measuring each (the
-- view's, which knows a laid out text box; Deck.opBox otherwise). Nil when empty.
function Make.bounds(ops, extent)
    extent = extent or Deck.opBox
    local x0, y0, x1, y1 = huge, huge, -huge, -huge
    for _, op in ipairs(ops) do
        local a, b, c, d = extent(op)
        if a and a == a and c == c then
            x0, y0, x1, y1 = min(x0, a), min(y0, b), max(x1, c), max(y1, d)
        end
    end
    if x0 > x1 then return nil end
    return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

-- Copies of `ops` that can go on a card: a link to a page of another notebook
-- would lead nowhere from a deck, so links are left out.
function Make.copyOps(ops)
    local out = {}
    for _, op in ipairs(ops or {}) do
        if type(op) == "table" and op.kind ~= "link" then
            local c = Notebook.deepcopy(op)
            c.pinned = nil      -- (pinned to a book's page: meaningless on a card)
            out[#out + 1] = c
        end
    end
    return out
end

-- Move and scale copies of `ops` (and the rects in `rects`, in the same space)
-- into face `face` ({ x, y, w, h }). `box` is their bounds (Make.bounds). Returns
-- the ops, the rects, and the scale used.
function Make.fit(ops, box, face, rects)
    local m = floor(min(face.w, face.h) * Make.MARGIN)
    local bw, bh = max(1, box.x1 - box.x0), max(1, box.y1 - box.y0)
    local s = min((face.w - 2 * m) / bw, (face.h - 2 * m) / bh, Make.MAX_GROW)
    if s ~= s or s <= 0 then s = 1 end
    local out = {}
    for i, op in ipairs(ops) do
        local c = op
        Canvas.translateOp(c, -box.x0, -box.y0)
        if s ~= 1 then Transform.scale(c, 0, 0, s) end
        out[i] = c
    end
    local dx = face.x + floor((face.w - bw * s) / 2)
    local dy = face.y + floor((face.h - bh * s) / 2)
    for _, op in ipairs(out) do Canvas.translateOp(op, dx, dy) end
    local moved = {}
    for i, r in ipairs(rects or {}) do
        moved[i] = { x = floor((r.x - box.x0) * s + dx), y = floor((r.y - box.y0) * s + dy),
            w = max(4, floor(r.w * s)), h = max(4, floor(r.h * s)), id = r.id }
    end
    return out, moved, s
end

-- The words hidden in a passage are marked [like this]. Its paragraphs as
-- text box spans: on the question side ("front") each hidden part is a blank
-- box about its length, on the answer side ("back") it shows, bold and
-- underlined; without `side` the brackets stay as typed. Returns the paragraphs
-- and the length of the longest, in letters.
function Make.passageParas(text, side, italic)
    local paras = {}
    for para in (text .. "\n"):gmatch("([^\n]*)\n") do
        local spans = {}
        local function plain(t) if t ~= "" then spans[#spans + 1] = { t = t, i = italic or nil } end end
        if side then
            local pos = 1
            while true do
                local a, b, inner = para:find("%[([^%[%]]-)%]", pos)
                if not a then break end
                plain(para:sub(pos, a - 1))
                if inner:match("%S") then
                    if side == "front" then
                        local n = max(3, min(16, math.ceil(#inner * 0.6)))
                        spans[#spans + 1] = { t = "\u{00A0}" .. string.rep("\u{2007}", n) .. "\u{00A0}", hl = true }
                    else
                        spans[#spans + 1] = { t = inner, b = true, u = true, i = italic or nil }
                    end
                end
                pos = b + 1
            end
            plain(para:sub(pos))
        else
            plain(para)
        end
        if #spans == 0 then spans[1] = { t = "" } end
        paras[#paras + 1] = { spans = spans }
    end
    if #paras == 0 then paras[1] = { spans = { { t = "" } } } end
    return paras
end

-- Does `text` mark any words to hide?
function Make.hasHidden(text)
    return tostring(text or ""):find("%[[^%[%]]-%S[^%[%]]-%]") ~= nil
end

local function parasLength(paras)
    local out = {}
    for i, p in ipairs(paras) do
        local n = 0
        for _, sp in ipairs(p.spans) do n = n + #sp.t end
        out[i] = n
    end
    return out
end

-- A text box with `text` set to fit face `face`: the largest of a few sizes
-- whose lines, at a rough measure, fit its height; a passage too long even at
-- the smallest is cut short with an ellipsis. `o.label` adds a smaller line
-- under it (where the words are from); `o.italic` sets the passage in italics;
-- `o.center` centres it; `o.hide` = "front" | "back" shows the [marked] words
-- hidden or shown (Make.passageParas).
function Make.textOps(text, face, o)
    o = o or {}
    text = tostring(text or ""):gsub("\r", ""):gsub("%s+$", "")
    local m = floor(min(face.w, face.h) * Make.MARGIN)
    local w = face.w - 2 * m
    local room = face.h - 2 * m
    local label_h = o.label and room * 0.18 or 0
    -- (a letter is about half its size wide on average; a line 1.4 sizes high)
    local function linesAt(sz, lens)
        local per_line = max(1, floor(w / (sz * 0.52)))
        local lines = 0
        for _, n in ipairs(lens) do lines = lines + max(1, math.ceil(n / per_line)) end
        return lines
    end
    local paras = Make.passageParas(text, o.hide, o.italic)
    local lens = parasLength(paras)
    -- (the sizes are for a face about 560 wide, and grow with a wider one, so a
    -- short passage fills a large page as it does a small one)
    local k = max(1, face.w / 560)
    local size
    for _, sz in ipairs({ 44, 38, 33, 29, 26, 23, 20, 18, 16, 14 }) do
        sz = floor(sz * k)
        if linesAt(sz, lens) * sz * 1.4 <= room - label_h then size = sz; break end
    end
    if not size then
        -- too long for the card: as much as fits at the smallest size
        size = floor(14 * k)
        local per_line = max(1, floor(w / (size * 0.52)))
        local max_lines = max(1, floor((room - label_h) / (size * 1.4)))
        local keep = per_line * max_lines - 2
        local cut = text:sub(1, keep)
        cut = cut:gsub("[\128-\191]*$", ""):gsub("%s+%S*$", "")
        -- (a bracket left open would show as typed)
        if select(2, cut:gsub("%[", "")) > select(2, cut:gsub("%]", "")) then cut = cut:gsub("%[[^%]]*$", "") end
        paras = Make.passageParas(cut .. " \u{2026}", o.hide, o.italic)
        lens = parasLength(paras)
    end
    local box = Text.new{ x = face.x + m, y = face.y + m, w = w, size = size, align = o.center and "center" or "left" }
    box.paras = paras
    -- the words in the middle of the face, roughly
    local est = linesAt(size, lens) * size * 1.4
    box.y = face.y + m + max(0, floor((room - label_h - est) / 2))
    local out = { box }
    if o.label and o.label ~= "" then
        local lsize = max(12, floor(size * 0.6))
        local lb = Text.new{ x = face.x + m, y = box.y + est + floor(size * 0.6), w = w, size = lsize,
            align = o.center and "center" or "right" }
        lb.paras = { { spans = { { t = "\u{2014} " .. o.label, c = 0x666666 } } } }
        out[2] = lb
    end
    return out
end

-- The page a new card goes on in deck `nb`: an empty card page at the end if
-- there is one (a new deck starts with one), else a new page there. Returns
-- the page and its index.
function Make.newCardPage(nb)
    local last = nb.pages[#nb.pages]
    if last and #(last.ops or {}) == 0 and type(last.card) ~= "table" and Deck.isCardPage(nb, #nb.pages) then
        return last, #nb.pages
    end
    local page = nb:newPage()
    if nb.template.style ~= Deck.STYLE then page.paper = Deck.STYLE end
    nb.pages[#nb.pages + 1] = page
    return page, #nb.pages
end

-- Add a card to deck `nb`. spec:
--   front = { ops, box } and back = { ops, box } (either may be nil: a side to
--           write later), the ops already copies (Make.copyOps)
--   front_text / back_text = { text, label, italic, center }: a side of words
--   masks = { { x, y, w, h }, ... } in the front ops' space: a cover card
--   mode = "one" | "all", rev = true, src = where it came from
-- Returns the page and its index.
-- Fill the empty side of a card made earlier with one side only: spec.into =
-- { link or id, side = "front" | "back" } names it (its card.link, or its
-- page's id), and front / front_text or back / back_text (as for addCard) is
-- what goes there. Returns the page and its index, or nil and
-- "gone" (no such card any more) or "filled" (that side has ink now).
function Make.fillCard(nb, spec, now)
    now = now or os.time()
    local into = spec.into
    local page, index
    for i, p in ipairs(nb.pages) do
        if (into.id ~= nil and p.id == into.id)
            or (into.link and type(p.card) == "table" and p.card.link == into.link) then page, index = p, i end
    end
    if not page then return nil, "gone" end
    local front_face, back_face = Deck.faces(nb.w, nb.h)
    local face = into.side == "front" and front_face or back_face
    local ink = into.side == "front" and spec.front or spec.back
    local text = into.side == "front" and spec.front_text or spec.back_text
    local add
    if ink and ink.ops and #ink.ops > 0 and ink.box then add = Make.fit(ink.ops, ink.box, face)
    elseif text then add = Make.textOps(text.text, face, text) end
    if not add then return nil, "empty" end
    if Deck.faceHasInk(page, face) then return nil, "filled" end
    page.ops = page.ops or {}
    for _, op in ipairs(add) do page.ops[#page.ops + 1] = op end
    Deck.ensureCard(page, now)
    page.modified = now
    page.card.link = nil
    return page, index
end

function Make.addCard(nb, spec, now)
    now = now or os.time()
    if spec.into then return Make.fillCard(nb, spec, now) end
    local page, index = Make.newCardPage(nb)
    local front_face, back_face = Deck.faces(nb.w, nb.h)
    local ops = {}
    local masks
    if spec.front and spec.front.ops and #spec.front.ops > 0 and spec.front.box then
        local placed
        placed, masks = Make.fit(spec.front.ops, spec.front.box, front_face, spec.masks)
        for _, op in ipairs(placed) do ops[#ops + 1] = op end
    elseif spec.front_text then
        for _, op in ipairs(Make.textOps(spec.front_text.text, front_face, spec.front_text)) do ops[#ops + 1] = op end
        masks = spec.masks
    end
    if spec.back and spec.back.ops and #spec.back.ops > 0 and spec.back.box then
        local placed = Make.fit(spec.back.ops, spec.back.box, back_face)
        for _, op in ipairs(placed) do ops[#ops + 1] = op end
    elseif spec.back_text then
        for _, op in ipairs(Make.textOps(spec.back_text.text, back_face, spec.back_text)) do ops[#ops + 1] = op end
    end
    page.ops = ops
    page.created, page.modified = now, now
    local card = Deck.ensureCard(page, now)
    card.src = spec.src
    card.link = spec.link   -- (one side only: the other may be filled from a later passage)
    card.rev = spec.rev or nil
    -- (words hidden in a passage: asked the other way round it would give itself away)
    if spec.front_text and spec.front_text.hide then card.hid = true; card.rev = nil end
    if masks and #masks > 0 then Deck.setMasks(page, masks, spec.mode, now) end
    return page, index
end

-- A new, empty deck of w x h pages: one card page to write on, with `settings`.
function Make.newDeck(w, h, size, strength, settings)
    local nb = Notebook.new(w, h, { style = Deck.STYLE, size = size or 40, strength = strength or 45 })
    nb.deck = settings or {}
    return nb
end

return Make
