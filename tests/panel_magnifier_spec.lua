local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local PanelViewer = require("src._panelviewer")
local Controller = require("src.viewer_controller")
local Settings = require("src._settings")
local UIManager = require("ui/uimanager")

describe("Panel magnifier", function()
    it("defaults to the slider mode and keeps magnifier input off", function()
        local settings = Settings.withDefaults({})
        assert.equals("slider", settings.panel_zoom_mode)
        assert.is_false(settings.magnifier_enabled)
        local viewer = PanelViewer:new({ panel_refresh_settings = settings })
        assert.is_false(viewer:isMagnifierActive())
    end)

    it("shows the magnifier button in its mode and lets it toggle or open settings", function()
        local settings = Settings.withDefaults({})
        local saves, opens = 0, 0
        local viewer = PanelViewer:new({
            buttons_visible = true,
            panel_refresh_settings = settings,
            getPanelViewportSize = function()
                return 400, 600
            end,
            panel_zoom_save_callback = function()
                saves = saves + 1
            end,
            magnifier_config_callback = function()
                opens = opens + 1
            end,
        })
        local bb = { paintRoundedRect = function() end, paintRect = function() end }
        viewer:paintMagnifierButton(bb)
        assert.is_nil(viewer._magnifier_button_rect)
        settings.panel_zoom_mode, settings.magnifier_enabled = "magnifier", true
        viewer.panel_zoom_settings = { panel_zoom_mode = "magnifier" }
        viewer._image_wg = { dimen = { x = 0, y = 0, w = 400, h = 600 } }
        viewer:paintZoomSlider(bb)
        assert.is_nil(viewer._zoom_slider_rect)
        viewer:paintMagnifierButton(bb)
        local rect = viewer._magnifier_button_rect
        assert.is_not_nil(rect)
        local pos = { x = rect.x + rect.w / 2, y = rect.y + rect.h / 2 }
        assert.is_true(viewer:onGesture({ ges = "tap", pos = pos }))
        assert.is_false(settings.magnifier_enabled)
        assert.equals(1, saves)
        assert.is_true(viewer:onGesture({ ges = "hold", pos = pos }))
        assert.is_true(viewer:onGesture({ ges = "hold_release", pos = pos }))
        assert.equals(1, opens)
        settings.panel_zoom_mode = "slider"
        viewer:paintMagnifierButton(bb)
        assert.is_nil(viewer._magnifier_button_rect)
    end)

    it("keeps the viewer's double-tap preference explicit when switching modes", function()
        local settings = { panel_zoom_mode = "magnifier", magnifier_enabled = true }
        local viewer = PanelViewer:new({ panel_refresh_settings = settings })
        viewer:syncMagnifierMode()
        assert.is_false(viewer.disable_double_tap)
        settings.panel_zoom_mode = "slider"
        viewer:syncMagnifierMode()
        assert.is_true(viewer.disable_double_tap)
    end)

    it("zooms around the selected rectangle and restores on a panel double tap", function()
        local zoom
        local v = PanelViewer:new({
            scale_factor = 2,
            _scale_to_fit = true,
            _center_x_ratio = 0.5,
            _center_y_ratio = 0.5,
            panel_refresh_settings = {
                panel_zoom_mode = "magnifier",
                magnifier_enabled = true,
                magnifier_provider = "panels_plus",
                magnifier_zoom = 3,
            },
            _image_wg = {
                dimen = { x = 10, y = 20 },
                _offset_x = 0,
                _offset_y = 0,
                getSize = function() end,
                getCurrentWidth = function()
                    return 600
                end,
                getCurrentHeight = function()
                    return 800
                end,
            },
            getPanelViewportSize = function()
                return 600, 800
            end,
            onZoomIn = function(_, factor)
                zoom = factor
            end,
            update = function() end,
        })
        assert.is_true(v:zoomMagnifierSelection({ x = 100, y = 200, w = 200, h = 200 }))
        assert.equals(2, zoom)
        assert.equals(190 / 600, v._center_x_ratio)
        assert.equals(280 / 800, v._center_y_ratio)
        assert.is_true(v:onGesture({ ges = "double_tap", pos = { x = 200, y = 300 } }))
        assert.equals(0.5, v._center_x_ratio)
        assert.is_nil(v._gesture_zoom_restore)
    end)

    it("renders and dismisses the native bubble without optional plugins", function()
        local blit, render = require("ffi/blitbuffer"), require("ui/renderimage")
        local old_new, old_scale = blit.new, render.scaleBlitBuffer
        local freed, painted = 0, 0
        local function buffer(w, h)
            return {
                getWidth = function()
                    return w
                end,
                getHeight = function()
                    return h
                end,
                getType = function()
                    return 1
                end,
                blitFrom = function() end,
                free = function()
                    freed = freed + 1
                end,
            }
        end
        blit.new = buffer
        render.scaleBlitBuffer = function(_, _, w, h)
            return buffer(w, h)
        end
        local ok, err = pcall(function()
            local v = PanelViewer:new({
                panel_refresh_settings = { panel_zoom_mode = "magnifier", magnifier_enabled = true, magnifier_zoom = 3 },
                reader_ui = {},
                _image_wg = { _bb = buffer(600, 800), dimen = { x = 0, y = 0 } },
            })
            assert.is_true(v:zoomMagnifierSelection({ x = 80, y = 100, w = 100, h = 100 }))
            assert.is_not_nil(v._magnifier_bubble)
            v:paintMagnifierSelection({
                paintRect = function() end,
                blitFrom = function()
                    painted = painted + 1
                end,
            })
            assert.equals(1, painted)
            v:onGesture({ ges = "double_tap", pos = { x = 100, y = 100 } })
            assert.is_nil(v._magnifier_bubble)
            assert.equals(2, freed)
        end)
        blit.new, render.scaleBlitBuffer = old_new, old_scale
        if not ok then
            error(err)
        end
    end)

    it("samples native pixels when the image is unrotated", function()
        local ffi = require("ffi")
        if not ffi.metatype then
            framework.skip("requires LuaJIT FFI")
        end
        ffi.cdef("typedef struct { int width; int height; } panels_magnifier_test_image;")
        local image_type = ffi.metatype("panels_magnifier_test_image", {
            __index = {
                getWidth = function(image)
                    return image.width
                end,
                getHeight = function(image)
                    return image.height
                end,
                getType = function()
                    return 1
                end,
            },
        })
        local native = image_type(1200, 1600)
        local blit, render = require("ffi/blitbuffer"), require("ui/renderimage")
        local old_new, old_scale = blit.new, render.scaleBlitBuffer
        local crop_x, crop_y, cropped_source
        local function buffer(w, h)
            return {
                getWidth = function()
                    return w
                end,
                getHeight = function()
                    return h
                end,
                getType = function()
                    return 1
                end,
                blitFrom = function(_, source, _, _, x, y)
                    cropped_source, crop_x, crop_y = source, x, y
                end,
                free = function() end,
            }
        end
        blit.new = buffer
        render.scaleBlitBuffer = function(_, _, w, h)
            return buffer(w, h)
        end
        local ok, err = pcall(function()
            local v = PanelViewer:new({
                panel_refresh_settings = { panel_zoom_mode = "magnifier", magnifier_enabled = true, magnifier_zoom = 3 },
                image = native,
                _image_wg = { _bb = buffer(600, 800), dimen = { x = 0, y = 0 } },
            })
            assert.is_true(v:zoomMagnifierSelection({ x = 100, y = 120, w = 100, h = 100 }))
            assert.equals(native, cropped_source)
            assert.equals(200, crop_x)
            assert.equals(240, crop_y)
            v:clearMagnifierBubble()
            v._image_wg.rotation_angle = 90
            assert.is_true(v:zoomMagnifierSelection({ x = 100, y = 120, w = 100, h = 100 }))
            assert.equals(v._image_wg._bb, cropped_source)
            assert.equals(100, crop_x)
            assert.equals(120, crop_y)
            v:clearMagnifierBubble()
        end)
        blit.new, render.scaleBlitBuffer = old_new, old_scale
        if not ok then
            error(err)
        end
    end)

    it("tracks a selection until release, wakes painting, and detaches on close", function()
        local device = require("device")
        local old_input, old_top, old_tick = device.input, UIManager.getTopmostVisibleWidget, UIManager.nextTick
        local pending, selected
        local detector = {
            feedEvent = function()
                return {}
            end,
        }
        device.input = { gesture_detector = detector, main_finger_slot = 0 }
        local v = PanelViewer:new({
            panel_refresh_settings = { panel_zoom_mode = "magnifier", magnifier_enabled = true },
            buttons_visible = false,
            zoomMagnifierSelection = function(_, rect)
                selected = rect
            end,
        })
        UIManager.getTopmostVisibleWidget = function()
            return v
        end
        UIManager.nextTick = function(_, f)
            pending = f
        end
        local ok, err = pcall(function()
            v:beginMagnifierTracking()
            detector:feedEvent({ { slot = 0, id = 1, x = 200, y = 300 } })
            local emitted = detector:feedEvent({ { slot = 1, id = 2, x = 100, y = 120 } })
            assert.equals("panels_plus_magnifier_update", emitted[1].ges)
            assert.equals(100, v._magnifier_target.x)
            assert.equals(180, v._magnifier_target.h)
            detector:feedEvent({ { slot = 0, id = 1, x = 240, y = 350 } })
            assert.equals(140, v._magnifier_target.w)
            detector:feedEvent({ { slot = 1, id = -1 } })
            pending()
            assert.equals(140, selected.w)
            local installed = detector.feedEvent
            v._magnifier_tracker:detach()
            assert.is_true(detector.feedEvent ~= installed)
        end)
        device.input, UIManager.getTopmostVisibleWidget, UIManager.nextTick = old_input, old_top, old_tick
        if not ok then
            error(err)
        end
    end)

    it("leaves two-finger events untouched in the default slider mode", function()
        local device = require("device")
        local previous_input, previous_top = device.input, UIManager.getTopmostVisibleWidget
        local detector = {
            feedEvent = function()
                return { { ges = "spread" } }
            end,
        }
        device.input = { gesture_detector = detector, main_finger_slot = 0 }
        local viewer = PanelViewer:new({ panel_refresh_settings = Settings.withDefaults({}) })
        UIManager.getTopmostVisibleWidget = function()
            return viewer
        end
        local ok, err = pcall(function()
            viewer:beginMagnifierTracking()
            local result = detector:feedEvent({
                { slot = 0, id = 1, x = 100, y = 100 },
                { slot = 1, id = 2, x = 200, y = 200 },
            })
            assert.equals("spread", result[1].ges)
            assert.is_nil(viewer._magnifier_selection)
            viewer._magnifier_tracker:detach()
        end)
        device.input, UIManager.getTopmostVisibleWidget = previous_input, previous_top
        if not ok then
            error(err)
        end
    end)

    it("cycles the provider and toggles the button while saving each change", function()
        local saved = 0
        local c = setmetatable({
            settings = Settings.withDefaults({}),
            saveSettings = function()
                saved = saved + 1
            end,
        }, { __index = Controller })
        c:showMagnifierSettings({})
        local menu = UIManager._last_shown
        assert.equals("Smart", menu.item_table[1].mandatory)
        menu.item_table[1].callback()
        menu = UIManager._last_shown
        assert.equals("Panels+", menu.item_table[1].mandatory)
        menu.item_table[1].callback()
        menu = UIManager._last_shown
        assert.equals("Meguru", menu.item_table[1].mandatory)
        menu.item_table[1].callback()
        menu = UIManager._last_shown
        assert.equals("Smart", menu.item_table[1].mandatory)
        assert.is_nil(menu.item_table[2])
        c:showMagnifierButtonSettings({})
        UIManager._last_shown.item_table[1].callback()
        assert.is_false(c.settings.magnifier_button_enabled)
        assert.equals(4, saved)
    end)

    it("uses a square preview for button resizing and saves the normalized size", function()
        local settings = {}
        local v = PanelViewer:new({
            panel_refresh_settings = settings,
            buttons_visible = true,
            _magnifier_button_rect = { x = 100, y = 100, w = 80, h = 80 },
            getPanelViewportSize = function()
                return 400, 600
            end,
            update = function() end,
        })
        v:startMagnifierPositioning(nil, true)
        v:onGesture({ ges = "pan", start_pos = { x = 180, y = 140 }, pos = { x = 220, y = 140 } })
        assert.equals(120, v._magnifier_positioning.width)
        assert.equals(120, v._magnifier_positioning.height)
        v:finishMagnifierPositioning(true)
        assert.equals(0.3, settings.magnifier_button_size)
    end)

    it("edits a zoom slot and keeps its current selection", function()
        local settings = Settings.withDefaults({})
        local controller = setmetatable(
            { settings = settings, saveSettings = function() end },
            { __index = Controller }
        )
        local old_spin = package.loaded["ui/widget/spinwidget"]
        package.loaded["ui/widget/spinwidget"] = {
            new = function(_, options)
                return options
            end,
        }
        local ok, err = pcall(function()
            controller:showMagnifierButtonSettings({})
            local menu = UIManager._last_shown
            menu:onMenuHold(menu.item_table[6])
            local spin = UIManager._last_shown
            assert.equals(3, spin.value)
            spin.callback({ value = 3.5 })
            assert.equals(3.5, settings.magnifier_zoom_slot_2)
            assert.equals(3.5, settings.magnifier_zoom)
        end)
        package.loaded["ui/widget/spinwidget"] = old_spin
        if not ok then
            error(err)
        end
    end)
end)
