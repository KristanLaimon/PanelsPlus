local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local Menu = require("src.menu")
local Settings = require("src._settings")
local UIManager = require("ui/uimanager")

local function withModules(modules, test)
    local saved = {}
    for name, value in pairs(modules) do
        saved[name], package.loaded[name] = package.loaded[name], value
    end
    local ok, err = pcall(test)
    for name in pairs(modules) do
        package.loaded[name] = saved[name]
    end
    if not ok then
        error(err, 0)
    end
end

local function updateMenu()
    local items = {}
    Menu.addToMainMenu({ settings = Settings.withDefaults({}) }, items)
    return items.panels_plus_updates.sub_item_table
end

describe("Panels+ Updates menu", function()
    it("reports stable release availability, failures, and cancellable progress", function()
        local installed = dofile("_meta.lua").version
        local major = tonumber(installed:match("^%d+"))
        local newer = string.format("v%d.0.0", major + 1)
        local older = string.format("v%d.0.0", major - 1)
        local body, status, cancelled, request_failed
        local currently_bundled, chosen_tag, chosen_ocr
        local releases_url = "https://api.github.com/repos/KristanLaimon/PanelsPlus/releases/latest"
        local function release(tag, prerelease)
            return string.format('{"tag_name":"%s","draft":false,"prerelease":%s}', tag, tostring(prerelease))
        end
        local callback = updateMenu()[1].callback
        withModules({
            ["ui/widget/buttondialog"] = require("ui/widget/confirmbox"),
            ["src._wordfinder"] = {
                hasBundledData = function()
                    return currently_bundled
                end,
            },
            ["src.update_installer"] = {
                begin = function()
                    return "/plugin", "/stage"
                end,
                prepare = function(_, tag, with_ocr)
                    chosen_tag, chosen_ocr = tag, with_ocr
                    return "Could not prepare the update."
                end,
                clean = function() end,
            },
            ["ui/network/manager"] = {
                runWhenConnected = function(_, action)
                    action()
                end,
            },
            ["ui/trapper"] = {
                wrap = function(_, action)
                    action()
                end,
                dismissableRunInSubprocess = function(_, action, _, simple_string)
                    assert.is_true(simple_string)
                    if cancelled then
                        return false
                    end
                    return true, action()
                end,
            },
            ["ffi/util"] = {
                template = function(message, ...)
                    local args = { ... }
                    return (
                        message:gsub("%%(%d)", function(index)
                            return args[tonumber(index)]
                        end)
                    )
                end,
            },
            ["json"] = require("tests.helpers.json"),
            ["socketutil"] = {
                set_timeout = function() end,
                reset_timeout = function() end,
                table_sink = function(chunks)
                    return function(chunk)
                        chunks[#chunks + 1] = chunk
                        return 1
                    end
                end,
            },
            ["socket.http"] = {
                request = function(options)
                    assert.equals(releases_url, options.url)
                    if request_failed then
                        return nil, "timeout"
                    end
                    local received = options.sink(body)
                    return received, status
                end,
            },
        }, function()
            status = 200
            body = release(newer, false)
            for _, has_models in ipairs({ true, false }) do
                currently_bundled = has_models
                callback()
                local prompt = UIManager._last_shown
                assert.equals("Panels+ " .. newer .. " is available.\n\nWould you like to update?", prompt.text)
                assert.equals("Update…", prompt.ok_text)
                prompt.ok_callback()
                local picker = UIManager._last_shown
                local icons, labels = picker.buttons[1], picker.buttons[2]
                assert.equals(has_models and "Panels+" or "Panels+ (Current)", labels[1].text)
                assert.equals(has_models and "Panels+ & OCR Models (Current)" or "Panels+ & OCR Models", labels[2].text)
                icons[2].callback()
                assert.equals(newer, chosen_tag)
                assert.is_true(chosen_ocr)
                labels[1].callback()
                assert.equals(newer, chosen_tag)
                assert.is_false(chosen_ocr)
            end

            local current_message = "Panels+ is up to date.\n\nInstalled version: " .. installed
            for _, tag in ipairs({ "v" .. installed, older }) do
                body = release(tag, false)
                callback()
                assert.equals(current_message, UIManager._last_shown.text)
            end

            for _, invalid in ipairs({ release(newer .. "-RC1", true), "{}", "invalid JSON" }) do
                body = invalid
                callback()
                assert.equals("Could not check for updates.", UIManager._last_shown.text)
            end

            body, status = release(newer, false), 403
            callback()
            assert.equals("Could not check for updates.", UIManager._last_shown.text)
            request_failed = true
            callback()
            assert.equals("Could not check for updates.", UIManager._last_shown.text)

            local last_message = UIManager._last_shown
            cancelled = true
            callback()
            assert.equals(last_message, UIManager._last_shown)
        end)
    end)

    it("opens the bundled changelog in KOReader's text viewer offline", function()
        local callback = updateMenu()[2].callback
        withModules({ ["ui/widget/textviewer"] = require("ui/widget/infomessage") }, function()
            callback()
            local changelog = UIManager._last_shown
            assert.equals("Panels+ Changelog", changelog.title)
            assert.equals("md", changelog.text_format)
            assert.is_true(changelog.text:find("# Changelog", 1, true) == 1)
        end)
    end)
end)
