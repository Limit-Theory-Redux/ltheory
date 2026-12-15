-- The Ship overview screen of the docked station screens: the ship the player flies, read only: its
-- hull, flight profile, mass and top speed, whether it has a travel drive, its hull and shield
-- (with armour and shield regeneration), its engines and its hold. Data: `PlayerShipInfo`
-- (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")

local C = Style.Color
local F = Style.Font

local ShipOverview = {}

local LABEL_W = 220
local BAR_W = 360

---A row: a dim label and a value.
---@param label string
---@param value string
---@param color Color|nil
local function line(label, value, color)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(40)
    Gui:setPadding(20, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(label:upper(), LABEL_W, 11, C.Ink3, F.Medium)
    Style.text(value, 15, color or C.Ink, F.Number)
    Gui:endContainer()
    Style.rule()
end

---A row with a bar: a label, a bar filled to `value / max` and the numbers.
---@param label string
---@param value number|nil
---@param max number|nil
---@param color Color
local function gauge(label, value, max, color)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(44)
    Gui:setPadding(20, 0)
    Gui:setSpacing(16)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(label:upper(), LABEL_W - 16, 11, C.Ink3, F.Medium)
    if value and max and max > 0 then
        local share = math.max(0, math.min(1, value / max))
        Gui:beginHorizontalContainer()
        Gui:setFixedSize(BAR_W, 8)
        Gui:setBackgroundColor(C.Raise)
        Style.rect(math.floor(BAR_W * share), 8, color)
        Gui:endContainer()
        Style.text(string.format("%s / %s", Style.thousands(math.floor(value)), Style.thousands(math.floor(max))), 14,
            C.Ink, F.Number)
    else
        Style.text("none", 14, C.Ink3, F.Regular)
    end
    Gui:endContainer()
    Style.rule()
end

---Draws the Ship overview screen into the content area.
---@param ctx DockedContext
function ShipOverview.draw(ctx)
    local s = PlayerShipInfo:summary()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("SHIP OVERVIEW", 22, C.Ink, F.Semibold)
    if not s then
        Style.text("You have no ship.", 14, C.Ink2, F.Regular)
        Gui:endContainer()
        return
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)

    Style.beginPanel(nil, nil)
    Style.panelHead(s.name, s.class and (s.type .. ", " .. s.class) or s.type)
    line("Flight profile", s.profile)
    line("Mass", string.format("%s kg", Style.thousands(math.floor(s.mass))))
    line("Top speed", string.format("%s m/s", Style.thousands(math.floor(s.maxSpeed))))
    line("Travel drive", s.travelDrive and "fitted" or "none", s.travelDrive and C.UpInk or C.Ink3)
    if s.engines > 0 then line("Engines", tostring(s.engines)) end
    if s.afterburnerFuel then line("Afterburner fuel", string.format("%.0f", s.afterburnerFuel)) end
    line("Mounts", tostring(#s.mounts))
    Style.fill()
    Style.endPanel()

    Style.beginPanel(nil, nil)
    Style.panelHead("Condition")
    gauge("Hull", s.health, s.maxHealth, C.Up)
    gauge("Shield", s.shield, s.maxShield, C.Holo)
    gauge("Integrity", s.condition * 100, 100, s.condition < Config.game.wear.repairBelow and C.Warn or C.Up)
    gauge("Hold, by mass", s.cargoMass, s.cargoCapacity, s.cargoCapacity > 0 and s.cargoMass / s.cargoCapacity > 0.9 and C.Warn or C.Holo)
    if s.armor then line("Armour", string.format("%.0f", s.armor)) end
    if s.shieldRegen and (s.maxShield or 0) > 0 then
        line("Shield regeneration", string.format("%.1f a second", s.shieldRegen))
    end
    Style.fill()
    Style.endPanel()

    Gui:endContainer()
    Gui:endContainer()
end

return ShipOverview
