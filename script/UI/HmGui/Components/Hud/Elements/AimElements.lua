-- The HUD element for aiming: the reticle with the flight's cursor, the gun pip, the target's
-- brackets and the leads (the `aim` feed; see Hud/Aim/AimReticle for what it draws, and
-- HudElement for what an element is).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local AimReticle = require("UI.HmGui.Components.Hud.Aim.AimReticle")

HudElement.define {
    id = "aim-reticle", name = "Aiming reticle", kind = "reticle",
    about = "Your flight cursor, where your guns point, your target and where to lead it.",
    reads = { "aim" },
    anchor = "world",
    text = true,
    news = { "fire", "hit" },
    fields = {
        { key = "cone", name = "Assist cone", type = "boolean", default = true },
    },
    new = function()
        local painter = HudPainter.new()
        local aim
        local element = {}
        function element:update(feeds)
            aim = feeds.aim
        end
        function element:draw(view)
            if not aim then return end
            local s = view.s * view.size
            painter.beginFrame(s, view.alpha)
            Gui:beginStackContainer()
            Gui:setClipping(false)
            AimReticle.render(painter, aim, s, view.alpha, { cone = self.state.cone() })
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end
        return element
    end,
}
