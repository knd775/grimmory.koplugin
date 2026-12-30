-- QRMessage on older KOReader builds ignores the title and defaults to one
-- pixel per module. Use QRWidget directly so the PIN and size are explicit.
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local QRWidget = require("ui/widget/qrwidget")
local TextWidget = require("ui/widget/textwidget")
local UI = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Screen = Device.screen

local PairingCode = InputContainer:extend{ modal = true, covers_fullscreen = true }

function PairingCode:init()
    local w, h = Screen:getWidth(), Screen:getHeight()
    if Device:isTouchDevice() then
        self.ges_events.TapClose = { GestureRange:new{
            ges = "tap", range = Geom:new{ x = 0, y = 0, w = w, h = h },
        } }
    end
    if Device:hasKeys() then
        self.key_events.AnyKeyPressed = { { Device.input.group.Any } }
    end

    local pin = TextWidget:new{ text = "PIN  " .. self.pin, face = Font:getFace("cfont", 32), bold = true }
    local hint = TextWidget:new{ text = "Scan with phone  ·  Tap to cancel", face = Font:getFace("cfont", 18) }
    -- Reserve a white quiet zone on all sides. Let QRWidget round down to
    -- whole pixels per module and keep that native grid without resampling.
    local side = math.floor(math.min(w, h - pin:getSize().h - hint:getSize().h) * 0.78)
    local gap = math.ceil(side / 8)
    local image = QRWidget:new{ text = self.text, width = side, height = side, scale_factor = 1 }
    assert(image.image, "Unable to render pairing code")
    self[1] = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE, padding = 0, bordersize = 0,
        CenterContainer:new{
            dimen = Screen:getSize(),
            VerticalGroup:new{
                align = "center",
                pin, VerticalSpan:new{ width = gap },
                image, VerticalSpan:new{ width = gap }, hint,
            },
        },
    }
end

function PairingCode:onShow()
    UI:setDirty(self, "full")
    return true
end

function PairingCode:onTapClose()
    UI:close(self)
    return true
end
PairingCode.onAnyKeyPressed = PairingCode.onTapClose

function PairingCode:onCloseWidget()
    self.dismiss_callback()
    UI:setDirty(nil, "full")
end

return PairingCode
