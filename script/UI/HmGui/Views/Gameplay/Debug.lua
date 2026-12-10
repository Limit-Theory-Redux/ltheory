---@type UIView
local Debug = UICore.View {
    name = "Debug"
}

-- The pause menu's Debug screen (`LimitTheoryRedux:openDebug`), while the developer tools are on
-- (Settings > Interface, `DevTools`): moving the ship, taking it through gates, and the renderer's
-- tools. An action that moves the ship closes the pause menu, so the game runs on from there.
-- Escape (or Back) returns to the pause menu.

local DevTools = require("Shared.Tools.DevTools")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Celestial = require("Modules.CelestialObjects.Components")

function Debug:onInput() end

function Debug:onUpdate(dt) end

local logo = Tex2D.Load("./res/images/LTR-logo-name.png")
local C = MenuStyle.color

-- Panel layout, in design pixels.
local PANEL = { x = 440, y = 160, w = 1100, h = 760 }
local COL_W, BTN_H, GAP = 320, 52, 18
local COLUMNS = { 40, 40 + COL_W + 40, 40 + 2 * (COL_W + 40) }

---Runs `action` and goes back to the game when it moved the ship.
local function andPlay(action)
    return function()
        if action() ~= false then LimitTheoryRedux:closePauseMenu() end
    end
end

---The live system's name and galaxy id, for the status line.
local function systemText()
    local g = DevTools.game
    local id = g and g.galaxySystem
    local system = id and g.galaxy and g.galaxy.systems[id]
    if not system then return "System: -" end
    return string.format("System: %s (%d)", tostring(system.name or "?"), id)
end

---A column of buttons under a heading.
local function column(x, heading, buttons)
    local contents = {
        UIComponent.MenuLabel { x = x, y = 30, size = 24, text = heading, color = C.subheading, font = "medium" },
    }
    for i, b in ipairs(buttons) do
        contents[#contents + 1] = UIComponent.MenuButton {
            x = x, y = 80 + (i - 1) * (BTN_H + GAP), w = COL_W, h = BTN_H, size = 20,
            title = b[1], toolTip = b[3], callback = b[2], enabled = b[4],
        }
    end
    return contents
end

local function nearest(component)
    return function()
        local entity = DevTools:nearest(component)
        return entity ~= nil and DevTools:teleportTo(entity)
    end
end

local teleports = column(COLUMNS[1], "TELEPORT", {
    { "Nearest station", andPlay(nearest(require("Modules.Economy.Components").Marketplace)),
        "Puts the ship next to the nearest station, at rest." },
    { "Nearest planet", andPlay(nearest(Celestial.Planet)), "Puts the ship next to the nearest planet, at rest." },
    { "Nearest asteroid", andPlay(nearest(Celestial.Asteroid)), "Puts the ship next to the nearest asteroid, at rest." },
    { "Next gate", andPlay(function()
        local gate = DevTools:nextGate()
        return gate ~= nil and DevTools:teleportToGate(gate)
    end), "Puts the ship in front of a gate's mouth, facing it." },
})

local gates = column(COLUMNS[2], "GATES", {
    { "Jump through next gate", andPlay(function()
        local gate = DevTools:nextGate()
        return gate ~= nil and (DevTools:jumpThrough(gate))
    end), "Puts the ship in front of a gate and has the autopilot fly it through: the jump a player makes." },
    { "Jump to nearest war front", andPlay(function()
        local id = DevTools:nearestFront()
        return id ~= nil and (DevTools:jumpTo(id))
    end), "Jumps straight to the nearest system on a war front, without a gate." },
    { "Gate chain x3", andPlay(function() DevTools:startChain(3) end),
        "Jumps through three gates in a row, each to a system not visited yet." },
    { "Gate chain x10", andPlay(function() DevTools:startChain(10) end),
        "Jumps through ten gates in a row, each to a system not visited yet." },
    { "Stop gate chain", function() DevTools:stopChain() end, "Stops the gate chain after the jump under way.",
        function() return DevTools.chain ~= nil end },
})

local render = column(COLUMNS[3], "RENDER", {
    { "Render info", function() require("Shared.Tools.RenderInfoOverlay"):toggle() end,
        "Shows or hides the renderer's statistics (Ctrl+Shift+F3)." },
    { "Reload shaders", function()
        Cache.ReloadShaders()
        require("Shared.Rendering.Material").ReloadAll()
    end, "Compiles the shaders again from res/shader (F5)." },
    { "Regenerate system", andPlay(function() (DevTools.game or LimitTheoryRedux):regenerateScenario() end),
        "Builds the star system again (B)." },
})

local panelContents = {}
for _, list in ipairs({ teleports, gates, render }) do
    for _, widget in ipairs(list) do panelContents[#panelContents + 1] = widget end
end
panelContents[#panelContents + 1] = UIComponent.MenuLabel {
    x = COLUMNS[1], y = PANEL.h - 120, size = 22, text = systemText, color = C.label,
}
panelContents[#panelContents + 1] = UIComponent.MenuLabel {
    x = COLUMNS[1], y = PANEL.h - 80, size = 22, text = function() return DevTools:chainStatus() end, color = C.dim,
}

Debug:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuImage { x = 32, y = 92, w = 268, image = logo },
                UIComponent.MenuNav {
                    y = 225,
                    items = { { title = "Back", callback = function() LimitTheoryRedux:closeDebug() end } },
                },
                UIComponent.MenuVersion(),
            }
        },
        UIComponent.MenuLabel { x = PANEL.x, y = 80, size = 34, text = "DEBUG", color = C.text },
        UIComponent.MenuPanel { x = PANEL.x, y = PANEL.y, w = PANEL.w, h = PANEL.h, contents = panelContents },
    }
})

return Debug
