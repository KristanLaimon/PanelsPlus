--[[
Panels+
File: src/update_bootstrap.lua
Name: Update recovery bootstrap
Description: The installer copies this entry point from the running version before it activates an update.
Author: KristanLaimon
Year: 2026
Copyright (c) 2026 KristanLaimon
License: MIT; see the repository LICENSE file.
SPDX-License-Identifier: MIT
]]
local lfs = require("libs/libkoreader-lfs")
local ffiutil = require("ffi/util")
local logger = require("logger")
local _ = require("gettext")
local T = ffiutil.template

local plugin = assert(debug.getinfo(1, "S").source:match("^@(.*)/main%.lua$"))
local main = plugin .. "/panelsplus_main.lua"
local pending = plugin .. "/.panelsplus-pending"
local booting = plugin .. "/.panelsplus-booting"
local backup = plugin .. ".backup"
local retiring = plugin .. ".backup-retiring"
local rejected = plugin .. ".update-rejected"
local rolled_back = false

local function readVersion(path)
    local file = io.open(path, "rb")
    if file then
        local version = file:read(256)
        file:close()
        return version
    end
end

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

local function discard(path)
    local ok, err = pcall(removeTree, path)
    if not ok then
        logger.warn("Panels+ could not remove an old update directory", path, err)
    end
end

local function reportRollback(version, restart)
    local message = T(_("Oops! Panels+ %1 ran into a critical error. The previous version was restored."), version)
        .. "\n\n"
        .. _("Please report the issue on GitHub and wait for a newer release.")
        .. "\nhttps://github.com/KristanLaimon/PanelsPlus/issues"
    local UIManager = require("ui/uimanager")
    if restart then
        UIManager:askForRestart(message .. "\n\n" .. _("Restart or reopen KOReader to load the restored version."))
    else
        UIManager:nextTick(function()
            UIManager:show(require("ui/widget/infomessage"):new({ text = message }))
        end)
    end
end

local function restore(version, reason, restart)
    if rolled_back then
        return false
    end
    rolled_back = true
    logger.err("Panels+ update failed", version, reason)

    local seconds, microseconds = ffiutil.gettime()
    local failed = string.format("%s.update-failed-%d-%06d", plugin, seconds, microseconds)
    if not os.rename(plugin, failed) then
        return false
    end
    if not os.rename(backup, plugin) then
        os.rename(failed, plugin)
        return false
    end
    if lfs.symlinkattributes(retiring, "mode") == "directory" and not os.rename(retiring, backup) then
        logger.warn("Panels+ could not rotate the restored backup", retiring)
    end
    local file = io.open(rejected, "wb")
    if file then
        file:write(version)
        file:close()
    end
    discard(failed)
    reportRollback(version, restart)
    return true
end

if lfs.symlinkattributes(backup, "mode") ~= "directory" then
    return dofile(main)
end

local interrupted_version = readVersion(booting)
if interrupted_version then
    assert(restore(interrupted_version, "First startup did not finish", false), "Panels+ could not restore " .. backup)
    return dofile(plugin .. "/main.lua")
end

local version = readVersion(pending)
if version then
    assert(os.rename(pending, booting))
end

local function loadPlugin()
    local meta = dofile(plugin .. "/_meta.lua")
    local development = readVersion(plugin .. "/data/development-build")
    version = version
        or (development and development:match("^[^\n]+\n([0-9a-f]+)\n"))
        or (meta.version and "v" .. meta.version)
        or _("update")
    local class = dofile(main)
    assert(type(class) == "table" and type(class.new) == "function" and not class.disabled, "Invalid Panels+ plugin")
    return class
end

local ok, class = xpcall(loadPlugin, debug.traceback)
if not ok then
    assert(restore(version or _("update"), class, true), "Panels+ could not restore " .. backup)
    return { disabled = true }
end

local function guarded(callback)
    return function(self, ...)
        if rolled_back then
            return false
        end
        local args = { n = select("#", ...), ... }
        local succeeded, result = xpcall(function()
            return callback(self, unpack(args, 1, args.n))
        end, debug.traceback)
        if not succeeded then
            assert(restore(version, result, true), "Panels+ could not restore " .. backup)
            error(result, 0)
        end
        return result
    end
end

for _, name in ipairs({ "onReadSettings", "onReaderReady" }) do
    if class[name] then
        class[name] = guarded(class[name])
    end
end

local new = class.new
class.new = guarded(function(self, attr)
    local instance = assert(new(self, attr))
    require("ui/uimanager"):nextTick(function()
        if not rolled_back then
            if not lfs.symlinkattributes(booting) or os.remove(booting) then
                discard(retiring)
            end
        end
    end)
    return instance
end)

return class
