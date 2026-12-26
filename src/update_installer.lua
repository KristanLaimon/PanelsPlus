--[[
Panels+
File: src/update_installer.lua
Name: Update installer
Description: Stages and validates an official release before replacing the installed package.
Author: KristanLaimon
Year: 2026
Copyright (c) 2026 KristanLaimon
License: MIT; see the repository LICENSE file.
SPDX-License-Identifier: MIT
]]
local _ = require("gettext")
local lfs = require("libs/libkoreader-lfs")
local ffiutil = require("ffi/util")
local Channel = require("src.update_channel")

local Installer = {}
local releases_url = "https://github.com/KristanLaimon/PanelsPlus/releases"
local max_zip_bytes = 16 * 1024 * 1024
local max_unpacked_bytes = 64 * 1024 * 1024
local stage_locks = {}
local bootstrap_file = (debug.getinfo(1, "S").source:match("^@(.+/)") or "src/") .. "update_bootstrap.lua"

local function removeTree(path)
    local mode = lfs.symlinkattributes(path, "mode")
    if mode == "directory" then
        for name in lfs.dir(path) do
            if name ~= "." and name ~= ".." then
                removeTree(path .. "/" .. name)
            end
        end
        assert(lfs.rmdir(path))
    elseif mode then
        assert(os.remove(path))
    end
end

local function cleanStage(stage)
    local ok, err = pcall(removeTree, stage)
    if not ok then
        require("logger").warn("Panels+ update cleanup failed", err)
    end
    return ok
end

local function installedPath(path)
    local plugin = lfs.symlinkattributes(path, "mode") == "directory" and ffiutil.realpath(path)
    if plugin and plugin:match("%.koplugin$") and not lfs.symlinkattributes(plugin .. "/.git") then
        return plugin
    end
end

local function lockStage(stage)
    local path = stage .. ".lock"
    local mode = lfs.symlinkattributes(path, "mode")
    if stage_locks[stage] or (mode and mode ~= "file") then
        return false
    end
    local file = io.open(path, "a+b")
    if not file then
        return false
    end
    if not lfs.lock(file, "w") then
        file:close()
        return false
    end
    stage_locks[stage] = file
    return true
end

local function unlockStage(stage)
    local file = stage_locks[stage]
    if file then
        stage_locks[stage] = nil
        file:close()
    end
end

local function discardStage(plugin, stage)
    local mode = lfs.symlinkattributes(stage, "mode")
    if not mode then
        return true
    end
    if mode ~= "directory" then
        return false
    end
    if
        lfs.symlinkattributes(stage .. "/previous")
        and (
            lfs.symlinkattributes(plugin .. "/main.lua", "mode") ~= "file"
            or lfs.symlinkattributes(plugin .. "/_meta.lua", "mode") ~= "file"
        )
    then
        return false
    end
    return cleanStage(stage)
end

function Installer.recover(path)
    local plugin = installedPath(path)
    local stage = plugin and plugin .. ".update"
    if stage and lfs.symlinkattributes(stage, "mode") == "directory" and lockStage(stage) then
        discardStage(plugin, stage)
        unlockStage(stage)
    end
end

function Installer.clean(stage)
    local root = ffiutil.dirname(stage)
    cleanStage(root)
    unlockStage(root)
end

function Installer.begin(path)
    local plugin = installedPath(path)
    if not plugin then
        return nil, _("Install this update into a regular Panels+ plugin folder. Update development copies with Git.")
    end

    local root = plugin .. ".update"
    if not lockStage(root) then
        return nil, _("The Panels+ update folder is locked or could not be opened.")
    end
    if not discardStage(plugin, root) or not lfs.mkdir(root) then
        unlockStage(root)
        return nil, ffiutil.template(_("Could not create the Panels+ update folder: %1"), root)
    end
    local seconds, microseconds = ffiutil.gettime()
    local stage = string.format("%s/%d-%06d", root, seconds, microseconds)
    if not lfs.mkdir(stage) then
        Installer.clean(stage)
        return nil, ffiutil.template(_("Could not create the Panels+ update folder: %1"), stage)
    end
    return plugin, stage
end

local function mkdir(path)
    if lfs.symlinkattributes(path, "mode") ~= "directory" then
        assert(lfs.mkdir(path))
    end
end

local function writeFile(path, content)
    local file = assert(io.open(path, "wb"))
    local written = file:write(content)
    local closed = file:close()
    assert(written and closed)
end

local function prepareBoot(package_dir, tag)
    assert(loadfile(bootstrap_file))
    local file = assert(io.open(bootstrap_file, "rb"))
    local bootstrap = file:read("*a")
    file:close()
    assert(os.rename(package_dir .. "/main.lua", package_dir .. "/panelsplus_main.lua"))
    writeFile(package_dir .. "/main.lua", bootstrap)
    writeFile(package_dir .. "/.panelsplus-pending", tag)
end

local function unpack(zip, package_dir, version, with_ocr)
    local reader
    local ok, err = pcall(function()
        local available, archiver = pcall(require, "ffi/archiver")
        if not available then
            assert(tostring(archiver):find("module 'ffi/archiver' not found", 1, true), archiver)
            archiver = require("src.update_zip_reader")
        end
        reader = archiver.Reader:new()
        assert(reader:open(zip), reader.err)
        mkdir(package_dir)
        local seen, total_bytes, entries = {}, 0, 0
        local legacy = version == "1.2.0" or version == "1.3.0"
        local expected_root = legacy and "panels_plus.koplugin" or "panelsplus.koplugin"
        for entry in reader:iterate() do
            local directory = entry.mode == "directory"
            local root, relative = entry.path:match("^([^/]+)/(.*)$")
            assert(root == expected_root, "Unexpected package directory")
            if directory then
                relative = relative:gsub("/$", "")
            end
            assert(directory or entry.mode == "file", "Unexpected entry type")
            assert(not relative:find("[\\:%c]") and not relative:find("//", 1, true), "Invalid entry path")
            assert(relative ~= "" or directory, "Missing file name")
            assert(not seen[relative], "Duplicate entry")
            seen[relative] = entry.mode
            entries = entries + 1
            assert(entries <= 2048, "Too many entries")

            local path = package_dir
            for part in relative:gmatch("[^/]+") do
                assert(part:sub(1, 1) ~= ".", "Invalid path component")
                mkdir(path)
                path = path .. "/" .. part
            end
            assert(path == package_dir .. (relative ~= "" and "/" .. relative or ""), "Noncanonical entry path")
            if directory then
                mkdir(path)
            else
                local size = assert(tonumber(entry.size))
                total_bytes = total_bytes + size
                assert(size >= 0 and size <= max_zip_bytes and total_bytes <= max_unpacked_bytes, "Archive too large")
                local content = reader:extractToMemory(entry.path)
                assert(content and #content == size, "Incomplete archive entry")
                local file = assert(io.open(path, "wb"))
                local written = file:write(content)
                local closed = file:close()
                assert(written and closed, "Could not save archive entry")
            end
        end
        assert(not reader.err and seen["main.lua"] == "file" and seen["_meta.lua"] == "file", "Incomplete package")
        assert(loadfile(package_dir .. "/main.lua"))
        local file = assert(io.open(package_dir .. "/_meta.lua", "rb"))
        local metadata = file:read("*a")
        file:close()
        local package_version = metadata:match('version%s*=%s*"([^"]+)"')
        assert(
            (package_version and (not version or package_version == version)) or (legacy and not package_version),
            "Wrong package version"
        )
        for _, language in ipairs({ "eng", "spa" }) do
            local model = seen["data/ocr/" .. language .. "_fast.traineddata"] == "file"
            assert(model == with_ocr, "Wrong OCR edition")
        end
    end)
    if reader then
        reader:close()
    end
    if not ok then
        require("logger").warn("Panels+ invalid update archive", err)
    end
    return ok
end

function Installer.prepare(stage, revision, with_ocr, branch)
    local tag, asset, version
    if branch then
        if not Channel.validBranch(branch) or not Channel.validCommit(revision) then
            return _("Invalid Panels+ development build.")
        end
        tag = Channel.release_tag
        asset = Channel.assetName(revision, with_ocr)
    else
        version = revision:match("^v?(%d+%.%d+%.%d+)$")
        if not version then
            return _("Invalid Panels+ release version.")
        end
        tag = revision
        asset = Channel.stableAsset(revision, with_ocr)
    end
    local url = releases_url .. "/download/" .. tag .. "/" .. asset
    local zip = stage .. "/update.zip"
    local command = require("util").shell_escape({
        "curl",
        "-q",
        "--fail",
        "--silent",
        "--show-error",
        "--location",
        "--max-redirs",
        "4",
        "--proto",
        "=https",
        "--proto-redir",
        "=https",
        "--connect-timeout",
        "15",
        "--max-time",
        "180",
        "--max-filesize",
        tostring(max_zip_bytes),
        "--output",
        zip,
        "--",
        url,
    })
    local status = os.execute(command)
    local size = lfs.attributes(zip, "size")
    if (status ~= 0 and status ~= true) or not size or size == 0 or size > max_zip_bytes then
        os.remove(zip)
        return _("Could not download the Panels+ update. You can download it manually from:") .. "\n\n" .. releases_url
    end
    local unpacked = unpack(zip, stage .. "/package", version, with_ocr)
    os.remove(zip)
    if not unpacked then
        return _("The downloaded Panels+ package could not be verified or unpacked.")
    end
    local package_dir = stage .. "/package"
    if branch then
        local built_branch, built_revision = Channel.installed(package_dir)
        if built_branch ~= branch or built_revision ~= revision then
            return _("The downloaded package does not match the requested development build.")
        end
    end
    local boot_ready, err = pcall(prepareBoot, package_dir, revision)
    if not boot_ready then
        require("logger").warn("Panels+ could not prepare update recovery", err)
        return _("Could not prepare recovery for the Panels+ update.")
    end
    return "ok"
end

function Installer.finish(plugin, stage)
    local root = ffiutil.dirname(stage)
    local previous = plugin .. ".backup"
    local older = plugin .. ".backup-retiring"
    if lfs.symlinkattributes(older) then
        Installer.clean(stage)
        return nil, _("Could not rotate the Panels+ backup. Restart KOReader and try again.")
    end
    if
        Channel.installed(plugin)
        and lfs.symlinkattributes(previous, "mode") == "directory"
        and not Channel.installed(previous)
    then
        local current = stage .. "/previous-development"
        if not os.rename(plugin, current) then
            Installer.clean(stage)
            return nil, _("Could not move the previous Panels+ installation.")
        end
        if not os.rename(stage .. "/package", plugin) then
            if not os.rename(current, plugin) then
                unlockStage(root)
                return nil,
                    ffiutil.template(
                        _("Could not restore the previous Panels+ installation. It is saved in %1."),
                        current
                    )
            end
            Installer.clean(stage)
            return nil, _("Could not replace the Panels+ installation.")
        end
        Installer.clean(stage)
        return true
    end
    local had_backup = lfs.symlinkattributes(previous, "mode") == "directory"
    if lfs.symlinkattributes(previous) and (not had_backup or not os.rename(previous, older)) then
        Installer.clean(stage)
        return nil, _("Could not move the existing Panels+ backup.")
    end
    if not os.rename(plugin, previous) then
        if had_backup then
            os.rename(older, previous)
        end
        Installer.clean(stage)
        return nil, _("Could not move the previous Panels+ installation.")
    end
    if not os.rename(stage .. "/package", plugin) then
        if not os.rename(previous, plugin) then
            unlockStage(root)
            return nil,
                ffiutil.template(_("Could not restore the previous Panels+ installation. It is saved in %1."), previous)
        end
        if had_backup then
            os.rename(older, previous)
        end
        Installer.clean(stage)
        return nil, _("Could not replace the Panels+ installation.")
    end
    Installer.clean(stage)
    return true
end

return Installer
