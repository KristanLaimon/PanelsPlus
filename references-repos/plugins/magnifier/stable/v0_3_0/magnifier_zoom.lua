-- The zoom levels: three slots on the round menu, each one editable.

local Zoom = {}

Zoom.MIN = 1
Zoom.MAX = 8
Zoom.DEFAULT = 3
Zoom.DEFAULTS = { 2, 3, 4 }

-- A level from a number or from typed text ("1,5" works); nil if unusable.
function Zoom.normalize(value)
    if type(value) == "string" then
        local text = value:gsub(",", ".")
        value = tonumber((text:gsub("%s", "")))
    end
    value = tonumber(value)
    if not value or value ~= value then
        return nil
    end
    value = math.floor(value * 10 + 0.5) / 10
    if value < Zoom.MIN or value > Zoom.MAX then
        return nil
    end
    return value
end

-- The three slots, with the default for any that is missing or invalid.
function Zoom.list()
    local saved = G_reader_settings:readSetting("magnifier_zooms")
    local list = {}
    for i = 1, #Zoom.DEFAULTS do
        local value = type(saved) == "table" and Zoom.normalize(saved[i]) or nil
        list[i] = value or Zoom.DEFAULTS[i]
    end
    return list
end

function Zoom.setSlot(index, value)
    local list = Zoom.list()
    local zoom = Zoom.normalize(value)
    if not (list[index] and zoom) then
        return false
    end
    list[index] = zoom
    G_reader_settings:saveSetting("magnifier_zooms", list)
    return true
end

-- The level in use now: any value in range, not only one of the slots.
function Zoom.current()
    return Zoom.normalize(G_reader_settings:readSetting("magnifier_zoom"))
        or Zoom.DEFAULT
end

return Zoom
