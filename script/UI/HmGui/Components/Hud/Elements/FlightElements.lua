-- HUD elements for flying: the speed tape round the reticle and your ship's
-- panel at the bottom left (see HudElement for what an element is).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")

HudElement.define {
    id = "speed-tape", name = "Speed tape", kind = "speed",
    about = "Your speed, on a tape round the reticle.",
    reads = { "flight" },
    anchor = "ret", home = { 960, 540 },
    box = { -490, -214, -344, 206 },
    text = true,
    news = { "speed", "drive" },
    new = function()
        local view
        local tape = UIComponent.SpeedTape {
            scale = function() return view.s * view.size end,
            centre = function() return 0.5 * view.W + view.dx, 0.5 * view.H + view.dy end,
            opacity = function() return view.alpha end,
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

local SHIP_HOME = { 200, 858 } -- the ship panel's home: it grows round this point

HudElement.define {
    id = "ship-panel", name = "Your ship", kind = "ship",
    about = "Your ship's hologram, shields and hull, bottom left.",
    reads = { "ship" },
    anchor = "bl", home = SHIP_HOME,
    box = { -138, -136, 140, 187 },
    text = true,
    news = { "hit" },
    new = function()
        local view
        -- The panel draws from the window's bottom left corner at its scale;
        -- moved so that it grows round its home instead.
        local function grown() return view.s * (view.size - 1) end
        local panel = UIComponent.ShipPanel {
            scale = function() return view.s * view.size end,
            opacity = function() return view.alpha end,
            offset = function()
                return view.dx - SHIP_HOME[1] * grown(), view.dy + (1080 - SHIP_HOME[2]) * grown()
            end,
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
