local framework = require("tests.PanelsPlusTestFramework")
local describe, it, assert = framework.describe, framework.it, framework.assert
local Tracker = require("src._contacttracker")

describe("Panel multitouch tracker", function()
    it("copies both contacts across frames, translates coordinates and finishes once", function()
        local calls = {}
        local detector = {
            feedEvent = function()
                return { { ges = "tap" } }
            end,
            adjustGesCoordinate = function(_, ges)
                ges.pos.x, ges.pos.y = 600 - ges.pos.y, ges.pos.x
            end,
        }
        local input = { gesture_detector = detector, main_finger_slot = 1 }
        local state = Tracker.attach(input, function(kind, a, b)
            calls[#calls + 1] = { kind, a, b }
        end)
        local first = { slot = 1, id = 11, x = 20, y = 30 }
        assert.equals(1, #detector:feedEvent({ first }))
        assert.equals(
            "panels_plus_magnifier_update",
            detector:feedEvent({ { slot = 2, id = 12, x = 100, y = 200 } })[1].ges
        )
        first.x = 40
        detector:feedEvent({ first })
        detector:feedEvent({ { slot = 2, id = -1 } })
        detector:feedEvent({ { slot = 1, id = -1 } })
        assert.equals(3, #calls)
        assert.equals("start", calls[1][1])
        assert.equals(570, calls[1][2].x)
        assert.equals(20, calls[1][2].y)
        assert.equals("move", calls[2][1])
        assert.equals(40, calls[2][2].y)
        assert.equals("finish", calls[3][1])
        state:detach()
        assert.equals(1, #detector:feedEvent({}))
    end)

    it("does not interfere when a dialog owns input and detaches safely after another wrapper", function()
        local count, allowed = 0, true
        local original = function()
            return { 1 }
        end
        local detector = { feedEvent = original }
        local state = Tracker.attach({ gesture_detector = detector }, function()
            count = count + 1
        end, function()
            return allowed
        end)
        detector:feedEvent({ { slot = 0, id = 1, x = 1, y = 2 }, { slot = 1, id = 2, x = 3, y = 4 } })
        allowed = false
        assert.equals(1, #detector:feedEvent({}))
        assert.equals(2, count)
        local inner = detector.feedEvent
        detector.feedEvent = function(...)
            return inner(...)
        end
        state:detach()
        assert.equals(1, #detector:feedEvent({}))
        assert.equals(2, count)
    end)

    it("restores normal input if the observer fails", function()
        local original = function()
            return { { ges = "original" } }
        end
        local detector = { feedEvent = original }
        local state = Tracker.attach({ gesture_detector = detector }, function()
            error("observer failure")
        end)
        local result = detector:feedEvent({
            { slot = 0, id = 1, x = 1, y = 2 },
            { slot = 1, id = 2, x = 3, y = 4 },
        })
        assert.equals("original", result[1].ges)
        assert.equals(original, detector.feedEvent)
        assert.is_false(state.enabled)
        assert.is_false(state.paired)
    end)

    it("finishes when both contacts are lifted in one normalized frame", function()
        local phases = {}
        local detector = {
            feedEvent = function()
                return {}
            end,
        }
        local tracker = Tracker.attach({ gesture_detector = detector }, function(phase)
            phases[#phases + 1] = phase
        end)
        detector:feedEvent({ { slot = 0, id = 1, x = 10, y = 20 }, { slot = 1, id = 2, x = 30, y = 40 } })
        detector:feedEvent({ { slot = 0, id = -1 }, { slot = 1, id = -1 } })
        assert.equals("start", phases[1])
        assert.equals("finish", phases[2])
        assert.equals(2, #phases)
        tracker:detach()
    end)
end)
