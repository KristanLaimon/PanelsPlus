--[[
The highlighter's preview underline (#95), as thin strips: where each one is on
the screen, and which parts of the screen change when the preview moves on.
Refreshing only those parts keeps the e-ink update small: refreshing the box
around every underlined line made the panel redraw whole lines of text each
time the preview grew, which flashes on a Kindle (it is merged with the
highlighter's own "ui" refresh). Plain Lua, so the headless tests drive it.
]]

local Underline = {}

-- The strips the preview draws under `boxes` (screen { x, y, w, h }, one per
-- line part), `t` px thick, kept inside the area (ax0, ay0)-(ax1, ay1):
-- a list of { x0, y0, x1, y1 }.
function Underline.strips(boxes, t, ax0, ay0, ax1, ay1)
    local out = {}
    for _i, r in ipairs(boxes or {}) do
        local y = math.floor(r.y + r.h - t + 0.5)
        local x0, x1 = math.max(ax0, math.floor(r.x)), math.min(ax1, math.floor(r.x) + math.ceil(r.w))
        if r.w > 2 and x1 - x0 > 0 and y >= ay0 and y + t <= ay1 then
            out[#out + 1] = { x0 = x0, y0 = y, x1 = x1, y1 = y + t }
        end
    end
    return out
end

-- The strips grouped by their row (y0, y1), each row's x spans merged and sorted.
local function rows(strips)
    local by, keys = {}, {}
    for _i, s in ipairs(strips or {}) do
        local k = s.y0 .. ":" .. s.y1
        local row = by[k]
        if not row then
            row = { y0 = s.y0, y1 = s.y1, spans = {} }
            by[k] = row
            keys[#keys + 1] = k
        end
        row.spans[#row.spans + 1] = { s.x0, s.x1 }
    end
    for _i, k in ipairs(keys) do
        local spans = by[k].spans
        table.sort(spans, function(a, b) return a[1] < b[1] end)
        local merged = {}
        for _j, sp in ipairs(spans) do
            local last = merged[#merged]
            if last and sp[1] <= last[2] then
                if sp[2] > last[2] then last[2] = sp[2] end
            else
                merged[#merged + 1] = { sp[1], sp[2] }
            end
        end
        by[k].spans = merged
    end
    return by
end

-- Is x in one of the sorted, merged spans?
local function covered(spans, x)
    for _i, sp in ipairs(spans) do
        if x >= sp[1] and x < sp[2] then return true end
    end
    return false
end

-- The parts of the screen that change when the preview goes from strips `old`
-- to strips `new`: a list of { x0, y0, x1, y1 }, one per changed run of a row
-- (a line that grew: just the new end; a line added or gone: its strip).
-- Empty when nothing changed.
function Underline.changed(old, new)
    local a, b = rows(old), rows(new)
    local out = {}
    local function diff(row, other)
        -- every x where exactly one of the two has ink, as runs
        local cuts = {}
        for _i, sp in ipairs(row.spans) do cuts[#cuts + 1] = sp[1]; cuts[#cuts + 1] = sp[2] end
        for _i, sp in ipairs(other and other.spans or {}) do cuts[#cuts + 1] = sp[1]; cuts[#cuts + 1] = sp[2] end
        table.sort(cuts)
        local run0
        for i = 1, #cuts - 1 do
            local x0, x1 = cuts[i], cuts[i + 1]
            if x1 > x0 then
                local here = covered(row.spans, x0)
                local there = other and covered(other.spans, x0) or false
                if here ~= there then
                    if run0 and run0.x1 == x0 then run0.x1 = x1
                    else
                        run0 = { x0 = x0, y0 = row.y0, x1 = x1, y1 = row.y1 }
                        out[#out + 1] = run0
                    end
                end
            end
        end
    end
    for k, row in pairs(a) do diff(row, b[k]) end
    for k, row in pairs(b) do if not a[k] then diff(row, nil) end end
    table.sort(out, function(p, q) return p.y0 < q.y0 or (p.y0 == q.y0 and p.x0 < q.x0) end)
    return out
end

return Underline
