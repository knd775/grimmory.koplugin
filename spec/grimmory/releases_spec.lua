package.path = "grimmory.koplugin/?.lua;" .. package.path
local Releases = require("grimmory/ota/releases")

describe("Fork updates", function()
    it("never downgrades when a lower version has a larger patch or different label", function()
        assert.is_false(Releases.newer("v0.0.30", "0.1.0-qr"))
        assert.is_false(Releases.newer("v0.1.0-qr", "0.1.0"))
        assert.is_false(Releases.newer("v0.1.0-qr", "0.1.0-qr"))
        assert.is_true(Releases.newer("v0.1.0", "0.1.0-qr"))
        assert.is_true(Releases.newer("v0.1.0-qr.10", "0.1.0-qr.2"))
    end)
    it("selects published, downloadable releases for the installed channel", function()
        local assets = {{ name = "grimmory.koplugin.zip", state = "uploaded" }}
        local list = {
            {tag_name = "v2.0.0", draft = true, assets = assets},
            {tag_name = "v1.0.0"},
            {tag_name = "v0.2.0-qr", prerelease = true, assets = assets},
            {tag_name = "v0.1.0", assets = assets},
        }
        assert.are.equal("v0.2.0-qr", Releases.latest(list, "0.1.0-qr"))
        assert.are.equal("v0.1.0", Releases.latest(list, "0.1.0"))
    end)
end)
