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

local function save(base, access, refresh, expires)
    if type(access) ~= "string" or access == "" or type(refresh) ~= "string" or refresh == "" then return end
    local data = json.encode({
        base = base, access = access, refresh = refresh,
        expiry = os.time() + (tonumber(expires) or 120) - 15,
    })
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
    return access
end

function Session.install(base, body)
    return locked(function() return save(base, body.accessToken, body.refreshToken, body.expires) end)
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
        return s and s.base == base and s.access ~= rejected and s.expiry > os.time()
    end
    local s = read()
    if valid(s) then return s.access end
    return locked(function()
        s = read()
        if valid(s) then return s.access end
        if not s or s.base ~= base or not s.refresh then return end
        local ok, access, refresh, expires = api:refreshToken(s.refresh)
        if ok then return save(base, access, refresh, expires) end
    end)
end

return Session
