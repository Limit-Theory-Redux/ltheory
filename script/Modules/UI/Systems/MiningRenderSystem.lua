local DrawEx = require("UI.DrawEx")
local Items = require("Shared.Registries.Items")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local MapStyle = require("Modules.Map.MapStyle")
local Economy = require("Modules.Economy.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local PlayerProspecting = require("Modules.Player.Managers.PlayerProspecting")
local MiningGuide = require("Modules.Player.Managers.MiningGuide")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local ShipActions = require("Input.ActionBindings.ShipActions")
local ControlsHelp = require("Input.ControlsHelp")

local C, F = MapStyle.Color, MapStyle.Font
local color = MapStyle.color

-- Design: doc/script/player.md (Mining)

---Draws the player's mining over the flight view, immediately (Imm), in the docked screens' style
---(`MapStyle`), like discovery's strip:
--- - the mining panel at the bottom left, over discovery's strip: the loop's steps with the one the
---   player is in, the next thing to do (`MiningGuide`), the laser's charge and the hold's fill, and
---   the ore the pulse found round the ship (`PlayerProspecting`);
--- - a mark on each prospected rock: its likely ore and how strong its signal is or, once scanned, its
---   ore and units; and how far it is;
--- - a card beside the scanned rock ahead: its ore, units and veins, how much of the hold it fills, and
---   who buys it;
--- - the pulse's ring while it sweeps out.
---The panel shows while there is something to show: the laser on, a rock with ore ahead, a pulse
---sweeping, or its finds still marked.
---@class MiningRenderSystem
local MiningRenderSystem = Class("MiningRenderSystem", function(self) end)

-- The panel's accent: a warm ore amber, apart from discovery's cyan.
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

-- Marks ------------------------------------------------------------------------------------------------

local ringPoint
---The pulse's ring: a circle of `radius` round `centre` in the system's plane, through `toScreen`.
local function ring(toScreen, ctx, centre, radius, alpha)
    ringPoint = ringPoint or Position(0, 0, 0)
    local px, py
    for i = 0, RING_SEGMENTS do
        local a = i / RING_SEGMENTS * 2 * math.pi
        ringPoint.x, ringPoint.y, ringPoint.z = centre.x + radius * math.cos(a), centre.y, centre.z + radius * math.sin(a)
        local x, y = toScreen(ctx, ringPoint)
        if x and px then DrawEx.SimpleLine(px, py, x, y, color(ORE, alpha), 1) end
        px, py = x, y
    end
end

---A signal's strength: three bars rising, `n` of them lit.
local function bars(x, y, n, c)
    local k = MapStyle.scale
    for i = 1, 3 do
        local h = (3 + 2 * i) * k
        DrawEx.SimpleRect(x + (i - 1) * 5 * k, y + 9 * k - h, 3 * k, h, color(c, i <= n and 0.9 or 0.25))
    end
end

---The card beside a scanned rock: what it holds, what that is to this ship, and who buys it.
---@param ship Entity
---@param rock Entity
---@param x number
---@param y number
local function rockCard(ship, rock, x, y)
    local known = PlayerProspecting:known(rock)
    if not known or known.level < RockKnowledge.Level.Scanned then return end
    local k = MapStyle.scale
    local w, h = 250 * k, 70 * k
    x, y = x + 22 * k, y + 16 * k
    MapStyle.panel(x, y, w, h, 0.8)
    DrawEx.SimpleRect(x + 1, y + 10 * k, 2, h - 20 * k, color(oreColor(known.itemId)))
    local ix, iw = x + 12 * k, w - 22 * k
    MapStyle.text(string.format("%s  ·  %d units", Items:displayName(known.itemId), known.units), 12, ix, y + 8 * k, iw,
        16 * k, C.Ink, 1, F.Semibold)
    local fill = MiningGuide.fillText(ship, known)
    MapStyle.text(string.format("%d veins%s", known.veins or 0, fill and "  ·  " .. fill or ""), 11, ix, y + 27 * k, iw,
        14 * k, C.Ink2, 1, F.Medium)
    local buyer = MiningGuide.bestBuyer(known.itemId)
    local name = buyer and buyer.station:get(require("Modules.Core.Components").Name)
    MapStyle.text(buyer and string.format("%s: %d credits, wants %d", name and name:getName() or "Station", buyer.price,
        buyer.demand) or "Nobody you know buys it now", 11, ix, y + 45 * k, iw, 14 * k, buyer and C.Ink2 or C.Ink3, 1,
        F.Medium)
end

---Draws the pulse's ring while it sweeps and a mark on each prospected rock through
---`toScreen(ctx, pos)`.
---@param toScreen fun(ctx: any, pos: Position): number|nil, number|nil
---@param ctx any
function MiningRenderSystem:drawMarks(toScreen, ctx)
    local front, from = PlayerProspecting:sweep()
    if front and from then
        local reach = UniverseScaleConfig:toGameUnits(Config.game.mining.prospect.rangeM, "starSystem")
        ring(toScreen, ctx, from, reach * front, 0.8 * (1 - front * front))
    end
    local ship = PlayerManager:getShip()
    local rb = ship and ship:get(require("Modules.Physics.Components").RigidBody)
    local here = rb and rb:getRigidBody() and rb:getRigidBody():getPos()
    local k = MapStyle.scale
    -- The rock ahead, unless the laser is on it: then the panel tells. Once scanned it has the card, and its
    -- mark no text.
    local ahead = here and not ship:get(Economy.Mining) and PlayerMining:rockAhead(ship)
    local carded = ahead and (PlayerProspecting:known(ahead) or {}).level == RockKnowledge.Level.Scanned
    for _, mark in ipairs(PlayerProspecting:marks()) do
        local x, y = toScreen(ctx, mark.pos)
        if x then
            local c = oreColor(mark.known.itemId)
            local h = 5 * k
            DrawEx.SimpleTri(x, y - h, x + h, y, x - h, y, color(c, 0.9))
            DrawEx.SimpleTri(x - h, y, x + h, y, x, y + h, color(c, 0.9))
            local known = mark.known
            local ore = Items:displayName(known.itemId)
            local bare = carded and mark.rock and mark.rock.id == ahead.id
            if bare then
                -- The card beside it.
            elseif known.units then
                MapStyle.text(string.format("%s  %d", ore, known.units), 11, x + 9 * k, y - 13 * k, 240 * k, 14 * k,
                    C.Ink, 0.85, F.Semibold)
            else
                bars(x + 9 * k, y - 11 * k, known.bars, c)
                MapStyle.text("likely " .. ore, 11, x + 27 * k, y - 13 * k, 220 * k, 14 * k, C.Ink2, 0.85, F.Medium)
            end
            if here and not bare then
                MapStyle.text(UniverseScaleConfig:formatDistance(here:distance(mark.pos)), 10, x + 9 * k, y + 1 * k,
                    240 * k, 12 * k, C.Ink3, 0.85, F.Number)
            end
        end
    end
    local rockBody = ahead and ahead:get(require("Modules.Physics.Components").RigidBody):getRigidBody()
    if rockBody then
        local x, y = toScreen(ctx, rockBody:getPos())
        if x then rockCard(ship, ahead, x, y) end
    end
end

-- The panel --------------------------------------------------------------------------------------------

local function bar(x, y, w, h, f, c, a)
    DrawEx.SimpleRect(x, y, w, h, color(c, 0.2 * a))
    DrawEx.SimpleRect(x, y, w * math.max(0, math.min(1, f)), h, color(c, a))
end

---The loop's steps in a row, the one the player is in lit.
local function stepRow(x, y, step)
    local k = MapStyle.scale
    for _, name in ipairs(MiningGuide.Steps) do
        local lit = name == step
        MapStyle.text(name, 10, x, y, 44 * k, 14 * k, lit and ORE or C.Ink3, 1, F.Semibold)
        if lit then DrawEx.SimpleRect(x, y + 14 * k, 30 * k, 2 * k, color(ORE)) end
        x = x + 48 * k
    end
end

---Draws the mining panel at the bottom left of a `w` x `h` screen, over discovery's strip; nothing
---while there is nothing to show.
---@param w number
---@param h number
function MiningRenderSystem:drawPanel(w, h)
    local ship = PlayerManager:getShip()
    if not ship or not ship:get(Economy.MiningLaser) then return end
    local mining = ship:get(Economy.Mining)
    local front = PlayerProspecting:sweep()
    local marks = #PlayerProspecting.found > 0
    if not mining and not front and not marks and not PlayerMining:rockAhead(ship) then return end
    local advice = MiningGuide.advise(ship, { mine = ControlsHelp.keysOf(ShipActions.Mine),
        pulse = ControlsHelp.keysOf(ShipActions.Prospect) })

    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    local pw, ph = math.floor(380 * k), math.floor(96 * k)
    -- Over discovery's strip (78 high, 120 off the bottom) when it shows.
    local below = Knowledge:enabled() and (120 + 78 + 10) or 120
    local x, y = math.floor(24 * k), h - ph - math.floor(below * k)
    MapStyle.panel(x, y, pw, ph, 0.8)
    DrawEx.SimpleRect(x + 1, y + 12 * k, 2, ph - 24 * k, color(ORE))
    local ix, iw = x + 16 * k, pw - 30 * k

    local cooldown = PlayerProspecting:cooldown()
    local key = ControlsHelp.keysOf(ShipActions.Prospect)
    local head = front and "PROSPECTING" or cooldown > 0 and string.format("PROSPECT IN %.0f s", math.ceil(cooldown))
        or (key .. "  PROSPECT")
    stepRow(ix, y + 8 * k, advice.step)
    MapStyle.text(head, 10, ix, y + 8 * k, iw, 14 * k, ORE, 1, F.Number, 1)
    if front then bar(ix, y + 24 * k, iw, 2 * k, front, ORE, 1) end

    MapStyle.text(advice.text, 12, ix, y + 28 * k, iw, 16 * k, advice.good and C.Ink or C.Ink2, 1, F.Medium)

    -- The laser's charge and the hold's fill.
    local half = (iw - 12 * k) / 2
    local charge = mining and mining.manual and (mining.charge or 0) or 1
    local _, used, capacity = PlayerManager:cargo()
    local fill = capacity and capacity > 0 and used / capacity or 0
    MapStyle.text("LASER", 9, ix, y + 48 * k, 50 * k, 12 * k, C.Ink3, 1, F.Semibold)
    bar(ix + 46 * k, y + 53 * k, half - 46 * k, 3 * k, charge, mining and mining.recharging and C.Ink3 or ORE, 1)
    MapStyle.text("HOLD", 9, ix + half + 12 * k, y + 48 * k, 50 * k, 12 * k, C.Ink3, 1, F.Semibold)
    bar(ix + half + 52 * k, y + 53 * k, half - 40 * k, 3 * k, fill, fill > 0.95 and C.Gold or ORE, 1)

    local makeup = PlayerProspecting:makeupText(string.format("%d rocks with ore  ·  ", PlayerProspecting.rocks), "")
    if makeup ~= "" then
        MapStyle.text(makeup, 11, ix, y + 68 * k, iw, 14 * k, C.Ink2, 1, F.Medium)
    else
        MapStyle.text(string.format("%s to prospect the rocks round you", key), 11, ix, y + 68 * k, iw, 14 * k, C.Ink3, 1,
            F.Italic)
    end
end

return MiningRenderSystem()
