package.path = "grimmory.koplugin/?.lua;" .. package.path

describe("Automatic progress uploads", function()
    local automatic, plugin, tasks, pending, calls, connected, library, enabled, wifi

    local function fire(seconds)
        for task, delay in pairs(tasks) do
            if delay == seconds then
                tasks[task] = nil
                task()
                return
            end
        end
        error("Missing job at " .. seconds)
    end

    before_each(function()
        tasks, pending, calls, connected, library, enabled, wifi = {}, {}, {}, true, false, true, false
        package.loaded["ui/uimanager"] = {
            scheduleIn = function(_, delay, task) tasks[task] = delay end,
            unschedule = function(_, task) tasks[task] = nil end,
        }
        automatic = dofile("grimmory.koplugin/grimmory/automatic.lua")
        plugin = {
            settings = {
                getBaseUri = function() return "https://example.org" end,
                getSyncReadingProgress = function() return enabled end,
                getSyncPeriodically = function() return true end,
                getLibraryPeriodically = function() return library end,
                getSyncFrequency = function() return 120 end,
                getProgressFrequency = function() return 3 end,
                getSyncEnableWifi = function() return wifi end,
            },
            repository = {
                getBooksPendingSync = function(_, sessions, progress)
                    assert.is_false(sessions)
                    assert.is_true(progress)
                    return pending
                end,
            },
            isWifiConnected = function() return connected end,
            isReadyToSync = function() return true end,
            executor = {
                background = function(_, callback, with_wifi)
                    assert.equals(wifi, with_wifi)
                    callback(function(run) run(function() end) end)
                end,
            },
            synchronizer = {
                pushBookProgress = function(_, id)
                    table.insert(calls, id)
                    pending = {}
                end,
            },
            onGrimmorySync = function() table.insert(calls, "library") end,
        }
    end)

    it("does no network work or polling while idle", function()
        automatic.configure(plugin)
        automatic.push(plugin)
        assert.is_nil(next(tasks))
        assert.same({}, calls)
    end)

    it("coalesces turns without postponing the deadline and stops after success", function()
        automatic.configure(plugin)
        pending = {42}
        automatic.scheduleProgress(plugin)
        local first = next(tasks)
        automatic.scheduleProgress(plugin)
        assert.equals(first, next(tasks))
        fire(180)
        assert.same({42}, calls)
        assert.is_nil(next(tasks))
    end)

    it("retries offline pages without enabling WiFi", function()
        connected, pending = false, {1}
        automatic.configure(plugin)
        fire(180)
        assert.same({}, calls)
        connected = true
        fire(180)
        assert.same({1}, calls)
    end)

    it("sends pending progress on close and cancels the old reader timer", function()
        pending, connected, wifi = {2}, false, true
        automatic.configure(plugin)
        automatic.stop(plugin)
        automatic.push(plugin)
        assert.same({2}, calls)
        assert.is_nil(next(tasks))
    end)

    it("checks for a final turn after a concurrent upload", function()
        local complete
        local background = plugin.executor.background
        plugin.executor.background = function(_, callback) complete = callback end
        pending = {1}
        automatic.push(plugin)
        pending = {2}
        automatic.push(plugin)
        plugin.executor.background = background
        complete(function() end)
        assert.same({2}, calls)
    end)

    it("keeps library sync independent and respects progress opt-out", function()
        pending, library, enabled = {1}, true, false
        automatic.configure(plugin)
        automatic.push(plugin)
        fire(7200)
        assert.same({"library"}, calls)
        automatic.stop(plugin)
        assert.is_nil(next(tasks))
    end)
end)
