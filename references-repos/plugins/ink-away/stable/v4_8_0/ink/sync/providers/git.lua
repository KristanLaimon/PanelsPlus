--[[
A git repository, for the cloud sync (see ink/sync/providers.lua for what a
provider is): on GitHub, or on a Gitea or Forgejo server such as Codeberg.

A reader can't run git itself, so this speaks the hosting service's web API:
the files are read from the branch's tree, and each file sent or deleted is one
commit on the branch, so the repository's history holds every version and any
of them can be brought back (here through "Earlier versions", or with git
anywhere else). Everything lives in an "Ink Away" folder in the repository.

Signing in is a form: the repository's address and an access token that may
read and write its contents. The token is kept in the sync's own account file,
readable by the owner only, and goes only to that service, over HTTPS whose
certificate is checked.

A file's revision is its git blob id (the SHA-1 of its bytes, as git counts
them), so a download is checked against it, and two readers that hold the same
notebook find out without sending it. An upload names the blob it builds on, so
a file changed meanwhile is refused (409) and never overwritten.
]]

local Common = require("ink/sync/providers/common")
local Errors = require("ink/sync/errors")
local Hash = require("ink/sync/hash")
local Http = require("ink/sync/http")
local Json = require("ink/sync/json")
local _ = require("ink/l10n")

local Git = {}
Git.__index = Git

Git.id = "git"
Git.name = "Git"
Git.AUTH = "form"
Git.FOLDER = "Ink Away"
Git.USER_AGENT = "Ink-Away-KOReader-plugin"
Git.B64_BLOCK = 3 * 64 * 1024   -- bytes read at a time when a file is encoded to send

-- What the connect screen says about it, and where to find the details.
Git.INTRO = _("A repository on GitHub, Codeberg or another Gitea or Forgejo server. Each notebook sent is a commit, so any earlier version can be brought back. Ink Away keeps its files in an \"Ink Away\" folder there.")
Git.HELP = _("Use a private repository. On GitHub, make a fine-grained token for that repository only, with Contents set to Read and write. On Gitea or Forgejo, make a token that may read and write repositories.")

-- What the sign-in asks for, in order.
Git.FORM = {
    { id = "repo", label = _("Repository address"), hint = "github.com/NAME/notes" },
    { id = "token", label = _("Access token"), secret = true },
}

------------------------------------------------------------------------------
-- Addresses
------------------------------------------------------------------------------

-- The repository in what was typed ("github.com/me/notes", an https or ssh
-- address, with or without .git): host, owner, name. Or nil.
function Git.parseRepo(s)
    s = tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:gsub("^https?://", ""):gsub("^ssh://", ""):gsub("^git@([^:/]+):", "%1/"):gsub("^[^@/]+@", "")
    s = s:gsub("%.git/?$", ""):gsub("/+$", "")
    local host, owner, name = s:match("^([%w%-%.]+%.[%a]+)/([%w%-%._]+)/([%w%-%._]+)$")
    if not host then return nil end
    return host:lower(), owner, name
end

-- What a host speaks: GitHub's API, else Gitea's (Forgejo and Codeberg too).
local function flavour(host) return host == "github.com" and "github" or "gitea" end

-- The API address of the repository, and the hosts it may speak to.
local function apiOf(host, owner, name)
    if flavour(host) == "github" then
        return "https://api.github.com/repos/" .. owner .. "/" .. name, { "api.github.com" }, "https://api.github.com"
    end
    return "https://" .. host .. "/api/v1/repos/" .. owner .. "/" .. name, { host }, "https://" .. host .. "/api/v1"
end

------------------------------------------------------------------------------
-- A signed-in provider
------------------------------------------------------------------------------

-- `account`: { provider, host, owner, repo, branch, secret (the token) }.
function Git.new(account, opts)
    opts = opts or {}
    local api, hosts, root = apiOf(account.host or "", account.owner or "", account.repo or "")
    return setmetatable({ account = account, api = api, root = root, HOSTS = hosts, now = opts.now or os.time,
        dir = opts.dir, github = flavour(account.host or "") == "github" }, Git)
end

-- What a reply means as an error (GitHub says "rate limit" with a 403).
function Git:replyError(reply)
    local h = reply.headers or {}
    if (reply.code == 403 or reply.code == 429) and (h["x-ratelimit-remaining"] == "0" or h["retry-after"]) then
        local reset = tonumber(h["x-ratelimit-reset"] or "")
        local after = tonumber(h["retry-after"] or "") or (reset and math.max(5, reset - self.now())) or 60
        return Errors.make("IA-S302", "HTTP " .. tostring(reply.code) .. " rate limit", after)
    end
    return Common.statusError(reply)
end

-- A request to the API: `path` after the repository's address ("" for it), or
-- a whole address when it starts with https.
function Git:call(method, path, spec)
    spec = spec or {}
    spec.url = path:match("^https://") and path or (self.api .. path)
    spec.method = method
    spec.hosts = self.HOSTS
    spec.headers = spec.headers or {}
    local h = spec.headers
    h["Authorization"] = (self.github and "Bearer " or "token ") .. (self.account.secret or "")
    h["User-Agent"] = Git.USER_AGENT
    h["Accept"] = h["Accept"] or (self.github and "application/vnd.github+json" or "application/json")
    if self.github then h["X-GitHub-Api-Version"] = "2022-11-28" end
    return Http.request(spec)
end

-- A call whose answer is JSON. Returns the table, or nil, an error and the reply.
function Git:json(method, path, body)
    local spec = body and { body = Json.encode(body), headers = { ["Content-Type"] = "application/json" } } or nil
    local reply, err = self:call(method, path, spec)
    if not reply then return nil, err end
    if reply.code < 200 or reply.code > 299 then return nil, self:replyError(reply), reply end
    local v = Json.decode(reply.body or "")
    if type(v) ~= "table" then return nil, Errors.make("IA-S304", "reply is not JSON"), reply end
    return v
end

-- The path in the repository of `rel`, encoded for an address.
local function repoPath(rel) return Common.urlpath(Git.FOLDER .. "/" .. rel) end

-- Who is signed in: the repository, and the account the token belongs to.
function Git:accountInfo()
    local a = self.account
    local who = self:json("GET", self.root .. "/user")
    return { id = a.host .. "/" .. a.owner .. "/" .. a.repo, name = a.owner .. "/" .. a.repo,
        email = who and (who.login or who.username) or "" }
end

-- An empty repository has no tree yet: is this one empty (and not missing)?
function Git:isEmpty(reply)
    if self.github and reply.code == 409 then return true end
    local v = self:json("GET", "")
    return v ~= nil and v.empty == true
end

-- Every file in the folder on the branch: { entries, cursor, reset }.
function Git:list(_cursor)
    local entries, prefix = {}, Git.FOLDER .. "/"
    local page = 1
    while true do
        local q = "/git/trees/" .. Common.urlencode(self.account.branch) .. "?recursive=1"
            .. (self.github and "" or ("&per_page=1000&page=" .. page))
        local v, err, reply = self:json("GET", q)
        if not v then
            if reply and (reply.code == 404 or reply.code == 409) and self:isEmpty(reply) then break end
            if reply and reply.code == 404 then return nil, Errors.make("IA-S210", "no tree") end
            return nil, err
        end
        for _i, e in ipairs(v.tree or {}) do
            if e.type == "blob" and type(e.path) == "string" and e.path:sub(1, #prefix) == prefix then
                entries[#entries + 1] = { rel = e.path:sub(#prefix + 1), rev = e.sha, size = tonumber(e.size), hash = e.sha }
            end
        end
        if self.github or not v.truncated then break end
        page = page + 1
    end
    return { entries = entries, cursor = "full", reset = true }
end

-- The record of `rel` as the branch has it now, or nil and IA-S307.
function Git:stat(rel)
    local listing, err = self:list()
    if not listing then return nil, err end
    for _i, e in ipairs(listing.entries) do
        if e.rel == rel then return e end
    end
    return nil, Errors.make("IA-S307", rel)
end

-- The record of a file just written to `dest`.
local function localMeta(rel, dest)
    local sha, size = Hash.gitBlob(dest)
    if not sha then return nil, Errors.make("IA-S402", size) end
    return { rel = rel, rev = sha, size = size, hash = sha }
end

-- Fetch raw bytes into `dest` from `path` (after the repository's address).
function Git:fetchRaw(path, dest)
    local reply, err = self:call("GET", path, { sink_file = dest,
        headers = { ["Accept"] = self.github and "application/vnd.github.raw+json" or "*/*" } })
    if not reply then return nil, err end
    if reply.code ~= 200 then
        local f = io.open(dest, "rb")
        reply.body = f and f:read(400) or ""
        if f then f:close() end
        os.remove(dest)
        return nil, self:replyError(reply)
    end
    return true
end

-- Fetch `rel` into `dest`: blob `rev` on GitHub, the branch's copy on Gitea.
function Git:download(rel, rev, dest)
    local ok, err
    if self.github and rev then
        ok, err = self:fetchRaw("/git/blobs/" .. rev, dest)
    elseif self.github then
        ok, err = self:fetchRaw("/contents/" .. repoPath(rel) .. "?ref=" .. Common.urlencode(self.account.branch), dest)
    else
        ok, err = self:fetchRaw("/raw/" .. repoPath(rel) .. "?ref=" .. Common.urlencode(self.account.branch), dest)
    end
    if not ok then return nil, err end
    return localMeta(rel, dest)
end

-- Write the JSON body of a commit that puts the file at `src` in the repository,
-- encoding the file a piece at a time so a big one is never held whole.
local function writeBody(src, out_path, fields)
    local inf, ierr = io.open(src, "rb")
    if not inf then return nil, ierr end
    local out, oerr = io.open(out_path, "wb")
    if not out then inf:close(); return nil, oerr end
    local head = {}
    for _i, k in ipairs({ "message", "branch", "sha" }) do
        if fields[k] then head[#head + 1] = Json.encode(k) .. ":" .. Json.encode(fields[k]) end
    end
    out:write("{", table.concat(head, ","), ',"content":"')
    while true do
        local block = inf:read(Git.B64_BLOCK)
        if not block or block == "" then break end
        out:write(Hash.base64(block))
    end
    out:write('"}')
    inf:close()
    out:close()
    return true
end

-- Send the file at `src` as `rel`, a commit on the branch. `expect` is the blob
-- it builds on (nil: it must be new).
function Git:upload(src, rel, expect)
    local body = src .. ".commit"
    local ok, werr = writeBody(src, body, { message = (expect and "Update " or "Add ") .. rel,
        branch = self.account.branch, sha = expect })
    if not ok then os.remove(body); return nil, Errors.make("IA-S401", werr) end
    -- (GitHub writes with PUT either way; Gitea makes a file with POST)
    local method = (self.github or expect) and "PUT" or "POST"
    local reply, err = self:call(method, "/contents/" .. repoPath(rel),
        { body_file = body, headers = { ["Content-Type"] = "application/json" } })
    os.remove(body)
    if not reply then return nil, err end
    if reply.code ~= 200 and reply.code ~= 201 then return nil, self:replyError(reply) end
    local v = Json.decode(reply.body or "")
    local c = type(v) == "table" and v.content
    if type(c) ~= "table" or not c.sha then return nil, Errors.make("IA-S304", "commit reply") end
    return { rel = rel, rev = c.sha, size = tonumber(c.size), hash = c.sha }
end

-- Delete `rel` (a commit); `rev`, if given, must still be its blob.
function Git:delete(rel, rev)
    if not rev then
        local m, err = self:stat(rel)
        if not m then return err.code == "IA-S307" or nil, err end
        rev = m.rev
    end
    local v, err, reply = self:json("DELETE", "/contents/" .. repoPath(rel),
        { message = "Delete " .. rel, sha = rev, branch = self.account.branch })
    if not v then
        if reply and reply.code == 404 then
            -- (gone already, or the blob is not the one named: only the first is fine)
            local now = self:stat(rel)
            if not now then return true end
            return nil, Errors.make("IA-S305", "changed meanwhile")
        end
        return nil, err
    end
    return true
end

-- The commits that changed `rel`, newest first: { { rev (the commit), mtime, current } }.
function Git:revisions(rel)
    local q = "/commits?path=" .. Common.urlencode(Git.FOLDER .. "/" .. rel) .. "&sha=" .. Common.urlencode(self.account.branch)
        .. (self.github and "&per_page=20" or "&limit=20&stat=false&files=false&verification=false")
    local v, err = self:json("GET", q)
    if not v then return nil, err end
    local out = {}
    for i, c in ipairs(v) do
        local when = type(c.commit) == "table" and type(c.commit.committer) == "table" and c.commit.committer.date
        out[#out + 1] = { rev = c.sha, mtime = Common.parseTime(when), current = i == 1 }
    end
    return out
end

-- Bring back `rel` as it was at commit `rev`: a new commit with that content.
function Git:restore(rel, rev)
    local tmp = (self.dir or os.getenv("TMPDIR") or "/tmp") .. "/inkaway-restore-" .. tostring(rev):sub(1, 12)
    local path = self.github and ("/contents/" .. repoPath(rel) .. "?ref=" .. rev) or ("/raw/" .. repoPath(rel) .. "?ref=" .. rev)
    local ok, err = self:fetchRaw(path, tmp)
    if not ok then return nil, err end
    local cur = self:stat(rel)
    local m, uerr = self:upload(tmp, rel, cur and cur.rev)
    os.remove(tmp)
    return m, uerr
end

-- A local file's hash in the kind the service gives (its git blob id).
function Git:hashFile(path) return (Hash.gitBlob(path)) end

------------------------------------------------------------------------------
-- Signing in
------------------------------------------------------------------------------

-- Check `values` ({ repo, token }): the repository must be there and the token
-- allowed to write to it. Returns the account record, or nil and an error.
function Git.connect(values)
    local host, owner, name = Git.parseRepo(values.repo)
    if not host then return nil, Errors.make("IA-S210", "not a repository address") end
    local token = tostring(values.token or ""):gsub("%s", "")
    local acct = { provider = "git", host = host, owner = owner, repo = name, secret = token }
    local inst = Git.new(acct)
    local v, err, reply = inst:json("GET", "")
    if not v then
        if reply and reply.code == 401 then return nil, Errors.make("IA-S208", "HTTP 401") end
        if reply and (reply.code == 404 or reply.code == 403) then return nil, Errors.make("IA-S210", "HTTP " .. reply.code) end
        return nil, err
    end
    if type(v.permissions) == "table" and v.permissions.push == false then
        return nil, Errors.make("IA-S210", "no write access")
    end
    acct.branch = type(v.default_branch) == "string" and v.default_branch ~= "" and v.default_branch or "main"
    acct.owner, acct.repo = (type(v.owner) == "table" and v.owner.login) or owner, v.name or name
    return acct
end

return Git
