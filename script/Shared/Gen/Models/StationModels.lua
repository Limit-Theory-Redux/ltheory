--- Placeholder 3D space station & outpost models (5 architectural archetypes).
---
--- Models span roughly radius 7.5..9.5 in local space to match the legacy
--- `StationOld` footprint so station scale, docking distances, camera framing,
--- and NPC approach points remain consistent without config changes.
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")

local StationModels = {}

local ARCHETYPES = { "tradeHub", "refinery", "shipyard", "outpost", "hideout" }

local PALETTES = {
    tradeHub = { paint = { 0.34, 0.72, 0.96, 0.50 }, glow = { 0.45, 0.88, 1.00 }, beacon = { 1.00, 0.86, 0.45 }, hullTex = "02_gray", trimTex = "03" },
    refinery = { paint = { 0.92, 0.58, 0.16, 0.60 }, glow = { 1.00, 0.56, 0.16 }, beacon = { 1.00, 0.80, 0.25 }, hullTex = "02_tan",  trimTex = "03" },
    shipyard = { paint = { 0.42, 0.68, 0.86, 0.52 }, glow = { 0.35, 0.86, 1.00 }, beacon = { 1.00, 0.68, 0.20 }, hullTex = "01",      trimTex = "03" },
    outpost  = { paint = { 0.28, 0.86, 0.58, 0.56 }, glow = { 0.32, 0.98, 0.68 }, beacon = { 0.38, 0.90, 1.00 }, hullTex = "02_gray", trimTex = "03" },
    hideout  = { paint = { 0.84, 0.24, 0.16, 0.62 }, glow = { 1.00, 0.32, 0.16 }, beacon = { 1.00, 0.55, 0.18 }, hullTex = "03",      trimTex = "01" },
}

---@class StationRawPart
---@field hull? MeshBuilder
---@field trim? MeshBuilder
---@field glow? MeshBuilder
---@field beacon? MeshBuilder
---@field pivot Vec3f
---@field axis Vec3f
---@field sign number
---@field rate number
---@field phase number

-------------------------------------------------------------------------------
-- 1. TRADE HUB (dual habitat wheel rings + central octagonal docking spire)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param rng RNG|nil
---@param parts StationRawPart[]
local function buildTradeHub(hull, glow, beacon, trim, rng, parts)
    -- Central armored docking spire (Y axis vertical)
    hull:addPrism({ 0, 0, 0 }, 11.5, { radiusA = 1.9, radiusB = 2.1, sides = 8, axis = "y", ao = 0.88 })
    -- Vertical armored spine buttress ribs & illuminated spire viewport bands
    for i = 0, 7 do
        local ang = (i / 8) * math.pi * 2
        local ca, sa = math.cos(ang), math.sin(ang)
        trim:addBox({ ca * 2.12, 0, sa * 2.12 }, { 0.24, 5.4, 0.22 }, { ao = 0.72, yaw = -ang })
        if i % 2 == 0 then
            glow:addBox({ ca * 2.02, 4.4, sa * 2.02 }, { 0.08, 0.20, 0.90 }, { yaw = -ang })
            glow:addBox({ ca * 2.02, -4.4, sa * 2.02 }, { 0.08, 0.20, 0.90 }, { yaw = -ang })
        end
    end
    -- Wide midship docking collar & hangar bay deck + structural collar bands
    hull:addPrism({ 0, 0, 0 }, 3.0, { radiusA = 3.2, radiusB = 3.2, sides = 8, axis = "y", ao = 0.92 })
    for _, oy in ipairs({ -1.55, 1.55 }) do
        trim:addPrism({ 0, oy, 0 }, 0.38, { radiusA = 3.40, radiusB = 3.40, sides = 8, axis = "y", ao = 0.72 })
    end
    -- 4 cantilevered external docking bay fingers with approach strips
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2 + math.pi * 0.25
        local ca, sa = math.cos(ang), math.sin(ang)
        trim:addBox({ ca * 4.1, -1.7, sa * 4.1 }, { 1.15, 0.32, 0.78 }, { ao = 0.76, yaw = -ang })
        hull:addBeveledBox({ ca * 4.7, -1.7, sa * 4.7 }, { 0.55, 0.44, 0.92 }, 0.12, { ao = 0.92, yaw = -ang })
        glow:addBox({ ca * 4.1, -1.36, sa * 4.1 }, { 0.95, 0.06, 0.14 }, { yaw = -ang })
    end
    -- Upper & lower tapered spire caps + observation deck collar
    hull:addPrism({ 0, 6.8, 0 }, 2.6, { radiusA = 1.8, radiusB = 0.7, sides = 8, axis = "y", ao = 0.94 })
    hull:addPrism({ 0, -6.8, 0 }, 2.6, { radiusA = 0.7, radiusB = 1.8, sides = 8, axis = "y", ao = 0.78 })
    trim:addPrism({ 0, 5.6, 0 }, 0.45, { radiusA = 2.35, radiusB = 2.35, sides = 8, axis = "y", ao = 0.78 })
    glow:addTorus({ 0, 5.6, 0 }, 2.38, 0.06, { minorRy = 0.10, ringSegs = 16, tubeSegs = 4, axis = "y" })
    -- Lower thermal radiator fins & comms needle masts with crossbar dipole arms
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2
        local ca, sa = math.cos(ang), math.sin(ang)
        trim:addBox({ ca * 2.9, -6.4, sa * 2.9 }, { 1.1, 1.8, 0.10 }, { ao = 0.68, yaw = -ang })
    end
    trim:addSensorMast({ 0, 8.0, 0 }, 3.4, 0.20, { ao = 0.84 })
    trim:addPrism({ 0, -9.2, 0 }, 2.6, { radiusA = 0.08, radiusB = 0.18, sides = 6, axis = "y", ao = 0.74 })

    -- Primary grand habitat ring (R = 8.0) — spins around Y axis
    local mainR = 7.6 + (rng and rng:getUniformRange(-0.4, 0.8) or 0.4)
    local r1Hull, r1Trim, r1Glow, r1Beacon = MeshBuilder.new(), MeshBuilder.new(), MeshBuilder.new(), MeshBuilder.new()
    r1Hull:addTorus({ 0, 0, 0 }, mainR, 0.92, { minorRy = 0.72, ringSegs = 24, tubeSegs = 6, axis = "y", ao = 0.90 })
    r1Glow:addTorus({ 0, 0, 0 }, mainR + 0.86, 0.10, { minorRy = 0.16, ringSegs = 24, tubeSegs = 4, axis = "y" })
    r1Glow:addTorus({ 0, 0, 0 }, mainR - 0.86, 0.08, { minorRy = 0.14, ringSegs = 24, tubeSegs = 4, axis = "y" })
    for i = 0, 11 do
        local ang = (i / 12) * math.pi * 2
        local ca, sa = math.cos(ang), math.sin(ang)
        if i % 3 == 0 then
            r1Trim:addStrut({ ca * 2.2, 0, sa * 2.2 }, { ca * (mainR - 0.6), 0, sa * (mainR - 0.6) },
                0.46, { sides = 6, ao = 0.76 })
            r1Trim:addStrut({ ca * 2.1, -2.2, sa * 2.1 }, { ca * (mainR - 1.2), -0.1, sa * (mainR - 1.2) },
                0.22, { sides = 4, ao = 0.68 })
            r1Trim:addStrut({ ca * 2.1, 2.2, sa * 2.1 }, { ca * (mainR - 1.2), 0.1, sa * (mainR - 1.2) },
                0.18, { sides = 4, ao = 0.72 })
            r1Hull:addBox({ ca * mainR, 0, sa * mainR }, { 1.15, 0.95, 1.15 }, { ao = 0.94, yaw = -ang })
            r1Beacon:addBox({ ca * (mainR + 1.2), 0, sa * (mainR + 1.2) }, { 0.16, 0.55, 0.16 }, { yaw = -ang })
        else
            r1Trim:addBox({ ca * mainR, 0, sa * mainR }, { 1.04, 0.84, 0.36 }, { ao = 0.74, yaw = -ang })
            r1Hull:addBox({ ca * (mainR + 0.55), 0.55, sa * (mainR + 0.55) }, { 0.42, 0.24, 0.58 }, { ao = 0.88, yaw = -ang })
        end
    end
    parts[#parts + 1] = {
        hull = r1Hull, trim = r1Trim, glow = r1Glow, beacon = r1Beacon,
        pivot = Vec3f(0, 0.2, 0), axis = Vec3f(0, 1, 0), sign = 1, rate = 0.085,
        phase = rng and rng:getUniformRange(0, math.pi * 2) or 0,
    }

    -- Secondary upper commercial ring (R = 4.8) — counter-rotating around Y axis
    local subR = 4.8
    local r2Hull, r2Trim, r2Glow = MeshBuilder.new(), MeshBuilder.new(), MeshBuilder.new()
    r2Hull:addTorus({ 0, 0, 0 }, subR, 0.52, { minorRy = 0.46, ringSegs = 16, tubeSegs = 6, axis = "y", ao = 0.92 })
    r2Glow:addTorus({ 0, 0, 0 }, subR + 0.48, 0.07, { minorRy = 0.10, ringSegs = 16, tubeSegs = 4, axis = "y" })
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2 + math.pi * 0.25
        local ca, sa = math.cos(ang), math.sin(ang)
        r2Trim:addStrut({ ca * 1.6, 0, sa * 1.6 }, { ca * (subR - 0.3), 0, sa * (subR - 0.3) },
            0.28, { sides = 4, ao = 0.76 })
        r2Hull:addBox({ ca * subR, 0, sa * subR }, { 0.72, 0.64, 0.72 }, { ao = 0.92, yaw = -ang })
    end
    parts[#parts + 1] = {
        hull = r2Hull, trim = r2Trim, glow = r2Glow,
        pivot = Vec3f(0, 3.6, 0), axis = Vec3f(0, 1, 0), sign = -1, rate = 0.13,
        phase = rng and rng:getUniformRange(0, math.pi * 2) or 0.5,
    }

    -- Illuminated docking bay ports around central collar + spire tip beacons
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2 + math.pi * 0.25
        local ca, sa = math.cos(ang), math.sin(ang)
        beacon:addBox({ ca * 3.22, 0, sa * 3.22 }, { 0.12, 0.48, 0.72 }, { yaw = -ang })
    end
    beacon:addPrism({ 0, 11.5, 0 }, 0.40, { radiusA = 0.26, radiusB = 0.26, sides = 6, axis = "y" })
    beacon:addPrism({ 0, -10.6, 0 }, 0.40, { radiusA = 0.26, radiusB = 0.26, sides = 6, axis = "y" })
end

-------------------------------------------------------------------------------
-- 2. INDUSTRIAL REFINERY (ore silos, fuel drums, glowing furnace core, gantry)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param _rng RNG|nil
local function buildRefinery(hull, glow, beacon, trim, _rng)
    -- Heavy central industrial reactor spine
    hull:addBeveledBox({ 0, 0, 0 }, { 2.2, 6.2, 2.2 }, 0.45, { ao = 0.86 })
    -- Glowing molten smelter furnace core exposed in midship recesses
    glow:addPrism({ 0, -0.4, 0 }, 3.4, { radiusA = 2.32, radiusB = 2.32, sides = 8, axis = "y" })
    -- Armored cage pillars straddling the furnace
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2 + math.pi * 0.25
        trim:addBox({ math.cos(ang) * 2.45, -0.4, math.sin(ang) * 2.45 },
            { 0.45, 2.4, 0.45 }, { ao = 0.72, yaw = -ang })
    end

    -- 4 massive cylindrical vertical ore processing silos surrounding the core
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2
        local nextAng = ((i + 1) / 4) * math.pi * 2
        local ca, sa = math.cos(ang), math.sin(ang)
        local sx, sz = ca * 4.6, sa * 4.6
        local nx, nz = math.cos(nextAng) * 4.6, math.sin(nextAng) * 4.6
        local h = 7.4 + (i % 2) * 1.4
        hull:addPrism({ sx, 0.4, sz }, h, { radiusA = 1.45, radiusB = 1.45, sides = 10, axis = "y", ao = 0.90 })
        -- Top/mid/bottom reinforcement collars on dark trim
        for _, cy in ipairs({ -h * 0.35, 0.4, h * 0.35 }) do
            trim:addPrism({ sx, cy, sz }, 0.45, { radiusA = 1.62, radiusB = 1.62, sides = 10, axis = "y", ao = 0.70 })
        end
        -- Perimeter catwalk & transfer pipe linking adjacent silos
        trim:addStrut({ sx, 1.8, sz }, { nx, 1.8, nz }, 0.24, { sides = 4, ao = 0.70 })
        trim:addStrut({ sx, -1.8, sz }, { nx, -1.8, nz }, 0.24, { sides = 4, ao = 0.68 })
        -- Bridge trusses into the central smelter
        trim:addStrut({ ca * 2.0, 2.4, sa * 2.0 }, { sx, 2.4, sz }, 0.36, { sides = 4, ao = 0.72 })
        trim:addStrut({ ca * 2.0, -2.2, sa * 2.0 }, { sx, -2.2, sz }, 0.36, { sides = 4, ao = 0.70 })
        -- Glowing furnace exhaust vents on outer silo faces
        glow:addBox({ ca * 6.08, 0.4, sa * 6.08 }, { 0.08, 1.4, 0.26 }, { yaw = -ang })
        beacon:addPrism({ sx, 0.4 + h * 0.54, sz }, 0.30, { radiusA = 0.28, radiusB = 0.28, sides = 6, axis = "y" })
    end

    -- Twin long horizontal freighter docking gantry arms with storage tanks & crane jibs
    for _, side in ipairs({ -1, 1 }) do
        local gx = side * 6.8
        trim:addBox({ gx, -1.2, 0 }, { 2.6, 0.55, 0.95 }, { ao = 0.78 })
        trim:addStrut({ side * 4.8, 2.2, 0 }, { gx + side * 1.8, -0.8, 0 }, 0.22, { sides = 4, ao = 0.74 })
        -- Twin fuel/gas storage spheres (faceted octa-pods)
        hull:addBeveledBox({ gx + side * 0.8, 0.3,  1.2 }, { 1.0, 1.0, 1.0 }, 0.38, { ao = 0.92 })
        hull:addBeveledBox({ gx + side * 0.8, 0.3, -1.2 }, { 1.0, 1.0, 1.0 }, 0.38, { ao = 0.92 })
        -- Landing pad lights
        beacon:addBox({ gx + side * 2.5, -1.2, 0 }, { 0.14, 0.24, 0.85 })
    end

    -- Upper control tower & tiered vertical thermal radiator fins
    hull:addBeveledBox({ 0, 7.2, 0 }, { 1.7, 1.2, 1.7 }, 0.28, { ao = 0.94 })
    for _, fy in ipairs({ 5.4, 7.2 }) do
        trim:addBox({ 2.4, fy, 0 }, { 0.95, 0.75, 0.14 }, { ao = 0.72, mirror = true })
    end
    trim:addSensorMast({ 0, 8.4, 0 }, 2.2, 0.16, { ao = 0.80 })
    beacon:addBox({ 0, 7.3, -1.72 }, { 1.0, 0.24, 0.08 })
    beacon:addBox({ 0, 7.3,  1.72 }, { 1.0, 0.24, 0.08 })
end

-------------------------------------------------------------------------------
-- 3. ORBITAL SHIPYARD / DRYDOCK (massive U-shaped construction gantry cradle)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param _rng RNG|nil
local function buildShipyard(hull, glow, beacon, trim, _rng)
    -- Massive lower keel platform & modular parts hangars
    hull:addBeveledBox({ 0, -3.2, 0 }, { 4.4, 1.1, 8.6 }, 0.35, { ao = 0.84 })
    trim:addHullRibs({ 0, -2.05, 0 }, { 3.6, 0.16, 7.6 }, 5, { ao = 0.68 })
    -- Twin lateral crane walls framing the open drydock slipway
    hull:addBeveledBox({ 4.6, 0.2, 0 }, { 1.0, 3.4, 8.2 }, 0.28, { ao = 0.88, mirror = true })
    trim:addHullRibs({ 5.62, 0.2, 0 }, { 0.18, 2.8, 7.2 }, 5, { ao = 0.70, mirror = true })
    -- External hull viewport strips along outer lateral crane walls
    glow:addBox({ 5.64, 1.8, 0 }, { 0.06, 0.18, 6.2 }, { mirror = true })

    -- 5 towering arched gantry ribs spanning across the open construction bay
    for i = -2, 2 do
        local rz = i * 3.4
        trim:addBox({ 0, 3.8, rz }, { 5.4, 0.55, 0.65 }, { ao = 0.82 })
        trim:addStrut({ -4.6, 3.6, rz }, { -3.6, 2.2, rz }, 0.26, { sides = 4, ao = 0.72, mirror = true })
        -- Suspended manipulator crane arms hanging into the construction bay on alternating ribs
        if i % 2 == 0 then
            trim:addBox({ 1.6, 2.7, rz }, { 0.24, 0.85, 0.24 }, { ao = 0.76, mirror = true })
            beacon:addBox({ 1.6, 1.82, rz }, { 0.16, 0.16, 0.16 }, { mirror = true })
        end
        -- Overhead bay floodlight strips illuminating the slipway
        glow:addBox({ 0, 3.46, rz }, { 2.8, 0.10, 0.22 })
        -- Outer rib hazard beacons
        beacon:addBox({ 5.65, 3.8, rz }, { 0.14, 0.36, 0.24 }, { mirror = true })
    end

    -- Longitudinal top spine rail linking the gantry arches
    hull:addBox({ 0, 4.4, 0 }, { 1.2, 0.42, 7.8 }, { ao = 0.94 })
    -- Side command citadel cantilevered off the starboard gantry wall
    hull:addBeveledBox({ 6.6, 1.4, -2.4 }, { 1.5, 1.6, 2.8 }, 0.32, { ao = 0.94 })
    trim:addSensorMast({ 6.8, 3.0, -2.4 }, 2.6, 0.18, { ao = 0.82 })
    glow:addBox({ 6.6, 1.6, -5.22 }, { 0.95, 0.32, 0.08 })
    glow:addBox({ 5.08, 1.6, -2.4 }, { 0.08, 0.32, 1.8 })

    -- Entry runway guide strips along both inner bay walls
    for _, yOff in ipairs({ -1.8, 1.6 }) do
        glow:addBox({ 3.55, yOff, 0 }, { 0.08, 0.16, 7.4 }, { mirror = true })
    end

    -- Aft logistics & power plant module + twin external propellant pods
    hull:addPrism({ 0, -0.4, 9.2 }, 2.6, { radiusA = 2.6, radiusB = 2.2, sides = 8, axis = "z", ao = 0.82 })
    trim:addPrism({ 0, -0.4, 9.2 }, 0.55, { radiusA = 2.82, radiusB = 2.82, sides = 8, axis = "z", ao = 0.70 })
    hull:addBeveledBox({ 3.2, -0.4, 9.2 }, { 0.95, 0.95, 1.4 }, 0.32, { ao = 0.88, mirror = true })
    beacon:addPrism({ 0, -0.4, 10.55 }, 0.25, { radiusA = 1.4, radiusB = 1.4, sides = 8, axis = "z" })
end

-------------------------------------------------------------------------------
-- 4. MODULAR FRONTIER / PLAYER OUTPOST (octagonal hub + 4 solar wings + dish)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param rng RNG|nil
---@param parts StationRawPart[]
local function buildOutpost(hull, glow, beacon, trim, rng, parts)
    -- Central octagonal operations hub
    hull:addPrism({ 0, 0, 0 }, 3.8, { radiusA = 3.2, radiusB = 3.2, sides = 8, axis = "y", ao = 0.92 })
    -- Recessed midship docking collar
    trim:addPrism({ 0, 0, 0 }, 1.2, { radiusA = 3.65, radiusB = 3.65, sides = 8, axis = "y", ao = 0.76 })
    glow:addTorus({ 0, 0.65, 0 }, 3.55, 0.08, { ringSegs = 16, tubeSegs = 4, axis = "y" })
    glow:addTorus({ 0, -0.65, 0 }, 3.55, 0.08, { ringSegs = 16, tubeSegs = 4, axis = "y" })

    -- Upper command dome & rotating deep-space comms/sensor dish tower
    hull:addPrism({ 0, 2.8, 0 }, 2.2, { radiusA = 2.2, radiusB = 1.4, sides = 8, axis = "y", ao = 0.94 })
    trim:addPrism({ 0, 5.2, 0 }, 3.0, { radiusA = 0.35, radiusB = 0.22, sides = 6, axis = "y", ao = 0.80 })
    local dishHull, dishBeacon = MeshBuilder.new(), MeshBuilder.new()
    dishHull:addDish({ 0, 0, 0 }, 2.2, 1.1, { sides = 10, axis = "y", ao = 0.92 })
    dishBeacon:addPrism({ 0, 1.2, 0 }, 0.35, { radiusA = 0.22, radiusB = 0.22, sides = 6, axis = "y" })
    parts[#parts + 1] = {
        hull = dishHull, beacon = dishBeacon,
        pivot = Vec3f(0, 6.4, 0), axis = Vec3f(0, 1, 0), sign = 1, rate = 0.42,
        phase = rng and rng:getUniformRange(0, math.pi * 2) or 0,
    }

    -- Ventral storage vault & reactor core
    trim:addPrism({ 0, -3.4, 0 }, 3.2, { radiusA = 1.6, radiusB = 2.4, sides = 8, axis = "y", ao = 0.74 })
    glow:addPrism({ 0, -5.05, 0 }, 0.30, { radiusA = 1.1, radiusB = 1.1, sides = 8, axis = "y" })

    -- 4 symmetrical radial booms with wide solar/radiator array wings, truss braces & cargo pods
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2
        local ca, sa = math.cos(ang), math.sin(ang)
        -- Radial structural truss boom + upper/lower diagonal tension braces
        trim:addStrut({ ca * 3.0, 0, sa * 3.0 }, { ca * 8.4, 0, sa * 8.4 }, 0.32, { sides = 6, ao = 0.76 })
        trim:addStrut({ ca * 2.2, 2.2, sa * 2.2 }, { ca * 5.2, 0.2, sa * 5.2 }, 0.16, { sides = 4, ao = 0.74 })
        trim:addStrut({ ca * 2.2, -2.4, sa * 2.2 }, { ca * 5.2, -0.2, sa * 5.2 }, 0.16, { sides = 4, ao = 0.68 })
        -- Docking/module pod midway along boom + ventral cargo canister
        hull:addBeveledBox({ ca * 4.8, 0, sa * 4.8 }, { 1.1, 0.85, 1.1 }, 0.22, { ao = 0.90, yaw = -ang })
        hull:addPrism({ ca * 4.8, -1.25, sa * 4.8 }, 1.0, { radiusA = 0.52, radiusB = 0.52, sides = 8, axis = "y", ao = 0.82 })
        -- Twin wide radiator/solar array panels flanking outer boom + structural rib spine
        trim:addBox({ ca * 7.2, 0, sa * 7.2 }, { 1.6, 0.12, 3.0 }, { ao = 0.70, yaw = -ang })
        hull:addBox({ ca * 7.2, 0.14, sa * 7.2 }, { 0.18, 0.08, 3.0 }, { ao = 0.88, yaw = -ang })
        -- Glowing docking guide lights on boom tips
        beacon:addBox({ ca * 8.6, 0, sa * 8.6 }, { 0.22, 0.38, 0.22 }, { yaw = -ang })
    end
end

-------------------------------------------------------------------------------
-- 5. PIRATE HIDEOUT (massive spiky outlaw dread-fortress, jagged crown & tusks)
-------------------------------------------------------------------------------
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param beacon MeshBuilder
---@param trim MeshBuilder
---@param _rng RNG|nil
local function buildHideout(hull, glow, beacon, trim, _rng)
    -- Helper: chiseled 4-sided armored blade-spike from base point `p1` toward
    -- unit direction `(dx, dy, dz)` of length `len` and base half-widths `wx, wy`.
    ---@param builder MeshBuilder
    ---@param bx number
    ---@param by number
    ---@param bz number
    ---@param dx number
    ---@param dy number
    ---@param dz number
    ---@param len number
    ---@param wx number
    ---@param wy number
    ---@param ao number|nil
    local function addBladeSpike(builder, bx, by, bz, dx, dy, dz, len, wx, wy, ao)
        local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
        if dl <= 1e-6 then return end
        dx, dy, dz = dx / dl, dy / dl, dz / dl
        local yaw = math.atan2(dx, dz)
        local pitch = -math.asin(math.max(-1, math.min(1, dy)))
        builder:addBox(
            { bx + dx * len * 0.5, by + dy * len * 0.5, bz + dz * len * 0.5 },
            { wx, wy, len * 0.5 },
            { ao = ao or 0.80, aftScaleX = 0.06, aftScaleY = 0.06, yaw = yaw, pitch = pitch })
    end

    -- 1. MASSIVE MULTI-TIERED ARMORED CITADEL CORE
    -- Broad armored central fortress drum
    hull:addPrism({ 0, -0.2, 0 }, 5.4, { radiusA = 4.2, radiusB = 3.8, sides = 8, axis = "y", ao = 0.80 })
    -- Heavy horizontal armor collar bands + vertical armored buttress ribs
    for _, oy in ipairs({ -2.4, 0.2, 2.4 }) do
        trim:addPrism({ 0, oy, 0 }, 0.55, { radiusA = 4.35, radiusB = 4.35, sides = 8, axis = "y", ao = 0.70 })
    end
    for i = 0, 7 do
        local ang = (i / 8) * math.pi * 2
        local ca, sa = math.cos(ang), math.sin(ang)
        trim:addBox({ ca * 4.15, -0.2, sa * 4.15 }, { 0.42, 2.9, 0.55 }, { ao = 0.72, yaw = -ang })
    end

    -- Stepped upper warlord citadel & recessed crimson gun-slit command windows
    hull:addPrism({ 0, 4.2, 0 }, 3.4, { radiusA = 3.3, radiusB = 2.4, sides = 8, axis = "y", ao = 0.84 })
    hull:addPrism({ 0, 6.7, 0 }, 2.0, { radiusA = 2.1, radiusB = 1.5, sides = 8, axis = "y", ao = 0.88 })
    glow:addTorus({ 0, 4.8, 0 }, 2.95, 0.14, { minorRy = 0.22, ringSegs = 16, tubeSegs = 4, axis = "y" })
    glow:addTorus({ 0, 6.9, 0 }, 1.88, 0.10, { minorRy = 0.16, ringSegs = 12, tubeSegs = 4, axis = "y" })

    -- Ventral armored reactor belly with exposed molten red-orange furnace slats
    hull:addPrism({ 0, -4.6, 0 }, 3.8, { radiusA = 2.1, radiusB = 3.6, sides = 8, axis = "y", ao = 0.72 })
    glow:addPrism({ 0, -4.2, 0 }, 2.2, { radiusA = 2.95, radiusB = 2.95, sides = 8, axis = "y" })
    for i = 0, 5 do
        local ang = (i / 6) * math.pi * 2
        trim:addBox({ math.cos(ang) * 3.1, -4.2, math.sin(ang) * 3.1 },
            { 0.36, 1.8, 0.44 }, { ao = 0.66, yaw = -ang })
    end

    -- 2. TOWERING JAGGED WAR-SPIRE CROWN & VENTRAL KEEL DAGGER FANGS
    -- Giant central dorsal war-spire blade rising to y = +13.2
    addBladeSpike(hull, 0, 7.2, 0, 0.04, 1.0, -0.02, 6.0, 1.25, 1.25, 0.86)
    trim:addBox({ 0.12, 10.0, -0.06 }, { 2.8, 0.22, 0.26 }, { ao = 0.78, yaw = 0.35 })
    trim:addBox({ 0.16, 11.2, -0.08 }, { 1.7, 0.18, 0.22 }, { ao = 0.78, yaw = -0.45 })
    glow:addPrism({ 0.24, 13.3, -0.12 }, 0.55, { radiusA = 0.34, radiusB = 0.20, sides = 6, axis = "y" })

    -- 5 fierce upward-outward jagged crown fangs bursting around the citadel shoulders
    for i = 0, 4 do
        local ang = (i / 5) * math.pi * 2 + 0.22
        local ca, sa = math.cos(ang), math.sin(ang)
        local fangLen = 5.4 + (i % 2) * 1.4
        addBladeSpike(trim, ca * 2.5, 4.4, sa * 2.5, ca * 0.62, 0.78, sa * 0.62, fangLen, 0.68, 0.58, 0.80)
        beacon:addPrism({
            ca * (2.5 + 0.62 * fangLen), 4.4 + 0.78 * fangLen, sa * (2.5 + 0.62 * fangLen),
        }, 0.32, { radiusA = 0.22, radiusB = 0.22, sides = 6, axis = "y" })
    end

    -- Menacing ventral keel spike plunging to y = -11.4 + 4 downward claw-tusks
    addBladeSpike(hull, 0, -6.0, 0, 0, -1.0, 0, 5.4, 1.35, 1.35, 0.72)
    glow:addPrism({ 0, -11.5, 0 }, 0.45, { radiusA = 0.26, radiusB = 0.20, sides = 6, axis = "y" })
    for i = 0, 3 do
        local ang = (i / 4) * math.pi * 2 + math.pi * 0.25
        local ca, sa = math.cos(ang), math.sin(ang)
        addBladeSpike(trim, ca * 2.8, -3.6, sa * 2.8, ca * 0.66, -0.75, sa * 0.66, 5.0, 0.66, 0.58, 0.68)
    end

    -- 3. MASSIVE WELDED SCAVENGED HULK BASTIONS & RAIDER LAUNCH BAY
    -- Starboard cantilevered raider launch bay with glowing runway strips
    hull:addBeveledBox({ 5.6, 0.6, 1.4 }, { 3.0, 1.5, 2.0 }, 0.32, { ao = 0.80, yaw = 0.24, roll = -0.08 })
    trim:addHullRibs({ 5.6, 0.6, 1.4 }, { 3.1, 1.6, 1.7 }, 3, { ao = 0.68 })
    beacon:addBox({ 8.6, 0.6, 1.4 }, { 0.14, 0.68, 1.35 }, { yaw = 0.24 })
    -- Port welded armored freighter hull bastion
    trim:addBeveledBox({ -5.5, -0.8, -2.0 }, { 3.2, 1.6, 1.7 }, 0.32, { ao = 0.78, yaw = -0.36, roll = 0.12 })
    hull:addHullRibs({ -5.5, -0.8, -2.0 }, { 2.6, 1.72, 1.82 }, 3, { axis = "x", ao = 0.74 })
    -- Aft heavy munitions bunker pod
    hull:addPrism({ -1.0, 1.4, 5.8 }, 5.6, { radiusA = 1.65, radiusB = 1.35, sides = 8, axis = "z", ao = 0.78 })
    trim:addPrism({ -1.0, 1.4, 5.8 }, 0.75, { radiusA = 1.85, radiusB = 1.85, sides = 8, axis = "z", ao = 0.68 })

    -- 4. HUGE SPIKED OUTER BASTION RING (dual broken armored arcs + 8 outward ram-tusks)
    local ringR = 8.8
    hull:addTorus({ 0, -0.3, 0 }, ringR, 0.96, {
        minorRy = 0.78, ringSegs = 18, tubeSegs = 6, axis = "y",
        arcStart = 0.12, arcEnd = 3.05, ao = 0.78,
    })
    hull:addTorus({ 0, 0.5, 0 }, ringR + 0.2, 0.88, {
        minorRy = 0.72, ringSegs = 14, tubeSegs = 6, axis = "y",
        arcStart = 3.55, arcEnd = 5.90, ao = 0.76,
    })

    -- 8 heavy bastion nodes, radial girder spokes, and massive jagged outward ram-tusks!
    local tuskAngles = { 0.35, 1.15, 1.95, 2.75, 3.85, 4.55, 5.25, 5.75 }
    for idx, ang in ipairs(tuskAngles) do
        local ca, sa = math.cos(ang), math.sin(ang)
        local ry = (idx <= 4) and -0.3 or 0.5
        -- Heavy radial structural spoke + underside diagonal bracing girder
        if idx % 2 == 1 then
            trim:addStrut({ ca * 3.6, ry, sa * 3.6 }, { ca * (ringR - 0.6), ry, sa * (ringR - 0.6) },
                0.42, { sides = 6, ao = 0.70 })
            trim:addStrut({ ca * 3.2, ry - 3.2, sa * 3.2 }, { ca * (ringR - 1.0), ry - 0.2, sa * (ringR - 1.0) },
                0.24, { sides = 4, ao = 0.64 })
        end
        -- Armored bastion knuckle block clamped onto the ring
        trim:addBox({ ca * ringR, ry, sa * ringR }, { 1.15, 1.05, 0.95 }, { ao = 0.74, yaw = -ang })

        -- Massive outward-pointing bladed armor spike / ram-tusk!
        local isBig = (idx % 2 == 1)
        local spikeLen = isBig and 5.6 or 4.2
        local elev = isBig and 0.22 or -0.20
        local builder = isBig and hull or trim
        addBladeSpike(builder, ca * (ringR + 0.5), ry, sa * (ringR + 0.5),
            ca, elev, sa, spikeLen, isBig and 0.78 or 0.58, isBig and 0.68 or 0.50, 0.82)

        -- Menacing crimson-red / amber beacon strobes on every outer bastion
        local bx = ca * (ringR + 1.15)
        local bz = sa * (ringR + 1.15)
        if isBig then
            glow:addBox({ bx, ry + 0.55, bz }, { 0.28, 0.62, 0.28 }, { yaw = -ang })
        else
            beacon:addBox({ bx, ry - 0.45, bz }, { 0.24, 0.48, 0.24 }, { yaw = -ang })
        end
    end

    -- Forward armored breach-gate warning strip on the central bunker face
    beacon:addBox({ 0, 0.6, -4.28 }, { 1.8, 0.46, 0.14 })
    glow:addBox({ 0, -0.6, -4.28 }, { 1.4, 0.28, 0.14 })
end

local BUILDERS = {
    tradeHub      = buildTradeHub,
    refinery      = buildRefinery,
    shipyard      = buildShipyard,
    outpost       = buildOutpost,
    hideout       = buildHideout,
    miningOutpost = buildOutpost,
}

--- Generate a space station model (`{ mesh, meshes, archetype, parts }`).
--- Pirate hideouts (`hideout`) and belt mining outposts (`miningOutpost`) use
--- GPU SDF carved-cave asteroid bases (`AsteroidBaseModels`), falling back to
--- the procedural metal builder if invoked headless without a GPU renderer.
---@param seed GameSeed
---@param config { archetype?: string, material?: MaterialInstance, paintColor?: number[] }|nil { archetype?, material?, paintColor? }
---@return table { mesh: Mesh, meshes: MeshWithMaterial[], archetype: string }
function StationModels.generate(seed, config)
    config = config or {}
    local rng = RNG.Create(seed or 1)
    local archetype = config.archetype
    if not archetype or not BUILDERS[archetype] then
        -- Deterministically pick among the non-hideout station architectures
        local pool = { "tradeHub", "refinery", "shipyard", "outpost", "miningOutpost" }
        archetype = pool[rng:getInt(1, #pool)]
    end

    if archetype == "hideout" or archetype == "miningOutpost" then
        local AsteroidBaseModels = require("Shared.Gen.Models.AsteroidBaseModels")
        local ok, result = pcall(AsteroidBaseModels.generate, seed, archetype, config)
        if ok and result then
            return result
        end
    end

    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local beacon = MeshBuilder.new()
    ---@type { hull?: MeshBuilder, trim?: MeshBuilder, glow?: MeshBuilder, beacon?: MeshBuilder, pivot: number[], axis: string, sign: number, phase: number, rate: number }[]
    local rawParts = {}
    BUILDERS[archetype](hull, glow, beacon, trim, rng, rawParts)

    local pal = PALETTES[archetype] or PALETTES.tradeHub
    local hullMesh = hull:getMesh()
    local hullMat = config.material or MeshBuilder.metalMaterial(
        config.paintColor or pal.paint, { 0.22, 3.2, 0.4, 0.0 }, pal.hullTex)
    local trimMat = MeshBuilder.trimMaterial(pal.trimTex)
    local glowMat = MeshBuilder.emissiveMaterial(pal.glow[1], pal.glow[2], pal.glow[3])
    local beaconMat = MeshBuilder.beaconMaterial(pal.beacon[1], pal.beacon[2], pal.beacon[3])

    local meshes = MeshBuilder.assemble({
        { mesh = hullMesh, material = hullMat },
        { mesh = trim,     material = trimMat },
        { mesh = glow,     material = glowMat },
        { mesh = beacon,   material = beaconMat },
    })

    ---@type { meshes: MeshWithMaterial[], pivot: number[], axis: string, sign: number, phase: number, rate: number }[]
    local parts = {}
    for _, rp in ipairs(rawParts) do
        ---@type { mesh: Mesh|MeshBuilder, material: MaterialInstance }[]
        local partEntries = {}
        if rp.hull then partEntries[#partEntries + 1] = { mesh = rp.hull, material = hullMat } end
        if rp.trim then partEntries[#partEntries + 1] = { mesh = rp.trim, material = trimMat } end
        if rp.glow then partEntries[#partEntries + 1] = { mesh = rp.glow, material = glowMat } end
        if rp.beacon then partEntries[#partEntries + 1] = { mesh = rp.beacon, material = beaconMat } end
        local pMeshes = MeshBuilder.assemble(partEntries)
        if #pMeshes > 0 then
            parts[#parts + 1] = {
                meshes = pMeshes,
                pivot = rp.pivot,
                axis = rp.axis,
                sign = rp.sign,
                phase = rp.phase,
                rate = rp.rate,
            }
        end
    end

    return {
        mesh = hullMesh,
        meshes = meshes,
        parts = parts,
        archetype = archetype,
    }
end

StationModels.ARCHETYPES = ARCHETYPES

return StationModels
