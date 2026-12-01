-- The Loadout screen of the docked station screens: the mounts of the ship the player flies, read
-- only: each mount's place on the hull (zone and side), its size class and role, and the weapon on it
-- (or empty). Refitting isn't in the game yet. Data: `PlayerShipInfo` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")

local C = Style.Color
local F = Style.Font

local Loadout = {}

local COLUMNS = { { "Mount", 280 }, { "Place", 220 }, { "Size", 100 }, { "Role", 200 }, { "Weapon", nil } }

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
    Style.wrapped("Read only: refitting a ship isn't in the game yet.", 12, C.Ink3, F.Regular, 900)
    Gui:endContainer()
    Style.fill()
    Style.endPanel()
    Gui:endContainer()
end

return Loadout
