-- Real selected Magnifier engine and zoom module; KOReader buffers/UI are fixtures.
local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local adapter = require("src.plugins-support.magnifier")
local NativePanelZoom = require("src.native_panel_zoom")

return function(reference)
    describe("Magnifier reference interaction", function()
        it("gives Panels+ its entry hold before the real Magnifier wrapper in both load orders", function()
            local manager = require("ui/uimanager")
            local old_top = manager.getTopmostVisibleWidget
            local engine_starts, opened, native_releases = 0, 0, 0
            local host_root = "references-repos/koreader/frontend/"
            local geometry = {}
            function geometry:new(value)
                return setmetatable(value, { __index = self })
            end
            function geometry:contains(pos)
                return pos.x >= self.x and pos.y >= self.y and pos.x < self.x + self.w and pos.y < self.y + self.h
            end
            local dependencies = {
                depgraph = _G.assert(loadfile(host_root .. "depgraph.lua"))(),
                ["ui/geometry"] = geometry,
                ["ui/time"] = {},
            }
            local host_environment = setmetatable({
                require = function(name)
                    return dependencies[name] or require(name)
                end,
            }, { __index = _G })
            dependencies["ui/gesturerange"] =
                _G.assert(loadfile(host_root .. "ui/gesturerange.lua", "t", host_environment))()
            local InputContainer =
                _G.assert(loadfile(host_root .. "ui/widget/container/inputcontainer.lua", "t", host_environment))()
            local engine = {
                start = function()
                    engine_starts = engine_starts + 1
                    return true
                end,
                finish = function() end,
                active = function()
                    return false
                end,
            }
            local environment = setmetatable({
                require = function(name)
                    if name == "magnifier_engine" then
                        return engine
                    end
                    if name == "magnifier_button" or name == "magnifier_imageviewer" or name == "magnifier_zoom" then
                        return {}
                    end
                    return require(name)
                end,
            }, { __index = _G })
            local class = _G.assert(loadfile(reference .. "/main.lua", "t", environment))()
            local ok, err = pcall(function()
                for _, magnifier_first in ipairs({ true, false }) do
                    local ui =
                        InputContainer:new({ paging = true, _zones = {}, _ordered_touch_zones = {}, ges_events = {} })
                    manager.getTopmostVisibleWidget = function()
                        return ui
                    end
                    local highlight = {
                        clear = function() end,
                        onHold = function(this, arg, ges)
                            return this:onPanelZoom(arg, ges)
                        end,
                        onPanelZoom = function()
                            return false
                        end,
                        onHoldPan = function()
                            return false
                        end,
                        onHoldRelease = function()
                            native_releases = native_releases + 1
                            return true
                        end,
                        onTap = function()
                            return false
                        end,
                    }
                    ui.highlight = highlight
                    ui:registerTouchZones({
                        {
                            id = "readerhighlight_hold",
                            ges = "hold",
                            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
                            handler = function(ges)
                                return highlight:onHold(nil, ges)
                            end,
                        },
                    })
                    local panels = setmetatable({
                        ui = ui,
                        settings = { panel_gesture = "hold" },
                        enabled = true,
                        result = true,
                        isEnabled = function(self)
                            return self.enabled
                        end,
                        showPanelSequence = function(self)
                            opened = opened + 1
                            return self.result
                        end,
                        showEmbeddedImagePanels = function()
                            return false
                        end,
                    }, { __index = NativePanelZoom })
                    local plugin = class:new({ ui = ui, enabled = true })
                    ui.magnifier = plugin
                    if magnifier_first then
                        plugin:wrapHighlight()
                    end
                    panels:patchNativePanelZoom()
                    if not magnifier_first then
                        plugin:wrapHighlight()
                    end
                    panels:applyPanelGesture()
                    local zone = panels._panels_plus_zones[1]
                    assert.equals("hold", zone.ges)
                    assert.equals("readerhighlight_hold", zone.overrides[1])
                    local function dispatch()
                        local ges = { ges = "hold", pos = { x = 25, y = 50 } }
                        return ui:onGesture(ges)
                    end
                    local before = engine_starts
                    assert.is_true(dispatch())
                    assert.equals(before, engine_starts)
                    local releases_before = native_releases
                    assert.is_true(highlight:onHoldRelease())
                    assert.equals(releases_before + 1, native_releases)
                    panels.result = false
                    assert.is_true(dispatch())
                    assert.equals(before + 1, engine_starts)
                    assert.is_true(highlight:onHoldRelease())
                    assert.equals(releases_before + 1, native_releases)
                    panels.enabled = false
                    assert.is_false(zone.handler({ pos = {} }))
                    assert.is_true(dispatch())
                    assert.equals(before + 2, engine_starts)
                    panels.enabled = true
                    panels.settings.panel_gesture = "two_finger_tap"
                    assert.is_false(zone.handler({ pos = {} }))
                    assert.is_true(dispatch())
                    assert.equals(before + 3, engine_starts)
                    panels.settings.panel_gesture = "hold"
                    plugin.enabled = false
                    assert.is_false(zone.handler({ pos = {} }))
                    plugin.enabled = true
                    ui.magnifier = nil
                    assert.is_false(zone.handler({ pos = {} }))
                    ui.magnifier = plugin
                    manager.getTopmostVisibleWidget = function()
                        return {}
                    end
                    assert.is_false(zone.handler({ pos = {} }))
                    panels:removePanelGestureZones()
                    assert.is_false(ui:checkRegisterTouchZone("panels_plus_magnifier_hold"))
                    assert.is_true(ui:checkRegisterTouchZone("readerhighlight_hold"))
                end
                assert.is_true(opened >= 2)
            end)
            manager.getTopmostVisibleWidget = old_top
            if not ok then
                error(err)
            end
        end)
        it("uses the real engine when both plugins are available and falls back otherwise", function()
            local previous_path = package.path
            local previous_engine, previous_zoom = package.loaded.magnifier_engine, package.loaded.magnifier_zoom
            package.loaded.magnifier_engine, package.loaded.magnifier_zoom = nil, nil
            package.path = reference .. "/?.lua;" .. package.path
            local ok, err = pcall(function()
                local engine = require("magnifier_engine")
                local plugin = { enabled = true }
                local ui = { meguru = {}, magnifier = plugin }
                assert.equals(engine, adapter.provider(ui, "smart"))
                assert.equals(engine, adapter.provider(ui, "meguru"))
                assert.is_nil(adapter.provider(ui, "panels_plus"))
                assert.is_nil(adapter.provider({ magnifier = plugin }, "smart"))
                assert.is_nil(adapter.provider({ meguru = {} }, "meguru"))
                plugin.enabled = false
                assert.is_nil(adapter.provider(ui, "smart"))
                plugin.enabled = true
                local width, height, border = engine.bubbleSpan({ x = 300, y = 400 })
                assert.is_true(width > 0 and height > 0 and border > 0)
                local x, y = engine.placeBubble({ x = 300, y = 400 }, width, height)
                assert.is_true(x >= 0 and y >= 0)
            end)
            package.path = previous_path
            package.loaded.magnifier_engine, package.loaded.magnifier_zoom = previous_engine, previous_zoom
            if not ok then
                error(err)
            end
        end)
        it("follows the real plugin enable lifecycle regardless of provider discovery order", function()
            local old_path, old_engine, old_zoom, old_settings =
                package.path, package.loaded.magnifier_engine, package.loaded.magnifier_zoom, G_reader_settings
            package.path = reference .. "/?.lua;" .. package.path
            package.loaded.magnifier_engine, package.loaded.magnifier_zoom = nil, nil
            local saved = {}
            G_reader_settings = {
                nilOrTrue = function(_, key)
                    return saved[key] ~= false
                end,
                readSetting = function(_, key)
                    return saved[key]
                end,
                saveSetting = function(_, key, value)
                    saved[key] = value
                end,
            }
            local ok, err = pcall(function()
                local engine = require("magnifier_engine")
                local zoom = require("magnifier_zoom")
                local environment = setmetatable({
                    require = function(name)
                        if name == "magnifier_engine" then
                            return engine
                        end
                        if name == "magnifier_zoom" then
                            return zoom
                        end
                        if name == "magnifier_button" or name == "magnifier_imageviewer" then
                            return {}
                        end
                        return require(name)
                    end,
                }, { __index = _G })
                local class = _G.assert(loadfile(reference .. "/main.lua", "t", environment))()
                local plugin = class:new({ ui = {} })
                plugin:init()
                local ui = { meguru = {} }
                assert.is_nil(adapter.provider(ui, "smart"))
                ui.magnifier = plugin
                assert.equals(engine, adapter.provider(ui, "smart"))
                plugin:setEnabled(false)
                assert.is_nil(adapter.provider(ui, "smart"))
                plugin:setEnabled(true)
                assert.equals(engine, adapter.provider(ui, "meguru"))
                ui.meguru = nil
                assert.is_nil(adapter.provider(ui, "meguru"))
                ui.meguru = {}
                assert.equals(engine, adapter.provider(ui, "smart"))
                plugin:cleanup()
            end)
            package.path, package.loaded.magnifier_engine, package.loaded.magnifier_zoom, G_reader_settings =
                old_path, old_engine, old_zoom, old_settings
            if not ok then
                error(err)
            end
        end)

        it("builds a panel crop and paints it through the selected engine", function()
            local old_path, old_engine, old_zoom =
                package.path, package.loaded.magnifier_engine, package.loaded.magnifier_zoom
            local blit, render = require("ffi/blitbuffer"), require("ui/renderimage")
            local old_new, old_scale = blit.new, render.scaleBlitBuffer
            package.path = reference .. "/?.lua;" .. package.path
            package.loaded.magnifier_engine, package.loaded.magnifier_zoom = nil, nil
            local copies, paints, freed = 0, 0, 0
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
                    blitFrom = function()
                        copies = copies + 1
                    end,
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
                local engine = require("magnifier_engine")
                local v = { _image_wg = { _bb = buffer(600, 800), dimen = { x = 0, y = 0 } } }
                local bubble = adapter.makeBubble(v, { x = 50, y = 60, w = 100, h = 80 }, engine)
                assert.is_not_nil(bubble)
                assert.equals(1, copies)
                local dest = {
                    blitFrom = function()
                        paints = paints + 1
                    end,
                    paintRect = function() end,
                }
                engine.paintTile(dest, 0, 0, bubble.tile, bubble.box, false, false, 0)
                assert.is_true(paints > 0)
                bubble.tile:free()
                assert.equals(2, freed)
            end)
            package.path, package.loaded.magnifier_engine, package.loaded.magnifier_zoom =
                old_path, old_engine, old_zoom
            blit.new, render.scaleBlitBuffer = old_new, old_scale
            if not ok then
                error(err)
            end
        end)
    end)
end
