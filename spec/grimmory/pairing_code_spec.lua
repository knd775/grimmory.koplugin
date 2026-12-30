describe("Pairing screen", function()
    for _, dims in ipairs({{954, 1696}, {1696, 954}, {600, 800}}) do
        it("fits a large square and visible PIN at " .. dims[1] .. "x" .. dims[2], function()
            local w, h = dims[1], dims[2]
            local widget = {new = function(_, o) return o end}
            local screen = {
                getWidth = function() return w end,
                getHeight = function() return h end,
                getSize = function() return {w=w, h=h} end,
            }
            local mocks = {
                ["ffi/blitbuffer"] = {COLOR_WHITE = 1},
                device = {screen=screen, hasKeys=function() return false end,
                    isTouchDevice=function() return true end},
                ["ui/font"] = {getFace=function(_, _, size) return size end},
                ["ui/geometry"] = widget,
                ["ui/gesturerange"] = widget,
                ["ui/uimanager"] = {setDirty=function() end, close=function(_, o) o:onCloseWidget() end},
                ["ui/widget/container/inputcontainer"] = {extend=widget.new},
                ["ui/widget/container/centercontainer"] = widget,
                ["ui/widget/container/framecontainer"] = widget,
                ["ui/widget/verticalgroup"] = widget,
                ["ui/widget/verticalspan"] = widget,
                ["ui/widget/textwidget"] = {new=function(_, o)
                    o.getSize = function() return {h=o.face*3} end
                    return o
                end},
                ["ui/widget/qrwidget"] = {new=function(_, o) o.image = true; return o end},
            }
            local saved = {}
            for k,v in pairs(mocks) do saved[k] = package.loaded[k]; package.loaded[k] = v end
            local ok, view = pcall(dofile, "grimmory.koplugin/grimmory/ui/pairing_code.lua")
            for k in pairs(mocks) do package.loaded[k] = saved[k] end
            assert.is_true(ok, tostring(view))
            local closed = false
            view.pin, view.text, view.ges_events = "013579", "https://example.org/pair/scan?id=test", {}
            view.dismiss_callback = function() closed = true end
            view:init()
            local group = view[1][1][1]
            local qr = group[3]
            assert.matches("013579", group[1].text)
            assert.equals(view.text, qr.text)
            assert.equals(qr.width, qr.height)
            assert.equals(1, qr.scale_factor)
            assert.is_true(qr.width >= math.min(w,h)*0.6 and qr.width <= w*0.8)
            assert.is_true(qr.height + group[2].width + group[4].width
                + group[1]:getSize().h + group[5]:getSize().h <= h)
            view:onTapClose()
            assert.is_true(closed)
        end)
    end
end)
