--[[
Highlighting while reading, with the pen's button: no need to open the
annotation mode. Hold the part of the pen set to the Highlighter in Gestures and
pen buttons (by default a side button) and run the pen over a line of text: it
becomes the reader's own highlight of that text, as the smart highlighter makes
it in the annotation mode (see Book:highlight).

The pen is watched through KOReader's pen callback for as long as the book is
open, and only a contact made with that button held on the page itself is
taken; every other frame goes on to whatever had the pen before (another
plugin), or to KOReader as a touch, so the pen turns pages and selects text as
it always did. An Ink Away view opened over the book takes the pen and gives
it back as it closes (see InkAwayView:takeStylus).

The part set to the Eraser (by default the eraser end) erases the same way
(#59): the reader's highlights and the book's Ink Away ink it runs over go at
the lift, cut as the annotation mode's eraser cuts them (see Book:eraseAlong).

A highlight goes on over a page turn (#60), as a finger's selection does in
KOReader, by the rules of ink/reader/hlcarry.lua: a stroke along the page's
last line that comes into the bottom right corner turns the page (the top left
and the first line, back a page). The same touch then goes on over the new
page and the highlight ends at the word where it lifts (#109); a touch lifted
in the corner leaves it for the next highlighter stroke, which ends it if it
starts on the new page's first lines within Carry.WAIT_S seconds.

A lift is held for BRIDGE_S (a pen moved slowly and lightly can lose the glass
for a frame or two): a contact back near where it left goes on with the same
stroke, so it never makes two highlights a word apart or the same word twice.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local Actions = require("ink/actions")
local Stylus = require("ink/stylus")
local Carry = require("ink/reader/hlcarry")
local Underline = require("ink/reader/underline")
-- milliseconds now (KOReader's clock; plain Lua's in the headless tests)
local nowMs
do
    local ok, time = pcall(require, "ui/time")
    if ok and time then nowMs = function() return time.to_ms(time.now()) end
    else nowMs = function() return os.clock() * 1000 end end
end

local Screen = Device.screen
local BLACK = Blitbuffer.COLOR_BLACK

local SETTING = "inkaway_reader_pen_highlight"
local ERASE_SETTING = "inkaway_reader_pen_erase"
local ERASER_WIDTH = 40   -- the annotation mode's eraser, as it starts
local BRIDGE_S = 0.2      -- how long a lift waits for the pen to come back
local PREVIEW_MS = 300    -- the underline of what will be highlighted, asked at most this often

local PenHighlight = {}
PenHighlight.__index = PenHighlight

local function setting(key)
    local G = rawget(_G, "G_reader_settings")
    return G and G.readSetting and G:readSetting(key)
end

-- Is highlighting with the pen's button on (it is unless turned off)?
function PenHighlight.enabled()
    return setting(SETTING) ~= false
end

function PenHighlight.setEnabled(on)
    local G = rawget(_G, "G_reader_settings")
    if G and G.saveSetting then G:saveSetting(SETTING, on and true or false) end
end

-- Is erasing with the pen's eraser end on (it is unless turned off)?
function PenHighlight.eraseEnabled()
    return setting(ERASE_SETTING) ~= false
end

function PenHighlight.setEraseEnabled(on)
    local G = rawget(_G, "G_reader_settings")
    if G and G.saveSetting then G:saveSetting(ERASE_SETTING, on and true or false) end
end

-- Is either on, so the pen is worth watching?
function PenHighlight.anyEnabled()
    return PenHighlight.enabled() or PenHighlight.eraseEnabled()
end

-- Can this KOReader hand a plugin the pen? (2026.07 or newer; on Android only
-- once it tells the pen from a finger, see InkAwayView:penCapable)
function PenHighlight.supported(input)
    input = input or Device.input
    if not (input and type(input.registerStylusCallback) == "function") then return false end
    if Device.isAndroid and Device:isAndroid() then
        local ok, r = pcall(function() return require("android").lib.AMOTION_EVENT_TOOL_TYPE_STYLUS ~= nil end)
        return ok and r == true
    end
    return true
end

-- Does this reader have a pen, as far as can be told: a Wacom pen (Kindle
-- Scribe, reMarkable), a Kobo made for one, or a reader Ink Away has seen a pen
-- on. (Only these get the menu entry; the watch itself costs nothing without.)
function PenHighlight.penReader(input)
    input = input or Device.input
    if not PenHighlight.supported(input) then return false end
    if input.wacom_protocol or Stylus.PEN_KOBOS[Device.model] then return true end
    return setting("inkaway_pen_seen") == true
end

-- `book`: the Book over the reader (ink/reader/book.lua). `input` is KOReader's
-- Input (the tests give their own).
function PenHighlight.new(book, input)
    local o = setmetatable({ book = book, ui = book.ui, input = input or Device.input }, PenHighlight)
    o.cb = function(inp, slot) return o:onSlot(inp, slot) end
    o.bridge_cb = function() o:finish() end
    return o
end

-- Watch the pen, keeping what had it before to hand every other frame on to.
function PenHighlight:attach()
    if self.attached or not PenHighlight.supported(self.input) or not PenHighlight.anyEnabled() then return false end
    local inp = self.input
    local cur = inp.stylus_callback
    self.prev = cur ~= self.cb and cur or nil
    inp:registerStylusCallback(self.cb)
    self.attached = true
    return true
end

-- Stop watching, giving the pen back to what had it, unless something took it
-- since (it keeps it).
function PenHighlight:detach()
    if not self.attached then return end
    self.attached = false
    self:dropStroke()
    self:finishCarry()
    local inp = self.input
    if inp.stylus_callback == self.cb then
        if self.prev then inp:registerStylusCallback(self.prev) else inp:unregisterStylusCallback() end
    end
    self.prev = nil
end

-- Is the page itself on top (no menu, dialog or Ink Away view over it)? Notices
-- that close by themselves are looked past.
function PenHighlight:pageOnTop()
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return false end
    for i = #stack, 1, -1 do
        local w = stack[i] and stack[i].widget
        if w and not w.invisible and not w.toast and not w.timeout then return w == self.ui end
    end
    return false
end

-- The highlighter pen of the pen case: its width and colour.
function PenHighlight:highlighter()
    local Penset = require("ink/penset")
    local Raster = require("ink/raster")
    local dpi = Screen.getDPI and Screen:getDPI() or 300
    local colour = Device.hasColorScreen and Device:hasColorScreen() and true or false
    local ok, case = pcall(Penset.load, setting, { colour = colour, pxmm = (dpi or 300) / 25.4 },
        function(style) return Raster.STYLES[style] ~= nil end)
    local p = ok and case and (case.types.highlighter or Penset.default("highlighter", case.opts)) or nil
    return { width = p and p.width or 24, color = p and p.color or nil }
end

-- What the part of the pen touching down does, from Gestures and pen buttons.
function PenHighlight:action(slot, facts)
    local trigger = Stylus.TRIGGER[Stylus.penAction(slot, facts)]
    if not trigger then return nil end
    return Actions.load(setting)[trigger]
end

-- The pen's frames: the start, the points and the lift of a highlight are
-- taken (true); everything else goes on.
function PenHighlight:onSlot(inp, slot)
    local ok, taken = pcall(self.frame, self, inp or self.input, slot)
    if not ok then
        logger.warn("Ink Away: pen highlight:", taken)
        self:dropStroke()
        taken = false
    end
    if taken then return true end
    if self.prev then return self.prev(inp, slot) end
    return false
end

function PenHighlight:frame(inp, slot)
    local facts = Stylus.facts(inp, self.learned_slot, Device.isAndroid and Device:isAndroid())
    local role = Stylus.classify(slot, facts)
    local sn = slot.slot or 0
    -- the pen's slot, learned from a plain pen frame (see InkAwayView:watchPen)
    if role == Stylus.ROLE_PEN and slot.tool == Stylus.TOOL_PEN and slot.slot ~= nil then
        self.learned_slot = slot.slot
    end
    local s = self.stroke
    if s and s.lifted then
        -- a lift held a moment: the pen back on the glass near where it left,
        -- with the same part of it, goes on with the stroke
        local touching = role == Stylus.ROLE_PEN and slot.id ~= nil and slot.id >= 0
        if not touching then
            if role == Stylus.ROLE_PEN_OUT then self:finish() end   -- (out of range: no coming back)
            return false   -- (hovering, or another contact: goes on as before)
        end
        if not (slot.x and slot.y) then return true end   -- (a frame before its first point)
        local x, y = Stylus.screenXY(slot, Screen)
        local same = (self:action(slot, facts) == "eraser") == (s.erase == true)
        local d = math.max(24, Screen:scaleBySize(24))
        if same and math.abs(x - s.lifted.x) <= d and math.abs(y - s.lifted.y) <= d then
            UIManager:unschedule(self.bridge_cb)
            s.lifted = nil
            s.slot = sn
            self:addPoint(x, y)
            return true
        end
        self:finish()   -- a stroke of its own: the held one is taken first
        s = nil
    end
    if s then
        if sn ~= s.slot then return false end   -- (another contact: not ours)
        if role == Stylus.ROLE_PEN_OUT then
            self:finish()
            return true
        end
        if slot.id == nil or slot.id < 0 then
            self:liftStroke()
            return true
        end
        if slot.x and slot.y then self:addPoint(Stylus.screenXY(slot, Screen)) end
        return true
    end
    -- a new contact: ours only with the Highlighter's button (or the Eraser's) held, on the page,
    -- and once the pen's slot is known only there (a palm the panel numbers as
    -- the eraser looks like the pen while the eraser end is held)
    if role ~= Stylus.ROLE_PEN or slot.id == nil or slot.id < 0 then return false end
    if self.learned_slot ~= nil and sn ~= self.learned_slot and slot.tool ~= Stylus.TOOL_PEN then return false end
    local action = self:action(slot, facts)
    local erase = action == "eraser" and PenHighlight.eraseEnabled()
    if not (erase or (action == "highlighter" and PenHighlight.enabled())) then return false end
    if not (slot.x and slot.y) or not self:pageOnTop() then return false end
    local pen = erase and { width = ERASER_WIDTH } or self:highlighter()
    -- a highlight carried over the page ends with this stroke; anything else
    -- (the eraser, a page turned since) leaves it as it was
    -- (whether it goes on with it is known once it is drawn: see finish)
    local carry
    if self.carry and not erase then
        carry = self.carry
        UIManager:unschedule(carry.timer)
        self.carry = nil
    end
    self:finishCarry()
    self.stroke = { slot = sn, pts = {}, width = pen.width, color = pen.color, erase = erase, carry = carry,
        x0 = math.huge, y0 = math.huge, x1 = -math.huge, y1 = -math.huge, memo = {}, at = nowMs() }
    self:addPoint(Stylus.screenXY(slot, Screen))
    return true
end

-- A highlight stroke that came into a corner from along the page's last line
-- (back: its first): the page turns and what it highlighted is kept; the rest
-- of the touch ends the highlight where it lifts (see Book:carryAtCorner,
-- which turns nothing for any other stroke).
function PenHighlight:checkCorner(x, y)
    local s = self.stroke
    if not s or s.erase or s.turned then return end
    local book = self.book
    if not (book.canCarryHighlight and book:canCarryHighlight()) then return end
    local W, H = Screen:getWidth(), Screen:getHeight()
    local area = { x = 0, y = 0, w = W, h = H }
    local dir = Carry.zone(x, y, area, W, H)
    if not dir then s.away = true; return end
    if not s.away then return end   -- (a stroke started in the corner highlights there)
    s.away = false   -- (once per visit to a corner)
    local op = { kind = "ink", style = "highlighter", width = s.width, color = s.color, pts = s.pts }
    -- (a stroke that ends one carried highlight and turns again goes on with it)
    local earlier = s.carry and s.carry.sels
    if earlier and not book:continuesCarry(s.carry, op) then
        pcall(book.finishCarry, book, s.carry)
        earlier = nil
    end
    s.carry = nil
    local ok, carry = pcall(book.carryAtCorner, book, op, dir, earlier)
    if not (ok and carry) then return end
    self:repaint(s)
    carry.timer = function() if self.carry == carry then self:finishCarry() end end
    self.carry = carry
    UIManager:scheduleIn(Carry.WAIT_S, carry.timer)
    -- the rest of the touch goes on over the new page: from the corner it is
    -- in, its line drawn afresh, the highlight ending where it lifts (#109)
    s.turned = { carry = carry, left = false }
    s.pts = {}
    s.x0, s.y0, s.x1, s.y1 = math.huge, math.huge, -math.huge, -math.huge
end

-- The touch that turned the page lifted at (x, y): once it has left the
-- corner, the highlight ends at the word there. Returns the highlight, or nil
-- (it then waits for the next stroke, see frame).
function PenHighlight:endTurnedTouch(t, x, y)
    local carry = t.carry
    if self.carry ~= carry or not (t.left and x) then return nil end
    local book = self.book
    local ok, run = pcall(book.carryRunTo, book, carry, x, y)
    if not (ok and run) then
        logger.info("Ink Away #109: the pen lifted on no word at", x, y, "- the next stroke can end the highlight")
        return nil
    end
    self.carry = nil
    UIManager:unschedule(carry.timer)
    local ok2, item = pcall(book.finishCarryWith, book, carry, run)
    if not ok2 then logger.warn("Ink Away: pen highlight:", item) end
    logger.info("Ink Away #109: the highlight ends where the pen lifted")
    return ok2 and item or nil
end

-- A highlight carried over a page that got no end: the words of the pages it
-- ran over are the highlight (a fixed page's was made at the turn).
function PenHighlight:finishCarry()
    local c = self.carry
    if not c then return nil end
    self.carry = nil
    UIManager:unschedule(c.timer)
    local ok, item = pcall(self.book.finishCarry, self.book, c)
    if not ok then logger.warn("Ink Away: pen highlight:", item) end
    return ok and item or nil
end

-- How thick the line showing the stroke is, in screen pixels.
local function lineWidth() return math.max(2, math.floor(Screen:scaleBySize(2) + 0.5)) end

-- Add a point to the stroke and show it: a thin line from the last one, drawn
-- straight on the screen (the page is drawn again at the lift).
function PenHighlight:addPoint(x, y)
    local s = self.stroke
    local turned = s.turned
    if turned then
        -- (after the turn: nothing is drawn until the pen leaves the corner)
        if not turned.left then
            local W, H = Screen:getWidth(), Screen:getHeight()
            if Carry.zone(x, y, { x = 0, y = 0, w = W, h = H }, W, H) then return end
            turned.left = true
        end
        turned.x, turned.y = x, y
    end
    local pts = s.pts
    local n = #pts
    local px, py = pts[n - 1], pts[n]
    if px and math.abs(x - px) + math.abs(y - py) < 2 then return end
    pts[n + 1], pts[n + 2] = x, y
    px, py = px or x, py or y
    local t = lineWidth()
    local bb = Screen.bb
    local steps = math.max(1, math.ceil(math.max(math.abs(x - px), math.abs(y - py))))
    for i = 0, steps do
        local cx, cy = px + (x - px) * i / steps, py + (y - py) * i / steps
        bb:paintRect(math.floor(cx - t / 2), math.floor(cy - t / 2), t, t, BLACK)
    end
    local rx0, ry0 = math.floor(math.min(x, px) - t), math.floor(math.min(y, py) - t)
    local rx1, ry1 = math.ceil(math.max(x, px) + t), math.ceil(math.max(y, py) + t)
    s.x0, s.y0 = math.min(s.x0, rx0), math.min(s.y0, ry0)
    s.x1, s.y1 = math.max(s.x1, rx1), math.max(s.y1, ry1)
    UIManager:setDirty(nil, "fast", Geom:new{ x = rx0, y = ry0, w = rx1 - rx0, h = ry1 - ry0 })
    if not turned then self:checkCorner(x, y) end
    if not s.erase and self.stroke == s then self:preview(s, x, y) end
end

-- Is the underline of what a stroke will highlight on (the annotation mode's
-- setting, see ReaderInkView:highlightPreviewOn)?
function PenHighlight.previewOn()
    return setting("inkaway_hl_preview") ~= false
end

-- The underline under the words the stroke would highlight were it lifted now
-- (#114: going back takes words off, and it shows), drawn by the book's
-- overlay with the stroke's line (see Book:overlay); only what changed is
-- drawn again.
function PenHighlight:preview(s, x, y)
    if not PenHighlight.previewOn() then return end
    if self.stroke ~= s then return end
    local now = nowMs()
    if now - s.at < PREVIEW_MS then
        -- asked too soon: once more when the time is up, with where the pen is
        -- then, so a pen that stops still has the underline reach where it stopped
        s.want_x, s.want_y = x, y
        if not s.trail then
            s.trail = function()
                s.trail = nil
                local wx, wy = s.want_x, s.want_y
                s.want_x, s.want_y = nil, nil
                if wx then self:preview(s, wx, wy) end
            end
            UIManager:scheduleIn((PREVIEW_MS - (now - s.at)) / 1000 + 0.01, s.trail)
        end
        return
    end
    s.want_x, s.want_y = nil, nil
    s.at = now
    local book = self.book
    local ok, r
    if s.turned then
        if not s.turned.left then return end
        ok, r = pcall(book.carryRunBoxes, book, s.turned.carry, x, y)
    elseif #s.pts >= 4 and book.highlightPreview then
        ok, r = pcall(book.highlightPreview, book,
            { kind = "ink", style = "highlighter", width = s.width, color = s.color, pts = s.pts }, s.memo)
    end
    local boxes = ok and r or nil
    local W, H = Screen:getWidth(), Screen:getHeight()
    local t = math.max(2, Screen:scaleBySize(3))
    local strips = boxes and Underline.strips(boxes, t, 0, 0, W, H) or nil
    if strips and #strips == 0 then strips = nil end
    self:showStrips(s, strips)
end

-- Show `strips` (nil: none) as the stroke's underline, refreshing what changed.
function PenHighlight:showStrips(s, strips)
    local book = self.book
    local changed = Underline.changed(s.strips, strips)
    s.strips = strips
    book._pen_preview = (strips or s.pts) and s or nil
    for _i, r in ipairs(changed) do
        UIManager:setDirty(self.ui, "fast", Geom:new{ x = r.x0 - 2, y = r.y0 - 2, w = r.x1 - r.x0 + 4, h = r.y1 - r.y0 + 4 })
    end
end

-- Take the underline away (the stroke is done): its strips are drawn again
-- with the page.
function PenHighlight:clearPreview(s)
    if self.book._pen_preview == s then self.book._pen_preview = nil end
    if s and s.strips then
        for _i, r in ipairs(s.strips) do
            UIManager:setDirty(self.ui, "ui", Geom:new{ x = r.x0 - 2, y = r.y0 - 2, w = r.x1 - r.x0 + 4, h = r.y1 - r.y0 + 4 })
        end
        s.strips = nil
    end
end

-- The pen left the glass: the stroke waits BRIDGE_S for it to come back (see
-- frame) before it is taken.
function PenHighlight:liftStroke()
    local s = self.stroke
    if not s then return end
    local pts = s.pts
    local n = #pts
    s.lifted = { x = pts[n - 1] or (s.turned and s.turned.x) or 0, y = pts[n] or (s.turned and s.turned.y) or 0 }
    UIManager:unschedule(self.bridge_cb)
    UIManager:scheduleIn(BRIDGE_S, self.bridge_cb)
end

-- The pen lifted: make the stroke the highlight of the text it ran over (or
-- erase along it), and draw the page again where the line was.
function PenHighlight:finish()
    local s = self.stroke
    self.stroke = nil
    UIManager:unschedule(self.bridge_cb)
    if not s then return end
    if s.erase then
        local ok, gone = pcall(self.book.eraseAlong, self.book, s.pts, s.width / 2)
        if not ok then logger.warn("Ink Away: pen eraser:", gone) end
        self:repaint(s)
        return ok and gone or nil
    end
    if s.turned then
        -- it turned the page: the highlight ends where it lifted, or waits
        local item = self:endTurnedTouch(s.turned, s.turned.x, s.turned.y)
        self:clearPreview(s)
        self:repaint(s, item)
        return item
    end
    local op = { kind = "ink", style = "highlighter", width = s.width, color = s.color, pts = s.pts }
    -- the end of a highlight carried over the page, if it starts on the page's
    -- first line (else the carried words are a highlight on their own first)
    local earlier
    local c = s.carry
    if c then
        local okc, goes = pcall(self.book.continuesCarry, self.book, c, op)
        if okc and goes and c.sels then
            earlier = c.sels
        elseif not (okc and goes) then
            pcall(self.book.finishCarry, self.book, c)
        end
    end
    local ok, item = pcall(self.book.highlight, self.book, op, earlier, s.memo)
    if not ok then logger.warn("Ink Away: pen highlight:", item) end
    self:clearPreview(s)
    self:repaint(s, ok and item or nil)
    return ok and item or nil
end

-- A stroke abandoned (the book closing, a failure): only the screen is put right.
function PenHighlight:dropStroke()
    local s = self.stroke
    self.stroke = nil
    UIManager:unschedule(self.bridge_cb)
    if s then self:clearPreview(s) end
    if s then self:repaint(s) end
end

-- Where highlight `item` is on the screen now: its boxes, or nil.
function PenHighlight:itemBoxes(item)
    if type(item) ~= "table" then return nil end
    local ui = self.book.ui
    local document = ui and ui.document
    if not document then return nil end
    if ui.paging then
        if not (item.pboxes and item.page) then return nil end
        local doc, out = self.book:doc(), {}
        for _i, b in ipairs(item.pboxes) do
            local sx, sy, zoom = doc:toScreen(item.page, b.x, b.y)
            if sx then out[#out + 1] = { x = sx, y = sy, w = b.w * zoom, h = b.h * zoom } end
        end
        return out
    end
    if not (item.pos0 and item.pos1 and document.getScreenBoxesFromPositions) then return nil end
    local ok, boxes = pcall(document.getScreenBoxesFromPositions, document, item.pos0, item.pos1, true)
    return ok and type(boxes) == "table" and boxes or nil
end

-- Draw the page again where the stroke's line was and, for the highlight
-- `item` it made, over the whole highlight: with the underline off nothing
-- else redraws the words away from the line (#109).
function PenHighlight:repaint(s, item)
    local pad = math.ceil((s.width or 0) / 2) + 4
    local x0, y0, x1, y1 = s.x0 - pad, s.y0 - pad, s.x1 + pad, s.y1 + pad
    local ok, boxes = pcall(self.itemBoxes, self, item)
    for _i, b in ipairs(ok and boxes or {}) do
        x0, y0 = math.min(x0, b.x - 2), math.min(y0, b.y - 2)
        x1, y1 = math.max(x1, b.x + b.w + 2), math.max(y1, b.y + b.h + 2)
    end
    local W, H = Screen:getWidth(), Screen:getHeight()
    x0, y0 = math.max(0, math.floor(x0)), math.max(0, math.floor(y0))
    x1, y1 = math.min(W, math.ceil(x1)), math.min(H, math.ceil(y1))
    if x1 <= x0 or y1 <= y0 then return end
    UIManager:setDirty(self.ui, "ui", Geom:new{ x = x0, y = y0, w = x1 - x0, h = y1 - y0 })
end

return PenHighlight
