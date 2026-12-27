-- Real selected Magnifier engine and zoom module; KOReader buffers/UI are fixtures.
local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local adapter = require("src.plugins-support.magnifier")

return function(reference)
    describe("Magnifier reference interaction", function()
        it("uses the real engine when both plugins are available and falls back otherwise", function()
            local previous_path = package.path
            local previous_engine, previous_zoom = package.loaded.magnifier_engine, package.loaded.magnifier_zoom
            package.loaded.magnifier_engine, package.loaded.magnifier_zoom = nil, nil
            package.path = reference .. "/?.lua;" .. package.path
            local ok, err = pcall(function()
                local engine = require("magnifier_engine")
                local plugin = {
                    enabled = true,
                    zoom = function()
                        return 3
                    end,
                }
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
                local bubble = adapter.makeBubble(v, { x = 50, y = 60, w = 100, h = 80 }, engine, {
                    zoom = function()
                        return 3
                    end,
                })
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
