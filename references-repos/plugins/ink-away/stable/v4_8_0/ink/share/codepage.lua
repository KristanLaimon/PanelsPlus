--[[
The web page for signing in to a cloud service whose code is too long to type
on the reader (Dropbox's is about 40 letters and digits, case matters): the
reader serves it on the home Wi-Fi while the sign-in screen is open, the phone
opens it from the QR code, taps the button that opens the service, taps Allow,
and pastes the code on the page, which hands it to the reader. The address has
a secret in it, the page takes one code only, and the code is of no use without
the one-time secret the reader kept when the sign-in started. Plain Lua apart
from the server it is handed to, so the headless tests drive it.
]]

local Http = require("ink/share/http")
local Page = require("ink/share/page")

local CodePage = {}
local esc = Http.html

CodePage.MIN, CodePage.MAX = 8, 400    -- a code's length, in characters

-- The code in `s` with its spaces and line breaks taken out, or nil when it
-- is not shaped like one (too short, too long, or a character a code never has).
function CodePage.clean(s)
    s = tostring(s or ""):gsub("%s", "")
    if #s < CodePage.MIN or #s > CodePage.MAX or not s:match("^[%w%-_%.~%+/=]+$") then return nil end
    return s
end

local SCRIPT = [==[
(function(){
var b=document.getElementById('go'),t=document.getElementById('c'),m=document.getElementById('msg');
b.onclick=function(){
var v=t.value.replace(/\s+/g,'');
if(v.length<8){m.textContent='Paste the code first.';return;}
b.disabled=true;m.textContent='Sending…';
fetch(window.IA.url+'code?c='+encodeURIComponent(v)).then(function(r){
return r.text().then(function(x){
if(r.ok){m.textContent='Sent. Look at your reader: it is connecting. You can close this page.';}
else{m.textContent=x;b.disabled=false;}});
}).catch(function(){m.textContent='Could not reach the reader. Is this phone on the same Wi-Fi?';b.disabled=false;});
};
})();
]==]

-- The page for `o`: { name = "Dropbox", auth_url, base ("/secret/"), nonce, accent }.
function CodePage.render(o)
    local name = esc(o.name)
    local card = '<div class="add"><h2>Connect ' .. name .. '</h2>'
        .. '<p>1. Tap the button, sign in and tap Allow.</p>'
        .. '<a class="btn main" href="' .. esc(o.auth_url) .. '" target="_blank" rel="noopener">Open ' .. name .. '</a>'
        .. '<p>2. ' .. name .. ' shows a code. Copy it, come back to this page and paste it here.</p>'
        .. '<textarea id="c" rows="3" autocapitalize="off" autocorrect="off" autocomplete="off" spellcheck="false" '
        .. 'style="width:100%;font:16px monospace;padding:10px;border:1px solid var(--line);border-radius:10px;'
        .. 'background:var(--card);color:inherit;margin-bottom:10px"></textarea>'
        .. '<button id="go" class="btn main">Send to the reader</button><div id="msg"></div>'
        .. '<noscript><p>Sending needs JavaScript turned on in this browser.</p></noscript></div>'
        .. '<script nonce="' .. esc(o.nonce) .. '">window.IA={url:"' .. esc(o.base) .. '"};' .. SCRIPT .. '</script>'
    return Page.render{ title = "Connect " .. o.name, card = card, accent = o.accent,
        note = "Served by your reader over your Wi-Fi. It closes when the reader's sign-in screen does." }
end

------------------------------------------------------------------------------
-- The form: for a service whose sign-in is details to type (a WebDAV server's
-- address, user name and password; a repository and its access token), typed
-- on the phone rather than on the reader's keyboard. Sent by POST, so nothing
-- of it is in an address.
------------------------------------------------------------------------------

CodePage.FORM_MAX = 8192     -- the largest form body taken, in bytes
CodePage.VALUE_MAX = 1000    -- the longest value

-- The values of `fields` ({ { id } }) in a form body, or nil and why not.
function CodePage.parseForm(body, fields)
    local got = {}
    for pair in tostring(body or ""):gmatch("[^&]+") do
        local k, v = pair:match("^([^=]*)=?(.*)$")
        got[Http.urlDecode(k)] = Http.urlDecode(v)
    end
    local out = {}
    for _i, f in ipairs(fields) do
        local v = got[f.id] or ""
        if #v > CodePage.VALUE_MAX then return nil, "Too long." end
        if v:gsub("%s", "") == "" then return nil, "Fill in every field." end
        out[f.id] = v
    end
    return out
end

local FORM_SCRIPT = [==[
(function(){
var b=document.getElementById('go'),m=document.getElementById('msg');
b.onclick=function(){
var p=[],empty=false;
window.IA.ids.forEach(function(id){var v=document.getElementById('f_'+id).value;if(!v.trim())empty=true;
p.push(encodeURIComponent(id)+'='+encodeURIComponent(v));});
if(empty){m.textContent='Fill in every field.';return;}
b.disabled=true;m.textContent='Sending…';
fetch(window.IA.url+'form',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:p.join('&')})
.then(function(r){return r.text().then(function(x){
if(r.ok){m.textContent='Sent. Look at your reader: it is connecting. You can close this page.';}
else{m.textContent=x;b.disabled=false;}});
}).catch(function(){m.textContent='Could not reach the reader. Is this phone on the same Wi-Fi?';b.disabled=false;});
};
})();
]==]

-- The form page for `o`: { name, intro, fields = { { id, label, hint, secret } }, base, nonce, accent }.
function CodePage.renderForm(o)
    local name = esc(o.name)
    local parts, ids = { '<div class="add"><h2>Connect ' .. name .. '</h2>' }, {}
    if o.intro then parts[#parts + 1] = "<p>" .. esc(o.intro) .. "</p>" end
    for _i, f in ipairs(o.fields) do
        ids[#ids + 1] = '"' .. esc(f.id) .. '"'
        parts[#parts + 1] = '<p style="margin-bottom:4px"><b>' .. esc(f.label) .. '</b></p>'
            .. '<input id="f_' .. esc(f.id) .. '" type="' .. (f.secret and "password" or "text") .. '"'
            .. (f.hint and (' placeholder="' .. esc(f.hint) .. '"') or "")
            .. ' autocapitalize="off" autocorrect="off" autocomplete="off" spellcheck="false" '
            .. 'style="width:100%;box-sizing:border-box;font:16px monospace;padding:10px;border:1px solid var(--line);'
            .. 'border-radius:10px;background:var(--card);color:inherit;margin-bottom:10px">'
    end
    parts[#parts + 1] = '<button id="go" class="btn main">Send to the reader</button><div id="msg"></div>'
        .. '<noscript><p>Sending needs JavaScript turned on in this browser.</p></noscript></div>'
        .. '<script nonce="' .. esc(o.nonce) .. '">window.IA={url:"' .. esc(o.base) .. '",ids:[' .. table.concat(ids, ",")
        .. ']};' .. FORM_SCRIPT .. '</script>'
    return Page.render{ title = "Connect " .. o.name, card = table.concat(parts), accent = o.accent,
        note = "Served by your reader over your Wi-Fi. What you type goes only to the reader. It closes when the reader's sign-in screen does." }
end

-- Answer one request. `st` is the page's state: { token, name, auth_url, nonce,
-- accent, on_code(code), done }, or for a form { token, name, intro, fields,
-- nonce, accent, on_values(values), done }. Returns nothing; the reply is sent.
function CodePage.route(req, reply, st)
    if st.fields then return CodePage.routeForm(req, reply, st) end
    local base = "/" .. st.token .. "/"
    local function html(code, body, nonce)
        reply.send(code, Http.TYPES.html, body, { Page.csp(nonce), "X-Frame-Options: DENY" })
    end
    if req.path:sub(1, #base) ~= base and req.path .. "/" ~= base then return html(404, Page.gone()) end
    if req.method ~= "GET" then return reply.send(405, Http.TYPES.txt, "Not here") end
    local route = req.path:sub(#base + 1)
    if route == "" then
        return html(200, CodePage.render{ name = st.name, auth_url = st.auth_url, base = base, nonce = st.nonce,
            accent = st.accent }, st.nonce)
    end
    if route == "code" then
        local code = CodePage.clean(req.query.c)
        if not code then return reply.send(400, Http.TYPES.txt, "That does not look like the code. Copy all of it.") end
        if st.done then return reply.send(409, Http.TYPES.txt, "A code was sent already.") end
        st.done = true
        st.on_code(code)
        return reply.send(200, Http.TYPES.txt, "OK")
    end
    reply.send(404, Http.TYPES.txt, "Not found")
end

-- The form's requests: the page, and the POST of what was typed.
function CodePage.routeForm(req, reply, st)
    local base = "/" .. st.token .. "/"
    local function html(code, body, nonce)
        reply.send(code, Http.TYPES.html, body, { Page.csp(nonce), "X-Frame-Options: DENY" })
    end
    if req.path:sub(1, #base) ~= base and req.path .. "/" ~= base then return html(404, Page.gone()) end
    local route = req.path:sub(#base + 1)
    if route == "" and req.method == "GET" then
        return html(200, CodePage.renderForm{ name = st.name, intro = st.intro, fields = st.fields, base = base,
            nonce = st.nonce, accent = st.accent }, st.nonce)
    end
    if route == "form" and req.method == "POST" then
        local length = tonumber(req.headers["content-length"] or "")
        if not length or length <= 0 or length > CodePage.FORM_MAX then
            return reply.send(413, Http.TYPES.txt, "That is too much to send.")
        end
        if st.done then return reply.send(409, Http.TYPES.txt, "The details were sent already.") end
        local chunks = {}
        reply.receive({
            write = function(data) chunks[#chunks + 1] = data; return true end,
            finish = function(r)
                local values, why = CodePage.parseForm(table.concat(chunks), st.fields)
                if not values then return r.send(400, Http.TYPES.txt, why) end
                if st.done then return r.send(409, Http.TYPES.txt, "The details were sent already.") end
                st.done = true
                st.on_values(values)
                r.send(200, Http.TYPES.txt, "OK")
            end,
            abort = function() end,
        }, length, nil, req.headers["expect"] == "100-continue")
        return
    end
    if req.method ~= "GET" and req.method ~= "POST" then return reply.send(405, Http.TYPES.txt, "Not here") end
    reply.send(404, Http.TYPES.txt, "Not found")
end

return CodePage
