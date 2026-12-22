--- Placeholder 3D models for wrecks, derelicts, abandoned station ruins,
--- cargo canisters, encrypted salvage caches, and jump gates.
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")

local PropModels = {}

---@type table<string, MeshWithMaterial[]>
local canisterCache = {}
local salvageCacheModel = nil

-------------------------------------------------------------------------------
-- 1. SHIP WRECK (torn-in-half fuselage, exposed ribs, snapped wing, scorch AO)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param rng RNG|nil
local function buildShipWreck(hull, glow, trim, rng)
    -- Sheared forward nose hull chunk (tilted slightly off-axis)
    hull:addChinedLoft({
        { z = -2.6, x = 0.18, y = 0.18, ao = 0.70 },
        { z = -1.6, x = 0.66, y = 0.42, ao = 0.62 },
        { z = -0.6, x = 0.84, y = 0.50, ao = 0.44 },
        { z = -0.2, x = 0.76, y = 0.40, ao = 0.30 }, -- charred blast edge
    }, { closeAft = true })
    -- Scorched torn bulkhead frame at breach lip
    trim:addHullRibs({ 0, 0, -0.32 }, { 0.76, 0.42, 0.14 }, 2, { ao = 0.40 })

    -- Exposed twisted skeletal girder ribs bridging the torn gap
    local ribOffsets = {
        { -0.58,  0.34,  1.45,  0.18, -0.14 },
        {  0.54,  0.32,  1.25, -0.22,  0.12 },
        { -0.42, -0.32,  1.65,  0.16,  0.22 },
        {  0.48, -0.28,  1.15, -0.18, -0.18 },
        {  0.00,  0.04,  1.85,  0.10, -0.08 },
    }
    for _, r in ipairs(ribOffsets) do
        local j = rng and rng:getUniformRange(-0.14, 0.14) or 0
        trim:addStrut(
            { r[1], r[2], -0.25 },
            { r[1] + r[4] + j, r[2] + r[5], r[3] + j },
            0.07, { sides = 4, ao = 0.42 })
    end

    -- Detached / heavily canted aft engine half separated across the blast gap
    hull:addBeveledBox({ 0.46, -0.32, 1.85 }, { 0.60, 0.40, 0.58 }, 0.10, {
        ao = 0.50, yaw = 0.38, pitch = -0.26, roll = 0.42,
    })
    trim:addEngineBell({ 0.62, -0.44, 2.46 }, 0.25, 0.30, 0.28, { sides = 8, ao = 0.44 })

    -- One surviving bent wing on port side; jagged snapped wing stub + floating detached wingtip
    hull:addWing({
        rootX = 0.70, rootY = -0.04, rootZ = -0.85,
        span = 1.35, rootChord = 1.05, tipChord = 0.34,
        rootThick = 0.16, tipThick = 0.05,
        sweepZ = 0.45, dihedralY = -0.32,
        side = -1, ao = 0.62,
    })
    hull:addWing({
        rootX = 0.70, rootY = 0.04, rootZ = -0.90,
        span = 0.42, rootChord = 0.88, tipChord = 0.52,
        rootThick = 0.16, tipThick = 0.10,
        sweepZ = 0.16, dihedralY = 0.22,
        side = 1, ao = 0.46,
    })

    -- Drifting blasted armor hull shards floating around the breach
    trim:addBox({ -1.15, 0.68, 0.95 }, { 0.56, 0.07, 0.42 }, {
        ao = 0.58, yaw = 0.65, pitch = 0.38, roll = -0.48,
    })
    trim:addBox({ 1.25, 0.42, -0.15 }, { 0.48, 0.06, 0.38 }, {
        ao = 0.54, yaw = -0.52, pitch = -0.30, roll = 0.55,
    })

    -- Dim flickering distress beacon & cracked cockpit strip
    glow:addBox({ 0, 0.46, -1.35 }, { 0.24, 0.06, 0.18 })
    glow:addBox({ 0.46, 0.12, 1.85 }, { 0.10, 0.10, 0.10 })
end

-------------------------------------------------------------------------------
-- 2. DERELICT VESSEL (split cruiser hulk, exposed bulkheads, tilted bridge)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param _rng RNG|nil
local function buildDerelictHulk(hull, glow, trim, _rng)
    -- Forward split cruiser bow section
    hull:addChinedLoft({
        { z = -3.6, x = 0.42, y = 0.34, ao = 0.72 },
        { z = -2.4, x = 0.98, y = 0.66, ao = 0.64 },
        { z = -1.2, x = 1.15, y = 0.76, ao = 0.52 },
        { z = -0.7, x = 1.06, y = 0.66, ao = 0.34 },
    }, { closeAft = true })

    -- Wide exposed skeletal midship breach with transverse bulkhead ribs
    for _, bz in ipairs({ -0.35, 0.25, 0.85 }) do
        trim:addBox({ 0,  0.58, bz }, { 0.96, 0.09, 0.09 }, { ao = 0.46 })
        trim:addBox({ 0, -0.56, bz }, { 0.92, 0.09, 0.09 }, { ao = 0.42 })
        trim:addStrut({ -0.92, -0.54, bz }, { -0.92, 0.56, bz }, 0.08, { sides = 4, ao = 0.46, mirror = true })
    end
    -- Longitudinal torn spine girders bridging fore & aft halves
    trim:addStrut({ -0.36, -0.48, -0.75 }, { -0.10, -0.32, 1.65 }, 0.11, { sides = 4, ao = 0.46 })
    trim:addStrut({  0.42, -0.44, -0.75 }, {  0.72, -0.58, 1.65 }, 0.11, { sides = 4, ao = 0.44 })
    trim:addStrut({  0.00,  0.46, -0.75 }, {  0.22,  0.28, 1.45 }, 0.10, { sides = 4, ao = 0.42 })

    -- Aft half cracked & dramatically canted off-axis with tilted bridge citadel
    hull:addBeveledBox({ 0.52, -0.26, 2.35 }, { 1.04, 0.68, 1.15 }, 0.16, {
        ao = 0.58, yaw = -0.26, roll = 0.34,
    })
    hull:addBeveledBox({ 0.36, 0.66, 2.15 }, { 0.44, 0.30, 0.46 }, 0.10, {
        ao = 0.64, yaw = -0.26, roll = 0.36,
    })
    -- Hanging torn stern engine pod
    trim:addBeveledBox({ -1.25, -0.56, 2.55 }, { 0.30, 0.34, 0.64 }, 0.08, {
        ao = 0.48, yaw = 0.42, pitch = 0.28, roll = -0.55,
    })
    trim:addEngineBell({ 0.92, -0.26, 3.50 }, 0.28, 0.34, 0.28, { sides = 8, ao = 0.44 })
    trim:addEngineBell({ 0.14, -0.30, 3.48 }, 0.32, 0.38, 0.30, { sides = 8, ao = 0.44 })

    -- Floating blasted armor hull shards flanking the breach
    trim:addBox({ 1.75, 0.72, 0.35 }, { 0.68, 0.09, 0.54 }, {
        ao = 0.56, yaw = -0.45, pitch = 0.28, roll = 0.55,
    })
    trim:addBox({ -1.65, 0.48, -0.25 }, { 0.58, 0.08, 0.46 }, {
        ao = 0.52, yaw = 0.58, pitch = -0.32, roll = -0.42,
    })

    -- Dim red-amber emergency power strips
    glow:addBox({ 0.36, 0.70, 1.68 }, { 0.26, 0.07, 0.05 })
    glow:addBox({ -0.95, 0.12, -1.85 }, { 0.06, 0.06, 0.38 })
end

-------------------------------------------------------------------------------
-- 3. ABANDONED STATION RUIN (shattered partial habitat ring + tilted tower)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param _rng RNG|nil
local function buildAbandonedStationRuin(hull, glow, trim, _rng)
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

-------------------------------------------------------------------------------
-- 4. CAPITAL SHIP RUIN (split dreadnought hull, exposed keel, canted citadel)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param rng RNG|nil
local function buildCapitalRuin(hull, glow, trim, rng)
    -- Massive twin-prow armored forward bow section (sheared cleanly aft)
    hull:addChinedLoft({
        { z = -6.4, x = 0.85, y = 0.58, ao = 0.74 },
        { z = -4.6, x = 1.95, y = 1.15, ao = 0.68 },
        { z = -2.4, x = 2.35, y = 1.42, ao = 0.56 },
        { z = -1.1, x = 2.15, y = 1.24, ao = 0.34 }, -- scorched breach edge
    }, { closeAft = true })

    -- Heavy armored dorsal & ventral cheek sponsons flanking the bow
    hull:addBeveledBox({ -1.95, 0.25, -3.2 }, { 0.62, 0.48, 1.85 }, 0.16, { ao = 0.62 })
    hull:addBeveledBox({  1.95, -0.18, -2.9 }, { 0.58, 0.44, 1.55 }, 0.16, { ao = 0.58, roll = 0.14 })

    -- Wide torn midship reactor & hangar chasm with exposed transverse ribs
    for _, bz in ipairs({ -0.55, 0.35, 1.25, 2.15 }) do
        trim:addBox({ 0,  1.12, bz }, { 1.92, 0.16, 0.18 }, { ao = 0.44 })
        trim:addBox({ 0, -1.08, bz }, { 1.86, 0.16, 0.18 }, { ao = 0.40 })
        trim:addStrut({ -1.86, -1.04, bz }, { -1.86, 1.08, bz }, 0.15, { sides = 4, ao = 0.44, mirror = true })
    end

    -- Massive longitudinal keel & dorsal spine trusses bridging the blast gap
    local spineOffsets = {
        { -0.95, -0.92,  0.12, -0.14 },
        {  0.95, -0.88, -0.18,  0.10 },
        {  0.00,  0.96,  0.22, -0.18 },
        { -0.55,  0.42, -0.15,  0.16 },
    }
    for _, s in ipairs(spineOffsets) do
        local j = rng and rng:getUniformRange(-0.18, 0.18) or 0
        trim:addStrut(
            { s[1], s[2], -1.15 },
            { s[1] + s[3] + j, s[2] + s[4], 3.05 + j },
            0.18, { sides = 4, ao = 0.44 })
    end

    -- Severed stern engineering block canted off-axis
    hull:addBeveledBox({ 0.72, -0.34, 4.35 }, { 2.05, 1.28, 1.95 }, 0.24, {
        ao = 0.58, yaw = -0.22, pitch = 0.10, roll = 0.28,
    })

    -- Towering canted armored command citadel & snapped sensor mast
    hull:addBeveledBox({ 0.48, 1.56, 3.85 }, { 0.88, 0.72, 1.05 }, 0.16, {
        ao = 0.66, yaw = -0.22, roll = 0.30,
    })
    trim:addStrut({ 0.65, 2.24, 3.85 }, { 1.85, 3.95, 3.35 }, 0.14, { sides = 4, ao = 0.50 })

    -- Quadrupled capital engine bells on the ruptured stern
    trim:addEngineBell({  1.52, -0.12, 6.32 }, 0.46, 0.58, 0.48, { sides = 8, ao = 0.44 })
    trim:addEngineBell({  0.26, -0.22, 6.28 }, 0.52, 0.64, 0.52, { sides = 8, ao = 0.44 })
    trim:addEngineBell({ -0.62, -0.44, 6.18 }, 0.42, 0.54, 0.46, { sides = 8, ao = 0.42 })
    trim:addEngineBell({  1.10, -0.96, 6.12 }, 0.38, 0.48, 0.42, { sides = 8, ao = 0.42 })

    -- Drifting sheared armor hull plates & detached turret sponson
    hull:addBeveledBox({ -3.15, 0.95, 1.15 }, { 1.15, 0.16, 0.88 }, 0.06, {
        ao = 0.56, yaw = 0.52, pitch = 0.28, roll = -0.42,
    })
    trim:addBox({ 3.25, -0.65, -0.45 }, { 1.05, 0.14, 0.82 }, {
        ao = 0.52, yaw = -0.48, pitch = -0.24, roll = 0.50,
    })
    trim:addBox({ -2.45, -1.15, 3.65 }, { 0.85, 0.42, 0.72 }, {
        ao = 0.48, yaw = 0.35, pitch = 0.40, roll = -0.32,
    })

    -- Dim crimson-ember reactor core breach & cracked citadel viewports
    glow:addBox({ 0.48, 1.72, 2.78 }, { 0.52, 0.12, 0.08 })
    glow:addBox({ 0.00, 0.05, 0.85 }, { 0.42, 0.36, 0.65 })
    glow:addBox({ -1.95, 0.32, -4.15 }, { 0.12, 0.10, 0.55 })
end

---@class (exact) WreckStyleSpec
---@field build fun(hull: MeshBuilder, glow: MeshBuilder, trim: MeshBuilder, rng: RNG|nil)
---@field paint number[]
---@field glowRGB number[]
---@field hullTex string
---@field trimTex string

---@type WreckStyleSpec
local SHIP_WRECK_STYLE = {
    build = buildShipWreck,
    paint = { 0.48, 0.34, 0.22, 0.52 },
    glowRGB = { 0.98, 0.62, 0.22 },
    hullTex = "03",
    trimTex = "01",
}

---@type table<string, WreckStyleSpec>
local WRECK_STYLES = {
    ship_wreck = SHIP_WRECK_STYLE,
    wreck = SHIP_WRECK_STYLE,
    derelict = {
        build = buildDerelictHulk,
        paint = { 0.42, 0.32, 0.26, 0.55 },
        glowRGB = { 0.95, 0.38, 0.18 },
        hullTex = "03",
        trimTex = "01",
    },
    abandoned_station = {
        build = buildAbandonedStationRuin,
        paint = { 0.26, 0.42, 0.46, 0.55 },
        glowRGB = { 0.22, 0.86, 0.82 },
        hullTex = "01",
        trimTex = "03",
    },
    capital_ruin = {
        build = buildCapitalRuin,
        paint = { 0.30, 0.28, 0.34, 0.62 },
        glowRGB = { 0.96, 0.32, 0.24 },
        hullTex = "02",
        trimTex = "03",
    },
}

--- Build a wreck / derelict / abandoned station / capital ruin model for `SalvageSites`.
---@param wreckStyle string "ship_wreck" | "derelict" | "abandoned_station" | "capital_ruin"
---@param seed GameSeed
---@return MeshWithMaterial[]
function PropModels.buildWreck(wreckStyle, seed)
    local rng = RNG.Create(seed or 1)
    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()

    local spec = WRECK_STYLES[wreckStyle] or SHIP_WRECK_STYLE
    spec.build(hull, glow, trim, rng)

    return MeshBuilder.assemble({
        { mesh = hull, material = MeshBuilder.metalMaterial(spec.paint, { 0.48, 2.6, 0.5, 0.2 }, spec.hullTex) },
        { mesh = trim, material = MeshBuilder.trimMaterial(spec.trimTex, { 0.22, 0.18, 0.16, 0.42 }) },
        { mesh = glow, material = MeshBuilder.emissiveMaterial(spec.glowRGB[1], spec.glowRGB[2], spec.glowRGB[3]) },
    })
end

-------------------------------------------------------------------------------
-- 4. LOOT CARGO CANISTER (chamfered octagonal space cargo pod + beacon ribs)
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
-- 5. ENCRYPTED SALVAGE CACHE (armored octagonal vault + cyan lock bars)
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
-- 6. ARCHITECTURAL JUMP GATE (unit radius in XY plane, flight corridor along Z)
-------------------------------------------------------------------------------
--- Build an upgraded architectural jump gate model at unit ring radius (1.0 in
--- the XY plane, open flight corridor along Z). Returns `meshes, frameMesh`.
---@return MeshWithMaterial[] meshes, Mesh frame
function PropModels.buildJumpGateModel()
    local frame = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local beacon = MeshBuilder.new()

    -- Main heavy faceted structural ring (R = 1.02, octagonal cross-section)
    frame:addTorus({ 0, 0, 0 }, 1.02, 0.085, {
        minorRy = 0.115, ringSegs = 32, tubeSegs = 8, axis = "z", ao = 0.90,
    })
    -- Secondary outer stabilizer ring braced behind the main ring (dark gunmetal trim)
    trim:addTorus({ 0, 0, 0 }, 1.15, 0.038, {
        minorRy = 0.050, ringSegs = 32, tubeSegs = 6, axis = "z", ao = 0.74,
    })

    -- 8 radial structural pylons & 4 massive outer projector arms
    for k = 0, 7 do
        local ang = k * (math.pi / 4)
        local ca, sa = math.cos(ang), math.sin(ang)
        local isMajor = (k % 2 == 0)

        -- Cross-brace connecting inner & outer ring
        trim:addStrut(
            { ca * 1.02, sa * 1.02, 0 },
            { ca * 1.20, sa * 1.20, 0 },
            isMajor and 0.055 or 0.036, { sides = 6, ao = 0.76 })

        if isMajor then
            -- Massive armored cardinal projector pylon framing the gate
            frame:addBox({ ca * 1.10, sa * 1.10, 0 }, { 0.14, 0.10, 0.22 }, {
                ao = 0.92, roll = ang,
            })
            -- Swept outer field-stabilizer wing fin + reinforcement rib collar
            trim:addBox({ ca * 1.32, sa * 1.32, 0 }, { 0.18, 0.05, 0.14 }, {
                ao = 0.80, roll = ang,
            })
            trim:addBox({ ca * 1.10, sa * 1.10, 0 }, { 0.16, 0.12, 0.045 }, {
                ao = 0.70, roll = ang,
            })
            -- Inward-pointing energy emitter prongs projecting into the aperture
            trim:addBox({ ca * 0.90, sa * 0.90, 0 }, { 0.08, 0.04, 0.08 }, {
                ao = 0.78, roll = ang,
            })
            glow:addBox({ ca * 0.84, sa * 0.84, 0 }, { 0.04, 0.025, 0.05 }, { roll = ang })
            -- Fore & aft amber approach chevron lights on each cardinal pylon
            beacon:addBox({ ca * 1.10, sa * 1.10,  0.23 }, { 0.05, 0.06, 0.02 }, { roll = ang })
            beacon:addBox({ ca * 1.10, sa * 1.10, -0.23 }, { 0.05, 0.06, 0.02 }, { roll = ang })
        else
            -- Diagonal armor clamp block with glowing cyan trim strip
            frame:addBox({ ca * 1.04, sa * 1.04, 0 }, { 0.09, 0.08, 0.16 }, {
                ao = 0.88, roll = ang,
            })
            glow:addBox({ ca * 0.96, sa * 0.96, 0 }, { 0.02, 0.05, 0.12 }, { roll = ang })
        end
    end

    -- Dual glowing inner cyan-blue jump field rings lining the flight aperture
    glow:addTorus({ 0, 0,  0.055 }, 0.92, 0.018, { ringSegs = 32, tubeSegs = 6, axis = "z" })
    glow:addTorus({ 0, 0, -0.055 }, 0.92, 0.018, { ringSegs = 32, tubeSegs = 6, axis = "z" })

    local frameMesh = frame:getMesh()
    local meshes = MeshBuilder.assemble({
        { mesh = frameMesh, material = MeshBuilder.metalMaterial({ 0.30, 0.72, 0.98, 0.50 }, { 0.18, 1.8, 0.4, 0.0 }, "02_gray") },
        { mesh = trim,      material = MeshBuilder.trimMaterial("03") },
        { mesh = glow,      material = MeshBuilder.emissiveMaterial(0.32, 0.88, 1.00) },
        { mesh = beacon,    material = MeshBuilder.emissiveMaterial(1.00, 0.76, 0.25) },
    })
    return meshes, frameMesh
end

function PropModels.clearCache()
    canisterCache = {}
    salvageCacheModel = nil
end

return PropModels
