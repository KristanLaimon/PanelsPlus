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
        local engine = adapter.provider(self.reader_ui, settings.magnifier_provider)
        local external = engine ~= nil
        if not engine then
            engine = require("src._magnifierbubble")
        end
        local ok, bubble = pcall(adapter.makeBubble, self, rect, engine)
        if external and (not ok or not bubble) then
            engine = require("src._magnifierbubble")
            ok, bubble = pcall(adapter.makeBubble, self, rect, engine)
        end
        if ok and bubble then
            self._magnifier_bubble = bubble
            self._magnifier_last_selection = rect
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
        local factor = math.max(1, math.min(viewport_w / rect.w, viewport_h / rect.h))
        self._magnifier_last_selection = rect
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
end
