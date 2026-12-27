-- Panel-local selection and magnification. Coordinates are display pixels.
local Device = require("device")
local UIManager = require("ui/uimanager")
local Tracker = require("src._contacttracker")
local Screen = Device.screen

return function(PanelViewer)
    function PanelViewer:isMagnifierActive()
        local settings = self.panel_refresh_settings or self.panel_zoom_settings or {}
        return settings.panel_zoom_mode == "magnifier" and settings.magnifier_enabled ~= false
    end

    function PanelViewer:syncMagnifierMode()
        if self:isMagnifierActive() then
            self.disable_double_tap = false
        else
            -- Keep this explicit: UIManager restores the topmost explicit
            -- setting after closing a dialog, otherwise the reader beneath us
            -- may re-enable double taps and delay panel navigation taps.
            self.disable_double_tap = true
            self._magnifier_selection, self._magnifier_target = nil, nil
            if self._magnifier_animation then
                UIManager:unschedule(self._magnifier_animation)
                self._magnifier_animation = nil
            end
            self:clearMagnifierBubble()
        end
        if Device.input and UIManager.getTopmostVisibleWidget and UIManager:getTopmostVisibleWidget() == self then
            Device.input.disable_double_tap = self.disable_double_tap ~= false
        end
    end

    function PanelViewer:beginMagnifierTracking()
        if self._magnifier_tracker then
            return
        end
        self._magnifier_tracker = Tracker.attach(Device.input, function(kind, a, b)
            if kind == "start" or kind == "move" then
                local target = {
                    x = math.min(a.x, b.x),
                    y = math.min(a.y, b.y),
                    w = math.abs(a.x - b.x),
                    h = math.abs(a.y - b.y),
                }
                self._magnifier_target = target
                if kind == "start" then
                    self._magnifier_animation_step = 1
                    local function animate()
                        if not self._magnifier_target or self._panels_plus_closed then
                            self._magnifier_animation = nil
                            return
                        end
                        local step = self._magnifier_animation_step
                        local factor = math.min(1, step / 4)
                        local r = self._magnifier_target
                        self._magnifier_selection = {
                            x = r.x + r.w * (1 - factor) / 2,
                            y = r.y + r.h * (1 - factor) / 2,
                            w = r.w * factor,
                            h = r.h * factor,
                        }
                        UIManager:setDirty(self, "ui")
                        if step < 4 then
                            self._magnifier_animation_step = step + 1
                            UIManager:scheduleIn(0.04, self._magnifier_animation)
                        else
                            self._magnifier_animation = nil
                        end
                    end
                    self._magnifier_animation = animate
                    animate()
                elseif not self._magnifier_animation then
                    self._magnifier_selection = target
                    UIManager:setDirty(self, "ui")
                end
            elseif kind == "finish" then
                local rect = self._magnifier_target
                self._magnifier_target, self._magnifier_selection = nil, nil
                if self._magnifier_animation then
                    UIManager:unschedule(self._magnifier_animation)
                    self._magnifier_animation = nil
                end
                UIManager:setDirty(self, "ui")
                if rect then
                    local image = self._image_wg
                    UIManager:nextTick(function()
                        if
                            not self._panels_plus_closed
                            and self._image_wg == image
                            and UIManager:getTopmostVisibleWidget() == self
                        then
                            self:zoomMagnifierSelection(rect)
                        end
                    end)
                end
            else
                self._magnifier_target, self._magnifier_selection = nil, nil
                if self._magnifier_animation then
                    UIManager:unschedule(self._magnifier_animation)
                    self._magnifier_animation = nil
                end
                UIManager:setDirty(self, "ui")
            end
        end, function()
            return self:isMagnifierActive()
                and not self._panels_plus_closed
                and not self.buttons_visible
                and not self._zoom_slider_positioning
                and not self._magnifier_positioning
                and not self._panels_plus_transition_active
                and UIManager:getTopmostVisibleWidget() == self
        end)
    end

    function PanelViewer:clearMagnifierBubble()
        local bubble = self._magnifier_bubble
        self._magnifier_bubble = nil
        if bubble and bubble.tile then
            bubble.tile:free()
        end
    end

    function PanelViewer:zoomMagnifierSelection(rect)
        self:clearMagnifierBubble()
        local settings = self.panel_refresh_settings or {}
        local adapter = require("src.plugins-support.magnifier")
        local engine, plugin = adapter.provider(self.reader_ui, settings.magnifier_provider)
        local function native()
            return require("src._magnifierbubble"),
                {
                    zoom = function()
                        return math.max(1, math.min(8, tonumber(settings.magnifier_zoom) or 3))
                    end,
                }
        end
        local external = engine ~= nil
        if not engine then
            engine, plugin = native()
        end
        local ok, bubble = pcall(adapter.makeBubble, self, rect, engine, plugin)
        if external and (not ok or not bubble) then
            engine, plugin = native()
            ok, bubble = pcall(adapter.makeBubble, self, rect, engine, plugin)
        end
        if ok and bubble then
            self._magnifier_bubble = bubble
            UIManager:setDirty(self, "ui")
            return true
        end
        local image = self._image_wg
        if not image or not image.dimen then
            return false
        end
        local minimum = Screen:scaleBySize(12)
        if rect.w < minimum or rect.h < minimum then
            return false
        end
        image:getSize()
        local width, height = image:getCurrentWidth(), image:getCurrentHeight()
        if not width or not height or width <= 0 or height <= 0 then
            return false
        end
        local center_x, center_y = rect.x + rect.w / 2, rect.y + rect.h / 2
        self:rememberZoomView()
        self._center_x_ratio = math.max(0, math.min(1, (center_x - image.dimen.x + (image._offset_x or 0)) / width))
        self._center_y_ratio = math.max(0, math.min(1, (center_y - image.dimen.y + (image._offset_y or 0)) / height))
        local viewport_w, viewport_h = self:getPanelViewportSize()
        local factor =
            math.max(1, math.min(8, tonumber(settings.magnifier_zoom) or 3, viewport_w / rect.w, viewport_h / rect.h))
        self:onZoomIn(factor - 1)
        return true
    end

    function PanelViewer:paintMagnifierSelection(bb)
        local bubble = self._magnifier_bubble
        if bubble then
            local blit = require("ffi/blitbuffer")
            bubble.engine.paintTile(
                bb,
                0,
                0,
                bubble.tile,
                bubble.box,
                Screen.night_mode == true,
                Screen.sw_dithering,
                Screen.night_mode and blit.COLOR_WHITE or blit.COLOR_BLACK
            )
        end
        local rect = self._magnifier_selection
        if not rect then
            return
        end
        local color = require("ffi/blitbuffer").COLOR_BLACK
        local x, y = math.floor(rect.x), math.floor(rect.y)
        local w, h = math.max(1, math.floor(rect.w)), math.max(1, math.floor(rect.h))
        local line = math.max(1, Screen:scaleBySize(2))
        bb:paintRect(x, y, w, line, color)
        bb:paintRect(x, y + h - line, w, line, color)
        bb:paintRect(x, y, line, h, color)
        bb:paintRect(x + w - line, y, line, h, color)
    end
    function PanelViewer:startMagnifierPositioning(return_callback, resize)
        local width, height = self:getPanelViewportSize()
        local rect = self._magnifier_button_rect or { x = width - 80, y = height / 2, w = 56, h = 56 }
        local settings = self.panel_refresh_settings or {}
        self._magnifier_positioning = {
            x = settings.magnifier_button_x or rect.x / math.max(1, width - rect.w),
            y = settings.magnifier_button_y or rect.y / math.max(1, height - rect.h),
            viewport_w = width,
            viewport_h = height,
            width = rect.w,
            height = rect.h,
            resize = resize,
            buttons_visible = self.buttons_visible,
            with_title_bar = self.with_title_bar,
            fullscreen = self.fullscreen,
            progress_bar_visible = self.progress_bar_visible,
            key_events = self.key_events,
            return_callback = return_callback,
        }
        self.key_events = {}
        self.buttons_visible, self.with_title_bar, self.fullscreen, self.progress_bar_visible =
            false, false, true, false
        self:update()
    end

    function PanelViewer:finishMagnifierPositioning(save)
        local p = self._magnifier_positioning
        if not p then
            return
        end
        if save then
            local settings = self.panel_refresh_settings
            settings.magnifier_button_x, settings.magnifier_button_y = p.x, p.y
            if p.resize then
                settings.magnifier_button_size = p.width / math.min(p.viewport_w, p.viewport_h)
            end
            if self.panel_zoom_save_callback then
                self.panel_zoom_save_callback()
            end
        end
        self._magnifier_positioning = nil
        self.buttons_visible, self.with_title_bar = p.buttons_visible, p.with_title_bar
        self.fullscreen, self.progress_bar_visible, self.key_events = p.fullscreen, p.progress_bar_visible, p.key_events
        self:update()
        if p.return_callback then
            p.return_callback()
        end
    end

    function PanelViewer:paintMagnifierButton(bb)
        local p = self._magnifier_positioning
        local settings = self.panel_refresh_settings or {}
        self._magnifier_button_rect = nil
        if
            not p
            and (
                not self.buttons_visible
                or settings.panel_zoom_mode ~= "magnifier"
                or settings.magnifier_button_enabled == false
            )
        then
            return
        end
        local width, height = self:getPanelViewportSize()
        if p then
            width, height = p.viewport_w, p.viewport_h
        end
        local size = p and p.width
            or (settings.magnifier_button_size and settings.magnifier_button_size * math.min(width, height))
            or Screen:scaleBySize(56)
        size = math.max(1, math.floor(math.min(size, width, height)))
        local x = math.floor((p and p.x or settings.magnifier_button_x or 0.85) * math.max(0, width - size))
        local y = math.floor((p and p.y or settings.magnifier_button_y or 0.5) * math.max(0, height - size))
        self._magnifier_button_rect = { x = x, y = y, w = size, h = size }
        local blit = require("ffi/blitbuffer")
        local active = settings.magnifier_enabled ~= false
        bb:paintRoundedRect(x, y, size, size, blit.COLOR_BLACK, math.floor(size / 2))
        local border = math.max(1, Screen:scaleBySize(2))
        bb:paintRoundedRect(
            x + border,
            y + border,
            size - border * 2,
            size - border * 2,
            blit.COLOR_WHITE,
            math.floor(size / 2)
        )
        if self.magnifier_icon_path then
            local icon_size = math.max(1, math.floor(size * 0.6))
            if not self._magnifier_icon or self._magnifier_icon_size ~= icon_size then
                if self._magnifier_icon then
                    self._magnifier_icon:free()
                end
                self._magnifier_icon = require("ui/widget/imagewidget"):new({
                    file = self.magnifier_icon_path,
                    width = icon_size,
                    height = icon_size,
                    alpha = true,
                })
                self._magnifier_icon_size = icon_size
            end
            self._magnifier_icon:paintTo(
                bb,
                x + math.floor((size - icon_size) / 2),
                y + math.floor((size - icon_size) / 2)
            )
        end
        if active then
            bb:paintRect(
                x + math.floor(size * 0.35),
                y + math.floor(size * 0.83),
                math.floor(size * 0.3),
                border,
                blit.COLOR_BLACK
            )
        end
    end
end
