-- Magnifier: long-press a fixed-layout page to magnify the spot under the finger.

local Device = require("device")
local Dispatcher = require("dispatcher")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local Button = require("magnifier_button")
local Engine = require("magnifier_engine")
local ImageViewerMagnifier = require("magnifier_imageviewer")
local Zoom = require("magnifier_zoom")

local Screen = Device.screen
local ACTION_NAMES = { "magnifier_show", "magnifier_toggle", "magnifier_zoom" }

-- One failing cleanup step must not stop the others or break closing the book.
local function safe(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        logger.warn("Magnifier: cleanup failed:", err)
    end
end

local Magnifier = WidgetContainer:extend{
    name = "magnifier",
    is_doc_only = true,
}

function Magnifier:init()
    self.enabled = G_reader_settings:nilOrTrue("magnifier_enabled")
    self._persistent = false
end

function Magnifier:zoom()
    return Zoom.current()
end

function Magnifier:setEnabled(enabled)
    self.enabled = enabled == true
    G_reader_settings:saveSetting("magnifier_enabled", self.enabled)
    if not self.enabled then
        self._persistent = false
        pcall(Engine.finish, self.ui)
    end
    self:updateButton()
end

function Magnifier:dialogRange(dialog)
    local bottom = dialog and dialog[1]
    if not (bottom and bottom.contentRange) then
        return nil
    end
    local ok, range = pcall(bottom.contentRange, bottom)
    return ok and range or nil
end

function Magnifier:showButton(dialog)
    self:hideButton()
    if not dialog then
        return
    end
    local assets = self.path and (self.path .. "/assets")
    if not assets then
        return
    end
    local plugin = self
    local button = Button:new{
        assets_dir = assets,
        zoom = self:zoom(),
        zooms = Zoom.list(),
        on_edit = function(index, current)
            plugin:editZoom(index, current)
        end,
        on_toggle = function()
            plugin:setEnabled(not plugin.enabled)
        end,
        on_zoom = function(value)
            plugin:setZoom(value)
        end,
        on_repaint = function(region)
            UIManager:setDirty("all", function()
                return "ui", region
            end)
        end,
    }
    button:setOn(self.enabled)
    self._button = button
    self._dialog = dialog
    dialog._magnifier_button = button
    local range = self:dialogRange(dialog)
    if range then
        button:place(range)
    end
    -- A window of its own would outlive the menu and block reader gestures.
    if not dialog._magnifier_hooked then
        dialog._magnifier_hooked = true
        local orig_update = dialog.update
        dialog.update = function(this, ...)
            local ret = orig_update(this, ...)
            plugin:placeButton(this)
            return ret
        end
        local orig_paint = dialog.paintTo
        dialog.paintTo = function(this, bb, x, y, ...)
            orig_paint(this, bb, x, y, ...)
            local btn = this._magnifier_button
            if btn then
                pcall(btn.paintTo, btn, bb)
            end
        end
        local orig_handle = dialog.handleEvent
        dialog.handleEvent = function(this, event)
            if event and event.handler == "onGesture" then
                local btn = this._magnifier_button
                if btn then
                    local ok, consumed = pcall(btn.onGesture, btn, event.args[1])
                    if ok and consumed then
                        return true
                    end
                end
            end
            return orig_handle(this, event)
        end
        local orig_close = dialog.onCloseWidget
        dialog.onCloseWidget = function(this, ...)
            if plugin._dialog == this then
                plugin:hideButton()
            end
            return orig_close(this, ...)
        end
    end
    UIManager:setDirty(dialog, "ui", button:region())
end

function Magnifier:placeButton(dialog)
    local button = self._button
    dialog = dialog or self._dialog
    if not (button and dialog) then
        return
    end
    if self._dialog and self._dialog ~= dialog then
        return
    end
    local range = self:dialogRange(dialog)
    if not range then
        return
    end
    local old = button:region()
    if not button:place(range) then
        return
    end
    local new = button:region()
    -- The old spot needs the page painted back, not just the button moved.
    UIManager:setDirty("all", function()
        return "ui", old:combine(new)
    end)
end

function Magnifier:updateButton()
    local button = self._button
    if not button then
        return
    end
    button:setOn(self.enabled)
    button:setZoom(self:zoom())
    local dialog = self._dialog
    if dialog then
        UIManager:setDirty(dialog, "ui", button:region())
    end
end

function Magnifier:hideButton()
    local dialog = self._dialog
    local button = self._button
    self._button = nil
    self._dialog = nil
    if dialog then
        dialog._magnifier_button = nil
    end
    if not button then
        return
    end
    local region = button:region()
    pcall(button.free, button)
    -- The page under the old circle must be painted and refreshed again.
    UIManager:setDirty("all", function()
        return "partial", region
    end)
end

-- The bottom menu is a full-screen dialog; the button must live inside it.
function Magnifier:installMenuButton()
    if not Device:isTouchDevice() then
        return
    end
    local config = self.ui and self.ui.config
    if not (config and config.onShowConfigMenu) then
        return
    end
    if config._magnifier_wrapped then
        return
    end
    config._magnifier_wrapped = true
    local plugin = self
    local orig_show = config.onShowConfigMenu
    config.onShowConfigMenu = function(this, ...)
        local ret = orig_show(this, ...)
        plugin:showButton(this.config_dialog)
        return ret
    end
end

-- The action list is per process, so it is offered only while a book is open.
function Magnifier:registerActions()
    Dispatcher:registerAction("magnifier_show", {
        category = "arg",
        event = "MagnifierShow",
        title = _("Magnifier: show bubble"),
        paging = true,
    })
    Dispatcher:registerAction("magnifier_toggle", {
        category = "none",
        event = "MagnifierToggle",
        title = _("Magnifier: on/off"),
        paging = true,
    })
    self:registerZoomAction()
end

-- Dispatcher keeps the first registration, so the old one is removed first.
function Magnifier:registerZoomAction()
    local zooms = Zoom.list()
    local labels = {}
    for i = 1, #zooms do
        labels[i] = string.format("%g×", zooms[i])
    end
    Dispatcher:removeAction("magnifier_zoom")
    Dispatcher:registerAction("magnifier_zoom", {
        category = "string",
        event = "MagnifierSetZoom",
        title = _("Magnifier: zoom"),
        args = zooms,
        toggle = labels,
        paging = true,
    })
end

function Magnifier:unregisterActions()
    for i = 1, #ACTION_NAMES do
        Dispatcher:removeAction(ACTION_NAMES[i])
    end
end

function Magnifier:onMagnifierToggle()
    self:setEnabled(not self.enabled)
    UIManager:show(Notification:new{
        text = self.enabled and _("Magnifier: on") or _("Magnifier: off"),
        timeout = 2,
    })
    return true
end

function Magnifier:setZoom(value)
    local zoom = Zoom.normalize(value)
    if not zoom then
        return false
    end
    G_reader_settings:saveSetting("magnifier_zoom", zoom)
    local button = self._button
    if button then
        button:setZoom(zoom)
        local dialog = self._dialog
        if dialog then
            UIManager:setDirty(dialog, "ui", button:region())
        end
    end
    return true
end

-- A slot's new level; the chip that was selected stays selected.
function Magnifier:setZoomSlot(index, value)
    local old = Zoom.list()[index]
    if not Zoom.setSlot(index, value) then
        return false
    end
    if old and self:zoom() == old then
        G_reader_settings:saveSetting("magnifier_zoom", Zoom.list()[index])
    end
    local button = self._button
    if button then
        button:setZooms(Zoom.list())
        button:setZoom(self:zoom())
        local dialog = self._dialog
        if dialog then
            UIManager:setDirty(dialog, "ui", button:region())
        end
    end
    self:registerZoomAction()
    return true
end

function Magnifier:editZoom(index, current)
    local InputDialog = require("ui/widget/inputdialog")
    local plugin = self
    local dialog
    local function apply(value)
        UIManager:close(dialog)
        plugin:setZoomSlot(index, value)
    end
    dialog = InputDialog:new{
        title = _("Zoom level"),
        description = string.format(_("A number from %g to %g, for example 1.5"),
            Zoom.MIN, Zoom.MAX),
        input = string.format("%g", current or Zoom.DEFAULTS[index]),
        input_type = "number",
        buttons = {{
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                end,
            },
            {
                text = _("Default"),
                callback = function()
                    apply(Zoom.DEFAULTS[index])
                end,
            },
            {
                text = _("Save"),
                is_enter_default = true,
                callback = function()
                    local value = Zoom.normalize(dialog:getInputText())
                    if not value then
                        UIManager:show(Notification:new{
                            text = string.format(
                                _("Enter a number from %g to %g"),
                                Zoom.MIN, Zoom.MAX),
                            timeout = 2,
                        })
                        return
                    end
                    apply(value)
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Magnifier:onMagnifierSetZoom(value)
    if not self:setZoom(value) then
        return true
    end
    UIManager:show(Notification:new{
        text = string.format(_("Magnifier zoom: %s×"), tostring(self:zoom())),
        timeout = 2,
    })
    return true
end

-- A hold gesture keeps feeding hold_pan/release; any other starts a magnifier that
-- a tap dismisses, or is toggled off by the same action.
function Magnifier:onMagnifierShow(ges)
    local ui = self.ui
    if not (ui and ui.paging) then
        return true
    end
    if not readerOnTop(ui) then
        return true
    end
    local is_hold = ges and ges.ges == "hold"
    if ges and ges.pos then
        self._persistent = false
        pcall(Engine.finish, ui)
        local ok, shown = pcall(Engine.start, ui, ges.pos)
        if ok and shown then
            if is_hold then
                self._owns_hold = true
            else
                self._persistent = true
            end
        end
        return true
    end
    if self._persistent and Engine.active(ui) then
        self._persistent = false
        pcall(Engine.finish, ui)
        return true
    end
    local pos = { x = Screen:getWidth() / 2, y = Screen:getHeight() / 2 }
    local ok, shown = pcall(Engine.start, ui, pos)
    if ok and shown then
        self._persistent = true
    end
    return true
end

function Magnifier:onReaderReady()
    pcall(ImageViewerMagnifier.install, self)
    if not (self.ui and self.ui.paging) then
        return
    end
    self:registerActions()
    pcall(Engine.install, self.ui)
    self:wrapHighlight()
    self:installMenuButton()
end

-- The magnifier owns only holds the reader itself receives; a viewer on top is not ours.
local function readerOnTop(ui)
    return ui ~= nil and UIManager:getTopmostVisibleWidget() == ui
end

-- The instance methods the touch zones call; the plugin's press is the outer one.
function Magnifier:wrapHighlight()
    local hl = self.ui and self.ui.highlight
    if not (hl and self.ui.paging) then
        return
    end
    if hl._magnifier_wrapped then
        return
    end
    hl._magnifier_wrapped = true
    local plugin = self
    local orig_hold = hl.onHold
    hl.onHold = function(this, arg, ges)
        plugin._owns_hold = false
        if not readerOnTop(plugin.ui) then
            return orig_hold(this, arg, ges)
        end
        if plugin.enabled and ges and ges.pos then
            this:clear()
            plugin._persistent = false
            local ok, shown = pcall(Engine.start, plugin.ui, ges.pos)
            if ok and shown then
                plugin._owns_hold = true
                return true
            end
        end
        return orig_hold(this, arg, ges)
    end
    local orig_pan = hl.onHoldPan
    hl.onHoldPan = function(this, arg, ges)
        if Engine.active(plugin.ui) then
            pcall(Engine.pan, plugin.ui, ges)
            return true
        end
        return orig_pan(this, arg, ges)
    end
    local orig_release = hl.onHoldRelease
    -- A hold the magnifier took never reached KOReader, so its release is ours too.
    hl.onHoldRelease = function(this, ...)
        local owned = plugin._owns_hold
        plugin._owns_hold = false
        plugin._persistent = false
        pcall(Engine.finish, plugin.ui)
        if owned then
            return true
        end
        return orig_release(this, ...)
    end
    -- A magnifier started without a finger has no release to end it; a tap does.
    local orig_tap = hl.onTap
    hl.onTap = function(this, arg, ges)
        if plugin._persistent and Engine.active(plugin.ui) then
            plugin._persistent = false
            pcall(Engine.finish, plugin.ui)
            return true
        end
        return orig_tap(this, arg, ges)
    end
end

-- A page turn ends a finger-held magnifier and a persistent one alike.
-- Not consumed: PageUpdate is a notification other reader modules still need.
function Magnifier:onPageUpdate()
    if self._persistent or Engine.active(self.ui) then
        self._persistent = false
        pcall(Engine.finish, self.ui)
    end
end

function Magnifier:cleanup()
    safe(self.hideButton, self)
    safe(self.unregisterActions, self)
    safe(Engine.close, self.ui and self.ui._magnifier_state)
end

function Magnifier:onCloseWidget()
    self:cleanup()
end

function Magnifier:onCloseDocument()
    self:cleanup()
end

return Magnifier
