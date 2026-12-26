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
local Channel = require("src.update_channel")

local Updates = {}
local plugin_dir = debug.getinfo(1, "S").source:match("^@(.*)/src/updates%.lua$") or "."
local releases_api = "https://api.github.com/repos/KristanLaimon/PanelsPlus/releases/"
local max_release_bytes = 1024 * 1024
local update_pending_restart = false
local startup_cleanup_done = false
local running_version, running_channel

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

local function rememberRunningRelease()
    if running_version then
        return
    end
    local version = dofile(plugin_dir .. "/_meta.lua").version
    local _, _, build_name = Channel.installed(plugin_dir)
    if build_name then
        running_version, running_channel = build_name, "nightly"
    else
        running_version = version:sub(1, 1) == "v" and version or "v" .. version
        running_channel = select(4, versionParts(version)) == "" and "stable" or "development"
    end
end

local function fetchReleaseData(route)
    local http = require("socket.http")
    local socketutil = require("socketutil")
    local body, size = {}, 0
    socketutil:set_timeout()
    local collect = socketutil.table_sink(body)
    local ok, received, status = pcall(http.request, {
        url = (route:sub(1, 1) == "?" and releases_api:sub(1, -2) or releases_api) .. route,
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
    if ok and status == 404 then
        return nil, 404
    end
    if not ok or not received or status ~= 200 then
        return
    end

    local decoded, release = pcall(require("json").decode, table.concat(body))
    if decoded and type(release) == "table" then
        return release
    end
end

local function fetchRelease(route)
    local release, status = fetchReleaseData(route)
    if release and release.draft == false then
        return release
    end
    return nil, status
end

local function uploadedAssets(release)
    local assets = {}
    for _, asset in ipairs(type(release.assets) == "table" and release.assets or {}) do
        if type(asset) == "table" and type(asset.name) == "string" and asset.state == "uploaded" then
            assets[asset.name] = asset
        end
    end
    return assets
end

local function fetchStableVersion()
    local release = fetchRelease("latest")
    if release and release.prerelease == false then
        local _, _, _, suffix = versionParts(release.tag_name)
        if suffix == "" then
            return release.tag_name
        end
    end
end

local function developmentBuild(release)
    if release.prerelease ~= true or type(release.body) ~= "string" then
        return
    end
    local commit, published_branch =
        release.body:match("^Panels%+ development commit: ([0-9a-f]+)\r?\nPanels%+ development branch: ([^\r\n]+)\r?\n")
    if not Channel.validCommit(commit) or not Channel.validBranch(published_branch) then
        return
    end
    local assets = uploadedAssets(release)
    if assets[Channel.assetName(commit, false)] and assets[Channel.assetName(commit, true)] then
        return commit, published_branch
    end
end

local function fetchDevelopmentRevision(branch)
    local release, status = fetchRelease("tags/" .. Channel.release_tag)
    if status == 404 then
        return "missing"
    end
    if release then
        local commit, published_branch = developmentBuild(release)
        if commit then
            return published_branch == branch and commit or "missing"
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

local function displayRevision(revision, branch)
    return branch and (branch .. " @ " .. revision:sub(1, 7)) or revision
end

local function installEdition(revision, with_ocr, branch)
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
            return Installer.prepare(stage, revision, with_ocr, branch)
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

        rememberRunningRelease()
        local installed, err = Installer.finish(plugin, stage)
        if not installed then
            showMessage(err)
            return
        end
        update_pending_restart = true
        UIManager:askForRestart(T(_("Panels+ %1 was installed."), displayRevision(revision, branch)))
    end)
end

local function showEditions(revision, branch, build)
    local ButtonDialog = require("ui/widget/buttondialog")
    local UIManager = require("ui/uimanager")
    local T = require("ffi/util").template
    local Screen = require("device").screen
    local currently_bundled = require("src._wordfinder").hasBundledData()
    local current_label = _("%1 (Current)")
    local icon_size = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.16)
    local dialog
    local icons, labels = {}, {}
    for _, edition in ipairs({
        { label = _("Panels+"), icon = "panelsplus.tab", with_ocr = false },
        { label = _("Panels+ & OCR Models"), icon = "panelsplus.ocr", with_ocr = true },
    }) do
        if not build or (edition.with_ocr and build.ocr) or (not edition.with_ocr and build.vanilla) then
            local function choose()
                UIManager:close(dialog)
                require("ui/network/manager"):runWhenConnected(function()
                    installEdition(revision, edition.with_ocr, branch)
                end)
            end
            icons[#icons + 1] =
                { icon = edition.icon, icon_width = icon_size, icon_height = icon_size, callback = choose }
            labels[#labels + 1] = {
                text = currently_bundled == edition.with_ocr and T(current_label, edition.label) or edition.label,
                height = Screen:scaleBySize(52),
                callback = choose,
            }
        end
    end
    dialog = ButtonDialog:new({
        title = T(_("Which edition of Panels+ %1 do you want to install?"), displayRevision(revision, branch)),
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

local function hasNoUpdater(tag)
    return not isNewer(tag, "1.7.0")
end

local function noUpdaterNote()
    return _("Note: No update system")
        .. "\n"
        .. _("To change versions again after installing this build, you’ll need to install Panels+ manually.")
end

local function offerUpdate(revision, branch, reset, build)
    local T = require("ffi/util").template
    local text = _("Panels+ %1 is available.\n\nWould you like to update?")
    if reset then
        text = _("Reset Panels+ to the latest stable release, %1?")
    elseif build then
        text = _("Install Panels+ %1?")
    elseif branch then
        text = _("A Panels+ development build is available.\n\n%1\n\nWould you like to install it?")
    end
    text = T(text, displayRevision(revision, branch))
    if not branch and hasNoUpdater(revision) then
        text = text .. "\n\n" .. noUpdaterNote()
    end
    require("ui/uimanager"):show(require("ui/widget/confirmbox"):new({
        text = text,
        ok_text = reset and _("Reset…") or (build and _("Install…") or _("Update…")),
        ok_callback = function()
            showEditions(revision, branch, build)
        end,
    }))
end

local function checkRemote(fetch, onComplete, returns_table)
    if update_pending_restart then
        require("ui/uimanager"):askForRestart(_("The Panels+ update is ready."))
        return
    end
    local NetworkMgr = require("ui/network/manager")
    local Trapper = require("ui/trapper")
    NetworkMgr:runWhenConnected(function()
        Trapper:wrap(function()
            local completed, result =
                Trapper:dismissableRunInSubprocess(fetch, _("Checking for updates…"), not returns_table)
            if completed then
                onComplete(result)
            end
        end)
    end)
end

local function offerIfUsable(revision, branch, reset, build)
    if wasRejected(revision) then
        local T = require("ffi/util").template
        showMessage(
            T(
                _("Panels+ %1 failed to start on this device. Please wait for a newer release."),
                displayRevision(revision, branch)
            )
        )
    else
        offerUpdate(revision, branch, reset, build)
    end
end

local function checkStable(reset)
    local installed = dofile(plugin_dir .. "/_meta.lua").version
    local check_failed = _("Could not check for updates.")
    if not reset and not versionParts(installed) then
        showMessage(check_failed)
        return
    end
    checkRemote(fetchStableVersion, function(stable)
        if not stable then
            showMessage(check_failed)
        elseif reset or isNewer(stable, installed) then
            offerIfUsable(stable, nil, reset)
        else
            local T = require("ffi/util").template
            showMessage(T(_("Panels+ is up to date.\n\nInstalled version: %1"), installed))
        end
    end)
end

function Updates.check()
    checkStable(false)
end

function Updates.resetStable()
    checkStable(true)
end

local branch_setting = "panelsplus_development_branch"

local function selectedBranch()
    local branch = require("src._settings").read(branch_setting)
    return Channel.validBranch(branch) and branch or Channel.default_branch
end

local function historyBuild(release, earlier_nightlies)
    if type(release) ~= "table" or release.draft ~= false or type(release.tag_name) ~= "string" then
        return
    end
    local tag = release.tag_name
    if earlier_nightlies then
        if
            release.prerelease == true
            and (tag:match("^v%d+%.%d+%.%d+%-nightly$") or tag:match("^v%d+%.%d+%.%d+%-nightly%-%d+$"))
        then
            return { tag = tag, no_updater = true }
        end
    elseif release.prerelease == false and tag:match("^v%d+%.%d+%.%d+$") then
        local assets = uploadedAssets(release)
        local vanilla = assets[Channel.stableAsset(tag, false)] ~= nil
        local ocr = assets[Channel.stableAsset(tag, true)] ~= nil
        return { tag = tag, vanilla = vanilla, ocr = ocr, no_updater = hasNoUpdater(tag) }
    end
end

local function fetchHistory(earlier_nightlies)
    local builds = {}
    local page_size, page = 30, 1
    while true do
        local releases = fetchReleaseData(string.format("?per_page=%d&page=%d", page_size, page))
        if not releases then
            return
        end
        for _, release in ipairs(releases) do
            local build = historyBuild(release, earlier_nightlies)
            if build then
                builds[#builds + 1] = build
            end
        end
        if #releases < page_size then
            break
        end
        page = page + 1
    end
    if not earlier_nightlies then
        table.sort(builds, function(first, second)
            return isNewer(first.tag, second.tag)
        end)
    end
    return builds
end

local function showManualRelease(build)
    local device = require("device")
    local url = "https://github.com/KristanLaimon/PanelsPlus/releases/tag/" .. build.tag
    local message = _("Download a package from this release and install it manually:") .. "\n\n" .. url
    if build.no_updater then
        message = noUpdaterNote() .. "\n\n" .. message
    end
    if device:canOpenLink() then
        require("ui/uimanager"):show(require("ui/widget/confirmbox"):new({
            text = message,
            ok_text = _("Open release"),
            ok_callback = function()
                device:openLink(url)
            end,
        }))
    else
        showMessage(message)
    end
end

local function browseBuilds(earlier_nightlies)
    checkRemote(function()
        return fetchHistory(earlier_nightlies)
    end, function(builds)
        if not builds then
            showMessage(_("Could not load the Panels+ release history."))
            return
        end
        if #builds == 0 then
            showMessage(_("No builds are available."))
            return
        end

        local UIManager = require("ui/uimanager")
        local no_updater_label = _("Note: No update system")
        local menu
        local items = {}
        for _, build in ipairs(builds) do
            local label = build.tag
            if build.no_updater then
                label = label .. " · " .. no_updater_label
            end
            items[#items + 1] = {
                text = label,
                callback = function()
                    menu.close_callback = nil
                    UIManager:close(menu)
                    if build.vanilla or build.ocr then
                        offerIfUsable(build.tag, nil, false, build)
                    else
                        showManualRelease(build)
                    end
                end,
            }
        end
        menu = require("ui/widget/menu"):new({
            title = earlier_nightlies and _("Earlier nightly releases") or _("Stable versions"),
            item_table = items,
            multilines_show_more_text = true,
            close_callback = function()
                UIManager:close(menu)
            end,
        })
        UIManager:show(menu)
    end, true)
end

function Updates.browseStable()
    browseBuilds()
end

function Updates.browseEarlierNightlies()
    browseBuilds(true)
end

function Updates.branchText()
    return require("ffi/util").template(_("Track branch · %1"), selectedBranch())
end

function Updates.chooseBranch(menu)
    local UIManager = require("ui/uimanager")
    local dialog
    dialog = require("ui/widget/inputdialog"):new({
        title = _("Track branch"),
        input = selectedBranch(),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Save"),
                    callback = function()
                        local branch = dialog:getInputText():match("^%s*(.-)%s*$")
                        if branch == "" then
                            branch = Channel.default_branch
                        end
                        if not Channel.validBranch(branch) then
                            showMessage(_("Enter a valid Git branch name."))
                            return
                        end
                        require("src._settings").write(branch_setting, branch)
                        UIManager:close(dialog)
                        if menu then
                            menu:updateItems()
                        end
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Updates.checkDevelopment()
    local branch = selectedBranch()
    local installed_branch, installed_revision = Channel.installed(plugin_dir)
    local T = require("ffi/util").template
    checkRemote(function()
        return fetchDevelopmentRevision(branch)
    end, function(revision)
        if revision == "missing" then
            showMessage(T(_("No development build has been published for %1."), branch))
        elseif not revision then
            showMessage(T(_("Could not check development updates for %1."), branch))
        elseif installed_branch == branch and installed_revision == revision then
            showMessage(
                T(_("Panels+ development build is up to date.\n\nInstalled: %1"), displayRevision(revision, branch))
            )
        else
            offerIfUsable(revision, branch)
        end
    end)
end

function Updates.releasesText()
    rememberRunningRelease()
    local T = require("ffi/util").template
    local channel = running_channel == "nightly" and _("Nightly")
        or running_channel == "stable" and _("Stable")
        or _("Development")
    return T(_("Releases | Current %1 (%2)"), running_version, channel)
end

local function useInterfaceFont(viewer)
    if viewer.is_txt or viewer.monospace_font then
        return
    end
    local font_dir = "fonts/noto"
    if require("libs/libkoreader-lfs").attributes(font_dir .. "/NotoSans-Regular.ttf", "mode") ~= "file" then
        return
    end
    local scroll = viewer.scroll_widget
    local box = scroll.htmlbox_widget
    -- MuPDF needs the font files in its resource directory to load them for HTML.
    local css = scroll.css
        .. [[
        @font-face { font-family: changelog; src: url("NotoSans-Regular.ttf"); }
        @font-face { font-family: changelog; src: url("NotoSans-Bold.ttf"); font-weight: bold; }
        @font-face { font-family: changelog; src: url("NotoSans-Italic.ttf"); font-style: italic; }
        @font-face { font-family: changelog; src: url("NotoSans-BoldItalic.ttf"); font-weight: bold; font-style: italic; }
        body { font-family: changelog; }
    ]]
    box:free()
    box:setContent(scroll.html_body, css, scroll.default_font_size, scroll.is_xhtml, nil, font_dir)
    scroll:resetScroll()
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
    local TextViewer = require("ui/widget/textviewer")
    local supports_markdown = TextViewer.html_text_formats and TextViewer.html_text_formats.md
    if supports_markdown then
        local BaseViewer = TextViewer
        TextViewer = BaseViewer:extend({
            init = function(self, reinit)
                BaseViewer.init(self, reinit)
                useInterfaceFont(self)
            end,
        })
    end
    require("ui/uimanager"):show(TextViewer:new({
        title = _("Panels+ Changelog"),
        text = changelog,
        text_format = supports_markdown and "md" or nil,
    }))
end

return Updates
