-- Observe normalized KOReader multitouch frames without changing the detector.
local Tracker = {}
local Geom = require("ui/geometry")
local logger = require("logger")

function Tracker.attach(input, observer, eligible)
    local detector = input and input.gesture_detector
    if not detector or type(detector.feedEvent) ~= "function" then
        return nil
    end
    local previous = detector.feedEvent
    local state = { enabled = true, slots = {}, paired = false, cancelled = false }
    local first = input.main_finger_slot or 0
    local function point(event)
        if type(event.x) ~= "number" or type(event.y) ~= "number" then
            return nil
        end
        local gesture = { ges = "pan", pos = Geom:new({ x = event.x, y = event.y }) }
        if input.gestureAdjustHook then
            input:gestureAdjustHook(gesture)
        end
        if gesture.ges == "none" then
            return nil
        end
        if detector.adjustGesCoordinate then
            detector:adjustGesCoordinate(gesture)
        end
        return gesture.pos
    end
    local function process(events, result, was_paired)
        if eligible and not eligible() then
            if state.paired then
                observer("cancel")
            end
            state.slots, state.paired, state.cancelled = {}, false, false
            return result
        end
        for _, event in ipairs(events) do
            if event.slot == first or event.slot == first + 1 then
                if event.id == -1 then
                    state.slots[event.slot] = nil
                elseif event.id ~= nil and event.id >= 0 then
                    state.slots[event.slot] = point(event)
                end
            end
        end
        local a, b = state.slots[first], state.slots[first + 1]
        if a and b and not state.cancelled then
            if not state.paired then
                state.paired = true
                observer("start", a, b)
            else
                observer("move", a, b)
            end
        elseif state.paired then
            state.paired = false
            state.cancelled = true
            observer("finish")
        end
        local suppress = was_paired or state.paired or state.cancelled
        if not a and not b then
            state.cancelled = false
        end
        if suppress then
            -- Input:waitEvent keeps polling when no gesture is returned. A private
            -- gesture wakes UIManager so the dirty selection can actually paint.
            local event = events[#events] or {}
            return {
                { ges = "panels_plus_magnifier_update", pos = Geom:new({ x = event.x or 0, y = event.y or 0 }) },
            }
        end
        return result
    end
    local function wrapped(this, events, ...)
        local was_paired = state.paired
        local result = previous(this, events, ...)
        if not state.enabled then
            return result
        end
        local ok, outcome = pcall(process, events, result, was_paired)
        if ok then
            return outcome
        end
        logger.warn("[Panels+] Magnifier touch tracking disabled:", tostring(outcome))
        state:detach()
        return result
    end
    detector.feedEvent = wrapped
    function state:detach()
        if not self.enabled then
            return
        end
        self.enabled = false
        self.slots, self.paired, self.cancelled = {}, false, false
        observer, eligible = nil, nil
        if detector.feedEvent == wrapped then
            detector.feedEvent = previous
        end
    end
    return state
end

return Tracker
