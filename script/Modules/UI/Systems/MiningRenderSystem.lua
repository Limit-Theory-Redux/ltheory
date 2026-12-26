local DrawEx = require("UI.DrawEx")
local Items = require("Shared.Registries.Items")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local MapStyle = require("Modules.Map.MapStyle")
local PhysicsComponents = require("Modules.Physics.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerProspecting = require("Modules.Player.Managers.PlayerProspecting")
local MiningGuide = require("Modules.Player.Managers.MiningGuide")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local MissionHud = require("Modules.Missions.Managers.MissionHud")
local MissionSystem = require("Modules.Missions.Systems.MissionSystem")

local C, F = MapStyle.Color, MapStyle.Font
local color = MapStyle.color

-- Design: doc/script/player.md (Mining)

---Draws the player's mining in the flight view, immediately (Imm):
--- - a mark on each prospected rock in its likely ore's colour, bigger the stronger its signal: an outline
---   until it is scanned, then filled. What it is, the action line tells of the one the ship points at
---   (`MiningGuide`);
--- - the pulse's ring while it sweeps out;
--- - with a full hold, a mark on the station that pays the most for the ore, at the window's edge while it
---   is out of view. A station the tracked mission marks has that mark alone.
---@class MiningRenderSystem
local MiningRenderSystem = Class("MiningRenderSystem", function(self) end)

-- A warm ore amber, apart from discovery's cyan.
local ORE = { 0.98, 0.74, 0.38 }
-- Each ore's mark, by its item's name; others take `ORE`.
local ORE_COLORS = {
    IronOre = { 0.90, 0.56, 0.42 },
    CopperOre = { 0.98, 0.62, 0.28 },
    SilicateOre = { 0.78, 0.78, 0.84 },
    AluminumOre = { 0.70, 0.86, 0.98 },
    BerylliumOre = { 0.45, 0.92, 0.76 },
    ThoriumOre = { 0.98, 0.90, 0.35 },
    WaterIce = { 0.62, 0.86, 1.00 },
}
local RING_SEGMENTS = 64
-- The marks' half height for a signal of no bars, and what each bar adds; the buyer's mark's distance from
-- the window's edge (1080p pixels).
local MARK, MARK_BAR, EDGE = 2.5, 1.2, 60

local colorById = {}
---@param itemId integer
---@return number[]
local function oreColor(itemId)
    local c = colorById[itemId]
    if not c then
        local def = Items:getDefinition(itemId)
        c = def and ORE_COLORS[(def.name or ""):gsub(" ", "")] or ORE
        colorById[itemId] = c
    end
    return c
end

local ringPoint
---The pulse's ring: a circle of `radius` round `centre` in the system's plane.
---@param projector ScreenProjector
local function ring(projector, centre, radius, alpha)
    ringPoint = ringPoint or Position(0, 0, 0)
    local px, py
    for i = 0, RING_SEGMENTS do
        local a = i / RING_SEGMENTS * 2 * math.pi
        ringPoint.x, ringPoint.y, ringPoint.z = centre.x + radius * math.cos(a), centre.y, centre.z + radius * math.sin(a)
        local x, y = ScreenProjection.toScreen(projector, ringPoint)
        if x and px then DrawEx.SimpleLine(px, py, x, y, color(ORE, alpha), 1) end
        px, py = x, y
    end
end

---A diamond `h` to each side of x, y, filled or as an outline.
local function diamond(x, y, h, c, filled)
    if filled then
        DrawEx.SimpleTri(x, y - h, x + h, y, x - h, y, c)
        DrawEx.SimpleTri(x - h, y, x + h, y, x, y + h, c)
        return
    end
    DrawEx.SimpleLine(x, y - h, x + h, y, c, 1)
    DrawEx.SimpleLine(x + h, y, x, y + h, c, 1)
    DrawEx.SimpleLine(x, y + h, x - h, y, c, 1)
    DrawEx.SimpleLine(x - h, y, x, y - h, c, 1)
end

---With a full hold, the mark on the station that pays the most for its ore.
---@param projector ScreenProjector
local function drawBuyer(projector)
    local ship = PlayerManager:getShip()
    local ore = ship and MiningGuide.oreToSell(ship)
    local buyer = ore and MiningGuide.bestBuyer(ore)
    local rb = buyer and buyer.station:get(PhysicsComponents.RigidBody)
    if not buyer or not rb or not rb:getRigidBody() then return end
    local mission = MissionSystem:tracked()
    local line = mission and MissionHud.lineOf(mission)
    if line and line.mark and line.mark.entity == buyer.station then return end
    local k, pos = MapStyle.scale, rb:getRigidBody():getPos()
    local margin = EDGE * k
    local x, y = ScreenProjection.toScreen(projector, pos)
    if not x or not ScreenProjection.inViewport(projector, x, y, -margin) then
        x, y = ScreenProjection.edgeOf(projector, pos, margin)
    end
    diamond(x, y, 6 * k, color(ORE), true)
    -- The text on the side with room for it.
    local w, h = 260 * k, 14 * k
    local right = x + w < projector.x + projector.w
    MapStyle.text(MiningGuide.buyerText(buyer), 12, right and x + 11 * k or x - 11 * k - w, y - h / 2, w, h, C.Ink,
        1, F.Semibold, right and 0 or 1)
end

---Draws the marks, the pulse's ring and the buyer's mark.
---@param projector ScreenProjector
function MiningRenderSystem:drawMarks(projector)
    MapStyle.setWindow(projector.w, projector.h)
    local front, from = PlayerProspecting:sweep()
    if front and from then
        local reach = UniverseScaleConfig:toGameUnits(Config.game.mining.prospect.rangeM, "starSystem")
        ring(projector, from, reach * front, 0.8 * (1 - front * front))
    end
    local k = MapStyle.scale
    for _, mark in ipairs(PlayerProspecting:marks()) do
        local x, y = ScreenProjection.toScreen(projector, mark.pos)
        if x then
            diamond(x, y, (MARK + MARK_BAR * (mark.known.bars or 1)) * k, color(oreColor(mark.known.itemId), 0.9),
                mark.known.level >= RockKnowledge.Level.Scanned)
        end
    end
    drawBuyer(projector)
end

return MiningRenderSystem()
