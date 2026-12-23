-- Bottom right of the flight HUD, under the line along its foot: the
-- credits, how full the hold is, and the supplies aboard the ship burns by
-- itself (warp cells, shield cartridges, survey probes, jump cores).
--
-- Warp cells always show, as a ship without them crawls at warp; the others
-- only while there are some. Where there is no room for all of it, the last
-- of `SUPPLIES` give way first, then the hold.

local E = require("UI.HmGui.Styles.EdgeStyle")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")
local MenuBarPanel = require("UI.HmGui.Views.Gameplay.MenuBarPanel")
local UIJuice = require("UI.HmGui.Components.Hud.UIJuice")
local Items = require("Shared.Registries.Items")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")

---@class (exact) ResourcesPanel
---@field collect fun(): ResourceReadout[]
---@field fit fun(readouts: ResourceReadout[], maxWidth: number, scale: number): ResourceReadout[]
---@field render fun()
local ResourcesPanel = {}

--- One figure along the row.
---@class (exact) ResourceReadout
---@field label string|nil
---@field value string
---@field unit string|nil
---@field color Color the figure's

---@class (exact) ResourceSupply
---@field item string the item's name
---@field label string
---@field always boolean shown with none aboard too

---@type ResourceSupply[]
local SUPPLIES = {
    { item = "Deuterium Slip-Cell", label = "Warp cells", always = true },
    { item = "Aegis Flux Cartridge", label = "Shield cartridges", always = false },
    { item = "Aether Survey Probe", label = "Probes", always = false },
    { item = "Helium-3 Singularity Core", label = "Jump cores", always = false },
}

local C = E.color
local SPACING = 22
local WORD_GAP = 6
local NEARLY_FULL = 0.9

---@param n number
---@return string
local function thousands(n)
    local out = tostring(math.floor(n + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

--- What there is to show, the most needed first.
---@return ResourceReadout[]
function ResourcesPanel.collect()
    local credits, tint = UIJuice.walletDisplay(PlayerWallet:get())
    local used, capacity = PlayerCargo:getLoad()
    local full = capacity > 0 and used / capacity or 0
    ---@type ResourceReadout[]
    local out = {
        { value = thousands(credits), unit = "cr", color = tint or C.white },
        {
            label = full >= 0.995 and "Cargo full" or "Cargo",
            value = thousands(used) .. " / " .. thousands(capacity),
            unit = "m³",
            color = full >= NEARLY_FULL and C.gold or C.white,
        },
    }
    for _, supply in ipairs(SUPPLIES) do
        local def = Items:getByName(supply.item)
        local units = def and PlayerCargo:count(def.id) or 0
        if units > 0 or supply.always then
            out[#out + 1] = {
                label = supply.label,
                value = units > 0 and thousands(units) or "none",
                color = units > 0 and C.white or C.gold,
            }
        end
    end
    return out
end

---@param r ResourceReadout
---@param s number
---@return number
local function widthOf(r, s)
    local words, figures = E.font(E.type.caption, "medium", s), E.mono(E.type.mono, true, s)
    local w = figures:getSize(r.value).z
    if r.label then w = w + words:getSize(r.label).z + WORD_GAP end
    if r.unit then w = w + words:getSize(r.unit).z + WORD_GAP end
    return math.ceil(w)
end

--- As many of them, from the first, as have room side by side.
---@param readouts ResourceReadout[]
---@param maxWidth number design pixels
---@param scale number
---@return ResourceReadout[]
function ResourcesPanel.fit(readouts, maxWidth, scale)
    ---@type ResourceReadout[]
    local out = {}
    ---@type number
    local w = 0
    for _, r in ipairs(readouts) do
        w = w + widthOf(r, scale) + (#out > 0 and SPACING or 0)
        if w > maxWidth then break end
        out[#out + 1] = r
    end
    return out
end

function ResourcesPanel.render()
    if not MenuBarPanel.flying() then return end
    local s = E.hudScale()
    local winW = Window:width()
    local _, barRight = HudLanes.bottomCenterBounds()
    local room = HudLanes.toDesignPx(winW - (barRight or winW * 0.5), s)
        - MenuBarPanel.LEFT - MenuBarPanel.ACTION_BAR_GAP
    local shown = ResourcesPanel.fit(ResourcesPanel.collect(), room, s)

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
    Gui:setPaddingEx(0, 0, MenuBarPanel.LEFT, MenuBarPanel.BOTTOM)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(MenuBarPanel.rowHeight(s))
    Gui:setSpacing(SPACING)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    -- (the credits, first of them, at the edge of the screen)
    for i = #shown, 1, -1 do
        local r = shown[i]
        if r then
            Gui:beginHorizontalContainer()
            Gui:setSpacing(WORD_GAP)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            local words = E.font(E.type.caption, "medium")
            if r.label then E.over(r.label, words, C.sub) end
            E.over(r.value, E.mono(E.type.mono, true), r.color)
            if r.unit then E.over(r.unit, words, C.sub) end
            Gui:endContainer()
        end
    end
    Gui:endContainer()
    Gui:endContainer()
end

return ResourcesPanel
