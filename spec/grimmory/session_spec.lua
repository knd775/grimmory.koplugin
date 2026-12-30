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
