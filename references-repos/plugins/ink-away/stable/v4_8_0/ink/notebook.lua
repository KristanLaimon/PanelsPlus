--[[
The notebook model: an ordered list of pages of one size, plus the ruling
template they share. A page is { id, ops, src, created, modified }, and may have
a title, a star, its own paper style and the book chapter it is about (book
notes, see ink/reader/booknotes.lua): its ops work like a drawing's, `src`
keeps it tied to its page of an imported PDF through inserts, duplicates, moves
and deletes (a blank inserted page has none), and the rest stays with the page
wherever it moves. The view keeps the current
page in its canvas and syncs it back on navigation. Plain Lua, so the headless
tests drive it.
]]

local Notebook = {}
Notebook.__index = Notebook

-- The clock pages are stamped with (replaced in the tests).
Notebook.now = os.time

-- Deep copy a value (ops hold nested tables), so a duplicated page shares no
-- state with the page it came from.
local function deepcopy(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, val in pairs(v) do out[k] = deepcopy(val) end
    return out
end
Notebook.deepcopy = deepcopy

-- A copy of a flashcard's card table for a copied page: what it asks and where
-- it came from, but not what was remembered of it (the copy is a new card).
function Notebook.freshCard(card)
    if type(card) ~= "table" then return nil end
    local c = deepcopy(card)
    c.s, c.sus = nil, nil
    c.t = Notebook.now()
    return c
end

-- A blank page with the next free id, tied to PDF page `src` if given.
function Notebook:newPage(src)
    local id = self.next_id or 1
    self.next_id = id + 1
    local t = Notebook.now()
    return { id = id, ops = {}, src = src, created = t, modified = t }
end

-- A new notebook of w x h pages; template is { style = "lines"|"grid"|"dots"|"blank", size = px }.
function Notebook.new(w, h, template)
    local nb = setmetatable({
        w = w,
        h = h,
        template = template or { style = "lines", size = 40 },
        index = 1,
        next_id = 1,
    }, Notebook)
    nb.pages = { nb:newPage() }   -- start with one blank page
    return nb
end

-- A notebook over an imported PDF: one blank ink layer per PDF page.
function Notebook.forPdf(w, h, template, count)
    local nb = Notebook.new(w, h, template)
    nb.next_id = 1
    local pages = {}
    for i = 1, count do pages[i] = nb:newPage(i) end
    nb.pages = pages
    return nb
end

-- The fields a page keeps besides its ops.
local PAGE_FIELDS = { "id", "src", "created", "modified", "title", "star", "paper", "book", "card", "wx", "hx" }

-- Normalise a loaded page: older files store a page as a bare ops array, newer
-- ones as { ops = ..., src = ... }, and only the newest carry ids and times.
local function normPage(p)
    if type(p) ~= "table" then return { ops = {} } end
    if p.ops == nil and p.src == nil and p.id == nil then return { ops = p } end   -- a bare ops array
    local page = { ops = p.ops or {} }
    for _, k in ipairs(PAGE_FIELDS) do page[k] = p[k] end
    return page
end

-- Rebuild a notebook from a parsed project (Project.deserialize output, v2).
-- Pages from older files get ids here.
function Notebook.fromData(data)
    local nb = Notebook.new(data.w, data.h, data.template)
    if type(data.pages) == "table" and #data.pages > 0 then
        local pages, top = {}, 0
        for i = 1, #data.pages do
            pages[i] = normPage(data.pages[i])
            if type(pages[i].id) == "number" and pages[i].id > top then top = pages[i].id end
        end
        nb.next_id = top + 1
        for _, page in ipairs(pages) do
            if type(page.id) ~= "number" then page.id = nb.next_id; nb.next_id = nb.next_id + 1 end
        end
        nb.pages = pages
    end
    -- a deck's settings (see ink/cards/deck.lua)
    if type(data.deck) == "table" then nb.deck = deepcopy(data.deck) end
    nb.wx, nb.hx = tonumber(data.wx), tonumber(data.hx)
    nb.index = 1
    return nb
end

function Notebook:count() return #self.pages end
function Notebook:currentOps() return self.pages[self.index].ops end
function Notebook:setCurrentOps(ops) self.pages[self.index].ops = ops or {} end
function Notebook:currentSrc() return self.pages[self.index].src end
function Notebook:srcOf(i) return self.pages[i] and self.pages[i].src end

-- Stamp page i (the current page by default) as changed now.
function Notebook:touch(i)
    local page = self.pages[i or self.index]
    if page then page.modified = Notebook.now() end
end

-- Does any page hold ink, text or pictures?
function Notebook:hasInk()
    for _, page in ipairs(self.pages) do
        if page.ops and #page.ops > 0 then return true end
    end
    return false
end

-- Move to page i (1-based). Returns true if it moved.
-- Pages can be larger than the screen that shows them (a wiring diagram that
-- needs more room than one): the notebook keeps how many times wider and taller
-- its pages are, wx and hx, and a page given a size of its own keeps its own
-- two, as it keeps its own paper. Each is one of SIZE_STEPS, and a page is no
-- more than SIZE_AREA times the area, as its bitmaps are that many times a
-- screen's.
Notebook.SIZE_STEPS = { 1, 1.5, 2, 3 }
Notebook.SIZE_AREA = 6

local function times(v)
    v = tonumber(v) or 1
    if v ~= v or v < 1 then return 1 end
    return math.min(v, Notebook.SIZE_STEPS[#Notebook.SIZE_STEPS])
end

-- How many times wider and taller the notebook's pages are.
function Notebook:bookTimes()
    return times(self.wx), times(self.hx)
end

-- Make the notebook's pages wx by hx times. False when that is too large.
function Notebook:setBookTimes(wx, hx)
    wx, hx = times(wx), times(hx)
    if wx * hx > Notebook.SIZE_AREA then return false end
    self.wx, self.hx = wx > 1 and wx or nil, hx > 1 and hx or nil
    return true
end

-- Has page i (the current one by default) a size of its own?
function Notebook:pageHasOwnSize(i)
    local page = self.pages[i or self.index]
    return page ~= nil and (page.wx ~= nil or page.hx ~= nil)
end

-- How many times wider and taller page i is: its own, or the notebook's.
function Notebook:pageTimes(i)
    local page = self.pages[i or self.index]
    if page and (page.wx ~= nil or page.hx ~= nil) then return times(page.wx), times(page.hx) end
    return self:bookTimes()
end

function Notebook:pageIsLarge(i)
    local wx, hx = self:pageTimes(i)
    return wx > 1 or hx > 1
end

-- Page i's size, for pages that are w x h at one time (the notebook's own by
-- default: the screen showing it may give another, see the view's nbShapePage).
function Notebook:pageSize(i, w, h)
    local wx, hx = self:pageTimes(i)
    w, h = w or self.w, h or self.h
    return math.floor(w * wx + 0.5), math.floor(h * hx + 0.5)
end

-- Give page i a size of its own, wx by hx times, or with neither the
-- notebook's again. False when that is too large.
function Notebook:setPageTimes(i, wx, hx)
    local page = self.pages[i or self.index]
    if not page then return false end
    if wx == nil and hx == nil then
        page.wx, page.hx = nil, nil
        return true
    end
    wx, hx = times(wx), times(hx)
    if wx * hx > Notebook.SIZE_AREA then return false end
    page.wx, page.hx = wx, hx
    return true
end

function Notebook:gotoPage(i)
    if not i or i < 1 or i > #self.pages or i == self.index then return false end
    self.index = i
    return true
end

-- The ruling page i (the current page by default) is drawn with: the notebook's
-- template, or a view of it with the page's own paper style. The same table
-- comes back while nothing changes, so callers can compare it, and size and
-- strength still follow the notebook's.
function Notebook:pageTemplate(i)
    local page = self.pages[i or self.index]
    local style = page and page.paper
    if not style or style == self.template.style then return self.template end
    if self._views_for ~= self.template then self._views, self._views_for = {}, self.template end
    local view = self._views[style]
    if not view then
        view = setmetatable({ style = style }, { __index = self.template })
        self._views[style] = view
    end
    return view
end

-- Insert a blank page after the current one, on the same paper, and move to it.
-- Returns the index.
function Notebook:addPage()
    local page = self:newPage()
    page.paper = self.pages[self.index] and self.pages[self.index].paper
    table.insert(self.pages, self.index + 1, page)
    self.index = self.index + 1
    return self.index
end

-- Insert a blank page before the current one, on the same paper, and move to it.
-- Returns the index.
function Notebook:insertPageBefore()
    local page = self:newPage()
    page.paper = self.pages[self.index] and self.pages[self.index].paper
    table.insert(self.pages, self.index, page)
    return self.index
end

-- Duplicate the current page (ink, source, title and paper), place it after, and
-- move to it. The copy is a new page with its own id.
function Notebook:duplicatePage()
    local p = self.pages[self.index]
    local copy = self:newPage(p.src)
    copy.ops, copy.title, copy.paper = deepcopy(p.ops), p.title, deepcopy(p.paper)
    copy.wx, copy.hx = p.wx, p.hx
    copy.card = Notebook.freshCard(p.card)
    table.insert(self.pages, self.index + 1, copy)
    self.index = self.index + 1
    return self.index
end

-- Move the current page one step earlier (-1) or later (+1). Returns the index.
function Notebook:movePage(dir)
    return self:movePageTo(self.index + (dir or 0))
end

-- Move the current page to position n (kept within the notebook) and follow it.
-- Returns the index.
function Notebook:movePageTo(n)
    n = math.max(1, math.min(#self.pages, math.floor(n or self.index)))
    if n == self.index then return self.index end
    local page = table.remove(self.pages, self.index)
    table.insert(self.pages, n, page)
    self.index = n
    return n
end

-- Move the pages in `set` ({ [page] = true }), keeping their order, so the
-- first of them becomes page n of the notebook (n is kept within it). The
-- current page stays the one shown. Returns the index of the first moved page,
-- or nil when `set` holds none of this notebook's pages.
function Notebook:movePagesTo(set, n)
    local moving, rest = {}, {}
    for _, p in ipairs(self.pages) do
        if set[p] then moving[#moving + 1] = p else rest[#rest + 1] = p end
    end
    if #moving == 0 then return nil end
    local current = self.pages[self.index]
    n = math.max(1, math.min(#rest + 1, math.floor(tonumber(n) or 1)))
    local out = {}
    for i = 1, n - 1 do out[#out + 1] = rest[i] end
    for _, p in ipairs(moving) do out[#out + 1] = p end
    for i = n, #rest do out[#out + 1] = rest[i] end
    self.pages = out
    for i, p in ipairs(out) do if p == current then self.index = i end end
    return n
end

-- A new notebook of copies of the pages in `list` (in that order, each a
-- notebook's page) with this notebook's size, paper and PDF, numbered from its
-- first page. Each copy keeps its paper and, from this notebook, its PDF page.
function Notebook:extract(list)
    local template = deepcopy(self.template)
    local nb = Notebook.new(self.w, self.h, template)
    nb.wx, nb.hx = self.wx, self.hx
    nb.pages, nb.next_id = {}, 1
    for _, page in ipairs(list) do
        local i
        for k, p in ipairs(self.pages) do if p == page then i = k end end
        nb:putPage(page, true, i and self:pageTemplate(i).style or page.paper)
    end
    if #nb.pages == 0 then nb.pages = { nb:newPage() } end
    nb.index = 1
    return nb
end

-- Take page i out of the notebook and return it, keeping the current page where
-- it is. Returns nil when it is the only page.
function Notebook:takePage(i)
    if #self.pages <= 1 or not self.pages[i] then return nil end
    local page = table.remove(self.pages, i)
    if i < self.index or self.index > #self.pages then self.index = math.max(1, self.index - 1) end
    return page
end

-- Add a copy of `page` (from this or another notebook, or a template) as a new
-- page with its own id, at position `at` (the end by default), on paper
-- `style` (the paper it had where it came from), so it looks the same here. Its
-- tie to a PDF page is kept only when it comes from the same PDF (`same_pdf`).
-- Returns the new page's index.
function Notebook:putPage(page, same_pdf, style, at)
    local copy = self:newPage(same_pdf and page.src or nil)
    style = style or page.paper
    copy.ops, copy.title, copy.star = deepcopy(page.ops or {}), page.title, page.star
    copy.card = deepcopy(page.card)   -- (a card moved to another deck keeps what was learnt)
    copy.paper = (style and style ~= self.template.style) and style or nil
    at = math.max(1, math.min(#self.pages + 1, at or #self.pages + 1))
    table.insert(self.pages, at, copy)
    if at <= self.index then self.index = self.index + 1 end
    return at
end

-- Put `page` itself back (a page taken out earlier, kept in the trash) at
-- position `at`, keeping its id, so links to it work again, unless another
-- page has that id now. Returns its index.
function Notebook:insertPage(page, at)
    local taken = type(page.id) ~= "number"
    for _, p in ipairs(self.pages) do if p.id == page.id then taken = true end end
    if taken then
        page.id = self.next_id or 1
        self.next_id = page.id + 1
    elseif page.id >= (self.next_id or 1) then
        self.next_id = page.id + 1
    end
    page.ops = page.ops or {}
    at = math.max(1, math.min(#self.pages + 1, at or #self.pages + 1))
    table.insert(self.pages, at, page)
    if at <= self.index and #self.pages > 1 then self.index = self.index + 1 end
    return at
end

-- Remove the current page (never below one page). Returns the new index.
function Notebook:deletePage()
    if #self.pages <= 1 then
        self.pages[1] = self:newPage()
        self.index = 1
    else
        table.remove(self.pages, self.index)
        if self.index > #self.pages then self.index = #self.pages end
    end
    return self.index
end

return Notebook
