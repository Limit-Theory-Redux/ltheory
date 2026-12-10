-- The Loadout screen of the docked station screens: the ship's mining laser, which the player can
-- refit here with another model (`Config.game.mining.lasers`, bought from the station:
-- `PlayerMining:fit`), and its weapon mounts, read only: each mount's place on the hull (zone and
-- side), its size class and role, and the weapon on it (or empty). Data: `PlayerShipInfo`,
-- `PlayerMining` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")

local C = Style.Color
local F = Style.Font

local Loadout = {}

local COLUMNS = { { "Mount", 280 }, { "Place", 220 }, { "Size", 100 }, { "Role", 200 }, { "Weapon", nil } }
local LASER_COLUMNS = { { "Laser", 280 }, { "Reach", 120 }, { "Ore a second", 150 }, { "Capacitor", 200 },
    { "Price", 150 }, { "", nil } }

-- What the last refit came to: shown under the lasers until the next.
local refitNote = nil

---The ship's mining laser and the models it can be refitted with, each with its stats, price and a
---button to fit it.
local function drawLasers()
    local ship = PlayerManager:getShip()
    if not ship then return end
    local fitted = PlayerMining:laserOf(ship):getStats()
    local credits = PlayerManager:credits()
    -- Its head, column heads, a row a model (each with its rule) and the note under them.
    Style.beginPanel(nil, 44 + 1 + 30 + 43 * #Config.game.mining.lasers + 44)
    Style.panelHead("Mining laser", fitted.name)
    Style.columnHeads(LASER_COLUMNS)
    for _, laser in ipairs(Config.game.mining.lasers) do
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(42)
        Gui:setPadding(16, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local isFitted = laser.model == fitted.model
        Style.cell(laser.name, 280, 14, isFitted and C.Cyan or C.Ink, F.Medium)
        Style.cell(string.format("%.1f km", laser.rangeM / 1000), 120, 13, C.Ink, F.Number)
        Style.cell(string.format("%.1f on a vein", laser.rate), 150, 13, C.Ink, F.Number)
        Style.cell(string.format("%d s, refills in %d s", laser.burnS, laser.rechargeS), 200, 13, C.Ink, F.Number)
        Style.cell(laser.price > 0 and (Style.thousands(laser.price) .. " cr") or "-", 150, 13, C.Ink, F.Number)
        Style.fill()
        local affordable = credits >= laser.price
        if isFitted then
            Style.button("FITTED", 96, 28, Style.Button.Off, 12)
        elseif Style.button("FIT", 96, 28, affordable and Style.Button.Primary or Style.Button.Off, 12) and affordable then
            local ok, why = PlayerMining:fit(ship, laser.model)
            refitNote = ok and string.format("Fitted the %s.", laser.name) or why
        end
        Gui:endContainer()
        Style.rule()
    end
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    Style.wrapped(refitNote or "A refit is paid to this station; the laser you take off isn't bought back.", 12,
        refitNote and C.Ink2 or C.Ink3, F.Regular, 900)
    Gui:endContainer()
    Style.endPanel()
end

---@param text string|nil
---@return string
local function words(text)
    if not text or text == "" then return "-" end
    text = text:gsub("-", " ")
    return text:sub(1, 1):upper() .. text:sub(2)
end

---Draws the Loadout screen into the content area.
---@param ctx DockedContext
function Loadout.draw(ctx)
    local s = PlayerShipInfo:summary()
    local mounts = s and s.mounts or {}
    local armed = 0
    for _, mount in ipairs(mounts) do if mount.weapon then armed = armed + 1 end end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("LOADOUT", 22, C.Ink, F.Semibold)
    drawLasers()
    Style.beginPanel(nil, nil)
    Style.panelHead(s and s.name or "Your ship", string.format("%d mounts, %d armed", #mounts, armed))
    if #mounts == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("This hull has no weapon mounts.", 14, C.Ink2, F.Regular, 700)
        Gui:endContainer()
    else
        Style.columnHeads(COLUMNS)
        for _, mount in ipairs(mounts) do
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(42)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(mount.id, 280, 13, C.Ink2, F.Number)
            local place = mount.zone and (words(mount.zone) .. (mount.side and (", " .. mount.side) or "")) or "-"
            Style.cell(place, 220, 13, C.Ink, F.Regular)
            Style.cell(mount.size and mount.size:upper() or "-", 100, 13, C.Ink, F.Number)
            Style.cell(words(mount.role), 200, 13, C.Ink, F.Regular)
            Gui:beginStackContainer()
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            if mount.weapon then Style.text(mount.weapon, 14, C.Cyan, F.Medium) else Style.text("empty", 13, C.Ink3, F.Italic) end
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
            Gui:endContainer()
            Style.rule()
        end
    end
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    Style.wrapped("Read only: refitting weapons isn't in the game yet.", 12, C.Ink3, F.Regular, 900)
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
    Gui:endContainer()
end

return Loadout
