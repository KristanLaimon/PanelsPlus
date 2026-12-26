--[[
Filling the empty side of a card made earlier: anything selected (a passage of
a book, a note on the board, ink lassoed on a page) can be the answer of a card
that has only its question, or the question of one that has only its answer.

The card made last with one side is remembered (Store.OPEN), so the next
selection's card menu can offer it first ("Answer to ..."); "Add to a card..."
lists every card in the decks that still has a side to fill.

Used through items for a card menu: Fill.items(h, o) with o.part(side) giving
what goes on that side (Make.addCard's spec fields, as { back_text = ... } or
{ back = { ops, box } }) and o.add(path, spec) putting it in the deck (Store.addCard,
or the canvas's cardsAddTo when the deck may be open).
]]

local logger = require("logger")
local _ = require("ink/l10n")
local Deck = require("ink/cards/deck")
local Notebook = require("ink/notebook")
local Project = require("ink/project")
local Storage = require("ink/storage")
local Store = require("ink/cards/store")

local Fill = {}

-- Text cut short to `n` letters (whole letters), on one line.
function Fill.short(text, n)
    local q = tostring(text or ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if #q > n then q = q:sub(1, n - 3):gsub("[\192-\255][\128-\191]*$", ""):gsub("%s+$", "") .. "\u{2026}" end
    return q
end

-- The words typed on face `r` of a page (its text boxes), or nil for ink only.
local function faceText(page, r)
    local out = {}
    for _, op in ipairs(page.ops or {}) do
        if op.kind == "text" and type(op.paras) == "table" then
            local _x0, y0, _x1, y1 = Deck.opBox(op)
            local cy = y0 and (y0 + y1) / 2
            if cy and cy >= r.y and cy < r.y + r.h then
                for _i, para in ipairs(op.paras) do
                    for _j, sp in ipairs(para.spans or {}) do out[#out + 1] = sp.t or "" end
                    out[#out + 1] = " "
                end
            end
        end
    end
    local t = table.concat(out):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return t ~= "" and t or nil
end

-- Remember the card just made with side `empty` left to fill.
function Fill.remember(h, path, link, empty, quote)
    h:setSetting(Store.OPEN, link and { path = path, link = link, side = empty, quote = quote } or nil)
end

-- A new link for a card made with one side.
function Fill.newLink()
    return string.format("%x%06x", os.time(), math.random(0, 0xFFFFFF))
end

-- Every card in `decks` (Store.decks) with one side written and one empty: {
-- path, deck (name), id, n (its number in the deck), side (the empty one),
-- quote (the words on the written side, or nil), modified }, newest first.
function Fill.oneSided(decks)
    local out = {}
    for _i, d in ipairs(decks) do
        local data = Project.load(d.path)
        if data and Project.isNotebook(data) then
            local nb = Notebook.fromData(data)
            local front, back = Deck.faces(nb.w, nb.h)
            local n = 0
            for i, page in ipairs(nb.pages) do
                if Deck.isCardPage(nb, i) then
                    local f, b = Deck.faceHasInk(page, front), Deck.faceHasInk(page, back)
                    if f or b then n = n + 1 end
                    local masked = type(page.card) == "table" and page.card.masks and #page.card.masks > 0
                    if f ~= b and not masked then
                        out[#out + 1] = { path = d.path, deck = d.name, id = page.id,
                            link = type(page.card) == "table" and page.card.link or nil, n = n,
                            side = f and "back" or "front", quote = faceText(page, f and front or back),
                            modified = page.modified or 0 }
                    end
                end
            end
        end
    end
    table.sort(out, function(a, b) return a.modified > b.modified end)
    return out
end

-- Put o.part(side) on side `side` of card `into` ({ id or link }) of deck `path`.
local function fillInto(h, o, path, into, side)
    local spec = o.part(side)
    spec.into = { id = into.id, link = into.link, side = side }
    local index, err = o.add(path, spec)
    local open = h:getSetting(Store.OPEN)
    if type(open) == "table" and open.path == path and (open.link == into.link or err == "filled") then
        h:setSetting(Store.OPEN, nil)
    end
    if index then
        h:setSetting(Store.LAST, path)
        h:showNotice(side == "front" and _("Question added to the card.") or _("Answer added to the card."), 2)
        if o.done then o.done() end
    elseif err == "filled" then
        h:tell(side == "front" and _("That card has its question already.") or _("That card has its answer already."))
    elseif err == "gone" then
        h:tell(_("That card is not in its deck any more."))
    else
        logger.warn("Ink Away cards: could not fill the card:", err)
        h:tell(_("Could not save.\n") .. tostring(err))
    end
end

-- The list of cards with a side to fill, to choose one.
local function pick(h, o)
    local cards = Fill.oneSided(h:cardsDecks())
    local items = {}
    for _i, c in ipairs(cards) do
        local what = c.quote and ("\u{201C}" .. Fill.short(c.quote, 30) .. "\u{201D}")
            or string.format(_("Card %d"), c.n)
        local need = c.side == "front" and _("needs a question") or _("needs an answer")
        items[#items + 1] = { label = string.format("%s  \u{00B7}  %s  \u{00B7}  %s", c.deck, what, need),
            -- (link too: it is how fillInto tells whether this is the card the
            --  card menu is still offering to fill, see below)
            cb = function() fillInto(h, o, c.path, { id = c.id, link = c.link }, c.side) end }
    end
    -- Nothing to fill: the sheet says so and, its only way out being the way back,
    -- goes back to the menu it was opened from rather than leaving a bare screen.
    local empty = #items == 0
    h:chooseFromList{ title = _("Add to which card?"), items = items, field = "_cards_fill",
        close_text = empty and _("Back") or _("Cancel"), per = 6,
        empty = _("Every card has both sides. A card made with one side shows here until the other is added."),
        on_back = empty and o.back or nil }
end

-- The card menu's items for filling a card: the card made last with one side
-- (when there is one), then "Add to a card...".
function Fill.items(h, o)
    local items = {}
    local open = h:getSetting(Store.OPEN)
    if type(open) == "table" and type(open.path) == "string" and Storage.exists(open.path) then
        local label
        if open.quote then
            label = string.format(open.side == "front" and _("Question for \u{201C}%s\u{201D}")
                or _("Answer to \u{201C}%s\u{201D}"), Fill.short(open.quote, 34))
        else   -- (a card of ink: named by its deck)
            label = string.format(open.side == "front" and _("Question for the last card in %s")
                or _("Answer to the last card in %s"), Storage.stem(open.path))
        end
        items[1] = { label = label, dark = true, icon = "cards",
            cb = function() fillInto(h, o, open.path, { link = open.link }, open.side) end }
    end
    items[#items + 1] = { label = _("Add to a card\u{2026}"), cb = function() pick(h, o) end }
    return items
end

return Fill
