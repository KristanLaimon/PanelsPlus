--[[
Panels+
File: tests/gyro_rotation_spec.lua
Description: Regression tests for sensor-driven rotation while a panel viewer is open.
License: MIT; see the repository LICENSE file.
SPDX-License-Identifier: MIT
]]
local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local PanelViewer = require("src._panelviewer")
local ViewerController = require("src.viewer_controller")
local EmbeddedImage = require("src.embedded_image")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")

-- Restore shared KOReader stubs even if an assertion fails.
local function withRotationEnvironment(test)
    local saved = {}
    for _, name in ipairs({ "nextTick", "unschedule", "close", "broadcastEvent", "onRotation", "show" }) do
        saved[name] = UIManager[name]
    end
    local original_mode = Screen:getRotationMode()
    local tasks, cancelled = {}, {}
    Screen:setRotationMode(0)
    UIManager.nextTick = function(_, task)
        tasks[#tasks + 1] = task
    end
    UIManager.unschedule = function(_, task)
        cancelled[task] = true
    end
    local ok, err = pcall(test, tasks, cancelled)
    for name, value in pairs(saved) do
        UIManager[name] = value
    end
    Screen:setRotationMode(original_mode)
    if not ok then
        error(err, 0)
    end
end

local function viewerFor(callback)
    return PanelViewer:new({
        isOpen = function()
            return true
        end,
        device_rotate_callback = callback,
    })
end

describe("PanelViewer sensor rotation", function()
    it("defers rotation and preserves the profile", function()
        withRotationEnvironment(function(tasks)
            local calls, received_mode, preserve = 0
            local viewer = viewerFor(function(current, mode, keep_profile)
                calls = calls + 1
                assert.is_true(current._panels_plus_rotation_resizing)
                received_mode, preserve = mode, keep_profile
            end)

            assert.is_true(viewer:onSetRotationMode(1))
            assert.equals(1, #tasks)
            assert.equals(0, calls)
            tasks[1]()
            assert.equals(1, calls)
            assert.equals(1, received_mode)
            assert.is_true(preserve)
            assert.is_nil(viewer._panels_plus_rotation_resizing)
            assert.is_nil(viewer._pending_rotation_resize)
        end)
    end)

    it("cancels an older request and ignores a stale task", function()
        withRotationEnvironment(function(tasks, cancelled)
            local calls, result = 0
            local viewer = viewerFor(function(_, mode)
                calls, result = calls + 1, mode
            end)
            viewer:onSetRotationMode(1)
            viewer:onSetRotationMode(3)
            assert.is_true(cancelled[tasks[1]])
            tasks[1]() -- A cancelled task must also be harmless if already queued.
            assert.equals(0, calls)
            tasks[2]()
            assert.equals(1, calls)
            assert.equals(3, result)
        end)
    end)

    it("does not rotate if the screen reaches the target before the task runs", function()
        withRotationEnvironment(function(tasks)
            local calls = 0
            local viewer = viewerFor(function()
                calls = calls + 1
            end)
            viewer:onSetRotationMode(1)
            Screen:setRotationMode(1)
            tasks[1]()
            assert.equals(0, calls)
            assert.is_nil(viewer._pending_rotation_resize)
        end)
    end)

    it("ignores requests while closing, replacing, resizing, or without a callback", function()
        withRotationEnvironment(function(tasks)
            for _, field in ipairs({
                "_panels_plus_closed",
                "_panels_plus_closing",
                "_panels_plus_replacing",
                "_panels_plus_rotation_resizing",
            }) do
                local viewer = viewerFor(function()
                    error("unexpected rotation")
                end)
                viewer[field] = true
                assert.is_false(viewer:onSetRotationMode(1), field)
            end
            assert.is_false(viewerFor(nil):onSetRotationMode(1))
            assert.equals(0, #tasks)
        end)
    end)

    it("drops queued rotation if the viewer is replaced or no longer open", function()
        withRotationEnvironment(function(tasks)
            local calls = 0
            local viewer = viewerFor(function()
                calls = calls + 1
            end)
            viewer:onSetRotationMode(1)
            viewer._panels_plus_replacing = true
            tasks[1]()
            viewer._panels_plus_replacing = nil
            viewer:onSetRotationMode(1)
            viewer.isOpen = function()
                return false
            end
            tasks[2]()
            assert.equals(0, calls)
        end)
    end)

    it("does not schedule unchanged, invalid, or busy rotations", function()
        withRotationEnvironment(function(tasks)
            local viewer = viewerFor(function()
                error("unexpected rotation")
            end)
            assert.is_true(viewer:onSetRotationMode(0))
            assert.is_true(viewer:onSetRotationMode("landscape"))
            viewer.rotation_busy_callback = function()
                return true
            end
            assert.is_false(viewer:onSetRotationMode(1))
            assert.equals(0, #tasks)
        end)
    end)

    it("drops queued work if the viewer closes or the controller becomes busy", function()
        withRotationEnvironment(function(tasks)
            local calls = 0
            local busy = false
            local viewer = viewerFor(function()
                calls = calls + 1
            end)
            viewer.rotation_busy_callback = function()
                return busy
            end
            viewer:onSetRotationMode(1)
            busy = true
            tasks[1]()
            busy = false
            viewer:onSetRotationMode(1)
            viewer._panels_plus_closed = true
            tasks[2]()
            assert.equals(0, calls)
        end)
    end)

    it("clears its busy flag if rotation fails", function()
        withRotationEnvironment(function(tasks)
            local viewer = viewerFor(function()
                error("rotation failed", 0)
            end)
            viewer:onSetRotationMode(1)
            local ok, err = pcall(tasks[1])
            assert.is_false(ok)
            assert.equals("rotation failed", err)
            assert.is_nil(viewer._panels_plus_rotation_resizing)
        end)
    end)

    it("cancels a pending gyro rotation when a screen resize arrives", function()
        withRotationEnvironment(function(tasks, cancelled)
            local resized = 0
            local viewer = viewerFor(function()
                error("cancelled rotation must not run")
            end)
            viewer.region = { w = 600, h = 800 }
            viewer.screen_resize_callback = function()
                resized = resized + 1
            end
            viewer:onSetRotationMode(1)
            viewer:onScreenResize({ w = 800, h = 600 })
            assert.is_true(cancelled[tasks[1]])
            tasks[1]()
            assert.equals(1, resized)
        end)
    end)
end)

describe("Sensor rotation controller integration", function()
    it("clears the controller guard and propagates a rotation broadcast failure", function()
        withRotationEnvironment(function()
            local controller = setmetatable(
                { settings = { selected_profile_id = "profile" } },
                { __index = ViewerController }
            )
            local viewer = { page = 1, panels = { {} } }
            local reopened = false
            controller.showPanelViewerForPage = function()
                reopened = true
            end
            UIManager.broadcastEvent = function()
                error("broadcast failed", 0)
            end
            local ok, err = pcall(controller.setDeviceRotation, controller, viewer, 1, true)
            assert.is_false(ok)
            assert.equals("broadcast failed", err)
            assert.is_nil(controller._panels_plus_rotation_resizing)
            assert.equals("profile", controller.settings.selected_profile_id)
            assert.is_false(reopened)
        end)
    end)

    it("clears the controller guard when an embedded rotation fails", function()
        withRotationEnvironment(function()
            local controller = setmetatable(
                { settings = { selected_profile_id = "profile" } },
                { __index = ViewerController }
            )
            local viewer = { embedded_source_image = {}, panels = { { x = 0, y = 0, w = 10, h = 10 } } }
            UIManager.close = function()
                error("close failed", 0)
            end
            local ok, err = pcall(controller.setDeviceRotation, controller, viewer, 1, true)
            assert.is_false(ok)
            assert.equals("close failed", err)
            assert.is_nil(controller._panels_plus_rotation_resizing)
            assert.equals("profile", controller.settings.selected_profile_id)
        end)
    end)

    it("ignores resize requests without a usable viewer or while another rotation is in progress", function()
        withRotationEnvironment(function()
            local controller = setmetatable({}, { __index = ViewerController })
            local closes = 0
            UIManager.close = function()
                closes = closes + 1
            end
            assert.is_false(controller:resizePanelViewer(nil))
            assert.is_false(controller:resizePanelViewer({ _panels_plus_closed = true, panels = {} }))
            assert.is_false(controller:resizePanelViewer({}))
            local viewer = { panels = {} }
            controller._spread_rotation_busy = true
            assert.is_false(controller:resizePanelViewer(viewer))
            controller._spread_rotation_busy = nil
            controller._panels_plus_rotation_resizing = true
            assert.is_false(controller:resizePanelViewer(viewer))
            assert.equals(0, closes)
        end)
    end)
    it("rotates and reopens the current document panel without clearing its profile", function()
        withRotationEnvironment(function(tasks)
            local panels = { { x = 0, y = 0, w = 100, h = 100 }, { x = 0, y = 100, w = 100, h = 100 } }
            local controller = setmetatable({
                settings = { mode = "manga", crop_mode = "strict", selected_profile_id = "profile" },
                ui = {
                    document = {
                        getPageDimensions = function()
                            return { w = 100, h = 200 }
                        end,
                    },
                },
                preloadNextPanels = function() end,
            }, { __index = ViewerController })
            controller:showPanelViewerForPage(7, panels, 1, { buttons_visible = true })
            local viewer = UIManager._last_shown
            viewer.isOpen = function()
                return true
            end
            viewer._images_list_cur = 2
            local closed, reopened, broadcasts, rotations = 0, nil, 0, 0
            UIManager.close = function(_, closed_viewer)
                assert.equals(viewer, closed_viewer)
                assert.is_true(controller._panels_plus_rotation_resizing)
                closed = closed + 1
            end
            UIManager.broadcastEvent = function(_, event)
                assert.equals("SetRotationMode", event.name)
                broadcasts = broadcasts + 1
                Screen:setRotationMode(event.args[1])
            end
            UIManager.onRotation = function()
                rotations = rotations + 1
            end
            controller.showPanelViewerForPage = function(_, page, new_panels, index, options)
                reopened =
                    { page = page, panels = new_panels, index = index, buttons_visible = options.buttons_visible }
            end
            assert.is_true(viewer:onSetRotationMode(1))
            assert.equals(0, closed)
            tasks[1]()
            assert.equals(1, closed)
            assert.equals(1, broadcasts)
            assert.equals(1, rotations)
            assert.equals(1, Screen:getRotationMode())
            assert.equals(7, reopened.page)
            assert.equals(panels, reopened.panels)
            assert.equals(2, reopened.index)
            assert.is_true(reopened.buttons_visible)
            assert.equals("profile", controller.settings.selected_profile_id)
            assert.is_nil(controller._panels_plus_rotation_resizing)
        end)
    end)

    it("forwards gyro profile preservation from an embedded image viewer", function()
        withRotationEnvironment(function(tasks)
            local received
            local plugin = {
                settings = { mode = "manga", crop_mode = "strict", panel_finding_mode = "smart" },
                ui = {},
                getSelectedOcrModel = function()
                    return "eng"
                end,
                setDeviceRotation = function(_, viewer, mode, preserve)
                    received = { viewer = viewer, mode = mode, preserve = preserve }
                end,
            }
            local image = { w = 600, h = 800 }
            local panels = { { x = 0, y = 0, w = 600, h = 800 } }
            assert.is_true(EmbeddedImage.showEmbeddedImagePanelsForImage(plugin, image, { panels = panels }))
            local viewer = UIManager._last_shown
            viewer.isOpen = function()
                return true
            end
            assert.is_true(viewer:onSetRotationMode(1))
            assert.is_nil(received)
            tasks[1]()
            assert.equals(viewer, received.viewer)
            assert.equals(1, received.mode)
            assert.is_true(received.preserve)
            plugin._spread_rotation_busy = true
            assert.is_true(viewer.rotation_busy_callback())
            plugin._spread_rotation_busy = nil
            plugin._panels_plus_rotation_resizing = true
            assert.is_true(viewer.rotation_busy_callback())
        end)
    end)

    it("reopens the same embedded image and panel after a sensor rotation", function()
        withRotationEnvironment(function(tasks)
            local plugin = setmetatable({
                settings = {
                    mode = "manga",
                    crop_mode = "strict",
                    panel_finding_mode = "smart",
                    selected_profile_id = "profile",
                },
                ui = {},
                getSelectedOcrModel = function()
                    return "eng"
                end,
            }, { __index = ViewerController })
            local image = { w = 600, h = 800 }
            local panels = { { x = 0, y = 0, w = 600, h = 400 }, { x = 0, y = 400, w = 600, h = 400 } }
            assert.is_true(EmbeddedImage.showEmbeddedImagePanelsForImage(plugin, image, { panels = panels }))
            local viewer = UIManager._last_shown
            viewer.isOpen = function()
                return true
            end
            viewer._images_list_cur = 2
            viewer.buttons_visible = true
            local reopened, closed, broadcasts = nil, 0, 0
            UIManager.close = function(_, old_viewer)
                assert.equals(viewer, old_viewer)
                assert.is_true(plugin._panels_plus_rotation_resizing)
                closed = closed + 1
            end
            UIManager.broadcastEvent = function(_, event)
                broadcasts = broadcasts + 1
                Screen:setRotationMode(event.args[1])
            end
            plugin.showEmbeddedImagePanelsForImage = function(_, source, options)
                reopened = { source = source, options = options }
                return true
            end
            assert.is_true(viewer:onSetRotationMode(1))
            tasks[1]()
            assert.equals(1, closed)
            assert.equals(1, broadcasts)
            assert.equals(1, Screen:getRotationMode())
            assert.equals(image, reopened.source)
            assert.equals(panels, reopened.options.panels)
            assert.equals(300, reopened.options.start_point.x)
            assert.equals(600, reopened.options.start_point.y)
            assert.is_true(reopened.options.buttons_visible)
            assert.is_nil(viewer.embedded_source_image)
            assert.equals("profile", plugin.settings.selected_profile_id)
            assert.is_nil(plugin._panels_plus_rotation_resizing)
        end)
    end)
end)
