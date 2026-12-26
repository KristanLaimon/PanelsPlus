-- Registry of panel-view providers other than this plugin's own views.

local PanelProviders = {}

local order = {}
local by_id = {}

function PanelProviders.register(provider)
    if type(provider) ~= "table" or type(provider.id) ~= "string"
            or provider.id == "" or provider.id == "meguru" then
        return false
    end
    if not by_id[provider.id] then
        order[#order + 1] = provider.id
    end
    by_id[provider.id] = provider
    return true
end

function PanelProviders.get(id)
    return type(id) == "string" and by_id[id] or nil
end

function PanelProviders.list()
    local list = {}
    for _, id in ipairs(order) do
        list[#list + 1] = by_id[id]
    end
    return list
end

-- Third-party callbacks are pcall'd: a bad provider must not break a book.
local function present(provider, ui)
    local fn = type(provider) == "table" and provider.present
    if type(fn) ~= "function" then
        return false
    end
    local ok, value = pcall(fn, ui)
    return ok and value == true
end

function PanelProviders.answers(provider, ui, hold_chosen)
    local fn = type(provider) == "table" and provider.answers
    if type(fn) ~= "function" then
        return false
    end
    local ok, value = pcall(fn, ui, hold_chosen)
    return ok and value == true
end

function PanelProviders.opensOnHold(provider, ui)
    local fn = type(provider) == "table" and provider.opensOnHold
    if type(fn) ~= "function" then
        return true
    end
    local ok, value = pcall(fn, ui)
    return not ok or value ~= false
end

function PanelProviders.label(provider)
    local value = type(provider) == "table" and provider.label
    if type(value) == "function" then
        local ok, result = pcall(value)
        value = ok and result or nil
    end
    if type(value) == "string" and value ~= "" then
        return value
    end
    return type(provider) == "table" and provider.id or ""
end

function PanelProviders.anyPresent(ui)
    for _, id in ipairs(order) do
        if present(by_id[id], ui) then
            return true
        end
    end
    return false
end

function PanelProviders.answering(ui, hold_chosen)
    for _, id in ipairs(order) do
        local provider = by_id[id]
        if present(provider, ui)
                and PanelProviders.answers(provider, ui, hold_chosen) then
            return provider
        end
    end
    return nil
end

function PanelProviders.takesTwoFinger(ui)
    for _, id in ipairs(order) do
        local provider = by_id[id]
        local fn = type(provider) == "table" and provider.takesTwoFinger
        if present(provider, ui) and type(fn) == "function" then
            local ok, value = pcall(fn, ui)
            if ok and value == true then
                return true
            end
        end
    end
    return false
end

function PanelProviders.validOwner(ui, owner)
    if owner == "meguru" then
        return true
    end
    local provider = PanelProviders.get(owner)
    return provider ~= nil and present(provider, ui)
end

function PanelProviders.defaultOwner(ui)
    for _, id in ipairs(order) do
        local provider = by_id[id]
        if provider.default and present(provider, ui) then
            return id
        end
    end
    for _, id in ipairs(order) do
        if present(by_id[id], ui) then
            return id
        end
    end
    return "meguru"
end

function PanelProviders.applyOwner(ui, owner, hold_chosen)
    for _, id in ipairs(order) do
        local apply = by_id[id].applyOwner
        if type(apply) == "function" then
            pcall(apply, ui, owner, hold_chosen)
        end
    end
end

function PanelProviders.prepare(ui, doc)
    for _, id in ipairs(order) do
        local prepare = by_id[id].prepare
        if type(prepare) == "function" then
            pcall(prepare, ui, doc)
        end
    end
end

function PanelProviders.installHighlight(hl, press)
    for _, id in ipairs(order) do
        local install = by_id[id].installHighlight
        if type(install) == "function" then
            local ok, handled = pcall(install, hl, press)
            if ok and handled == true then
                return true
            end
        end
    end
    return false
end

function PanelProviders.tapOverrides()
    local overrides = {}
    for _, id in ipairs(order) do
        local ids = by_id[id].tapOverrides
        if type(ids) == "table" then
            for _, zone_id in ipairs(ids) do
                if type(zone_id) == "string" then
                    overrides[#overrides + 1] = zone_id
                end
            end
        end
    end
    return overrides
end

return PanelProviders
