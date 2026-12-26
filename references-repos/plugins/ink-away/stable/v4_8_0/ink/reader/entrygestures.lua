--[[
The book gestures, set up once in KOReader's gesture manager: book notes
(Ink Away itself outside a book) and annotating the book. Each has a first
choice along the right edge and, where that already does something (readers
with warmth light keep it there), a two-finger diagonal swipe instead:

  book notes  swipe up along the right edge, else a two-finger swipe from the
              bottom right to the top left
  annotate    swipe down along the right edge, else a two-finger swipe from
              the top right to the bottom left (in a book only)
  capture     a two-finger swipe from the top left to the bottom right
              (in a book only)

A gesture is only taken when it does nothing yet. One that can't be placed is
reported, with what holds its gestures, in the notice shown the first time Ink
Away opens (see ink/view/welcome.lua).

The gesture manager keeps one table of gestures for the file browser and the
reader (gesture_fm, gesture_reader), shared by its instances, and writes it
out when told it changed. Plain Lua: the headless tests drive it.
]]

local EntryGestures = {}

EntryGestures.CAPTURE = { id = "capture", action = "inkaway_capture", sections = { "gesture_reader" },
    gestures = { "two_finger_swipe_southeast" } }

EntryGestures.FEATURES = {
    { id = "booknotes", action = "inkaway_booknotes", sections = { "gesture_reader", "gesture_fm" },
      gestures = { "one_finger_swipe_right_edge_up", "two_finger_swipe_northwest" } },
    { id = "annotate", action = "inkaway_annotate", sections = { "gesture_reader" },
      gestures = { "one_finger_swipe_right_edge_down", "two_finger_swipe_southwest" } },
    EntryGestures.CAPTURE,
}

local function empty(t)
    return t == nil or (type(t) == "table" and next(t) == nil)
end

local function section(data, name)
    local s = data[name]
    if type(s) ~= "table" then
        s = {}
        data[name] = s
    end
    return s
end

-- Place each feature's gesture in `data` (the gesture manager's table).
-- Returns { [feature id] = { [section] = gesture or nil } }, `busy`, the
-- gestures wanted but in use: { { feature, section, ges, current = <its actions> } },
-- and how many gestures it set.
-- A feature takes one gesture free in all its sections when it can, so it is
-- the same everywhere; else each section the first one free there.
-- `features` limits an upgrade to new actions without rebinding older ones.
function EntryGestures.apply(data, features)
    local placed, busy, n = {}, {}, 0
    for _i, f in ipairs(features or EntryGestures.FEATURES) do
        local where = {}
        placed[f.id] = where
        local open = {}
        -- a gesture already ours stays (a second run changes nothing)
        for _j, name in ipairs(f.sections) do
            local s = section(data, name)
            for _k, ges in ipairs(f.gestures) do
                if type(s[ges]) == "table" and s[ges][f.action] then where[name] = ges; break end
            end
            if not where[name] then open[#open + 1] = name end
        end
        if #open > 0 then
            local common
            for _k, ges in ipairs(f.gestures) do
                local free = true
                for _j, name in ipairs(open) do
                    if not empty(data[name][ges]) then free = false; break end
                end
                if free then common = ges; break end
            end
            for _j, name in ipairs(open) do
                local s = data[name]
                local ges = common
                if not ges then
                    for _k, g in ipairs(f.gestures) do
                        if empty(s[g]) then ges = g; break end
                    end
                end
                if ges then
                    s[ges] = { [f.action] = true }
                    where[name] = ges
                    n = n + 1
                end
            end
        end
        -- what stood in the way of the gestures before the one taken (or of all)
        for _j, name in ipairs(f.sections) do
            local s = data[name]
            for _k, ges in ipairs(f.gestures) do
                if ges == where[name] then break end
                if not empty(s[ges]) and not s[ges][f.action] then
                    busy[#busy + 1] = { feature = f.id, section = name, ges = ges, current = s[ges] }
                end
            end
        end
    end
    return placed, busy, n
end

-- The top menu first: a swipe down that starts in the top menu's strip (the top
-- eighth of the screen, where KOReader opens its menu with a swipe) is the menu's,
-- even in the right edge's corner. The gesture manager's right edge runs the
-- whole height and is asked first, so with annotating set there a swipe down to
-- open the menu that began near the right opened the annotation mode (#122).
-- Only a gesture whose actions are all Ink Away's is passed on; one someone set
-- otherwise keeps working as they set it.
EntryGestures.MENU_FIRST = { one_finger_swipe_right_edge_down = true, one_finger_swipe_left_edge_down = true }

-- Should the gesture manager's `action` (its gesture's name), with its actions
-- `list`, leave swipe `ges` to the menu? `screen_h`: the screen's height; `band`:
-- the menu strip's share of it.
function EntryGestures.leaveToMenu(action, list, ges, screen_h, band)
    if not EntryGestures.MENU_FIRST[action] or type(list) ~= "table" then return false end
    local ours = false
    for k in pairs(list) do
        if k ~= "settings" then
            if type(k) == "string" and k:match("^inkaway_") then ours = true else return false end
        end
    end
    local y = ours and type(ges) == "table" and type(ges.pos) == "table" and ges.pos.y
    return type(y) == "number" and y < screen_h * (band or 1 / 8)
end

-- Wrap the gesture manager `g` (its instance in a file browser or reader) so the
-- swipes above go on to the menu. `screen_h()` gives the screen's height now.
function EntryGestures.menuFirst(g, screen_h, band)
    if type(g) ~= "table" or g.__inkaway_menu_first or type(g.gestureAction) ~= "function" then return false end
    g.__inkaway_menu_first = true
    local orig = g.gestureAction
    g.gestureAction = function(self, action, ges, ...)
        local list = type(self.gestures) == "table" and self.gestures[action] or nil
        if EntryGestures.leaveToMenu(action, list, ges, screen_h(), band) then return nil end   -- (the menu's zone takes it)
        return orig(self, action, ges, ...)
    end
    return true
end

return EntryGestures
