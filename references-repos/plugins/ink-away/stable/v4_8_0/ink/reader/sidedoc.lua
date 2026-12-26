--[[
A second document, read beside the book (split screen): any file KOReader opens
(EPUB, FB2, TXT, HTML, MOBI... laid out by crengine; PDF, DjVu, CBZ, XPS...
shown page by page), drawn into its own part of the screen and turned on its
own. It is opened apart from KOReader's reader: its own document object, laid
out for its part, with the reading settings saved for that book (its font, size,
spacing and margins), never changing them.

KOReader keeps one document object per file, so the book being read opened a
second time (two places of one book) is opened through a link to it, or a copy
where links can't be made, removed again when it closes.

    local d, err = SideDoc.open(path, w, h, state)
    d:draw(bb, x, y)      -- the page shown, into bb at x, y (w x h)
    d:turn(1)             -- the next page (or screen, a page wider than shown)
    d:state()             -- where it is, to open it there again
    d:close()
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local logger = require("logger")

local Screen = Device.screen

local SideDoc = {}
SideDoc.__index = SideDoc

SideDoc.FIT_PAGE, SideDoc.FIT_WIDTH = "page", "width"
local OVERLAP = 0.06   -- of the height, kept from one screen to the next down a page
local FONT_MIN, FONT_MAX = 12, 60

-- The folder the links and copies are made in.
local function linkDir()
    local DataStorage = require("datastorage")
    return DataStorage:getSettingsDir() .. "/inkaway_sidedoc"
end

-- Can KOReader open this file?
function SideDoc.opens(path)
    local ok, DocumentRegistry = pcall(require, "document/documentregistry")
    return ok and type(path) == "string" and DocumentRegistry:hasProvider(path) and true or false
end

-- The file name a document is shown by: its title, else its file's name.
local function fileTitle(path)
    return (path:match("([^/]+)%.[^./]*$") or path:match("[^/]+$") or path)
end

-- A path of its own for `path`, so KOReader opens it as another document: a link
-- (no space taken), else a copy. Returns the path, or nil, err.
local function ownPath(path)
    local lfs = require("libs/libkoreader-lfs")
    local dir = linkDir()
    if lfs.attributes(dir, "mode") ~= "directory" then lfs.mkdir(dir) end
    local ext = path:match("(%.[^./]+)$") or ""
    local dest = string.format("%s/side_%d%s", dir, os.time() % 100000, ext)
    os.remove(dest)
    if lfs.link and pcall(lfs.link, path, dest, true) and lfs.attributes(dest, "mode") == "file" then
        return dest
    end
    os.remove(dest)
    local input, err = io.open(path, "rb")
    if not input then return nil, err end
    local output, werr = io.open(dest, "wb")
    if not output then input:close(); return nil, werr end
    local ok, cerr = pcall(function()
        while true do
            local chunk = input:read(1024 * 1024)
            if not chunk then break end
            assert(output:write(chunk))
        end
    end)
    input:close(); output:close()
    if not ok or lfs.attributes(dest, "size") ~= lfs.attributes(path, "size") then
        os.remove(dest)
        return nil, cerr or "copy"
    end
    return dest
end

-- Leftovers of a reader that stopped with a second document open.
function SideDoc.clearLeftovers()
    local lfs = require("libs/libkoreader-lfs")
    local dir = linkDir()
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    for name in lfs.dir(dir) do
        if name:match("^side_") then os.remove(dir .. "/" .. name) end
    end
end

-- Run fn with KOReader's canvas the size of the part (crengine lays a new
-- document out for the screen it is made on).
local function withCanvasSize(w, h, fn)
    local CanvasContext = require("document/canvascontext")
    local real = CanvasContext.screen
    if not real then return fn() end
    CanvasContext.screen = setmetatable({
        getWidth = function() return w end,
        getHeight = function() return h end,
    }, { __index = function(_t, k)
        local v = real[k]
        if type(v) == "function" then return function(_self, ...) return v(real, ...) end end
        return v
    end })
    local ok, a, b = pcall(fn)
    CanvasContext.screen = real
    if not ok then error(a) end
    return a, b
end

-- A setting saved for that book, else the one for every book.
local function bookSetting(settings, key)
    local v = settings and settings:readSetting(key)
    if v == nil then v = G_reader_settings:readSetting(key) end
    return v
end

-- crengine laid out with the reading settings of that book (its own saved ones,
-- else those for every book): font, size, spacing, margins, its style sheet.
local function setUpReflow(doc, settings, font_size)
    pcall(function()
        local face = bookSetting(settings, "font_face") or G_reader_settings:readSetting("cre_font") or doc.default_font
        if face then doc:setFontFace(face) end
    end)
    pcall(function()
        local css = (settings and settings:readSetting("css")) or doc.default_css
        if css then doc:setStyleSheet(css, "") end
    end)
    pcall(function() doc:setFontSize(Screen:scaleBySize(font_size)) end)
    pcall(function()
        local ls = tonumber(bookSetting(settings, "copt_line_spacing"))
        if ls and doc.setInterlineSpacePercent then doc:setInterlineSpacePercent(ls) end
    end)
    pcall(function()
        local m = bookSetting(settings, "copt_h_page_margins")
        local l, r = 15, 15
        if type(m) == "table" then l, r = tonumber(m[1]) or l, tonumber(m[2]) or r end
        local t = tonumber(bookSetting(settings, "copt_t_page_margin")) or 15
        local b = tonumber(bookSetting(settings, "copt_b_page_margin")) or 15
        doc:setPageMargins(Screen:scaleBySize(l), Screen:scaleBySize(t), Screen:scaleBySize(r), Screen:scaleBySize(b))
    end)
    pcall(function() doc:setStatusLineProp(1) end)   -- (no header of its own: the part has one)
end

-- Open `path` for a part w x h. `state` is where it was ({ page, xp, fit, font,
-- y }), `same` the file KOReader's reader has open (that one is opened apart).
-- Returns the document, or nil and why.
function SideDoc.open(path, w, h, state, same)
    local DocumentRegistry = require("document/documentregistry")
    if type(path) ~= "string" then return nil, "no file" end
    local provider = DocumentRegistry:getProvider(path)
    if not provider then return nil, "unsupported" end
    state = state or {}
    local open_path, own = path, nil
    if path == same or (DocumentRegistry.getReferenceCount and DocumentRegistry:getReferenceCount(path)) then
        local p, err = ownPath(path)
        if not p then return nil, err end
        open_path, own = p, p
    end
    local reflow = provider.provider == "crengine"
    local ext = (path:match("%.([^./]+)$") or ""):lower()
    if reflow then
        -- (the flags ReaderUI gives crengine for these files)
        provider = setmetatable({ is_fb2 = ext:sub(1, 2) == "fb", is_txt = ext == "txt" }, { __index = provider })
    end
    local ok, doc = pcall(withCanvasSize, w, h, function() return DocumentRegistry:openDocument(open_path, provider) end)
    if not (ok and doc) then
        if own then os.remove(own) end
        return nil, ok and "open" or doc
    end
    local self = setmetatable({ path = path, doc = doc, own = own, reflow = reflow, w = w, h = h,
        fit = state.fit == SideDoc.FIT_WIDTH and SideDoc.FIT_WIDTH or SideDoc.FIT_PAGE,
        y = tonumber(state.y) or 0 }, SideDoc)
    if doc.is_locked then
        self:close()
        return nil, "locked"
    end
    local settings
    pcall(function() settings = require("docsettings"):open(path) end)
    local prepared, err = pcall(function()
        if reflow then
            if doc.setupDefaultView then doc:setupDefaultView() end
            if settings and doc.requestDomVersion then
                local v = settings:readSetting("cre_dom_version")
                if v then doc:requestDomVersion(v) end
            end
            assert(doc:loadDocument(), "load")
            self.font = math.max(FONT_MIN, math.min(FONT_MAX,
                tonumber(state.font) or tonumber(bookSetting(settings, "copt_font_size")) or 22))
            setUpReflow(doc, settings, self.font)
            doc:setViewDimen(Geom:new{ x = 0, y = 0, w = w, h = h })
            doc:render()
            local xp = state.xp or (settings and settings:readSetting("last_xpointer"))
            if xp then pcall(doc.gotoXPointer, doc, xp) end
            self.page = doc:getCurrentPage() or 1
        else
            self.page = tonumber(state.page) or tonumber(settings and settings:readSetting("last_page")) or 1
        end
    end)
    if settings and settings.close then pcall(settings.close, settings) end
    if not prepared then
        logger.warn("Ink Away: the document beside the book could not be laid out:", err)
        self:close()
        return nil, err
    end
    self.page = math.max(1, math.min(self:count(), self.page or 1))
    return self
end

-- Its title (from the book's own information), else its file's name.
function SideDoc:title()
    if self._title then return self._title end
    local t
    pcall(function()
        local props = self.doc:getProps()
        t = props and (props.title ~= "" and props.title or nil)
    end)
    self._title = t or fileTitle(self.path)
    return self._title
end

function SideDoc:count()
    local ok, n = pcall(self.doc.getPageCount, self.doc)
    return (ok and tonumber(n)) or 1
end

-- A fixed page's zoom, size at that zoom, and the part of it shown (`y` down it).
function SideDoc:pageView()
    local doc = self.doc
    local native = doc:getNativePageDimensions(self.page)
    if not (native and native.w and native.w > 0 and native.h > 0) then return nil end
    local z = self.fit == SideDoc.FIT_WIDTH and self.w / native.w or math.min(self.w / native.w, self.h / native.h)
    local pw, ph = math.floor(native.w * z + 0.5), math.floor(native.h * z + 0.5)
    local vh = math.min(self.h, ph)
    self.y = math.max(0, math.min(self.y, ph - vh))
    return { zoom = z, w = pw, h = ph, vw = math.min(self.w, pw), vh = vh,
        dx = math.floor((self.w - math.min(self.w, pw)) / 2), dy = math.floor((self.h - vh) / 2) }
end

-- The page shown, into `bb` at (x, y), on white, w x h.
function SideDoc:draw(bb, x, y)
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)
    local ok, err = pcall(function()
        if self.reflow then
            self.doc:drawCurrentViewByPage(bb, x, y, Geom:new{ x = 0, y = 0, w = self.w, h = self.h }, self.page)
        else
            local v = self:pageView()
            if not v then return end
            self.doc:drawPage(bb, x + v.dx, y + v.dy, Geom:new{ x = 0, y = self.y, w = v.vw, h = v.vh },
                self.page, v.zoom, 0, 1.0, 1.0)   -- (gamma, saturation: as they are)
        end
    end)
    if not ok then logger.warn("Ink Away: could not draw the document beside the book:", err) end
    return ok
end

-- Turn by `dir` (1 on, -1 back): down a page taller than shown first, then to the
-- next. Returns whether anything moved.
function SideDoc:turn(dir)
    if not self.reflow then
        local v = self:pageView()
        if v and v.h > v.vh then
            local step = math.floor(v.vh * (1 - OVERLAP))
            if dir > 0 and self.y + v.vh < v.h then self.y = math.min(v.h - v.vh, self.y + step); return true end
            if dir < 0 and self.y > 0 then self.y = math.max(0, self.y - step); return true end
        end
    end
    local to = self.page + (dir > 0 and 1 or -1)
    if to < 1 or to > self:count() then return false end
    self.page = to
    if not self.reflow then
        local v = self:pageView()
        self.y = (dir < 0 and v) and math.max(0, v.h - v.vh) or 0
    end
    return true
end

function SideDoc:gotoPage(n)
    n = math.max(1, math.min(self:count(), math.floor(tonumber(n) or 1)))
    if n == self.page then return false end
    self.page, self.y = n, 0
    return true
end

-- Laid out for a part of another size, still at the same place.
function SideDoc:resize(w, h)
    if w == self.w and h == self.h then return end
    self.w, self.h = w, h
    if self.reflow then
        local xp = self:xpointer()
        pcall(function()
            self.doc:setViewDimen(Geom:new{ x = 0, y = 0, w = w, h = h })
            if xp then self.doc:gotoXPointer(xp) end
            self.page = self.doc:getCurrentPage() or self.page
        end)
    end
end

-- Show a fixed page whole, or as wide as the part (and turn down it).
function SideDoc:setFit(fit)
    if self.reflow or fit == self.fit then return false end
    self.fit, self.y = fit, 0
    return true
end

-- A reflowing book's letters `delta` points bigger (or smaller), kept where it is.
function SideDoc:changeFont(delta)
    if not self.reflow then return false end
    local size = math.max(FONT_MIN, math.min(FONT_MAX, (self.font or 22) + delta))
    if size == self.font then return false end
    local xp = self:xpointer()
    self.font = size
    pcall(function()
        self.doc:setFontSize(Screen:scaleBySize(size))
        if xp then self.doc:gotoXPointer(xp) end
        self.page = self.doc:getCurrentPage() or self.page
    end)
    return true
end

function SideDoc:xpointer()
    if not self.reflow then return nil end
    local ok, xp = pcall(function()
        self.doc:gotoPage(self.page)
        return self.doc:getXPointer()
    end)
    return ok and xp or nil
end

-- Where it is, to open it there again.
function SideDoc:state()
    return { page = self.page, xp = self:xpointer(), fit = self.fit, font = self.font, y = self.y }
end

function SideDoc:close()
    local doc = self.doc
    self.doc = nil
    if doc then pcall(doc.close, doc) end
    if self.own then os.remove(self.own); self.own = nil end
end

return SideDoc
