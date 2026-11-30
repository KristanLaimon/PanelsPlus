--[[
Panels+
File: src/updates.lua
Name: Updates
Description: Checks for a stable Panels+ release and displays the bundled changelog.
Author: KristanLaimon
Year: 2026
Copyright (c) 2026 KristanLaimon
License: MIT; see the repository LICENSE file.
SPDX-License-Identifier: MIT
]]
local _ = require("gettext")

local Updates = {}
local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/src/updates%.lua$") or "."
local latest_release_url = "https://api.github.com/repos/KristanLaimon/PanelsPlus/releases/latest"
local max_release_bytes = 1024 * 1024
local update_pending_restart = false
local startup_cleanup_done = false

function Updates.recover()
    if startup_cleanup_done then
        return
    end
    startup_cleanup_done = true
    local ok, err = pcall(function()
        require("src.update_installer").recover(plugin_dir)
    end)
    if not ok then
        require("logger").warn("Panels+ startup update cleanup failed", err)
    end
end

local function showMessage(message)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new({ text = message }))
end

local function versionParts(version)
    if type(version) == "string" then
        return version:match("^v?(%d+)%.(%d+)%.(%d+)(.*)$")
    end
end

local function fetchStableVersion()
    local http = require("socket.http")
    local socketutil = require("socketutil")
    local body, size = {}, 0
    socketutil:set_timeout()
    local collect = socketutil.table_sink(body)
    local ok, received, status = pcall(http.request, {
        url = latest_release_url,
        headers = { ["User-Agent"] = "KOReader-PanelsPlus", Accept = "application/vnd.github+json" },
        redirect = false,
        sink = function(chunk, err)
            if chunk then
                size = size + #chunk
                if size > max_release_bytes then
                    return nil, "Release response is too large"
                end
            end
            return collect(chunk, err)
        end,
    })
    socketutil:reset_timeout()
    if not ok or not received or status ~= 200 then
        return
    end

    local decoded, release = pcall(require("json").decode, table.concat(body))
    if decoded and type(release) == "table" and release.draft == false and release.prerelease == false then
        local _, _, _, suffix = versionParts(release.tag_name)
        if suffix == "" then
            return release.tag_name
        end
    end
end

local function isNewer(stable, installed)
    local major, minor, patch = versionParts(stable)
    local current_major, current_minor, current_patch, suffix = versionParts(installed)
    local latest = { tonumber(major), tonumber(minor), tonumber(patch) }
    local current = { tonumber(current_major), tonumber(current_minor), tonumber(current_patch) }
    for i = 1, #latest do
        if latest[i] ~= current[i] then
            return latest[i] > current[i]
        end
    end
    return suffix:sub(1, 1) == "-"
end

local function wasRejected(stable)
    local file = io.open(plugin_dir .. ".update-rejected", "rb")
    if file then
        local version = file:read(96)
        file:close()
        return version == stable
    end
end

local function installEdition(stable, with_ocr)
    local Installer = require("src.update_installer")
    local UIManager = require("ui/uimanager")
    local T = require("ffi/util").template
    local plugin, stage_or_error = Installer.begin(plugin_dir)
    if not plugin then
        showMessage(stage_or_error)
        return
    end

    local stage = stage_or_error
    local Trapper = require("ui/trapper")
    Trapper:wrap(function()
        local completed, result = Trapper:dismissableRunInSubprocess(function()
            return Installer.prepare(stage, stable, with_ocr)
        end, _("Downloading and preparing update…"), true)
        if not completed then
            Installer.clean(stage)
            return
        end
        if result ~= "ok" then
            Installer.clean(stage)
            showMessage(result or _("Could not prepare the Panels+ update."))
            return
        end

        local installed, err = Installer.finish(plugin, stage)
        if not installed then
            showMessage(err)
            return
        end
        update_pending_restart = true
        UIManager:askForRestart(T(_("Panels+ %1 was installed."), stable))
    end)
end

local function showEditions(stable)
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local T = require("ffi/util").template
    local Screen = require("device").screen
    local currently_bundled = require("src._wordfinder").hasBundledData()
    local icon_size = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.16)
    local dialog
    local icons, labels = {}, {}
    for index, edition in ipairs({
        { label = _("Panels+"), icon = "panelsplus.tab", with_ocr = false },
        { label = _("Panels+ & OCR Models"), icon = "panelsplus.ocr", with_ocr = true },
    }) do
        local function choose()
            UIManager:close(dialog)
            require("ui/network/manager"):runWhenConnected(function()
                installEdition(stable, edition.with_ocr)
            end)
        end
        icons[index] = { icon = edition.icon, icon_width = icon_size, icon_height = icon_size, callback = choose }
        labels[index] = {
            text = currently_bundled == edition.with_ocr and T(_("%1 (Current)"), edition.label) or edition.label,
            height = Screen:scaleBySize(52),
            callback = choose,
        }
    end
    dialog = ButtonDialog:new({
        title = T(_("Which edition of Panels+ %1 do you want to install?"), stable),
        title_align = "center",
        buttons = {
            icons,
            labels,
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
end

local function offerUpdate(stable)
    local T = require("ffi/util").template
    require("ui/uimanager"):show(require("ui/widget/confirmbox"):new({
        text = T(_("Panels+ %1 is available.\n\nWould you like to update?"), stable),
        ok_text = _("Update…"),
        ok_callback = function()
            showEditions(stable)
        end,
    }))
end

function Updates.check()
    if update_pending_restart then
        require("ui/uimanager"):askForRestart(_("The Panels+ update is ready."))
        return
    end
    local installed = dofile(plugin_dir .. "/_meta.lua").version
    local check_failed = _("Could not check for updates.")
    if not versionParts(installed) then
        showMessage(check_failed)
        return
    end

    local NetworkMgr = require("ui/network/manager")
    local Trapper = require("ui/trapper")
    local T = require("ffi/util").template
    NetworkMgr:runWhenConnected(function()
        Trapper:wrap(function()
            local completed, stable =
                Trapper:dismissableRunInSubprocess(fetchStableVersion, _("Checking for updates…"), true)
            if not completed then
                return
            end
            if not stable then
                showMessage(check_failed)
            elseif isNewer(stable, installed) then
                if wasRejected(stable) then
                    showMessage(
                        T(_("Panels+ %1 failed to start on this device. Please wait for a newer release."), stable)
                    )
                else
                    offerUpdate(stable)
                end
            else
                showMessage(T(_("Panels+ is up to date.\n\nInstalled version: %1"), installed))
            end
        end)
    end)
end

function Updates.showChangelog()
    local file = io.open(plugin_dir .. "/CHANGELOG.md", "r")
    local changelog
    if file then
        changelog = file:read("*a")
        file:close()
    end
    if not changelog or changelog == "" then
        showMessage(_("Could not read the Panels+ changelog."))
        return
    end
    require("ui/uimanager"):show(require("ui/widget/textviewer"):new({
        title = _("Panels+ Changelog"),
        text = changelog,
        text_format = "md",
    }))
end

return Updates
