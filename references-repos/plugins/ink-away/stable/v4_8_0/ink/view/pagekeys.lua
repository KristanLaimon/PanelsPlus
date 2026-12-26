--[[
Page turners (#132): what turns Ink Away's pages besides a gesture, on any reader.

  * KOReader's page turn keys: a reader's own buttons, a keyboard's Page Up and
    Page Down, Android's volume keys and page keys, a PocketBook's Prev and Next.
    KOReader names them (its device key maps); the view listens for them from the
    start, so a keyboard or page turner connected later is heard too.
  * The arrow keys and the volume keys of a keyboard or page turner, which KOReader
    does not count as page turn keys (many page turners send one of them). Each
    can be turned off in Gestures and pen buttons.
  * KOReader's page turn action (GotoViewRel), which the Bluetooth plugins for
    Kobo and the Hotkeys plugin send to the window on top: Ink Away's, while it
    is open.

All of them do what the page turn buttons do (Gestures and pen buttons): next and
previous page by default. While a text box is being typed in, the arrows move in
the text instead (view/keys.lua takes them first).
Part of InkAwayView (see ink/view.lua).
]]

local Device = require("device")
local Screen = Device.screen
local VerticalSpan = require("ui/widget/verticalspan")
local ToggleRow = require("ink/ui/controls").ToggleRow
local _ = require("ink/l10n")

local InkAwayView = {}

local ARROWS = "inkaway_keys_arrows"   -- the arrow keys turn pages (default on)
local VOLUME = "inkaway_keys_volume"   -- "down" (down is next page, the default), "up", "off"

local function vspan(px) return VerticalSpan:new{ width = Screen:scaleBySize(px) } end

function InkAwayView:arrowKeysTurn() return self:getSetting(ARROWS) ~= false end

-- Which volume key is the next page ("down" or "up"), or nil when they turn nothing.
function InkAwayView:volumeKeysTurn()
    local v = self:getSetting(VOLUME)
    if v == "off" then return nil end
    return v == "up" and "up" or "down"
end

-- A page turn key or action: what the page turn button forward (or back) does.
function InkAwayView:pageKeyTurn(fwd)
    return self:keyAction(fwd and "key_fwd" or "key_back")
end

function InkAwayView:onIaArrowFwd()
    if not self:arrowKeysTurn() then return false end
    return self:pageKeyTurn(true)
end
function InkAwayView:onIaArrowBack()
    if not self:arrowKeysTurn() then return false end
    return self:pageKeyTurn(false)
end

function InkAwayView:onIaVolUp()
    local next_key = self:volumeKeysTurn()
    if not next_key then return false end
    return self:pageKeyTurn(next_key == "up")
end
function InkAwayView:onIaVolDown()
    local next_key = self:volumeKeysTurn()
    if not next_key then return false end
    return self:pageKeyTurn(next_key == "down")
end

-- KOReader's "Turn pages" action, by n pages (a page turner's plugin, Hotkeys):
-- one turn forward or back. The reader under the view never gets it, so the book
-- does not turn behind a notebook.
function InkAwayView:onGotoViewRel(n)
    n = tonumber(n)
    if not n or n == 0 then return false end
    return self:pageKeyTurn(n > 0)
end

-- The page turner rows of Gestures and pen buttons: the arrow keys, and on a
-- reader where KOReader does not take them already, the volume keys.
function InkAwayView:addPageKeyRows(add, content_w, menu)
    add(vspan(10))
    add(ToggleRow:new{ label = _("Arrow keys turn pages"), is_on = self:arrowKeysTurn(),
        width = content_w, parent = menu,
        callback = function(on) self:setSetting(ARROWS, on) end })
    add(vspan(4))
    add(self:sheetHint(_("Right and Down go forward, Left and Up go back. While you type in a text box, they move in the text."), content_w))
    -- (Android's volume keys are page turn keys already, by KOReader's own setting)
    if self:onAndroid() then return end
    add(vspan(10))
    local next_key = self:volumeKeysTurn()
    add(ToggleRow:new{ label = _("Volume keys turn pages"), is_on = next_key ~= nil,
        width = content_w, parent = menu,
        callback = function(on)
            self:setSetting(VOLUME, on and (self:getSetting(VOLUME .. "_up") and "up" or "down") or "off")
            self:openGestureSettings()
        end })
    if next_key then
        add(vspan(6))
        add(ToggleRow:new{ label = _("Volume up is the next page"), is_on = next_key == "up",
            width = content_w, parent = menu,
            callback = function(on)
                self:setSetting(VOLUME, on and "up" or "down")
                self:setSetting(VOLUME .. "_up", on or nil)   -- (kept while they are off)
            end })
    end
    add(vspan(4))
    add(self:sheetHint(_("Many page turners and camera remotes send a volume key."), content_w))
end

return InkAwayView
