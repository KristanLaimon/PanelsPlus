--[[
Paint a page's ink over the book, in the order it was drawn: strokes, shapes and
fills through the shared span writer, see-through pens through their blend
(a highlighter multiplies, so the book's text stays black under it), text boxes
and pictures through the canvas's own painters. The canvas module is loaded
only for a page that has text or pictures on it.
]]

local Paint = require("ink/paint")
local Symmetry = require("ink/symmetry")
local Wash = require("ink/wash")
local Export = require("ink/export")

local PaintInk = {}

-- A stand-in for the canvas, enough for its text and picture painters.
local function painter(book, W, H)
    if book._painter and book._painter.view.canvas_w == W and book._painter.view.canvas_h == H then
        return book._painter
    end
    local InkAwayView = require("ink/view")
    local p = setmetatable({ view = { canvas_w = W, canvas_h = H, zoom = 1, pan_x = 0, pan_y = 0 } },
        { __index = InkAwayView })
    book._painter = p
    return p
end

-- In KOReader's night mode on a colour screen the page is inverted with the
-- book, so the ink is drawn with its colours turned to show in their own hue
-- (#89), as the annotation mode draws it (see Paint.nightInk). Greys invert as
-- the text does.
local function turner()
    local Theme = require("ink/ui/theme")
    local Screen = require("device").screen
    local colour = Screen and Screen.isColorEnabled and Screen:isColorEnabled()
    if not (colour and Theme.nightPreview()) then return nil end
    return Paint.nightInk
end

function PaintInk.ops(bb, ops, _x, _y, book)
    local W, H = bb:getWidth(), bb:getHeight()
    local refx, refy = Symmetry.canvasRefs(W, H)
    local turn = turner()
    for _i, op in ipairs(ops) do
        local k = op.kind
        if k == "text" then
            painter(book, W, H):stampTextInto(bb, op)
        elseif k == "image" then
            painter(book, W, H):blitImageInto(bb, op)
        elseif k == "link" or k == "erase" or k == "smudge" then   -- luacheck: ignore 542
            -- nothing to paint over a book (see ink/reader/inkview.lua)
        else
            local wash, st = Wash.isWash(op)
            if wash then
                local m = Wash.cachedMask(op, st, W, H)
                local shown = (turn and op.color) and setmetatable({ color = turn(op.color) }, { __index = op }) or op
                if m then Wash.blendBB(bb, m, shown, st) end
            else
                local color, fill = op.color, op.fill_color
                if turn then color, fill = color and turn(color), fill and turn(fill) end
                local put = Paint.spanWriter(bb, W, H, Paint.displayColor(color, op.alpha or 255), nil)
                local fill_put
                if k == "shape" and op.fill_color and not op.fill then
                    fill_put = Symmetry.wrap(Paint.spanWriter(bb, W, H,
                        Paint.displayColor(fill, op.fill_alpha or 255), nil), op.sym, refx, refy)
                end
                Export.paintGeom(op, Symmetry.wrap(put, op.sym, refx, refy), fill_put)
            end
        end
    end
end

return PaintInk
