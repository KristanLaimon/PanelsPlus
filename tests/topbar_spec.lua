local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local Menu = require("src.menu")
local Settings = require("src._settings")

describe("Panels+ top menu", function()
    it("registers its tab in the menu order once for each host", function()
        local original_load = Settings.load
        Settings.load = function()
            return Settings.withDefaults({})
        end
        for _, host in ipairs({ "reader", "filemanager" }) do
            local module = "ui/elements/" .. host .. "_menu_order"
            local original = package.loaded[module]
            local order = { ["KOMenu:menu_buttons"] = { "first", "second", "tools" } }
            package.loaded[module] = order
            local plugin = { settings = Settings.withDefaults({}), ui = { document = host == "reader" and {} or nil } }
            for _ = 1, 2 do
                local items = {}
                Menu.addToMainMenu(plugin, items)
                assert.equals(4, #order["KOMenu:menu_buttons"])
                assert.equals("panels_plus_tab", order["KOMenu:menu_buttons"][3])
                assert.equals("panelsplus.tab", items.panels_plus_tab.icon)
                assert.equals("panels_plus_toggle", order.panels_plus_tab[1])
                assert.is_true(items[order.panels_plus_tab[7]].text:find("Settings", 1, true) ~= nil)
                assert.equals(items.panels_plus_updates, items[order.panels_plus_tab[9]])
                assert.equals("About", items[order.panels_plus_tab[10]].text)
            end
            package.loaded[module] = original
        end
        Settings.load = original_load
    end)
end)

describe("Panels+ menu categories", function()
    it("uses KOReader radio buttons without symbols in the zoom labels", function()
        local plugin = { settings = Settings.withDefaults({}), saveSettings = function() end }
        local items = {}
        Menu.addToMainMenu(plugin, items)
        local zoom = items.panels_plus_zoom.sub_item_table
        assert.equals("Spread gesture", zoom[5].text_func())
        assert.equals("Slider (Long press to config)", zoom[7].text_func())
        assert.is_true(zoom[5].checked_func())
        assert.is_true(zoom[5].separator)
        assert.is_true(zoom[7].checked_func())
        zoom[8].callback()
        assert.is_true(zoom[8].checked_func())
        assert.equals("In-config", zoom[8].text_func())
        assert.equals("Magnifier", zoom[9].text_func())
        zoom[9].callback()
        assert.is_true(zoom[9].checked_func())
        assert.is_true(plugin.settings.magnifier_enabled)
        assert.equals("Magnifier button settings…", zoom[10].text)
        assert.equals("Slider settings", zoom[11].text)
    end)

    it("closes an open viewer and toggles focusing when no viewer is open", function()
        local plugin = { settings = Settings.withDefaults({}), closed = 0 }
        function plugin:getOpenPanelViewer()
            return self.open_viewer
        end
        function plugin:isEnabled()
            return self.settings.enabled ~= false
        end
        function plugin:setEnabled(enabled)
            self.settings.enabled = enabled
        end
        function plugin:closePanelViewers()
            self.closed = self.closed + 1
            self.open_viewer = nil
        end
        local items = {}
        Menu.addToMainMenu(plugin, items)
        local toggle = items.panels_plus_toggle
        assert.equals("Disable Panels+", toggle.text_func())
        plugin.open_viewer = {}
        assert.equals("Close Panels+", toggle.text_func())
        toggle.callback()
        assert.equals("Disable Panels+", toggle.text_func())
        assert.is_true(plugin:isEnabled())
        assert.equals(1, plugin.closed)
        toggle.callback()
        assert.equals("Enable Panels+", toggle.text_func())
        toggle.callback()
        assert.equals("Disable Panels+", toggle.text_func())
        assert.equals(1, plugin.closed)
    end)
end)
