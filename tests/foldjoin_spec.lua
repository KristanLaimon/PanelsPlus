--[[
Panels+
File: tests/foldjoin_spec.lua
Name: Fold join specs
Description: Verifies detection and removal of the black strip between the two halves of a double-page spread.
Author: KristanLaimon
Year: 2026
Copyright (c) 2026 KristanLaimon
License: MIT; see the repository LICENSE file.
SPDX-License-Identifier: MIT
]]
--- Specs for `src/_foldjoin.lua` and its use in the collector and the viewer.

local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert

local FoldJoin = require("src._foldjoin")
local PanelCollector = require("src._panelcollector")
local PanelViewer = require("src._panelviewer")
local Settings = require("src._settings")

--- Sampler for a light page with dark columns `x0..x1`.
local function pageWithBand(x0, x1, noise_every)
    return function(x, y)
        if x >= x0 and x <= x1 then
            if noise_every and y % noise_every == 0 then
                return 230
            end
            return 5
        end
        return 240
    end
end

--- Like `pageWithBand`, with half-dark columns at the strip's edges.
local function pageWithBlurredBand(x0, x1, blur_left, blur_right)
    return function(x, y)
        if x >= x0 and x <= x1 then
            return 5
        elseif (x < x0 and x >= x0 - blur_left) or (x > x1 and x <= x1 + blur_right) then
            return 110
        end
        return 240
    end
end

--- Fake bitmap backed by a sampler.
local function bitmap(width, height, sample)
    return {
        getWidth = function()
            return width
        end,
        getHeight = function()
            return height
        end,
        getType = function()
            return 1
        end,
        getPixel = function(_, x, y)
            return {
                getColor8 = function()
                    return { a = sample(x, y) }
                end,
            }
        end,
    }
end

describe("FoldJoin.findBand", function()
    it("finds a full-height black strip at the centre", function()
        local x0, x1 = FoldJoin.findBand(1000, 400, pageWithBand(490, 510))

        assert.equals(490, x0)
        assert.equals(510, x1)
    end)

    it("accepts a strip slightly off centre and a few light pixels in it", function()
        local x0, x1 = FoldJoin.findBand(1000, 400, pageWithBand(500, 515, 100))

        assert.equals(500, x0)
        assert.equals(515, x1)
    end)

    it("returns nothing for a page without a strip", function()
        assert.is_nil(FoldJoin.findBand(1000, 400, function()
            return 240
        end))
    end)

    it("returns nothing for dark artwork that runs across the fold", function()
        assert.is_nil(FoldJoin.findBand(1000, 400, function()
            return 5
        end))
        assert.is_nil(FoldJoin.findBand(1000, 400, pageWithBand(400, 600)))
    end)

    it("returns nothing for a strip away from the centre", function()
        assert.is_nil(FoldJoin.findBand(1000, 400, pageWithBand(300, 320)))
    end)

    it("looks where the caller says the fold is, for a panel that is not centred on it", function()
        local x0, x1 = FoldJoin.findBand(1000, 400, pageWithBand(300, 320), { centre = 310, reach = 30, max_band = 40 })

        assert.equals(300, x0)
        assert.equals(320, x1)
    end)
end)

describe("FoldJoin coordinate mapping", function()
    -- 2% removed and the joined halves centred, so 1% padding at each end.
    local fold = { u0 = 0.49, u1 = 0.51, pad = 0.01 }

    it("maps positions in the joined image back to the source", function()
        assert.near(0.245, FoldJoin.toSourceU(0.255, fold), 0.0001)
        assert.near(0.755, FoldJoin.toSourceU(0.745, fold), 0.0001)
        assert.near(0, FoldJoin.toSourceU(0.005, fold), 0.0001)
        assert.near(1, FoldJoin.toSourceU(0.999, fold), 0.0001)
    end)

    it("maps source positions to the joined image", function()
        assert.near(0.255, FoldJoin.toJoinedU(0.245, fold), 0.0001)
        assert.near(0.745, FoldJoin.toJoinedU(0.755, fold), 0.0001)
        assert.near(0.5, FoldJoin.toJoinedU(0.5, fold), 0.0001)
    end)

    it("changes nothing without a fold", function()
        assert.equals(0.3, FoldJoin.toSourceU(0.3, nil))
        assert.equals(0.3, FoldJoin.toJoinedU(0.3, nil))
    end)
end)

describe("FoldJoin.joinBitmap", function()
    it("keeps the bitmap's size, so the viewer does not rescale it", function()
        local joined, fold = FoldJoin.joinBitmap(bitmap(1000, 400, pageWithBand(490, 510)))

        assert.equals(1000, joined.w)
        assert.equals(400, joined.h)
        assert.near(0.49, fold.u0, 0.0001)
        assert.near(0.511, fold.u1, 0.0001)
        assert.near(0.01, fold.pad, 0.0001)
    end)

    it("also removes the half-dark columns at the strip's edges", function()
        local _, fold = FoldJoin.joinBitmap(bitmap(1000, 400, pageWithBlurredBand(490, 510, 2, 1)))

        assert.near(0.488, fold.u0, 0.0001)
        assert.near(0.512, fold.u1, 0.0001)
    end)

    it("keeps the edge trim inside the widest strip it may remove", function()
        -- A 40 px strip is the limit for a 1000 px image, so its blurred edges stay.
        local _, fold = FoldJoin.joinBitmap(bitmap(1000, 400, pageWithBlurredBand(480, 519, 2, 2)))

        assert.near(0.48, fold.u0, 0.0001)
        assert.near(0.52, fold.u1, 0.0001)
    end)

    it("returns nothing when there is no strip", function()
        assert.is_nil(FoldJoin.joinBitmap(bitmap(1000, 400, function()
            return 240
        end)))
    end)
end)

describe("Fold join in the panel collector", function()
    local function spreadDocument()
        return {
            getPageDimensions = function()
                return { w = 1600, h = 1000 }
            end,
            drawPagePart = function()
                return bitmap(1000, 400, pageWithBand(490, 510)), false
            end,
        }
    end

    it("joins the whole-spread image and records the fold", function()
        local settings = Settings.withDefaults({ auto_rotate_double_pages = false })
        local images = PanelCollector.buildImages(
            { document = spreadDocument() },
            1,
            { { x = 0, y = 0, w = 1600, h = 1000 } },
            settings
        )

        local image = images[1]()

        assert.equals(1000, image.w)
        assert.is_not_nil(images.folds[1])
    end)

    it("refreshes padded panel images when night mode or document inversion changes, preserving zoom", function()
        local Blitbuffer = require("ffi/blitbuffer")
        local screen = require("device").screen
        local old_new, old_night_mode = Blitbuffer.new, screen.night_mode
        Blitbuffer.new = function(...)
            local bb = old_new(...)
            bb.fill = function(self, color)
                self.background = color
            end
            return bb
        end
        local ok, err = pcall(function()
            for _, mode in ipairs({ "loose", "none" }) do
                for _, night_mode in ipairs({ false, true }) do
                    for _, invert_document in ipairs({ 0, 1 }) do
                        screen.night_mode = night_mode
                        local document = spreadDocument()
                        document.configurable = { nightmode_document = invert_document }
                        local ui = {
                            document = document,
                            handleEvent = function(_, event)
                                if event.name == "ToggleNightMode" then
                                    screen.night_mode = not screen.night_mode
                                elseif event.name == "ConfigChange" then
                                    document.configurable[event.args[1]] = event.args[2]
                                end
                            end,
                        }
                        local images = PanelCollector.buildImages(
                            ui,
                            1,
                            { { x = 0, y = 0, w = 1600, h = mode == "none" and 200 or 1000 } },
                            Settings.withDefaults({ crop_mode = mode, auto_rotate_double_pages = false })
                        )
                        local image = images[1]()
                        local expected = night_mode and invert_document == 1 and Blitbuffer.COLOR_BLACK
                            or Blitbuffer.COLOR_WHITE
                        assert.equals(expected, image.background)
                        local viewer = PanelViewer:new({
                            width = 600,
                            crop_mode = mode,
                            reader_ui = ui,
                            image = image,
                            image_disposable = true,
                            _images_list = images,
                            _images_list_cur = 1,
                            scale_factor = 2,
                            _center_x_ratio = 0.3,
                            _center_y_ratio = 0.2,
                            update = function() end,
                        })
                        viewer:replaceButtonTable()
                        viewer.quick_controls.night_mode.callback()
                        expected = not night_mode and invert_document == 1 and Blitbuffer.COLOR_BLACK
                            or Blitbuffer.COLOR_WHITE
                        assert.equals(expected, viewer.image.background)
                        assert.is_true(viewer.image ~= image)
                        assert.equals(image, viewer._pending_panel_images[1].image)
                        viewer.quick_controls.night_mode.callback()
                        if night_mode then
                            viewer.quick_controls.invert_document.callback()
                            expected = invert_document == 0 and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
                            assert.equals(expected, viewer.image.background)
                        end
                        assert.equals(1, viewer._images_list_cur)
                        assert.equals(2, viewer.scale_factor)
                        assert.equals(0.3, viewer._center_x_ratio)
                        assert.equals(0.2, viewer._center_y_ratio)
                    end
                end
            end
        end)
        Blitbuffer.new, screen.night_mode = old_new, old_night_mode
        assert.is_true(ok, tostring(err))
    end)

    it("joins a panel that crosses the fold, looking where the fold is in that panel", function()
        local document = spreadDocument()
        -- The panel starts at x=400 of a 1600 wide page, so the fold (x=800) is at 40% of it.
        document.drawPagePart = function()
            return bitmap(1000, 400, pageWithBand(395, 405)), false
        end
        local settings = Settings.withDefaults({ auto_rotate_double_pages = false })
        local panels = { { x = 400, y = 100, w = 1000, h = 400 }, { x = 0, y = 600, w = 300, h = 300 } }
        local images = PanelCollector.buildImages({ document = document }, 1, panels, settings)

        images[1]()
        images[2]()

        assert.is_not_nil(images.folds[1])
        assert.is_nil(images.folds[2])
    end)

    it("leaves the image alone when the setting is off", function()
        local settings = Settings.withDefaults({ auto_rotate_double_pages = false, join_spread_fold = false })
        local images = PanelCollector.buildImages(
            { document = spreadDocument() },
            1,
            { { x = 0, y = 0, w = 1600, h = 1000 } },
            settings
        )

        local image = images[1]()

        assert.equals(1000, image.getWidth())
        assert.is_nil(images.folds)
    end)

    it("allows annotation joining to override either reading setting and restores the original choice", function()
        for _, reading in ipairs({ true, false }) do
            local images = PanelCollector.buildImages(
                { document = spreadDocument() },
                1,
                { { x = 0, y = 0, w = 1600, h = 1000 } },
                Settings.withDefaults({ auto_rotate_double_pages = false, join_spread_fold = reading })
            )
            for _, annotation in ipairs({ true, false }) do
                images.annotation_join_spread_fold, images.folds = annotation, nil
                images[1]()
                assert.equals(annotation, images.folds ~= nil)
            end
            images.annotation_join_spread_fold, images.folds = nil, nil
            images[1]()
            assert.equals(reading, images.folds ~= nil)
        end
    end)

    it("never treats a single portrait page as a spread when annotation joining is enabled", function()
        local document = spreadDocument()
        document.getPageDimensions = function()
            return { w = 1000, h = 1600 }
        end
        local images = PanelCollector.buildImages(
            { document = document },
            1,
            { { x = 0, y = 0, w = 1000, h = 1600 } },
            Settings.withDefaults({ auto_rotate_double_pages = false, join_spread_fold = false })
        )
        images.annotation_join_spread_fold = true
        images[1]()
        assert.is_nil(images.folds)
    end)
end)

describe("Fold join in the viewer's coordinate transforms", function()
    local function viewerWithFold(fold)
        return PanelViewer:new({
            page = 1,
            _images_list_cur = 1,
            _images_list = { folds = { fold } },
            image_rects = { { x = 0, y = 0, w = 1000, h = 500 } },
            rotated = false,
            _image_wg = {
                getSize = function() end,
                getCurrentWidth = function()
                    return 1000
                end,
                getCurrentHeight = function()
                    return 500
                end,
                dimen = { x = 0, y = 0 },
                _offset_x = 0,
                _offset_y = 0,
            },
        })
    end

    it("maps a press right of the seam past the removed strip", function()
        local viewer = viewerWithFold({ u0 = 0.49, u1 = 0.51, pad = 0.01 })

        assert.near(245, viewer:screenToPageTransform({ x = 255, y = 100 }).x, 1)
        assert.near(755, viewer:screenToPageTransform({ x = 745, y = 100 }).x, 1)
    end)

    it("draws a box right of the seam where the joined image shows it", function()
        local viewer = viewerWithFold({ u0 = 0.49, u1 = 0.51, pad = 0.01 })

        local screen_rect = viewer:pageToScreenTransform({ x = 755, y = 100, w = 50, h = 20 })

        assert.near(745, screen_rect.x, 1)
    end)
end)

describe("Fold join setting in the menus", function()
    local MainMenu = require("src.menu")
    local UIManager = require("ui/uimanager")
    local ViewerController = require("src.viewer_controller")

    it("has no duplicate fold-removal control in advanced settings", function()
        local menu_items = {}
        MainMenu.addToMainMenu({ settings = Settings.withDefaults({}) }, menu_items)
        for _, item in ipairs(menu_items.panels_plus_settings.sub_item_table) do
            assert.is_false(item.text == "Remove the fold line from double-page spreads")
        end
    end)

    it("is a common viewer setting and rebuilds the viewer on a spread", function()
        local rebuilt = false
        local controller = setmetatable({
            settings = Settings.withDefaults({}),
            setJoinSpreadFold = function(self, enabled)
                self.settings.join_spread_fold = enabled
            end,
            showPanelViewerForPage = function(_, page)
                rebuilt = true
                return { page = page }
            end,
        }, { __index = ViewerController })
        local viewer = { page = 2, panels = { { x = 0, y = 0, w = 1692, h = 1200 } }, panel_is_full_page = { true } }

        controller:showMoreConfigMenu(viewer)
        for _, item in ipairs(UIManager._last_shown[1].item_table) do
            if item.text == "Remove spread fold line" then
                item.callback()
            end
        end

        assert.is_false(controller.settings.join_spread_fold)
        assert.is_true(rebuilt)
    end)
end)
