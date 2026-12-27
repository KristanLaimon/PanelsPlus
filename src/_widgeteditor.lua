-- Shared move/resize geometry for controls over a panel viewport.
local WidgetEditor = {}

--- Update the preview without changing persisted settings.
function WidgetEditor.drag(positioning, rect, ges, pos, options)
    if positioning.resize then
        if not positioning.edge then
            local start = ges.start_pos or pos
            local margin = options.edge_margin
            if
                start.y >= rect.y - margin
                and start.y <= rect.y + rect.h + margin
                and math.abs(start.x - rect.x) <= margin
            then
                positioning.edge = "left"
            elseif
                start.y >= rect.y - margin
                and start.y <= rect.y + rect.h + margin
                and math.abs(start.x - rect.x - rect.w) <= margin
            then
                positioning.edge = "right"
            elseif
                start.x >= rect.x - margin
                and start.x <= rect.x + rect.w + margin
                and math.abs(start.y - rect.y) <= margin
            then
                positioning.edge = "top"
            elseif
                start.x >= rect.x - margin
                and start.x <= rect.x + rect.w + margin
                and math.abs(start.y - rect.y - rect.h) <= margin
            then
                positioning.edge = "bottom"
            end
            if positioning.edge then
                positioning.resize_rect = { x = rect.x, y = rect.y, w = rect.w, h = rect.h }
            end
        end
        local initial, edge = positioning.resize_rect, positioning.edge
        if initial then
            local x, y, w, h = initial.x, initial.y, initial.w, initial.h
            if options.square then
                local center_x, center_y = x + w / 2, y + h / 2
                local desired, limit
                if edge == "left" or edge == "right" then
                    local anchor = edge == "left" and x + w or x
                    desired = edge == "left" and anchor - pos.x or pos.x - anchor
                    limit = math.min(
                        edge == "left" and anchor or positioning.viewport_w - anchor,
                        2 * math.min(center_y, positioning.viewport_h - center_y)
                    )
                    local size = math.max(0, math.min(limit, math.max(options.min_width, options.min_height, desired)))
                    x = edge == "left" and anchor - size or anchor
                    y, w, h = center_y - size / 2, size, size
                else
                    local anchor = edge == "top" and y + h or y
                    desired = edge == "top" and anchor - pos.y or pos.y - anchor
                    limit = math.min(
                        edge == "top" and anchor or positioning.viewport_h - anchor,
                        2 * math.min(center_x, positioning.viewport_w - center_x)
                    )
                    local size = math.max(0, math.min(limit, math.max(options.min_width, options.min_height, desired)))
                    y = edge == "top" and anchor - size or anchor
                    x, w, h = center_x - size / 2, size, size
                end
            elseif edge == "left" then
                x = math.max(0, math.min(initial.x + initial.w - options.min_width, pos.x))
                w = initial.x + initial.w - x
            elseif edge == "right" then
                w = math.max(options.min_width, math.min(positioning.viewport_w - x, pos.x - x))
            elseif edge == "top" then
                y = math.max(0, math.min(initial.y + initial.h - options.min_height, pos.y))
                h = initial.y + initial.h - y
            elseif edge == "bottom" then
                h = math.max(options.min_height, math.min(positioning.viewport_h - y, pos.y - y))
            end
            positioning.width, positioning.height = w, h
            positioning.x = x / math.max(1, positioning.viewport_w - w)
            positioning.y = y / math.max(1, positioning.viewport_h - h)
        end
    else
        positioning.x = math.max(0, math.min(1, (pos.x - rect.w / 2) / math.max(1, positioning.viewport_w - rect.w)))
        positioning.y = math.max(0, math.min(1, (pos.y - rect.h / 2) / math.max(1, positioning.viewport_h - rect.h)))
    end
end

return WidgetEditor
