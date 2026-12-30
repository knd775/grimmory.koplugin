-- Run from grimmory.koplugin with a disposable settings directory in arg[1].
-- Mirror KOReader: plain lfs is not available to plugins on the device.
package.loaded["libs/libkoreader-lfs"] = require("lfs")
package.loaded.lfs = nil
package.preload.lfs = function() error("Use the KOReader module name") end
local json = require("dkjson")
package.loaded.json = json
package.loaded.datastorage = {getSettingsDir=function() return assert(arg[1]) end}
local noop=function() end
package.loaded.socketutil={set_timeout=noop}
local shown, scheduled, message
package.loaded["ui/uimanager"]={
    show=function(_,q) shown=q end,
    close=function(_,q) q.dismiss_callback() end,
    scheduleIn=function(_,_,fn) scheduled=fn end,
    unschedule=function() scheduled=nil end
}
package.loaded["ui/widget/qrmessage"]={new=function(_,o) return o end}
package.loaded["ui/network/manager"]={goOnlineToRun=function(_,f) f() end}
package.loaded["grimmory/logger"]={new=function() return {warn=noop} end}
package.loaded["grimmory/plugin_metadata"]={}
package.loaded.gettext=noop
for _,m in ipairs({"ltn12","ssl.https","socket.http"}) do package.loaded[m]={} end
local sha=require("ffi/sha2")
local settings={data={password="old"},
    getBaseUri=function() return "https://books.example.org" end,write=function() return true end}
local api=require("grimmory/grimmory_api"):new{settings=settings}
local dialog={api=api,settings=settings,toast=function(_,m) message=m end}
local challenge, nonce
local count=0
local function raw(_,_,url,data,headers)
    if url:match("/state$") then return true,200,{state=string.rep("s",43)} end
    if url:match("/start$") then
        challenge,nonce=data.challenge,data.nonce
        assert(#challenge==43 and #nonce==43 and not data.codeVerifier)
        return true,201,{id="scan",pin="123456",secret="reader-only"}
    end
    if url:match("/poll$") then
        assert(data.secret=="reader-only")
        count=count+1
        if count==1 then return true,202,{} end
        return true,200,{code="grant"}
    end
    if url:match("/callback$") then
        local hash=sha.bin_to_base64(sha.hex_to_bin(sha.sha256(data.codeVerifier)))
            :gsub("%+","-"):gsub("/","_"):gsub("=+$","")
        assert(hash==challenge and data.nonce==nonce and data.code=="grant")
        assert(data.redirectUri==settings:getBaseUri().."/pair/oauth2-callback")
        return true,200,{accessToken="old",refreshToken="rotate",expires=1}
    end
    if url:match("/refresh$") then
        assert(data.refreshToken=="rotate")
        return true,200,{accessToken="fresh",refreshToken="new",expires=300}
    end
    assert(headers.Authorization=="Bearer fresh")
    return true,200,{}
end
api.rawRequest=raw
require("grimmory/pair").open(dialog)
assert(shown and shown.title:match("123456") and shown.text=="https://books.example.org/pair/scan?id=scan",message)
scheduled()
scheduled()
assert(not scheduled and settings.data.password=="" and settings.data.paired,message)
assert(api:request("GET","/books"))
local session=require("grimmory/session")
assert(session.access(api)=="fresh")
assert(session.clear())
assert(not session.access(api))
require("grimmory/pair").open(dialog)
shown.dismiss_callback()
assert(not scheduled)
print("OK: PKCE, QR contents, polling, exchange, rotation, persistence, removal, cancellation")
