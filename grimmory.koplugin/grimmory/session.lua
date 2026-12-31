-- Separate from LuaSettings: background sync runs in a child process.
local ffi = require("ffi")
ffi.cdef[[int chmod(const char *path, unsigned int mode);]]
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local path = require("datastorage"):getSettingsDir() .. "/grimmory-session.json"
local Session = {}

local function read()
    local f = io.open(path, "r")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    local ok, session = pcall(json.decode, content)
    if ok and type(session) == "table" then return session end
end

local function locked(fn)
    local file = io.open(path .. ".lock", "a")
    if not file then return nil end
    if not lfs.lock(file, "w") then file:close(); return nil end
    local ok, result = pcall(fn)
    file:close()
    if ok then return result end
end

local function write(state)
    local data = json.encode(state)
    local tmp = path .. ".tmp"
    local f = assert(io.open(tmp, "w"))
    if ffi.C.chmod(tmp, 384) ~= 0 then -- 0600 on the Move's Linux filesystem
        f:close()
        os.remove(tmp)
        return
    end
    local written = f:write(data)
    local closed = f:close()
    if not written or not closed or not os.rename(tmp, path) then os.remove(tmp); return end
    return true
end

-- Compare the server-issued account IDs only for restoring a local preference.
-- Old installations have just the JWT, including when the access token expired.
local function account(token)
    local payload = type(token) == "string" and token:match("^[^.]+%.([%w_%-]+)%.")
    if not payload then return end
    local ok, claims = pcall(function()
        local b64 = payload:gsub("-", "+"):gsub("_", "/") .. string.rep("=", -#payload % 4)
        return json.decode(require("ffi/sha2").base64_to_bin(b64))
    end)
    if ok and type(claims) == "table" and type(claims.userId) == "number" then
        return claims.userId
    end
end

local function save(base, access, refresh, expires)
    if type(access) ~= "string" or access == "" or type(refresh) ~= "string" or refresh == "" then return end
    if write({
        base = base, access = access, refresh = refresh,
        expiry = os.time() + (tonumber(expires) or 120) - 15,
    }) then return access end
end

function Session.install(base, body)
    local same = false
    local installed = locked(function()
        local old = read()
        local id = account(body.accessToken)
        same = old and old.base == base and id and id == (old.account or account(old.access))
        return save(base, body.accessToken, body.refreshToken, body.expires)
    end)
    return installed, same or false
end

local function blocked(s, base)
    if not s or s.base ~= base or not s.refresh then
        return "Grimmory session expired. Use Pair with QR code to sign in again."
    end
    if s.retry_at and s.retry_at > os.time() then
        local minutes = math.ceil((s.retry_at - os.time()) / 60)
        return "Grimmory rate limited sign-in. Retry in " .. minutes .. (minutes == 1 and " minute." or " minutes.")
    end
end

function Session.message(api)
    if api.settings.data.paired then return blocked(read(), api.settings:getBaseUri()) end
end

function Session.clear()
    return locked(function()
        os.remove(path .. ".tmp")
        return os.remove(path) or not lfs.attributes(path)
    end)
end

function Session.access(api, rejected)
    local base = api.settings:getBaseUri()
    local function valid(s)
        return s.access and s.access ~= rejected and s.expiry > os.time()
    end
    local s = read()
    if blocked(s, base) then return end
    if valid(s) then return s.access end
    return locked(function()
        s = read()
        if blocked(s, base) then return end
        if valid(s) then return s.access end
        local ok, access, refresh, expires, status, retry = api:refreshToken(s.refresh)
        if ok then return save(base, access, refresh, expires) end
        if status == 401 then
            -- A rejected refresh token cannot be reused, even after a restart.
            write({base = base, account = account(s.access)})
        elseif status == 429 then
            s.retry_at = os.time() + (retry and retry > 0 and retry or 900)
            write(s)
        end
    end)
end

return Session
