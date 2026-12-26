-- Magnifier adapter: its menu button hooks the dialog instance it is given.

local Magnifier = {}

-- Called after the own dialog is shown; ui.config.config_dialog is set first.
function Magnifier.attachMenu(ui, dialog)
    local plugin = ui and ui.magnifier
    if type(plugin) == "table" and type(plugin.showButton) == "function" then
        pcall(plugin.showButton, plugin, dialog)
    end
end

return Magnifier
