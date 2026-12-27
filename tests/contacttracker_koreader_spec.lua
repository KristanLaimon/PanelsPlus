-- Exercise the pinned host's real GestureDetector with normalized slot frames.
local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local Tracker = require("src._contacttracker")

describe("KOReader contact tracker integration", function()
    it("observes the real detector through contact creation, rotation and release", function()
        local geom = {}
        function geom:new(o)
            return setmetatable(o, { __index = self })
        end
        function geom:distance(other)
            return math.sqrt((self.x - other.x) ^ 2 + (self.y - other.y) ^ 2)
        end
        function geom:midpoint(other)
            return geom:new({ x = (self.x + other.x) / 2, y = (self.y + other.y) / 2 })
        end
        local logger = require("logger")
        local fake_time = {
            ms = function(n)
                return n
            end,
            s = function(n)
                return n * 1000
            end,
            huge = math.huge,
        }
        local deps = {
            ["ui/geometry"] = geom,
            logger = logger,
            ["ui/time"] = fake_time,
            util = {},
            ffi = { C = {} },
            ["ffi/posix_h"] = {},
        }
        local environment = setmetatable({
            G_reader_settings = {
                readSetting = function()
                    return nil
                end,
            },
            require = function(name)
                return deps[name] or require(name)
            end,
        }, { __index = _G })
        local class =
            _G.assert(loadfile("references-repos/koreader/frontend/device/gesturedetector.lua", "t", environment))()
        for rotation = 0, 3 do
            local screen = {
                DEVICE_ROTATED_CLOCKWISE = 1,
                DEVICE_ROTATED_UPSIDE_DOWN = 2,
                DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
                scaleByDPI = function(_, n)
                    return n
                end,
                getWidth = function()
                    return 600
                end,
                getHeight = function()
                    return 800
                end,
                getTouchRotation = function()
                    return rotation
                end,
            }
            local input = { main_finger_slot = 0, setTimeout = function() end, clearTimeout = function() end }
            local detector = class:new({
                input = input,
                screen = screen,
                active_contacts = {},
                contact_count = 0,
                previous_tap = {},
                clock_id = 1,
            })
            input.gesture_detector = detector
            local seen = {}
            local tracker = Tracker.attach(input, function(kind, a, b)
                seen[#seen + 1] = { kind, a, b }
            end)
            local a, b =
                { slot = 0, id = 1, x = 10, y = 20, timev = 100 }, { slot = 1, id = 2, x = 100, y = 200, timev = 100 }
            detector:feedEvent({ a })
            local events = detector:feedEvent({ b })
            assert.equals("panels_plus_magnifier_update", events[1].ges)
            assert.equals("start", seen[1][1])
            local expected = { { 10, 20 }, { 580, 10 }, { 590, 780 }, { 20, 790 } }
            assert.equals(expected[rotation + 1][1], seen[1][2].x)
            assert.equals(expected[rotation + 1][2], seen[1][2].y)
            a.x, a.timev = 55, 120
            detector:feedEvent({ a })
            b.y, b.timev = 250, 130
            detector:feedEvent({ b })
            assert.equals("move", seen[2][1])
            assert.equals("move", seen[3][1])
            a.id, a.timev = -1, 2000
            detector:feedEvent({ a })
            b.id, b.timev = -1, 2010
            detector:feedEvent({ b })
            assert.equals("finish", seen[4][1])
            assert.equals(0, detector.contact_count)
            tracker:detach()
        end
    end)
end)
