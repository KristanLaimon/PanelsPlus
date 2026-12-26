--[[
Live on a computer (#123): while it is on, a computer on the same Wi-Fi opens a
page (from a QR code or its address) that shows the page being drawn on, kept
up to date, to share in a call or record (see ink/live/page.lua).

The reader sends only what changed, as pixels of the page itself (the canvas,
at 1:1 and at its own size, so a page made larger, #124, goes out whole and a
change of page size starts the computer's page again): see ink/live/tiles.lua.
Every pen, the eraser, undo, the lasso and text look exactly as they do here,
and nothing in the drawing itself is touched. A tick looks for changes a few
times a second, only while a computer is watching: after a stroke ends, or
while it is drawn with "Show strokes as you draw" on (then only around the
pen). The computer asks for what changed and the reader answers once
something has (the same server as Send to phone or computer, ink/share/).

Live stops with Stop on its sheet, when Ink Away closes, when the reader
sleeps or its Wi-Fi goes, and after IDLE_MINUTES with no computer watching.
Nothing can be changed on the reader from the page. Part of InkAwayView.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local CenterContainer = require("ui/widget/container/centercontainer")
local Geom = require("ui/geometry")
local logger = require("logger")
local _ = require("ink/l10n")
local Http = require("ink/share/http")
local Net = require("ink/share/net")
local SharePage = require("ink/share/page")
local LivePage = require("ink/live/page")
local Tiles = require("ink/live/tiles")

local Screen = Device.screen
local function S(px) return Screen:scaleBySize(px) end

local IDLE_MINUTES = 15
local TICK = 0.15          -- s between looks for changes while watched
local RESCAN = 1.0         -- s between whole-page looks while nothing is drawn (changes that move no counter)
local WATCHED = 20         -- s a computer counts as watching after its last request
local HOLD = 25            -- s a request waits for a change before it is answered empty
local LOG_BYTES = 8 * 1024 * 1024   -- changes kept for a computer that fell behind, at most
local STROKES_KEY = "inkaway_live_strokes"

local InkAwayView = {}

local function deviceIs(name)
    local f = Device[name]
    if type(f) ~= "function" then return false end
    local ok, yes = pcall(f, Device)
    return ok and yes == true
end

local function jsonString(s)
    s = tostring(s or "")
    return '"' .. s:gsub('[%c"\\]', function(c)
        if c == '"' then return '\\"' elseif c == "\\" then return "\\\\" end
        return string.format("\\u%04x", c:byte())
    end) .. '"'
end

-- Is Live on a computer possible here (Wi-Fi sharing, zlib)?
function InkAwayView:liveAllowed()
    return not self.book and not self.surface and Tiles.available()
end

-- "Show strokes as you draw": a stroke shows on the computer while it is drawn,
-- not only once the pen lifts.
function InkAwayView:liveStrokes()
    return self:getSetting(STROKES_KEY, false) == true
end

-- Open the sheet, starting Live first if it is off.
function InkAwayView:openLive()
    if self._live then return self:showLiveSheet() end
    local okn, NetworkMgr = pcall(require, "ui/network/manager")
    if okn and NetworkMgr and NetworkMgr.willRerunWhenConnected
            and NetworkMgr:willRerunWhenConnected(function() if not self.closing then self:openLive() end end) then
        return
    end
    local ok, err = self:startLive()
    if not ok then
        self:tell(err)
        return
    end
    self:showLiveSheet()
end

-- Start the server and the looking for changes. Returns true, or false and
-- what to tell the reader.
function InkAwayView:startLive()
    if not Tiles.available() then return false, _("This reader can't share over Wi-Fi.") end
    local oks, socket = pcall(require, "socket")
    if not oks then return false, _("This reader can't share over Wi-Fi.") end
    local okn, NetworkMgr = pcall(require, "ui/network/manager")
    local ip = Net.localIP(socket, nil, okn and NetworkMgr and NetworkMgr.interface or nil)
    if not ip then
        return false, _("This reader has no address on a network yet. Connect it to Wi-Fi and try again.")
    end
    local Server = require("ink/share/server")
    local Event = require("ui/event")
    local live = { token = Http.token(Http.randomBytes(12), 12), ip = ip, fid = 0, seq = 0,
        log = {}, log_bytes = 0, waiters = {}, viewers = {}, last = os.time(), t0 = socket.gettime(),
        socket = socket, scanned_at = 0 }
    local kindle = deviceIs("isKindle")
    live.server = Server.new{
        socket = socket,
        -- (other ports than Send to phone or computer's, so both can be on)
        ports = { 8652, 8653, 8654, 8655, 8656 },
        handler = function(req, reply) self:liveRoute(req, reply) end,
        make_event = function() return Event:new("InputEvent") end,
        on_error = function(err) logger.warn("InkAway: live:", err) end,
        on_stop = kindle and function() Net.closeFirewall(live.port) end or nil,
        wait_limit = HOLD + 30,
    }
    local port, perr = live.server:start()
    if not port then
        logger.warn("InkAway: live: no port:", perr)
        return false, _("Couldn't start sharing: no free port on this reader.") .. "\n" .. tostring(perr)
    end
    live.port = port
    live.url = string.format("http://%s:%d/%s/", ip, port, live.token)
    if kindle then
        Net.closeFirewall(port)
        Net.openFirewall(port)
    end
    UIManager:insertZMQ(live.server)
    if UIManager.preventStandby then UIManager:preventStandby(); live.standby = true end
    self._live = live
    self:refreshToolbarStrip()   -- (the dot on File)
    live.tick = function() self:liveTick() end
    UIManager:scheduleIn(TICK, live.tick)
    logger.info("InkAway: live at", ip, port)
    return true
end

-- Stop Live: the server, the waiting computers (told it stopped), the ticks.
function InkAwayView:stopLive()
    local live = self._live
    if not live then return end
    self._live = nil
    UIManager:unschedule(live.tick)
    for _i, w in ipairs(live.waiters) do
        if w.reply.open() then w.reply.send(410, Http.TYPES.txt, "Stopped") end
    end
    live.waiters = {}
    -- (a moment for those answers to go out before the server closes)
    pcall(live.server.waitEvent, live.server)
    UIManager:removeZMQ(live.server)
    live.server:stop()
    if live.standby then UIManager:allowStandby(); live.standby = nil end
    if not self.closing then self:refreshToolbarStrip() end
    logger.info("InkAway: live stopped")
end

-- The computers watching now.
function InkAwayView:liveViewers()
    local live = self._live
    if not live then return 0 end
    local now, n = live.socket.gettime(), 0
    for _cid, at in pairs(live.viewers) do if now - at <= WATCHED then n = n + 1 end end
    return n
end

------------------------------------------------------------------------------
-- Finding what changed
------------------------------------------------------------------------------

-- What the computer's page shows above the page: { title, page, pages }.
function InkAwayView:liveInfo()
    local nb = self.notebook
    local title = (self.docName and self:docName()) or ""
    if title == "" then title = "Ink Away" end
    return string.format('{"title":%s,"page":%d,"pages":%d,"w":%d,"h":%d}', jsonString(title),
        nb and (nb.index or 1) or 1, nb and #(nb.pages or {}) or 1,
        self.view and self.view.canvas_w or 0, self.view and self.view.canvas_h or 0)
end

-- Keep `data` (a message for seq `seq`) for the computers that ask after it.
local function keep(live, data)
    live.log[#live.log + 1] = { seq = live.seq, data = data }
    live.log_bytes = live.log_bytes + #data
    while live.log_bytes > LOG_BYTES and #live.log > 1 do
        live.log_bytes = live.log_bytes - #live.log[1].data
        table.remove(live.log, 1)
    end
end

-- Look at the page (the rect (x0, y0)-(x1, y1) of it, or all of it) and keep
-- what changed. Returns true if something did.
function InkAwayView:liveScan(x0, y0, x1, y1)
    local live = self._live
    local bb = self.canvas_bb
    if not (live and bb) then return false end
    local t_ms = math.floor((live.socket.gettime() - live.t0) * 1000)
    local fresh = false
    -- another size of page (a larger page, #124, or another document) or kind
    -- of screen: the computers start again from the whole page
    if not (live.tiles and live.tiles:fits(bb)) then
        live.tiles = Tiles.new(bb)
        live.fid = live.fid + 1
        live.log, live.log_bytes, live.full = {}, 0, nil
        live.tiles:scan(bb)
        live.seq = live.seq + 1
        live.info = nil
        fresh = true
        x0, y0, x1, y1 = nil, nil, nil, nil
    end
    local changed = false
    local info = self:liveInfo()
    if info ~= live.info then
        live.info = info
        live.seq = live.seq + 1
        keep(live, Tiles.info(info, live.seq))
        changed = true
    end
    if not fresh then
        local list = live.tiles:scan(bb, x0, y0, x1, y1)
        if #list > 0 then
            live.seq = live.seq + 1
            keep(live, live.tiles:encode(bb, list, { fid = live.fid, seq = live.seq, t_ms = t_ms }))
            changed = true
        end
    end
    if not x0 then live.scanned_at = live.socket.gettime() end
    if changed or fresh then
        live.full = nil
        self:liveAnswerWaiting()
    end
    return changed or fresh
end

-- The rect of the page the stroke being drawn covered since the last look, or
-- nil when it can't be told (then the whole page is looked at).
function InkAwayView:liveStrokeRect()
    local live = self._live
    local stroke = self.canvas and self.canvas.live
    if not (stroke and stroke.pts) or (self.symmetry and self.symmetry ~= "off") then return nil end
    local pts = stroke.pts
    if live.stroke_pts ~= pts then live.stroke_pts, live.stroke_from = pts, 1 end
    if live.stroke_from > #pts then return false end   -- (no new point since the last look)
    local from = math.max(1, live.stroke_from - 2)      -- (from the point before: the segment to it)
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for i = from, #pts - 1, 2 do
        local x, y = pts[i], pts[i + 1]
        if x < x0 then x0 = x end
        if x > x1 then x1 = x end
        if y < y0 then y0 = y end
        if y > y1 then y1 = y end
    end
    live.stroke_from = #pts + 1
    -- (the widest a pen draws: its width, a textured pen's grain, an eraser)
    local pad = math.ceil((self:liveWidth() or 10) * 1.5) + 8
    return math.floor(x0 - pad), math.floor(y0 - pad), math.ceil(x1 + pad), math.ceil(y1 + pad)
end

function InkAwayView:liveTick()
    local live = self._live
    if not live then return end
    UIManager:scheduleIn(TICK, live.tick)
    local now = live.socket.gettime()
    self:liveAnswerLate(now)
    local watched = #live.waiters > 0 or self:liveViewers() > 0
    if watched then live.last = os.time() end
    if os.time() - live.last >= IDLE_MINUTES * 60 then
        self:stopLive()
        self:closeSheet("_live_dialog")
        self:showNotice(string.format(_("Live on a computer stopped: nobody watched for %d minutes"), IDLE_MINUTES))
        return
    end
    if self._live_viewers_shown ~= self:liveViewers() and self._live_dialog then
        self._live_viewers_shown = self:liveViewers()
        self:rebuildSheet("_live_dialog")
    end
    if not watched or not self.canvas_bb then return end
    if self.capturing or self.pending_lift then
        -- a stroke being drawn: shown when the pen lifts, or around the pen as
        -- it goes with "Show strokes as you draw" on
        if not self:liveStrokes() then return end
        local x0, y0, x1, y1 = self:liveStrokeRect()
        if x0 == false then return end
        self:liveScan(x0, y0, x1, y1)
        return
    end
    -- a change found by the canvas at once; anything else (a page turned, a
    -- template, a text box) by a look over the page now and then, less often
    -- the longer a look takes (a large colour page), so it never costs more
    -- than a sliver of the reader's time
    local rev = self.canvas and self.canvas.rev
    if rev ~= live.rev or now - live.scanned_at >= (live.rescan_every or RESCAN) then
        live.rev = rev
        local t0 = os.clock()
        self:liveScan()
        live.rescan_every = math.max(RESCAN, (os.clock() - t0) * 50)
    end
end

------------------------------------------------------------------------------
-- The page's routes
------------------------------------------------------------------------------

-- The whole page as the computer starts from it (made once per seq).
function InkAwayView:liveFull()
    local live = self._live
    if live.full and live.full.seq == live.seq and live.full.fid == live.fid then return live.full.data end
    local bb = self.canvas_bb
    local data = Tiles.info(live.info or self:liveInfo(), live.seq)
    if bb and live.tiles then
        data = data .. live.tiles:encode(bb, live.tiles:all(bb), { fid = live.fid, seq = live.seq, full = true,
            t_ms = math.floor((live.socket.gettime() - live.t0) * 1000) })
    end
    live.full = { seq = live.seq, fid = live.fid, data = data }
    return data
end

-- What a computer at (fid, seq) is missing, or nil when it has it all.
function InkAwayView:liveSince(fid, seq)
    local live = self._live
    if seq == live.seq and fid == live.fid then return nil end
    local first = live.log[1]
    if fid ~= live.fid or seq > live.seq or not first or seq < first.seq - 1 then
        return self:liveFull()
    end
    local parts = {}
    for _i, e in ipairs(live.log) do
        if e.seq > seq then parts[#parts + 1] = e.data end
    end
    return table.concat(parts)
end

local function sendData(reply, data)
    reply.send(200, "application/octet-stream", data)
end

-- Answer the computers waiting for a change.
function InkAwayView:liveAnswerWaiting()
    local live = self._live
    if not live then return end
    local keep_w = {}
    for _i, w in ipairs(live.waiters) do
        if w.reply.open() then
            local data = self:liveSince(w.fid, w.seq)
            if data then sendData(w.reply, data) else keep_w[#keep_w + 1] = w end
        end
    end
    live.waiters = keep_w
end

-- Answer empty the ones that waited long enough (they ask again).
function InkAwayView:liveAnswerLate(now)
    local live = self._live
    local keep_w = {}
    for _i, w in ipairs(live.waiters) do
        if w.reply.open() then
            if now - w.since >= HOLD then w.reply.send(204, nil, "") else keep_w[#keep_w + 1] = w end
        end
    end
    live.waiters = keep_w
end

function InkAwayView:liveRoute(req, reply)
    local live = self._live
    if not live then return reply.send(410, Http.TYPES.txt, "Stopped") end
    local base = "/" .. live.token .. "/"
    if req.path:sub(1, #base) ~= base and req.path .. "/" ~= base then
        return reply.send(404, Http.TYPES.html, SharePage.gone(), { SharePage.csp(nil) })
    end
    if req.method ~= "GET" then return reply.send(405, Http.TYPES.txt, "Not here") end
    local route = req.path:sub(#base + 1)
    if route == "" then
        local nonce = Http.token(Http.randomBytes(12), 16)
        return reply.send(200, Http.TYPES.html, LivePage.render{ title = self:docName(), base = base, nonce = nonce },
            -- (blob videos too: the recordings the page makes, shown before saving)
            { (SharePage.csp(nonce):gsub("img%-src", "media-src blob:; img-src")), "X-Frame-Options: DENY" })
    end
    if route == "poll" then
        local q = req.query
        local cid = tostring(q.c or ""):sub(1, 16)
        if cid ~= "" then live.viewers[cid] = live.socket.gettime() end
        live.last = os.time()
        local fid, seq = tonumber(q.f) or 0, tonumber(q.s) or 0
        -- (a computer arriving: the page as it is right now)
        if fid ~= live.fid or seq == 0 then
            if not (self.capturing or self.pending_lift) then self:liveScan() end
        end
        local data = self._live and self:liveSince(fid, seq)
        if data then return sendData(reply, data) end
        live.waiters[#live.waiters + 1] = { reply = reply, fid = fid, seq = seq, since = live.socket.gettime() }
        return reply.wait()
    end
    reply.send(404, Http.TYPES.txt, "Not found")
end

------------------------------------------------------------------------------
-- The sheet, and the dot on the File button while Live is on
------------------------------------------------------------------------------

-- A ring with a dot in it at the File button's top left corner, as a camera's
-- "recording" light: the page is being shown on a computer.
function InkAwayView:paintLiveDot(bb, ox, oy)
    if not (self._live and self._btn_w and self._bar_h and self._toolbar_icons) or self._toolbar_hidden then return end
    local idx
    for i, e in ipairs(self._toolbar_icons) do if e.id == "file" then idx = i end end
    if not idx then return end
    local isz = self._icon_sz or math.floor(self._bar_h * 0.6)
    local d = math.max(8, S(11))
    local x = ox + self._btn_w * (idx - 1) + math.floor((self._btn_w - isz) / 2) - math.floor(d / 2)
    local y = oy + math.floor((self._bar_h - isz) / 2) - math.floor(d / 4)
    x, y = math.max(ox + self._btn_w * (idx - 1) + 1, x), math.max(oy + 1, y)
    bb:paintRoundedRect(x, y, d, d, Blitbuffer.COLOR_BLACK, math.floor(d / 2))
    local w = math.max(2, math.floor(d / 6))
    bb:paintRoundedRect(x + w, y + w, d - 2 * w, d - 2 * w, Blitbuffer.COLOR_WHITE, math.floor((d - 2 * w) / 2))
    local c = math.max(2, math.floor(d / 3))
    bb:paintRoundedRect(x + math.floor((d - c) / 2), y + math.floor((d - c) / 2), c, c, Blitbuffer.COLOR_BLACK, math.floor(c / 2))
end

function InkAwayView:showLiveSheet()
    local live = self._live
    if not live then return end
    if self._live_dialog then return self:rebuildSheet("_live_dialog") end
    local content_w = self:sheetWidth()
    local closeSelf = function() self:closeSheet("_live_dialog") end
    local function para(text, size, bold, color)
        return TextBoxWidget:new{ text = text, face = Font:getFace("cfont", size or 16), bold = bold,
            fgcolor = color, width = content_w, alignment = "center" }
    end
    local build = function()
        local content = VerticalGroup:new{ align = "center" }
        local function add(w) table.insert(content, w) end
        add(self:sheetTitle(_("Live on a computer"), content_w, _("Done"), closeSelf))
        add(VerticalSpan:new{ width = S(10) })
        add(para(_("Open this on a computer on the same Wi-Fi to show your page live, in a call or a recording:")))
        add(VerticalSpan:new{ width = S(12) })
        local side = math.floor(math.min(content_w * 0.5, math.min(Screen:getWidth(), Screen:getHeight()) * 0.4))
        local okq, QRWidget = pcall(require, "ui/widget/qrwidget")
        if okq and QRWidget then
            add(CenterContainer:new{ dimen = Geom:new{ w = content_w, h = side },
                QRWidget:new{ text = live.url, width = side, height = side } })
            add(VerticalSpan:new{ width = S(12) })
        end
        add(para(live.url, 18, true))
        add(VerticalSpan:new{ width = S(12) })
        local n = self:liveViewers()
        add(para(n == 0 and _("Waiting for a computer\u{2026}")
            or (n == 1 and _("1 computer watching") or string.format(_("%d computers watching"), n)),
            16, true, Blitbuffer.COLOR_DARK_GRAY))
        add(VerticalSpan:new{ width = S(12) })
        local ToggleRow = require("ink/ui/controls").ToggleRow
        add(ToggleRow:new{ label = _("Show strokes as you draw"), is_on = self:liveStrokes(), width = content_w,
            parent = self._live_dialog, callback = function(on) self:setSetting(STROKES_KEY, on) end })
        add(VerticalSpan:new{ width = S(6) })
        add(para(_("Off: each stroke shows once the pen lifts, which keeps drawing quickest."),
            14, false, Blitbuffer.COLOR_DARK_GRAY))
        add(VerticalSpan:new{ width = S(14) })
        add(self:actionButton(_("Stop live"), content_w, function()
            closeSelf()
            self:stopLive()
            self:showNotice(_("Live on a computer stopped"), 2)
        end))
        add(VerticalSpan:new{ width = S(10) })
        add(para(string.format(_("Keeps going while you draw. Stops when Ink Away closes or after %d minutes with nobody watching. Use a Wi-Fi you trust."), IDLE_MINUTES),
            14, false, Blitbuffer.COLOR_DARK_GRAY))
        return content
    end
    self._live_viewers_shown = self:liveViewers()
    self:showSheet("_live_dialog", build)
end

return InkAwayView
