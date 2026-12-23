--- Placeholder 3D models for wrecks, derelicts, abandoned station ruins,
--- cargo canisters, encrypted salvage caches, and jump gates.
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")

local PropModels = {}

---@type table<string, MeshWithMaterial[]>
local canisterCache = {}
local salvageCacheModel = nil

-------------------------------------------------------------------------------
-- 1. SHIP WRECKS (real hulls broken up: HullWreck)
-------------------------------------------------------------------------------
---@class (exact) WreckedHulls
---@field length number how long its wrecks are
---@field hulls string[] the ship archetypes they were

---@type table<string, WreckedHulls>
local WRECKED_HULLS = {
    ship_wreck = { length = 7, hulls = { "fighter", "medium", "miner", "worker", "drone", "phoenix", "wraith", "scarab" } },
    derelict = { length = 9, hulls = { "trader", "large", "blockadeRunner", "sphinx", "compact", "minotaur" } },
    capital_ruin = { length = 14, hulls = { "titan", "capital", "behemoth", "bakunawa", "jormungandr", "basilisk" } },
}

-- How many ways a site's hulls break up
local BREAKS = 2
---@type table<string, MeshWithMaterial[]>
local hullWrecks = {}

---@param kind WreckedHulls
---@param seed GameSeed
---@return MeshWithMaterial[]
local function buildHullWreck(kind, seed)
    local rng = RNG.Create(seed)
    local archetype = kind.hulls[rng:getInt(1, #kind.hulls)]
    local way = rng:getInt(1, BREAKS)
    local key = string.format("%s|%d|%d", archetype, kind.length, way)
    local wreck = hullWrecks[key]
    if not wreck then
        local hull = require("Shared.Gen.Models.ShipModels").build(way, archetype)
        wreck = require("Shared.Gen.Models.HullWreck").build(hull.meshes, way * 7919,
            kind.length / hull.dimensions.length)
        hullWrecks[key] = wreck
    end
    return wreck
end

-------------------------------------------------------------------------------
-- 2. ABANDONED STATION RUIN (shattered partial habitat ring + tilted tower)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
local function buildAbandonedStationRuin(hull, glow, trim)
    -- Tilted central docking spire with torn top section
    hull:addPrism({ 0, -0.4, 0 }, 8.6, {
        radiusA = 1.65, radiusB = 1.80, sides = 8, axis = "y", ao = 0.64, roll = 0.12,
    })
    hull:addPrism({ 0.4, 4.6, 0.2 }, 2.6, {
        radiusA = 1.4, radiusB = 0.8, sides = 8, axis = "y", ao = 0.56, roll = 0.28,
    })
    -- Bent communications mast
    trim:addStrut({ 0.6, 5.6, 0.2 }, { 2.4, 8.6, -0.8 }, 0.18, { sides = 4, ao = 0.52 })

    -- Two severed broken habitat ring arcs (missing 40% of the ring!)
    hull:addTorus({ 0, 0.1, 0 }, 6.8, 0.78, {
        minorRy = 0.62, ringSegs = 14, tubeSegs = 6, axis = "y",
        arcStart = 0.20, arcEnd = 2.45, ao = 0.66,
    })
    hull:addTorus({ 0.2, -0.5, -0.2 }, 6.9, 0.74, {
        minorRy = 0.58, ringSegs = 10, tubeSegs = 6, axis = "y",
        arcStart = 3.55, arcEnd = 5.10, ao = 0.58,
    })

    -- Intact & snapped structural spokes sticking into empty space
    local spokeAngles = { 0.85, 2.05, 4.25, 5.55 }
    for idx, ang in ipairs(spokeAngles) do
        local ca, sa = math.cos(ang), math.sin(ang)
        local reach = (idx == 4) and 4.4 or 6.4 -- 4th spoke snapped short!
        trim:addStrut({ ca * 1.6, 0, sa * 1.6 }, { ca * reach, (idx == 3 and -0.4 or 0.1), sa * reach },
            0.34, { sides = 4, ao = 0.54 })
    end

    -- Exposed broken girder spikes protruding from severed ring ends
    for _, ang in ipairs({ 0.20, 2.45, 3.55, 5.10 }) do
        local ca, sa = math.cos(ang), math.sin(ang)
        local tx, tz = -sa, ca
        trim:addStrut(
            { ca * 6.8, 0, sa * 6.8 },
            { ca * 6.8 + tx * 0.9, 0.2, sa * 6.8 + tz * 0.9 },
            0.14, { sides = 4, ao = 0.38 })
    end

    -- Drifting detached station hull chunk near the gap
    hull:addBeveledBox({ 4.8, 1.4, -4.4 }, { 1.3, 0.65, 1.0 }, 0.18, {
        ao = 0.54, yaw = 0.65, pitch = 0.28, roll = -0.35,
    })

    -- Faint cold teal emergency power-down beacons
    glow:addBox({ math.cos(1.3) * 7.62, 0.1, math.sin(1.3) * 7.62 }, { 0.16, 0.36, 0.55 }, { yaw = -1.3 })
    glow:addPrism({ 0, 2.6, 0 }, 0.30, { radiusA = 1.90, radiusB = 1.90, sides = 8, axis = "y" })
end

--- Build a wreck / derelict / abandoned station / capital ruin model for `SalvageSites`.
---@param wreckStyle SalvageWreckStyle
---@param seed GameSeed
---@return MeshWithMaterial[]
function PropModels.buildWreck(wreckStyle, seed)
    local kind = WRECKED_HULLS[wreckStyle]
    if kind then return buildHullWreck(kind, seed) end

    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()
    buildAbandonedStationRuin(hull, glow, trim)
    return MeshBuilder.assemble({
        { mesh = hull, material = MeshBuilder.metalMaterial({ 0.26, 0.42, 0.46, 0.55 }, { 0.48, 2.6, 0.5, 0.2 }, "01") },
        { mesh = trim, material = MeshBuilder.trimMaterial("03", { 0.22, 0.18, 0.16, 0.42 }) },
        { mesh = glow, material = MeshBuilder.emissiveMaterial(0.22, 0.86, 0.82) },
    })
end

-------------------------------------------------------------------------------
-- 3. LOOT CARGO CANISTER (chamfered octagonal space cargo pod + beacon ribs)
-------------------------------------------------------------------------------
--- Return a cached chamfered cargo canister model (replaces `Mesh.Box(2)` in
--- `LootSystem.lua`).
---@param color number[]|nil { r, g, b }
---@return MeshWithMaterial[]
function PropModels.getLootCanisterModel(color)
    local r = color and color[1] or 1.00
    local g = color and color[2] or 0.78
    local b = color and color[3] or 0.22
    local key = string.format("%.2f_%.2f_%.2f", r, g, b)
    if canisterCache[key] then return canisterCache[key] end

    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()

    -- Main chamfered octagonal cargo barrel along X (matching 1.0 x 0.6 x 0.6 proportions)
    hull:addPrism({ 0, 0, 0 }, 1.65, {
        radiusA = 0.54, radiusB = 0.54, sides = 8, axis = "x", ao = 0.88,
    })
    -- Heavy reinforced end-cap bumper rings on dark trim
    for _, ox in ipairs({ -0.78, 0.78 }) do
        trim:addPrism({ ox, 0, 0 }, 0.24, {
            radiusA = 0.64, radiusB = 0.64, sides = 8, axis = "x", ao = 0.76,
        })
    end
    -- 4 longitudinal protective roll-cage bumper rails + latch lugs
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2 + math.pi * 0.25
        local cy, cz = math.cos(ang) * 0.60, math.sin(ang) * 0.60
        trim:addStrut({ -0.86, cy, cz }, { 0.86, cy, cz }, 0.06, { sides = 4, ao = 0.70 })
    end
    -- Central locking collar & glowing transponder recovery bands
    trim:addPrism({ 0, 0, 0 }, 0.22, {
        radiusA = 0.60, radiusB = 0.60, sides = 8, axis = "x", ao = 0.72,
    })
    glow:addPrism({ -0.42, 0, 0 }, 0.12, { radiusA = 0.58, radiusB = 0.58, sides = 8, axis = "x" })
    glow:addPrism({  0.42, 0, 0 }, 0.12, { radiusA = 0.58, radiusB = 0.58, sides = 8, axis = "x" })

    local model = MeshBuilder.assemble({
        { mesh = hull, material = MeshBuilder.metalMaterial({ r * 0.85, g * 0.85, b * 0.85, 0.55 }, { 0.22, 1.5, 0.4, 0.0 }, "02_tan") },
        { mesh = trim, material = MeshBuilder.trimMaterial("03") },
        { mesh = glow, material = MeshBuilder.emissiveMaterial(r, g, b) },
    })
    canisterCache[key] = model
    return model
end

-------------------------------------------------------------------------------
-- 4. ENCRYPTED SALVAGE CACHE (armored octagonal vault + cyan lock bars)
-------------------------------------------------------------------------------
--- Return a cached encrypted salvage vault model (replaces `Mesh.Box(2)` in
--- `SalvageSites.lua`).
---@return MeshWithMaterial[]
function PropModels.getSalvageCacheModel()
    if salvageCacheModel then return salvageCacheModel end

    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()

    -- Heavy armored beveled vault body
    hull:addBeveledBox({ 0, 0, 0 }, { 1.05, 0.72, 0.72 }, 0.18, { ao = 0.90 })
    -- Twin heavy circumferential security clamp bands & end-cap bumper corners
    for _, ox in ipairs({ -0.52, 0.52 }) do
        trim:addBox({ ox, 0, 0 }, { 0.14, 0.78, 0.78 }, { ao = 0.72 })
    end
    trim:addBox({ 1.04, 0, 0 }, { 0.08, 0.48, 0.48 }, { ao = 0.68, mirror = true })
    -- Recessed data-core transponder antenna nub on top
    trim:addPrism({ 0, 0.84, 0 }, 0.24, { radiusA = 0.18, radiusB = 0.12, sides = 6, axis = "y", ao = 0.80 })
    -- Glowing cyan-teal encrypted lock status bars on all 4 sides + beacon tip
    glow:addBox({ 0,  0.74, 0 }, { 0.34, 0.05, 0.34 })
    glow:addBox({ 0, -0.74, 0 }, { 0.34, 0.05, 0.34 })
    glow:addBox({ 0, 0,  0.74 }, { 0.34, 0.16, 0.05 })
    glow:addBox({ 0, 0, -0.74 }, { 0.34, 0.16, 0.05 })
    glow:addPrism({ 0, 1.02, 0 }, 0.12, { radiusA = 0.10, radiusB = 0.10, sides = 6, axis = "y" })

    salvageCacheModel = MeshBuilder.assemble({
        { mesh = hull, material = MeshBuilder.metalMaterial({ 0.18, 0.78, 0.76, 0.58 }, { 0.20, 1.6, 0.4, 0.0 }, "02_gray") },
        { mesh = trim, material = MeshBuilder.trimMaterial("03") },
        { mesh = glow, material = MeshBuilder.emissiveMaterial(0.22, 0.96, 0.90) },
    })
    return salvageCacheModel
end

-------------------------------------------------------------------------------
-- 5. ARCHITECTURAL JUMP GATE (unit radius in XY plane, flight corridor along Z)
-------------------------------------------------------------------------------
--- Build an upgraded architectural jump gate model at unit ring radius (1.0 in
--- the XY plane, open flight corridor along Z). Returns `meshes, frameMesh`.
---@param seed GameSeed|nil Optional seed for structural and palette variation
---@return MeshWithMaterial[] meshes, Mesh frame
function PropModels.buildJumpGateModel(seed)
    local rng = seed ~= nil and RNG.Create(seed) or nil
    local frame = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local beacon = MeshBuilder.newBeacon()

    local majorCounts = { 3, 4, 6 }
    local majorCount = rng and majorCounts[rng:getInt(1, #majorCounts)] or 4
    local totalPylons = majorCount * 2
    local dualStabilizer = rng ~= nil and rng:getUniform() > 0.5
    local twinProngs = rng ~= nil and rng:getUniform() > 0.5
    local pylonDepth = rng and rng:getUniformRange(0.18, 0.27) or 0.22
    local finSpan = rng and rng:getUniformRange(0.14, 0.24) or 0.18
    local ringMinorRx = rng and rng:getUniformRange(0.075, 0.098) or 0.085
    local ringMinorRy = rng and rng:getUniformRange(0.100, 0.132) or 0.115
    local outerR = rng and rng:getUniformRange(1.13, 1.20) or 1.15
    local phaseOffset = rng and rng:getUniformRange(0, math.pi / majorCount) or 0

    -- Main heavy smooth structural ring (R = 1.02, clear central flight corridor)
    frame:addTorus({ 0, 0, 0 }, 1.02, ringMinorRx, {
        minorRy = ringMinorRy, ringSegs = 32, tubeSegs = 8, axis = "z", ao = 0.90,
    })
    -- Secondary outer stabilizer ring(s) braced around the main ring (dark gunmetal trim)
    if dualStabilizer then
        for _, oz in ipairs({ -0.085, 0.085 }) do
            trim:addTorus({ 0, 0, oz }, outerR, 0.032, {
                minorRy = 0.040, ringSegs = 32, tubeSegs = 6, axis = "z", ao = 0.74,
            })
        end
    else
        trim:addTorus({ 0, 0, 0 }, outerR, 0.038, {
            minorRy = 0.050, ringSegs = 32, tubeSegs = 6, axis = "z", ao = 0.74,
        })
    end

    -- Radial structural pylons & outer projector arms
    for k = 0, totalPylons - 1 do
        local ang = phaseOffset + k * (2 * math.pi / totalPylons)
        local ca, sa = math.cos(ang), math.sin(ang)
        local isMajor = (k % 2 == 0)

        -- Cross-brace connecting inner & outer ring
        trim:addStrut(
            { ca * 1.02, sa * 1.02, 0 },
            { ca * (outerR + 0.04), sa * (outerR + 0.04), 0 },
            isMajor and 0.055 or 0.036, { sides = 6, ao = 0.76 })

        if isMajor then
            -- Massive armored cardinal projector pylon framing the gate
            frame:addBox({ ca * 1.10, sa * 1.10, 0 }, { 0.14, 0.10, pylonDepth }, {
                ao = 0.92, roll = ang,
            })
            -- Swept outer field-stabilizer wing fin + reinforcement rib collar
            trim:addBox({ ca * (1.16 + finSpan * 0.9), sa * (1.16 + finSpan * 0.9), 0 }, { finSpan, 0.05, pylonDepth * 0.65 }, {
                ao = 0.80, roll = ang,
            })
            trim:addBox({ ca * 1.10, sa * 1.10, 0 }, { 0.16, 0.12, 0.045 }, {
                ao = 0.70, roll = ang,
            })
            -- Inward-pointing energy emitter prong(s) projecting toward the aperture
            if twinProngs then
                for _, pz in ipairs({ -0.065, 0.065 }) do
                    trim:addBox({ ca * 0.91, sa * 0.91, pz }, { 0.07, 0.032, 0.038 }, {
                        ao = 0.78, roll = ang,
                    })
                    glow:addBox({ ca * 0.85, sa * 0.85, pz }, { 0.035, 0.022, 0.028 }, { roll = ang })
                end
            else
                trim:addBox({ ca * 0.90, sa * 0.90, 0 }, { 0.08, 0.04, 0.08 }, {
                    ao = 0.78, roll = ang,
                })
                glow:addBox({ ca * 0.84, sa * 0.84, 0 }, { 0.04, 0.025, 0.05 }, { roll = ang })
            end
            -- Fore & aft strobing approach navigation beacons on each major pylon
            beacon:addBox({ ca * 1.10, sa * 1.10,  pylonDepth + 0.015 }, { 0.05, 0.06, 0.02 }, { roll = ang })
            beacon:addBox({ ca * 1.10, sa * 1.10, -(pylonDepth + 0.015) }, { 0.05, 0.06, 0.02 }, { roll = ang })
        else
            -- Diagonal armor clamp block with glowing trim strip
            frame:addBox({ ca * 1.04, sa * 1.04, 0 }, { 0.09, 0.08, pylonDepth * 0.72 }, {
                ao = 0.88, roll = ang,
            })
            glow:addBox({ ca * 0.96, sa * 0.96, 0 }, { 0.02, 0.05, pylonDepth * 0.55 }, { roll = ang })
        end
    end

    -- Dual glowing inner jump field rings lining the flight aperture
    glow:addTorus({ 0, 0,  0.055 }, 0.92, 0.018, { ringSegs = 32, tubeSegs = 6, axis = "z" })
    glow:addTorus({ 0, 0, -0.055 }, 0.92, 0.018, { ringSegs = 32, tubeSegs = 6, axis = "z" })

    local hullTexSets = { "02_gray", "01", "02_tan" }
    local hullTex = rng and hullTexSets[rng:getInt(1, #hullTexSets)] or "02_gray"
    local palettes = {
        { paint = { 0.30, 0.72, 0.98, 0.50 }, glow = { 0.32, 0.88, 1.00 }, beacon = { 1.00, 0.76, 0.25 } },
        { paint = { 0.26, 0.82, 0.74, 0.52 }, glow = { 0.28, 0.96, 0.86 }, beacon = { 1.00, 0.84, 0.32 } },
        { paint = { 0.42, 0.62, 0.94, 0.52 }, glow = { 0.48, 0.76, 1.00 }, beacon = { 1.00, 0.64, 0.22 } },
    }
    local pal = rng and palettes[rng:getInt(1, #palettes)] or palettes[1]

    local frameMesh = frame:getMesh()
    local meshes = MeshBuilder.assemble({
        { mesh = frameMesh, material = MeshBuilder.metalMaterial(pal.paint, { 0.18, 1.8, 0.4, 0.0 }, hullTex) },
        { mesh = trim,      material = MeshBuilder.trimMaterial("03") },
        { mesh = glow,      material = MeshBuilder.emissiveMaterial(pal.glow[1], pal.glow[2], pal.glow[3]) },
        { mesh = beacon,    material = MeshBuilder.beaconMaterial(pal.beacon[1], pal.beacon[2], pal.beacon[3]) },
    })
    return meshes, frameMesh
end

function PropModels.clearCache()
    hullWrecks = {}
    canisterCache = {}
    salvageCacheModel = nil
end

return PropModels
