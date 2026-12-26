-- Panels+ adapter: every touch of that plugin's fields lives here.

local _ = require("gettext")
local C_ = _.pgettext

local PanelProviders = require("meguru/panelproviders")

local PanelsPlus = {}
PanelsPlus.ID = "panelsplus"

-- True while Panels+ sits above our wrapper and is switched on.
function PanelsPlus.present(ui)
    local hl = ui and ui.highlight
    local plugin = ui and ui.panelsplus
    if not (hl and type(plugin) == "table") then
        return false
    end
    -- Meguru's wrapper still outermost: its views are what a reader gets.
    if hl.onPanelZoom == hl._meguru_panel_zoom_press then
        return false
    end
    local ok_enabled, enabled = pcall(function() return plugin:isEnabled() end)
    return ok_enabled and enabled == true
end

-- Older Panels+ has only the hold, so a failed probe means hold.
function PanelsPlus.opensOnHold(ui)
    local plugin = ui and ui.panelsplus
    if type(plugin) ~= "table" then
        return true
    end
    local ok_hold, on_hold = pcall(function()
        return plugin:opensOnHold()
    end)
    if not ok_hold then
        return true
    end
    return on_hold ~= false
end

function PanelsPlus.answers(ui, hold_chosen)
    if not PanelsPlus.present(ui) then
        return false
    end
    local on_hold = PanelsPlus.opensOnHold(ui)
    if hold_chosen then
        return on_hold
    end
    return not on_hold
end

function PanelsPlus.takesTwoFinger(ui)
    return PanelsPlus.present(ui) and not PanelsPlus.opensOnHold(ui)
end

-- Panels+'s wrapper reads _panels_plus_plugin on every hold.
function PanelsPlus.applyOwner(ui, owner, hold_chosen)
    local hl = ui and ui.highlight
    local plugin = ui and ui.panelsplus
    if not (hl and plugin) then
        return
    end
    if hold_chosen and owner == "meguru" then
        hl._panels_plus_plugin = nil
    else
        hl._panels_plus_plugin = plugin
    end
end

-- Panels+ OCR reads the page through a bitmap seam the document installs.
function PanelsPlus.prepare(ui, doc)
    if ui and ui.panelsplus and doc
            and type(doc._installOcr) == "function" then
        doc:_installOcr()
    end
end

-- Panels+ loaded first already holds the outer wrapper; sit beneath it.
function PanelsPlus.installHighlight(hl, press)
    if type(hl._panels_plus_original_panel_zoom) == "function" then
        hl._panels_plus_original_panel_zoom = press
        return true
    end
    return false
end

function PanelsPlus.label()
    return C_("Panel view", "panels+")
end

PanelProviders.register{
    id = PanelsPlus.ID,
    default = true,
    name = "Panels+",
    label = PanelsPlus.label,
    present = PanelsPlus.present,
    opensOnHold = PanelsPlus.opensOnHold,
    answers = PanelsPlus.answers,
    takesTwoFinger = PanelsPlus.takesTwoFinger,
    applyOwner = PanelsPlus.applyOwner,
    prepare = PanelsPlus.prepare,
    installHighlight = PanelsPlus.installHighlight,
    tapOverrides = { "panels_plus_two_finger_tap" },
}

return PanelsPlus
