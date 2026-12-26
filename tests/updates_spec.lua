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
    return items.panels_plus_updates
end

describe("Panels+ Updates menu", function()
    it("routes stable and nightly checks, edition selection, and resetting to stable", function()
        local installed = dofile("_meta.lua").version
        local major = tonumber(installed:match("^%d+"))
        local newer = string.format("v%d.0.0", major + 1)
        local older = string.format("v%d.0.0", major - 1)
        local body, status, cancelled, request_failed
        local currently_bundled, chosen_tag, chosen_ocr, chosen_branch
        local releases_api = "https://api.github.com/repos/KristanLaimon/PanelsPlus/releases/"
        local route = "latest"
        local function release(tag, prerelease)
            return string.format('{"tag_name":"%s","draft":false,"prerelease":%s}', tag, tostring(prerelease))
        end
        local releases = updateMenu()
        local menu = releases.sub_item_table
        local stable, nightly, changelog = menu[1], menu[2], menu[3]
        local callback = stable.sub_item_table[1].callback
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
                prepare = function(_, tag, with_ocr, branch)
                    chosen_tag, chosen_ocr, chosen_branch = tag, with_ocr, branch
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
                    assert.is_true(simple_string or route:sub(1, 1) == "?")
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
                    local base = route:sub(1, 1) == "?" and releases_api:sub(1, -2) or releases_api
                    assert.equals(base .. route, options.url)
                    if request_failed then
                        return nil, "timeout"
                    end
                    local received = options.sink(body)
                    return received, status
                end,
            },
        }, function()
            assert.is_true(
                releases.text_func():find("Releases | Current v" .. installed .. " (Stable)", 1, true) ~= nil
            )
            assert.equals("Stable Builds", stable.text)
            assert.equals("Check for a stable update", stable.sub_item_table[1].text)
            assert.equals("Return to stable…", stable.sub_item_table[2].text)
            assert.equals("Update alerts on wake", stable.sub_item_table[3].text)
            assert.is_false(stable.sub_item_table[3].enabled)
            assert.equals("Nightly Builds", nightly.text)
            assert.equals("Check latest nightly", nightly.sub_item_table[1].text)
            assert.equals("Read the changelog", changelog.text)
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

            local developer = nightly.sub_item_table
            local original_settings = G_reader_settings
            local original_read, original_write = Settings.read, Settings.write
            local saved_branch
            Settings.read = function()
                return saved_branch
            end
            Settings.write = function(_, branch)
                saved_branch = branch
            end
            G_reader_settings = {
                readSetting = function()
                    return saved_branch
                end,
                saveSetting = function(_, _, branch)
                    saved_branch = branch
                end,
            }
            local ok, err = pcall(function()
                assert.equals("Track branch · main-nightly", developer[2].text_func())
                developer[2].callback()
                local input = UIManager._last_shown
                input._test_input = " feature/test "
                input.buttons[1][2].callback()
                assert.equals("Track branch · feature/test", developer[2].text_func())

                cancelled, request_failed, route = false, false, "tags/nightly"
                status, body = 404, "{}"
                developer[1].callback()
                assert.equals("No development build has been published for feature/test.", UIManager._last_shown.text)

                local commit = string.rep("a", 40)
                status = 200
                body = '{"draft":false,"prerelease":true,"body":"Panels+ development commit: '
                    .. commit
                    .. '\\nPanels+ development branch: feature/test\\n", "assets":['
                    .. '{"name":"panels_plus-'
                    .. commit
                    .. '.koplugin.zip","state":"uploaded"},'
                    .. '{"name":"panelsplus_with_ocrmodels-'
                    .. commit
                    .. '.koplugin.zip","state":"uploaded"}]}'
                developer[1].callback()
                local offer = UIManager._last_shown
                assert.is_true(offer.text:find("feature/test @ aaaaaaa", 1, true) ~= nil)
                offer.ok_callback()
                UIManager._last_shown.buttons[2][2].callback()
                assert.equals(commit, chosen_tag)
                assert.equals("feature/test", chosen_branch)
                assert.is_true(chosen_ocr)

                route, body = "latest", release(older, false)
                stable.sub_item_table[2].callback()
                local reset = UIManager._last_shown
                assert.is_true(
                    reset.text:find("Reset Panels+ to the latest stable release, " .. older .. "?", 1, true) == 1
                )
                assert.is_true(reset.text:find("Note: No update system", 1, true) ~= nil)
                reset.ok_callback()
                UIManager._last_shown.buttons[2][1].callback()
                assert.equals(older, chosen_tag)
                assert.is_nil(chosen_branch)
                assert.is_false(chosen_ocr)

                route = "?per_page=30&page=1"
                body = "["
                    .. '{"tag_name":"v1.3.0","draft":false,"prerelease":false,'
                    .. '"assets":[{"name":"panels_plus.koplugin.zip","state":"uploaded"}]},'
                    .. release(newer, false)
                    .. ","
                    .. release("v1.7.0-nightly", true)
                    .. "]"
                stable.sub_item_table[4].callback()
                local stable_items = UIManager._last_shown.item_table
                assert.equals(2, #stable_items)
                assert.equals(newer, stable_items[1].text)
                assert.equals("v1.3.0 · Note: No update system", stable_items[2].text)
                stable_items[2].callback()
                local downgrade = UIManager._last_shown
                assert.is_true(downgrade.text:find("install Panels+ manually", 1, true) ~= nil)
                downgrade.ok_callback()
                local editions = UIManager._last_shown.buttons[2]
                assert.equals(1, #editions)
                editions[1].callback()
                assert.equals("v1.3.0", chosen_tag)
                assert.is_false(chosen_ocr)

                local earlier_nightly = "v1.7.0-nightly"
                body = "["
                    .. release("nightly", true)
                    .. ","
                    .. release("nightly-2026-12-26-123456789abc-" .. commit, true)
                    .. ","
                    .. release(earlier_nightly, true)
                    .. "]"
                developer[3].callback()
                local nightly_items = UIManager._last_shown.item_table
                assert.equals(1, #nightly_items)
                assert.equals(earlier_nightly .. " · Note: No update system", nightly_items[1].text)
                withModules({
                    ["device"] = {
                        canOpenLink = function()
                            return false
                        end,
                    },
                }, function()
                    nightly_items[1].callback()
                    assert.is_true(UIManager._last_shown.text:find("/releases/tag/" .. earlier_nightly, 1, true) ~= nil)
                end)
            end)
            G_reader_settings = original_settings
            Settings.read, Settings.write = original_read, original_write
            if not ok then
                error(err, 0)
            end
        end)
    end)

    it("opens the bundled changelog in KOReader's text viewer offline", function()
        local callback = updateMenu().sub_item_table[3].callback
        local viewer = require("ui/widget/infomessage")
        withModules({ ["ui/widget/textviewer"] = viewer }, function()
            callback()
            local changelog = UIManager._last_shown
            assert.equals("Panels+ Changelog", changelog.title)
            assert.is_nil(changelog.text_format)
            assert.is_true(changelog.text:find("# Changelog", 1, true) == 1)
        end)
        local applied_fonts, scroll_reset
        withModules({
            ["ui/widget/textviewer"] = {
                html_text_formats = { md = true },
                init = function(instance)
                    instance.scroll_widget = {
                        css = "body { margin: 0; }",
                        resetScroll = function()
                            scroll_reset = true
                        end,
                        htmlbox_widget = {
                            free = function() end,
                            setContent = function(_, _, css, _, _, _, font_dir)
                                assert.equals("fonts/noto", font_dir)
                                applied_fonts = css
                            end,
                        },
                    }
                end,
                extend = function(_, subclass)
                    function subclass:new(instance)
                        self.init(instance)
                        return instance
                    end
                    return subclass
                end,
            },
            ["libs/libkoreader-lfs"] = {
                attributes = function()
                    return "file"
                end,
            },
        }, function()
            callback()
            assert.equals("md", UIManager._last_shown.text_format)
            assert.is_true(applied_fonts:find("NotoSans-Regular.ttf", 1, true) ~= nil)
            assert.is_true(scroll_reset)
        end)
    end)
end)
