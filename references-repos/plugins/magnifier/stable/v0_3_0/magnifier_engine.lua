-- A magnifier held over a fixed-layout page: geometry, rendering and drawing.

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local Zoom = require("magnifier_zoom")
local logger = require("logger")

local Screen = Device.screen

local Engine = {}

-- A live zoom is unreadable on e-ink; 0.25 s also outlasts hold_pan's 0.2 s.
local REST_DELAY = 0.25

-- The bubble's share of the screen: portrait above/below, landscape beside.
local BUBBLE_W = 0.71
local BUBBLE_H = 0.44
local LANDSCAPE_MAX_W = 0.55
local LANDSCAPE_ASPECT = 1.25
local GAP = 44

-- Screen-scaled distances: margins, frame and corners.
local MARGIN = 4
local BORDER = 2
local CORNER = 12
-- A smaller move is the finger's own jitter, not a new place to look.
local MOVE = 24

local function scaled(n)
    return Screen:scaleBySize(n)
end

local function levelValue()
    return Zoom.current()
end

local function clamp(value, lo, hi)
    if hi < lo then
        return lo
    end
    if value < lo then
        return lo
    end
    if value > hi then
        return hi
    end
    return value
end

-- Clear of the finger's side: the left half puts the bubble to the right, and
-- the right half puts it to the left; the middle stays centred.
local function sideShift(x, width, gap, screen_w, margin)
    local bx
    if x < screen_w / 2 then
        bx = math.floor(x + gap + 0.5)
    elseif x > screen_w / 2 then
        bx = math.floor(x - gap - width + 0.5)
    else
        bx = math.floor(x - width / 2 + 0.5)
    end
    return clamp(bx, margin, screen_w - margin - width)
end

local function stateOf(ui)
    return ui and ui._magnifier_state
end

local function dropTile(st)
    if st.tile then
        st.tile:free()
        st.tile = nil
    end
end

local function cancelTimer(st)
    if st.timer then
        UIManager:unschedule(st.timer)
        st.timer = nil
    end
end

-- The bubble's own rectangle is all that is refreshed; the page is re-drawn
-- under it, never flashed for it.
local function markDirty(st, region)
    if region and st.ui then
        UIManager:setDirty(st.ui, "ui", region)
    end
end

local function hide(st)
    cancelTimer(st)
    if not st.showing then
        return
    end
    st.showing = false
    markDirty(st, st.region)
    -- The tile stays for a moment: a re-show at the same spot needs no render.
    st.region = nil
end

local function schedule(st)
    cancelTimer(st)
    st.timer = function()
        st.timer = nil
        if st.active then
            Engine.show(st)
        end
    end
    UIManager:scheduleIn(REST_DELAY, st.timer)
end

-- The page's own size, in the space screenToPageTransform answers in.
local function pageDims(doc, page)
    -- Meguru's native dimensions answer for the pair; getPageDims is one page.
    if type(doc.getPageDims) == "function" then
        local ok_page, dims = pcall(doc.getPageDims, doc, page)
        if ok_page and type(dims) == "table"
                and (tonumber(dims.w) or 0) >= 1
                and (tonumber(dims.h) or 0) >= 1 then
            return dims
        end
    end
    local ok, dims = pcall(doc.getNativePageDimensions, doc, page)
    if not (ok and type(dims) == "table"
            and (tonumber(dims.w) or 0) >= 1
            and (tonumber(dims.h) or 0) >= 1) then
        ok, dims = pcall(doc.getPageDimensions, doc, page, 1, 0)
    end
    if not (ok and type(dims) == "table"
            and (tonumber(dims.w) or 0) >= 1
            and (tonumber(dims.h) or 0) >= 1) then
        return nil
    end
    return dims
end

-- Stock drawPagePart fits the crop to the screen, though the bubble is smaller.
local function renderBubbleSized(doc, page, rect, out_w, out_h)
    local zoom = math.min(out_w / rect.w, out_h / rect.h)
    local native = Geom:new{ x = rect.x, y = rect.y, w = rect.w, h = rect.h }
    local ok_tr, scaled = pcall(doc.transformRect, doc, native, zoom, 0)
    if not (ok_tr and scaled) then
        return nil
    end
    native.scaled_rect = scaled
    local ok_rp, tile = pcall(doc.renderPage, doc, page, native, zoom, 0,
        1.0, 1.0, true)
    if not (ok_rp and tile and tile.bb) then
        return nil
    end
    return tile.bb
end

-- A crop the engine owns: drawPagePart's tile belongs to the document cache.
local function renderRegion(doc, page, rect, out_w, out_h)
    local bb
    -- Meguru already renders at the requested size; stock drawPagePart does not.
    if type(doc.releasePanelTile) ~= "function"
            and type(doc.renderPage) == "function"
            and type(doc.transformRect) == "function" then
        bb = renderBubbleSized(doc, page, rect, out_w, out_h)
    end
    if not bb then
        -- The extra size arguments are Meguru's; stock documents ignore them.
        local ok, from_doc = pcall(doc.drawPagePart, doc, page, rect, 0,
            out_w, out_h)
        if not (ok and from_doc) then
            return nil
        end
        bb = from_doc
    end
    local iw, ih = bb:getWidth(), bb:getHeight()
    local own
    if iw == out_w and ih == out_h then
        local ok_alloc, copied = pcall(Blitbuffer.new, out_w, out_h, bb:getType())
        if not (ok_alloc and copied) then
            return nil
        end
        copied:blitFrom(bb, 0, 0, 0, 0, out_w, out_h)
        own = copied
    else
        local ok_scale, scaled_bb = pcall(RenderImage.scaleBlitBuffer,
            RenderImage, bb, out_w, out_h, false)
        if not (ok_scale and scaled_bb) then
            return nil
        end
        own = scaled_bb
    end
    -- Meguru files that tile in its page LRU; the magnifier keeps its own copy.
    if type(doc.releasePanelTile) == "function" then
        pcall(doc.releasePanelTile, doc, page, rect, out_w, out_h)
    end
    return own
end

-- The content size the screen leaves for the bubble at this finger position.
function Engine.bubbleSpan(at)
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local margin, gap, border = scaled(MARGIN), scaled(GAP), scaled(BORDER)
    local want_w, want_h
    if sw > sh then
        -- Beside the finger: the roomier side is the width budget.
        local left_room = at.x - gap - margin
        local right_room = sw - margin - at.x - gap
        local room = math.max(left_room, right_room) - 2 * border
        want_w = math.max(1, math.min(math.floor(sw * LANDSCAPE_MAX_W), room))
        want_h = math.max(1, math.floor(want_w / LANDSCAPE_ASPECT))
        local max_h = sh - 2 * margin - 2 * border
        if max_h >= 1 and want_h > max_h then
            want_h = max_h
            want_w = math.max(1, math.floor(want_h * LANDSCAPE_ASPECT))
        end
    else
        want_w = math.floor(sw * BUBBLE_W)
        want_h = math.floor(sh * BUBBLE_H)
        -- Keep it short enough that at least one of above and below always fits.
        local max_h = math.floor(sh / 2) - gap - margin - 2 * border
        if max_h >= 1 and want_h > max_h then
            want_w = math.max(1, math.floor(want_w * max_h / want_h))
            want_h = max_h
        end
    end
    return want_w, want_h, border
end

-- A source crop scaled by `scale`, inside the bubble and the source's bounds.
function Engine.fitBubble(want_w, want_h, scale, max_w, max_h)
    local src_w = math.min(math.floor(want_w / scale), max_w)
    local src_h = math.min(math.floor(want_h / scale), max_h)
    if src_w < 1 or src_h < 1 then
        return nil
    end
    return src_w, src_h, math.floor(src_w * scale + 0.5),
        math.floor(src_h * scale + 0.5)
end

-- Where a box of ow x oh goes, clear of the finger.
function Engine.placeBubble(at, ow, oh)
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local margin, gap = scaled(MARGIN), scaled(GAP)
    local bx, by
    if sw > sh then
        -- Beside the finger, vertically centred and clamped to the screen.
        local left_room = at.x - gap - margin
        local right_room = sw - margin - at.x - gap
        if right_room >= left_room then
            bx = math.floor(at.x + gap + 0.5)
        else
            bx = math.floor(at.x - gap - ow + 0.5)
        end
        bx = clamp(bx, margin, sw - margin - ow)
        by = clamp(math.floor(at.y - oh / 2 + 0.5), margin,
            sh - margin - oh)
    else
        -- Above when it fits, otherwise below; both keep to the far side.
        bx = sideShift(at.x, ow, gap, sw, margin)
        local above = at.y - gap - margin
        local below = sh - margin - at.y - gap
        if above >= oh then
            by = math.floor(at.y - gap - oh + 0.5)
        elseif below >= oh then
            by = math.floor(at.y + gap + 0.5)
        else
            by = margin
        end
    end
    return bx, by
end

-- Renders the page around the finger and places the bubble clear of it.
function Engine.show(st)
    local ui = st.ui
    local doc = ui and ui.document
    local view = ui and ui.view
    -- The latest finger position, even one inside the move dead zone.
    local at = st.pos or st.rest
    if not (doc and view and at) then
        return false
    end
    -- A bubble already up belongs to an older spot; drop it before the new one.
    hide(st)

    -- The page point is resolved here, not at the press: the finger has moved.
    local ok_pos, pos = pcall(view.screenToPageTransform, view,
        { x = at.x, y = at.y })
    if not (ok_pos and pos and pos.page
            and tonumber(pos.x) and tonumber(pos.y)) then
        return false
    end
    -- Meguru pairs two pages; a stock document has no such seam.
    local page_scale = 1
    if type(doc.spreadPageAt) == "function" then
        local ok_spread, page, x, y, s = pcall(doc.spreadPageAt, doc,
            pos.page, pos.x, pos.y)
        if ok_spread and page and tonumber(x) and tonumber(y) then
            pos.page, pos.x, pos.y = page, x, y
            if tonumber(s) and s > 0 then
                page_scale = s
            end
        end
    end

    local dims = pageDims(doc, pos.page)
    if not dims then
        return false
    end
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local level = levelValue()
    -- The page's scale as it is drawn now; the level is a multiple of that.
    local view_zoom = tonumber(pos.zoom)
    if view_zoom and view_zoom > 0 then
        -- A spread page can be scaled inside the pair; fold its scale back in.
        view_zoom = view_zoom * page_scale
    else
        view_zoom = math.min(sw / dims.w, sh / dims.h)
    end
    local scale = view_zoom * level
    local want_w, want_h, border = Engine.bubbleSpan(at)
    local src_w, src_h, out_w, out_h = Engine.fitBubble(want_w, want_h,
        scale, math.floor(dims.w), math.floor(dims.h))
    if not src_w then
        return false
    end
    local ow, oh = out_w + 2 * border, out_h + 2 * border
    local bx, by = Engine.placeBubble(at, ow, oh)

    -- Clamped, not stretched: a crop of the page keeps the page's proportions.
    local sx = clamp(math.floor(pos.x - src_w / 2 + 0.5), 0,
        math.floor(dims.w) - src_w)
    local sy = clamp(math.floor(pos.y - src_h / 2 + 0.5), 0,
        math.floor(dims.h) - src_h)
    local rect = { x = sx, y = sy, w = src_w, h = src_h }
    local reuse = st.tile and st.tile_page == pos.page and st.tile_rect
        and st.tile_rect.x == sx and st.tile_rect.y == sy
        and st.tile_rect.w == src_w and st.tile_rect.h == src_h
        and st.tile:getWidth() == out_w and st.tile:getHeight() == out_h
    if not reuse then
        local tile = renderRegion(doc, pos.page, rect, out_w, out_h)
        if not tile then
            logger.dbg("Magnifier: could not render page", pos.page)
            return false
        end
        dropTile(st)
        st.tile = tile
        st.tile_page = pos.page
        st.tile_rect = rect
    end

    st.box = { x = bx, y = by, w = ow, h = oh, border = border }
    st.region = Geom:new{ x = bx, y = by, w = ow, h = oh }
    st.showing = true
    markDirty(st, st.region)
    logger.dbg("Magnifier: page", pos.page, "region",
        sx .. "," .. sy .. "+" .. src_w .. "x" .. src_h,
        "level", level, "scale", string.format("%.3f", scale),
        "placed", bx .. "," .. by)
    return true
end

-- How far a rounded rect's edge sits in from its corner at this row.
local function arcInset(radius, row)
    local dy = radius - (row + 0.5)
    if dy <= 0 then
        return 0
    end
    return math.floor(radius - math.sqrt(math.max(0, radius * radius - dy * dy))
        + 0.5)
end

-- The frame is a ring between two rounded rectangles: the outer silhouette and
-- the inner window. It paints only inside the outer one, because the page under
-- the corner it would otherwise cover cannot be restored.
local function paintFrame(bb, x, y, w, h, border, radius, color)
    radius = math.max(0, math.min(radius, math.floor(w / 2), math.floor(h / 2)))
    local inner_radius = math.max(0, radius - border)
    local inner_h = h - 2 * border
    local top = math.max(radius, border + inner_radius)
    local bottom = h - top

    if top < bottom then
        bb:paintRect(x, y + top, border, bottom - top, color)
        bb:paintRect(x + w - border, y + top, border, bottom - top, color)
    end

    local function spans(row)
        local od
        if row < radius then
            od = arcInset(radius, row)
        elseif row >= h - radius then
            od = arcInset(radius, h - 1 - row)
        else
            od = 0
        end
        local o0, o1 = x + od, x + w - od
        local rel = row - border
        if rel >= 0 and rel < inner_h then
            local id
            if rel < inner_radius then
                id = arcInset(inner_radius, rel)
            elseif rel >= inner_h - inner_radius then
                id = arcInset(inner_radius, inner_h - 1 - rel)
            else
                id = 0
            end
            return o0, o1, x + border + id, x + w - border - id
        end
        return o0, o1
    end

    local function paintRow(row)
        local o0, o1, i0, i1 = spans(row)
        if i0 then
            if i0 > o0 then
                bb:paintRect(o0, y + row, i0 - o0, 1, color)
            end
            if o1 > i1 then
                bb:paintRect(i1, y + row, o1 - i1, 1, color)
            end
        else
            bb:paintRect(o0, y + row, o1 - o0, 1, color)
        end
    end

    for row = 0, top - 1 do
        paintRow(row)
    end
    for row = bottom, h - 1 do
        paintRow(row)
    end
end

-- Draws a finished tile in its bubble; the image viewer reuses this.
function Engine.paintTile(bb, x, y, tile, box, invert, dither, frame)
    local b = box.border
    local ix = x + box.x + b
    local iw, ih = tile:getWidth(), tile:getHeight()
    local ok, err = pcall(function()
        -- Clip the content to the outer silhouette: the page under its rounded
        -- corners was never copied, so nothing may be painted there.
        local radius = math.max(0, math.min(scaled(CORNER) + b,
            math.floor(box.w / 2), math.floor(box.h / 2)))
        local bx, by = x + box.x, y + box.y
        local mid_top = math.max(b, radius)
        local mid_bottom = math.min(b + ih, box.h - radius)

        local function blitRow(row)
            local od
            if row < radius then
                od = arcInset(radius, row)
            else
                od = arcInset(radius, box.h - 1 - row)
            end
            local left = math.max(ix, bx + od)
            local right = math.min(ix + iw, bx + box.w - od)
            if right > left then
                local sx, sy = left - ix, row - b
                if dither then
                    bb:ditherblitFrom(tile, left, by + row, sx, sy,
                        right - left, 1)
                else
                    bb:blitFrom(tile, left, by + row, sx, sy, right - left, 1)
                end
                if invert then
                    bb:invertRect(left, by + row, right - left, 1)
                end
            end
        end

        if mid_bottom > mid_top then
            local height = mid_bottom - mid_top
            if dither then
                bb:ditherblitFrom(tile, ix, by + mid_top, 0, mid_top - b,
                    iw, height)
            else
                bb:blitFrom(tile, ix, by + mid_top, 0, mid_top - b,
                    iw, height)
            end
            if invert then
                bb:invertRect(ix, by + mid_top, iw, height)
            end
        end
        for row = b, mid_top - 1 do
            blitRow(row)
        end
        for row = mid_bottom, b + ih - 1 do
            blitRow(row)
        end
        paintFrame(bb, bx, by, box.w, box.h, b, radius, frame)
    end)
    if not ok then
        logger.warn("Magnifier: paint failed:", err)
    end
end

-- Called by ReaderView after the page and its highlights are drawn.
function Engine.paint(st, bb, x, y)
    local tile, box = st.tile, st.box
    if not (st.showing and tile and box) then
        return
    end
    local night = Screen.night_mode == true
    local doc = st.ui and st.ui.document
    local configurable = doc and doc.configurable
    -- The page is pre-inverted in night mode by this document's own switch.
    local invert = night and configurable ~= nil
        and configurable.nightmode_document == 1
    -- The frame contrasts with the bubble after the screen inversion.
    local frame = invert and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    Engine.paintTile(bb, x, y, tile, box, invert, doc and doc.sw_dithering,
        frame)
end

-- The view module registered with ReaderView; a document with no hold is inert.
function Engine.install(ui)
    local view = ui and ui.view
    if not (view and type(view.registerViewModule) == "function") then
        return false
    end
    if ui._magnifier_state then
        return true
    end
    local st = {
        ui = ui,
        installed = true,
        active = false,
        showing = false,
    }
    ui._magnifier_state = st
    view:registerViewModule("magnifier", {
        paintTo = function(_, bb, x, y)
            Engine.paint(st, bb, x, y)
        end,
    })
    -- The tile is malloc'd outside Lua's heap: a closed view must hand it back.
    local orig_close = view.onCloseWidget
    view.onCloseWidget = function(self, ...)
        Engine.close(st)
        if type(orig_close) == "function" then
            return orig_close(self, ...)
        end
    end
    return true
end

-- The press: the magnifier appears at once.
function Engine.start(ui, pos)
    local st = stateOf(ui)
    if not (st and st.installed and pos) then
        return false
    end
    Engine.finish(ui)
    st.active = true
    st.rest = { x = pos.x, y = pos.y }
    st.pos = { x = pos.x, y = pos.y }
    local shown = Engine.show(st)
    if not shown then
        -- A failed open must not leave the hold wrappers waiting for a release.
        st.active = false
        st.rest = nil
        st.pos = nil
    end
    return shown
end

-- A move hides the bubble until the finger rests again.
function Engine.pan(ui, ges)
    local st = stateOf(ui)
    if not (st and st.active) then
        return false
    end
    if not (ges and ges.pos and st.rest) then
        return true
    end
    st.pos = { x = ges.pos.x, y = ges.pos.y }
    local dx = math.abs(ges.pos.x - st.rest.x)
    local dy = math.abs(ges.pos.y - st.rest.y)
    if dx + dy > scaled(MOVE) then
        st.rest = { x = ges.pos.x, y = ges.pos.y }
        hide(st)
        schedule(st)
    end
    return true
end

function Engine.active(ui)
    local st = stateOf(ui)
    return st ~= nil and st.active == true
end

function Engine.finish(ui)
    local st = stateOf(ui)
    if not st then
        return false
    end
    local was_active = st.active == true
    st.active = false
    hide(st)
    dropTile(st)
    st.rest = nil
    st.pos = nil
    st.tile_page, st.tile_rect = nil, nil
    return was_active
end

-- No repaint: the widget holding the framebuffer is going away.
function Engine.close(st)
    if not st then
        return
    end
    st.active = false
    cancelTimer(st)
    st.showing = false
    dropTile(st)
    st.tile_page, st.tile_rect = nil, nil
    st.region = nil
    st.box = nil
end

return Engine
