--[[
Panels+
File: src/menu.lua
Name: Menu
Description: Builds the Panels+ main-menu entries and reports the active detector namespace.
Author: KristanLaimon
Year: 2026
Copyright (c) 2026 KristanLaimon
License: MIT; see the repository LICENSE file.
SPDX-License-Identifier: MIT
]]
local DoubleSpread = require("src._doublespread")
local Settings = require("src._settings")
local NavEasing = require("src._naveasing")
local Updates = require("src.updates")
local _ = require("gettext")
local NATIVE_TEXT_LABEL = _("Prefer native-text layer in PDF files over Panels+ text recognition")

--- Main-menu methods mixed into `PanelsPlus`.
---
--- @class PPMenuMethods
local Menu = {}
local tab_icon = "panelsplus.tab"
local icon_dir = (debug.getinfo(1, "S").source:match("^@(.+/)") or "src/") .. "../assets/icons/"
local icon_files = { [tab_icon] = "tab.svg", ["panelsplus.ocr"] = "ocr.svg" }

function Menu.installTopbar()
    local ok, IconWidget = pcall(require, "ui/widget/iconwidget")
    if ok and not IconWidget._panels_plus_icon then
        local init = IconWidget.init
        IconWidget.init = function(widget)
            local file = icon_files[widget.icon]
            if file then
                widget.file = icon_dir .. file
                return
            end
            return init(widget)
        end
        IconWidget._panels_plus_icon = true
    end
end

local function extendMenuOrder(is_reader)
    local module = is_reader and "ui/elements/reader_menu_order" or "ui/elements/filemanager_menu_order"
    local ok, order = pcall(require, module)
    if not ok or type(order) ~= "table" or type(order["KOMenu:menu_buttons"]) ~= "table" then
        return
    end
    local buttons = order["KOMenu:menu_buttons"]
    for _, id in ipairs(buttons) do
        if id == "panels_plus_tab" then
            return
        end
    end
    table.insert(buttons, math.min(3, #buttons + 1), "panels_plus_tab")
    order.panels_plus_tab = {
        "panels_plus_toggle",
        "panels_plus_animation",
        "panels_plus_zoom",
        "panels_plus_ocr",
        "panels_plus_persistence",
        "panels_plus_gestures",
        "panels_plus_settings",
        "panels_plus_advanced",
        "panels_plus_updates",
        "panels_plus_about",
    }
end

--- Return the active component detector and cache namespace.
---
--- @return PPDetector detector Current detector selection.
function Menu:getDetector()
    return "components"
end

--- Return the spread rotation choice shown in the menus (see `DoubleSpread.rotationMode`).
---
--- @return string mode `"off"`, `"viewer"`, `"reading"` or `"both"`.
function Menu:getSpreadRotationMode()
    return DoubleSpread.rotationMode(self.settings)
end

--- Return the main-menu label for the current reading mode.
---
--- @return string text Localized menu label.
function Menu:getModeText()
    if self.settings.mode == "comic" then
        return _("Panels+: comic mode")
    end
    return _("Panels+: manga mode")
end

--- Shared optional panel zoom choices for the reader and viewer menus.
--- @param self PanelsPlus Host plugin; both menu entry points share its settings and persistence.
--- @return table[] items Gesture/mode choices plus multipliers when In-config is selected.
function Menu.panelZoomItems(self, include_slider_settings, native_radio)
    local function choiceText(label, selected)
        return native_radio and label or (selected and "◉ " or "○ ") .. label
    end
    local items = {
        {
            text = _("Enable panel gesture zoom"),
            mandatory_func = function()
                return self.settings.panel_zoom_enabled == true and _("Enabled") or _("Disabled")
            end,
            checked_func = function()
                return self.settings.panel_zoom_enabled == true
            end,
            callback = function()
                self.settings.panel_zoom_enabled = not self.settings.panel_zoom_enabled
                self:saveSettings()
            end,
        },
        { text = _("Zoom gesture"), bold = true, select_enabled = false },
    }
    local hold_help = _(
        "Important Note: Now long press is used for zoom-in and zoom-out, but OCR Text dictionary look up was using that shortcut, now, to select a word, try with long press + dragging (in any direction). This shortcut override only applies while using long press as zoom-gesture"
    )
    for _, choice in ipairs({
        { "hold", _("Long press") },
        { "two_finger_tap", _("Two-finger tap") },
        { "spread", _("Spread gesture") },
    }) do
        local gesture, label = choice[1], choice[2]
        local selected = (self.settings.panel_zoom_gesture_type or "spread") == gesture
        items[#items + 1] = {
            text = choiceText(label, selected),
            text_func = function()
                return choiceText(label, (self.settings.panel_zoom_gesture_type or "spread") == gesture)
            end,
            radio = true,
            bold = selected,
            checked_func = function()
                return (self.settings.panel_zoom_gesture_type or "spread") == gesture
            end,
            callback = function()
                self.settings.panel_zoom_gesture_type = gesture
                self:saveSettings()
                if gesture == "hold" then
                    local UIManager = require("ui/uimanager")
                    UIManager:nextTick(function()
                        UIManager:show(require("ui/widget/infomessage"):new({
                            text = hold_help,
                        }))
                    end)
                end
            end,
        }
    end
    if native_radio then
        items[#items].separator = true
    end
    items[#items + 1] = { text = _("Zooming mode"), bold = true, select_enabled = false }
    local updateZoomAmounts
    for _, choice in ipairs({
        { "slider", _("Slider (Long press to config)") },
        { "in_config", _("In-config") },
        { "magnifier", _("Magnifier") },
    }) do
        local mode, label = choice[1], choice[2]
        items[#items + 1] = {
            id = mode == "magnifier" and "magnifier_mode" or nil,
            text_func = function()
                return choiceText(label, (self.settings.panel_zoom_mode or "slider") == mode)
            end,
            text = choiceText(label, (self.settings.panel_zoom_mode or "slider") == mode),
            radio = true,
            hold_callback = mode == "slider" and function()
                if self.showZoomSliderOptions then
                    self:showZoomSliderOptions()
                end
            end or nil,
            checked_func = function()
                return (self.settings.panel_zoom_mode or "slider") == mode
            end,
            callback = function()
                self.settings.panel_zoom_mode = mode
                if mode == "magnifier" then
                    self.settings.magnifier_enabled = true
                end
                if mode == "slider" then
                    local zoom = require("src._panelzoom")
                    local min, max = zoom.range(self.settings)
                    self.settings.panel_zoom_factor =
                        math.max(min, math.min(max, zoom.factor(self.settings.panel_zoom_factor)))
                end
                self:saveSettings()
                updateZoomAmounts()
            end,
        }
    end
    items[#items + 1] = {
        id = "magnifier_button_settings",
        text = _("Magnifier button settings…"),
        callback = function()
            self:showMagnifierButtonSettings(self.getOpenPanelViewer and self:getOpenPanelViewer())
        end,
    }
    if include_slider_settings then
        items[#items + 1] = {
            text = _("Slider settings"),
            callback = function()
                self:showZoomSliderOptions(self.getOpenPanelViewer and self:getOpenPanelViewer())
            end,
        }
    end
    local base_item_count = #items
    updateZoomAmounts = function()
        while #items > base_item_count do
            table.remove(items)
        end
        if self.settings.panel_zoom_mode ~= "in_config" then
            return
        end
        items[#items + 1] = { text = _("Zoom amount"), bold = true, select_enabled = false }
        for _, factor in ipairs({ 1.25, 1.5, 1.75, 2, 3, 4, 5 }) do
            items[#items + 1] = {
                text = tostring(factor) .. "×",
                radio = true,
                checked_func = function()
                    return (self.settings.panel_zoom_factor or 1.5) == factor
                end,
                callback = function()
                    self.settings.panel_zoom_factor = factor
                    self:saveSettings()
                end,
            }
        end
    end
    updateZoomAmounts()
    return items
end

--- Shared gesture choices remain accessible before opening any panel viewer.
--- @param self PanelsPlus
--- @return table[] items
function Menu.panelGestureItems(self)
    return {
        {
            text = _("Long press"),
            checked_func = function()
                return self.settings.panel_gesture ~= "two_finger_tap"
            end,
            radio = true,
            callback = function()
                self:setPanelGesture("hold")
            end,
            help_text = _(
                "A long press on the page opens the panel under it. Panels+ takes over KOReader's long press on comic pages."
            ),
        },
        {
            text = _("Two-finger tap"),
            checked_func = function()
                return self.settings.panel_gesture == "two_finger_tap"
            end,
            radio = true,
            callback = function()
                self:setPanelGesture("two_finger_tap")
            end,
            help_text = _(
                "A tap with two fingers opens the panel under them, and a long press is left to KOReader or other plugins. Needs a multi-touch screen."
            ),
        },
    }
end

--- Advanced controls share the same setters whether entered from the viewer or reader.
function Menu:applyAdvancedSetting(setter, value, key)
    self[setter](self, value)
    local viewer = self.getOpenPanelViewer and self:getOpenPanelViewer()
    if viewer and key then
        viewer[key] = self.settings[key]
    end
    if
        viewer
        and (
            setter == "setSpreadRotationDirection"
            or setter == "setSpreadRotationMode"
            or setter == "setJoinSpreadFold"
        )
    then
        self._panels_plus_spread_options_changed = true
    end
end

--- Build advanced animation controls for either menu entry point.
--- @param self PanelsPlus
--- @return table[] items
function Menu.animationItems(self)
    local items = {}
    local function currentPage(menu)
        -- TouchMenu passes itself to callbacks; keyboard Menu does not.
        local reader_menu = self.ui and self.ui.menu
        local container = reader_menu and reader_menu.menu_container
        menu = menu or (container and container[1])
        return menu and menu.page
    end
    local function preview(page, skip_preview)
        local viewer = self.getOpenPanelViewer and self:getOpenPanelViewer()
        return self.previewSmoothSettings and self:previewSmoothSettings(viewer, page, skip_preview)
    end
    local function toggle(label, key, setter)
        items[#items + 1] = {
            text = _(label),
            checked_func = function()
                return self.settings[key] ~= false
            end,
            callback = function(menu)
                Menu.applyAdvancedSetting(self, setter, self.settings[key] == false, key)
                preview(currentPage(menu))
            end,
        }
    end
    toggle("Animate between panels", "nav_animated_panels", "setNavAnimatedPanels")
    toggle("Animate between pages", "nav_animated_pages", "setNavAnimatedPages")
    toggle("Animate page-to-page transitions", "nav_transition_cross_page", "setNavTransitionCrossPage")
    local function adjustment(label, key, setter, minimum, maximum, step, multiplier, unit)
        items[#items + 1] = {
            text = _(label),
            mandatory_func = function()
                return tostring(math.floor((self.settings[key] or Settings.defaults[key]) * multiplier + 0.5))
                    .. " "
                    .. unit
            end,
            callback = function(menu)
                local UIManager = require("ui/uimanager")
                local page = currentPage(menu)
                UIManager:nextTick(function()
                    local SpinWidget = require("ui/widget/spinwidget")
                    UIManager:show(SpinWidget:new({
                        title_text = _(label),
                        value = math.floor((self.settings[key] or Settings.defaults[key]) * multiplier + 0.5),
                        value_min = minimum,
                        value_max = maximum,
                        value_step = step,
                        default_value = Settings.defaults[key] * multiplier,
                        unit = unit,
                        callback = function(spin)
                            Menu.applyAdvancedSetting(self, setter, spin.value / multiplier, key)
                            preview(page)
                        end,
                        cancel_callback = function()
                            preview(page, true)
                        end,
                    }))
                end)
            end,
        }
    end
    adjustment(
        "Pan animation duration",
        "nav_transition_duration",
        "setNavTransitionDuration",
        150,
        900,
        50,
        1000,
        "ms"
    )
    adjustment("Transition frames", "nav_transition_frames", "setNavTransitionFrames", 1, 60, 1, 1, _("frames"))
    items[#items + 1] = {
        text_func = function()
            return _("Smooth style") .. ": " .. NavEasing.label(self.settings.nav_smooth_style)
        end,
        keep_menu_open = true,
        callback = function(menu)
            local style = NavEasing.next(self.settings.nav_smooth_style)
            Menu.applyAdvancedSetting(self, "setNavSmoothStyle", style, "nav_smooth_style")
            local previewing = preview(currentPage(menu))
            if menu and not previewing then
                menu:updateItems()
            end
        end,
        help_text = _("Cycle CSS timing functions for pan and zoom, or select Classic for the earlier camera pan."),
    }
    items[#items + 1] = {
        text = _("Preview smooth transitions"),
        checked_func = function()
            return self.settings.nav_smooth_preview ~= false
        end,
        callback = function(menu)
            self:setNavSmoothPreview(self.settings.nav_smooth_preview == false)
            if not menu then
                preview(currentPage(), true)
            end
        end,
        help_text = _(
            "After changing Smooth settings, preview the next panel and return here. At the last panel, preview the previous panel instead. A preview needs at least two panels."
        ),
    }
    return items
end

--- Add the plugin's submenu to KOReader's main menu.
---
--- @param menu_items table<string, table> Mutable KOReader menu item table.
function Menu:addToMainMenu(menu_items)
    extendMenuOrder(self.ui and self.ui.document)
    if self.ui and not self.ui.document then
        self.settings = Settings.load()
    end
    local settings_items = {
        {
            text = _("Disable panel focusing"),
            checked_func = function()
                return not self:isEnabled()
            end,
            callback = function()
                self:setEnabled(not self:isEnabled())
                if not self:isEnabled() then
                    self:closePanelViewers()
                end
            end,
            help_text = _("Use KOReader's native panel zoom instead of the Panels+ panel sequence viewer."),
        },
        {
            text = _("Vertical edge gesture"),
            checked_func = function()
                return self.settings.kobo_vertical_gesture ~= false
            end,
            callback = function()
                Menu.applyAdvancedSetting(
                    self,
                    "setKoboVerticalGesture",
                    self.settings.kobo_vertical_gesture == false,
                    "kobo_vertical_gesture"
                )
            end,
            separator = false,
        },
        {
            text = _("Open panels with"),
            sub_item_table = Menu.panelGestureItems(self),
            separator = true,
        },
        {
            text = _("Remember per-document settings"),
            checked_func = function()
                return self.settings.remember_doc_settings ~= false
            end,
            callback = function()
                Menu.applyAdvancedSetting(
                    self,
                    "setRememberDocSettings",
                    self.settings.remember_doc_settings == false,
                    "remember_doc_settings"
                )
            end,
            separator = true,
        },
        {
            text = _("Spread rotation direction"),
            help_text = _(
                'Which way double-page spreads are rotated, in the panel viewer and while reading. The first choice follows "Invert default rotation in portrait mode" in KOReader\'s rotation settings.'
            ),
            sub_item_table = {
                {
                    text = _("Same as KOReader's image viewer"),
                    checked_func = function()
                        return (self.settings.spread_rotation_direction or "auto") == "auto"
                    end,
                    radio = true,
                    callback = function()
                        Menu.applyAdvancedSetting(self, "setSpreadRotationDirection", "auto")
                    end,
                },
                {
                    text = _("Clockwise"),
                    checked_func = function()
                        return (self.settings.spread_rotation_direction or "auto") == "cw"
                    end,
                    radio = true,
                    callback = function()
                        Menu.applyAdvancedSetting(self, "setSpreadRotationDirection", "cw")
                    end,
                },
                {
                    text = _("Counter-clockwise"),
                    checked_func = function()
                        return (self.settings.spread_rotation_direction or "auto") == "ccw"
                    end,
                    radio = true,
                    callback = function()
                        Menu.applyAdvancedSetting(self, "setSpreadRotationDirection", "ccw")
                    end,
                },
            },
        },
        {
            text = NATIVE_TEXT_LABEL,
            font_func = function(size)
                local Font = require("ui/font")
                return Font:getFace("smallinfofont", math.min(size, math.max(12, math.floor(size * 0.6))))
            end,
            checked_func = function()
                return self.settings.prefer_native_text_layer ~= false
            end,
            callback = function()
                Menu.applyAdvancedSetting(
                    self,
                    "setPreferNativeTextLayer",
                    self.settings.prefer_native_text_layer == false,
                    "prefer_native_text_layer"
                )
            end,
            help_text = NATIVE_TEXT_LABEL
                .. "\n\n"
                .. _(
                    "Use a word from the document's own text layer when it covers the pressed position. Otherwise, try KOReader's word detection and Panels+ text recognition."
                ),
        },
        {
            text = _("Pre-render next panel"),
            checked_func = function()
                return self.settings.panel_prerender ~= false
            end,
            callback = function()
                Menu.applyAdvancedSetting(
                    self,
                    "setPanelPrerender",
                    self.settings.panel_prerender == false,
                    "panel_prerender"
                )
            end,
            separator = true,
        },
        {
            text = _("Animation"),
            panels_plus_section = "animation",
            sub_item_table = Menu.animationItems(self),
            separator = true,
        },
        {
            text = _("Zoom settings"),
            sub_item_table = Menu.panelZoomItems(self),
        },
        {
            text = _("Debug logging"),
            checked_func = function()
                return self.settings.debug_mode == true
            end,
            callback = function()
                self:setDebugMode(not self.settings.debug_mode)
            end,
            help_text = _(
                "Write panel detection, render timings, and memory usage to KOReader's log. Useful for diagnosing slowness or crashes, otherwise leave off."
            ),
        },
    }
    local function viewer()
        return self.getOpenPanelViewer and self:getOpenPanelViewer() or nil
    end
    local function toggle(label, key, setter, default_on)
        return {
            text = _(label),
            checked_func = function()
                return default_on and self.settings[key] ~= false or not default_on and self.settings[key] == true
            end,
            callback = function()
                local enabled = default_on and self.settings[key] == false
                    or not default_on and self.settings[key] ~= true
                Menu.applyAdvancedSetting(self, setter, enabled, key)
            end,
        }
    end
    local rotation = { text = _("Rotate spreads"), sub_item_table = {} }
    for _, choice in ipairs({
        { "off", _("Off") },
        { "viewer", _("Panel viewer") },
        { "reading", _("Reading") },
        { "both", _("Panel viewer and reading") },
    }) do
        local mode, label = choice[1], choice[2]
        rotation.sub_item_table[#rotation.sub_item_table + 1] = {
            text = label,
            radio = true,
            checked_func = function()
                return DoubleSpread.rotationMode(self.settings) == mode
            end,
            callback = function()
                Menu.applyAdvancedSetting(self, "setSpreadRotationMode", mode)
            end,
        }
    end
    local toggle_panel = settings_items[1]
    toggle_panel.text = nil
    toggle_panel.text_func = function()
        if viewer() then
            return _("Close Panels+")
        end
        return self:isEnabled() and _("Disable Panels+") or _("Enable Panels+")
    end
    toggle_panel.callback = function()
        if viewer() then
            self:closePanelViewers()
        else
            self:setEnabled(not self:isEnabled())
        end
    end
    toggle_panel.checked_func = nil
    toggle_panel.separator = true
    settings_items[4].separator = nil
    settings_items[7].separator = nil
    settings_items[8].separator = nil
    menu_items.panels_plus_tab = { text = _("Panels+"), icon = tab_icon }
    menu_items.panels_plus_toggle = toggle_panel
    menu_items.panels_plus_animation = settings_items[8]
    menu_items.panels_plus_animation.text = _("Transitions & Animations")
    menu_items.panels_plus_zoom = settings_items[9]
    menu_items.panels_plus_zoom.text = _("Zoom")
    menu_items.panels_plus_zoom.sub_item_table = Menu.panelZoomItems(self, true, true)
    menu_items.panels_plus_ocr = {
        text = _("OCR"),
        sub_item_table = {
            {
                text = _("Select OCR model"),
                callback = function()
                    self:showOcrLanguageMenu(viewer())
                end,
            },
            toggle("Touch & hold text selection", "hold_text_selection", "setHoldTextSelection", true),
        },
    }
    menu_items.panels_plus_persistence = { text = _("Persistence"), sub_item_table = { settings_items[4] } }
    menu_items.panels_plus_gestures = {
        text = _("Gestures"),
        sub_item_table = {
            settings_items[3],
            settings_items[2],
            toggle("Tap screen sides to navigate", "tap_navigation", "setTapNavigation", false),
            toggle("Swipe to navigate", "swipe_navigation", "setSwipeNavigation", true),
            toggle("Invert tap direction", "invert_taps", "setInvertTaps", false),
            toggle("Invert panel swipe direction", "invert_swipe", "setInvertSwipe", false),
        },
    }
    settings_items[3].separator = nil
    menu_items.panels_plus_settings = {
        text = _("Settings"),
        panels_plus_menu = true,
        sub_item_table = {
            settings_items[6],
            rotation,
            settings_items[5],
            toggle("Remove spread fold line", "join_spread_fold", "setJoinSpreadFold", true),
            {
                text = _("Panel refresh…"),
                callback = function()
                    self:showPanelRefreshSettings(viewer())
                end,
            },
        },
    }
    menu_items.panels_plus_advanced = {
        text = _("Advanced"),
        sub_item_table = { settings_items[7], settings_items[10] },
        separator = true,
    }
    menu_items.panels_plus_updates = {
        text_func = function()
            return "\xEE\xB6\xAE  " .. Updates.releasesText()
        end,
        sub_item_table = {
            {
                text = _("Stable Builds"),
                sub_item_table = {
                    { text = _("Check for a stable update"), callback = Updates.check },
                    { text = _("Return to stable…"), callback = Updates.resetStable },
                    {
                        text = _("Update alerts on wake"),
                        enabled = false,
                        checked_func = function()
                            return false
                        end,
                    },
                    { text = _("Browse stable versions…"), callback = Updates.browseStable },
                },
            },
            {
                text = _("Nightly Builds"),
                sub_item_table = {
                    { text = _("Check latest nightly"), callback = Updates.checkDevelopment },
                    { text_func = Updates.branchText, callback = Updates.chooseBranch, keep_menu_open = true },
                    { text = _("Earlier nightly releases…"), callback = Updates.browseEarlierNightlies },
                },
                separator = true,
            },
            { text = _("Read the changelog"), callback = Updates.showChangelog },
        },
    }
    menu_items.panels_plus_about = {
        text = _("About"),
        callback = function()
            local meta = dofile((debug.getinfo(1, "S").source:match("^@(.+/)") or "src/") .. "../_meta.lua")
            require("ui/uimanager"):show(require("ui/widget/infomessage"):new({
                text = meta.fullname .. " " .. meta.version .. "\n" .. meta.author .. "\n\n" .. meta.description,
            }))
        end,
    }
    for id, glyph in pairs({
        panels_plus_animation = "\xEE\xB3\x97", -- animation
        panels_plus_zoom = "\xEE\xA9\x8B", -- magnify-plus
        panels_plus_ocr = "\xEE\xB6\xA9", -- scanner
        panels_plus_persistence = "\xEE\xA2\x92", -- content-save
        panels_plus_gestures = "\xEE\xB8\xBF", -- gesture-tap
        panels_plus_settings = "\xEF\x80\x93", -- cog
        panels_plus_advanced = "\xEF\x82\x85", -- cogs
    }) do
        menu_items[id].text = glyph .. "  " .. menu_items[id].text
    end
end

return Menu
