local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local editor = require("src._widgeteditor")

describe("Widget editor", function()
    it("keeps a square inside the viewport when any edge is dragged", function()
        local rect = { x = 100, y = 100, w = 80, h = 80 }
        local options = { square = true, edge_margin = 10, min_width = 40, min_height = 40 }
        for _, gesture in ipairs({
            { start_pos = { x = 100, y = 140 }, pos = { x = -100, y = 140 } },
            { start_pos = { x = 180, y = 140 }, pos = { x = 500, y = 140 } },
            { start_pos = { x = 140, y = 100 }, pos = { x = 140, y = -100 } },
            { start_pos = { x = 140, y = 180 }, pos = { x = 140, y = 500 } },
        }) do
            local state = { resize = true, viewport_w = 300, viewport_h = 300 }
            editor.drag(state, rect, gesture, gesture.pos, options)
            assert.equals(state.width, state.height)
            assert.is_true(state.width >= 40 and state.width <= 280)
            assert.is_true(state.x >= 0 and state.x <= 1)
            assert.is_true(state.y >= 0 and state.y <= 1)
        end
    end)
end)
