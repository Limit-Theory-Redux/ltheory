---The hull material of a generated design (`Materials.ShipHull`): its generation's `material`
---colours and the features its seed rolls from the generation's `features` rules (a ship-generation
---ruleset's, `Config/Gen/ShipRulesets`). Ships and stations share it, so a faction's hulls match.
local Materials     = require("Shared.Registries.Materials")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

local HullMaterials = {}

-- The albedo each hull mesh was scaled by (`scaleAlbedo`), for the fittings on it to match. Weak: a
-- mesh that is gone takes its entry with it.
local albedos = setmetatable({}, { __mode = "k" })

---A string of what a value holds, the same for equal content (keys sorted, numbers to 6 digits).
---@param value any
---@return string
---Scales a hull mesh's albedo by `factor` where the metal shader reads it: its occlusion, the first
---texture coordinate (`uvx`). Vertex by vertex through `Mesh:getVertex`, not `lockVertexData`: a
---Lua callback run from C can crash LuaJIT when the call into C was made from compiled code.
---@param mesh Mesh
---@param factor number
function HullMaterials.scaleAlbedo(mesh, factor)
    for i = 0, mesh:getVertexCount() - 1 do
        if i % 16384 == 16383 then FrameScheduler:checkpoint() end
        local vertex = mesh:getVertex(i)
        vertex.uvx = vertex.uvx * factor
    end
    albedos[mesh] = (albedos[mesh] or 1) * factor
end

---The mean of `mesh`'s occlusion-and-albedo channel (the first texture coordinate) over its surface, each face
---weighing by its area and by how open it lies: how light the hull looks from afar. A face that others cover (a
---plate's underside) is dark but never seen, and so hardly counts. A coarser level of a hull scaled to its hull's
---mean doesn't brighten or darken when it takes over.
---@param mesh Mesh
---@return number
function HullMaterials.meanShade(mesh)
    local sum, seen = 0, 0
    for i = 0, mesh:getIndexCount() - 3, 3 do
        if i % 24576 == 24573 then FrameScheduler:checkpoint() end
        local a, b, c = mesh:getVertex(mesh:getIndex(i)), mesh:getVertex(mesh:getIndex(i + 1)),
            mesh:getVertex(mesh:getIndex(i + 2))
        local ux, uy, uz = b.px - a.px, b.py - a.py, b.pz - a.pz
        local wx, wy, wz = c.px - a.px, c.py - a.py, c.pz - a.pz
        local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
        local w = math.sqrt(nx * nx + ny * ny + nz * nz)
        local shade = (a.uvx + b.uvx + c.uvx) / 3
        sum = sum + w * shade * shade
        seen = seen + w * shade
    end
    return seen > 0 and sum / seen or 1
end

---The albedo `mesh` was scaled by (`scaleAlbedo`): 1 when never.
---@param mesh Mesh
---@return number
function HullMaterials.albedoOf(mesh)
    return albedos[mesh] or 1
end

local function byName(a, b) return tostring(a) < tostring(b) end

function HullMaterials.signature(value)
    local kind = type(value)
    if kind == "number" then return string.format("%.6g", value) end
    if kind ~= "table" then return tostring(value) end
    local keys, named = {}, true
    for key in pairs(value) do
        keys[#keys + 1] = key
        named = named and type(key) == "string"
    end
    -- (The plain sort gives names the same order, without a call for each comparison.)
    if named then table.sort(keys) else table.sort(keys, byName) end
    local parts = {}
    for i, key in ipairs(keys) do parts[i] = tostring(key) .. "=" .. HullMaterials.signature(value[key]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

-- The hull materials made so far, by design (weak: a material goes with its last ship).
local hullMaterials = setmetatable({}, { __mode = "v" })

---The features of a design, rolled from its generation's `features` rules (a ship-generation
---ruleset's, `Config.Gen.ShipRulesets`) with its seed: the same design always gets the same.
---@param seed integer
---@param rules table<string, Rule>|nil
---@return table<string, any>
function HullMaterials.featuresOf(seed, rules)
    local features = {}
    if not rules then return features end
    local rng = RNG.Create(seed + 0x5eed)
    local names = {}
    for name in pairs(rules) do names[#names + 1] = name end
    table.sort(names) -- a fixed order: the rolls do not depend on the table's
    for _, name in ipairs(names) do features[name] = RuleEvaluator.evaluate(rng, rules[name], nil, name) end
    return features
end

---The procedural hull material (`Materials.ShipHull`) of a design: the generation's `material`
---colours (fields of the shader's `MaterialParams`, each `{x, y, z, w}`), with the design's rolled
---features turning windows, markings, bridge bands and canopy glass on or off. Nil without a
---`material` or before the material types exist. The generation's `detailScale` (1 by default)
---draws plates that many times larger; with `station`, windows run in decks along the design's axis, at
---their true size, and its engine-tagged parts glow as lights.
---@param seed integer
---@param generation table|nil
---@return Material|nil
function HullMaterials.of(seed, generation)
    local spec = generation and generation.material
    if not spec or not Materials.ShipHull then return nil end
    local key = HullMaterials.signature(spec) .. "|" .. HullMaterials.signature(generation.features) .. "|" .. tostring(seed)
        .. "|" .. tostring(generation.detailScale or 1) .. "|" .. tostring(generation.station or false)
    local material = hullMaterials[key]
    if material then return material end
    material = Materials.ShipHull:instance()
    local p = material:params()
    for name, v in pairs(spec) do
        local field = p[name]
        field.x, field.y, field.z, field.w = v[1], v[2], v[3], v[4]
    end
    p.panel.w = (seed % 997) * 0.731
    -- A design far larger than a ship (a station) draws its plates larger.
    p.pattern.z = generation.detailScale or 1
    -- A station's windows: decks stacked along its axis; its engine-tagged parts are its lights.
    -- A gate's paint goes round its ring.
    p.pattern.w = generation.station and 1 or generation.id == "gate" and -1 or 0
    local features = HullMaterials.featuresOf(seed, generation.features)
    -- Its own paint within its style: brighter or darker (`tone`), warmer or cooler (`warmth`); and its
    -- plates larger or smaller (`plateScale`).
    if features.tone or features.warmth then
        local t, w, c = features.tone or 1, features.warmth or 0, p.hullColor
        c.x = math.min(1, c.x * t * (1 + w))
        c.y = math.min(1, c.y * t)
        c.z = math.min(1, c.z * t * (1 - w))
    end
    if features.plateScale then p.panel.x = p.panel.x * features.plateScale end
    if features.windows == false then p.windows.w = 0 end
    if features.litShare then p.windows.y = features.litShare end
    if features.decks then p.windows.z = features.decks end
    if features.markings == false then p.accentColor.w = 0 end
    if features.bridgeWindows == false then p.features.x = 0 end
    if features.canopy == false then p.features.y = 0 end
    if features.weathering then p.features.z = features.weathering end
    if features.scratches then p.features.w = features.scratches end
    material:commit()
    hullMaterials[key] = material
    return material
end

-- How well each kind of faction keeps its hulls up (0 neglected .. 1 spotless), for `wearOf`: the
-- empire's navy keeps its hulls painted, raiders patch theirs with whatever they take.
local UPKEEP_OF = {
    [Enums.FactionType.Player] = 0.8,
    [Enums.FactionType.Corporation] = 0.75,
    [Enums.FactionType.TradingGuild] = 0.6,
    [Enums.FactionType.Kingdom] = 0.7,
    [Enums.FactionType.DemocraticUnion] = 0.65,
    [Enums.FactionType.TribalUnion] = 0.4,
    [Enums.FactionType.Empire] = 0.9,
    [Enums.FactionType.Marauders] = 0.15,
}
-- Independents' (no faction) upkeep.
local UPKEEP_INDEPENDENT = 0.35

-- The modules `wearOf` reads, resolved on its first call (not at load: they load after the
-- materials), so no draw goes through `require`.
local Rendering, CoreComponents, NameComponent, Constructs, Economy, Factions, FactionManager

local function bindModules()
    Rendering = require("Modules.Rendering.Components")
    CoreComponents = require("Modules.Core.Components")
    NameComponent = require("Modules.Core.Components.NameComponent")
    Constructs = require("Modules.Constructs.Components")
    Economy = require("Modules.Economy.Components")
    Factions = require("Modules.Factions.Components")
    FactionManager = require("Modules.Factions.Managers.FactionManager")
end

-- How hard a drive burns with no thrust asked of it (0..1), and the seconds its flame takes to follow the thrust
-- and its bell to warm and to cool.
local DRIVE_IDLE, BURN_S, WARM_S, COOL_S = 0.12, 0.15, 1.5, 5

-- A Park-Miller step (exact in a double: 48271 x 2^31 is under 2^53) and the uniform 0..1 it gives.
local function nextHash(h) return (h * 48271) % 2147483647 end
local function uniform(h) return h / 2147483647 end

---A hull's own wear, worked out once: from the name it was made with (a new one doesn't change its look)
---and its owner's faction kind.
---@param entity Entity
---@param weapon number 1 for a turret, else 0
---@return table wear { age, upkeep, seed, weapon }
local function hullWearOf(entity, weapon)
    local named = entity:get(NameComponent)
    local name = named and named:getFirstName() or tostring(entity.id)
    local h = 7
    for i = 1, #name do h = (h * 31 + name:byte(i)) % 2147483647 end
    h = nextHash(nextHash(h + 1))
    -- Most hulls are some years old; a few new, a few very old.
    local age = uniform(h) ^ 0.8
    local faction = FactionManager:factionOf(entity)
    if not faction then
        local ownership = entity:get(Economy.Ownership)
        faction = ownership and FactionManager:factionOf(ownership:getOwner())
    end
    local data = faction and faction:get(Factions.Faction)
    local base = data and UPKEEP_OF[data:getType()] or UPKEEP_INDEPENDENT
    h = nextHash(h)
    local upkeep = math.max(0, math.min(1, base + (uniform(h) - 0.5) * 0.3))
    h = nextHash(h)
    return { age, upkeep, uniform(h) * 1000, weapon }
end

---The colour `entity`'s emitters glow in (`Materials.ShipHull`'s `drawUser[3]`): its render's
---`emitterTint` {r, g, b, brightness}, else 0, 0, 0, 0 (its inlays in its hull's accent).
---@param entity Entity
---@return number r
---@return number g
---@return number b
---@return number brightness
function HullMaterials.emitterOf(entity)
    if not Rendering then bindModules() end
    local render = entity:get(Rendering.Render)
    local tint = render and render.emitterTint
    if tint then return tint[1], tint[2], tint[3], tint[4] end
    return 0, 0, 0, 0
end

---A hull's age and upkeep, for its wear (`Materials.ShipHull`'s `drawUser[2]`): from its first name (the
---same hull always looks as old, renamed or not) and its owner's faction kind (how well it is kept up), each
---varied a little per hull. Nothing of it is saved: a loaded game's hulls look as old as before.
---Kept on its render component (`materialState`), so it goes with the entity. A turret's is its
---ship's (by reference: a ship's set later reaches its guns), taken again only if its ship changes;
---a turret on no ship has its own.
---@param entity Entity
---@return number age 0 new .. 1 as old as hulls get
---@return number upkeep 0 neglected .. 1 kept spotless
---@return number seed 0 .. 1000: where its patches and chips lie
---@return number weapon 1 for a turret (its muzzles scorched), else 0
function HullMaterials.wearOf(entity)
    if not Rendering then bindModules() end
    local render = entity:get(Rendering.Render)
    local state = render and render.materialState
    if state then
        if not state.ship then return state[1], state[2], state[3], state[4] end
        local parent = entity:get(CoreComponents.Parent)
        if parent and parent:getParent() == state.ship then
            local of = state.of
            return of[1], of[2], (of[3] + 17.3) % 1000, 1
        end
    end
    -- Its first draw, or a turret moved to another ship.
    if entity:get(Constructs.Turret) then
        local parent = entity:get(CoreComponents.Parent)
        local ship = parent and parent:getParent()
        local shipRender = ship and ship ~= entity and ship:get(Rendering.Render)
        if shipRender then
            HullMaterials.wearOf(ship)
            local of = shipRender.materialState
            if of then
                if render then render.materialState = { ship = ship, of = of } end
                return of[1], of[2], (of[3] + 17.3) % 1000, 1
            end
        end
        state = hullWearOf(entity, 1)
    else
        state = hullWearOf(entity, 0)
    end
    if render then render.materialState = state end
    return state[1], state[2], state[3], state[4]
end

---How a hull's drives look (`Materials.ShipHull`'s `drawUser[4]`): how hard they burn, by its forward thrust,
---idling at `DRIVE_IDLE`, and how hot their bells are, which follows within seconds. Both 0 for a hull with no
---controls (a station, a turret, a ship asleep, which shows no flame either). Kept with its wear (`wearOf`, which
---comes first).
---@param entity Entity
---@param now number Simulated seconds
---@return number burn 0..1
---@return number heat 0..1
function HullMaterials.drivesOf(entity, now)
    local render = entity:get(Rendering.Render)
    local state = render and render.materialState
    if not state or state.ship then return 0, 0 end
    local input = entity:get(Constructs.ControlInput)
    if not input and not state.burnAt then return 0, 0 end
    local thrust = input and math.max(0, math.min(1, input:getThrustForward() or 0))
    local target = thrust and DRIVE_IDLE + (1 - DRIVE_IDLE) * thrust or 0
    local dt = state.burnAt and now - state.burnAt or -1
    state.burnAt = now
    if dt < 0 then
        -- First drawn, or a clock set back: as it has long burnt.
        state.burn, state.heat = target, target
    elseif dt > 0 then
        state.burn = state.burn + (target - state.burn) * (1 - math.exp(-dt / BURN_S))
        local follow = target > state.heat and WARM_S or COOL_S
        state.heat = state.heat + (target - state.heat) * (1 - math.exp(-dt / follow))
    end
    return state.burn, state.heat
end

---Sets a hull's age and upkeep (a testbed's, or a hull just repaired), its seed kept; its turrets
---follow it.
---@param entity Entity
---@param age number 0..1
---@param upkeep number 0..1
function HullMaterials.setWear(entity, age, upkeep)
    HullMaterials.wearOf(entity)
    local render = entity:get(Rendering.Render)
    local state = render and render.materialState
    if state and not state.ship then state[1], state[2] = age, upkeep end
end

return HullMaterials
