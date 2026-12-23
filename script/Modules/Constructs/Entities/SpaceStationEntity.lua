local PhysicalEntity = require("Modules.PhysicalEntity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local Core = require("Modules.Core.Components")

---@class (exact) StationTurretHardpoint
---@field mountId string
---@field localPosition Position
---@field surfaceNormal Vec3f
---@field mountSizeClass string
---@field mountRole string

---@class (exact) StationStats
---@field maxHealth number
---@field defense ShipStatsDefense
---@field team string|nil
---@field sizeClass string|nil
---@field hardpoints StationTurretHardpoint[]|nil

-- Perimeter turret hardpoints in local station space (StationModels span
-- ~7.5..11.5 units radius), placed outside the bounding envelope for clear
-- 360-degree dorsal/ventral firing arcs.
local function defaultStationHardpoints()
    ---@type StationTurretHardpoint[]
    local hardpoints = {}
    local rings = {
        { y = 5.2,  r = 11.0, prefix = "dorsal",  count = 4, phase = 0 },
        { y = -5.2, r = 11.0, prefix = "ventral", count = 4, phase = math.pi * 0.25 },
    }
    local idx = 0
    for _, ring in ipairs(rings) do
        for k = 0, ring.count - 1 do
            idx = idx + 1
            local angle = ring.phase + (k / ring.count) * math.pi * 2
            local lx = math.cos(angle) * ring.r
            local ly = ring.y
            local lz = math.sin(angle) * ring.r
            local len = math.sqrt(lx * lx + ly * ly + lz * lz)
            hardpoints[idx] = {
                mountId = string.format("station_%s_%d", ring.prefix, k + 1),
                localPosition = Position(lx, ly, lz),
                surfaceNormal = Vec3f(lx / len, ly / len, lz / len),
                mountSizeClass = "M",
                mountRole = "point_defense",
            }
        end
    end
    return hardpoints
end

---Create a SpaceStation entity with defensive hardpoints and Targetable component
---@param seed GameSeed
---@param meshes MeshWithMaterial[]
---@param stats StationStats|nil
---@return Entity
return function(seed, meshes, stats)
    local entity = PhysicalEntity("SpaceStationEntity", seed,
        Physics.RigidBody(),
        Rendering.Render(meshes),
        Core.Health(stats and stats.maxHealth),
        Constructs.Defense(
            stats and stats.defense and stats.defense.maxHealth,
            stats and stats.defense and stats.defense.maxShield,
            stats and stats.defense and stats.defense.armor,
            stats and stats.defense and stats.defense.shieldRegen
        ),
        Constructs.Targetable(
            stats and stats.team or "neutral",
            stats and stats.sizeClass or "capital"
        ),
        -- Its store, its market and the hands that work it are added by the
        -- game state when it places the station (Meridian:spawnStations)
        Economy.Stock())
    entity.turretHardpoints = (stats and stats.hardpoints) or defaultStationHardpoints()
    return entity
end
