--- Placeholder 3D ship models for every hull class and NPC/player role.
---
--- Coordinate convention (rendered mesh space):
---   -Z = forward (bow / nose / cockpit direction)
---   +Z = aft (stern / thruster bells)
---   +Y = dorsal (up)
---   +X = starboard (right)
---
--- Engine nozzles returned in `engines` use `RigidBodyComponent:toWorldScaled`
--- convention (`e.z = -zMesh`) so `EnginePlumeSystem` spawns thruster jets
--- directly at each engine bell's exhaust lip (+Z in mesh space).
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")

local ShipModels = {}

--- How bright a ship's unlit accents (canopy glass, visors, nav lights,
--- the ring in each nozzle) are against their palette colour
local GLOW_INTENSITY = 0.42

-- Faction/role hull paint accents (for Materials.Metal paintColor),
-- emissive accent colors (cockpit glass, bridge strips, nav beacons), and
-- texture set pairings (`hullTex` + contrasting `trimTex`).
local PALETTES = {
    player          = { paint = { 0.30, 0.72, 0.96, 0.55 }, glow = { 0.35, 0.88, 1.00 }, trim = { 0.25, 0.95, 0.55 }, hullTex = "02_gray",  trimTex = "03" },
    security        = { paint = { 0.25, 0.55, 1.00, 0.65 }, glow = { 0.35, 0.75, 1.00 }, trim = { 0.85, 0.95, 1.00 }, hullTex = "02_gray",  trimTex = "03" },
    pirate          = { paint = { 0.92, 0.24, 0.16, 0.68 }, glow = { 1.00, 0.45, 0.15 }, trim = { 1.00, 0.25, 0.18 }, hullTex = "03",       trimTex = "01" },
    pirateScout     = { paint = { 0.96, 0.32, 0.14, 0.70 }, glow = { 1.00, 0.52, 0.16 }, trim = { 1.00, 0.30, 0.15 }, hullTex = "03",       trimTex = "01" },
    pirateMerchant  = { paint = { 0.72, 0.30, 0.18, 0.58 }, glow = { 1.00, 0.58, 0.22 }, trim = { 0.95, 0.40, 0.18 }, hullTex = "03",       trimTex = "01" },
    mercenary       = { paint = { 0.76, 0.66, 0.30, 0.55 }, glow = { 1.00, 0.78, 0.32 }, trim = { 0.90, 0.72, 0.28 }, hullTex = "02_green", trimTex = "03" },
    trader          = { paint = { 0.72, 0.74, 0.58, 0.48 }, glow = { 0.65, 0.90, 1.00 }, trim = { 0.95, 0.78, 0.32 }, hullTex = "02_tan",   trimTex = "03" },
    blockadeRunner  = { paint = { 0.32, 0.66, 0.92, 0.58 }, glow = { 0.35, 0.96, 1.00 }, trim = { 1.00, 0.78, 0.28 }, hullTex = "02_gray",  trimTex = "03" },
    miner           = { paint = { 0.96, 0.74, 0.16, 0.72 }, glow = { 1.00, 0.82, 0.28 }, trim = { 1.00, 0.62, 0.12 }, hullTex = "02_tan",   trimTex = "03" },
    pirateMiner     = { paint = { 0.78, 0.24, 0.16, 0.68 }, glow = { 1.00, 0.42, 0.16 }, trim = { 0.95, 0.52, 0.18 }, hullTex = "03",       trimTex = "01" },
    worker          = { paint = { 0.88, 0.64, 0.18, 0.65 }, glow = { 1.00, 0.84, 0.35 }, trim = { 0.35, 0.92, 0.82 }, hullTex = "02_tan",   trimTex = "03" },
    drone           = { paint = { 0.28, 0.85, 0.68, 0.62 }, glow = { 0.25, 1.00, 0.78 }, trim = { 0.35, 0.95, 1.00 }, hullTex = "02_gray",  trimTex = "03" },
    hiredMiner      = { paint = { 0.24, 0.82, 0.64, 0.62 }, glow = { 0.30, 1.00, 0.76 }, trim = { 0.96, 0.78, 0.22 }, hullTex = "02_gray",  trimTex = "03" },
    hiredTrader     = { paint = { 0.26, 0.78, 0.74, 0.58 }, glow = { 0.35, 0.98, 0.90 }, trim = { 0.92, 0.82, 0.38 }, hullTex = "02_gray",  trimTex = "03" },
    hiredWorker     = { paint = { 0.30, 0.86, 0.66, 0.60 }, glow = { 0.35, 1.00, 0.82 }, trim = { 0.95, 0.76, 0.24 }, hullTex = "02_gray",  trimTex = "03" },
    hiredHarvester  = { paint = { 0.22, 0.76, 0.84, 0.62 }, glow = { 0.32, 0.96, 1.00 }, trim = { 0.38, 0.98, 0.72 }, hullTex = "02_gray",  trimTex = "03" },
    defensePlatform = { paint = { 0.32, 0.76, 0.62, 0.62 }, glow = { 0.32, 0.98, 0.65 }, trim = { 0.40, 0.88, 1.00 }, hullTex = "02_green", trimTex = "03" },
    scarab          = { paint = { 0.94, 0.72, 0.16, 0.72 }, glow = { 1.00, 0.78, 0.24 }, trim = { 1.00, 0.62, 0.12 }, hullTex = "02_tan",   trimTex = "03" },
    phoenix         = { paint = { 0.22, 0.76, 0.82, 0.62 }, glow = { 0.28, 0.96, 1.00 }, trim = { 0.96, 0.74, 0.22 }, hullTex = "02_gray",  trimTex = "03" },
    behemoth        = { paint = { 0.68, 0.72, 0.58, 0.54 }, glow = { 0.95, 0.82, 0.35 }, trim = { 0.95, 0.78, 0.32 }, hullTex = "02_tan",   trimTex = "03" },
    bakunawa        = { paint = { 0.80, 0.82, 0.86, 0.58 }, glow = { 0.78, 1.00, 0.88 }, trim = { 0.70, 0.95, 0.85 }, hullTex = "02_gray",  trimTex = "03" },
    jormungandr     = { paint = { 0.62, 0.66, 0.72, 0.60 }, glow = { 1.00, 0.74, 0.42 }, trim = { 0.95, 0.80, 0.55 }, hullTex = "02_gray",  trimTex = "03" },
    wraith          = { paint = { 0.22, 0.26, 0.36, 0.72 }, glow = { 0.96, 0.30, 0.42 }, trim = { 0.96, 0.30, 0.42 }, hullTex = "03",       trimTex = "01" },
    sphinx          = { paint = { 0.30, 0.78, 0.86, 0.60 }, glow = { 0.30, 0.96, 0.90 }, trim = { 0.35, 0.95, 1.00 }, hullTex = "02_gray",  trimTex = "03" },
    basilisk        = { paint = { 0.34, 0.58, 0.94, 0.64 }, glow = { 0.35, 0.88, 1.00 }, trim = { 0.45, 0.85, 1.00 }, hullTex = "01",       trimTex = "03" },
    minotaur        = { paint = { 0.84, 0.36, 0.22, 0.68 }, glow = { 1.00, 0.58, 0.22 }, trim = { 1.00, 0.50, 0.20 }, hullTex = "01",       trimTex = "03" },
    titan           = { paint = { 0.32, 0.56, 0.78, 0.58 }, glow = { 0.32, 0.90, 1.00 }, trim = { 0.40, 0.88, 1.00 }, hullTex = "01",       trimTex = "03" },
    default         = { paint = { 0.48, 0.64, 0.82, 0.45 }, glow = { 0.40, 0.85, 1.00 }, trim = { 0.45, 0.88, 1.00 }, hullTex = "01",       trimTex = "03" },
}

-- Archetype-level texture overrides so sleek fighters use crisp aerospace panels
-- while heavy warships use riveted battleship armor.
local ARCHETYPE_TEX = {
    solo            = "02_gray",
    fighter         = "02_gray",
    security        = "02_gray",
    drone           = "02_gray",
    hiredMiner      = "02_gray",
    hiredTrader     = "02_gray",
    hiredWorker     = "02_gray",
    hiredHarvester  = "02_gray",
    defensePlatform = "02_green",
    compact         = "01",
    medium          = "01",
    large           = "01",
    capital         = "01",
    miner           = "02_tan",
    trader          = "02_tan",
    blockadeRunner  = "02_gray",
    worker          = "02_tan",
    pirate          = "03",
    pirateScout     = "03",
    pirateMerchant  = "03",
    pirateMiner     = "03",
    scarab          = "02_tan",
    phoenix         = "02_gray",
    behemoth        = "02_tan",
    bakunawa        = "02_gray",
    jormungandr     = "02_gray",
    wraith          = "03",
    sphinx          = "02_gray",
    basilisk        = "01",
    minotaur        = "01",
    titan           = "01",
}

local function paletteFor(archetype, faction)
    if archetype and PALETTES[archetype] then return PALETTES[archetype] end
    if faction and PALETTES[faction] then return PALETTES[faction] end
    return PALETTES.default
end

--- Helper to record an engine nozzle in `EnginePlumeSystem` coordinates
--- (`e.z = -zMesh` so `toWorldScaled` places plumes right at mesh `+zMesh`).
local function addEngine(engines, trim, glow, x, y, zMesh, rBase, rTip, len, mirror)
    -- Armored outer collar ring + flared gunmetal exhaust bell
    trim:addPrism({ x, y, zMesh - len * 0.42 }, len * 0.24, {
        radiusA = rBase * 1.12, radiusB = rBase * 1.08, sides = 8, axis = "z", ao = 0.66, mirror = mirror,
    })
    trim:addEngineBell({ x, y, zMesh }, rBase, rTip, len, { sides = 8, ao = 0.74, mirror = mirror })
    -- Subtle glowing inner plasma ring at exhaust exit
    glow:addPrism({ x, y, zMesh + len * 0.44 }, len * 0.10, {
        radiusA = rTip * 0.62, radiusB = rTip * 0.62, sides = 8, axis = "z", mirror = mirror,
    })
    local nozzleZ = -(zMesh + len * 0.50)
    engines[#engines + 1] = { x = x, y = y, z = nozzleZ, radius = rTip * 0.92 }
    if mirror and math.abs(x) > 1e-4 then
        engines[#engines + 1] = { x = -x, y = y, z = nozzleZ, radius = rTip * 0.92 }
    end
end

-------------------------------------------------------------------------------
-- 1. SOLO / LIGHT FIGHTER (sleek angular interceptor, delta wings, dorsal fin)
-------------------------------------------------------------------------------
local function buildSoloGeometry(hull, glow, trim, dims, rng)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    -- Sleek chined needle-nose fuselage (-hL bow -> +hL stern)
    hull:addChinedLoft({
        { z = -hL * 1.04, x = hB * 0.08, y = hH * 0.12, yOff = -hH * 0.06, ao = 0.94 },
        { z = -hL * 0.62, x = hB * 0.36, y = hH * 0.34, yOff = -hH * 0.02, ao = 0.92 },
        { z = -hL * 0.18, x = hB * 0.64, y = hH * 0.52, yOff =  0.00,      ao = 0.90 },
        { z =  hL * 0.30, x = hB * 0.72, y = hH * 0.50, yOff =  0.00,      ao = 0.86 },
        { z =  hL * 0.74, x = hB * 0.60, y = hH * 0.42, yOff =  0.00,      ao = 0.80 },
        { z =  hL * 0.94, x = hB * 0.44, y = hH * 0.32, yOff =  0.00,      ao = 0.72 },
    })

    -- Raised fighter cockpit frame + glowing canopy glass + structural canopy bow arch
    hull:addWedge({ 0, hH * 0.56, -hL * 0.16 }, { hB * 0.28, hH * 0.24, hL * 0.26 }, "fore", { ao = 0.94 })
    glow:addWedge({ 0, hH * 0.60, -hL * 0.20 }, { hB * 0.22, hH * 0.17, hL * 0.20 }, "fore")
    trim:addBox({ 0, hH * 0.64, -hL * 0.14 }, { hB * 0.25, hH * 0.04, hL * 0.03 }, { ao = 0.76 })
    -- Recessed dark fuselage side intake cowls flanking the cockpit
    trim:addBeveledBox({ hB * 0.56, 0.0, -hL * 0.16 }, { hB * 0.14, hH * 0.20, hL * 0.22 }, 0.04, {
        ao = 0.66, foreScale = 0.78, mirror = true,
    })
    -- Dorsal radiator vent louvers behind canopy
    trim:addVentGrille({ 0, hH * 0.51, hL * 0.14 }, { hB * 0.24, hH * 0.05, hL * 0.16 }, 3, { ao = 0.66 })

    -- Swept delta wings (optional slight wing variation from seed)
    local sweep = rng and rng:getUniformRange(0.28, 0.48) or 0.38
    local dihedral = rng and rng:getUniformRange(-0.10, 0.08) or -0.04
    hull:addWing({
        rootX = hB * 0.52, rootY = -hH * 0.04, rootZ = hL * 0.12,
        span = hB * 1.15, rootChord = L * 0.46, tipChord = L * 0.16,
        rootThick = H * 0.16, tipThick = H * 0.05,
        sweepZ = hL * sweep, dihedralY = hH * dihedral,
        ao = 0.90, mirror = true,
    })
    -- Under-wing gun pods / hardpoint pylons
    trim:addPrism({ hB * 0.94, -hH * 0.14, hL * 0.06 }, L * 0.28, {
        radiusA = hH * 0.08, radiusB = hH * 0.11, sides = 6, axis = "z", ao = 0.68, mirror = true,
    })
    -- Wingtip vertical stabilizer winglets + nav lights
    local tipX = hB * 1.64
    local tipZ = hL * (0.12 + sweep)
    local tipY = -hH * 0.04 + hH * dihedral
    hull:addBox({ tipX, tipY + hH * 0.18, tipZ }, { hB * 0.04, hH * 0.32, hL * 0.14 }, {
        ao = 0.86, foreScaleY = 0.65, mirror = true,
    })
    trim:addPrism({ tipX, tipY, tipZ - hL * 0.02 }, L * 0.18, {
        radiusA = hH * 0.05, radiusB = hH * 0.06, sides = 6, axis = "z", ao = 0.72, mirror = true,
    })
    glow:addBox({ tipX + hB * 0.04, tipY, tipZ - hL * 0.04 }, { hB * 0.03, hH * 0.04, hL * 0.06 }, { mirror = true })

    -- Dorsal spine fin + ventral micro-strake
    hull:addBox({ 0, hH * 0.68, hL * 0.44 }, { hB * 0.06, hH * 0.36, hL * 0.28 }, {
        ao = 0.88, foreScaleY = 0.45,
    })
    trim:addBox({ 0, -hH * 0.46, hL * 0.40 }, { hB * 0.05, hH * 0.14, hL * 0.24 }, {
        ao = 0.66, foreScaleY = 0.50,
    })

    -- Twin recessed stern engine nacelles + thruster bells
    trim:addPrism({ hB * 0.34, 0, hL * 0.68 }, L * 0.24, {
        radiusA = hH * 0.28, radiusB = hH * 0.30, sides = 8, axis = "z", ao = 0.78, mirror = true,
    })
    addEngine(engines, trim, glow, hB * 0.34, 0, hL * 0.92, hH * 0.24, hH * 0.28, L * 0.12, true)

    return engines
end

-------------------------------------------------------------------------------
-- 2. SMALL GUNSHIP / CORVETTE (armored twin-chine nose, outboard engine pods)
-------------------------------------------------------------------------------
local function buildSmallGunshipGeometry(hull, glow, trim, dims, _rng)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    hull:addChinedLoft({
        { z = -hL * 1.00, x = hB * 0.26, y = hH * 0.22, yOff = -hH * 0.05, ao = 0.94 },
        { z = -hL * 0.58, x = hB * 0.62, y = hH * 0.48, yOff =  0.00,      ao = 0.92 },
        { z = -hL * 0.08, x = hB * 0.86, y = hH * 0.64, yOff =  0.02,      ao = 0.90 },
        { z =  hL * 0.46, x = hB * 0.88, y = hH * 0.62, yOff =  0.02,      ao = 0.86 },
        { z =  hL * 0.88, x = hB * 0.62, y = hH * 0.46, yOff =  0.00,      ao = 0.78 },
    })

    -- Forward armored strake plates flanking the nose + chin sensor turret pod
    hull:addBeveledBox({ hB * 0.42, -hH * 0.02, -hL * 0.44 }, { hB * 0.18, hH * 0.20, hL * 0.38 }, 0.08, {
        ao = 0.88, foreScale = 0.62, mirror = true,
    })
    trim:addPrism({ 0, -hH * 0.34, -hL * 0.58 }, L * 0.16, {
        radiusA = hB * 0.14, radiusB = hB * 0.18, sides = 8, axis = "z", ao = 0.68,
    })

    -- Armored bridge housing + recessed glowing visor strip + aft radiator vent
    hull:addBeveledBox({ 0, hH * 0.72, -hL * 0.04 }, { hB * 0.38, hH * 0.24, hL * 0.30 }, 0.08, {
        ao = 0.94, foreScale = 0.74,
    })
    trim:addVentGrille({ 0, hH * 0.65, hL * 0.44 }, { hB * 0.32, hH * 0.06, hL * 0.22 }, 4, { ao = 0.66 })
    trim:addSensorMast({ hB * 0.18, hH * 0.94, hL * 0.10 }, hH * 0.42, hB * 0.035, { ao = 0.78 })
    glow:addBox({ 0, hH * 0.74, -hL * 0.30 }, { hB * 0.24, hH * 0.08, hL * 0.04 })

    -- Stubby armored wings connecting twin heavy outboard engine nacelles
    hull:addWing({
        rootX = hB * 0.76, rootY = 0, rootZ = hL * 0.36,
        span = hB * 0.54, rootChord = L * 0.32, tipChord = L * 0.22,
        rootThick = H * 0.20, tipThick = H * 0.12,
        sweepZ = hL * 0.16, dihedralY = -hH * 0.06,
        ao = 0.86, mirror = true,
    })
    -- Outboard engine nacelles + dark reinforcement collar ribs
    hull:addBeveledBox({ hB * 1.18, -hH * 0.06, hL * 0.52 }, { hB * 0.24, hH * 0.30, hL * 0.38 }, 0.08, {
        ao = 0.84, foreScale = 0.74, mirror = true,
    })
    trim:addHullRibs({ hB * 1.18, -hH * 0.06, hL * 0.54 }, { hB * 0.27, hH * 0.33, hL * 0.26 }, 2, {
        ao = 0.68, mirror = true,
    })
    -- Running light strips on outboard pods
    glow:addBox({ hB * 1.42, -hH * 0.06, hL * 0.34 }, { hB * 0.03, hH * 0.05, hL * 0.18 }, { mirror = true })

    -- 3 stern thruster bells (central + twin outboard)
    addEngine(engines, trim, glow, 0, 0, hL * 0.90, hH * 0.30, hH * 0.34, L * 0.12, false)
    addEngine(engines, trim, glow, hB * 1.18, -hH * 0.06, hL * 0.90, hH * 0.22, hH * 0.26, L * 0.12, true)

    return engines
end

-------------------------------------------------------------------------------
-- 3. PIRATE RAIDER & PIRATE SCOUT (forward-swept jagged wings, bow mandibles)
-------------------------------------------------------------------------------
local function buildPirateGeometry(hull, glow, trim, dims, isScout)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    -- Aggressive angular dart fuselage
    hull:addChinedLoft({
        { z = -hL * 1.02, x = hB * 0.16, y = hH * 0.18, ao = 0.90 },
        { z = -hL * 0.45, x = hB * 0.62, y = hH * 0.46, ao = 0.88 },
        { z =  hL * 0.18, x = hB * 0.84, y = hH * 0.58, ao = 0.84 },
        { z =  hL * 0.78, x = hB * 0.58, y = hH * 0.42, ao = 0.76 },
    })

    -- Twin jagged forward bow mandibles / ram spikes + welded patch armor ribs
    hull:addBeveledBox({ hB * 0.38, -hH * 0.04, -hL * 0.72 }, { hB * 0.12, hH * 0.16, hL * 0.46 }, 0.05, {
        ao = 0.86, foreScale = 0.35, yaw = 0.06, mirror = true,
    })
    trim:addHullRibs({ hB * 0.38, -hH * 0.04, -hL * 0.64 }, { hB * 0.14, hH * 0.18, hL * 0.22 }, 2, {
        ao = 0.76, mirror = true,
    })

    -- Aggressive forward-swept raider wings
    local span = isScout and (hB * 1.05) or (hB * 1.25)
    hull:addWing({
        rootX = hB * 0.66, rootY = 0, rootZ = hL * 0.24,
        span = span, rootChord = L * 0.36, tipChord = L * 0.14,
        rootThick = H * 0.16, tipThick = H * 0.05,
        sweepZ = -hL * 0.48, -- forward-swept!
        dihedralY = -hH * 0.18,
        ao = 0.84, mirror = true,
    })
    -- Upper canted dagger fins
    trim:addWing({
        rootX = hB * 0.52, rootY = hH * 0.24, rootZ = hL * 0.32,
        span = span * 0.55, rootChord = L * 0.26, tipChord = L * 0.08,
        rootThick = H * 0.10, tipThick = H * 0.04,
        sweepZ = hL * 0.22, dihedralY = hH * 0.55,
        ao = 0.82, mirror = true,
    })
    -- Dorsal exhaust spine vents & jagged ventral fin
    trim:addVentGrille({ 0, hH * 0.58, hL * 0.34 }, { hB * 0.26, hH * 0.06, hL * 0.22 }, 3, { ao = 0.68 })
    trim:addBox({ 0, -hH * 0.52, hL * 0.36 }, { hB * 0.06, hH * 0.22, hL * 0.26 }, {
        ao = 0.66, foreScaleY = 0.40,
    })

    -- Low-slung armored cockpit + menacing amber/red visor slit
    hull:addWedge({ 0, hH * 0.60, -hL * 0.10 }, { hB * 0.30, hH * 0.20, hL * 0.26 }, "fore", { ao = 0.86 })
    glow:addBox({ 0, hH * 0.60, -hL * 0.28 }, { hB * 0.24, hH * 0.06, hL * 0.05 })
    -- Glowing wingtip hazard strobes
    glow:addBox({ hB * 0.66 + span, -hH * 0.18, hL * 0.24 - hL * 0.48 },
        { hB * 0.05, hH * 0.05, hL * 0.08 }, { mirror = true })

    -- Exposed twin outboard thruster pods
    local engX = isScout and (hB * 0.42) or (hB * 0.72)
    trim:addPrism({ engX, -hH * 0.06, hL * 0.58 }, L * 0.34, {
        radiusA = hH * 0.24, radiusB = hH * 0.28, sides = 6, axis = "z", ao = 0.78, mirror = true,
    })
    addEngine(engines, trim, glow, engX, -hH * 0.06, hL * 0.88, hH * 0.22, hH * 0.27, L * 0.12, true)
    if not isScout then
        addEngine(engines, trim, glow, 0, hH * 0.04, hL * 0.84, hH * 0.22, hH * 0.26, L * 0.11, false)
    end

    return engines
end

-------------------------------------------------------------------------------
-- 4. SECURITY PATROL CORVETTE (crisp naval wedge, dorsal sensor fin, strobes)
-------------------------------------------------------------------------------
local function buildSecurityGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    hull:addChinedLoft({
        { z = -hL * 1.04, x = hB * 0.20, y = hH * 0.20, ao = 0.96 },
        { z = -hL * 0.52, x = hB * 0.68, y = hH * 0.46, ao = 0.94 },
        { z =  hL * 0.10, x = hB * 0.92, y = hH * 0.60, ao = 0.92 },
        { z =  hL * 0.66, x = hB * 0.84, y = hH * 0.54, ao = 0.88 },
        { z =  hL * 0.92, x = hB * 0.58, y = hH * 0.42, ao = 0.82 },
    })

    -- Crisp swept naval wing-strakes + intake collars
    hull:addWing({
        rootX = hB * 0.80, rootY = -hH * 0.04, rootZ = hL * 0.16,
        span = hB * 0.62, rootChord = L * 0.44, tipChord = L * 0.18,
        rootThick = H * 0.16, tipThick = H * 0.06,
        sweepZ = hL * 0.24, dihedralY = 0.0,
        ao = 0.92, mirror = true,
    })
    trim:addBeveledBox({ hB * 0.88, -hH * 0.02, -hL * 0.04 }, { hB * 0.10, hH * 0.16, hL * 0.22 }, 0.04, {
        ao = 0.72, foreScale = 0.75, mirror = true,
    })

    -- Elevated naval bridge, dorsal comms fin, & sensor mast
    hull:addBeveledBox({ 0, hH * 0.72, hL * 0.06 }, { hB * 0.34, hH * 0.24, hL * 0.28 }, 0.08, {
        ao = 0.96, foreScale = 0.78,
    })
    hull:addBox({ 0, hH * 1.06, hL * 0.26 }, { hB * 0.05, hH * 0.30, hL * 0.20 }, { ao = 0.92, foreScaleY = 0.55 })
    trim:addSensorMast({ 0, hH * 0.96, hL * 0.06 }, hH * 0.38, hB * 0.035, { ao = 0.80 })
    trim:addVentGrille({ 0, hH * 0.58, hL * 0.56 }, { hB * 0.28, hH * 0.05, hL * 0.18 }, 3, { ao = 0.68 })

    -- Patrol lightbars & glowing bridge visor
    glow:addBox({ 0, hH * 0.74, -hL * 0.20 }, { hB * 0.24, hH * 0.07, hL * 0.04 })
    glow:addBox({ hB * 0.48, hH * 0.52, -hL * 0.34 }, { hB * 0.12, hH * 0.04, hL * 0.18 }, { mirror = true })

    addEngine(engines, trim, glow, 0, 0, hL * 0.94, hH * 0.26, hH * 0.30, L * 0.12, false)
    addEngine(engines, trim, glow, hB * 0.48, -hH * 0.04, hL * 0.92, hH * 0.20, hH * 0.24, L * 0.11, true)

    return engines
end

-------------------------------------------------------------------------------
-- 5. COMBAT DRONE (compact angular hexagonal autonomous frame + central eye)
-------------------------------------------------------------------------------
local function buildDroneGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    -- Compact diamond-hex autonomous core
    hull:addChinedLoft({
        { z = -hL * 0.85, x = hB * 0.34, y = hH * 0.34, ao = 0.94 },
        { z = -hL * 0.15, x = hB * 0.92, y = hH * 0.62, ao = 0.92 },
        { z =  hL * 0.42, x = hB * 0.82, y = hH * 0.54, ao = 0.88 },
        { z =  hL * 0.84, x = hB * 0.42, y = hH * 0.36, ao = 0.80 },
    })

    -- X-wing autonomous stabilizer vanes
    for _, ySign in ipairs({ -1, 1 }) do
        hull:addWing({
            rootX = hB * 0.72, rootY = ySign * hH * 0.18, rootZ = hL * 0.16,
            span = hB * 0.72, rootChord = L * 0.28, tipChord = L * 0.10,
            rootThick = H * 0.10, tipThick = H * 0.04,
            sweepZ = hL * 0.18, dihedralY = ySign * hH * 0.46,
            ao = 0.88, mirror = true,
        })
    end

    -- Prominent glowing autonomous sensor eye on the nose + armored collar + cooling fins
    trim:addPrism({ 0, 0, -hL * 0.86 }, L * 0.10, {
        radiusA = hH * 0.30, radiusB = hH * 0.36, sides = 8, axis = "z", ao = 0.68,
    })
    glow:addPrism({ 0, 0, -hL * 0.92 }, L * 0.06, {
        radiusA = hH * 0.20, radiusB = hH * 0.22, sides = 8, axis = "z",
    })
    trim:addVentGrille({ 0, hH * 0.60, hL * 0.28 }, { hB * 0.28, hH * 0.05, hL * 0.22 }, 3, { ao = 0.66 })
    trim:addPrism({ 0, -hH * 0.62, -hL * 0.05 }, hH * 0.18, {
        radiusA = hB * 0.20, radiusB = hB * 0.14, sides = 8, axis = "y", ao = 0.68,
    })
    -- Dorsal telemetry beacon
    glow:addBox({ 0, hH * 0.66, -hL * 0.12 }, { hB * 0.18, hH * 0.05, hL * 0.18 })

    addEngine(engines, trim, glow, 0, 0, hL * 0.86, hH * 0.28, hH * 0.34, L * 0.14, false)

    return engines
end

-------------------------------------------------------------------------------
-- 6. FRIGATE / CRUISER / BATTLESHIP / CAPITAL WARSHIPS (tiered naval hulls)
-------------------------------------------------------------------------------
local function buildWarshipGeometry(hull, glow, trim, dims, tier)
    -- tier: "compact" | "medium" | "large" | "capital"
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    local isHeavy = (tier == "large" or tier == "capital")
    local isCapital = (tier == "capital")

    -- Main armored chined hull
    hull:addChinedLoft({
        { z = -hL * 1.00, x = hB * (isHeavy and 0.42 or 0.28), y = hH * 0.28, ao = 0.94 },
        { z = -hL * 0.68, x = hB * 0.76, y = hH * 0.58, ao = 0.92 },
        { z = -hL * 0.22, x = hB * 0.96, y = hH * 0.78, ao = 0.90 },
        { z =  hL * 0.34, x = hB * 1.00, y = hH * 0.82, ao = 0.88 },
        { z =  hL * 0.74, x = hB * 0.88, y = hH * 0.68, ao = 0.84 },
        { z =  hL * 0.96, x = hB * 0.66, y = hH * 0.52, ao = 0.78 },
    })

    -- Distinct silhouettes across the 4 warship tiers:
    --   compact: broad hammerhead bow with twin armored outrigger wing-sponsons
    --   medium:  sleek elongated cruiser with swept midship armor fins & dorsal stabilizer
    --   large:   twin split-prow dreadnought prongs & heavy broadside bastions
    --   capital: monumental split-prow + lateral lit hangar bays + tall command spire
    if isHeavy then
        hull:addBeveledBox({ hB * 0.40, 0, -hL * 0.72 }, { hB * 0.22, hH * 0.34, hL * 0.30 }, 0.09, {
            ao = 0.92, foreScale = 0.62, mirror = true,
        })
        -- Armored structural ribs along the twin bow prongs
        trim:addHullRibs({ hB * 0.40, 0, -hL * 0.70 }, { hB * 0.24, hH * 0.36, hL * 0.24 }, 3, {
            ao = 0.70, mirror = true,
        })
        -- Glowing spinal charge channel between the bow prongs
        glow:addBox({ 0, 0, -hL * 0.80 }, { hB * 0.08, hH * 0.08, hL * 0.20 })
    elseif tier == "compact" then
        -- Broad armored hammerhead bow bar + twin outboard flank booms
        hull:addBeveledBox({ 0, 0, -hL * 0.78 }, { hB * 0.98, hH * 0.30, hL * 0.20 }, 0.08, {
            ao = 0.94, foreScale = 0.86,
        })
        trim:addHullRibs({ 0, 0, -hL * 0.78 }, { hB * 0.86, hH * 0.33, hL * 0.14 }, 4, {
            axis = "x", ao = 0.70,
        })
        hull:addBeveledBox({ hB * 1.06, -hH * 0.04, -hL * 0.16 }, { hB * 0.18, hH * 0.28, hL * 0.56 }, 0.06, {
            ao = 0.88, foreScale = 0.84, mirror = true,
        })
        trim:addHullRibs({ hB * 1.06, -hH * 0.04, -hL * 0.14 }, { hB * 0.20, hH * 0.30, hL * 0.42 }, 3, {
            ao = 0.68, mirror = true,
        })
        glow:addBox({ hB * 0.72, hH * 0.04, -hL * 0.98 }, { hB * 0.16, hH * 0.08, hL * 0.04 }, { mirror = true })
    else -- "medium" cruiser: sharp sloped prow + swept armor fins + dorsal spine fin
        hull:addWedge({ 0, hH * 0.14, -hL * 0.82 }, { hB * 0.44, hH * 0.28, hL * 0.20 }, "fore", { ao = 0.94 })
        hull:addWing({
            rootX = hB * 0.92, rootY = -hH * 0.06, rootZ = hL * 0.08,
            span = hB * 0.52, rootChord = L * 0.44, tipChord = L * 0.16,
            rootThick = H * 0.18, tipThick = H * 0.06,
            sweepZ = hL * 0.28, dihedralY = -hH * 0.14,
            ao = 0.88, mirror = true,
        })
        hull:addBox({ 0, hH * 1.14, hL * 0.52 }, { hB * 0.06, hH * 0.42, hL * 0.26 }, {
            ao = 0.90, foreScaleY = 0.45,
        })
        trim:addSensorMast({ 0, hH * 1.42, hL * 0.22 }, hH * 0.38, hB * 0.035, { ao = 0.82 })
    end

    -- Stepped dorsal superstructure & command bridge citadel
    hull:addBeveledBox({ 0, hH * 0.82, hL * 0.14 }, { hB * 0.48, hH * 0.28, hL * 0.36 }, 0.10, {
        ao = 0.94, foreScale = 0.80,
    })
    trim:addHullRibs({ 0, hH * 0.82, hL * 0.14 }, { hB * 0.50, hH * 0.16, hL * 0.28 }, 3, { ao = 0.72 })
    hull:addBeveledBox({ 0, hH * 1.18, hL * 0.22 }, { hB * 0.30, hH * 0.24, hL * 0.18 }, 0.08, {
        ao = 0.96, foreScale = 0.76,
    })
    -- Glowing command bridge panoramic window strip + dorsal radiator louvers aft of bridge
    glow:addBox({ 0, hH * 1.20, hL * 0.04 }, { hB * 0.22, hH * 0.07, hL * 0.03 })
    trim:addVentGrille({ 0, hH * 0.84, hL * 0.62 }, { hB * 0.36, hH * 0.06, hL * 0.16 }, 4, { ao = 0.64 })

    -- Ventral keel spine + armored keel ribs
    hull:addBeveledBox({ 0, -hH * 0.80, hL * 0.04 }, { hB * 0.36, hH * 0.24, hL * 0.46 }, 0.08, {
        ao = 0.76, foreScale = 0.72,
    })
    trim:addHullRibs({ 0, -hH * 0.82, hL * 0.04 }, { hB * 0.38, hH * 0.20, hL * 0.36 }, 3, { ao = 0.64 })

    -- Flanking lateral armor sponsons / broadside skirts + recessed armor ribs
    if tier ~= "compact" then
        hull:addBeveledBox({ hB * 0.96, hH * 0.04, hL * 0.02 }, { hB * 0.16, hH * 0.36, hL * 0.56 }, 0.07, {
            ao = 0.88, foreScale = 0.84, aftScale = 0.88, mirror = true,
        })
        trim:addHullRibs({ hB * 0.98, hH * 0.04, hL * 0.02 }, { hB * 0.17, hH * 0.34, hL * 0.46 }, 4, {
            ao = 0.68, mirror = true,
        })
    end

    -- Heavy warship comms/targeting mast on large hulls
    if tier == "large" then
        trim:addSensorMast({ 0, hH * 1.42, hL * 0.24 }, hH * 0.46, hB * 0.04, { ao = 0.84 })
    end

    -- Capital lateral hangar bay recessed lights & upper sensor mast
    if isCapital then
        trim:addBox({ hB * 1.14, 0, -hL * 0.08 }, { hB * 0.06, hH * 0.24, hL * 0.26 }, { ao = 0.55, mirror = true })
        glow:addBox({ hB * 1.18, 0, -hL * 0.08 }, { hB * 0.03, hH * 0.08, hL * 0.22 }, { mirror = true })
        -- Tall dorsal sensor & comm spire
        trim:addSensorMast({ 0, hH * 1.42, hL * 0.26 }, hH * 0.60, hB * 0.055, { ao = 0.88 })
        glow:addBox({ 0, hH * 2.04, hL * 0.26 }, { hB * 0.05, hH * 0.05, hL * 0.04 })
    end

    -- Stern armored engine pods + thruster bank
    hull:addBeveledBox({ hB * 0.82, -hH * 0.14, hL * 0.72 }, { hB * 0.24, hH * 0.34, hL * 0.28 }, 0.08, {
        ao = 0.82, foreScale = 0.74, mirror = true,
    })

    -- Engine bells scaled by warship tier
    addEngine(engines, trim, glow, 0, 0, hL * 0.98, hH * 0.32, hH * 0.38, L * 0.10, false)
    addEngine(engines, trim, glow, hB * 0.82, -hH * 0.14, hL * 0.98, hH * 0.24, hH * 0.28, L * 0.10, true)
    if isHeavy then
        addEngine(engines, trim, glow, hB * 0.44, hH * 0.22, hL * 0.96, hH * 0.20, hH * 0.24, L * 0.09, true)
    end

    return engines
end

-------------------------------------------------------------------------------
-- 7. OUTPOST DEFENSE PLATFORM (octagonal armored star-fortress weapons citadel)
-------------------------------------------------------------------------------
local function buildDefensePlatformGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local R = math.max(L, B) * 0.42
    local hH = H * 0.5
    local engines = {}

    -- Central octagonal armored fortress core
    hull:addPrism({ 0, 0, 0 }, H * 0.92, {
        radiusA = R * 0.78, radiusB = R * 0.78, sides = 8, axis = "y", ao = 0.90,
    })
    -- Perimeter protective armor ring
    hull:addTorus({ 0, 0, 0 }, R * 1.02, H * 0.18, {
        minorRy = H * 0.24, ringSegs = 16, tubeSegs = 6, axis = "y", ao = 0.86,
    })
    -- 4 heavy radial bastion arms + dark outer sensor/shield emitter collars
    for i = 0, 3 do
        local ang = i * (math.pi * 0.5)
        local ca, sa = math.cos(ang), math.sin(ang)
        hull:addBox({ ca * R * 0.72, 0, sa * R * 0.72 },
            { R * 0.42, hH * 0.55, R * 0.22 }, { ao = 0.88, yaw = -ang })
        trim:addBox({ ca * R * 1.08, 0, sa * R * 1.08 },
            { R * 0.14, hH * 0.64, R * 0.26 }, { ao = 0.72, yaw = -ang })
    end
    -- Dorsal command dome & tall targeting sensor spire
    hull:addPrism({ 0, hH * 0.76, 0 }, H * 0.36, {
        radiusA = R * 0.42, radiusB = R * 0.28, sides = 8, axis = "y", ao = 0.94,
    })
    trim:addSensorMast({ 0, hH * 1.12, 0 }, H * 0.88, R * 0.075, { ao = 0.86 })
    -- Ventral reactor core housing
    trim:addPrism({ 0, -hH * 0.82, 0 }, H * 0.42, {
        radiusA = R * 0.34, radiusB = R * 0.46, sides = 8, axis = "y", ao = 0.74,
    })
    -- Glowing perimeter defense beacons & reactor collar
    glow:addTorus({ 0, hH * 0.46, 0 }, R * 0.80, H * 0.04, { ringSegs = 16, tubeSegs = 4, axis = "y" })
    glow:addPrism({ 0, hH * 2.02, 0 }, H * 0.12, { radiusA = R * 0.08, radiusB = R * 0.08, sides = 6, axis = "y" })

    return engines
end

-------------------------------------------------------------------------------
-- 8. INDUSTRIAL MINER (twin forward ore-cutter booms, dorsal ore silos)
-------------------------------------------------------------------------------
local function buildMinerGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    -- Chunky armored industrial core
    hull:addBeveledBox({ 0, 0, hL * 0.12 }, { hB * 0.74, hH * 0.64, hL * 0.66 }, 0.12, { ao = 0.88 })

    -- Twin heavy forward mining mandible booms framing the ore intake bay
    hull:addBeveledBox({ hB * 0.62, -hH * 0.06, -hL * 0.56 }, { hB * 0.22, hH * 0.32, hL * 0.46 }, 0.08, {
        ao = 0.90, foreScale = 0.72, mirror = true,
    })
    trim:addHullRibs({ hB * 0.62, -hH * 0.06, -hL * 0.52 }, { hB * 0.25, hH * 0.35, hL * 0.32 }, 3, {
        ao = 0.68, mirror = true,
    })
    -- Glowing yellow-amber floodlights & cutter emitters on boom tips
    glow:addBox({ hB * 0.62, -hH * 0.06, -hL * 1.02 }, { hB * 0.12, hH * 0.14, hL * 0.04 }, { mirror = true })

    -- Armored forward cockpit tucked above the intake bay
    hull:addBeveledBox({ 0, hH * 0.68, -hL * 0.22 }, { hB * 0.44, hH * 0.28, hL * 0.28 }, 0.08, {
        ao = 0.94, foreScale = 0.82,
    })
    glow:addBox({ 0, hH * 0.70, -hL * 0.48 }, { hB * 0.32, hH * 0.10, hL * 0.04 })

    -- Twin dorsal cylindrical ore-hopper silos + dark retaining band collars
    hull:addPrism({ hB * 0.42, hH * 0.68, hL * 0.38 }, L * 0.34, {
        radiusA = hB * 0.28, radiusB = hB * 0.28, sides = 8, axis = "z", ao = 0.86, mirror = true,
    })
    for _, oz in ipairs({ hL * 0.24, hL * 0.52 }) do
        trim:addPrism({ hB * 0.42, hH * 0.68, oz }, L * 0.05, {
            radiusA = hB * 0.31, radiusB = hB * 0.31, sides = 8, axis = "z", ao = 0.68, mirror = true,
        })
    end
    -- Industrial roll-cage gantry bars
    trim:addStrut({ -hB * 0.78, hH * 0.55, -hL * 0.45 }, { -hB * 0.78, hH * 0.55, hL * 0.68 },
        hB * 0.05, { ao = 0.72, mirror = true })

    -- Twin heavy industrial stern thruster pods
    hull:addBeveledBox({ hB * 0.64, -hH * 0.08, hL * 0.72 }, { hB * 0.28, hH * 0.36, hL * 0.22 }, 0.08, {
        ao = 0.80, mirror = true,
    })
    addEngine(engines, trim, glow, hB * 0.64, -hH * 0.08, hL * 0.96, hH * 0.28, hH * 0.34, L * 0.12, true)

    return engines
end

-------------------------------------------------------------------------------
-- 9. TRADER / CARGO FREIGHTER (central spine + 6 modular shipping container pods)
-------------------------------------------------------------------------------
local function buildTraderGeometry(hull, glow, trim, dims, isSmuggler)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    -- Long reinforced central structural spine (dark gunmetal truss core)
    trim:addBeveledBox({ 0, 0, 0 }, { hB * 0.34, hH * 0.44, hL * 0.86 }, 0.08, { ao = 0.78 })

    -- Forward armored command bridge prow + comms antenna
    hull:addBeveledBox({ 0, hH * 0.24, -hL * 0.78 }, { hB * 0.54, hH * 0.42, hL * 0.24 }, 0.10, {
        ao = 0.94, foreScale = 0.78,
    })
    trim:addSensorMast({ hB * 0.26, hH * 0.66, -hL * 0.72 }, hH * 0.48, hB * 0.035, { ao = 0.78 })
    glow:addBox({ 0, hH * 0.32, -hL * 1.00 }, { hB * 0.36, hH * 0.09, hL * 0.04 })

    -- Modular shipping containers strapped along both sides of the spine
    local rows = isSmuggler and { -hL * 0.26, hL * 0.24 } or { -hL * 0.36, hL * 0.04, hL * 0.44 }
    local podHalfZ = isSmuggler and (hL * 0.20) or (hL * 0.16)
    for _, rz in ipairs(rows) do
        hull:addBeveledBox({ hB * 0.66, 0, rz }, { hB * 0.32, hH * 0.44, podHalfZ }, 0.08, {
            ao = 0.90, mirror = true,
        })
        -- Structural clamp straps & corner ribs on dark trim
        trim:addHullRibs({ hB * 0.66, 0, rz }, { hB * 0.35, hH * 0.47, podHalfZ * 0.88 }, 2, {
            ao = 0.68, mirror = true,
        })
    end

    -- Navigation strobe strips on outer cargo frame
    glow:addBox({ hB * 1.00, hH * 0.28, -hL * 0.36 }, { hB * 0.03, hH * 0.05, hL * 0.10 }, { mirror = true })
    glow:addBox({ hB * 1.00, hH * 0.28,  hL * 0.44 }, { hB * 0.03, hH * 0.05, hL * 0.10 }, { mirror = true })

    -- Heavy aft pusher engine bulkhead + dorsal radiator vent
    hull:addBeveledBox({ 0, 0, hL * 0.80 }, { hB * 0.84, hH * 0.56, hL * 0.16 }, 0.09, { ao = 0.82 })
    trim:addVentGrille({ 0, hH * 0.56, hL * 0.80 }, { hB * 0.44, hH * 0.06, hL * 0.10 }, 3, { ao = 0.66 })
    addEngine(engines, trim, glow, hB * 0.52, 0, hL * 0.98, hH * 0.30, hH * 0.36, L * 0.12, true)
    addEngine(engines, trim, glow, 0, -hH * 0.12, hL * 0.98, hH * 0.22, hH * 0.26, L * 0.10, false)

    return engines
end

-------------------------------------------------------------------------------
-- 10. WORKER / ORBITAL UTILITY TUG (compact bumper tug + dorsal beacon mast)
-------------------------------------------------------------------------------
local function buildWorkerGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}

    -- Compact boxy orbital tug chassis
    hull:addBeveledBox({ 0, 0, 0 }, { hB * 0.76, hH * 0.66, hL * 0.66 }, 0.12, { ao = 0.90 })
    -- Reinforced forward pusher bumper bars on dark trim
    trim:addBox({ 0, -hH * 0.16, -hL * 0.78 }, { hB * 0.86, hH * 0.22, hL * 0.14 }, { ao = 0.74 })
    trim:addBox({ hB * 0.56, 0, -hL * 0.66 }, { hB * 0.14, hH * 0.48, hL * 0.14 }, { ao = 0.74, mirror = true })
    trim:addVentGrille({ 0, hH * 0.68, hL * 0.32 }, { hB * 0.38, hH * 0.06, hL * 0.18 }, 3, { ao = 0.68 })
    -- Panoramic work cab window
    glow:addBox({ 0, hH * 0.28, -hL * 0.68 }, { hB * 0.48, hH * 0.18, hL * 0.04 })
    -- Dorsal utility beacon mast
    trim:addPrism({ 0, hH * 0.92, hL * 0.12 }, hH * 0.56, {
        radiusA = hB * 0.08, radiusB = hB * 0.06, sides = 6, axis = "y", ao = 0.80,
    })
    glow:addPrism({ 0, hH * 1.24, hL * 0.12 }, hH * 0.14, {
        radiusA = hB * 0.10, radiusB = hB * 0.10, sides = 6, axis = "y",
    })
    -- Side thruster pods + retaining collar
    hull:addPrism({ hB * 0.92, 0, hL * 0.18 }, L * 0.46, {
        radiusA = hH * 0.30, radiusB = hH * 0.34, sides = 8, axis = "z", ao = 0.82, mirror = true,
    })
    trim:addPrism({ hB * 0.92, 0, hL * 0.18 }, L * 0.12, {
        radiusA = hH * 0.36, radiusB = hH * 0.36, sides = 8, axis = "z", ao = 0.68, mirror = true,
    })
    addEngine(engines, trim, glow, hB * 0.92, 0, hL * 0.68, hH * 0.24, hH * 0.28, L * 0.12, true)
    addEngine(engines, trim, glow, 0, 0, hL * 0.74, hH * 0.24, hH * 0.28, L * 0.12, false)

    return engines
end

-------------------------------------------------------------------------------
-- Dispatchers
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- 10. SCARAB (Twin-Prong Industrial Mining Barge)
-------------------------------------------------------------------------------
local function buildScarabGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    hull:addBeveledBox({ 0, 0, hL * 0.12 }, { hB * 0.42, hH * 0.46, hL * 0.68 }, 0.08, { ao = 0.88 })
    hull:addBeveledBox({ hB * 0.54, -hH * 0.04, -hL * 0.54 }, { hB * 0.16, hH * 0.28, hL * 0.48 }, 0.06, {
        ao = 0.90, foreScale = 0.72, mirror = true,
    })
    trim:addBox({ 0, hH * 0.12, -hL * 0.24 }, { hB * 0.62, hH * 0.08, hL * 0.08 }, { ao = 0.70 })
    glow:addBox({ hB * 0.54, -hH * 0.04, -hL * 1.02 }, { hB * 0.08, hH * 0.12, hL * 0.04 }, { mirror = true })
    trim:addHullRibs({ hB * 0.54, -hH * 0.04, -hL * 0.52 }, { hB * 0.19, hH * 0.31, hL * 0.34 }, 3, { ao = 0.68, mirror = true })
    for _, zOff in ipairs({ -hL * 0.02, hL * 0.40 }) do
        hull:addPrism({ hB * 0.72, 0.0, zOff }, L * 0.18, {
            radiusA = hH * 0.36, radiusB = hH * 0.36, sides = 10, axis = "z", ao = 0.86, mirror = true,
        })
        trim:addHullRibs({ hB * 0.72, 0.0, zOff }, { hH * 0.40, hH * 0.40, L * 0.07 }, 2, { ao = 0.66, mirror = true })
        -- Pylon from the body out to the pod
        trim:addBox({ hB * 0.57, 0.0, zOff }, { hB * 0.17, hH * 0.12, L * 0.06 }, { ao = 0.70, mirror = true })
    end
    hull:addBeveledBox({ 0, hH * 0.68, hL * 0.22 }, { hB * 0.30, hH * 0.28, hL * 0.24 }, 0.07, { ao = 0.92, foreScale = 0.76 })
    glow:addBox({ 0, hH * 0.72, -hL * 0.02 }, { hB * 0.22, hH * 0.08, hL * 0.03 })
    trim:addSensorMast({ hB * 0.16, hH * 0.94, hL * 0.28 }, hH * 0.45, hB * 0.03, { ao = 0.75 })
    addEngine(engines, trim, glow, hB * 0.34,  hH * 0.18, hL * 0.84, hH * 0.20, hH * 0.24, L * 0.12, true)
    addEngine(engines, trim, glow, hB * 0.34, -hH * 0.20, hL * 0.84, hH * 0.20, hH * 0.24, L * 0.12, true)
    return engines
end

-------------------------------------------------------------------------------
-- 11. PHOENIX (Nebula Gas & Solar Harvester — forward ramscoop wings + sails)
-------------------------------------------------------------------------------
local function buildPhoenixGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    hull:addChinedLoft({
        { z = -hL * 0.96, x = hB * 0.14, y = hH * 0.20, ao = 0.92 },
        { z = -hL * 0.38, x = hB * 0.34, y = hH * 0.42, ao = 0.90 },
        { z =  hL * 0.42, x = hB * 0.36, y = hH * 0.40, ao = 0.86 },
        { z =  hL * 0.90, x = hB * 0.26, y = hH * 0.30, ao = 0.78 },
    })
    hull:addWing({
        rootX = hB * 0.28, rootY = 0, rootZ = hL * 0.08,
        span = hB * 0.78, rootChord = L * 0.34, tipChord = L * 0.22,
        rootThick = H * 0.18, tipThick = H * 0.08,
        sweepZ = -hL * 0.42, dihedralY = hH * 0.12, ao = 0.90, mirror = true,
    })
    trim:addBeveledBox({ hB * 1.02, hH * 0.10, -hL * 0.38 }, { hB * 0.14, hH * 0.22, hL * 0.24 }, 0.05, { ao = 0.74, mirror = true })
    glow:addBox({ hB * 1.02, hH * 0.10, -hL * 0.62 }, { hB * 0.10, hH * 0.14, hL * 0.03 }, { mirror = true })
    for _, zOff in ipairs({ hL * 0.12, hL * 0.50 }) do
        hull:addPrism({ hB * 0.52, -hH * 0.08, zOff }, L * 0.16, {
            radiusA = hH * 0.32, radiusB = hH * 0.32, sides = 12, axis = "z", ao = 0.88, mirror = true,
        })
        glow:addBox({ hB * 0.76, -hH * 0.08, zOff }, { hB * 0.02, hH * 0.06, L * 0.12 }, { mirror = true })
    end
    trim:addWing({
        rootX = hB * 0.10, rootY = hH * 0.40, rootZ = hL * 0.34,
        span = hB * 0.48, rootChord = L * 0.30, tipChord = L * 0.18,
        rootThick = H * 0.05, tipThick = H * 0.03,
        sweepZ = hL * 0.12, dihedralY = hH * 0.52, ao = 0.80, mirror = true,
    })
    hull:addWedge({ 0, hH * 0.44, -hL * 0.36 }, { hB * 0.18, hH * 0.16, hL * 0.22 }, "fore", { ao = 0.92 })
    glow:addBox({ 0, hH * 0.46, -hL * 0.54 }, { hB * 0.12, hH * 0.06, hL * 0.04 })
    addEngine(engines, trim, glow, 0, 0, hL * 0.92, hH * 0.24, hH * 0.28, L * 0.12, false)
    addEngine(engines, trim, glow, hB * 0.52, -hH * 0.08, hL * 0.72, hH * 0.16, hH * 0.20, L * 0.10, true)
    return engines
end

-------------------------------------------------------------------------------
-- 12. BEHEMOTH (Modular Container Spine Bulk Freighter)
-------------------------------------------------------------------------------
local function buildBehemothGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    trim:addBox({ 0, -hH * 0.10, 0 }, { hB * 0.22, hH * 0.20, hL * 0.90 }, { ao = 0.72 })
    hull:addBeveledBox({ 0, 0, -hL * 0.88 }, { hB * 0.52, hH * 0.36, hL * 0.14 }, 0.08, { ao = 0.90, foreScale = 0.80 })
    glow:addBox({ 0, hH * 0.04, -hL * 1.02 }, { hB * 0.34, hH * 0.06, hL * 0.02 })
    for _, zOff in ipairs({ -hL * 0.48, -hL * 0.06, hL * 0.36 }) do
        hull:addBeveledBox({ hB * 0.54, 0, zOff }, { hB * 0.30, hH * 0.38, hL * 0.17 }, 0.06, { ao = 0.88, mirror = true })
        trim:addHullRibs({ hB * 0.54, 0, zOff }, { hB * 0.33, hH * 0.41, hL * 0.13 }, 2, { ao = 0.66, mirror = true })
        trim:addBox({ hB * 0.26, 0, zOff }, { hB * 0.12, hH * 0.12, hL * 0.06 }, { ao = 0.68, mirror = true })
    end
    hull:addBeveledBox({ 0, hH * 0.36, hL * 0.72 }, { hB * 0.46, hH * 0.52, hL * 0.20 }, 0.08, { ao = 0.92, foreScale = 0.82 })
    hull:addBeveledBox({ 0, hH * 0.92, hL * 0.74 }, { hB * 0.56, hH * 0.18, hL * 0.14 }, 0.05, { ao = 0.94 })
    glow:addBox({ 0, hH * 0.92, hL * 0.60 }, { hB * 0.44, hH * 0.07, hL * 0.03 })
    addEngine(engines, trim, glow, 0, -hH * 0.04, hL * 0.94, hH * 0.28, hH * 0.34, L * 0.12, false)
    addEngine(engines, trim, glow, hB * 0.50, -hH * 0.04, hL * 0.92, hH * 0.22, hH * 0.26, L * 0.11, true)
    return engines
end

--- Where a hull's bow weapon fires from, by archetype: the tip of its
--- spinal barrel, in its half-lengths ahead of its centre (the lance's
--- glowing focus box, below, at its front face)
ShipModels.BOW_MUZZLE = { bakunawa = 1.09, jormungandr = 1.11 }

-------------------------------------------------------------------------------
-- 12b. BAKUNAWA (Stationary Moon Extractor: anchoring ring around a spinal lance)
-------------------------------------------------------------------------------
local function buildBakunawaGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    -- The heavy body aft: reactor, hold and the anchoring frame
    hull:addBeveledBox({ 0, 0, hL * 0.36 }, { hB * 0.58, hH * 0.62, hL * 0.40 }, 0.08, { ao = 0.90, foreScale = 0.86 })
    trim:addHullRibs({ 0, 0, hL * 0.36 }, { hB * 0.62, hH * 0.66, hL * 0.34 }, 3, { ao = 0.66 })
    -- The spinal lance: a long barrel out to the bow, with focusing collars
    trim:addPrism({ 0, 0, -hL * 0.30 }, L * 0.78, {
        radiusA = hB * 0.16, radiusB = hB * 0.24, sides = 8, axis = "z", ao = 0.76,
    })
    for i, zOff in ipairs({ -hL * 0.92, -hL * 0.62, -hL * 0.32 }) do
        local r = hB * (0.30 + 0.06 * i)
        hull:addTorus({ 0, 0, zOff }, r, hB * 0.06, { axis = "z", majorSegs = 20, minorSegs = 6, ao = 0.86 })
        glow:addTorus({ 0, 0, zOff }, r * 0.82, hB * 0.02, { axis = "z", majorSegs = 20, minorSegs = 4 })
    end
    glow:addBox({ 0, 0, -hL * 1.06 }, { hB * 0.10, hB * 0.10, hL * 0.03 })
    -- The anchoring ring and its four clamps
    hull:addTorus({ 0, 0, hL * 0.04 }, hB * 0.96, hB * 0.10, { axis = "z", majorSegs = 28, minorSegs = 8, ao = 0.88 })
    glow:addTorus({ 0, 0, hL * 0.04 }, hB * 0.86, hB * 0.03, { axis = "z", majorSegs = 28, minorSegs = 6 })
    trim:addBox({ 0, 0, hL * 0.04 }, { hB * 0.92, hH * 0.07, hL * 0.06 }, { ao = 0.72 })
    trim:addBox({ 0, 0, hL * 0.04 }, { hB * 0.07, hB * 0.92, hL * 0.06 }, { ao = 0.72 })
    trim:addBeveledBox({ hB * 1.02, 0, hL * 0.10 }, { hB * 0.10, hH * 0.22, hL * 0.16 }, 0.04, { ao = 0.74, mirror = true })
    -- Bridge on the back of the body
    hull:addBeveledBox({ 0, hH * 0.78, hL * 0.58 }, { hB * 0.30, hH * 0.22, hL * 0.14 }, 0.05, { ao = 0.94 })
    glow:addBox({ 0, hH * 0.80, hL * 0.44 }, { hB * 0.24, hH * 0.06, hL * 0.02 })
    addEngine(engines, trim, glow, hB * 0.36, 0, hL * 0.84, hH * 0.24, hH * 0.30, L * 0.10, true)
    addEngine(engines, trim, glow, 0, -hH * 0.20, hL * 0.82, hH * 0.20, hH * 0.24, L * 0.09, false)
    return engines
end

-------------------------------------------------------------------------------
-- 12c. JORMUNGANDR (Planet Extractor: the Bakunawa grown long, twin anchoring
-- rings, a segmented reactor spine and a lance with five focusing collars)
-------------------------------------------------------------------------------
local function buildJormungandrGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    -- The spine: segments of reactor and hold, aft of the rings
    for i, z in ipairs({ hL * 0.18, hL * 0.42, hL * 0.66 }) do
        local k = 1.0 - 0.08 * i
        hull:addBeveledBox({ 0, 0, z }, { hB * 0.52 * k, hH * 0.58 * k, hL * 0.11 }, 0.08, { ao = 0.90, foreScale = 0.9 })
        glow:addBox({ 0, hH * 0.60 * k, z }, { hB * 0.30 * k, hH * 0.03, hL * 0.06 })
    end
    trim:addHullRibs({ 0, 0, hL * 0.42 }, { hB * 0.56, hH * 0.62, hL * 0.34 }, 5, { ao = 0.66 })
    -- Side holds, slung either side of the spine
    hull:addBeveledBox({ hB * 0.78, -hH * 0.12, hL * 0.44 }, { hB * 0.20, hH * 0.34, hL * 0.30 }, 0.05, { ao = 0.86, mirror = true })
    trim:addBox({ hB * 0.62, -hH * 0.12, hL * 0.44 }, { hB * 0.06, hH * 0.10, hL * 0.26 }, { ao = 0.72, mirror = true })
    -- The lance: longer and heavier than a Bakunawa's, five collars
    trim:addPrism({ 0, 0, -hL * 0.34 }, L * 0.82, {
        radiusA = hB * 0.18, radiusB = hB * 0.28, sides = 10, axis = "z", ao = 0.76,
    })
    for i, zOff in ipairs({ -hL * 0.96, -hL * 0.78, -hL * 0.60, -hL * 0.42, -hL * 0.24 }) do
        local r = hB * (0.28 + 0.05 * i)
        hull:addTorus({ 0, 0, zOff }, r, hB * 0.05, { axis = "z", majorSegs = 20, minorSegs = 6, ao = 0.86 })
        glow:addTorus({ 0, 0, zOff }, r * 0.82, hB * 0.018, { axis = "z", majorSegs = 20, minorSegs = 4 })
    end
    glow:addBox({ 0, 0, -hL * 1.08 }, { hB * 0.12, hB * 0.12, hL * 0.03 })
    -- Twin anchoring rings, braced
    for _, z in ipairs({ -hL * 0.06, hL * 0.06 }) do
        hull:addTorus({ 0, 0, z }, hB * 1.0, hB * 0.09, { axis = "z", majorSegs = 32, minorSegs = 8, ao = 0.88 })
        glow:addTorus({ 0, 0, z }, hB * 0.90, hB * 0.025, { axis = "z", majorSegs = 32, minorSegs = 6 })
    end
    trim:addBox({ 0, 0, 0 }, { hB * 0.96, hH * 0.07, hL * 0.10 }, { ao = 0.72 })
    trim:addBox({ 0, 0, 0 }, { hB * 0.07, hB * 0.96, hL * 0.10 }, { ao = 0.72 })
    trim:addBeveledBox({ hB * 1.06, 0, 0 }, { hB * 0.10, hH * 0.26, hL * 0.14 }, 0.04, { ao = 0.74, mirror = true })
    -- Bridge high on the aft spine
    hull:addBeveledBox({ 0, hH * 0.82, hL * 0.70 }, { hB * 0.28, hH * 0.22, hL * 0.10 }, 0.05, { ao = 0.94 })
    glow:addBox({ 0, hH * 0.84, hL * 0.60 }, { hB * 0.22, hH * 0.06, hL * 0.02 })
    addEngine(engines, trim, glow, hB * 0.40, 0, hL * 0.84, hH * 0.26, hH * 0.32, L * 0.09, true)
    addEngine(engines, trim, glow, 0, -hH * 0.22, hL * 0.82, hH * 0.22, hH * 0.26, L * 0.08, false)
    return engines
end

-------------------------------------------------------------------------------
-- 13. WRAITH (Stealth Blockade Runner / Smuggler — razor delta dart)
-------------------------------------------------------------------------------
local function buildWraithGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    hull:addChinedLoft({
        { z = -hL * 1.08, x = hB * 0.06, y = hH * 0.10, ao = 0.92 },
        { z = -hL * 0.52, x = hB * 0.38, y = hH * 0.34, ao = 0.90 },
        { z =  hL * 0.10, x = hB * 0.68, y = hH * 0.46, ao = 0.86 },
        { z =  hL * 0.78, x = hB * 0.50, y = hH * 0.36, ao = 0.78 },
    })
    hull:addWing({
        rootX = hB * 0.36, rootY = -hH * 0.04, rootZ = -hL * 0.06,
        span = hB * 0.72, rootChord = L * 0.56, tipChord = L * 0.14,
        rootThick = H * 0.18, tipThick = H * 0.04,
        sweepZ = hL * 0.32, dihedralY = -hH * 0.16, ao = 0.88, mirror = true,
    })
    trim:addWedge({ 0, hH * 0.42, -hL * 0.22 }, { hB * 0.22, hH * 0.18, hL * 0.26 }, "fore", { ao = 0.70 })
    glow:addBox({ 0, hH * 0.44, -hL * 0.32 }, { hB * 0.16, hH * 0.05, hL * 0.06 })
    trim:addBeveledBox({ hB * 0.62, hH * 0.06, hL * 0.44 }, { hB * 0.14, hH * 0.26, hL * 0.44 }, 0.05, {
        ao = 0.74, foreScale = 0.62, mirror = true,
    })
    glow:addBox({ hB * 0.76, hH * 0.06, hL * 0.36 }, { hB * 0.02, hH * 0.06, hL * 0.28 }, { mirror = true })
    hull:addBox({ hB * 0.46, hH * 0.46, hL * 0.56 }, { hB * 0.04, hH * 0.36, hL * 0.22 }, {
        ao = 0.84, foreScaleY = 0.45, mirror = true,
    })
    addEngine(engines, trim, glow, hB * 0.62, hH * 0.06, hL * 0.90, hH * 0.24, hH * 0.28, L * 0.12, true)
    addEngine(engines, trim, glow, 0, 0, hL * 0.84, hH * 0.18, hH * 0.22, L * 0.10, false)
    return engines
end

-------------------------------------------------------------------------------
-- 14. SPHINX (Ring-Drive Recon & Salvage Corvette)
-------------------------------------------------------------------------------
local function buildSphinxGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    hull:addChinedLoft({
        { z = -hL * 1.04, x = hB * 0.10, y = hH * 0.12, ao = 0.94 },
        { z = -hL * 0.50, x = hB * 0.34, y = hH * 0.30, ao = 0.92 },
        { z =  hL * 0.16, x = hB * 0.42, y = hH * 0.34, ao = 0.88 },
        { z =  hL * 0.84, x = hB * 0.28, y = hH * 0.24, ao = 0.80 },
    })
    hull:addTorus({ 0, 0, hL * 0.26 }, hB * 0.82, hB * 0.11, {
        axis = "z", majorSegs = 24, minorSegs = 8, ao = 0.90,
    })
    glow:addTorus({ 0, 0, hL * 0.26 }, hB * 0.72, hB * 0.035, {
        axis = "z", majorSegs = 24, minorSegs = 6,
    })
    trim:addBox({ 0, 0, hL * 0.26 }, { hB * 0.78, hH * 0.06, hL * 0.07 }, { ao = 0.72 })
    trim:addBox({ 0, 0, hL * 0.26 }, { hB * 0.06, hB * 0.78, hL * 0.07 }, { ao = 0.72 })
    trim:addStrut({ hB * 0.32, hH * 0.10, -hL * 0.30 }, { hB * 0.68, hH * 0.30, -hL * 0.42 }, 0.05, { ao = 0.72 })
    trim:addDish({ hB * 0.72, hH * 0.32, -hL * 0.46 }, hB * 0.24, hB * 0.10, { axis = "-z", segs = 12, ao = 0.84 })
    trim:addStrut({ hB * 0.72, hH * 0.32, -hL * 0.46 }, { hB * 0.72, hH * 0.32, -hL * 0.55 }, 0.015, { ao = 0.72 })
    glow:addBox({ hB * 0.72, hH * 0.32, -hL * 0.56 }, { 0.04, 0.04, 0.04 })
    glow:addWedge({ 0, hH * 0.34, -hL * 0.44 }, { hB * 0.16, hH * 0.12, hL * 0.18 }, "fore")
    trim:addPrism({ -hB * 0.36, -hH * 0.06, -hL * 0.58 }, L * 0.36, {
        radiusA = 0.05, radiusB = 0.08, sides = 6, axis = "z", ao = 0.74,
    })
    addEngine(engines, trim, glow, 0, 0, hL * 0.88, hH * 0.20, hH * 0.25, L * 0.12, false)
    return engines
end

-------------------------------------------------------------------------------
-- 15. BASILISK (Twin-Boom Railgun Sniper Destroyer)
-------------------------------------------------------------------------------
local function buildBasiliskGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    hull:addChinedLoft({
        { z = -hL * 0.15, x = hB * 0.62, y = hH * 0.48, ao = 0.90 },
        { z =  hL * 0.42, x = hB * 0.76, y = hH * 0.56, ao = 0.88 },
        { z =  hL * 0.92, x = hB * 0.52, y = hH * 0.42, ao = 0.78 },
    })
    hull:addBeveledBox({ hB * 0.28, 0, -hL * 0.42 }, { hB * 0.15, hH * 0.24, hL * 0.62 }, 0.05, {
        ao = 0.92, foreScale = 0.74, mirror = true,
    })
    for _, zOff in ipairs({ -hL * 0.88, -hL * 0.64, -hL * 0.40, -hL * 0.18 }) do
        trim:addBox({ 0, -hH * 0.16, zOff }, { hB * 0.24, hH * 0.06, hL * 0.04 }, { ao = 0.70 })
        glow:addBox({ hB * 0.12, 0, zOff }, { hB * 0.025, hH * 0.14, hL * 0.06 }, { mirror = true })
    end
    hull:addBeveledBox({ 0, hH * 0.66, hL * 0.36 }, { hB * 0.32, hH * 0.24, hL * 0.24 }, 0.06, { ao = 0.94, foreScale = 0.72 })
    glow:addBox({ 0, hH * 0.68, hL * 0.12 }, { hB * 0.22, hH * 0.07, hL * 0.03 })
    hull:addWing({
        rootX = hB * 0.68, rootY = 0, rootZ = hL * 0.52,
        span = hB * 0.52, rootChord = L * 0.26, tipChord = L * 0.12,
        rootThick = H * 0.16, tipThick = H * 0.05,
        sweepZ = hL * 0.18, dihedralY = -hH * 0.14, ao = 0.86, mirror = true,
    })
    addEngine(engines, trim, glow, hB * 0.34, 0, hL * 0.94, hH * 0.24, hH * 0.28, L * 0.12, true)
    return engines
end

-------------------------------------------------------------------------------
-- 16. MINOTAUR (Heavy Twin-Hull Armored Catamaran Brawler)
-------------------------------------------------------------------------------
local function buildMinotaurGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    hull:addBeveledBox({ hB * 0.66, 0, hL * 0.10 }, { hB * 0.28, hH * 0.42, hL * 0.74 }, 0.07, {
        ao = 0.90, foreScale = 0.84, mirror = true,
    })
    hull:addWedge({ hB * 0.66, -hH * 0.04, -hL * 0.80 }, { hB * 0.24, hH * 0.34, hL * 0.20 }, "fore", {
        ao = 0.94, mirror = true,
    })
    trim:addHullRibs({ hB * 0.66, 0, hL * 0.08 }, { hB * 0.31, hH * 0.45, hL * 0.52 }, 4, { ao = 0.68, mirror = true })
    hull:addBeveledBox({ 0, hH * 0.16, hL * 0.24 }, { hB * 0.44, hH * 0.30, hL * 0.38 }, 0.07, { ao = 0.92, foreScale = 0.82 })
    trim:addVentGrille({ 0, hH * 0.47, hL * 0.38 }, { hB * 0.28, hH * 0.05, hL * 0.18 }, 4, { ao = 0.66 })
    trim:addBox({ 0, -hH * 0.10, -hL * 0.34 }, { hB * 0.44, hH * 0.10, hL * 0.08 }, { ao = 0.70 })
    glow:addBox({ 0, hH * 0.22, -hL * 0.14 }, { hB * 0.28, hH * 0.08, hL * 0.03 })
    glow:addBox({ hB * 0.96, 0, -hL * 0.06 }, { hB * 0.03, hH * 0.06, hL * 0.34 }, { mirror = true })
    addEngine(engines, trim, glow, hB * 0.66,  hH * 0.16, hL * 0.88, hH * 0.18, hH * 0.22, L * 0.12, true)
    addEngine(engines, trim, glow, hB * 0.66, -hH * 0.16, hL * 0.88, hH * 0.18, hH * 0.22, L * 0.12, true)
    return engines
end

-------------------------------------------------------------------------------
-- 17. TITAN (Flat-Top Dual-Runway Command Carrier)
-------------------------------------------------------------------------------
local function buildTitanGeometry(hull, glow, trim, dims)
    local L, B, H = dims.length, dims.beam, dims.height
    local hL, hB, hH = L * 0.5, B * 0.5, H * 0.5
    local engines = {}
    hull:addBeveledBox({ 0, -hH * 0.08, 0 }, { hB * 0.84, hH * 0.34, hL * 0.92 }, 0.10, { ao = 0.90, foreScale = 0.78 })
    hull:addBeveledBox({ 0, -hH * 0.44, hL * 0.10 }, { hB * 0.52, hH * 0.26, hL * 0.74 }, 0.08, { ao = 0.82, foreScale = 0.76 })
    trim:addBox({ -hB * 0.26, hH * 0.26, -hL * 0.04 }, { hB * 0.24, hH * 0.04, hL * 0.78 }, { ao = 0.64 })
    glow:addBox({ -hB * 0.48, hH * 0.29, -hL * 0.04 }, { hB * 0.02, hH * 0.03, hL * 0.74 })
    glow:addBox({ -hB * 0.04, hH * 0.29, -hL * 0.04 }, { hB * 0.02, hH * 0.03, hL * 0.74 })
    hull:addBeveledBox({ hB * 0.54, hH * 0.54, hL * 0.24 }, { hB * 0.22, hH * 0.36, hL * 0.36 }, 0.07, { ao = 0.94, foreScale = 0.80 })
    hull:addBeveledBox({ hB * 0.54, hH * 0.94, hL * 0.28 }, { hB * 0.26, hH * 0.14, hL * 0.20 }, 0.05, { ao = 0.95 })
    glow:addBox({ hB * 0.54, hH * 0.94, hL * 0.08 }, { hB * 0.18, hH * 0.06, hL * 0.03 })
    trim:addSensorMast({ hB * 0.58, hH * 1.08, hL * 0.32 }, hH * 0.55, hB * 0.035, { ao = 0.78 })
    trim:addBeveledBox({ hB * 0.94, -hH * 0.06, hL * 0.16 }, { hB * 0.14, hH * 0.20, hL * 0.54 }, 0.05, { ao = 0.74, mirror = true })
    addEngine(engines, trim, glow, hB * 0.28, -hH * 0.14, hL * 0.94, hH * 0.24, hH * 0.30, L * 0.12, true)
    addEngine(engines, trim, glow, hB * 0.66, -hH * 0.10, hL * 0.92, hH * 0.20, hH * 0.24, L * 0.11, true)
    return engines
end

--- Build hull + glow (+ optional dark trim) geometry into existing MeshBuilders
--- for any named archetype (called by `CapitalHullGenerator` as well as
--- standalone ship builders).
---@param archetype string
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param dims table { length, beam, height }
---@param rng RNG|nil
---@param trim MeshBuilder|nil
---@return table[] engines
function ShipModels.emitArchetype(archetype, hull, glow, dims, rng, trim)
    local t = trim or hull
    if archetype == "solo" or archetype == "fighter" then
        return buildSoloGeometry(hull, glow, t, dims, rng)
    elseif archetype == "pirateScout" then
        return buildPirateGeometry(hull, glow, t, dims, true)
    elseif archetype == "pirate" then
        return buildPirateGeometry(hull, glow, t, dims, false)
    elseif archetype == "security" then
        return buildSecurityGeometry(hull, glow, t, dims)
    elseif archetype == "drone" then
        return buildDroneGeometry(hull, glow, t, dims)
    elseif archetype == "defensePlatform" then
        return buildDefensePlatformGeometry(hull, glow, t, dims)
    elseif archetype == "compact" or archetype == "medium" or archetype == "large" or archetype == "capital" then
        return buildWarshipGeometry(hull, glow, t, dims, archetype)
    elseif archetype == "miner" or archetype == "pirateMiner" or archetype == "hiredMiner" or archetype == "hiredHarvester" then
        return buildMinerGeometry(hull, glow, t, dims)
    elseif archetype == "trader" or archetype == "hiredTrader" then
        return buildTraderGeometry(hull, glow, t, dims, false)
    elseif archetype == "pirateMerchant" or archetype == "blockadeRunner" then
        return buildTraderGeometry(hull, glow, t, dims, true)
    elseif archetype == "worker" or archetype == "hiredWorker" then
        return buildWorkerGeometry(hull, glow, t, dims)
    elseif archetype == "scarab" then
        return buildScarabGeometry(hull, glow, t, dims)
    elseif archetype == "phoenix" then
        return buildPhoenixGeometry(hull, glow, t, dims)
    elseif archetype == "behemoth" then
        return buildBehemothGeometry(hull, glow, t, dims)
    elseif archetype == "bakunawa" then
        return buildBakunawaGeometry(hull, glow, t, dims)
    elseif archetype == "jormungandr" then
        return buildJormungandrGeometry(hull, glow, t, dims)
    elseif archetype == "wraith" then
        return buildWraithGeometry(hull, glow, t, dims)
    elseif archetype == "sphinx" then
        return buildSphinxGeometry(hull, glow, t, dims)
    elseif archetype == "basilisk" then
        return buildBasiliskGeometry(hull, glow, t, dims)
    elseif archetype == "minotaur" then
        return buildMinotaurGeometry(hull, glow, t, dims)
    elseif archetype == "titan" then
        return buildTitanGeometry(hull, glow, t, dims)
    else
        -- Default armed gunship / mercenary / small hull
        return buildSmallGunshipGeometry(hull, glow, t, dims, rng)
    end
end

--- Build materials for a ship's `{ hull, glow, trim }` set given archetype & faction.
--- `hullNumber` (0..1, from the ship's seed) picks the number painted on its
--- flanks (metal.glsl: a paint phase of 1 or more).
---@param archetype string
---@param faction string|nil
---@param customMaterial MaterialInstance|nil
---@param hullNumber number|nil
---@return MaterialInstance hull
---@return MaterialInstance glow
---@return table palette
---@return MaterialInstance trim
function ShipModels.materialsFor(archetype, faction, customMaterial, hullNumber)
    local pal = paletteFor(archetype, faction)
    local hullTex = ARCHETYPE_TEX[archetype] or pal.hullTex or "01"
    local trimTex = pal.trimTex or (hullTex == "03" and "01" or "03")
    local hullMat = customMaterial
        or MeshBuilder.metalMaterial(pal.paint, { 0.22, 2.4, 0.35, 1.0 + (hullNumber or 0.12) }, hullTex)
    -- Canopies, visors and nav lights: lit, not lamps (at full strength they
    -- outshine the hull and bloom over it)
    local glowMat = MeshBuilder.emissiveMaterial(pal.glow[1], pal.glow[2], pal.glow[3], GLOW_INTENSITY)
    local trimMat = MeshBuilder.trimMaterial(trimTex)
    return hullMat, glowMat, pal, trimMat
end

--- The most lamps one ship gets (`ShipModels.lampsOf`)
local MAX_LAMPS = 4

--- Where a ship's glowing parts (canopy, visors, nav lights) light the hull
--- round them: the glow builder's tracked parts (`MeshBuilder:trackParts`),
--- leaving out the rings in the nozzles (the engines light those), the
--- biggest first, at most MAX_LAMPS. In the engines' space (`z = -zMesh`,
--- as `toWorldScaled` takes it), each `{ x, y, z, size, r, g, b }`.
---@param glow MeshBuilder tracking since before the geometry was emitted
---@param engines table[] the emitted engines
---@param archetype string
---@param faction string|nil
---@return table[]
function ShipModels.lampsOf(glow, engines, archetype, faction)
    local pal = paletteFor(archetype, faction)
    local parts = glow:takeParts()
    local lamps = {}
    for _, part in ipairs(parts) do
        local nozzle = false
        for _, e in ipairs(engines) do
            local dx, dy, dz = part.x - e.x, part.y - e.y, part.z + e.z
            if dx * dx + dy * dy + dz * dz < (e.radius * 2.0) ^ 2 then nozzle = true break end
        end
        if not nozzle and part.size > 0 then
            lamps[#lamps + 1] = {
                x = part.x, y = part.y, z = -part.z, size = part.size,
                r = pal.glow[1], g = pal.glow[2], b = pal.glow[3],
            }
        end
    end
    table.sort(lamps, function(a, b) return a.size > b.size end)
    for i = #lamps, MAX_LAMPS + 1, -1 do lamps[i] = nil end
    return lamps
end

--- Recommended default dimensions for each ship archetype.
function ShipModels.defaultDimensions(archetype)
    if archetype == "solo" or archetype == "fighter" or archetype == "pirateScout" then
        return { length = 4.4, beam = 2.0, height = 1.0 }
    elseif archetype == "drone" then
        return { length = 3.6, beam = 2.4, height = 1.1 }
    elseif archetype == "defensePlatform" then
        return { length = 4.6, beam = 4.6, height = 2.0 }
    elseif archetype == "worker" or archetype == "hiredWorker" then
        return { length = 3.8, beam = 2.2, height = 1.4 }
    elseif archetype == "miner" or archetype == "pirateMiner" or archetype == "hiredMiner" or archetype == "hiredHarvester" then
        return { length = 5.2, beam = 2.8, height = 1.6 }
    elseif archetype == "trader" or archetype == "hiredTrader" or archetype == "pirateMerchant" or archetype == "blockadeRunner" then
        return { length = 6.2, beam = 2.4, height = 1.5 }
    elseif archetype == "compact" then
        return { length = 5.2, beam = 2.2, height = 1.35 }
    elseif archetype == "medium" then
        return { length = 5.4, beam = 2.3, height = 1.45 }
    elseif archetype == "large" then
        return { length = 5.6, beam = 2.5, height = 1.55 }
    elseif archetype == "capital" then
        return { length = 5.8, beam = 2.4, height = 1.55 }
    elseif archetype == "scarab" then
        return { length = 5.4, beam = 3.0, height = 1.65 }
    elseif archetype == "phoenix" then
        return { length = 5.2, beam = 3.6, height = 1.50 }
    elseif archetype == "behemoth" then
        return { length = 6.6, beam = 2.8, height = 1.65 }
    elseif archetype == "bakunawa" then
        return { length = 7.0, beam = 3.0, height = 1.80 }
    elseif archetype == "jormungandr" then
        return { length = 9.0, beam = 3.4, height = 2.00 }
    elseif archetype == "wraith" then
        return { length = 5.0, beam = 3.2, height = 0.95 }
    elseif archetype == "sphinx" then
        return { length = 5.2, beam = 2.8, height = 1.80 }
    elseif archetype == "basilisk" then
        return { length = 6.8, beam = 2.5, height = 1.35 }
    elseif archetype == "minotaur" then
        return { length = 5.4, beam = 3.4, height = 1.50 }
    elseif archetype == "titan" then
        return { length = 6.6, beam = 3.6, height = 1.65 }
    end
    return { length = 5.0, beam = 2.2, height = 1.3 }
end

--- Build a complete standalone ship model (`{ mesh, meshes, engines, dimensions }`).
---@param seed GameSeed
---@param archetype string
---@param opts table|nil { faction?, dimensions?, material? }
---@return GeneratedShipGeometry
function ShipModels.build(seed, archetype, opts)
    opts = opts or {}
    local rng = RNG.Create(seed or 1)
    local dims = opts.dimensions or ShipModels.defaultDimensions(archetype)
    local hull = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local trim = MeshBuilder.new()
    glow:trackParts()
    local engines = ShipModels.emitArchetype(archetype, hull, glow, dims, rng, trim)
    local lamps = ShipModels.lampsOf(glow, engines, archetype, opts.faction)
    local hullMesh = hull:getMesh()
    local hullMat, glowMat, _, trimMat = ShipModels.materialsFor(archetype, opts.faction, opts.material,
        rng:getUniform())
    local meshes = MeshBuilder.assemble({
        { mesh = hullMesh, material = hullMat },
        { mesh = trim,     material = trimMat },
        { mesh = glow,     material = glowMat },
    })
    return {
        mesh = hullMesh,
        meshes = meshes,
        engines = engines,
        lamps = lamps,
        dimensions = dims,
    }
end

return ShipModels
