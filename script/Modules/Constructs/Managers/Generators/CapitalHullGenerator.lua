---Layered hull mesh generator (Enums.ShipGeneration.LayeredCapital).
---From a seed plus a recipe it builds an archetype-appropriate sci-fi hull
---(via Shared.Gen.Models.ShipModels), bilateral structural mount sockets, and
---emissive accent meshes, then returns {mesh, meshes, sockets, engines,
---generator}. The sockets are the contract HullMountDiscovery validates
---against when placing mounts. Deterministic: each recipe section draws from
---its own child RNG stream.
---@class (exact) CapitalHullGenerator
local CapitalHullGenerator = {}

local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")
local ShipModels = require("Shared.Gen.Models.ShipModels")
local MeshIndexData = require("Shared.Helpers.MeshIndexData")

local GENERATOR_ID = Enums.ShipGeneration.LayeredCapital
local GENERATOR_VERSION = 4
local MountZone = Enums.Weapon.MountZone
local MountSide = Enums.Weapon.MountSide
local MountSurfaceBand = Enums.Weapon.MountSurfaceBand
local MountId = Enums.Weapon.MountId
local MountPairId = Enums.Weapon.MountPairId

local DEFAULT_SOCKETS = {
    { pairId = "fore_top", zone = MountZone.Fore, surfaceBand = MountSurfaceBand.Top },
    { pairId = "fore_bottom", zone = MountZone.Fore, surfaceBand = MountSurfaceBand.Bottom },
    { pairId = "mid_top", zone = MountZone.Mid, surfaceBand = MountSurfaceBand.Top, z = 0.00 },
    { pairId = "mid_bottom", zone = MountZone.Mid, surfaceBand = MountSurfaceBand.Bottom, z = 0.00 },
    { pairId = "aft_top", zone = MountZone.Aft, surfaceBand = MountSurfaceBand.Top },
    { pairId = "aft_bottom", zone = MountZone.Aft, surfaceBand = MountSurfaceBand.Bottom },
}

local MOUNT_IDS_BY_PAIR = {
    [MountPairId.ForeOuter] = {
        [MountSide.Port] = MountId.ForeOuterPort,
        [MountSide.Starboard] = MountId.ForeOuterStarboard,
    },
    [MountPairId.ForeInner] = {
        [MountSide.Port] = MountId.ForeInnerPort,
        [MountSide.Starboard] = MountId.ForeInnerStarboard,
    },
    [MountPairId.ForePdOuter] = {
        [MountSide.Port] = MountId.ForePdOuterPort,
        [MountSide.Starboard] = MountId.ForePdOuterStarboard,
    },
    [MountPairId.MidPd] = {
        [MountSide.Port] = MountId.MidPdPort,
        [MountSide.Starboard] = MountId.MidPdStarboard,
    },
    [MountPairId.Mid] = {
        [MountSide.Port] = MountId.MidPort,
        [MountSide.Starboard] = MountId.MidStarboard,
    },
    [MountPairId.MidOuter] = {
        [MountSide.Port] = MountId.MidOuterPort,
        [MountSide.Starboard] = MountId.MidOuterStarboard,
    },
    [MountPairId.ForeHeavy] = {
        [MountSide.Port] = MountId.ForeHeavyPort,
        [MountSide.Starboard] = MountId.ForeHeavyStarboard,
    },
    [MountPairId.MidHeavy] = {
        [MountSide.Port] = MountId.MidHeavyPort,
        [MountSide.Starboard] = MountId.MidHeavyStarboard,
    },
    [MountPairId.FlakBattery] = {
        [MountSide.Port] = MountId.FlakBatteryPort,
        [MountSide.Starboard] = MountId.FlakBatteryStarboard,
    },
    [MountPairId.RailgunBattery] = {
        [MountSide.Port] = MountId.RailgunBatteryPort,
        [MountSide.Starboard] = MountId.RailgunBatteryStarboard,
    },
    [MountPairId.ForePdBottom] = {
        [MountSide.Port] = MountId.ForePdBottomPort,
        [MountSide.Starboard] = MountId.ForePdBottomStarboard,
    },
    [MountPairId.MidPdBottom] = {
        [MountSide.Port] = MountId.MidPdBottomPort,
        [MountSide.Starboard] = MountId.MidPdBottomStarboard,
    },
    [MountPairId.AftPdBottom] = {
        [MountSide.Port] = MountId.AftPdBottomPort,
        [MountSide.Starboard] = MountId.AftPdBottomStarboard,
    },
    [MountPairId.AftInner] = {
        [MountSide.Port] = MountId.AftInnerPort,
        [MountSide.Starboard] = MountId.AftInnerStarboard,
    },
    [MountPairId.AftPd] = {
        [MountSide.Port] = MountId.AftPdPort,
        [MountSide.Starboard] = MountId.AftPdStarboard,
    },
    [MountPairId.AftOuter] = {
        [MountSide.Port] = MountId.AftOuterPort,
        [MountSide.Starboard] = MountId.AftOuterStarboard,
    },
}

---@class (exact) CapitalHullSocketDescriptor
---@field pairId? string
---@field socketId? string
---@field zone? string
---@field surfaceBand? string
---@field z? number
---@field xFactor? number
---@field centre? boolean one mount on the centreline in place of a pair
---@field arc? number degrees it turns to either side of dead ahead (all the way round if not given)
---@field yFactor? number
---@field padRadius? number
---@field mountSizeClass? string
---@field mountRole? string
---@field allowedSizeClasses? string[]
---@field footprintRadius? number
---@field forwardClearance? number
---@field clearanceHeight? number

---@class (exact) CapitalHullDimensions : ShipDims
---@field length number
---@field beam number
---@field height number

---@class (exact) CapitalHullMountDecks
---@field sockets? CapitalHullSocketDescriptor[]
---@field jitter? number

---@param descriptor CapitalHullSocketDescriptor
---@param side string
---@param index integer
---@return string
local function socketIdFor(descriptor, side, index)
    local pairId = descriptor.pairId or descriptor.socketId
    local knownPair = pairId and MOUNT_IDS_BY_PAIR[pairId]
    if knownPair and knownPair[side] then
        return knownPair[side]
    end
    return (descriptor.socketId or pairId or ("socket_" .. index))
        .. "_" .. side
end

---@param value number|nil
---@param minimum number
---@param maximum number
---@param fallback number
---@return number
local function bounded(value, minimum, maximum, fallback)
    value = value == nil and fallback or value
    return math.max(minimum, math.min(maximum, value))
end

---@generic T
---@param source T
---@return T
local function copyTable(source)
    local result = {}
    if type(source) == "table" then
        for key, value in pairs(source) do
            if isPlainTable(value) then
                rawset(result, key, copyTable(value))
            else
                rawset(result, key, value)
            end
        end
    end
    return result
end

---@param master RNG
---@return RNG
local function childRng(master)
    local child = RNG.Create(master:get64())
    assert(child, "capital hull generation could not create a child RNG")
    return child
end

---@param surfaceBand string|nil
---@param sideSign number
---@return Vec3f
local function normalForSurface(surfaceBand, sideSign)
    if surfaceBand == MountSurfaceBand.Bottom
        or surfaceBand == MountSurfaceBand.Ventral
        or surfaceBand == MountSurfaceBand.Underside
    then
        return Vec3f(0, -1, 0)
    elseif surfaceBand == MountSurfaceBand.Side then
        return Vec3f(sideSign, 0, 0)
    end
    return Vec3f(0, 1, 0)
end

-- A mount's pad radius by its size class, as a share of the hull's beam
local PAD_RADIUS = {
    [Enums.Weapon.MountSizeClass.S] = 0.06,
    [Enums.Weapon.MountSizeClass.M] = 0.075,
    [Enums.Weapon.MountSizeClass.L] = 0.095,
    [Enums.Weapon.MountSizeClass.C] = 0.115,
}

--- The hull's triangles, flattened: nine numbers each.
---@param mesh Mesh
---@return number[]
local function hullTriangles(mesh)
    ---@type table<integer, number>
    local xs = {}
    ---@type table<integer, number>
    local ys = {}
    ---@type table<integer, number>
    local zs = {}
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        xs[i], ys[i], zs[i] = v.px, v.py, v.pz
    end
    ---@type number[]
    local tris = {}
    MeshIndexData.read(mesh, function(idx, count)
        local n = 0
        for i = 0, tonumber(count) - 1 do
            local k = math.floor(tonumber(idx[i]) or 0)
            tris[n + 1], tris[n + 2], tris[n + 3] = xs[k], ys[k], zs[k]
            n = n + 3
        end
    end)
    return tris
end

--- Where a vertical line at (x, z) meets the hull: its highest point
--- (`fromAbove`) or its lowest, or nil if it misses.
---@param tris number[]
---@param x number
---@param z number
---@param fromAbove boolean
---@return number|nil
local function surfaceAt(tris, x, z, fromAbove)
    ---@type number|nil
    local best
    for i = 1, #tris, 9 do
        local ax, ay, az = tris[i], tris[i + 1], tris[i + 2]
        local bx, by, bz = tris[i + 3], tris[i + 4], tris[i + 5]
        local cx, cy, cz = tris[i + 6], tris[i + 7], tris[i + 8]
        local den = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
        if math.abs(den) > 1e-12 then
            local w0 = ((bz - cz) * (x - cx) + (cx - bx) * (z - cz)) / den
            local w1 = ((cz - az) * (x - cx) + (ax - cx) * (z - cz)) / den
            local w2 = 1 - w0 - w1
            if w0 >= 0 and w1 >= 0 and w2 >= 0 then
                local y = w0 * ay + w1 * by + w2 * cy
                if best == nil or (fromAbove and y > best) or (not fromAbove and y < best) then
                    best = y
                end
            end
        end
    end
    return best
end

--- Where a pad of radius `r` sits on the hull near (x, z): the hull under
--- all of it (its highest and lowest point there, as seen from the pad's
--- side), moving inboard until the hull is under the whole pad and not too
--- steep. Nil if it finds nowhere.
---@param tris number[]
---@param x number
---@param z number
---@param r number
---@param fromAbove boolean
---@return number|nil x, number|nil near, number|nil far
local function seat(tris, x, z, r, fromAbove)
    local sign = x < 0 and -1 or 1
    local ax = math.abs(x)
    for _ = 1, 14 do
        local px = sign * ax
        ---@type number|nil
        local near
        ---@type number|nil
        local far
        local ok = true
        for _, o in ipairs({ { 0, 0 }, { r, 0 }, { -r, 0 }, { 0, r }, { 0, -r } }) do
            local y = surfaceAt(tris, px + o[1], z + o[2], fromAbove)
            if not y then
                ok = false
                break
            end
            if near == nil or far == nil then
                near, far = y, y
            elseif fromAbove then
                near, far = math.max(near, y), math.min(far, y)
            else
                near, far = math.min(near, y), math.max(far, y)
            end
        end
        if ok and math.abs(near - far) <= r * 1.2 then
            return px, near, far
        end
        ax = ax * 0.88
    end
    return nil
end

--- Add a weapon mount pad for each socket into `hull`, seated on the hull's
--- surface, and return the structural socket records (each on its pad's
--- face, so HullMountDiscovery finds it).
---
--- Socket descriptors give `z` forward of the hull's middle in hull units,
--- and `xFactor` how far out to the side (of half the beam); the pad moves
--- inboard from there until the hull is under it. The sockets are in the
--- mesh's own frame, where forward is -Z.
---@param hull MeshBuilder
---@param dimensions CapitalHullDimensions
---@param mountDecks CapitalHullMountDecks
---@return HullStructuralSocket[]
local function addStructuralSockets(hull, dimensions, mountDecks)
    local sockets = {}
    local layout = mountDecks.sockets or DEFAULT_SOCKETS
    local halfBeam = dimensions.beam * 0.5
    local tris = hullTriangles(hull:getMesh())

    for index, descriptor in ipairs(layout) do
        local surfaceBand = descriptor.surfaceBand or MountSurfaceBand.Top
        local forward = descriptor.z
        if forward == nil then
            local zone = descriptor.zone
            forward = zone == MountZone.Fore and dimensions.length * 0.30
                or zone == MountZone.Aft and -dimensions.length * 0.30
                or 0
        end
        local z = -forward
        local xFactor = descriptor.xFactor
            or (surfaceBand == MountSurfaceBand.Side and 0.74 or 0.78)
        if descriptor.centre then xFactor = 0 end
        local below = surfaceBand == MountSurfaceBand.Bottom
            or surfaceBand == MountSurfaceBand.Ventral
            or surfaceBand == MountSurfaceBand.Underside
        local isSide = surfaceBand == MountSurfaceBand.Side
        local r = descriptor.padRadius
            or dimensions.beam * (PAD_RADIUS[descriptor.mountSizeClass] or 0.075)

        -- Where the pad goes, the same both sides
        ---@type number|nil
        local centerX
        ---@type number|nil
        local near
        ---@type number|nil
        local far
        if not isSide then
            centerX, near, far = seat(tris, halfBeam * xFactor, z, r, not below)
        end
        if not centerX then
            -- Off the hull (or on its side): a pad where it was asked for
            centerX = halfBeam * xFactor
            local y = below and -dimensions.height * (descriptor.yFactor or 0.30)
                or dimensions.height * (descriptor.yFactor or (isSide and 0 or 0.30))
            near, far = y, y
        end
        centerX = math.abs(centerX)
        local sign = below and -1 or 1
        -- The pad's face stands a little proud of the highest hull under it;
        -- its foot sinks below the lowest, so it meets the hull all round
        local lift = r * 0.32
        local face = near + sign * lift
        local foot = far - sign * r * 0.45
        local halfH = math.abs(face - foot) * 0.5
        local midY = (face + foot) * 0.5

        for _, side in ipairs(descriptor.centre and { MountSide.Center } or { MountSide.Port, MountSide.Starboard }) do
            local sideSign = side == MountSide.Port and -1 or 1
            local x = sideSign * centerX
            local normal = normalForSurface(surfaceBand, sideSign)
            ---@type Position
            local position
            if isSide then
                local halfX, halfY, halfZ = r, r * 1.2, r
                hull:addBox({ x, midY, z }, { halfX, halfY, halfZ }, { ao = 0.84 })
                position = Position(x + sideSign * halfX, midY, z)
            else
                -- A low octagonal barbette, flat on top, with a trim ring
                hull:addPrism({ x, midY, z }, halfH * 2, {
                    axis = "y", sides = 8, radius = r, ao = 0.84,
                })
                hull:addPrism({ x, face - sign * r * 0.06, z }, r * 0.12, {
                    axis = "y", sides = 8, radius = r * 1.12, ao = 0.7,
                    capA = false, capB = false,
                })
                position = Position(x, face, z)
            end

            table.insert(sockets, {
                -- (a lone mount is half of no pair)
                socketId = socketIdFor(descriptor, side, index),
                pairId = not descriptor.centre
                    and (descriptor.pairId or descriptor.socketId or ("socket_" .. index)) or nil,
                zone = descriptor.zone,
                side = side,
                surfaceBand = surfaceBand,
                mountSizeClass = descriptor.mountSizeClass,
                mountRole = descriptor.mountRole,
                arc = descriptor.arc,
                allowedSizeClasses = descriptor.allowedSizeClasses
                    and copyTable(descriptor.allowedSizeClasses)
                    or nil,
                localPosition = position,
                surfaceNormal = normal,
                footprintRadius = descriptor.footprintRadius or r * 0.72,
                forwardClearance = descriptor.forwardClearance
                    or dimensions.length * 0.08,
                clearanceHeight = descriptor.clearanceHeight
                    or math.max(dimensions.height * 0.035, 0.02),
            })
        end
    end

    return sockets
end

---@class (exact) CapitalHullRecipe
---@field id? integer
---@field archetype? string
---@field dimensions? { length?: number, beam?: number, height?: number }
---@field mountDecks? CapitalHullMountDecks
---@field material? MaterialInstance
---@field variantKey? string
---@field faction? string
---@field engines? { x?: number, y?: number, z?: number, radius?: number }[]

---@param seed GameSeed
---@param recipe CapitalHullRecipe|nil
---@return GeneratedShipGeometry
function CapitalHullGenerator:generate(seed, recipe)
    assert(seed ~= nil, "capital hull generation requires a seed")
    recipe = recipe or {}
    local archetype = recipe.archetype or "capital"
    ---@type { length: number, beam: number, height: number }
    local defaults = ShipModels.defaultDimensions(archetype)
    local dimensionsRecipe = recipe.dimensions or {}
    ---@type CapitalHullDimensions
    local dimensions = {
        length = bounded(dimensionsRecipe.length, 2.0, 40.0, defaults.length),
        beam = bounded(dimensionsRecipe.beam, 1.0, 20.0, defaults.beam),
        height = bounded(dimensionsRecipe.height, 0.7, 16.0, defaults.height),
    }
    local mountDecks = recipe.mountDecks or {}
    local master = RNG.Create(seed)
    assert(master, "capital hull generation could not create its master RNG")
    local frameRng = childRng(master)
    local deckRng = childRng(master)

    local hull = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local trim = MeshBuilder.new()
    glow:trackParts()
    local engines = ShipModels.emitArchetype(archetype, hull, glow, dimensions, frameRng, trim)
    local sockets = addStructuralSockets(hull, dimensions, mountDecks)

    if mountDecks.jitter then
        -- Sample once per bilateral pair so mirrored socket capabilities remain equal.
        ---@type table<string, number>
        local jitterByPair = {}
        for _, socket in ipairs(sockets) do
            local pairId = socket.pairId or socket.socketId
            local jitter = jitterByPair[pairId]
            if jitter == nil then
                jitter = deckRng:getUniformRange(-mountDecks.jitter, mountDecks.jitter)
                jitterByPair[pairId] = jitter
            end
            socket.forwardClearance = math.max(0.05, socket.forwardClearance + jitter)
        end
    end

    -- Recipe-specified custom engine placements override archetype defaults
    if type(recipe.engines) == "table" and #recipe.engines > 0 then
        engines = {}
        for _, e in ipairs(recipe.engines) do
            engines[#engines + 1] = {
                x = (e.x or 0) * dimensions.beam,
                y = (e.y or 0) * dimensions.height,
                z = (e.z or -0.5) * dimensions.length,
                radius = (e.radius or 0.08) * dimensions.beam,
            }
        end
    end

    local lamps = ShipModels.lampsOf(glow, engines, archetype, recipe.faction)
    local hullMesh = hull:getMesh()
    local hullMat, glowMat, _, trimMat = ShipModels.materialsFor(archetype, recipe.faction, recipe.material,
        deckRng:getUniform(), dimensions)
    local meshes = MeshBuilder.assemble({
        { mesh = hullMesh, material = hullMat },
        { mesh = trim,     material = trimMat },
        { mesh = glow,     material = glowMat },
    })

    return {
        mesh = hullMesh,
        meshes = meshes,
        generator = {
            id = GENERATOR_ID,
            version = GENERATOR_VERSION,
            seed = seed,
            archetype = archetype,
            dimensions = copyTable(dimensions),
            socketCount = #sockets,
        },
        sockets = sockets,
        engines = engines,
        lamps = lamps,
    }
end

return CapitalHullGenerator
