local sha = require("ffi/sha2")
local Session = require("grimmory/session")
local UI = require("ui/uimanager")
local Event = require("ui/event")
local QR = require("grimmory/ui/pairing_code")
local Network = require("ui/network/manager")
local socketutil = require("socketutil")
local Pair = {}

local function base64url(bytes)
    return (sha.bin_to_base64(bytes):gsub("%+", "-"):gsub("/", "_"):gsub("=+$", ""))
end

local function random()
    local f = assert(io.open("/dev/urandom", "rb"))
    local bytes = f:read(32)
    f:close()
    assert(bytes and #bytes == 32)
    return base64url(bytes)
end

local function start(dialog, base)
    local api = dialog.api
    local function send(method, path, data)
        local block, total = socketutil.block_timeout, socketutil.total_timeout
        socketutil:set_timeout(path == "/pair/poll" and 4 or 10, 15)
        local ok, success, status, result = pcall(api.rawRequest, api, method, base .. path, data,
            { Origin = base })
        socketutil:set_timeout(block, total)
        if ok and success and type(result) == "table" then return result, status end
        return nil, ok and status or 0
    end
    local state = send("GET", "/api/v1/auth/oidc/state")
    if not state or not state.state then return dialog:toast("Could not reach Grimmory OIDC.") end
    local verifier, nonce = random(), random()
    local session = send("POST", "/pair/start", {
        state = state.state, nonce = nonce,
        challenge = base64url(sha.hex_to_bin(sha.sha256(verifier))),
    })
    if not session or not session.secret or not session.id or not session.pin then
        return dialog:toast("Pairing service unavailable. Check the server URL and /pair/ route.")
    end
    local qr, poll
    local deadline = os.time() + 240
    local closed = false
    local function finish(message)
        UI:close(qr)
        dialog:toast(message)
    end
    poll = function()
        if closed then return end
        if os.time() >= deadline then return finish("Pairing expired. Please retry.") end
        local response, status = send("POST", "/pair/poll", {secret = session.secret})
        if status == 202 or status == 0 then return UI:scheduleIn(3, poll) end
        if not response or not response.code then return finish("Pairing ended. Please retry.") end
        local tokens = send("POST", "/api/v1/auth/oidc/callback", {
            code = response.code, codeVerifier = verifier, state = state.state, nonce = nonce,
            redirectUri = base .. "/pair/oauth2-callback",
        })
        local installed, same = Session.install(base, tokens or {})
        if not installed then
            return finish("Sign-in failed. Check OIDC and the callback URL, then retry.")
        end
        local settings = api.settings
        if not (settings.data.paired and same) then settings.data.sync_annotations = false end
        settings.data.base_uri, settings.data.paired = base, true
        settings.data.username, settings.data.password = "", ""
        if not settings:write() then return finish("Could not save settings. Pair again.") end
        UI:broadcastEvent(Event:new("GrimmorySessionChanged", settings))
        finish("Paired with Grimmory. Ready to sync.")
    end
    qr = QR:new{
        pin = session.pin,
        text = base .. "/pair/scan?id=" .. session.id,
        dismiss_callback = function() closed = true; UI:unschedule(poll) end,
    }
    UI:show(qr)
    UI:scheduleIn(3, poll)
end

function Pair.open(dialog)
    local base = dialog.settings:getBaseUri():gsub("/+$", "")
    if not base:match("^https://[%w.%-]+:?%d*$") then
        return dialog:toast("Apply your https:// server URL in Connection Settings first.")
    end
    Network:goOnlineToRun(function()
        if not pcall(start, dialog, base) then dialog:toast("Unable to start QR pairing.") end
    end)
end

return Pair
