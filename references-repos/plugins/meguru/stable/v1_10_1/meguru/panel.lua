-- Panel detection: a decoded page in, ordered panel rectangles out.

local ffi = require("ffi")
local RenderImage = require("ui/renderimage")

local Image = require("meguru/doc/image")

local Panel = {}

local PANEL_SCAN_WIDTH = 480

local PANEL_SCAN_MAX_CELLS = 1200000

local PANEL_INK_DELTA = 40

local PANEL_BG_RING_FRAC = 0.01
local PANEL_BG_MID_LO = 32
local PANEL_BG_MID_HI = 224
local PANEL_BG_DARK_MODE_FRAC = 0.20
-- A bright peak rescues a bimodal ring whose median lands in the valley.
local PANEL_BG_WHITE_MODE_FRAC = 0.15
local PANEL_DARK_BG_LUMA = 128
local PANEL_DARK_FRAME_CELLS = 1
local PANEL_SEPARATOR_MIN_LUMA = 245
local PANEL_SEPARATOR_FRAC = 0.80
local PANEL_SEPARATOR_EDGE_FRAC = 0.03

-- One drawn side is enough to call a body framed (the reference's own rule).
local PANEL_BODY_MIN_SIDE_FRAC = 0.02
local PANEL_BODY_MIN_AREA_FRAC = 0.002
local PANEL_BODY_FRAME_SUPPORT = 0.80
local PANEL_BODY_FRAME_TOL_FRAC = 0.003
local PANEL_BODY_FRAME_MIN = 1

local PANEL_GUTTER_INK_RATIO = 0.005
local PANEL_DARK_GUTTER_INK_RATIO = 0.05
local PANEL_GUTTER_RATIO = 0.004
-- A gutter crossed by bubbles stays a gutter while most of it stays empty.
local PANEL_OCCLUDED_GUTTER_INK = 0.10
local PANEL_OCCLUDED_MEAN_INK = 0.03
local PANEL_OCCLUDED_GUTTER_MAX_THICK = 28
local PANEL_OCCLUDED_LINE_SUPPORT = 0.60
local PANEL_OCCLUDED_LINE_NEAR = 4
local PANEL_OCCLUDED_COVER = 0.75
local PANEL_OCCLUDED_GAP_FRAC = 0.15
local PANEL_OCCLUDED_ANCHOR_FRAC = 0.12
local PANEL_OCCLUDED_CHILD_INK = 0.06
local PANEL_OCCLUDED_MAX_DEPTH = 3
-- A dark gutter crossed by bright art merges the bodies of both panels.
local PANEL_DARK_VETO_SIDES = 3

local PANEL_MIN_SIDE_FRAC = 0.03
local PANEL_MIN_AREA_FRAC = 0.005
local PANEL_SLIVER_ASPECT = 4
local PANEL_SLIVER_INK_FRAC = 0.02

local PANEL_MAX_DEPTH = 6
local PANEL_MAX_PANELS = 40

local PANEL_SINGLE_PANEL_RATIO = 0.6
local PANEL_PAGE_COVERAGE_MIN = 0.4
local PANEL_COVERAGE_MIN = 0.70

local PANEL_SHEAR_SLOPES = {
    0.005, -0.005,   -- 0.29 degrees
    0.0075, -0.0075, -- 0.43
    0.010, -0.010,   -- 0.57
    0.0125, -0.0125, -- 0.72
    0.015, -0.015,   -- 0.86 degrees
    0.030, -0.030,   -- 1.7
    0.045, -0.045,   -- 2.6
    0.060, -0.060,   -- 3.4
    0.075, -0.075,   -- 4.3
    0.090, -0.090,   -- 5.1
    0.105, -0.105,   -- 6.0
    0.120, -0.120,   -- 6.8
    0.135, -0.135,   -- 7.7
    0.150, -0.150,   -- 8.5
    0.180, -0.180,   -- 10.2
    0.210, -0.210,   -- 11.9
    0.240, -0.240,   -- 13.5
    0.270, -0.270,   -- 15.1
    0.300, -0.300,   -- 16.7
}
local PANEL_SHEAR_MAX_DEPTH = 4
local PANEL_SHEAR_TRIGGER = 0.35
-- Only the slope's own axis may be stepped, or skipped lines read as gutters.
local PANEL_SHEAR_STEP = 2
local PANEL_SHEAR_STEEP_SLOPE = 0.150
local PANEL_SHEAR_MIN_GUTTER = 2

-- One sampled ink cell of noise must not hide a slightly skewed gutter.
local PANEL_SHEAR_INK_RATIO = 0.005
-- Slanted panel boxes may overlap a little and still form separate bands.
local PANEL_ORDER_TOL_FRAC = 0.12
local PANEL_ORDER_CLEAN_FRAC = 0.01

local PANEL_SHEAR_FIT_MIN_SAMPLES = 8
local PANEL_SHEAR_FIT_MIN_FRAC = 0.25
local PANEL_SHEAR_FIT_MAX_RESIDUAL = 2.5
local PANEL_SHEAR_FIT_SLOPE_MAX = 0.315
local PANEL_SHEAR_REFINE_EPS = 0.005
local PANEL_SHEAR_CHILD_INK = 0.06
-- A gutter's empty trough is narrow; a wide blank line lies inside artwork white.
local PANEL_SHEAR_GAP_FRAC = 0.10
-- A corridor's own line reaches narrow slanted gutters the ladder misses.
local PANEL_CHAIN_GAP_FRAC = 0.03
local PANEL_CHAIN_BREAK_LINES = 2
local PANEL_CHAIN_MIN_FRAC = 0.25
local PANEL_CHAIN_MAX_RESIDUAL = 1.5
local PANEL_CHAIN_MAX_SLOPES = 6
local PANEL_CHAIN_SLOPE_DEDUP = 0.001
-- A page mostly made of small ink components is text, not a panel grid.
local PANEL_TEXT_COMPONENT_FRAC = 0.003
local PANEL_TEXT_INK_FRAC = 0.40
-- A border line this long is panel structure, not a text-page mark.
local PANEL_TEXT_BORDER_FRAC = 0.60
-- Above this small-ink share a page is text even if it has long rules.
local PANEL_TEXT_BORDER_SMALL_FRAC = 0.60
-- A leaf made almost only of tiny components is text, not a panel.
local PANEL_TEXT_LEAF_FRAC = 0.90
-- A narrow child made mostly of tiny components is a caption, not a panel.
local PANEL_TEXT_CHILD_FRAC = 0.55
local PANEL_STRAIGHT_TEXT_FRAC = 0.85
local PANEL_TEXT_CHILD_AREA_FRAC = 0.35
-- A page this empty without a long ink line is an illustration or cover, not panels.
local PANEL_SPARSE_INK_FRAC = 0.15
local PANEL_DARK_SPLASH_COVER = 0.90
local PANEL_DARK_SPLASH_SIDES = 2

-- A drawn panel border is a thin ink band standing out of its neighbours.
local PANEL_LINE_SUPPORT = 0.85
local PANEL_LINE_SOFT = 0.78
local PANEL_LINE_SHARP = 0.85
-- A drawn panel border is dark ink, not a grey art stroke inside one panel.
local PANEL_LINE_DARK_CONTRAST = 0.45
local PANEL_LINE_GUTTER_CLEAR = 0.85
local PANEL_LINE_GUTTER_PAIR = 0.70
local PANEL_LINE_MAX_THICK = 6
-- Only a thin stroke is a drawn border; thicker runs are lettering or bars.
local PANEL_LINE_THIN_MAX = 2
-- A one-sided body is artwork touching a border; it must not veto a drawn line.
local PANEL_LINE_VETO_SIDES = 2
-- A thick solid bar across the region is a border only at nearly full span.
local PANEL_THICK_LINE_MIN = 4
local PANEL_THICK_LINE_MAX = 20
local PANEL_THICK_LINE_SUPPORT = 0.97
-- Dense artwork can drop only slightly beside a black band; a bar drops sharply.
local PANEL_THICK_LINE_SHARP = 0.80
local PANEL_EDGE_BAR_MIN = 8
local PANEL_EDGE_BAR_LUMA = 96
local PANEL_EDGE_BAR_DARK = 0.85
local PANEL_LINE_LIGHT = 0.40
local PANEL_LINE_CHILD_INK = 0.06
-- A narrow strip stranded at the page edge is margin, not a panel.
local PANEL_LINE_EDGE_STRIP = 0.12
-- A line well inside a framed panel is artwork, not a border between panels.
local PANEL_LINE_FRAME_SIDES = 3
local PANEL_LINE_FRAME_MARGIN = 0.10
local PANEL_HATCH_GAP = 18
local PANEL_HATCH_LINE_SUPPORT = 0.80
local PANEL_HATCH_BANDS = 6
-- Typographic covers mix many partial thin strokes with thick letter strokes.
local PANEL_HATCH_WIDE_SUPPORT = 0.60
local PANEL_HATCH_WIDE_THIN = 10
local PANEL_HATCH_WIDE_THICK = 2

-- Both early exits use `>=` on a growing count, so neither can skip a line.
local function hasWhiteSeparator(raster)
    local w, h = raster.w, raster.h
    local luma = raster.luma
    local x_margin = math.max(1, math.floor(w * PANEL_SEPARATOR_EDGE_FRAC))
    local y_margin = math.max(1, math.floor(h * PANEL_SEPARATOR_EDGE_FRAC))
    local row_required = math.ceil(w * PANEL_SEPARATOR_FRAC)
    local col_required = math.ceil(h * PANEL_SEPARATOR_FRAC)
    for y = y_margin, h - 1 - y_margin do
        local bright = 0
        for x = 0, w - 1 do
            if luma(y, x) >= PANEL_SEPARATOR_MIN_LUMA then
                bright = bright + 1
            end
            if bright >= row_required then
                return true
            end
            if bright + w - 1 - x < row_required then
                break
            end
        end
    end
    for x = x_margin, w - 1 - x_margin do
        local bright = 0
        for y = 0, h - 1 do
            if luma(y, x) >= PANEL_SEPARATOR_MIN_LUMA then
                bright = bright + 1
            end
            if bright >= col_required then
                return true
            end
            if bright + h - 1 - y < col_required then
                break
            end
        end
    end
    return false
end

local function backgroundFor(raster)
    local w, h = raster.w, raster.h
    local ring = math.max(1, math.floor(math.min(w, h) * PANEL_BG_RING_FRAC))
    local bins = {}
    local total = 0
    local luma = raster.luma
    local function sample(x, y)
        local v = math.floor(luma(y, x))
        if v < 0 then v = 0 elseif v > 255 then v = 255 end
        bins[v] = (bins[v] or 0) + 1
        total = total + 1
    end
    for y = 0, h - 1 do
        if y < ring or y >= h - ring then
            for x = 0, w - 1 do
                sample(x, y)
            end
        else
            for x = 0, ring - 1 do
                sample(x, y)
            end
            for x = w - ring, w - 1 do
                sample(x, y)
            end
        end
    end
    if total == 0 then
        return 255
    end
    local mode, best = 255, -1
    for v = 0, 255 do
        local n = bins[v] or 0
        if n > best then
            mode, best = v, n
        end
    end
    -- A flat dark mode is the page background; pure black is usually artwork.
    if mode >= PANEL_BG_MID_LO and mode < PANEL_DARK_BG_LUMA
        and best >= total * PANEL_BG_DARK_MODE_FRAC then
        return mode
    end
    local half = total / 2
    local seen = 0
    for v = 0, 255 do
        seen = seen + (bins[v] or 0)
        if seen >= half then
            if v >= PANEL_BG_MID_LO and v < PANEL_BG_MID_HI then
                if hasWhiteSeparator(raster) then
                    return 255
                end
                local bright = -1
                for b = 224, 255 do
                    local n = bins[b] or 0
                    if n > bright then
                        bright = n
                    end
                end
                if bright >= total * PANEL_BG_WHITE_MODE_FRAC then
                    return 255
                end
            end
            return v
        end
    end
    return 255
end

-- `#map.data` is not a length: cdata has no `#`, so `map.w`/`map.h` are the sizes.
local function buildInkMap(raster, bg, native_w, native_h)
    local w, h = raster.w, raster.h
    local data = ffi.new("uint8_t[?]", w * h)
    local luma = raster.luma
    local ink = 0
    for y = 0, h - 1 do
        local base = y * w
        for x = 0, w - 1 do
            local d = luma(y, x) - bg
            if d < 0 then d = -d end
            if d > PANEL_INK_DELTA then
                data[base + x] = 1
                ink = ink + 1
            end
        end
    end
    return {
        w = w,
        h = h,
        data = data,
        luma = luma,
        ink = ink,
        bg = bg,
        native_w = native_w,
        native_h = native_h,
        scale_x = native_w / w,
        scale_y = native_h / h,
    }
end

local function lineSupport(values, first, last, tolerance)
    local span = last - first
    if span <= 0 then
        return 0
    end
    local best = 0
    for a = 0, 4 do
        for b = a + 3, 8 do
            local i = first + math.floor(span * a / 8)
            local j = first + math.floor(span * b / 8)
            local slope = (values[j] - values[i]) / (j - i)
            if math.abs(slope) <= 0.35 then
                local count = 0
                for k = first, last do
                    if math.abs(values[k] - values[i] - (k - i) * slope) <= tolerance then
                        count = count + 1
                    end
                end
                local ratio = count / (span + 1)
                if ratio > best then
                    best = ratio
                    if best >= PANEL_BODY_FRAME_SUPPORT then
                        return best
                    end
                end
            end
        end
    end
    return best
end

local INF = 100000000

local function frameSides(scratch, queue, count, map_width, box, tolerance)
    for y = box.y, box.y + box.h - 1 do
        scratch.left[y], scratch.right[y] = INF, -1
    end
    for x = box.x, box.x + box.w - 1 do
        scratch.top[x], scratch.bottom[x] = INF, -1
    end
    for index = 0, count - 1 do
        local p = queue[index]
        local y = math.floor(p / map_width)
        local x = p - y * map_width
        if x < scratch.left[y] then
            scratch.left[y] = x
        end
        if x > scratch.right[y] then
            scratch.right[y] = x
        end
        if y < scratch.top[x] then
            scratch.top[x] = y
        end
        if y > scratch.bottom[x] then
            scratch.bottom[x] = y
        end
    end
    local sides = 0
    if lineSupport(scratch.left, box.y, box.y + box.h - 1, tolerance)
        >= PANEL_BODY_FRAME_SUPPORT then
        sides = sides + 1
    end
    if lineSupport(scratch.right, box.y, box.y + box.h - 1, tolerance)
        >= PANEL_BODY_FRAME_SUPPORT then
        sides = sides + 1
    end
    if lineSupport(scratch.top, box.x, box.x + box.w - 1, tolerance)
        >= PANEL_BODY_FRAME_SUPPORT then
        sides = sides + 1
    end
    if lineSupport(scratch.bottom, box.x, box.x + box.w - 1, tolerance)
        >= PANEL_BODY_FRAME_SUPPORT then
        sides = sides + 1
    end
    return sides
end

local function collectBodies(map)
    local width, height, data = map.w, map.h, map.data
    local tolerance = math.max(1, math.min(width, height) * PANEL_BODY_FRAME_TOL_FRAC)
    -- Sized to the ink count, never lower: LuaJIT bounds-checks cdata only in debug.
    local queue_size = width * height
    if map.ink then
        queue_size = math.max(1, map.ink)
    end
    local seen = ffi.new("uint8_t[?]", width * height)
    local queue = ffi.new("int32_t[?]", queue_size)
    local scratch = {
        left = ffi.new("int32_t[?]", height),
        right = ffi.new("int32_t[?]", height),
        top = ffi.new("int32_t[?]", width),
        bottom = ffi.new("int32_t[?]", width),
    }

    local bodies = {}
    local small_ink = 0
    local small_mask = ffi.new("uint8_t[?]", width * height)
    local small_cutoff = width * height * PANEL_TEXT_COMPONENT_FRAC
    for index = 0, width * height - 1 do
        if data[index] == 1 and seen[index] == 0 then
            local head, tail = 0, 1
            queue[0], seen[index] = index, 1
            local left, right, top, bottom = width, 0, height, 0
            while head < tail do
                local position = queue[head]
                head = head + 1
                local y = math.floor(position / width)
                local x = position - y * width
                if x < left then
                    left = x
                end
                if x > right then
                    right = x
                end
                if y < top then
                    top = y
                end
                if y > bottom then
                    bottom = y
                end
                local first_x, last_x = math.max(0, x - 1), math.min(width - 1, x + 1)
                for ny = math.max(0, y - 1), math.min(height - 1, y + 1) do
                    local row = ny * width
                    for neighbour = row + first_x, row + last_x do
                        if seen[neighbour] == 0 and data[neighbour] == 1 then
                            seen[neighbour] = 1
                            queue[tail] = neighbour
                            tail = tail + 1
                        end
                    end
                end
            end
            if tail < small_cutoff then
                small_ink = small_ink + tail
                for i = 0, tail - 1 do
                    small_mask[queue[i]] = 1
                end
            end
            local w, h = right - left + 1, bottom - top + 1
            if w >= width * PANEL_BODY_MIN_SIDE_FRAC
                and h >= height * PANEL_BODY_MIN_SIDE_FRAC
                and w * h >= width * height * PANEL_BODY_MIN_AREA_FRAC then
                local box = { x = left, y = top, w = w, h = h }
                box.frame_sides = frameSides(scratch, queue, tail, width, box, tolerance)
                if box.frame_sides >= PANEL_BODY_FRAME_MIN then
                    bodies[#bodies + 1] = box
                end
            end
        end
    end
    return bodies, small_ink, small_mask
end

local function blocked(ctx, x0, x1, y0, y1, axis, min_sides, region)
    local bodies = ctx.bodies
    if not bodies then
        return nil
    end
    for i = 1, #bodies do
        local b = bodies[i]
        local covers = region and b.frame_sides < PANEL_LINE_FRAME_SIDES
            and b.x <= region.left and b.x + b.w - 1 >= region.right
            and b.y <= region.top and b.y + b.h - 1 >= region.bottom
        if not covers and (not min_sides or b.frame_sides >= min_sides) then
            if axis == "rows" then
                if b.y < y0 and b.y + b.h - 1 > y1
                    and b.x <= x0 and b.x + b.w - 1 >= x1 then
                    return b
                end
            elseif b.x < x0 and b.x + b.w - 1 > x1
                and b.y <= y0 and b.y + b.h - 1 >= y1 then
                return b
            end
        end
    end
    return nil
end

local function edgesSlanted(edges)
    if not edges then
        return false
    end
    return edges.l.b ~= 0 or edges.r.b ~= 0
        or edges.t.b ~= 0 or edges.bo.b ~= 0
end

-- The x cells on row y that lie inside the region's four edge planes.
local function edgeSpan(edges, y, lo, hi)
    local l, r, t, bo = edges.l, edges.r, edges.t, edges.bo
    local v = math.ceil(l.a + l.b * y)
    if v > lo then
        lo = v
    end
    v = math.floor(r.a + r.b * y)
    if v < hi then
        hi = v
    end
    local tb = t.b
    if tb > 0 then
        v = math.floor((y - t.a) / tb)
        if v < hi then
            hi = v
        end
    elseif tb < 0 then
        v = math.ceil((y - t.a) / tb)
        if v > lo then
            lo = v
        end
    elseif y < t.a then
        return 1, 0
    end
    local bb = bo.b
    if bb > 0 then
        v = math.ceil((y - bo.a) / bb)
        if v > lo then
            lo = v
        end
    elseif bb < 0 then
        v = math.floor((y - bo.a) / bb)
        if v < hi then
            hi = v
        end
    elseif y > bo.a then
        return 1, 0
    end
    return lo, hi
end

-- Inclusive bounds, absolute indices -- trimRange and findWidestGutter agree.
-- The accumulator is reused by every node, so a node zeroes only its own span.
local function project(map, x0, y0, x1, y1, rows, cols, edges)
    local data, map_w = map.data, map.w
    for x = x0, x1 do
        cols[x] = 0
    end
    if not edgesSlanted(edges) then
        for y = y0, y1 do
            local base = y * map_w
            local count = 0
            for x = x0, x1 do
                if data[base + x] == 1 then
                    count = count + 1
                    cols[x] = cols[x] + 1
                end
            end
            rows[y] = count
        end
        return
    end
    for y = y0, y1 do
        local lo, hi = edgeSpan(edges, y, x0, x1)
        local count = 0
        if lo <= hi then
            local base = y * map_w
            for x = lo, hi do
                if data[base + x] == 1 then
                    count = count + 1
                    cols[x] = cols[x] + 1
                end
            end
        end
        rows[y] = count
    end
end

local function trimRange(projection, from, to)
    while from <= to and projection[from] == 0 do
        from = from + 1
    end
    while to >= from and projection[to] == 0 do
        to = to - 1
    end
    return from, to
end

-- max_ink is deliberately unfloored: one inked cell has to keep a line out.
local function findWidestGutter(projection, from, to, span, ink_ratio, min_length)
    local max_ink = span * ink_ratio
    local best_start, best_stop, best_length = nil, nil, 0
    local run_start = nil
    for index = from, to do
        if projection[index] <= max_ink then
            if not run_start then
                run_start = index
            end
        else
            if run_start and run_start > from then
                local length = index - run_start
                if length >= min_length and length > best_length then
                    best_start, best_stop, best_length = run_start, index - 1, length
                end
            end
            run_start = nil
        end
    end
    return best_start, best_stop, best_length
end

local function byLengthDesc(a, b)
    return a.length > b.length
end

local function collectGutters(projection, from, to, span, ink_ratio, min_length)
    local max_ink = span * ink_ratio
    local gutters = {}
    local run_start = nil
    for index = from, to do
        if projection[index] <= max_ink then
            if not run_start then
                run_start = index
            end
        else
            if run_start and run_start > from then
                local length = index - run_start
                if length >= min_length then
                    table.insert(gutters, {
                        from = run_start,
                        to = index - 1,
                        length = length,
                    })
                end
            end
            run_start = nil
        end
    end
    table.sort(gutters, byLengthDesc)
    return gutters
end

local function projectColumnsSheared(map, x0, y0, x1, y1, slope, cols, step, edges)
    for x = x0, x1 do
        cols[x] = 0
    end
    local data, map_w = map.data, map.w
    local ymid = math.floor((y0 + y1) / 2)
    local slanted = edgesSlanted(edges)
    for y = y0, y1, step do
        local shift = math.floor(slope * (y - ymid) + 0.5)
        local base = y * map_w
        local lo = x0 + shift
        if lo < x0 then
            lo = x0
        end
        local hi = x1 + shift
        if hi > x1 then
            hi = x1
        end
        if slanted then
            local elo, ehi = edgeSpan(edges, y, x0, x1)
            if elo > lo then
                lo = elo
            end
            if ehi < hi then
                hi = ehi
            end
        end
        for x = lo, hi do
            if data[base + x] == 1 then
                local target = x - shift
                cols[target] = cols[target] + 1
            end
        end
    end
end

local function projectRowsSheared(map, x0, y0, x1, y1, slope, rows, step, edges)
    for y = y0, y1 do
        rows[y] = 0
    end
    local data, map_w = map.data, map.w
    local xmid = math.floor((x0 + x1) / 2)
    local slanted = edgesSlanted(edges)
    for y = y0, y1 do
        local base = y * map_w
        local xs, xe = x0, x1
        if slanted then
            local elo, ehi = edgeSpan(edges, y, x0, x1)
            if elo > xs then
                xs = x0 + math.ceil((elo - x0) / step) * step
            end
            if ehi < xe then
                xe = ehi
            end
        end
        for x = xs, xe, step do
            if data[base + x] == 1 then
                local target = y - math.floor(slope * (x - xmid) + 0.5)
                if target >= y0 and target <= y1 then
                    rows[target] = rows[target] + 1
                end
            end
        end
    end
end

local function minInRange(projection, from, to)
    local smallest = math.huge
    for index = from, to do
        if projection[index] < smallest then
            smallest = projection[index]
        end
    end
    return smallest
end

local function trySlopes(map, left, top, right, bottom, ctx, slope, edges)
    local width = right - left + 1
    local height = bottom - top + 1
    local step = ctx.shear_step
    local out = {}

    projectColumnsSheared(map, left, top, right, bottom, slope, ctx.cols, step,
        edges)
    local ymid = math.floor((top + bottom) / 2)
    for _, gutter in ipairs(collectGutters(ctx.cols, left, right, height / step,
            PANEL_SHEAR_INK_RATIO, ctx.min_gutter)) do
        local split = math.floor((gutter.from + gutter.to) / 2)
        if split > left and split < right then
            local a = split + slope * (top - ymid)
            local b = split + slope * (bottom - ymid)
            if a >= left and a <= right and b >= left and b <= right then
                out[#out + 1] = { axis = "cols", split = split, length = gutter.length }
            end
        end
    end

    projectRowsSheared(map, left, top, right, bottom, slope, ctx.rows, step,
        edges)
    local xmid = math.floor((left + right) / 2)
    for _, gutter in ipairs(collectGutters(ctx.rows, top, bottom, width / step,
            PANEL_SHEAR_INK_RATIO, ctx.min_gutter)) do
        local split = math.floor((gutter.from + gutter.to) / 2)
        if split > top and split < bottom then
            local a = split + slope * (left - xmid)
            local b = split + slope * (right - xmid)
            if a >= top and a <= bottom and b >= top and b <= bottom then
                out[#out + 1] = { axis = "rows", split = split, length = gutter.length }
            end
        end
    end

    return out
end

local function splittable(ctx, ax0, ay0, ax1, ay1, bx0, by0, bx1, by1)
    local function fits(x0, y0, x1, y1)
        local w, h = x1 - x0 + 1, y1 - y0 + 1
        return w >= ctx.min_side and h >= ctx.min_side and w * h >= ctx.min_area
    end
    return fits(ax0, ay0, ax1, ay1) and fits(bx0, by0, bx1, by1)
end

local function refineShearedSplit(map, left, top, right, bottom, axis, split, slope)
    local data, width = map.data, map.w
    local rows = axis == "rows"
    local from, to, lo_bound, hi_bound, mid
    if rows then
        from, to, lo_bound, hi_bound = left, right, top, bottom
        mid = math.floor((left + right) / 2)
    else
        from, to, lo_bound, hi_bound = top, bottom, left, right
        mid = math.floor((top + bottom) / 2)
    end
    local function inked(along, across)
        if rows then
            return data[across * width + along] == 1
        end
        return data[along * width + across] == 1
    end

    local xs, ys, count = {}, {}, 0
    for along = from, to do
        local across = math.floor(split + slope * (along - mid) + 0.5)
        if across >= lo_bound and across <= hi_bound and not inked(along, across) then
            local lo, hi = across, across
            while lo - 1 >= lo_bound and not inked(along, lo - 1) do
                lo = lo - 1
            end
            while hi + 1 <= hi_bound and not inked(along, hi + 1) do
                hi = hi + 1
            end
            if lo > lo_bound and hi < hi_bound then
                count = count + 1
                xs[count], ys[count] = along, (lo + hi) / 2
            end
        end
    end

    local need = math.max(PANEL_SHEAR_FIT_MIN_SAMPLES,
        math.floor((to - from + 1) * PANEL_SHEAR_FIT_MIN_FRAC))
    if count < need then
        return nil
    end
    local mx, my = 0, 0
    for i = 1, count do
        mx, my = mx + xs[i], my + ys[i]
    end
    mx, my = mx / count, my / count
    local num, den = 0, 0
    for i = 1, count do
        local dx = xs[i] - mx
        num = num + dx * (ys[i] - my)
        den = den + dx * dx
    end
    if den == 0 then
        return nil
    end
    local b = num / den
    local a = my - b * mx
    if math.abs(b) > PANEL_SHEAR_FIT_SLOPE_MAX then
        return nil
    end
    local residual = 0
    for i = 1, count do
        local d = ys[i] - (a + b * xs[i])
        residual = residual + d * d
    end
    if math.sqrt(residual / count) > PANEL_SHEAR_FIT_MAX_RESIDUAL then
        return nil
    end
    if math.abs(b - slope) <= PANEL_SHEAR_REFINE_EPS then
        return nil -- the ladder was already right, and the cut keeps its own arithmetic
    end
    local refined = math.floor(a + b * mid + 0.5)
    if refined <= lo_bound or refined >= hi_bound then
        return false
    end
    return refined, b
end

local function shearEdgeStrip(map, axis, split, left, top, right, bottom)
    if axis == "cols" then
        if left == 0 and split + 1 <= map.w * PANEL_LINE_EDGE_STRIP then
            return true
        end
        if right == map.w - 1 and right - split <= map.w * PANEL_LINE_EDGE_STRIP then
            return true
        end
    else
        if top == 0 and split + 1 <= map.h * PANEL_LINE_EDGE_STRIP then
            return true
        end
        if bottom == map.h - 1 and bottom - split <= map.h * PANEL_LINE_EDGE_STRIP then
            return true
        end
    end
    return false
end

local function edgeStrip(map, axis, from, to, left, top, right, bottom)
    if axis == "cols" then
        if left == 0 and from <= map.w * PANEL_LINE_EDGE_STRIP then
            return true
        end
        if right == map.w - 1 and right - to <= map.w * PANEL_LINE_EDGE_STRIP then
            return true
        end
    else
        if top == 0 and from <= map.h * PANEL_LINE_EDGE_STRIP then
            return true
        end
        if bottom == map.h - 1 and bottom - to <= map.h * PANEL_LINE_EDGE_STRIP then
            return true
        end
    end
    return false
end

-- A cut through broad whitespace is artwork white, not a panel gutter.
local function shearGapWide(map, axis, split, slope, left, top, right, bottom)
    local data, width = map.data, map.w
    local across = axis == "cols"
    local mid = across and math.floor((top + bottom) / 2)
        or math.floor((left + right) / 2)
    local from = across and top or left
    local to = across and bottom or right
    local lo_bound = across and left or top
    local hi_bound = across and right or bottom
    local limit = math.max(2,
        math.floor((hi_bound - lo_bound + 1) * PANEL_SHEAR_GAP_FRAC))
    local empty, wide = 0, 0
    for along = from, to do
        local at = math.floor(split + slope * (along - mid) + 0.5)
        if at >= lo_bound and at <= hi_bound then
            local cell = across and data[along * width + at]
                or data[at * width + along]
            if cell == 0 then
                local lo, hi = at, at
                if across then
                    while lo > lo_bound and data[along * width + lo - 1] == 0 do
                        lo = lo - 1
                    end
                    while hi < hi_bound and data[along * width + hi + 1] == 0 do
                        hi = hi + 1
                    end
                else
                    while lo > lo_bound and data[(lo - 1) * width + along] == 0 do
                        lo = lo - 1
                    end
                    while hi < hi_bound and data[(hi + 1) * width + along] == 0 do
                        hi = hi + 1
                    end
                end
                empty = empty + 1
                if hi - lo + 1 > limit then
                    wide = wide + 1
                end
            end
        end
    end
    return empty > 0 and wide * 2 > empty
end

-- Long thin background corridors hold the slope the coarse ladder cannot see.
local function collectChainSlopes(map, left, top, right, bottom, axis, out)
    local data, map_w = map.data, map.w
    local along_lo, along_hi, across_lo, across_hi
    if axis == "cols" then
        along_lo, along_hi = top, bottom
        across_lo, across_hi = left, right
    else
        along_lo, along_hi = left, right
        across_lo, across_hi = top, bottom
    end
    local along_span = along_hi - along_lo + 1
    local across_span = across_hi - across_lo + 1
    local max_w = math.max(2, math.floor(across_span * PANEL_CHAIN_GAP_FRAC))
    local min_len = math.max(PANEL_SHEAR_FIT_MIN_SAMPLES,
        math.floor(along_span * PANEL_CHAIN_MIN_FRAC))
    local gap = PANEL_CHAIN_BREAK_LINES
    local tol = 1
    local stride = axis == "cols" and 1 or map_w
    local active = {}
    local all = {}
    local run_lo, run_hi = {}, {}
    for t = along_lo, along_hi do
        local n_runs = 0
        local base
        if axis == "cols" then
            base = t * map_w + across_lo
        else
            base = across_lo * map_w + t
        end
        local seen_ink = false
        local run_start
        for p = across_lo, across_hi do
            if data[base] == 1 then
                if seen_ink and run_start then
                    local w = p - run_start
                    if w <= max_w then
                        n_runs = n_runs + 1
                        run_lo[n_runs] = run_start
                        run_hi[n_runs] = p - 1
                    end
                end
                run_start = nil
                seen_ink = true
            elseif seen_ink and not run_start then
                run_start = p
            end
            base = base + stride
        end

        local matched = {}
        local an = #active
        local ai = 1
        for r = 1, n_runs do
            local rlo, rhi = run_lo[r], run_hi[r]
            while ai <= an and active[ai].hi < rlo - tol do
                ai = ai + 1
            end
            local rc = (rlo + rhi) / 2
            local best, bestd
            local scan = ai
            while scan <= an and active[scan].lo <= rhi + tol do
                local c = active[scan]
                if c.used ~= t and c.hi >= rlo - tol then
                    local d = math.abs((c.lo + c.hi) / 2 - rc)
                    if not best or d < bestd then
                        best, bestd = c, d
                    end
                end
                scan = scan + 1
            end
            local c = best
            if c then
                c.used = t
                c.last_t = t
                c.lo, c.hi = rlo, rhi
                c.n = c.n + 1
                c.st = c.st + t
                c.sx = c.sx + rc
                c.stt = c.stt + t * t
                c.stx = c.stx + t * rc
                c.sxx = c.sxx + rc * rc
            else
                c = {
                    used = t, last_t = t, lo = rlo, hi = rhi, n = 1,
                    st = t, sx = rc, stt = t * t, stx = t * rc, sxx = rc * rc,
                }
                all[#all + 1] = c
            end
            matched[#matched + 1] = c
        end

        local unmatched = {}
        for i = 1, an do
            local c = active[i]
            if c.used ~= t and t - c.last_t <= gap then
                unmatched[#unmatched + 1] = c
            end
        end
        local merged = {}
        local mi, ui = 1, 1
        while mi <= #matched or ui <= #unmatched do
            if ui > #unmatched
                or (mi <= #matched and matched[mi].lo <= unmatched[ui].lo) then
                merged[#merged + 1] = matched[mi]
                mi = mi + 1
            else
                merged[#merged + 1] = unmatched[ui]
                ui = ui + 1
            end
        end
        active = merged
    end

    for i = 1, #all do
        local c = all[i]
        if c.n >= min_len then
            local n = c.n
            local den = n * c.stt - c.st * c.st
            if den > 0 then
                local b = (n * c.stx - c.st * c.sx) / den
                if math.abs(b) <= PANEL_SHEAR_FIT_SLOPE_MAX then
                    local a = (c.sx - b * c.st) / n
                    local sse = c.sxx - a * c.sx - b * c.stx
                    local rms = math.sqrt(sse > 0 and sse / n or 0)
                    if rms <= PANEL_CHAIN_MAX_RESIDUAL then
                        out[#out + 1] = { slope = b, length = n }
                    end
                end
            end
        end
    end
end

local function chainSlopes(map, left, top, right, bottom)
    local found = {}
    collectChainSlopes(map, left, top, right, bottom, "cols", found)
    collectChainSlopes(map, left, top, right, bottom, "rows", found)
    table.sort(found, function(a, b) return a.length > b.length end)
    local slopes = {}
    for _, item in ipairs(found) do
        local duplicate = false
        for _, slope in ipairs(slopes) do
            if math.abs(slope - item.slope) <= PANEL_CHAIN_SLOPE_DEDUP then
                duplicate = true
                break
            end
        end
        if not duplicate then
            slopes[#slopes + 1] = item.slope
            if #slopes >= PANEL_CHAIN_MAX_SLOPES then
                break
            end
        end
    end
    return slopes
end

-- Score every viable slope before cutting: gutter, balance, then hint.
local function findShearedSplit(map, left, top, right, bottom, ctx, edges)
    local original_hint = ctx.slope_hint
    local best
    local function better(length, balance, offset, best_c)
        if not best_c then
            return true
        end
        if length ~= best_c.length then
            return length > best_c.length
        end
        if balance ~= best_c.balance then
            return balance > best_c.balance
        end
        return offset > best_c.offset
    end
    local function evaluate(slope)
        for _, cand in ipairs(trySlopes(map, left, top, right, bottom, ctx, slope,
                edges)) do
            local axis, split = cand.axis, cand.split
            local ok
            if cand.length < PANEL_SHEAR_MIN_GUTTER
                and math.abs(slope) > PANEL_SHEAR_STEEP_SLOPE then
                ok = false
            elseif axis == "cols" then
                ok = splittable(ctx, left, top, split, bottom,
                    split + 1, top, right, bottom)
            else
                ok = splittable(ctx, left, top, right, split,
                    left, split + 1, right, bottom)
            end
            if ok then
                local refined, fitted = refineShearedSplit(map, left, top, right, bottom,
                    axis, split, slope)
                if refined ~= false then
                    local usplit = refined or split
                    local uslope = fitted or slope
                    if not shearEdgeStrip(map, axis, usplit,
                            left, top, right, bottom) then
                        local balance
                        if axis == "cols" then
                            balance = math.min(usplit - left + 1, right - usplit)
                        else
                            balance = math.min(usplit - top + 1, bottom - usplit)
                        end
                        local hint = original_hint or uslope
                        local offset = -math.abs(uslope - hint)
                        if better(cand.length, balance, offset, best) then
                            best = {
                                axis = axis, split = usplit, slope = uslope,
                                length = cand.length, balance = balance, offset = offset,
                            }
                        end
                    end
                end
            end
        end
    end
    if original_hint then
        evaluate(original_hint)
    end
    for _, slope in ipairs(PANEL_SHEAR_SLOPES) do
        if slope ~= original_hint then
            evaluate(slope)
        end
    end
    if not best then
        local tried = {}
        if original_hint then
            tried[original_hint] = true
        end
        for _, slope in ipairs(PANEL_SHEAR_SLOPES) do
            tried[slope] = true
        end
        for _, slope in ipairs(chainSlopes(map, left, top, right, bottom)) do
            if not tried[slope] then
                tried[slope] = true
                evaluate(slope)
            end
        end
    end
    if not best then
        return nil
    end
    ctx.slope_hint = best.slope
    return best.axis, best.split
end

local function lineBands(projection, from, to, span, support, soften)
    local bands = {}
    local index = from + 1
    while index < to do
        if projection[index] >= span * support then
            local a = index
            while a - 1 >= from and projection[a - 1] >= span * support do
                a = a - 1
            end
            local b = index
            while b + 1 <= to and projection[b + 1] >= span * support do
                b = b + 1
            end
            local thick = b - a + 1
            if thick <= PANEL_LINE_MAX_THICK then
                local lo = a - 1 >= from and projection[a - 1] or 0
                local hi = b + 1 <= to and projection[b + 1] or 0
                local sharp = (projection[a] + projection[b]) / 2
                local add = math.max(lo, hi) < sharp * PANEL_LINE_SHARP
                if soften and not add and thick == 1 then
                    local soft = span * PANEL_LINE_SOFT
                    if math.max(lo, hi) >= soft then
                        if lo >= hi then
                            a = a - 1
                        else
                            b = b + 1
                        end
                        thick = 2
                        lo = a - 1 >= from and projection[a - 1] or 0
                        hi = b + 1 <= to and projection[b + 1] or 0
                        sharp = (projection[a] + projection[b]) / 2
                        add = sharp >= span * support
                            and math.max(lo, hi) < sharp * PANEL_LINE_SHARP
                    end
                end
                if add then
                    bands[#bands + 1] = {
                        from = a, to = b, thick = thick,
                        support = sharp / span,
                    }
                end
            end
            index = b + 1
        else
            index = index + 1
        end
    end
    return bands
end

local function thickRuns(projection, from, to, span)
    local runs = {}
    local i = from
    while i <= to do
        if projection[i] >= span * PANEL_THICK_LINE_SUPPORT then
            local a = i
            while i <= to and projection[i] >= span * PANEL_THICK_LINE_SUPPORT do
                i = i + 1
            end
            local b = i - 1
            local thick = b - a + 1
            if thick >= PANEL_THICK_LINE_MIN and thick <= PANEL_THICK_LINE_MAX then
                local has_lo = a - 1 >= from
                local has_hi = b + 1 <= to
                local lo = has_lo and projection[a - 1] or 0
                local hi = has_hi and projection[b + 1] or 0
                local peak = math.min(projection[a], projection[b])
                if (not has_lo or lo > 0) and (not has_hi or hi > 0)
                    and math.min(lo, hi) < peak * PANEL_THICK_LINE_SHARP then
                    local total = 0
                    for k = a, b do
                        total = total + projection[k]
                    end
                    runs[#runs + 1] = {
                        from = a, to = b, thick = thick,
                        support = total / (thick * span),
                    }
                end
            end
        else
            i = i + 1
        end
    end
    return runs
end

local function meanIn(projection, from, to, span)
    if to < from or span < 1 then
        return 0
    end
    local total = 0
    for index = from, to do
        total = total + projection[index]
    end
    return total / ((to - from + 1) * span)
end

local function backgroundBandOk(map, axis, pos, span0, span1, thick)
    local best = 0
    for side = -1, 1, 2 do
        local start = pos + side * (math.floor(thick / 2) + 2)
        local hits, total = 0, 0
        if axis == "h" then
            for y = math.max(0, start - 2), math.min(map.h - 1, start + 2) do
                local base = y * map.w
                for x = span0, span1 do
                    if map.data[base + x] == 0 then
                        hits = hits + 1
                    end
                    total = total + 1
                end
            end
        else
            for x = math.max(0, start - 2), math.min(map.w - 1, start + 2) do
                for y = span0, span1 do
                    if map.data[y * map.w + x] == 0 then
                        hits = hits + 1
                    end
                    total = total + 1
                end
            end
        end
        local fraction = total > 0 and hits / total or 0
        if fraction > best then
            best = fraction
        end
    end
    return best
end

local function bodyCoversRegion(ctx, left, top, right, bottom)
    for _, b in ipairs(ctx.bodies) do
        if b.x <= left and b.x + b.w - 1 >= right
            and b.y <= top and b.y + b.h - 1 >= bottom then
            return true
        end
    end
    return false
end

-- Lines inside a low-sided body that runs past the region are artwork strokes.
local function lineInOuterBody(ctx, left, top, right, bottom)
    for _, b in ipairs(ctx.bodies) do
        if b.frame_sides < PANEL_LINE_FRAME_SIDES
            and b.x <= left and b.x + b.w - 1 >= right
            and b.y <= top and b.y + b.h - 1 >= bottom
            and (b.x < left or b.x + b.w - 1 > right
                or b.y < top or b.y + b.h - 1 > bottom) then
            return true
        end
    end
    return false
end

local function lineBandDark(map, axis, a, b, lo, hi)
    local luma = map.luma
    local total, count = 0, 0
    if axis == "rows" then
        for y = a, b do
            for x = lo, hi do
                total = total + luma(y, x)
                count = count + 1
            end
        end
    else
        for x = a, b do
            for y = lo, hi do
                total = total + luma(y, x)
                count = count + 1
            end
        end
    end
    local mean = total / math.max(1, count)
    return math.abs(mean - map.bg) >= map.bg * PANEL_LINE_DARK_CONTRAST
end

local function lineBesideGutter(projection, a, b, from, to, span)
    local function clear(s0, s1)
        if s0 < from or s1 > to then
            return 0
        end
        local ink = 0
        for i = s0, s1 do
            ink = ink + projection[i]
        end
        return 1 - ink / (span * (s1 - s0 + 1))
    end
    local function peak(s0, s1)
        local best = 0
        for i = math.max(from, s0), math.min(to, s1) do
            if projection[i] > best then
                best = projection[i]
            end
        end
        return best
    end
    local need = span * PANEL_LINE_GUTTER_PAIR
    local left = clear(a - 2, a - 1) >= PANEL_LINE_GUTTER_CLEAR
        and peak(a - 5, a - 3) >= need
    local right = clear(b + 1, b + 2) >= PANEL_LINE_GUTTER_CLEAR
        and peak(b + 3, b + 5) >= need
    return left or right
end

local function lineThroughBodyOk(projection, a, b, left, top, right, bottom,
    axis, covered)
    if not covered then
        return false
    end
    if axis == "rows" then
        return lineBesideGutter(projection, a, b, top, bottom, right - left + 1)
    end
    return lineBesideGutter(projection, a, b, left, right, bottom - top + 1)
end

local function insideFrame(ctx, x0, x1, y0, y1, axis)
    for _, b in ipairs(ctx.bodies) do
        if b.frame_sides >= PANEL_LINE_FRAME_SIDES then
            local bx0, bx1 = b.x, b.x + b.w - 1
            local by0, by1 = b.y, b.y + b.h - 1
            if axis == "rows" then
                if by0 < y0 and by1 > y1
                    and math.min(bx1, x1) >= math.max(bx0, x0)
                    and math.min(y0 - by0, by1 - y1)
                        > b.h * PANEL_LINE_FRAME_MARGIN then
                    return b
                end
            elseif bx0 < x0 and bx1 > x1
                and math.min(by1, y1) >= math.max(by0, y0)
                and math.min(x0 - bx0, bx1 - x1)
                    > b.w * PANEL_LINE_FRAME_MARGIN then
                return b
            end
        end
    end
    return nil
end

local function hatchKeep(bands)
    local keep = {}
    for _, b in ipairs(bands) do
        local close = 0
        for _, o in ipairs(bands) do
            if o ~= b then
                local gap
                if o.from > b.to then
                    gap = o.from - b.to - 1
                elseif o.to < b.from then
                    gap = b.from - o.to - 1
                else
                    gap = 0
                end
                if gap >= 0 and gap <= PANEL_HATCH_GAP then
                    close = close + 1
                end
            end
        end
        if close < 2 then
            keep[#keep + 1] = b
        end
    end
    return keep
end

local function darkBarColumn(map, x, top, bottom)
    local data, width, luma = map.data, map.w, map.luma
    local dark_count = 0
    for y = top, bottom do
        if data[y * width + x] ~= 1 then
            return false
        end
        if luma(y, x) <= PANEL_EDGE_BAR_LUMA then
            dark_count = dark_count + 1
        end
    end
    return dark_count >= (bottom - top + 1) * PANEL_EDGE_BAR_DARK
end

local function darkBarRow(map, y, left, right)
    local data, width, luma = map.data, map.w, map.luma
    local base = y * width
    local dark_count = 0
    for x = left, right do
        if data[base + x] ~= 1 then
            return false
        end
        if luma(y, x) <= PANEL_EDGE_BAR_LUMA then
            dark_count = dark_count + 1
        end
    end
    return dark_count >= (right - left + 1) * PANEL_EDGE_BAR_DARK
end

local function stripEdgeBars(map)
    local data, width, height = map.data, map.w, map.h
    local lw = 0
    while lw < width and darkBarColumn(map, lw, 0, height - 1) do
        lw = lw + 1
    end
    local rw = 0
    while rw < width and darkBarColumn(map, width - 1 - rw, 0, height - 1) do
        rw = rw + 1
    end
    local th = 0
    while th < height and darkBarRow(map, th, 0, width - 1) do
        th = th + 1
    end
    local bh = 0
    while bh < height and darkBarRow(map, height - 1 - bh, 0, width - 1) do
        bh = bh + 1
    end
    if lw < PANEL_EDGE_BAR_MIN and rw < PANEL_EDGE_BAR_MIN
        and th < PANEL_EDGE_BAR_MIN and bh < PANEL_EDGE_BAR_MIN then
        return false
    end
    for y = 0, height - 1 do
        local base = y * width
        for x = 0, lw - 1 do
            data[base + x] = 0
        end
        for x = width - rw, width - 1 do
            data[base + x] = 0
        end
    end
    for y = 0, th - 1 do
        local base = y * width
        for x = 0, width - 1 do
            data[base + x] = 0
        end
    end
    for y = height - bh, height - 1 do
        local base = y * width
        for x = 0, width - 1 do
            data[base + x] = 0
        end
    end
    return true
end

local function trimEdgeBars(map, left, top, right, bottom)
    local width, height = map.w, map.h
    local changed = false
    if left == 0 then
        local k = 0
        while k < right - left and darkBarColumn(map, k, top, bottom) do
            k = k + 1
        end
        if k >= PANEL_EDGE_BAR_MIN then
            left, changed = k, true
        end
    end
    if right == width - 1 then
        local k = 0
        while k < right - left and darkBarColumn(map, width - 1 - k, top, bottom) do
            k = k + 1
        end
        if k >= PANEL_EDGE_BAR_MIN then
            right, changed = width - 1 - k, true
        end
    end
    if top == 0 then
        local k = 0
        while k < bottom - top and darkBarRow(map, top + k, left, right) do
            k = k + 1
        end
        if k >= PANEL_EDGE_BAR_MIN then
            top, changed = k, true
        end
    end
    if bottom == height - 1 then
        local k = 0
        while k < bottom - top and darkBarRow(map, height - 1 - k, left, right) do
            k = k + 1
        end
        if k >= PANEL_EDGE_BAR_MIN then
            bottom, changed = height - 1 - k, true
        end
    end
    if changed then
        return { left, top, right, bottom }
    end
    return nil
end

local function pageHasHatching(map)
    local rows = ffi.new("int32_t[?]", map.h)
    local cols = ffi.new("int32_t[?]", map.w)
    project(map, 0, 0, map.w - 1, map.h - 1, rows, cols)
    local count = #lineBands(rows, 0, map.h - 1, map.w, PANEL_HATCH_LINE_SUPPORT)
        + #lineBands(cols, 0, map.w - 1, map.h, PANEL_HATCH_LINE_SUPPORT)
    if count >= PANEL_HATCH_BANDS then
        return true
    end
    local thin, thick = 0, 0
    for _, bands in ipairs({
        lineBands(rows, 0, map.h - 1, map.w, PANEL_HATCH_WIDE_SUPPORT),
        lineBands(cols, 0, map.w - 1, map.h, PANEL_HATCH_WIDE_SUPPORT),
    }) do
        for _, b in ipairs(bands) do
            if b.thick == 1 then
                thin = thin + 1
            elseif b.thick >= 3 then
                thick = thick + 1
            end
        end
    end
    return thin >= PANEL_HATCH_WIDE_THIN and thick >= PANEL_HATCH_WIDE_THICK
end

local function tightBounds(map, x0, y0, x1, y1, el, er, et, ebo)
    local data, width = map.data, map.w
    local nl, nr, nt, nb = x1, x0, y1, y0
    local ink = 0
    for y = y0, y1 do
        local base = y * width
        for x = x0, x1 do
            if data[base + x] == 1
                and x >= el.a + el.b * y and x <= er.a + er.b * y
                and y >= et.a + et.b * x and y <= ebo.a + ebo.b * x then
                ink = ink + 1
                if x < nl then
                    nl = x
                end
                if x > nr then
                    nr = x
                end
                if y < nt then
                    nt = y
                end
                if y > nb then
                    nb = y
                end
            end
        end
    end
    if ink == 0 then
        return nil
    end
    return { nl, nt, nr, nb, ink }
end

local function leafSmallInk(mask, width, x0, y0, x1, y1)
    local count = 0
    for y = y0, y1 do
        local base = y * width
        for x = x0, x1 do
            count = count + mask[base + x]
        end
    end
    return count
end

local function sumIn(projection, from, to)
    local total = 0
    for index = from, to do
        total = total + projection[index]
    end
    return total
end

local function childBody(ctx, x0, y0, x1, y1, caption)
    local bodies = ctx.bodies
    if not bodies then
        return false
    end
    for i = 1, #bodies do
        local b = bodies[i]
        local ix0 = math.max(x0, b.x)
        local iy0 = math.max(y0, b.y)
        local ix1 = math.min(x1, b.x + b.w - 1)
        local iy1 = math.min(y1, b.y + b.h - 1)
        if ix1 >= ix0 and iy1 >= iy0
            and b.frame_sides >= (caption and 3 or PANEL_LINE_FRAME_SIDES)
            and (ix1 - ix0 + 1) * (iy1 - iy0 + 1) >= b.w * b.h * 0.6 then
            if not caption then
                return true
            end
            local long, short = b.w, b.h
            if b.h > b.w then
                long, short = b.h, b.w
            end
            if long < short * 2.5 then
                return true
            end
        end
    end
    return false
end

local function childHasPanelBody(ctx, x0, y0, x1, y1)
    return childBody(ctx, x0, y0, x1, y1, false)
end

local function childHasCaptionBody(ctx, x0, y0, x1, y1)
    return childBody(ctx, x0, y0, x1, y1, true)
end

local function lineChildIsText(ctx, x0, y0, x1, y1, ink, region_area)
    local area = (x1 - x0 + 1) * (y1 - y0 + 1)
    if ink > 0 and area < region_area * PANEL_TEXT_CHILD_AREA_FRAC
        and leafSmallInk(ctx.small_mask, ctx.map_w, x0, y0, x1, y1)
            >= ink * PANEL_TEXT_CHILD_FRAC
        and not childHasPanelBody(ctx, x0, y0, x1, y1) then
        return true
    end
    return false
end

local function straightChildIsText(ctx, x0, y0, x1, y1, ink, region_area)
    local area = (x1 - x0 + 1) * (y1 - y0 + 1)
    if ink > 0 and area < region_area * PANEL_TEXT_CHILD_AREA_FRAC
        and leafSmallInk(ctx.small_mask, ctx.map_w, x0, y0, x1, y1)
            >= ink * PANEL_STRAIGHT_TEXT_FRAC then
        return true
    end
    return false
end

local function rectChildIsText(map, ctx, x0, y0, x1, y1, region_area)
    local area = (x1 - x0 + 1) * (y1 - y0 + 1)
    if area >= region_area * PANEL_TEXT_CHILD_AREA_FRAC
        or childHasPanelBody(ctx, x0, y0, x1, y1) then
        return false
    end
    local data, width, mask = map.data, map.w, ctx.small_mask
    local ink, small = 0, 0
    for y = y0, y1 do
        local base = y * width
        for x = x0, x1 do
            local i = base + x
            if data[i] == 1 then
                ink = ink + 1
                if mask[i] == 1 then
                    small = small + 1
                end
            end
        end
    end
    return ink > 0 and small >= ink * PANEL_TEXT_CHILD_FRAC
end

local function emitLeaf(x0, y0, x1, y1, ink, ctx, out, edges)
    local w = x1 - x0 + 1
    local h = y1 - y0 + 1
    if w < ctx.min_side or h < ctx.min_side or w * h < ctx.min_area then
        return
    end
    local long_side, short_side = w, h
    if h > w then
        long_side, short_side = h, w
    end
    if long_side >= short_side * PANEL_SLIVER_ASPECT and ink < ctx.sliver_ink then
        return
    end
    -- Keep page-sized leaves so a text page stays one accepted panel.
    if ink > 0 and w * h * 2 < ctx.map_area
        and leafSmallInk(ctx.small_mask, ctx.map_w, x0, y0, x1, y1)
            >= ink * PANEL_TEXT_LEAF_FRAC
        and not childHasCaptionBody(ctx, x0, y0, x1, y1) then
        return
    end
    table.insert(out, { x = x0, y = y0, w = w, h = h, edges = edges })
end

-- A side frame crossing an empty row marks panel interior white, not a gap.
local function insideSideFrames(map, left, right, top, bottom, row_start, row_stop)
    local data, width = map.data, map.w
    local function hasLine(dir)
        for d = 1, 8 do
            local x = dir < 0 and left - d or right + d
            if x >= 0 and x < width then
                local crosses = true
                for y = row_start, row_stop do
                    if data[y * width + x] ~= 1 then
                        crosses = false
                        break
                    end
                end
                if crosses then
                    local count = 0
                    for y = top, bottom do
                        if data[y * width + x] == 1 then
                            count = count + 1
                        end
                    end
                    if count >= (bottom - top + 1) * 0.75 then
                        return true
                    end
                end
            end
        end
        return false
    end
    return hasLine(-1) and hasLine(1)
end

local function nearOccludedLine(a, b, lines)
    for i = 1, #lines do
        local line = lines[i]
        local gap
        if line.to < a then
            gap = a - line.to - 1
        elseif line.from > b then
            gap = line.from - b - 1
        else
            gap = 0
        end
        if gap >= 0 and gap <= PANEL_OCCLUDED_LINE_NEAR and line.thick >= 2 then
            return true
        end
    end
    return false
end

local function occludedBandStats(map, axis, a, b, left, top, right, bottom)
    local data, width = map.data, map.w
    local rows = axis == "rows"
    local along0 = rows and left or top
    local along1 = rows and right or bottom
    local length = along1 - along0 + 1
    local clear, run, maxRun, first, last = 0, 0, 0, nil, nil
    for along = along0, along1 do
        local hit = false
        if rows then
            for across = a, b do
                if data[across * width + along] == 1 then
                    hit = true
                    break
                end
            end
        else
            for across = a, b do
                if data[along * width + across] == 1 then
                    hit = true
                    break
                end
            end
        end
        if hit then
            run = run + 1
            if run > maxRun then
                maxRun = run
            end
        else
            clear = clear + 1
            run = 0
            if not first then
                first = along
            end
            last = along
        end
    end
    if not first then
        return nil
    end
    return clear / length, maxRun, first - along0, along1 - last
end

local function findOccludedBand(map, axis, projection, left, top, right, bottom, ctx)
    local width = right - left + 1
    local height = bottom - top + 1
    local rows = axis == "rows"
    local from, to, span = rows and top or left, rows and bottom or right,
        rows and width or height
    local lines = lineBands(projection, from, to, span, PANEL_OCCLUDED_LINE_SUPPORT)
    local cap = span * PANEL_OCCLUDED_GUTTER_INK
    local best_a, best_b, best_thick = nil, nil, 0
    local start = nil
    for i = from, to do
        if projection[i] <= cap then
            if not start then
                start = i
            end
        else
            if start then
                local finish = i - 1
                local thick = finish - start + 1
                if start > from and finish < to
                    and thick >= 2 and thick <= PANEL_OCCLUDED_GUTTER_MAX_THICK
                    and thick > best_thick and nearOccludedLine(start, finish, lines) then
                    local cover, maxRun, edge0, edge1 =
                        occludedBandStats(map, axis, start, finish, left, top, right, bottom)
                    local ok = cover and cover >= PANEL_OCCLUDED_COVER
                        and maxRun <= span * PANEL_OCCLUDED_GAP_FRAC
                        and edge0 <= span * PANEL_OCCLUDED_ANCHOR_FRAC
                        and edge1 <= span * PANEL_OCCLUDED_ANCHOR_FRAC
                        and sumIn(projection, start, finish)
                            <= span * thick * PANEL_OCCLUDED_MEAN_INK
                    if ok then
                        if rows then
                            ok = not insideFrame(ctx, left, right, start, finish, "rows")
                                and not edgeStrip(map, "rows", start, finish,
                                    left, top, right, bottom)
                                and splittable(ctx, left, top, right, start - 1,
                                    left, finish + 1, right, bottom)
                                and math.min(
                                    meanIn(projection, top, start - 1, width),
                                    meanIn(projection, finish + 1, bottom, width))
                                    >= PANEL_OCCLUDED_CHILD_INK
                        else
                            ok = not insideFrame(ctx, start, finish, top, bottom, "cols")
                                and not edgeStrip(map, "cols", start, finish,
                                    left, top, right, bottom)
                                and splittable(ctx, left, top, start - 1, bottom,
                                    finish + 1, top, right, bottom)
                                and math.min(
                                    meanIn(projection, left, start - 1, height),
                                    meanIn(projection, finish + 1, right, height))
                                    >= PANEL_OCCLUDED_CHILD_INK
                        end
                    end
                    if ok then
                        best_a, best_b, best_thick = start, finish, thick
                    end
                end
            end
            start = nil
        end
    end
    return best_a, best_b, best_thick
end

local function findOccludedGutter(map, left, top, right, bottom, ctx)
    local row_a, row_b, row_thick = findOccludedBand(map, "rows", ctx.rows,
        left, top, right, bottom, ctx)
    local col_a, col_b, col_thick = findOccludedBand(map, "cols", ctx.cols,
        left, top, right, bottom, ctx)
    if row_a and (not col_a or row_thick >= col_thick) then
        return "rows", row_a, row_b
    elseif col_a then
        return "cols", col_a, col_b
    end
    return nil
end

local function cut(map, x0, y0, x1, y1, edges, depth, ctx, out)
    if x1 < x0 or y1 < y0 or #out >= PANEL_MAX_PANELS then
        return
    end

    project(map, x0, y0, x1, y1, ctx.rows, ctx.cols, edges)
    local top, bottom = trimRange(ctx.rows, y0, y1)
    local left, right = trimRange(ctx.cols, x0, x1)
    if bottom < top or right < left then
        return -- region is entirely background
    end
    local bars = trimEdgeBars(map, left, top, right, bottom)
    if bars then
        left, top, right, bottom = bars[1], bars[2], bars[3], bars[4]
        project(map, left, top, right, bottom, ctx.rows, ctx.cols, edges)
        top, bottom = trimRange(ctx.rows, top, bottom)
        left, right = trimRange(ctx.cols, left, right)
    end

    local el = left == x0 and edges.l or { a = left, b = 0 }
    local er = right == x1 and edges.r or { a = right, b = 0 }
    local et = top == y0 and edges.t or { a = top, b = 0 }
    local ebo = bottom == y1 and edges.bo or { a = bottom, b = 0 }

    -- Summed before the sheared search and recursion overwrite the shared buffers.
    local region_ink = 0
    for y = top, bottom do
        region_ink = region_ink + ctx.rows[y]
    end

    if depth < PANEL_MAX_DEPTH then
        local width = right - left + 1
        local height = bottom - top + 1
        local row_start, row_stop, row_length = nil, nil, 0
        local col_start, col_stop, col_length = nil, nil, 0
        if not ctx.thick_found then
            row_start, row_stop, row_length =
                findWidestGutter(ctx.rows, top, bottom, width, ctx.ink_ratio, ctx.min_gutter)
            col_start, col_stop, col_length =
                findWidestGutter(ctx.cols, left, right, height, ctx.ink_ratio, ctx.min_gutter)
        end

        local straight_sides = ctx.dark_bg and PANEL_DARK_VETO_SIDES or nil
        local row_hit = row_length > 0
            and blocked(ctx, left, right, row_start, row_stop, "rows", straight_sides)
        local col_hit = col_length > 0
            and blocked(ctx, col_start, col_stop, top, bottom, "cols", straight_sides)
        local row_ok = row_length > 0 and not row_hit
        local col_ok = col_length > 0 and not col_hit
        local region_area = width * height
        if row_ok and insideSideFrames(map, left, right, top, bottom,
                row_start, row_stop) then
            row_ok = false
        end
        if col_ok and not childHasPanelBody(ctx, left, top, col_start - 1, bottom)
            and not childHasPanelBody(ctx, col_stop + 1, top, right, bottom)
            and (straightChildIsText(ctx, left, top, col_start - 1, bottom,
                    sumIn(ctx.cols, left, col_start - 1), region_area)
                or straightChildIsText(ctx, col_stop + 1, top, right, bottom,
                    sumIn(ctx.cols, col_stop + 1, right), region_area)) then
            col_ok = false
        end
        if row_ok and (not col_ok or row_length >= col_length) then
            cut(map, left, top, right, row_start - 1,
                { l = el, r = er, t = et, bo = { a = row_start - 1, b = 0 } },
                depth + 1, ctx, out)
            cut(map, left, row_stop + 1, right, bottom,
                { l = el, r = er, t = { a = row_stop + 1, b = 0 }, bo = ebo },
                depth + 1, ctx, out)
            return
        elseif col_ok then
            cut(map, left, top, col_start - 1, bottom,
                { l = el, r = { a = col_start - 1, b = 0 }, t = et, bo = ebo },
                depth + 1, ctx, out)
            cut(map, col_stop + 1, top, right, bottom,
                { l = { a = col_stop + 1, b = 0 }, r = er, t = et, bo = ebo },
                depth + 1, ctx, out)
            return
        end

        -- A vetoed straight band still leaves the slant to be tried.
        if not row_ok and not col_ok and not ctx.thick_found
            and depth <= PANEL_SHEAR_MAX_DEPTH
            and (minInRange(ctx.cols, left, right) <= height * PANEL_SHEAR_TRIGGER
                or minInRange(ctx.rows, top, bottom) <= width * PANEL_SHEAR_TRIGGER) then
            local axis, split = findShearedSplit(map, left, top, right, bottom, ctx,
                edges)
            if axis then
                local slope = ctx.slope_hint
                local child_ink
                if axis == "rows" then
                    projectRowsSheared(map, left, top, right, bottom, slope,
                        ctx.rows, ctx.shear_step, edges)
                    local span = (right - left + 1) / ctx.shear_step
                    child_ink = math.min(
                        meanIn(ctx.rows, top, split - 1, span),
                        meanIn(ctx.rows, split + 1, bottom, span))
                else
                    projectColumnsSheared(map, left, top, right, bottom, slope,
                        ctx.cols, ctx.shear_step, edges)
                    local span = (bottom - top + 1) / ctx.shear_step
                    child_ink = math.min(
                        meanIn(ctx.cols, left, split - 1, span),
                        meanIn(ctx.cols, split + 1, right, span))
                end
                if child_ink < PANEL_SHEAR_CHILD_INK
                    or shearGapWide(map, axis, split, slope,
                        left, top, right, bottom) then
                    axis = nil
                end
            end
            if axis then
                local region_area = width * height
                local veto_text
                if axis == "cols" then
                    veto_text = rectChildIsText(map, ctx, left, top, split, bottom, region_area)
                        or rectChildIsText(map, ctx, split + 1, top, right, bottom, region_area)
                else
                    veto_text = rectChildIsText(map, ctx, left, top, right, split, region_area)
                        or rectChildIsText(map, ctx, left, split + 1, right, bottom, region_area)
                end
                if veto_text then
                    axis = nil
                end
            end
            if axis then
                local slope = ctx.slope_hint
                local bx0, bx1, by0, by1, mid, line
                if axis == "cols" then
                    mid = math.floor((top + bottom) / 2)
                    local a = split + slope * (top - mid)
                    local b = split + slope * (bottom - mid)
                    bx0, bx1 = math.floor(math.min(a, b)), math.ceil(math.max(a, b))
                    by0, by1 = top, bottom
                    line = { a = split - slope * mid, b = slope }
                else
                    mid = math.floor((left + right) / 2)
                    local a = split + slope * (left - mid)
                    local b = split + slope * (right - mid)
                    by0, by1 = math.floor(math.min(a, b)), math.ceil(math.max(a, b))
                    bx0, bx1 = left, right
                    line = { a = split - slope * mid, b = slope }
                end
                if not blocked(ctx, bx0, bx1, by0, by1, axis) then
                    if axis == "cols" then
                        cut(map, left, top, split, bottom,
                            { l = el, r = line, t = et, bo = ebo }, depth + 1, ctx, out)
                        cut(map, split + 1, top, right, bottom,
                            { l = line, r = er, t = et, bo = ebo }, depth + 1, ctx, out)
                    else
                        cut(map, left, top, right, split,
                            { l = el, r = er, t = et, bo = line }, depth + 1, ctx, out)
                        cut(map, left, split + 1, right, bottom,
                            { l = el, r = er, t = line, bo = ebo }, depth + 1, ctx, out)
                    end
                    return
                end
            end
        end

        if not row_ok and not col_ok and not ctx.disable_lines then
            -- The failed sheared search overwrote the shared projections.
            project(map, left, top, right, bottom, ctx.rows, ctx.cols, edges)
            local whole_region = { left = left, top = top, right = right, bottom = bottom }
            local thick_row
            for _, band in ipairs(thickRuns(ctx.rows, top, bottom, width)) do
                if not blocked(ctx, left, right, band.from, band.to, "rows", nil,
                        whole_region)
                    and not insideFrame(ctx, left, right, band.from, band.to, "rows")
                    and not edgeStrip(map, "rows", band.from, band.to,
                        left, top, right, bottom)
                    and splittable(ctx, left, top, right, band.from - 1,
                        left, band.to + 1, right, bottom)
                    and math.min(
                        meanIn(ctx.rows, top, band.from - 1, width),
                        meanIn(ctx.rows, band.to + 1, bottom, width))
                        >= PANEL_LINE_CHILD_INK
                    and (not thick_row or band.support > thick_row.support) then
                    thick_row = band
                end
            end
            local thick_col
            for _, band in ipairs(thickRuns(ctx.cols, left, right, height)) do
                if not blocked(ctx, band.from, band.to, top, bottom, "cols", nil,
                        whole_region)
                    and not insideFrame(ctx, band.from, band.to, top, bottom, "cols")
                    and not edgeStrip(map, "cols", band.from, band.to,
                        left, top, right, bottom)
                    and splittable(ctx, left, top, band.from - 1, bottom,
                        band.to + 1, top, right, bottom)
                    and math.min(
                        meanIn(ctx.cols, left, band.from - 1, height),
                        meanIn(ctx.cols, band.to + 1, right, height))
                        >= PANEL_LINE_CHILD_INK
                    and (not thick_col or band.support > thick_col.support) then
                    thick_col = band
                end
            end
            if thick_row or thick_col then
                local prev_thick_found = ctx.thick_found
                ctx.thick_found = true
                if thick_row and (not thick_col or thick_row.support >= thick_col.support) then
                    cut(map, left, top, right, thick_row.from - 1,
                        { l = el, r = er, t = et, bo = { a = thick_row.from - 1, b = 0 } },
                        depth + 1, ctx, out)
                    cut(map, left, thick_row.to + 1, right, bottom,
                        { l = el, r = er, t = { a = thick_row.to + 1, b = 0 }, bo = ebo },
                        depth + 1, ctx, out)
                    ctx.thick_found = prev_thick_found
                    return
                end
                cut(map, left, top, thick_col.from - 1, bottom,
                    { l = el, r = { a = thick_col.from - 1, b = 0 }, t = et, bo = ebo },
                    depth + 1, ctx, out)
                cut(map, thick_col.to + 1, top, right, bottom,
                    { l = { a = thick_col.to + 1, b = 0 }, r = er, t = et, bo = ebo },
                    depth + 1, ctx, out)
                ctx.thick_found = prev_thick_found
                return
            end
            local region_area = width * height
            local outer_body = lineInOuterBody(ctx, left, top, right, bottom)
            local covered_region = bodyCoversRegion(ctx, left, top, right, bottom)
            local line_row
            for _, band in ipairs(hatchKeep(lineBands(ctx.rows, top, bottom,
                    width, PANEL_LINE_SUPPORT, true))) do
                if band.thick <= PANEL_LINE_THIN_MAX
                    and (not outer_body
                        or lineBandDark(map, "rows", band.from, band.to,
                            left, right))
                    and (lineThroughBodyOk(ctx.rows, band.from, band.to,
                            left, top, right, bottom, "rows", covered_region)
                        or (not blocked(ctx, left, right, band.from, band.to,
                                "rows", PANEL_LINE_VETO_SIDES)
                            and not insideFrame(ctx, left, right, band.from,
                                band.to, "rows")))
                    and not edgeStrip(map, "rows", band.from, band.to,
                        left, top, right, bottom)
                    and splittable(ctx, left, top, right, band.from - 1,
                        left, band.to + 1, right, bottom)
                    and math.min(
                        meanIn(ctx.rows, top, band.from - 1, width),
                        meanIn(ctx.rows, band.to + 1, bottom, width))
                        >= PANEL_LINE_CHILD_INK
                    and backgroundBandOk(map, "h",
                        math.floor((band.from + band.to) / 2),
                        left, right, band.thick) >= PANEL_LINE_LIGHT
                    and not lineChildIsText(ctx, left, top, right, band.from - 1,
                        sumIn(ctx.rows, top, band.from - 1), region_area)
                    and not lineChildIsText(ctx, left, band.to + 1, right, bottom,
                        sumIn(ctx.rows, band.to + 1, bottom), region_area)
                    and (not line_row or band.support > line_row.support) then
                    line_row = band
                end
            end
            local line_col
            for _, band in ipairs(hatchKeep(lineBands(ctx.cols, left, right,
                    height, PANEL_LINE_SUPPORT, true))) do
                if band.thick <= PANEL_LINE_THIN_MAX
                    and (not outer_body
                        or lineBandDark(map, "cols", band.from, band.to,
                            top, bottom))
                    and (lineThroughBodyOk(ctx.cols, band.from, band.to,
                            left, top, right, bottom, "cols", covered_region)
                        or (not blocked(ctx, band.from, band.to, top, bottom,
                                "cols", PANEL_LINE_VETO_SIDES)
                            and not insideFrame(ctx, band.from, band.to, top,
                                bottom, "cols")))
                    and not edgeStrip(map, "cols", band.from, band.to,
                        left, top, right, bottom)
                    and splittable(ctx, left, top, band.from - 1, bottom,
                        band.to + 1, top, right, bottom)
                    and math.min(
                        meanIn(ctx.cols, left, band.from - 1, height),
                        meanIn(ctx.cols, band.to + 1, right, height))
                        >= PANEL_LINE_CHILD_INK
                    and backgroundBandOk(map, "v",
                        math.floor((band.from + band.to) / 2),
                        top, bottom, band.thick) >= PANEL_LINE_LIGHT
                    and not lineChildIsText(ctx, left, top, band.from - 1, bottom,
                        sumIn(ctx.cols, left, band.from - 1), region_area)
                    and not lineChildIsText(ctx, band.to + 1, top, right, bottom,
                        sumIn(ctx.cols, band.to + 1, right), region_area)
                    and (not line_col or band.support > line_col.support) then
                    line_col = band
                end
            end
            if not ctx.thick_found and line_row
                and (not line_col or line_row.support >= line_col.support) then
                cut(map, left, top, right, line_row.from - 1,
                    { l = el, r = er, t = et, bo = { a = line_row.from - 1, b = 0 } },
                    depth + 1, ctx, out)
                cut(map, left, line_row.to + 1, right, bottom,
                    { l = el, r = er, t = { a = line_row.to + 1, b = 0 }, bo = ebo },
                    depth + 1, ctx, out)
                return
            elseif not ctx.thick_found and line_col then
                cut(map, left, top, line_col.from - 1, bottom,
                    { l = el, r = { a = line_col.from - 1, b = 0 }, t = et, bo = ebo },
                    depth + 1, ctx, out)
                cut(map, line_col.to + 1, top, right, bottom,
                    { l = { a = line_col.to + 1, b = 0 }, r = er, t = et, bo = ebo },
                    depth + 1, ctx, out)
                return
            end
            if not ctx.thick_found and depth <= PANEL_OCCLUDED_MAX_DEPTH then
                local axis, from, to = findOccludedGutter(map, left, top,
                    right, bottom, ctx)
                if axis == "rows" then
                    cut(map, left, top, right, from - 1,
                        { l = el, r = er, t = et, bo = { a = from - 1, b = 0 } },
                        depth + 1, ctx, out)
                    cut(map, left, to + 1, right, bottom,
                        { l = el, r = er, t = { a = to + 1, b = 0 }, bo = ebo },
                        depth + 1, ctx, out)
                    return
                elseif axis == "cols" then
                    cut(map, left, top, from - 1, bottom,
                        { l = el, r = { a = from - 1, b = 0 }, t = et, bo = ebo },
                        depth + 1, ctx, out)
                    cut(map, to + 1, top, right, bottom,
                        { l = { a = to + 1, b = 0 }, r = er, t = et, bo = ebo },
                        depth + 1, ctx, out)
                    return
                end
            end
        end
    end

    if el.b ~= 0 or er.b ~= 0 or et.b ~= 0 or ebo.b ~= 0 then
        local tight = tightBounds(map, left, top, right, bottom, el, er, et, ebo)
        if tight then
            local nl, nt, nr, nb, tink = tight[1], tight[2], tight[3], tight[4], tight[5]
            if nl ~= left then
                left, el = nl, { a = nl, b = 0 }
            end
            if nr ~= right then
                right, er = nr, { a = nr, b = 0 }
            end
            if nt ~= top then
                top, et = nt, { a = nt, b = 0 }
            end
            if nb ~= bottom then
                bottom, ebo = nb, { a = nb, b = 0 }
            end
            region_ink = tink
        end
    end

    emitLeaf(left, top, right, bottom, region_ink, ctx, out,
        { l = el, r = er, t = et, bo = ebo })
end

local function frameCells(map, x0, y0, x1, y1)
    if x0 < 0 or y0 < 0 or x1 > map.w - 1 or y1 > map.h - 1 then
        return 0
    end
    local data, width = map.data, map.w
    for y = y0, y1 do
        local base = y * width
        for x = x0, x1 do
            if data[base + x] == 1 then
                return 0
            end
        end
    end
    return PANEL_DARK_FRAME_CELLS
end

-- Longest contiguous ink run across or down the map reaches a panel border.
local function hasLongInkLine(map)
    local data, w, h = map.data, map.w, map.h
    local row_need = math.floor(w * PANEL_TEXT_BORDER_FRAC)
    local col_need = math.floor(h * PANEL_TEXT_BORDER_FRAC)
    for y = 0, h - 1 do
        local base = y * w
        local run = 0
        for x = 0, w - 1 do
            if data[base + x] == 1 then
                run = run + 1
                if run >= row_need then
                    return true
                end
            else
                run = 0
            end
        end
    end
    for x = 0, w - 1 do
        local run = 0
        for y = 0, h - 1 do
            if data[y * w + x] == 1 then
                run = run + 1
                if run >= col_need then
                    return true
                end
            else
                run = 0
            end
        end
    end
    return false
end

local function segment(map)
    stripEdgeBars(map)
    local min_dimension = math.min(map.w, map.h)
    local bodies, small_ink, small_mask = collectBodies(map)
    local text_page = map.ink > 0
        and small_ink >= map.ink * PANEL_TEXT_INK_FRAC
        and (small_ink >= map.ink * PANEL_TEXT_BORDER_SMALL_FRAC
            or not hasLongInkLine(map))
    local sparse_page = map.ink > 0
        and map.ink < map.w * map.h * PANEL_SPARSE_INK_FRAC
        and not hasLongInkLine(map)
    local dark_bg = (map.bg or 255) < PANEL_DARK_BG_LUMA
    local dark_splash = false
    if (map.bg or 255) < PANEL_BG_MID_LO then
        for _, b in ipairs(bodies) do
            if b.frame_sides < PANEL_DARK_SPLASH_SIDES
                and b.w >= map.w * PANEL_DARK_SPLASH_COVER
                and b.h >= map.h * PANEL_DARK_SPLASH_COVER then
                dark_splash = true
                break
            end
        end
    end
    local ctx = {
        rows = ffi.new("int32_t[?]", map.h),
        cols = ffi.new("int32_t[?]", map.w),
        ink_ratio = dark_bg and PANEL_DARK_GUTTER_INK_RATIO or PANEL_GUTTER_INK_RATIO,
        dark_bg = dark_bg,
        min_gutter = math.max(1, math.floor(min_dimension * PANEL_GUTTER_RATIO)),
        min_side = math.max(4, math.floor(min_dimension * PANEL_MIN_SIDE_FRAC)),
        min_area = math.floor(map.w * map.h * PANEL_MIN_AREA_FRAC),
        -- A zero ink total disables the sliver floor instead of rejecting every leaf.
        sliver_ink = math.floor((map.ink or 0) * PANEL_SLIVER_INK_FRAC),
        shear_step = PANEL_SHEAR_STEP,
        slope_hint = nil,
        thick_found = false,
        bodies = bodies,
        small_mask = small_mask,
        map_w = map.w,
        map_area = map.w * map.h,
    }

    local cells = {}
    ctx.disable_lines = pageHasHatching(map)
    if text_page or sparse_page or dark_splash then
        emitLeaf(0, 0, map.w - 1, map.h - 1, map.ink, ctx, cells,
            { l = { a = 0, b = 0 }, r = { a = map.w - 1, b = 0 },
              t = { a = 0, b = 0 }, bo = { a = map.h - 1, b = 0 } })
    else
        cut(map, 0, 0, map.w - 1, map.h - 1,
            { l = { a = 0, b = 0 }, r = { a = map.w - 1, b = 0 },
              t = { a = 0, b = 0 }, bo = { a = map.h - 1, b = 0 } },
            0, ctx, cells)
    end

    local kept = {}
    for i, cell in ipairs(cells) do
        local contained = false
        for j, other in ipairs(cells) do
            if j ~= i
                and other.w * other.h > cell.w * cell.h -- strict: a tie keeps both
                and cell.x >= other.x and cell.y >= other.y
                and cell.x + cell.w <= other.x + other.w
                and cell.y + cell.h <= other.y + other.h
            then
                contained = true
                break
            end
        end
        if not contained then
            kept[#kept + 1] = cell
        end
    end
    cells = kept

    -- Deliberately floats: `panelTileKey` is where they become integers.
    local panels = {}
    local dark = (map.bg or 255) < PANEL_DARK_BG_LUMA
    for _, cell in ipairs(cells) do
        local e = cell.edges
        local x0n, x1n = cell.x * map.scale_x, (cell.x + cell.w - 1) * map.scale_x
        local y0n, y1n = cell.y * map.scale_y, (cell.y + cell.h - 1) * map.scale_y
        local fl, fr, ft, fb = 0, 0, 0, 0
        if dark then
            local n, w, h = PANEL_DARK_FRAME_CELLS, cell.w, cell.h
            fl = frameCells(map, cell.x - n, cell.y, cell.x - 1, cell.y + h - 1)
            fr = frameCells(map, cell.x + w, cell.y, cell.x + w + n - 1, cell.y + h - 1)
            ft = frameCells(map, cell.x, cell.y - n, cell.x + w - 1, cell.y - 1)
            fb = frameCells(map, cell.x, cell.y + h, cell.x + w - 1, cell.y + h + n - 1)
        end
        -- Converting a line converts its coefficients, not two points.
        local l = { a = (e.l.a - fl) * map.scale_x,
                    b = e.l.b * map.scale_x / map.scale_y }
        local r = { a = (e.r.a + 1 + fr) * map.scale_x,
                    b = e.r.b * map.scale_x / map.scale_y }
        local t = { a = (e.t.a - ft) * map.scale_y,
                    b = e.t.b * map.scale_y / map.scale_x }
        local bo = { a = (e.bo.a + 1 + fb) * map.scale_y,
                     b = e.bo.b * map.scale_y / map.scale_x }

        local left = math.max(0, math.min(l.a + l.b * y0n, l.a + l.b * y1n))
        local right = math.min(map.native_w, math.max(r.a + r.b * y0n, r.a + r.b * y1n))
        local top = math.max(0, math.min(t.a + t.b * x0n, t.a + t.b * x1n))
        local bottom = math.min(map.native_h, math.max(bo.a + bo.b * x0n, bo.a + bo.b * x1n))
        if right - left >= 1 and bottom - top >= 1 then
            table.insert(panels, {
                x = left,
                y = top,
                w = right - left,
                h = bottom - top,
                planes = {
                    { A = -1, B = l.b, C = l.a },
                    { A = 1, B = -r.b, C = -r.a },
                    { A = t.b, B = -1, C = t.a },
                    { A = -bo.b, B = 1, C = -bo.a },
                },
            })
        end
    end

    return panels
end

local function accept(panels, map)
    local count = #panels
    if count == 0 then
        return false, "no panels"
    end

    local page_area = map.native_w * map.native_h
    local total_area, largest_area = 0, 0
    local min_x, min_y = math.huge, math.huge
    local max_x, max_y = 0, 0
    for _, panel in ipairs(panels) do
        local area = panel.w * panel.h
        total_area = total_area + area
        if area > largest_area then
            largest_area = area
        end
        min_x = math.min(min_x, panel.x)
        min_y = math.min(min_y, panel.y)
        max_x = math.max(max_x, panel.x + panel.w)
        max_y = math.max(max_y, panel.y + panel.h)
    end

    if count == 1 then
        if largest_area >= page_area * PANEL_SINGLE_PANEL_RATIO then
            return true
        end
        return false, "single partial panel"
    end

    local covered_area = (max_x - min_x) * (max_y - min_y)
    if covered_area < page_area * PANEL_PAGE_COVERAGE_MIN then
        return false, "panels cover too little of the page"
    end
    if total_area < covered_area * PANEL_COVERAGE_MIN then
        return false, string.format("only %d%% of the covered area kept",
            math.floor(total_area * 100 / covered_area))
    end

    return true
end

local function sortReadingOrder(panels, manga)
    local function order(items)
        if #items <= 1 then
            return items
        end
        local min_x, min_y = math.huge, math.huge
        local max_x, max_y = -math.huge, -math.huge
        for _, p in ipairs(items) do
            min_x = math.min(min_x, p.x)
            min_y = math.min(min_y, p.y)
            max_x = math.max(max_x, p.x + p.w)
            max_y = math.max(max_y, p.y + p.h)
        end
        local width = max_x - min_x
        local height = max_y - min_y

        local function findSplit(axis, frac)
            local span = axis == "x" and width or height
            if span <= 0 then
                return nil
            end
            local sorted = {}
            for i, p in ipairs(items) do
                sorted[i] = p
            end
            if axis == "x" then
                table.sort(sorted, function(a, b)
                    local ca = a.x + a.w / 2
                    local cb = b.x + b.w / 2
                    if ca ~= cb then
                        return ca < cb
                    end
                    return a.y < b.y
                end)
            else
                table.sort(sorted, function(a, b)
                    local ca = a.y + a.h / 2
                    local cb = b.y + b.h / 2
                    if ca ~= cb then
                        return ca < cb
                    end
                    return a.x < b.x
                end)
            end
            local suffix = {}
            local edge = math.huge
            for i = #sorted, 1, -1 do
                local p = sorted[i]
                local v = axis == "x" and p.x or p.y
                if v < edge then
                    edge = v
                end
                suffix[i] = edge
            end
            local reach = -math.huge
            local best_gap, best_at
            for i = 1, #sorted - 1 do
                local p = sorted[i]
                local v = axis == "x" and p.x + p.w or p.y + p.h
                if v > reach then
                    reach = v
                end
                local gap = suffix[i + 1] - reach
                if gap >= -span * frac and (not best_gap or gap > best_gap) then
                    best_gap, best_at = gap, i
                end
            end
            if not best_at then
                return nil
            end
            local first, second = {}, {}
            for i = 1, best_at do
                first[#first + 1] = sorted[i]
            end
            for i = best_at + 1, #sorted do
                second[#second + 1] = sorted[i]
            end
            return first, second
        end

        local axis, a, b
        local y1, y2 = findSplit("y", PANEL_ORDER_CLEAN_FRAC)
        if y1 then
            axis, a, b = "y", y1, y2
        else
            local x1, x2 = findSplit("x", PANEL_ORDER_CLEAN_FRAC)
            if x1 then
                axis, a, b = "x", x1, x2
            else
                x1, x2 = findSplit("x", PANEL_ORDER_TOL_FRAC)
                if x1 then
                    axis, a, b = "x", x1, x2
                else
                    y1, y2 = findSplit("y", PANEL_ORDER_TOL_FRAC)
                    if y1 then
                        axis, a, b = "y", y1, y2
                    end
                end
            end
        end
        if axis then
            local first, second = a, b
            if axis == "x" and manga then
                first, second = b, a
            end
            local out = order(first)
            for _, p in ipairs(order(second)) do
                out[#out + 1] = p
            end
            return out
        end
        local sorted = {}
        for i, p in ipairs(items) do
            sorted[i] = p
        end
        table.sort(sorted, function(a, b)
            if a.y ~= b.y then
                return a.y < b.y
            end
            if manga then
                return a.x > b.x
            end
            return a.x < b.x
        end)
        return sorted
    end

    local ordered = order(panels)
    for i, panel in ipairs(ordered) do
        panels[i] = panel
    end
    return panels
end

-- native_bb belongs to the document's native LRU and is not freed here.
function Panel.detect(native_bb, manga)
    if not native_bb then
        return nil, false, "no page buffer"
    end
    -- Sizes from the buffer itself; a raster copy would cost the whole page.
    if not (native_bb.getWidth and native_bb.getHeight) then
        return nil, false, "unreadable page buffer"
    end
    local native_w, native_h = native_bb:getWidth(), native_bb:getHeight()

    local scan = native_bb
    local sw, sh = native_w, native_h
    local scale = math.min(1,
        PANEL_SCAN_WIDTH / native_w,
        math.sqrt(PANEL_SCAN_MAX_CELLS / (native_w * native_h)))
    if scale < 1 then
        sw = math.max(2, math.floor(native_w * scale + 0.5))
        sh = math.max(2, math.floor(native_h * scale + 0.5))
        local ok_scale, scaled = pcall(RenderImage.scaleBlitBuffer,
            RenderImage, native_bb, sw, sh, false)
        if ok_scale and scaled then
            scan = scaled
        else
            sw, sh = native_w, native_h -- best effort: scan the page as it is
        end
    end

    local ok_raster, scan_raster = pcall(Image.rasterFor, scan)
    if scan ~= native_bb then
        -- The scan copy is C-side owned, so free it whatever the raster accessor did.
        scan:free()
    end
    if not ok_raster or not scan_raster then
        return nil, false, "unreadable page scan"
    end

    local bg = backgroundFor(scan_raster)
    local map = buildInkMap(scan_raster, bg, native_w, native_h)
    local panels = segment(map)
    local accepted, reason = accept(panels, map)
    if not accepted then
        -- The four edges are named rather than left nil, so consumers read one shape.
        return { { x = 0, y = 0, w = native_w, h = native_h,
                   planes = { { A = -1, B = 0, C = 0 },
                              { A = 1, B = 0, C = -native_w },
                              { A = 0, B = -1, C = 0 },
                              { A = 0, B = 1, C = -native_h } } } }, false, reason
    end
    return sortReadingOrder(panels, manga and true or false), true
end

function Panel.indexAt(panels, x, y)
    if not (panels and #panels > 0) then
        return nil
    end
    if not (x and y) then
        return nil
    end
    local inside, inside_area
    local nearest, nearest_d
    for i, p in ipairs(panels) do
        local hit = false
        if p.planes then
            hit = true
            for _, plane in ipairs(p.planes) do
                if plane.A * x + plane.B * y + plane.C > 0 then
                    hit = false
                    break
                end
            end
        else
            hit = x >= p.x and x <= p.x + p.w and y >= p.y and y <= p.y + p.h
        end
        if hit then
            local area = p.w * p.h
            if not inside_area or area < inside_area then
                inside, inside_area = i, area
            end
        end
        local dx = x - (p.x + p.w / 2)
        local dy = y - (p.y + p.h / 2)
        local d = dx * dx + dy * dy
        if not nearest_d or d < nearest_d then
            nearest, nearest_d = i, d
        end
    end
    return inside or nearest
end

return Panel
