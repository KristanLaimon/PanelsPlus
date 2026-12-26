--[[
Flashcards from a book: "Flashcard" in KOReader's menu of selected words. The
words become a highlight, as KOReader makes one, and the card is made from the
passage in one of three ways:

  * the passage as the question: what it means, what comes next, who said it;
    the answer is written on the card by hand, now or later;
  * the passage as the answer, to a question written by hand;
  * words of the passage hidden: the words to hide are marked [like this] in
    the passage, and the card asks for them, the passage showing round them.

The card keeps where it came from, so it can open the book at the passage. The
canvas is not open here: the sheets are those of the quick menu's stand-in for
it (ink/launcher.lua), and the card is written straight into the deck's file.
]]

local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("ink/l10n")
local Fill = require("ink/cards/fill")
local Store = require("ink/cards/store")
local Storage = require("ink/storage")

local CardsBook = {}

CardsBook.BUTTON = "06_inkaway_flashcard"   -- (KOReader orders by name: after Add to board)

local function host()
    return require("ink/launcher").newHost()
end

-- Where the passage is from, for the card: the book, the place in it, the words.
local function sourceOf(book, p)
    local src = {}
    for k, v in pairs(p.src or {}) do src[k] = v end
    src.kind = "book"
    local okt, info = pcall(book.notesInfo, book)
    src.title = okt and info and info.title or nil
    src.file = book.ui.document and book.ui.document.file
    return src
end

-- Add the card to a deck the user picks, then offer to write its other side.
-- `empty` ("front" | "back"): the card has that side empty, and the next
-- passage made into a card may fill it.
local function addToDeck(h, o, spec, write_note, empty)
    h:cardsChooseDeck(nil, function(path)
        local link = empty and Fill.newLink() or nil
        spec.link = link
        local index, err = o.add(path, spec, write_note ~= nil)
        if not index then
            logger.warn("Ink Away cards: could not add the card:", err)
            return h:tell(_("Could not save.\n") .. tostring(err))
        end
        h:setSetting(Store.LAST, path)
        Fill.remember(h, path, link, empty, Fill.short(o.text, 60))
        local name = Storage.stem(path)
        if write_note and o.open then
            h:ask{ title = string.format(_("Card added to \u{201C}%s\u{201D}"), name), text = write_note,
                ok_text = _("Write it now"), cancel_text = _("Later"),
                on_ok = function()
                    h:setSetting(Store.OPEN, nil)   -- (written by hand instead)
                    o.open(path)
                end }
        else
            h:showNotice(string.format(_("Card added to \u{201C}%s\u{201D}."), name), 2)
        end
    end)
end

-- The words to hide, marked in the passage in a prompt; then the card.
local function hideWords(h, o)
    h:promptText{ title = _("Hide words"), input = o.text, ok_text = _("Next"),
        description = _("Put [square brackets] round each word or phrase to hide. Each one is a gap on the card."),
        on_ok = function(typed)
            typed = tostring(typed or "")
            if not require("ink/cards/make").hasHidden(typed) then
                return h:tell(_("Nothing is marked to hide. Put [square brackets] round the words to hide."))
            end
            addToDeck(h, o, { front_text = { text = typed, hide = "front", label = o.label },
                back_text = { text = typed, hide = "back", label = o.label }, src = o.src })
        end }
end

-- The ways to make a card of words (a passage, a note's text), in a sheet of
-- host `h` (the canvas, a board, or the quick menu's stand-in). o: text, src,
-- label (under the words), add(path, spec, show) (puts the card in the deck:
-- index or nil, err; Store.addCard by default), open(path) (opens the deck to
-- write on the card; nil when it can't be from here).
function CardsBook.choose(h, o)
    o.add = o.add or Store.addCard
    local items = Fill.items(h, { add = o.add,
        -- (the sheet that opens from this one closes it first: this is how it
        --  comes back when there is nothing in it)
        back = function() CardsBook.choose(h, o) end,
        part = function(side)
            local text = { text = o.text, italic = true, label = o.label }
            return side == "front" and { front_text = text } or { back_text = text }
        end })
    -- (the menu's own ways first, the cards to fill after the one waiting)
    local fills = items
    items = {}
    if fills[2] then items[1] = fills[1] end
    items[#items + 1] = { label = _("Passage as the question"), cb = function()
        addToDeck(h, o, { front_text = { text = o.text, italic = true, label = o.label }, src = o.src },
            _("Its answer side is empty. Write the answer on the bottom half of the card, or select the answer and choose Flashcard."),
            "back")
    end }
    items[#items + 1] = { label = _("Passage as the answer"), cb = function()
        addToDeck(h, o, { back_text = { text = o.text, italic = true, label = o.label }, src = o.src },
            _("It needs a question: write it on the top half of the card, or select the question and choose Flashcard. Until then it is not asked."),
            "front")
    end }
    items[#items + 1] = { label = _("Hide words\u{2026}"), cb = function() hideWords(h, o) end }
    items[#items + 1] = fills[#fills]
    h:chooseFromList{ title = _("Flashcard"), field = "_cards_book", close_text = _("Cancel"),
        note = "\u{201C}" .. Fill.short(o.text, 120) .. "\u{201D}", items = items }
end

-- The card's kinds for a passage of the book.
function CardsBook.make(book, anno)
    local okp, p = pcall(book.passageOf, book, anno)
    if not (okp and p and p.text and p.text:match("%S")) then return end
    local src = sourceOf(book, p)
    CardsBook.choose(host(), { text = p.text, src = src, label = src.title,
        open = book.plugin and book.plugin.openCanvas and function(path) book.plugin:openCanvas(nil, path) end })
end

-- In a reader: the button on its menu of selected words.
function CardsBook.install(book)
    local ui = book and book.ui
    local hl = ui and ui.highlight
    if not (hl and type(hl.addToHighlightDialog) == "function" and ui.annotation) then return end
    hl:addToHighlightDialog(CardsBook.BUTTON, function(this, index)
        return {
            text = _("Flashcard"),
            enabled = index ~= nil or this.hold_pos ~= nil,
            callback = function()
                if index then
                    if this.highlight_dialog then UIManager:close(this.highlight_dialog) end
                    this.highlight_dialog = nil
                    this:clear()
                else   -- (a highlight in the reader's usual look, nothing asked)
                    index = this:saveHighlight(true)
                    this:onClose()
                end
                local anno = index and ui.annotation.annotations[index]
                if anno then
                    local ok, err = pcall(CardsBook.make, book, anno)
                    if not ok then logger.warn("Ink Away cards:", err) end
                end
            end,
        }
    end)
end

return CardsBook
