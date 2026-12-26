--[[
A board as a file to keep, send or print. Its parts are drawn as the board is
(ink/board/scene.lua), in full colour, and handed to Ink Away's exporter as the
pictures of its pages, so progress, stopping, links, bookmarks and searchable
words are the exporter's own (ink/export.lua, ink/pdf.lua).

Three ways:
  "pages"  an overview, then pages as large as a sheet of paper where every card
           is whole at least once and as large as on the reader; a string that
           leaves a page says on which page it ends
  "sheet"  the whole board on one page, at full size (a PDF page can be metres
           wide), to zoom into
  "png"    one picture of it, as large as a reader's memory allows
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local RenderImage = require("ui/renderimage")
local Cards = require("ink/board/cards")
local Canvas = require("ink/canvas")
local Export = require("ink/export")
local Model = require("ink/board/model")
local Paint = require("ink/paint")
local Pdf = require("ink/pdf")
local Scene = require("ink/board/scene")
local Storage = require("ink/storage")

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local BoardExport = {}

local PAGE_W, PAGE_H = 595, 842      -- A4, in points
local PAGE_DPI = 200                 -- how fine its picture is
local SQUEEZE = 1.4                  -- a board this little too large for one page is made smaller
local MARGIN = 26                    -- around a page's cards, points
local SHEET_MAX = 14400              -- the largest page a PDF may have, points
local SHEET_TILE = 1600              -- the side of the pieces one large page is made of, px
local PNG_MAX = 9 * 1000 * 1000      -- pixels
local PNG_SIDE = 16000

-- As on paper: every colour as it is, whatever the screen or the night mode.
local function look()
    return { colour = true, picture = function(path, w, h)
        if not (path and Storage.exists(path)) then return nil end
        local ok, src = pcall(function() return RenderImage:renderImageFile(path, false) end)
        if not (ok and src) then return nil end
        local k = min(w / src:getWidth(), h / src:getHeight())
        local ok2, out = pcall(function()
            return RenderImage:scaleBlitBuffer(src, max(1, floor(src:getWidth() * k + 0.5)), max(1, floor(src:getHeight() * k + 0.5)), false)
        end)
        if ok2 and out and out ~= src then src:free(); return out end
        return src
    end }
end

-- A scene to draw `model` from, for an export or a thumbnail.
function BoardExport.scene(model, o)
    return Scene.new{ model = model, type = o and o.type or Blitbuffer.TYPE_BBRGB32, look = o and o.look or look(),
        budget = 8 * 1024 * 1024 }
end

-- Points per px of the board at its own size: a card is as large on paper as it was on
-- the reader it was made on.
local function ptPerPx(model)
    local dpi = Device.screen:getDPI()
    if not dpi or dpi <= 0 then dpi = 300 end
    -- (another reader's board: by its unit)
    return 72 / dpi * Cards.unit() / model.u
end

local function toRGBA(bb)
    local w, h = bb:getWidth(), bb:getHeight()
    local ffi = require("ffi")
    local out = ffi.new("uint8_t[?]", w * h * 4)
    local src, stride = ffi.cast("uint8_t*", bb.data), tonumber(bb.stride)
    for y = 0, h - 1 do ffi.copy(out + y * w * 4, src + y * stride, w * 4) end
    for i = 3, w * h * 4 - 1, 4 do out[i] = 255 end
    return out
end

------------------------------------------------------------------------------
-- The pages: which part of the board is on each
------------------------------------------------------------------------------

-- Windows `pw` x `ph` (board px) that between them hold every item whole, few of them
-- and none that cuts through what it could hold. An item larger than a window gets a
-- larger one. Returns { { x0, y0, x1, y1, ids = set }, ... } in reading order.
function BoardExport.windows(model, pw, ph)
    local pad = Cards.PAD * model.u
    local left = {}
    for _i, it in ipairs(model.items) do
        local x0, y0, x1, y1 = Model.box(it)
        left[#left + 1] = { x0 - pad, y0 - pad, x1 + pad, y1 + pad, it.id }
    end
    local out = {}
    while #left > 0 do
        -- from the top left of what is left
        local a
        for _i, b in ipairs(left) do
            if not a or b[1] + b[2] * 1.5 < a[1] + a[2] * 1.5 then a = b end
        end
        local w, h = pw, ph
        local k = max((a[3] - a[1]) / pw, (a[4] - a[2]) / ph)
        if k > 1 then w, h = pw * k, ph * k end
        -- what can share a page with it, and the window that holds the most of that
        local near = {}
        for _i, b in ipairs(left) do
            if max(b[3], a[3]) - min(b[1], a[1]) <= w and max(b[4], a[4]) - min(b[2], a[2]) <= h then near[#near + 1] = b end
        end
        local best, bx, by = 0, a[1], a[2]
        local xs, ys = {}, {}
        for _i, b in ipairs(near) do
            if b[1] <= a[1] and b[1] + w >= a[3] then xs[#xs + 1] = b[1] end
            if b[2] <= a[2] and b[2] + h >= a[4] then ys[#ys + 1] = b[2] end
        end
        for _i, x in ipairs(xs) do
            for _j, y in ipairs(ys) do
                local n = 0
                for _k, b in ipairs(near) do
                    if b[1] >= x and b[3] <= x + w and b[2] >= y and b[4] <= y + h then n = n + 1 end
                end
                if n > best then best, bx, by = n, x, y end
            end
        end
        local win, rest = { ids = {} }, {}
        local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
        for _i, b in ipairs(left) do
            if b[1] >= bx and b[3] <= bx + w + 1e-6 and b[2] >= by and b[4] <= by + h + 1e-6 then
                win.ids[b[5]] = true
                x0, y0, x1, y1 = min(x0, b[1]), min(y0, b[2]), max(x1, b[3]), max(y1, b[4])
            else
                rest[#rest + 1] = b
            end
        end
        left = rest
        -- its cards in the middle of the page
        local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        win.x0, win.y0, win.x1, win.y1 = cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2
        win.cx, win.cy = cx, cy
        out[#out + 1] = win
    end
    table.sort(out, function(a, b)
        local ra, rb = floor(a.cy / ph), floor(b.cy / ph)
        if ra ~= rb then return ra < rb end
        if a.cx ~= b.cx then return a.cx < b.cx end
        return a.cy < b.cy
    end)
    return out
end

-- Where the curve `pts` first leaves the box (px), coming from its start.
local function leaves(pts, x0, y0, x1, y1)
    local px, py
    for i = 1, #pts, 2 do
        local x, y = pts[i], pts[i + 1]
        if x < x0 or x > x1 or y < y0 or y > y1 then return px, py end
        px, py = x, y
    end
end

-- The words of the items in a scene as the exporter's invisible lines, for a page `h`
-- points high whose picture's px are `k` points each.
local function wordLines(scene, k, h, clip)
    local out = {}
    local z = scene.z
    for _i, it in ipairs(scene.model.items) do
        if it.lines and it.lw and Scene.meets(scene:itemBox(it), clip) then
            local x, y = scene:px(it.x, it.y)
            local first, side = Cards.firstLine(it, scene.model.u)
            for i, l in ipairs(it.lines) do
                if l ~= "" and it.lw[i] > 0 then
                    local lx = it.rtl and (it.w - side - it.lw[i]) or side
                    out[#out + 1] = { s = l, x = (x + lx * z) * k, y = h - (y + (first + (i - 1) * it.lh) * z) * k,
                        size = it.fs * z * k, w = it.lw[i] * z * k }
                end
            end
        end
    end
    return out
end

-- The windows of its pages, and whether it is a single page on its side.
local function pageWindows(model)
    local pt = ptPerPx(model)
    local pw, ph = (PAGE_W - 2 * MARGIN) / pt, (PAGE_H - 2 * MARGIN) / pt
    local x0, y0, x1, y1 = model:bounds(Cards.PAD * model.u)
    if x0 then   -- all of it on one page, upright or on its side
        local up = max((x1 - x0) / pw, (y1 - y0) / ph, 1)
        local side = max((x1 - x0) / ph, (y1 - y0) / pw, 1)
        local k = min(up, side)
        if k <= SQUEEZE then
            local on_side = side < up
            local w, h = (on_side and ph or pw) * k, (on_side and pw or ph) * k
            local cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
            local ids = {}
            for _i, it in ipairs(model.items) do ids[it.id] = true end
            return { { x0 = cx - w / 2, y0 = cy - h / 2, x1 = cx + w / 2, y1 = cy + h / 2, cx = cx, cy = cy, ids = ids } }, on_side
        end
    end
    return BoardExport.windows(model, pw, ph)
end

-- How many pages it makes, the overview too.
function BoardExport.pageCount(model)
    local n = #pageWindows(model)
    return n > 1 and n + 1 or 1
end

-- The board as pages. Returns the spec runPdfJob takes (see ink/view/export.lua), and
-- the pages' windows.
function BoardExport.pages(model, name)
    local wins, on_side = pageWindows(model)
    -- which page shows each item whole
    local page_of, overview = {}, #wins > 1 and 1 or 0
    for i, w in ipairs(wins) do for id in pairs(w.ids) do page_of[id] = i + overview end end
    local W, H = floor(PAGE_W * PAGE_DPI / 72), floor(PAGE_H * PAGE_DPI / 72)
    local bx0, by0, bx1, by1 = model:bounds(Cards.PAD * model.u)
    local wide = bx0 ~= nil and bx1 - bx0 > by1 - by0
    local scene = BoardExport.scene(model)
    local links, words = {}, {}
    local function sizeOf(i)
        if i <= overview and wide or on_side then return H, W, PAGE_H, PAGE_W end
        return W, H, PAGE_W, PAGE_H
    end
    local function drawOverview()
        local w, h, pdfw, pdfh = sizeOf(1)
        local k = pdfw / w
        local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        local z, ox, oy = Scene.fit(model, w, h, MARGIN / k)
        scene:at(z, ox, oy)
        scene:region(bb, { x0 = 0, y0 = 0, x1 = w, y1 = h })
        words[1] = wordLines(scene, k, pdfh, { x0 = 0, y0 = 0, x1 = w, y1 = h })
        -- each page's number in a corner of where it is, and a way there
        local t = max(2, floor(0.6 / k))
        local grey = Blitbuffer.ColorRGB32(90, 90, 90, 255)
        links[1] = {}
        for i, win in ipairs(wins) do
            local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
            for id in pairs(win.ids) do
                local a, b, c, d = Model.box(model:get(id))
                x0, y0, x1, y1 = min(x0, a), min(y0, b), max(x1, c), max(y1, d)
            end
            local p = 6 * model.u
            x0, y0 = floor((x0 - p) * z) - scene.ox, floor((y0 - p) * z) - scene.oy
            x1, y1 = ceil((x1 + p) * z) - scene.ox, ceil((y1 + p) * z) - scene.oy
            x0, y0, x1, y1 = max(t, x0), max(t, y0), min(w - t, x1), min(h - t, y1)
            for x = x0, x1, 6 * t do   -- a dashed frame
                Paint.fillRect(bb, x, y0, min(3 * t, x1 - x), t, grey, false)
                Paint.fillRect(bb, x, y1 - t, min(3 * t, x1 - x), t, grey, false)
            end
            for y = y0, y1, 6 * t do
                Paint.fillRect(bb, x0, y, t, min(3 * t, y1 - y), grey, false)
                Paint.fillRect(bb, x1 - t, y, t, min(3 * t, y1 - y), grey, false)
            end
            BoardExport.badge(bb, tostring(i + 1), x1, y0, 11 / k, true)
            links[1][i] = { x0 = x0 * k, x1 = x1 * k, y0 = pdfh - y1 * k, y1 = pdfh - y0 * k, page = i + 1 }
        end
        return bb
    end
    local function drawPage(i)
        local win = wins[i - overview]
        local w, h, pdfw, pdfh = sizeOf(i)
        local k = pdfw / w
        local m = MARGIN / k
        local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        local z = (w - 2 * m) / (win.x1 - win.x0)
        scene:at(z, win.cx * z - w / 2, win.cy * z - h / 2)
        scene:region(bb, { x0 = 0, y0 = 0, x1 = w, y1 = h })
        words[i] = wordLines(scene, k, pdfh, { x0 = 0, y0 = 0, x1 = w, y1 = h })
        -- strings to another page
        links[i] = {}
        local e = 16 / k
        for _j, s in ipairs(model.strings) do
            local pa, pb = page_of[s.a], page_of[s.b]
            if pa ~= pb and (pa == i or pb == i) then
                local ax, ay, cx, cy = model:ends(s)
                if pb == i then ax, ay, cx, cy = cx, cy, ax, ay end
                local there = pa == i and pb or pa
                local pts = scene:curve(ax, ay, cx, cy)
                local x, y = leaves(pts, e, e, w - e, h - e)
                if x then
                    local lw, lh = BoardExport.badge(bb, "\u{2192} " .. there, x, y, 9 / k)
                    links[i][#links[i] + 1] = { x0 = (x - lw / 2) * k, x1 = (x + lw / 2) * k,
                        y0 = pdfh - (y + lh / 2) * k, y1 = pdfh - (y - lh / 2) * k, page = there }
                end
            end
        end
        return bb
    end
    local outline
    if overview == 1 then
        outline = { { title = name or "", page = 1, kids = {} } }
        for id, p in pairs(page_of) do   -- its titles, as bookmarks
            local it = model:get(id)
            if it.k == "title" and it.t then table.insert(outline[1].kids, { title = it.t, page = p, y = it.y }) end
        end
        table.sort(outline[1].kids, function(a, b)
            if a.page ~= b.page then return a.page < b.page end
            return a.y < b.y
        end)
    end
    return { n = #wins + overview, w = W, h = H, quality = 88, outline = outline,
        bg_opaque = true, pages = function() return {} end,
        size = function(i) local w, h = sizeOf(i); return w, h end,
        box = function(i) local _w, _h, a, b = sizeOf(i); return a, b end,
        bg = function(i)
            local bb = i <= overview and drawOverview() or drawPage(i)
            if overview == 1 then   -- its number, on its own ground over whatever is there
                local w, h = sizeOf(i)
                BoardExport.badge(bb, i .. " / " .. (#wins + 1), w / 2, h - MARGIN / 2 * w / select(3, sizeOf(i)), 9 * PAGE_DPI / 72)
            end
            local rgba = toRGBA(bb)
            bb:free()
            return rgba
        end,
        links = function(i) return links[i] end, text = function(i) return words[i] end,
        done = function() scene:free() end }, wins
end

-- A small label on the picture: around (x, y), or with `corner` its top right there.
-- Returns its size.
function BoardExport.badge(bb, text, x, y, px, corner)
    local TextWidget = require("ui/widget/textwidget")
    local tw = TextWidget:new{ text = text, face = Cards.faceAt("NotoSans-Bold.ttf", px), padding = 0,
        fgcolor = corner and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK }
    local sz = tw:getSize()
    local w, h = floor(sz.w + px * 0.9), floor(px * 1.6)
    local x0 = floor(corner and x - w or x - w / 2)
    local y0 = floor(corner and y or y - h / 2)
    x0, y0 = max(1, min(bb:getWidth() - w - 1, x0)), max(1, min(bb:getHeight() - h - 1, y0))
    bb:paintRect(x0, y0, w, h, Blitbuffer.COLOR_BLACK)
    if not corner then
        local b = max(1, floor(px * 0.09))
        bb:paintRect(x0 + b, y0 + b, w - 2 * b, h - 2 * b, Blitbuffer.COLOR_WHITE)
    end
    tw:paintTo(bb, x0 + floor((w - sz.w) / 2), y0 + floor(h / 2 + px * 0.36) - tw:getBaseline())
    tw:free()
    return w, h
end

------------------------------------------------------------------------------
-- A small picture of it
------------------------------------------------------------------------------

-- The whole board in w x h px, as it looks on this screen (`o`: type, look).
function BoardExport.thumb(model, w, h, o)
    local bb = Blitbuffer.new(w, h, o and o.type or Blitbuffer.TYPE_BBRGB32)
    local scene = BoardExport.scene(model, o)
    local z, ox, oy = Scene.fit(model, w, h, floor(min(w, h) * 0.05), Cards.unit() / model.u * 0.6)
    scene:at(z, ox, oy)
    scene.look.no_words = z * model.u < 0.5 or nil   -- (the strings' words would cover the cards)
    scene:region(bb, { x0 = 0, y0 = 0, x1 = w, y1 = h })
    scene:free()
    return bb
end

------------------------------------------------------------------------------
-- One large page
------------------------------------------------------------------------------

-- How it comes out: the page's size in points, and the zoom its picture has.
function BoardExport.sheetSize(model)
    local x0, y0, x1, y1 = model:bounds(Cards.PAD * model.u)
    local pt = ptPerPx(model)
    local m = 18 / pt
    x0, y0, x1, y1 = x0 - m, y0 - m, x1 + m, y1 + m
    local w, h = (x1 - x0) * pt, (y1 - y0) * pt
    local k = min(1, SHEET_MAX / max(w, h))
    return w * k, h * k, x0, y0, x1, y1, k
end

-- A job (step, cancel) writing the whole board on one page at `path`, a piece of it per
-- step (so it is never in memory whole). Returns the job and how many pieces, or nil, err.
function BoardExport.sheetJob(model, path, tmp_dir)
    local pdfw, pdfh, x0, y0, x1, y1, k = BoardExport.sheetSize(model)
    local z = k * min(1, PAGE_DPI * ptPerPx(model) / 72)
    local W, H = ceil((x1 - x0) * z), ceil((y1 - y0) * z)
    -- (a board of hundreds of cards far apart: coarser, so the file stays one to send)
    local most = 150 * 1000 * 1000
    if W * H > most then
        z = z * math.sqrt(most / (W * H))
        W, H = ceil((x1 - x0) * z), ceil((y1 - y0) * z)
    end
    local scene = BoardExport.scene(model)
    scene:at(z, x0 * z, y0 * z)
    local ox, oy = scene.ox, scene.oy
    local ppx = pdfw / W
    -- only the pieces something is on: the rest is the page's white
    local boxes = {}
    for _i, it in ipairs(model.items) do boxes[#boxes + 1] = scene:itemBox(it) end
    for _i, s in ipairs(model.strings) do boxes[#boxes + 1] = scene:stringBox(s) end
    local tiles = {}
    for ty = 0, H - 1, SHEET_TILE do
        for tx = 0, W - 1, SHEET_TILE do
            local r = { x0 = tx, y0 = ty, x1 = min(W, tx + SHEET_TILE), y1 = min(H, ty + SHEET_TILE) }
            for _i, b in ipairs(boxes) do if Scene.meets(b, r) then tiles[#tiles + 1] = r; break end end
        end
    end
    local words = wordLines(scene, ppx, pdfh, { x0 = 0, y0 = 0, x1 = W, y1 = H })
    local stream, err = Pdf.openStream(path, { text = true })
    if not stream then return nil, err end
    stream:beginTiled()
    local tmp = (tmp_dir or "/tmp") .. "/inkaway_page.jpg"
    local job = { i = 0, n = #tiles }
    local function over()
        job.over = true
        os.remove(tmp)
        scene:free()
    end
    function job.step()
        if job.over then return nil, "finished" end
        if job.i >= job.n then
            local ok, e = stream:endTiled(pdfw, pdfh, words)
            if ok then ok, e = stream:finish() else stream:abort() end
            over()
            if not ok then return nil, e end
            return "done"
        end
        job.i = job.i + 1
        local r = tiles[job.i]
        local w, h = r.x1 - r.x0, r.y1 - r.y0
        scene:at(z, ox + r.x0, oy + r.y0)
        local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        scene:region(bb, { x0 = 0, y0 = 0, x1 = w, y1 = h })
        local rgba = toRGBA(bb)
        bb:free()
        local ok, e, pxw, pxh, grey = Export.saveJPEG(Canvas.new(w, h), tmp, 88, { bg = rgba, bg_opaque = true })
        if ok then
            ok, e = stream:addTile(tmp, r.x0 * ppx, pdfh - r.y1 * ppx, w * ppx, h * ppx, pxw, pxh, grey)
        end
        if not ok then stream:abort(); over(); return nil, e or "could not draw the board" end
        rgba = nil   -- luacheck: ignore 311
        collectgarbage("collect")
        return "page", job.i, job.n
    end
    function job.cancel()
        if job.over then return end
        stream:abort()
        over()
    end
    return job, #tiles
end

------------------------------------------------------------------------------
-- One picture
------------------------------------------------------------------------------

-- Its size in px, and how large that is of the board's own size (1: all of it).
function BoardExport.pngSize(model)
    local x0, y0, x1, y1 = model:bounds(Cards.PAD * model.u)
    local m = 16 * model.u
    x0, y0, x1, y1 = x0 - m, y0 - m, x1 + m, y1 + m
    local w, h = x1 - x0, y1 - y0
    local z = min(1, math.sqrt(PNG_MAX / (w * h)), PNG_SIDE / max(w, h))
    return max(1, floor(w * z)), max(1, floor(h * z)), z, x0, y0
end

-- A job writing it to `path`.
function BoardExport.pngJob(model, path)
    local w, h, z, x0, y0 = BoardExport.pngSize(model)
    return Export.pagesPNGJob(function() return {} end, w, h, nil, nil, function()
        local scene = BoardExport.scene(model)
        scene:at(z, x0 * z, y0 * z)
        local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BBRGB32)
        scene:region(bb, { x0 = 0, y0 = 0, x1 = w, y1 = h })
        scene:free()
        local rgba = toRGBA(bb)
        bb:free()
        return rgba
    end, { n = 1, bg_opaque = true, file = function() return path end })
end

return BoardExport
