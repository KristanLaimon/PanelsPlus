-- Magnifier 0.3.0 does not expose an image-viewer integration API. Keep its
-- engine-specific calls here so a changed or missing engine falls back cleanly.
local Adapter = {}

-- Magnifier 0.3.0 wraps ReaderHighlight.onHold and can consume the event
-- before KOReader reaches Panels+'s panel-zoom hook. A reader touch zone
-- takes precedence only for the conflicting case; returning false leaves the
-- original highlight/Magnifier chain in charge.
function Adapter.registerReaderHoldPriority(controller)
    local ui = controller.ui
    if not (ui and ui.paging and ui.registerTouchZones) then
        return
    end
    local manager = require("ui/uimanager")
    local zones = {
        {
            id = "panels_plus_magnifier_hold",
            ges = "hold",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            overrides = { "readerhighlight_hold" },
            handler = function(ges)
                local magnifier = ui.magnifier
                local highlight = ui.highlight
                if
                    not (
                        type(magnifier) == "table"
                        and magnifier.enabled == true
                        and type(magnifier.wrapHighlight) == "function"
                        and highlight
                        and ges
                        and ges.pos
                    )
                then
                    return false
                end
                if not controller:isEnabled() or not controller:opensOnHold() then
                    return false
                end
                if manager:getTopmostVisibleWidget() ~= ui then
                    return false
                end
                return controller:showPanelSequence(highlight, ges) or false
            end,
        },
    }
    controller._panels_plus_zones = zones
    ui:registerTouchZones(zones)
end

function Adapter.provider(ui, preference)
    if preference == "panels_plus" then
        return nil
    end
    local plugin = ui and ui.magnifier
    local meguru = ui and ui.meguru
    if type(meguru) ~= "table" or meguru.enabled == false or type(plugin) ~= "table" or plugin.enabled == false then
        return nil
    end
    local ok, engine = pcall(require, "magnifier_engine")
    if
        not ok
        or type(engine) ~= "table"
        or type(engine.paintTile) ~= "function"
        or type(engine.bubbleSpan) ~= "function"
        or type(engine.placeBubble) ~= "function"
    then
        return nil
    end
    return engine, plugin
end

function Adapter.makeBubble(viewer, rect, engine)
    local wg = viewer._image_wg
    local source = wg and wg._bb
    if not (source and wg.dimen) then
        return nil
    end
    local display_source = source
    local display_scale = 1
    local native = viewer.image
    if
        type(native) == "cdata"
        and type(native.getWidth) == "function"
        and native:getWidth() > 0
        and (not wg.rotation_angle or wg.rotation_angle == 0)
    then
        display_scale = display_source:getWidth() / native:getWidth()
        if display_scale > 0 then
            source = native
        else
            display_scale = 1
        end
    end
    local center = { x = rect.x + rect.w / 2, y = rect.y + rect.h / 2 }
    local raw_x = math.floor(rect.x - wg.dimen.x + (wg._offset_x or 0))
    local raw_y = math.floor(rect.y - wg.dimen.y + (wg._offset_y or 0))
    local sx, sy = math.max(0, math.floor(raw_x / display_scale)), math.max(0, math.floor(raw_y / display_scale))
    local sw = math.min(math.floor((raw_x + rect.w) / display_scale), source:getWidth()) - sx
    local sh = math.min(math.floor((raw_y + rect.h) / display_scale), source:getHeight()) - sy
    if sw < 1 or sh < 1 then
        return nil
    end
    local available_w, available_h, border = engine.bubbleSpan(center)
    -- Fit the entire selected rectangle; its dimensions determine the zoom.
    local scale = math.min(available_w / sw, available_h / sh)
    if scale <= 0 then
        return nil
    end
    local out_w, out_h = math.max(1, math.floor(sw * scale)), math.max(1, math.floor(sh * scale))
    local x, y = engine.placeBubble(center, out_w + border * 2, out_h + border * 2)
    local Blitbuffer = require("ffi/blitbuffer")
    local crop = Blitbuffer.new(sw, sh, source:getType())
    local copied = pcall(crop.blitFrom, crop, source, 0, 0, sx, sy, sw, sh)
    if not copied then
        crop:free()
        return nil
    end
    local tile = crop
    if out_w ~= sw or out_h ~= sh then
        local render = require("ui/renderimage")
        local ok, scaled = pcall(render.scaleBlitBuffer, render, crop, out_w, out_h, false)
        if not ok or not scaled then
            crop:free()
            return nil
        end
        if scaled ~= crop then
            crop:free()
        end
        tile = scaled
    end
    return {
        tile = tile,
        engine = engine,
        box = { x = x, y = y, w = out_w + border * 2, h = out_h + border * 2, border = border },
    }
end

return Adapter
