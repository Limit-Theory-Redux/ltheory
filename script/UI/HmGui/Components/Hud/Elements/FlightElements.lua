-- HUD elements for flying: the speed tape round the reticle and your ship's
-- panel at the bottom left (see HudElement for what an element is).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")

HudElement.define {
    id = "speed-tape", name = "Speed tape", kind = "speed",
    reads = { "flight" },
    anchor = "ret", home = { 960, 540 },
    text = true,
    new = function()
        local view
        local tape = UIComponent.SpeedTape {
            scale = function() return view.s * view.size end,
            centre = function() return 0.5 * view.W + view.dx, 0.5 * view.H + view.dy end,
        }
        local element = {}
        function element:update(feeds, dt)
            if feeds.flight then tape:update(feeds.flight, dt) end
        end
        function element:render(v)
            view = v
            tape:render()
        end
        return element
    end,
}

HudElement.define {
    id = "ship-panel", name = "Your ship", kind = "ship",
    reads = { "ship" },
    anchor = "bl", home = { 200, 858 },
    text = true,
    -- `mode` ("on" or "popup") and `popupTime` (seconds): functions, read every frame
    options = { mode = "popup", popupTime = 5 },
    new = function(options)
        local view
        local panel = UIComponent.ShipPanel {
            scale = function() return view.s * view.size end,
            mode = options.mode,
            popupTime = options.popupTime,
            offset = function() return view.dx, view.dy end,
        }
        local element = {}
        function element:update(feeds, dt)
            if feeds.ship then
                panel:update(feeds.ship, dt)
            else
                panel:update(nil) -- no time passes for the panel while it has nothing to show
            end
        end
        function element:render(v)
            view = v
            panel:render()
        end
        return element
    end,
}
