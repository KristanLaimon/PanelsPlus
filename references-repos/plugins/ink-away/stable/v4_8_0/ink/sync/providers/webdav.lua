--[[
WebDAV, for the cloud sync (see ink/sync/providers.lua for what a provider is):
Nextcloud, ownCloud, a NAS, or any server that speaks WebDAV.

Signing in is a form: the server's WebDAV address, a user name and a password
(an app password where the server has them). They are checked by making Ink
Away's folder there ("Ink Away" inside the address) and reading it back. The
password is kept in the sync's own account file, readable by the owner only,
and goes only to that server, over HTTPS whose certificate is checked.

A file's revision is the ETag the server gives it. WebDAV has no list of
changes and no versions, so every sync reads the folder whole (one request per
folder inside it) and "Earlier versions" is not offered. An upload names the
ETag it builds on (If-Match), or that the file must be new (If-None-Match), so
a file changed meanwhile is never overwritten.
]]

local Common = require("ink/sync/providers/common")
local Errors = require("ink/sync/errors")
local Hash = require("ink/sync/hash")
local Http = require("ink/sync/http")
local _ = require("ink/l10n")

local WebDAV = {}
WebDAV.__index = WebDAV

WebDAV.id = "webdav"
WebDAV.name = "WebDAV"
WebDAV.AUTH = "form"
WebDAV.VERSIONS = false
WebDAV.FOLDER = "Ink Away"

-- What the connect screen says about it, and where to find the details.
WebDAV.INTRO = _("Nextcloud, ownCloud, a NAS or any WebDAV server. Ink Away keeps its notebooks in an \"Ink Away\" folder there.")
WebDAV.HELP = _("On Nextcloud, the WebDAV address is in Files settings, at the bottom left, and an app password is made under Settings, Security.")

-- What the sign-in asks for, in order.
WebDAV.FORM = {
    { id = "url", label = _("WebDAV address"), hint = "https://cloud.example.com/remote.php/dav/files/NAME/" },
    { id = "user", label = _("User name") },
    { id = "password", label = _("Password or app password"), secret = true },
}

local PROPFIND = '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop>'
    .. '<d:resourcetype/><d:getetag/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>'

------------------------------------------------------------------------------
-- Addresses
------------------------------------------------------------------------------

local function unescape(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- The address typed, tidied: https only, one slash at the end. Or nil.
function WebDAV.cleanUrl(url)
    url = tostring(url or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if not url:match("^https://[^/%s]+") or url:find("%s") then return nil end
    if url:sub(-1) ~= "/" then url = url .. "/" end
    return url
end

-- The decoded path of an address or an href ("/remote.php/dav/files/me/Ink Away/").
local function pathOf(href)
    local p = href:match("^https?://[^/]+(/.*)$") or href
    return unescape(p)
end

------------------------------------------------------------------------------
-- A signed-in provider
------------------------------------------------------------------------------

-- `account`: { provider, url (Ink Away's folder, ending in /), user, secret }.
function WebDAV.new(account, opts)
    opts = opts or {}
    local host = (account.url or ""):match("^https://([^/:]+)")
    return setmetatable({ account = account, HOSTS = { host and host:lower() or "" }, now = opts.now or os.time,
        base_path = pathOf(account.url or "") }, WebDAV)
end

-- A request to `rel` (a path inside the folder; "" for the folder itself).
function WebDAV:request(method, rel, spec)
    spec = spec or {}
    local a = self.account
    spec.url = a.url .. Common.urlpath(rel or "")
    spec.method = method
    spec.hosts = self.HOSTS
    spec.headers = spec.headers or {}
    spec.headers["Authorization"] = "Basic " .. Hash.base64((a.user or "") .. ":" .. (a.secret or ""))
    return Http.request(spec)
end

-- What a reply means as an error.
local function replyError(reply)
    return Common.statusError(reply)
end
WebDAV.replyError = replyError

-- The <response> entries of a multistatus body: { path, etag, size, dir, mtime }.
function WebDAV.parseMultistatus(body)
    -- (namespace prefixes dropped: <d:href>, <D:href> and <href> read the same)
    body = tostring(body or ""):gsub("<(/?)[%w_%-%.]+:", "<%1")
    local out = {}
    for resp in body:gmatch("<response[%s>].-</response>") do
        local href = resp:match("<href[^>]*>%s*(.-)%s*</href>")
        if href then
            -- (a property the server has not got is in a propstat of its own with a 404)
            local props = {}
            for ps in resp:gmatch("<propstat[%s>].-</propstat>") do
                local status = ps:match("<status[^>]*>(.-)</status>") or ""
                if status:find(" 200", 1, true) then props[#props + 1] = ps end
            end
            if #props == 0 then props[1] = resp end
            local all = table.concat(props)
            local etag = all:match("<getetag[^>]*>%s*(.-)%s*</getetag>")
            if etag then etag = etag:gsub("&quot;", '"') end
            local size = tonumber(all:match("<getcontentlength[^>]*>%s*(%d+)%s*</getcontentlength>") or "")
            local dir = all:find("<collection", 1, true) ~= nil
            local mtime = all:match("<getlastmodified[^>]*>%s*(.-)%s*</getlastmodified>")
            out[#out + 1] = { path = pathOf((href:gsub("&amp;", "&"))), etag = etag ~= "" and etag or nil, size = size,
                dir = dir, modified = mtime }
        end
    end
    return out
end

-- The path of an entry inside the folder, or nil for the folder itself or one outside it.
function WebDAV:relOf(path)
    local base = self.base_path
    if path:sub(1, #base) ~= base then return nil end
    local rel = path:sub(#base + 1):gsub("/+$", "")
    return rel ~= "" and rel or nil
end

-- PROPFIND `rel` at `depth`. Returns the entries, or nil and an error.
function WebDAV:propfind(rel, depth)
    local reply, err = self:request("PROPFIND", rel, { body = PROPFIND,
        headers = { ["Depth"] = tostring(depth), ["Content-Type"] = "application/xml; charset=utf-8" } })
    if not reply then return nil, err end
    if reply.code ~= 207 then return nil, replyError(reply), reply end
    return WebDAV.parseMultistatus(reply.body)
end

-- A file's record from its entry.
local function meta(rel, e)
    return { rel = rel, rev = e.etag or (tostring(e.modified) .. "/" .. tostring(e.size)), size = e.size }
end

-- Who is signed in.
function WebDAV:accountInfo()
    local a = self.account
    local host = self.HOSTS[1]
    return { id = (a.user or "") .. "@" .. a.url, name = (a.user or "") .. " \u{00B7} " .. host, email = "" }
end

-- Every file in the folder (WebDAV has no list of changes: each run reads it
-- whole, a request per folder, as many servers refuse Depth: infinity).
function WebDAV:list(_cursor)
    local entries, queue, seen = {}, { "" }, {}
    while #queue > 0 do
        local rel = table.remove(queue, 1)
        local list, err = self:propfind(rel, 1)
        if not list then return nil, err end
        for _i, e in ipairs(list) do
            local r = self:relOf(e.path)
            if r and r ~= rel and not seen[r] then
                seen[r] = true
                if e.dir then queue[#queue + 1] = r
                else entries[#entries + 1] = meta(r, e) end
            end
        end
    end
    return { entries = entries, cursor = "full", reset = true }
end

-- The record of one file as the server has it now, or nil and an error.
function WebDAV:stat(rel)
    local list, err, reply = self:propfind(rel, 0)
    if not list then
        if reply and reply.code == 404 then return nil, Errors.make("IA-S307", rel) end
        return nil, err
    end
    for _i, e in ipairs(list) do
        if not e.dir then return meta(rel, e) end
    end
    return nil, Errors.make("IA-S307", rel)
end

-- Fetch the current version of `rel` into `dest` (WebDAV keeps no others).
function WebDAV:download(rel, _rev, dest)
    local reply, err = self:request("GET", rel, { sink_file = dest })
    if not reply then return nil, err end
    if reply.code ~= 200 then
        os.remove(dest)
        return nil, replyError(reply)
    end
    local f = io.open(dest, "rb")
    local size = f and f:seek("end") or 0
    if f then f:close() end
    local etag = reply.headers["etag"]
    if etag then return { rel = rel, rev = etag, size = size } end
    local m, serr = self:stat(rel)
    if not m then os.remove(dest); return nil, serr end
    m.size = size
    return m
end

-- Make the folders on the way to `rel` (each answered 201, or 405 when it is there).
function WebDAV:makeParents(rel)
    local path = ""
    for part in rel:gmatch("([^/]+)/") do
        path = path .. part .. "/"
        local reply, err = self:request("MKCOL", path)
        if not reply then return nil, err end
        if reply.code ~= 201 and reply.code ~= 405 and reply.code ~= 301 then return nil, replyError(reply) end
    end
    return true
end

-- Send the file at `src` as `rel`. `expect` is the ETag it builds on (nil: it must be new).
function WebDAV:upload(src, rel, expect)
    local f, ferr = io.open(src, "rb")
    if not f then return nil, Errors.make("IA-S401", ferr) end
    local size = f:seek("end")
    f:close()
    local function put()
        local headers = { ["Content-Type"] = "application/octet-stream" }
        if expect then headers["If-Match"] = expect else headers["If-None-Match"] = "*" end
        return self:request("PUT", rel, { body_file = src, headers = headers })
    end
    local reply, err = put()
    if not reply then return nil, err end
    if reply.code == 409 then
        -- (a folder on the way is missing)
        local ok, merr = self:makeParents(rel)
        if not ok then return nil, merr end
        reply, err = put()
        if not reply then return nil, err end
    end
    if reply.code ~= 200 and reply.code ~= 201 and reply.code ~= 204 then return nil, replyError(reply) end
    local etag = reply.headers["etag"] or reply.headers["oc-etag"]
    if etag then return { rel = rel, rev = etag, size = size } end
    return self:stat(rel)
end

-- Delete `rel`; `rev` (if given) must still be its ETag.
function WebDAV:delete(rel, rev)
    local reply, err = self:request("DELETE", rel, { headers = rev and { ["If-Match"] = rev } or nil })
    if not reply then return nil, err end
    if reply.code == 404 then return true end
    if reply.code ~= 200 and reply.code ~= 204 then return nil, replyError(reply) end
    return true
end

function WebDAV:revisions() return nil, Errors.make("IA-S308") end
function WebDAV:restore() return nil, Errors.make("IA-S308") end

------------------------------------------------------------------------------
-- Signing in
------------------------------------------------------------------------------

-- Check the details in `values` ({ url, user, password }) by making Ink Away's
-- folder on the server and reading it. Returns the account record, or nil and
-- an error.
function WebDAV.connect(values)
    local url = WebDAV.cleanUrl(values.url)
    if not url then return nil, Errors.make("IA-S209", "not an https address") end
    local user = tostring(values.user or ""):gsub("^%s+", ""):gsub("%s+$", "")
    local secret = tostring(values.password or "")
    local top = WebDAV.new({ provider = "webdav", url = url, user = user, secret = secret })
    local list, err, reply = top:propfind("", 0)
    if not list then
        if reply and reply.code == 401 then return nil, Errors.make("IA-S208", "HTTP 401") end
        if reply then return nil, Errors.make("IA-S209", "HTTP " .. tostring(reply.code)) end
        return nil, err
    end
    local acct = { provider = "webdav", url = url .. Common.urlpath(WebDAV.FOLDER) .. "/", user = user, secret = secret }
    local inst = WebDAV.new(acct)
    local made, merr = top:request("MKCOL", WebDAV.FOLDER .. "/")
    if not made then return nil, merr end
    if made.code ~= 201 and made.code ~= 405 and made.code ~= 301 then return nil, replyError(made) end
    local again, aerr = inst:propfind("", 0)
    if not again then return nil, aerr end
    return acct
end

return WebDAV
