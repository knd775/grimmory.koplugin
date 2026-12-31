describe("KOReader QR session", function()
    it("loads with only KOReader's bundled filesystem module", function()
        local saved = {}
        local modules = {
            ffi = {cdef = function() end},
            json = {},
            datastorage = {getSettingsDir = function() return "." end},
            ["libs/libkoreader-lfs"] = {},
        }
        for name, value in pairs(modules) do
            saved[name] = package.loaded[name]
            package.loaded[name] = value
        end
        local loaded, preload = package.loaded.lfs, package.preload.lfs
        package.loaded.lfs = nil
        package.preload.lfs = function() error("Standalone lfs unavailable") end
        local ok, session = pcall(dofile, "grimmory.koplugin/grimmory/session.lua")
        package.loaded.lfs, package.preload.lfs = loaded, preload
        for name in pairs(modules) do package.loaded[name] = saved[name] end
        assert.is_true(ok, tostring(session))
        assert.is_function(session.install)
    end)
end)

describe("paired refresh recovery", function()
    local dir, saved, session, api, calls, clock, original_time
    local base = "https://books.example"
    local function loadSession()
        return dofile("grimmory.koplugin/grimmory/session.lua")
    end
    local function install(id, server)
        return session.install(server or base, {
            accessToken = "header." .. id .. ".signature", refreshToken = "refresh", expires = 10,
        })
    end

    before_each(function()
        local lfs = require("lfs")
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        original_time, clock = os.time, os.time()
        rawset(os, "time", function() return clock end)
        saved = {}
        local modules = {
            ffi = { cdef = function() end, C = { chmod = function() return 0 end } },
            ["libs/libkoreader-lfs"] = lfs,
            ["ffi/sha2"] = { base64_to_bin = function(s)
                return '{"userId":' .. s:match("^%d+") .. '}'
            end },
            json = require("dkjson"),
            datastorage = { getSettingsDir = function() return dir end },
        }
        for k, v in pairs(modules) do
            saved[k] = { package.loaded[k] }
            package.loaded[k] = v
        end
        session = loadSession()
        calls = 0
        api = {
            settings = { data = {paired = true}, getBaseUri = function() return base end },
            refreshToken = function(self, token)
                assert.equals("refresh", token)
                calls = calls + 1
                if self.status == 200 then return true, "new", "rotated", 120 end
                return false, nil, nil, 0, self.status, self.retry
            end,
        }
        assert(install(1))
    end)

    after_each(function()
        rawset(os, "time", original_time)
        for k, v in pairs(saved) do package.loaded[k] = v[1] end
        os.remove(dir .. "/grimmory-session.json")
        os.remove(dir .. "/grimmory-session.json.lock")
        require("lfs").rmdir(dir)
    end)

    it("retires a rejected token across workers and recognizes the same account", function()
        api.status = 401
        session.access(api)
        session = loadSession()
        session.access(api)
        assert.equals(1, calls)
        assert.matches("Pair with QR", session.message(api))
        local installed, same = install(1)
        assert.is_truthy(installed)
        assert.is_true(same)
        assert.is_nil(session.message(api))
    end)

    it("does not restore annotation preferences across accounts or servers", function()
        local _, same = install(2)
        assert.is_false(same)
        local _, other = install(2, "https://elsewhere.example")
        assert.is_false(other)
    end)

    for _, delay in ipairs({ 60, 900 }) do
        it("backs off across restarts for " .. delay .. " seconds", function()
            api.status = 429
            if delay == 60 then api.retry = delay end
            session.access(api)
            session = loadSession()
            clock = clock + delay - 1
            assert.matches("Retry in 1 minute", session.message(api))
            session.access(api)
            assert.equals(1, calls)
            clock, api.status = clock + 1, 200
            assert.equals("new", session.access(api))
            assert.equals("new", session.access(api))
            assert.equals(2, calls)
        end)
    end

    it("keeps a refresh token after a transport failure", function()
        api.status = 0
        session.access(api)
        assert.is_nil(session.message(api))
        api.status = 200
        assert.equals("new", session.access(api))
    end)
end)
