--[[
Flashcards in the canvas: finding the decks in the library, reading and saving
them, drawing their cards, and the ways a card is made from what is on a page.
The screens themselves are in ink/cards/ui/; the cards' rules in ink/cards/.

A deck is a notebook (see ink/cards/deck.lua). The Cards screens open over the
canvas, which draws the cards' sides with its own page drawing, so a card looks
exactly as its page does. A deck that is open in the canvas is changed there and
saved as the canvas saves; any other is read from its file and written back.

Part of InkAwayView (see ink/view.lua).
]]

local Blitbuffer = require("ffi/blitbuffer")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("ink/l10n")
local Deck = require("ink/cards/deck")
local FSRS = require("ink/cards/fsrs")
local Library = require("ink/library")
local Log = require("ink/cards/log")
local Look = require("ink/cards/look")
local Make = require("ink/cards/make")
local Notebook = require("ink/notebook")
local Project = require("ink/project")
local Storage = require("ink/storage")
local Store = require("ink/cards/store")

local floor, max, min = math.floor, math.max, math.min
local S = Look.S

local InkAwayView = {}

local FACES_KEPT = 8
local LAST_DECK = Store.LAST

------------------------------------------------------------------------------
-- The decks in the library
------------------------------------------------------------------------------

-- Every deck in the library (see Store.decks).
function InkAwayView:cardsDecks()
    return Store.decks(self:libraryDir())
end

-- Forget what was read of `path` (it was written here).
function InkAwayView:cardsForget(path)
    Store.forget(path)
end

------------------------------------------------------------------------------
-- A sitting of the Cards screens
------------------------------------------------------------------------------

-- Set up for the Cards screens: the decks read while they are open, the
-- sides drawn, where the answers are logged.
function InkAwayView:cardsBegin()
    if self._cards then return self._cards end
    self:flushPending()
    if self.editing_text then self:finishTextEdit(true) end
    self:resetLasso()
    if self.notebook then self:nbSyncOut() end
    self:saveDocument()
    Look.setColourScreen(self:colorScreen())
    Log.setPath(Storage.join(Storage.settingsDir(), "inkaway-cards.log"))
    self._cards = { docs = {}, faces = {}, order = {}, screens = {} }
    return self._cards
end

-- The Cards screens are all closed: drop what they kept, and show the open
-- notebook as it is now (a card on it may have changed).
function InkAwayView:cardsEnd()
    self._leave_after_cards = nil   -- (left for a notebook or the library: stay in Ink Away)
    local c = self._cards
    if not c then return end
    for _k, f in pairs(c.faces) do
        if f.front then f.front:free() end
        if f.back then f.back:free() end
    end
    self._cards = nil
    Look.free()
    pcall(Log.trim)
    if self.notebook and c.touched_open then
        self:nbLoad()
        UIManager:setDirty(self, "ui")
    end
end

-- The deck at `path`: { nb, path, open, data, cache }. The open notebook is
-- used as it is; any other is read once per sitting. Nil when it cannot be read.
function InkAwayView:cardsDoc(path)
    local c = self:cardsBegin()
    if path == self.doc_path and self.notebook then
        self:nbSyncOut()
        return { nb = self.notebook, path = path, open = true }
    end
    local doc = c.docs[path]
    if doc then return doc end
    local data, err = Project.load(path)
    if not (data and Project.isNotebook(data)) then
        logger.warn("Ink Away cards: could not read", path, err)
        return nil
    end
    local nb = Notebook.fromData(data)
    self:adoptScreenSize(nb)
    doc = { nb = nb, path = path, data = data, cache = setmetatable({}, { __mode = "k" }) }
    c.docs[path] = doc
    return doc
end

-- Save deck `doc`; `pages` are the pages whose card or ink changed, `drawn`
-- says their ink did (the thumbnails go then). Returns whether it was written.
function InkAwayView:cardsSave(doc, pages, drawn)
    local ok, err
    if doc.open then
        for _i, p in ipairs(pages or {}) do
            if self._page_cache then self._page_cache[p] = nil end
            if drawn then self:dropPageThumb(p) end
        end
        if self._cards then self._cards.touched_open = true end
        self:markDirty()
        ok = self:saveDocument(true)
    else
        for _i, p in ipairs(pages or {}) do doc.cache[p] = nil end
        ok, err = Project.saveNotebook(doc.nb, doc.path, doc.cache, { export = doc.data and doc.data.export })
        if not ok then
            logger.warn("Ink Away cards: could not save", doc.path, err)
            self:tell(_("Could not save.\n") .. tostring(err))
        end
    end
    if ok then
        Store.forget(doc.path)
        if drawn then pcall(self.dropThumbs, self, doc.path) end
        local sok, Sync = pcall(require, "ink/sync/manager")   -- (cloud sync: a change is waiting)
        if sok then pcall(Sync.noteChanged) end
    end
    return ok
end

-- The page with id `id` in deck `doc`, and its index.
function InkAwayView:cardsPage(doc, id)
    for i, p in ipairs(doc.nb.pages) do
        if p.id == id then return p, i end
    end
end

-- A deck's colour (Look.colour), from its settings.
function InkAwayView:cardsColour(deck)
    return Look.colour(type(deck) == "table" and deck.color or nil)
end

------------------------------------------------------------------------------
-- Drawing the sides of a card
------------------------------------------------------------------------------

-- Page i of deck notebook `nb` drawn without its paper's marks, w wide.
function InkAwayView:cardsPageImage(nb, i, w)
    local page = nb.pages[i]
    if not page then return nil end
    local W, H = nb.w, nb.h
    local v = self.view
    local scratch = Blitbuffer.new(W, H, self.canvas_bb and self.canvas_bb:getType() or Blitbuffer.TYPE_BBRGB32)
    local t = nb:pageTemplate(i)
    local blank = setmetatable({ style = "blank" }, { __index = t })
    local cw, ch = v.canvas_w, v.canvas_h
    v.canvas_w, v.canvas_h = W, H
    local ok, err = pcall(function()
        self:trueColours(function()
            self:withOwnImageCache(function() self:composeInto(scratch, page.ops or {}, nil, blank) end)
        end)
    end)
    v.canvas_w, v.canvas_h = cw, ch
    if not ok then
        scratch:free()
        logger.warn("Ink Away cards: could not draw a card:", err)
        return nil
    end
    w = max(1, floor(w))
    local h = max(1, floor(H * w / W))
    if w == W then return scratch end
    local img = RenderImage:scaleBlitBuffer(scratch, w, h, false)
    if img ~= scratch then scratch:free() end
    return img
end

-- The two sides of card page `page` of deck `doc`, each fitted into fw x fh
-- (they keep the page's halves' shape): front, back. They are kept for the
-- sitting (the caller must not free them).
function InkAwayView:cardsFaces(doc, page, fw, fh)
    local c = self:cardsBegin()
    local nb = doc.nb
    local half = floor(nb.h / 2)
    -- the widest the halves can be shown in fw x fh
    local w = floor(min(fw, fh * nb.w / half))
    local key = table.concat({ doc.path, tostring(page.id), tostring(page.modified), w }, "|")
    local f = c.faces[key]
    if f then return f.front, f.back, f.scale end
    local index
    for i, p in ipairs(nb.pages) do if p == page then index = i end end
    if not index then return nil end
    local img = self:cardsPageImage(nb, index, w)
    if not img then return nil end
    local ih = img:getHeight()
    local top = floor(ih / 2)
    local front = Blitbuffer.new(w, top, img:getType())
    front:blitFrom(img, 0, 0, 0, 0, w, top)
    local back = Blitbuffer.new(w, ih - top, img:getType())
    back:blitFrom(img, 0, 0, 0, top, w, ih - top)
    img:free()
    f = { front = front, back = back, scale = w / nb.w }
    c.faces[key] = f
    table.insert(c.order, 1, key)
    while #c.order > FACES_KEPT do
        local old = table.remove(c.order)
        local of = c.faces[old]
        if of then
            if of.front then of.front:free() end
            if of.back then of.back:free() end
            c.faces[old] = nil
        end
    end
    return front, back, w / nb.w
end

-- The box of what is drawn on `bb` (anything not near white), looked for on
-- every other pixel: x0, y0, x1, y1, or nil when it is blank.
local function inkBox(bb)
    local w, h = bb:getWidth(), bb:getHeight()
    local x0, y0, x1, y1
    for y = 0, h - 1, 2 do
        for x = 0, w - 1, 2 do
            local c = bb:getPixel(x, y):getColorRGB32()
            if c.r + c.g + c.b < 700 then
                if not x0 then x0, y0, x1, y1 = x, y, x, y
                else
                    if x < x0 then x0 = x end
                    if x > x1 then x1 = x end
                    if y > y1 then y1 = y end
                end
            end
        end
    end
    return x0, y0, x1, y1
end

-- A small picture of a card's question side, fitted into w x h, for the grids
-- and the decks' top cards: cut to what is written on it (a word in the middle
-- of a wide side would be a speck), drawn once and kept in the cache folder by
-- the page's id and when it changed. The caller frees it. `kept_only`: only one
-- already in the cache folder (nil when it would have to be drawn).
function InkAwayView:cardsThumb(doc, page, w, h, kept_only)
    local name = string.format("%s-card%s-%d-%dx%d-c.png", Library.pathCode(doc.path), tostring(page.id),
        page.modified or 0, w, h)
    local file = Storage.join(Storage.cacheDir(), name)
    if Storage.exists(file) then
        local ok, bb = pcall(function() return RenderImage:renderImageFile(file, false) end)
        if ok and bb then return bb end
    end
    if kept_only then return nil end
    local nb = doc.nb
    local index
    for i, p in ipairs(nb.pages) do if p == page then index = i end end
    if not index then return nil end
    local half = floor(nb.h / 2)
    local fw = floor(min(w, h * nb.w / half))
    -- (drawn larger, so the part cut out is still sharp when it is scaled up)
    local rw = floor(min(nb.w, fw * 2.5))
    local img = self:cardsPageImage(nb, index, rw)
    if not img then return nil end
    local top = floor(img:getHeight() / 2)
    local x0, y0, x1, y1 = inkBox(img:viewport(0, 0, rw, top))
    local cx, cy, cw, ch = 0, 0, rw, top
    if x0 then
        -- the ink with a margin, in the shape of the space it goes in
        local m = floor(min(rw, top) * 0.06)
        cx, cy = max(0, x0 - m), max(0, y0 - m)
        cw, ch = min(rw, x1 + m + 2) - cx, min(top, y1 + m + 2) - cy
        local want = w / h
        if cw / ch < want then
            local nw = min(rw, floor(ch * want))
            cx = max(0, min(rw - nw, cx - floor((nw - cw) / 2))); cw = nw
        else
            local nh = min(top, floor(cw / want))
            cy = max(0, min(top - nh, cy - floor((nh - ch) / 2))); ch = nh
        end
    end
    local s = min(w / cw, h / ch)
    local tw, th = max(1, floor(cw * s)), max(1, floor(ch * s))
    local crop = Blitbuffer.new(cw, ch, img:getType())
    crop:blitFrom(img, 0, 0, cx, cy, cw, ch)
    img:free()
    local thumb = RenderImage:scaleBlitBuffer(crop, tw, th, false)
    if thumb ~= crop then crop:free() end
    pcall(function() thumb:writePNG(file) end)
    return thumb
end

------------------------------------------------------------------------------
-- Answering
------------------------------------------------------------------------------

-- What a sitting needs of question `e` ({ deck = path, p = page id, k = key }):
-- { doc, page, index, key, state, masks, mode, name, colour }, or nil when the
-- card is gone (its page deleted, its deck moved).
function InkAwayView:cardsItem(e)
    local doc = self:cardsDoc(e.deck)
    if not doc then return nil end
    local page, index = self:cardsPage(doc, e.p)
    if not (page and Deck.isCardPage(doc.nb, index)) then return nil end
    local card = type(page.card) == "table" and page.card or {}
    local masks, group
    if e.k:sub(1, 1) == "g" then
        -- a cover card question: every part of the group is hidden together
        group = Deck.group(page, e.k:sub(2))
        if not group then return nil end
        masks = card.masks
    elseif e.k:sub(1, 1) == "m" then
        -- a question saved before groups existed
        local m = Deck.mask(page, e.k:sub(2))
        if not m then return nil end
        masks = card.masks
        group = { g = m.id, masks = { m } }
    end
    return { doc = doc, page = page, index = index, key = e.k, state = Deck.stateOf(page, e.k),
        masks = masks, group = group, mode = card.mode, rev = e.k == "r", src = card.src,
        name = Storage.stem(e.deck), colour = self:cardsColour(doc.nb.deck), deck = doc.nb.deck }
end

-- Answer question `it` (from cardsItem) with grade 1..4 after `secs` seconds.
-- Returns the new state and what undoing it needs.
function InkAwayView:cardsAnswer(it, grade, secs, now)
    now = now or os.time()
    local before = it.state
    local st = FSRS.answer(before, grade, now, FSRS.fuzzOf(it.doc.path .. "|" .. tostring(it.page.id) .. it.key))
    local undo = { doc = it.doc, page = it.page, key = it.key, before = before, had_card = type(it.page.card) == "table",
        started = before.st == "new" }
    Deck.setState(it.page, it.key, st, now)
    if before.st == "new" then
        it.doc.nb.deck = type(it.doc.nb.deck) == "table" and it.doc.nb.deck or {}
        Deck.noteStarted(it.doc.nb.deck, now)
    end
    self:cardsSave(it.doc, { it.page })
    Log.add(now, grade, before.st, secs)
    it.state = st
    return st, undo
end

-- Take back an answer (from cardsAnswer's undo record).
function InkAwayView:cardsUndo(u, now)
    if not u then return end
    if u.had_card then
        Deck.setState(u.page, u.key, u.before.st == "new" and nil or u.before, now)
    elseif type(u.page.card) == "table" and type(u.page.card.s) == "table" then
        u.page.card.s[u.key] = nil
    end
    if u.started and type(u.doc.nb.deck) == "table" then Deck.unnoteStarted(u.doc.nb.deck, now or os.time()) end
    self:cardsSave(u.doc, { u.page })
    Log.dropLast()
end

------------------------------------------------------------------------------
-- Making decks and cards
------------------------------------------------------------------------------

-- The folder new decks go in: Flashcards in the library (made when needed).
function InkAwayView:cardsDeckDir()
    return Store.deckDir(self:libraryDir())
end

-- Make an empty deck called `name` in folder `dir` (the Flashcards folder by
-- default). Returns its path, or nil and a message to show.
function InkAwayView:cardsNewDeck(name, dir, settings)
    local clean = Store.cleanName(name)
    if clean == "" then clean = _("Flashcards") end
    local path, err = Store.newDeck(dir or self:cardsDeckDir(), clean, self.screen_w, self.screen_h, settings,
        self.nb_size or self.grid_size or 40, self.nb_strength or self.grid_strength or 45)
    if not path then
        if err == "exists" then
            return nil, string.format(_("There is already something called \u{201C}%s\u{201D} here."), clean)
        end
        return nil, _("Could not save.\n") .. tostring(err)
    end
    self:setSetting(LAST_DECK, path)
    return path
end

-- Add a card (Make.addCard's spec) to the deck at `path`. Returns the page's
-- index, or nil.
function InkAwayView:cardsAddTo(path, spec)
    local doc = self:cardsDoc(path)
    if not doc then
        self:tell(_("Could not open that deck."))
        return nil
    end
    local page, index = Make.addCard(doc.nb, spec)
    if not page then return nil, index end
    if doc.open then
        -- (the page shown may have been the empty one the card went on)
        if doc.nb.index == index then self:nbLoad() end
    end
    if not self:cardsSave(doc, { page }, true) then return nil end
    self:setSetting(LAST_DECK, path)
    return index, doc
end

-- The deck to suggest first: the last one a card went to, if it is still there.
function InkAwayView:cardsLastDeck()
    local p = self:getSetting(LAST_DECK)
    if type(p) == "string" and Storage.exists(p) then return p end
end

-- When the Cards screens are not open, what was read for a card is dropped
-- again (a card made from a page reads its deck once).
function InkAwayView:cardsDone()
    if self._cards and #self._cards.screens == 0 then self:cardsEnd() end
end

------------------------------------------------------------------------------
-- The screens
------------------------------------------------------------------------------

-- Show Cards screen `screen` (made with host = self) over what is open, kept
-- in the sitting so Close leaves them all and the last one out ends it.
function InkAwayView:cardsShow(screen)
    local c = self:cardsBegin()
    local own_close = screen.on_close
    screen.on_close = function()
        for i = #c.screens, 1, -1 do
            if c.screens[i] == screen then table.remove(c.screens, i) end
        end
        if own_close then pcall(own_close) end
        if #c.screens == 0 and self._cards == c then
            UIManager:nextTick(function()
                if self._cards == c and #c.screens == 0 then self:cardsEnd() end
            end)
        end
    end
    screen.on_close_all = function() self:cardsLeave() end
    -- Back on the last screen leaves Cards as Close does
    screen.on_back_out = function()
        if #c.screens <= 1 then return self:cardsLeave() end
        screen:close()
    end
    c.screens[#c.screens + 1] = screen
    UIManager:show(screen)
    return screen
end

-- Close every Cards screen.
function InkAwayView:cardsCloseAll()
    local c = self._cards
    if not c then return end
    local list = {}
    for i, s in ipairs(c.screens) do list[i] = s end
    for i = #list, 1, -1 do UIManager:close(list[i]) end
end

-- Leave Cards with their Close: back to what is under them, or, when Ink Away
-- was opened for Flashcards alone (from a book or the file browser), back there.
function InkAwayView:cardsLeave()
    local leave = self._leave_after_cards
    self._leave_after_cards = nil
    self:cardsCloseAll()
    if not leave then return end
    if self._library then self._library:close() end
    UIManager:nextTick(function() self:closeCanvas() end)
end

-- Cards: the home of the decks. o.deck opens that deck over it.
function InkAwayView:openCards(o)
    o = o or {}
    local home = self:cardsShow(require("ink/cards/ui/home"):new{ host = self })
    if o.deck then self:openCardsDeck(o.deck, home) end
    return home
end

-- One deck: its cards and numbers, over `parent` (whose counts it updates).
function InkAwayView:openCardsDeck(path, parent)
    return self:cardsShow(require("ink/cards/ui/deckview"):new{ host = self, path = path, parent_screen = parent,
        flash_open = false })
end

-- Review the decks at `paths` (every deck when nil). o.from: the screen it was
-- started from (read again after), o.cram: every card that is not paused.
function InkAwayView:cardsStartReview(paths, o)
    o = o or {}
    local now = os.time()
    local want
    if paths then
        want = {}
        for _i, p in ipairs(paths) do want[p] = true end
    end
    local entries, new_left = {}, {}
    local count = 0
    for _i, d in ipairs(self:cardsDecks()) do
        if not want or want[d.path] then
            count = count + 1
            new_left[d.path] = Deck.newLeft(d.sum, now)
            for _k, e in ipairs(d.sum.list or {}) do
                entries[#entries + 1] = { deck = d.path, p = e.p, k = e.k, st = e.st or "new", due = e.due, sus = e.sus }
            end
        end
    end
    local Session = require("ink/cards/session")
    local session = Session.new(entries, now, { new_left = new_left, cram = o.cram, shuffle_new = o.cram })
    if session:left() == 0 then
        self:showNotice(o.cram and _("There are no cards to study.") or _("Nothing is due now."), 2)
        return
    end
    local title
    if paths and #paths == 1 then title = Storage.stem(paths[1])
    else title = o.cram and _("Study ahead") or _("Review") end
    local from = o.from
    return self:cardsShow(require("ink/cards/ui/review"):new{ host = self, session = session, title = title,
        on_close = function() if from and from.reload then pcall(from.reload, from) end end })
end

-- What a card's source is called, for its foot: the notebook and page, the
-- book, or the board. Nil when it has none.
function InkAwayView:cardsSourceLabel(src)
    if type(src) ~= "table" then return nil end
    if src.kind == "page" then
        local name = src.name or (src.path and Storage.stem(src.path)) or _("Notebook")
        return src.n and string.format(_("%s, page %d"), name, src.n) or name
    elseif src.kind == "book" then
        local t = src.title or _("Book")
        return src.label and (t .. " \u{00B7} " .. src.label) or t
    elseif src.kind == "board" then
        return src.name or (src.path and Storage.stem(src.path)) or _("Board")
    end
end

-- Go where a card came from: its notebook page, its passage in the book, its
-- board. The Cards screens close first.
function InkAwayView:cardsGoSource(src)
    if type(src) ~= "table" then return end
    if src.kind == "book" then
        local file = src.file
        if not (file and Storage.exists(file)) then
            self:tell(src.title and string.format(_("\u{201C}%s\u{201D} is not on this reader where it was."), src.title)
                or _("The book is not on this reader where it was."))
            return
        end
        self:cardsCloseAll()
        if self._library then self._library:close() end
        UIManager:nextTick(function()
            self:closeCanvas()
            require("ink/reader/book").goWhenOpen(file, src)
        end)
        return
    end
    local path = src.path
    if not (path and Storage.exists(path)) then
        self:tell(_("Where this card came from is not there any more."))
        return
    end
    self:cardsCloseAll()
    if self._library then self._library:close() end
    UIManager:nextTick(function()
        if src.kind == "board" then return self:openDocument(path) end
        if not self:openDocument(path) and self.doc_path ~= path then return end
        if self.notebook and src.id then
            for i, p in ipairs(self.notebook.pages) do
                if p.id == src.id then self:nbGoTo(i); break end
            end
        end
    end)
end

-- Open deck `path` in the canvas, on the card page with id `id` (to write on
-- it), or on a new card page when `id` is nil and `new` is set.
function InkAwayView:cardsOpenAt(path, id, new)
    self:cardsCloseAll()
    if self._library then self._library:close() end
    UIManager:nextTick(function()
        if not self:openDocument(path) and self.doc_path ~= path then return end
        local nb = self.notebook
        if not nb then return end
        local target
        if id then
            for i, p in ipairs(nb.pages) do if p.id == id then target = i end end
        elseif new then
            self:nbSyncOut()
            local _page, index = Make.newCardPage(nb)
            target = index
            self:markDirty()
        end
        if target and target ~= nb.index then self:nbGoTo(target) elseif new then self:nbLoad() end
        UIManager:setDirty(self, "ui")
    end)
end

function InkAwayView:cardsEdit(path, id) self:cardsOpenAt(path, id) end
function InkAwayView:cardsWriteNew(path) self:cardsOpenAt(path, nil, true) end

-- Pause or resume a card.
function InkAwayView:cardsSetPaused(doc, page, on)
    local card = Deck.ensureCard(page)
    card.sus = on and true or nil
    self:cardsSave(doc, { page })
end

-- Ask a card both ways (its answer side is also a question) or one way.
function InkAwayView:cardsSetBothWays(doc, page, on)
    local card = Deck.ensureCard(page)
    card.rev = on and true or nil
    if not on and type(card.s) == "table" then card.s.r = nil end
    self:cardsSave(doc, { page })
    if on then self:showNotice(_("It is asked the other way round from tomorrow."), 2) end
end

-- Forget what is known of a card, after asking.
function InkAwayView:cardsResetAsk(doc, page, cb)
    self:ask{ title = _("Start this card again?"),
        text = _("It is asked as a new card, as if you had never seen it."), ok_text = _("Start again"),
        on_ok = function()
            local card = Deck.ensureCard(page)
            card.s = nil
            self:cardsSave(doc, { page })
            if cb then cb() end
        end }
end

-- Delete a card (its page goes to the trash), after asking. A deck keeps one
-- page: the last card is emptied instead.
function InkAwayView:cardsDeleteAsk(doc, page, cb)
    local days = self:trashOn() and string.format(_("It stays in the trash for %d days."), require("ink/trash").KEEP_DAYS)
        or _("It can't be brought back.")
    self:ask{ title = _("Delete this card?"), text = days, ok_text = _("Delete"), ok_icon = "trash", on_ok = function()
        local nb = doc.nb
        local index
        for i, p in ipairs(nb.pages) do if p == page then index = i end end
        if not index then return end
        if nb:count() <= 1 then
            if not self:trashPage(doc.path, nb, index) then return end
            page.ops, page.card = {}, nil
            page.modified = os.time()
        else
            if not self:trashPage(doc.path, nb, index) then return end
            nb:takePage(index)
        end
        if doc.open then self:nbLoad() end
        self:cardsSave(doc, { page }, true)
        if cb then cb() end
    end }
end

-- The cover editor for card `id` of deck `path`; cb() once saved.
function InkAwayView:cardsCoverEdit(path, id, cb, on_cancel)
    local doc = self:cardsDoc(path)
    local page = doc and self:cardsPage(doc, id)
    if not page then return end
    return self:cardsShow(require("ink/cards/ui/cover"):new{ host = self, doc = doc, page = page,
        flash_open = false, on_saved = cb, on_cancel = on_cancel })
end

-- A new deck, named in a prompt; cb(path) once made.
function InkAwayView:cardsNewDeckPrompt(cb, dir)
    self:promptText{ title = _("New deck"), input = "", hint = _("Name, e.g. Spanish verbs"), ok_text = _("Make"),
        on_ok = function(text)
            local path, err = self:cardsNewDeck(text, dir)
            if not path then return self:tell(err) end
            if cb then cb(path) end
        end }
end

-- How cards are made, and how they are asked.
function InkAwayView:cardsGuide()
    self:tell(table.concat({
        _("Ways to make a card:"),
        "\u{2022} " .. _("Lasso writing on any page and choose Make card. Choose the answer the same way, or write it later."),
        "\u{2022} " .. _("Lasso a diagram and choose Cover-up card, then drag over the parts to hide. Each part is asked on its own."),
        "\u{2022} " .. _("Write straight into a deck: its paper has the question on the top half and the answer on the bottom half."),
        "\u{2022} " .. _("In a book, select a passage and choose Flashcard: the passage as the question, as the answer, or with words hidden."),
        "",
        _("Cards come back just before you would forget them. Answer honestly: Again if you did not know it, Good if you did. The better you know a card, the longer it waits."),
    }, "\n"), { title = _("Flashcards") })
end

-- A list of choices ({ label, key }) in a sheet; cb(choice).
function InkAwayView:cardsPickFrom(title, list, cb)
    local items = {}
    for _i, c in ipairs(list) do items[#items + 1] = { label = c.label, cb = function() cb(c) end } end
    self:chooseFromList{ title = title, items = items, field = "_cards_pick" }
end

local COLOUR_NAMES = { _("Blue"), _("Teal"), _("Red"), _("Purple"), _("Orange"), _("Green"), _("Pink"), _("Slate") }

-- A deck's menu (a hold on it, or its ... button). cb(path) after a change:
-- the new path after a rename or move, false when it was deleted.
function InkAwayView:cardsDeckMenu(path, cb, screen)
    local name = Storage.stem(path)
    local function done(p) if cb then cb(p) end end
    local items = {
        { label = _("Review now"), cb = function() self:cardsStartReview({ path }, { from = screen }) end },
        { label = _("Write a new card"), cb = function() self:cardsWriteNew(path) end },
        { label = _("Colour\u{2026}"), cb = function() self:cardsColourMenu(path, done) end },
        { label = _("New cards a day\u{2026}"), cb = function() self:cardsNewPerDay(path, done) end },
        { label = _("Open as notebook"), cb = function() self:cardsOpenAt(path) end },
        { label = _("Rename\u{2026}"), cb = function() self:cardsRenameDeck(path, done) end },
        { label = _("Move to folder\u{2026}"), cb = function()
            self:chooseLibraryFolder(path, function(dir)
                local new, err = self:moveInto(path, dir)
                if not new then return self:tell(_("Could not move it.\n") .. tostring(err)) end
                self:cardsMoved(path, new)
                done(new)
            end)
        end },
        { label = _("Delete deck\u{2026}"), cb = function()
            self:askDelete(name, false, function()
                if self._cards then self._cards.docs[path] = nil end
                if self:trashPath(path, false, Storage.dirName(path)) then
                    Store.forget(path)
                    done(false)
                end
            end)
        end },
    }
    self:chooseFromList{ title = name, items = items, field = "_cards_deck", per = 8 }
end

-- A deck's file moved or was renamed: what the sitting read of it follows.
function InkAwayView:cardsMoved(old, new)
    Store.forget(old)
    local c = self._cards
    if c and c.docs[old] then
        c.docs[new] = c.docs[old]
        c.docs[new].path = new
        c.docs[old] = nil
    end
    if self:getSetting(LAST_DECK) == old then self:setSetting(LAST_DECK, new) end
    self:refreshLibrary()
end

function InkAwayView:cardsRenameDeck(path, done)
    local old = Storage.stem(path)
    self:promptText{ title = _("Rename"), input = old, ok_text = _("Rename"),
        on_ok = function(text)
            local name = Store.cleanName(text)
            if name == "" or name == old then return end
            local new = Storage.join(Storage.dirName(path), name .. "." .. Project.EXT)
            if Storage.exists(new) and new:lower() ~= path:lower() then
                return self:tell(string.format(_("There is already something called \u{201C}%s\u{201D} here."), name))
            end
            if self.doc_path == path then self:saveDocument() end
            local ok, err = os.rename(path, new)
            if not ok then return self:tell(_("Could not rename.\n") .. tostring(err)) end
            local dir = Storage.dirName(path)
            pcall(function()
                local Folder = require("ink/folder")
                Folder.update(dir, function(d) Folder.rename(d, Storage.baseName(path), Storage.baseName(new)) end)
            end)
            self:pathMoved(path, new)
            self:cardsMoved(path, new)
            done(new)
        end }
end

function InkAwayView:cardsColourMenu(path, done)
    local function set(rgb)
        local doc = self:cardsDoc(path)
        if not doc then return end
        doc.nb.deck = type(doc.nb.deck) == "table" and doc.nb.deck or {}
        doc.nb.deck.color = rgb
        self:cardsSave(doc, {})
        done(path)
    end
    local items = { { label = _("Theme colour"), cb = function() set(nil) end } }
    for i, rgb in ipairs(Look.DECK_COLOURS) do
        items[#items + 1] = { label = COLOUR_NAMES[i], cb = function() set({ rgb[1], rgb[2], rgb[3] }) end }
    end
    self:chooseFromList{ title = _("Deck colour"), items = items, field = "_cards_colour", per = 9,
        note = not Look.colourScreen() and _("On this screen colours show as greys.") or nil }
end

function InkAwayView:cardsNewPerDay(path, done)
    local doc = self:cardsDoc(path)
    if not doc then return end
    local d = type(doc.nb.deck) == "table" and doc.nb.deck or {}
    local start = tonumber(d.new_per_day) or Deck.NEW_PER_DAY
    self:askNumber{ title = _("New cards a day"), value = start, min = 0, max = 100, step = 5,
        note = _("How many cards this deck starts each day. Cards already started keep coming back."),
        on_done = function(v)
            v = math.floor(v + 0.5)
            if v == start then return end
            doc.nb.deck = d
            d.new_per_day = v
            self:cardsSave(doc, {})
            done(path)
        end }
end

------------------------------------------------------------------------------
-- Making a card from a lasso
------------------------------------------------------------------------------

-- Pick a deck in a sheet: the last one used first, then the others, and New
-- deck. cb(path). With no deck yet, the new deck's name is asked straight away.
function InkAwayView:cardsChooseDeck(title, cb)
    local decks = self:cardsDecks()
    if #decks == 0 then
        return self:promptText{ title = _("New deck"), input = "", hint = _("Name, e.g. Spanish verbs"),
            description = _("Cards are kept in decks. Name your first one."), ok_text = _("Make"),
            on_ok = function(text)
                local path, err = self:cardsNewDeck(text)
                if not path then return self:tell(err) end
                cb(path)
            end }
    end
    local last = self:cardsLastDeck()
    local items = {}
    local function item(d, mark)
        local n = d.sum.n or 0
        local label = (mark and "\u{2605} " or "") .. d.name .. "  \u{00B7}  "
            .. (n == 1 and _("1 card") or string.format(_("%d cards"), n))
        return { label = label, cb = function() cb(d.path) end }
    end
    for _i, d in ipairs(decks) do if d.path == last then items[1] = item(d, true) end end
    for _i, d in ipairs(decks) do if d.path ~= last then items[#items + 1] = item(d) end end
    self:chooseFromList{ title = title or _("Add to which deck?"), items = items, field = "_cards_choose",
        close_text = _("Cancel"),
        footer = { { label = "+ " .. _("New deck\u{2026}"), cb = function()
            self:cardsNewDeckPrompt(function(path) cb(path) end)
        end } } }
end

-- Where the selection is from, for a card's "Go to source": the notebook page.
function InkAwayView:cardsSelectionSource()
    if not (self.notebook and self.doc_path and self.doc_written) then return nil end
    local page = self.notebook.pages[self.notebook.index]
    if not page then return nil end
    return { kind = "page", path = self.doc_path, id = page.id, n = self.notebook.index,
        name = Storage.stem(self.doc_path) }
end

-- The lasso selection, copied for a card: { ops, box }, or nil.
function InkAwayView:cardsTakeSelection()
    local sel = self.selection
    if not (sel and sel.bbox) then return nil end
    local ops = Make.copyOps(self:selectionOps())
    if #ops == 0 then return nil end
    local b = sel.bbox
    return { ops = ops, box = { x0 = b.x0, y0 = b.y0, x1 = b.x1, y1 = b.y1 } }
end

-- "Make card" on a lasso selection: it is the question; then the answer is
-- lassoed the same way (on this page or another), or left to write later.
-- `part` ("Make card" on something that is not a lasso selection: a copied part
-- of the screen, see ink/reader/capture.lua) is the card's side; without it the
-- lasso selection is.
function InkAwayView:cardsFromSelection(part)
    part = part or self:cardsTakeSelection()
    if not part then return end
    local src = self:cardsSelectionSource()
    self:closeSelectionMenu()
    self:dropSelection()
    local Fill = require("ink/cards/fill")
    local fills = Fill.items(self, {
        add = function(path, spec)
            local index, err = self:cardsAddTo(path, spec)
            self:cardsDone()
            if index then return index end
            return nil, type(err) == "string" and err or "gone"
        end,
        -- this sheet closes before "Add to a card..." opens its own: coming back
        -- rebuilds this one from the same part, rather than leaving the canvas
        back = function() self:cardsFromSelection(part) end,
        part = function(side) return side == "front" and { front = part } or { back = part } end })
    local items = {}
    if fills[2] then items[1] = fills[1] end
    items[#items + 1] = { label = _("Selection as the question"), cb = function()
        self._card_pending = { front = part, src = src }
        self:cardsPendingSheet()
    end }
    items[#items + 1] = { label = _("Selection as the answer"), cb = function()
        self:cardsChooseDeck(nil, function(path)
            local link = Fill.newLink()
            local index = self:cardsAddTo(path, { back = part, src = src, link = link })
            self:cardsDone()
            if not index then return end
            Fill.remember(self, path, link, "front", nil)
            self:showNotice(_("Card added. To give it a question, select the question and choose Make card."), 3)
        end)
    end }
    items[#items + 1] = fills[#fills]
    self:chooseFromList{ title = _("Make card"), field = "_cards_make", close_text = _("Cancel"), items = items }
end

-- What comes after the question was taken: lasso the answer, write it later, or
-- cancel the card.
function InkAwayView:cardsPendingSheet()
    local field = "_cards_pending"
    self:closeSheet(field)
    local content_w, gap = self:sheetWidth()
    local function close() self:closeSheet(field) end
    local build = function()
        local VerticalGroup = require("ui/widget/verticalgroup")
        local VerticalSpan = require("ui/widget/verticalspan")
        return VerticalGroup:new{ align = "left",
            self:sheetTitle(_("Question taken"), content_w, _("Cancel card"), function()
                close(); self._card_pending = nil
                self:showNotice(_("Card cancelled."), 1)
            end),
            VerticalSpan:new{ width = S(6) },
            self:sheetHint(_("Now lasso the answer, on this page or any other, and choose Use as the answer."), content_w, 15),
            VerticalSpan:new{ width = S(12) },
            self:actionButton(_("Lasso the answer"), content_w, function()
                close()
                self:setTool("lasso")
            end, true),
            VerticalSpan:new{ width = gap },
            self:actionButton(_("Write the answer later"), content_w, function()
                close(); self:cardsFinishPending(nil)
            end) }
    end
    self:showSheet(field, build)
end

-- The selection is the answer of the card being made.
function InkAwayView:cardsUseSelectionAsAnswer()
    local back = self:cardsTakeSelection()
    if not back then return end
    self:closeSelectionMenu()
    self:dropSelection()
    self:cardsFinishPending(back)
end

-- Put the card being made in a deck, with answer `back` (nil: to write later).
function InkAwayView:cardsFinishPending(back)
    local p = self._card_pending
    if not p then return end
    self:cardsChooseDeck(nil, function(path)
        self._card_pending = nil
        local link = not back and require("ink/cards/fill").newLink() or nil
        local index, doc = self:cardsAddTo(path, { front = p.front, back = back, src = p.src, link = link })
        self:cardsDone()
        if not index then return end
        if link then require("ink/cards/fill").remember(self, path, link, "back", nil) end
        local name = Storage.stem(path)
        if back then
            self:showNotice(string.format(_("Card added to \u{201C}%s\u{201D}."), name), 2)
        else
            self:ask{ title = string.format(_("Card added to \u{201C}%s\u{201D}"), name),
                text = _("Its answer side is empty. Write the answer on the bottom half of the card, or select the answer and choose Make card."),
                ok_text = _("Write it now"), cancel_text = _("Later"),
                on_ok = function()
                    self:setSetting(require("ink/cards/store").OPEN, nil)
                    local page = doc and doc.nb.pages[index]
                    self:cardsOpenAt(path, page and page.id)
                end }
        end
    end)
end

-- "Cover-up card" on a lasso selection: the selection is the card, and the parts
-- to hide are marked on it next. Left without a part, no card is made.
-- `front` as for cardsFromSelection: a part handed in, or else the lasso selection.
function InkAwayView:cardsCoverFromSelection(front)
    front = front or self:cardsTakeSelection()
    if not front then return end
    local src = self:cardsSelectionSource()
    self:closeSelectionMenu()
    self:dropSelection()
    self:cardsChooseDeck(nil, function(path)
        local index, doc = self:cardsAddTo(path, { front = front, src = src })
        if not index then return self:cardsDone() end
        local page = doc.nb.pages[index]
        local id = page.id
        self:cardsCoverEdit(path, id, function(n)
            if (n or 0) == 0 then self:cardsDropNew(doc, id) else
                self:showNotice(string.format(_("Card added to \u{201C}%s\u{201D}."), Storage.stem(path)), 2)
            end
        end, function() self:cardsDropNew(doc, id) end)
    end)
end

-- Take back a card just made (its cover was cancelled): its page goes, or is
-- emptied when it is the deck's only one.
function InkAwayView:cardsDropNew(doc, id)
    local page, index = self:cardsPage(doc, id)
    if not page then return end
    if doc.nb:count() <= 1 then
        page.ops, page.card = {}, nil
    else
        doc.nb:takePage(index)
    end
    if doc.open then self:nbLoad() end
    self:cardsSave(doc, { page }, true)
    self:showNotice(_("No card was made."), 1)
end

return InkAwayView
