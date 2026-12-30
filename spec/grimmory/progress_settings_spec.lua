package.path = "grimmory.koplugin/?.lua;" .. package.path

describe("Progress settings migration", function()
    local function loadSettings(data)
        package.loaded.gettext = function(text) return text end
        package.loaded.datastorage = { getSettingsDir = function() return "/settings" end }
        package.loaded.random = { uuid = function() return "device" end }
        package.loaded.device = { model = "Move" }
        package.loaded["grimmory/logger"] = { new = function() return { dbg = function() end } end }
        package.loaded.luasettings = { open = function()
            return {
                readSetting = function() return data end,
                saveSetting = function() end,
                flush = function() end,
            }
        end }
        return dofile("grimmory.koplugin/grimmory/settings.lua"):new()
    end

    it("enables progress on new installs without enabling full sync or WiFi", function()
        local settings = loadSettings({})
        assert.is_true(settings:getSyncPeriodically())
        assert.is_true(settings:getSyncOnSuspend())
        assert.is_true(settings:getSyncOnCloseDocument())
        assert.equals(3, settings:getProgressFrequency())
        assert.is_false(settings:getLibraryPeriodically())
        assert.is_false(settings:getSyncEnableWifi())
    end)

    it("separates a legacy short schedule once", function()
        local data = { sync_periodically = true, sync_frequency = 5 }
        local settings = loadSettings(data)
        assert.is_true(settings:getLibraryPeriodically())
        assert.equals(120, settings:getSyncFrequency())
        settings:setSyncFrequency(30)
        settings:setProgressFrequency(2)
        settings = loadSettings(data)
        assert.equals(30, settings:getSyncFrequency())
        assert.equals(2, settings:getProgressFrequency())
    end)

    it("preserves explicit opt-outs and longer library intervals", function()
        local settings = loadSettings({
            sync_periodically = false, sync_frequency = 240, sync_on_suspend = false,
            sync_on_close_document = false,
        })
        assert.is_false(settings:getSyncPeriodically())
        assert.is_false(settings:getSyncOnSuspend())
        assert.is_false(settings:getSyncOnCloseDocument())
        assert.is_false(settings:getLibraryPeriodically())
        assert.equals(240, settings:getSyncFrequency())
    end)
end)
