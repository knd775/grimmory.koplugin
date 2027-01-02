describe("Live QR pairing", function()
    local original, modules, pair, active, other, poll, saved, configured, success
    local function stub(name, value)
        if not original[name] then original[name] = {package.loaded[name]} end
        package.loaded[name] = value
    end

    before_each(function()
        original, configured, success = {}, {}, true
        local function identity(v) return v end
        local ui = {
            show = function() end, close = function() end,
            scheduleIn = function(_, _, task) poll = task end,
            broadcastEvent = function(_, event)
                assert.is_true(saved)
                for _, plugin in ipairs({active, other}) do
                    plugin[event.handler](plugin, event.source)
                end
            end,
        }
        modules = {
            ["ui/uimanager"] = ui,
            ["ui/event"] = {new = function(_, name, source) return {handler = "on" .. name, source = source} end},
            ["ui/network/manager"] = {goOnlineToRun = function(_, run) run() end},
            ["ui/widget/container/widgetcontainer"] = {extend = function(_, obj) return obj end},
            ["ffi/sha2"] = {bin_to_base64 = identity, hex_to_bin = identity, sha256 = identity, md5 = identity},
            ["grimmory/logger"] = {new = function() return {dbg = function() end} end},
            ["grimmory/ui/pairing_code"] = {new = function(_, obj) return obj end},
            ["grimmory/session"] = {install = function() return success, true end},
            ["grimmory/automatic"] = {configure = function(plugin) table.insert(configured, plugin) end},
            socketutil = {set_timeout = function() end},
        }
        local function load(file)
            local path = "grimmory.koplugin/" .. file .. ".lua"
            for line in io.lines(path) do
                local name = line:match('^local .- = require%("([^"]+)"%)')
                if name then stub(name, modules[name] or {}) end
            end
            return dofile(path)
        end
        local plugin = load("main")
        local api = load("grimmory/grimmory_api")
        local progress = load("grimmory/reading/progress_manager")
        pair = load("grimmory/pair")
        local function instance()
            local settings = {
                data = {paired = true, sync_annotations = true},
                getBaseUri = function() return "https://example.org" end,
                write = function(self) saved = self.data.paired return true end,
                init = function(self) self.reloaded = true end,
            }
            local client = api:new{
                settings = settings, cached_access_token = "old", cached_refresh_token = "old",
                rawRequest = function()
                    return true, 200, {state = "s", id = "i", secret = "s", pin = "p", code = "c"}
                end,
                getKoreaderSync = function() return true, true end,
                getKoreaderCredentials = function() return true, "new", "secret" end,
            }
            return setmetatable({
                api = client, settings = settings, toast = function(self, text) self.message = text end,
                reading_progress_manager = progress:new{
                    api = client, koreader_auth_id = "old", koreader_auth_secret_md5 = "old",
                },
            }, {__index = plugin})
        end
        active, other = instance(), instance()
        poll, saved = nil, false
    end)

    after_each(function()
        for name, previous in pairs(original) do package.loaded[name] = previous[1] end
    end)

    it("refreshes both instances and schedules only the active one after sign-in", function()
        pair.open(active)
        poll()
        assert.matches("Ready to sync", active.message)
        assert.is_true(active.settings.data.sync_annotations)
        assert.is_true(other.settings.reloaded)
        assert.equals(1, #configured)
        assert.equals(active, configured[1])
        for _, plugin in ipairs({active, other}) do
            assert.is_nil(plugin.api.cached_access_token)
            assert.is_nil(plugin.api.cached_refresh_token)
            assert.equals("new", plugin.reading_progress_manager:getCredentials())
        end
    end)

    it("leaves a working session alone on failed sign-in", function()
        success = false
        pair.open(active)
        poll()
        assert.is_false(saved)
        assert.equals(0, #configured)
        assert.equals("old", active.reading_progress_manager:getCredentials())
    end)
end)
