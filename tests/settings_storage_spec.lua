local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local Settings = require("src._settings")

describe("Panels+ settings storage", function()
    it("migrates global settings and the update branch only after writing the separate file", function()
        local old_lua, old_data, old_global = package.loaded.luasettings, package.loaded.datastorage, G_reader_settings
        local global = { panelsplus = { mode = "comic" }, panelsplus_development_branch = "feature/test" }
        local disk, fail_write = {}, false
        package.loaded.datastorage = {
            getSettingsDir = function()
                return "/settings"
            end,
        }
        package.loaded.luasettings = {
            open = function(_, path)
                assert.equals("/settings/panels_plus.lua", path)
                local data = {}
                for key, value in pairs(disk) do
                    data[key] = value
                end
                return {
                    file = path,
                    readSetting = function(_, key)
                        return data[key]
                    end,
                    saveSetting = function(_, key, value)
                        data[key] = value
                    end,
                    flush = function()
                        if not fail_write then
                            disk = data
                        end
                    end,
                }
            end,
        }
        G_reader_settings = {
            readSetting = function(_, key)
                return global[key]
            end,
            delSetting = function(_, key)
                global[key] = nil
            end,
        }
        local ok, err = pcall(function()
            fail_write = true
            assert.equals("feature/test", Settings.read("panelsplus_development_branch"))
            assert.equals("feature/test", global.panelsplus_development_branch)
            fail_write = false
            assert.equals("comic", Settings.load().mode)
            assert.is_nil(global.panelsplus)
            assert.equals("feature/test", Settings.read("panelsplus_development_branch"))
            assert.is_nil(global.panelsplus_development_branch)
            Settings.write("panelsplus_development_branch", "main")
            assert.equals("main", Settings.read("panelsplus_development_branch"))
            assert.equals("comic", Settings.load().mode)
        end)
        package.loaded.luasettings, package.loaded.datastorage, G_reader_settings = old_lua, old_data, old_global
        if not ok then
            error(err, 0)
        end
    end)
end)
