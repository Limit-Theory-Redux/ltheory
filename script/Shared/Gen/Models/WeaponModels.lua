--- Placeholder 3D turret & mounted-tool models for all weapons and ship tools.
---
--- Coordinate convention (matching WeaponSystem:directionToAngles + Quat.FromEuler):
---   -Z = barrel aiming direction (forward)
---   +Y = dorsal / away from hull surface
---   +X = starboard
---
--- Turret extents sit around [-1, 1] in X/Y with barrels extending forward
--- toward -Z (-1.4 .. -2.9) so they scale naturally with `weapon.turretScale`
--- and aim cleanly toward their tracked targets.
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")

local WeaponModels = {}

-- Cache built MeshWithMaterial[] sets by visual signature so identical turrets
-- share vertex buffers and material instances across the whole star system.
---@type table<string, { meshes: MeshWithMaterial[], bodyMesh: Mesh }>
local modelCache = {}

---@param v number|nil
---@return integer
local function roundColor(v)
    return math.floor((v or 0) * 20 + 0.5)
end

--- Add a standard armored octagonal turret ring base & swivel yoke.
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param radius number
---@param height number
---@param isMk2 boolean
local function addTurretBase(hull, glow, trim, radius, height, isMk2)
    -- Armored mounting ring collar sitting flush on hull pad (dark gunmetal trim)
    trim:addPrism({ 0, -height * 0.62, 0 }, height * 0.42, {
        radiusA = radius * 1.08,
        radiusB = radius * 0.96,
        sides = 8,
        axis = "y",
        ao = 0.70,
    })
    -- 4 perimeter anchor lug bolts on base collar
    for i = 0, 3 do
        local ang = i * (math.pi * 0.5) + math.pi * 0.25
        trim:addBox({ math.cos(ang) * radius * 0.96, -height * 0.60, math.sin(ang) * radius * 0.96 },
            { radius * 0.14, height * 0.20, radius * 0.14 }, { ao = 0.66, yaw = -ang })
    end
    -- Upper rotating turret ring
    hull:addPrism({ 0, -height * 0.25, 0 }, height * 0.34, {
        radiusA = radius * 0.90,
        radiusB = radius * 0.84,
        sides = 8,
        axis = "y",
        ao = 0.84,
    })
    -- Mk II collar highlight band
    if isMk2 then
        glow:addPrism({ 0, -height * 0.22, 0 }, height * 0.08, {
            radiusA = radius * 0.93,
            radiusB = radius * 0.93,
            sides = 8,
            axis = "y",
        })
    end
end

--- 1. Focused Optical Laser Turret (twin crystal lenses + cooling fins)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildLaser(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.85, 0.72, isMk2)
    -- Sloped armored emitter housing
    hull:addBeveledBox({ 0, 0.22, 0.10 }, { 0.62, 0.42, 0.78 }, 0.14, { ao = 0.92, foreScale = 0.82 })
    -- Side heatsink fins & aft radiator louvers
    for i = 0, 2 do
        local z = -0.18 + i * 0.28
        trim:addBox({ 0.68, 0.22, z }, { 0.14, 0.28, 0.06 }, { ao = 0.74, mirror = true })
    end
    trim:addVentGrille({ 0, 0.62, 0.46 }, { 0.34, 0.06, 0.24 }, 3, { ao = 0.68 })
    -- Twin focusing barrels along -Z + recoil collar bands
    trim:addPrism({ 0.26, 0.20, -1.18 }, 1.45, {
        radiusA = 0.12, radiusB = 0.17, sides = 8, axis = "z", ao = 0.80, mirror = true,
    })
    trim:addPrism({ 0.26, 0.20, -0.82 }, 0.22, {
        radiusA = 0.19, radiusB = 0.19, sides = 8, axis = "z", ao = 0.68, mirror = true,
    })
    -- Optical lens collar shrouds
    hull:addPrism({ 0.26, 0.20, -1.78 }, 0.22, {
        radiusA = 0.16, radiusB = 0.15, sides = 8, axis = "z", ao = 0.80, mirror = true,
    })
    if isMk2 then
        hull:addBox({ 0, 0.68, 0.05 }, { 0.22, 0.12, 0.52 }, { ao = 0.95, foreScale = 0.7 })
    end
    -- Glowing wavelength emitter cores & dorsal conduit strip
    glow:addPrism({ 0.26, 0.20, -1.92 }, 0.14, {
        radiusA = 0.09, radiusB = 0.11, sides = 8, axis = "z", mirror = true,
    })
    glow:addBox({ 0, 0.64, -0.12 }, { 0.10, 0.05, 0.44 })
end

--- 2. Point-Defense Laser Bolt Turret (compact dome + quad rapid-fire micro-barrels)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildLaserBolt(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.78, 0.65, isMk2)
    -- Compact faceted gun dome
    hull:addPrism({ 0, 0.18, 0.02 }, 0.62, {
        radiusA = 0.70, radiusB = 0.54, sides = 8, axis = "y", ao = 0.92,
    })
    trim:addBox({ 0, 0.22, 0.45 }, { 0.38, 0.24, 0.30 }, { ao = 0.76 })
    -- Quad rapid-cycling micro-barrels + barrel stabilizer collar
    local offsets = {
        { 0.24, 0.30 },
        { 0.24, 0.06 },
    }
    for _, o in ipairs(offsets) do
        trim:addPrism({ o[1], o[2], -0.95 }, 1.15, {
            radiusA = 0.065, radiusB = 0.085, sides = 6, axis = "z", ao = 0.78, mirror = true,
        })
        glow:addPrism({ o[1], o[2], -1.55 }, 0.10, {
            radiusA = 0.055, radiusB = 0.06, sides = 6, axis = "z", mirror = true,
        })
    end
    trim:addBox({ 0.24, 0.18, -0.92 }, { 0.10, 0.20, 0.10 }, { ao = 0.70, mirror = true })
    -- Sensor tracker eye on top
    hull:addBox({ 0, 0.58, -0.10 }, { 0.20, 0.12, 0.22 }, { ao = 0.90 })
    glow:addBox({ 0, 0.58, -0.23 }, { 0.13, 0.06, 0.04 })
end

--- 3. Plasma Repeater Turret (armored cowl + twin wide-bore barrels + magnetic rings)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildPlasma(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.96, 0.76, isMk2)
    -- Heavy beveled plasma breech & cowl
    hull:addBeveledBox({ 0, 0.28, 0.16 }, { 0.78, 0.50, 0.86 }, 0.18, { ao = 0.90, foreScale = 0.85 })
    trim:addVentGrille({ 0, 0.78, 0.32 }, { 0.42, 0.06, 0.32 }, 3, { ao = 0.68 })
    -- Twin heavy plasma accelerator tubes
    trim:addPrism({ 0.34, 0.26, -1.08 }, 1.28, {
        radiusA = 0.19, radiusB = 0.23, sides = 8, axis = "z", ao = 0.78, mirror = true,
    })
    -- Magnetic containment rings along each barrel
    for _, rz in ipairs({ -0.82, -1.24, -1.58 }) do
        hull:addPrism({ 0.34, 0.26, rz }, 0.10, {
            radiusA = 0.25, radiusB = 0.25, sides = 8, axis = "z", ao = 0.84, mirror = true,
        })
    end
    -- Rear plasma core drum + pressure collar
    trim:addPrism({ 0, 0.30, 0.98 }, 0.42, {
        radiusA = 0.38, radiusB = 0.32, sides = 8, axis = "z", ao = 0.74,
    })
    if isMk2 then
        hull:addWedge({ 0, 0.84, -0.02 }, { 0.46, 0.14, 0.48 }, "fore", { ao = 0.96 })
    end
    -- Glowing plasma accelerator strips & muzzle glow
    glow:addBox({ 0.34, 0.48, -1.10 }, { 0.07, 0.05, 0.52 }, { mirror = true })
    glow:addPrism({ 0.34, 0.26, -1.75 }, 0.10, {
        radiusA = 0.14, radiusB = 0.16, sides = 8, axis = "z", mirror = true,
    })
end

--- 4. Flak Cannon (rugged AA mount + twin ribbed barrels + muzzle brakes + ammo drums)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildFlak(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.90, 0.70, isMk2)
    -- Rugged boxy AA breech + armored cheek plates
    hull:addBox({ 0, 0.24, 0.12 }, { 0.58, 0.42, 0.68 }, { ao = 0.88, foreScaleX = 0.90 })
    -- Side drum magazines (dark gunmetal drums + feed chutes)
    trim:addPrism({ 0.72, 0.22, 0.16 }, 0.32, {
        radiusA = 0.34, radiusB = 0.34, sides = 10, axis = "x", ao = 0.74, mirror = true,
    })
    trim:addBox({ 0.62, 0.24, 0.16 }, { 0.12, 0.18, 0.22 }, { ao = 0.66, mirror = true })
    -- Twin thick autocannon barrels + recoil jackets + flared muzzle brakes
    trim:addPrism({ 0.26, 0.28, -1.02 }, 1.25, {
        radiusA = 0.11, radiusB = 0.14, sides = 8, axis = "z", ao = 0.78, mirror = true,
    })
    hull:addPrism({ 0.26, 0.28, -0.68 }, 0.42, {
        radiusA = 0.17, radiusB = 0.18, sides = 8, axis = "z", ao = 0.84, mirror = true,
    })
    trim:addPrism({ 0.26, 0.28, -1.72 }, 0.26, {
        radiusA = 0.18, radiusB = 0.13, sides = 8, axis = "z", ao = 0.68, mirror = true,
    })
    -- Targeting radar vane on top
    trim:addBox({ 0, 0.78, 0.26 }, { 0.38, 0.14, 0.06 }, { ao = 0.82 })
    glow:addBox({ 0, 0.70, -0.34 }, { 0.14, 0.06, 0.05 })
    glow:addPrism({ 0.26, 0.28, -1.86 }, 0.06, {
        radiusA = 0.09, radiusB = 0.09, sides = 6, axis = "z", mirror = true,
    })
end

--- 5. Assault Railgun (iconic long twin parallel magnetic rails + glowing induction gap)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildRailgun(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.98, 0.76, isMk2)
    -- Armored heavy breech + rear counterweight capacitor block + cooling vent
    hull:addBeveledBox({ 0, 0.28, 0.32 }, { 0.74, 0.46, 0.92 }, 0.14, { ao = 0.90 })
    hull:addWedge({ 0, 0.76, 0.38 }, { 0.48, 0.16, 0.56 }, "fore", { ao = 0.95 })
    trim:addVentGrille({ 0.75, 0.28, 0.38 }, { 0.06, 0.22, 0.42 }, 4, { ao = 0.68, mirror = true })
    -- Long parallel left/right accelerator rails extending far forward
    local railLen = isMk2 and 2.55 or 2.25
    local railCenterZ = -0.50 - railLen * 0.45
    hull:addBox({ 0.24, 0.26, railCenterZ }, { 0.11, 0.20, railLen * 0.5 }, {
        ao = 0.88, foreScaleY = 0.78, mirror = true,
    })
    -- Cross-brace clamps holding the rails in alignment (dark gunmetal trim)
    for _, cz in ipairs({ -0.80, -1.45, -2.10 }) do
        trim:addBox({ 0, 0.48, cz }, { 0.38, 0.07, 0.11 }, { ao = 0.74 })
        trim:addBox({ 0, 0.04, cz }, { 0.38, 0.07, 0.11 }, { ao = 0.70 })
    end
    -- Glowing electromagnetic induction channel running down the center between rails
    glow:addBox({ 0, 0.26, railCenterZ }, { 0.09, 0.07, railLen * 0.46 })
    glow:addBox({ 0.37, 0.26, -0.95 }, { 0.03, 0.08, 0.65 }, { mirror = true })
end

--- 6. Capital Beam (monumental triple-barrel array + capacitor banks)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildCapitalBeam(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 1.15, 0.84, isMk2)
    -- Massive beveled turret citadel
    hull:addBeveledBox({ 0, 0.36, 0.22 }, { 0.98, 0.62, 1.05 }, 0.20, { ao = 0.90, foreScale = 0.86 })
    trim:addVentGrille({ 0, 0.98, 0.42 }, { 0.52, 0.08, 0.48 }, 4, { ao = 0.66 })
    -- Flanking heavy capacitor drum pods + retaining bands
    hull:addPrism({ 1.12, 0.34, 0.26 }, 1.35, {
        radiusA = 0.30, radiusB = 0.34, sides = 8, axis = "z", ao = 0.84, mirror = true,
    })
    for _, oz in ipairs({ -0.15, 0.55 }) do
        trim:addPrism({ 1.12, 0.34, oz }, 0.14, {
            radiusA = 0.37, radiusB = 0.37, sides = 8, axis = "z", ao = 0.68, mirror = true,
        })
    end
    -- Triple heavy focusing barrels (1 central upper, 2 lower outer) on gunmetal trim
    trim:addPrism({ 0, 0.52, -1.48 }, 2.15, {
        radiusA = 0.17, radiusB = 0.24, sides = 8, axis = "z", ao = 0.82,
    })
    trim:addPrism({ 0.38, 0.16, -1.35 }, 1.85, {
        radiusA = 0.14, radiusB = 0.20, sides = 8, axis = "z", ao = 0.78, mirror = true,
    })
    -- Focusing ring shroud
    hull:addPrism({ 0, 0.32, -1.90 }, 0.26, {
        rxA = 0.62, ryA = 0.44, rxB = 0.66, ryB = 0.48, sides = 8, axis = "z", ao = 0.82,
    })
    -- Glowing high-energy beam cores & capacitor charge strips
    glow:addPrism({ 0, 0.52, -2.58 }, 0.18, { radiusA = 0.12, radiusB = 0.15, sides = 8, axis = "z" })
    glow:addPrism({ 0.38, 0.16, -2.30 }, 0.16, { radiusA = 0.10, radiusB = 0.12, sides = 8, axis = "z", mirror = true })
    glow:addBox({ 1.12, 0.68, 0.22 }, { 0.10, 0.06, 0.54 }, { mirror = true })
end

--- 7. Wasp Swarm Pod (sloped armored 6-cell rocket launcher box)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildMissilePod(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.88, 0.68, isMk2)
    -- Sloped armored launcher box + structural reinforcement ribs
    hull:addBeveledBox({ 0, 0.34, 0.02 }, { 0.82, 0.52, 0.84 }, 0.12, { ao = 0.90 })
    trim:addHullRibs({ 0, 0.34, 0.02 }, { 0.86, 0.54, 0.64 }, 2, { ao = 0.70 })
    -- Overhanging top blast shield hood
    hull:addWedge({ 0, 0.88, -0.06 }, { 0.84, 0.12, 0.88 }, "aft", { ao = 0.94 })
    -- Exhaust vent baffle at rear
    trim:addBox({ 0, 0.34, 0.92 }, { 0.64, 0.36, 0.12 }, { ao = 0.55 })
    -- 2x3 recessed rocket tube collars & glowing warhead tips
    for row = 0, 1 do
        local y = 0.18 + row * 0.32
        for col = -1, 1 do
            local x = col * 0.44
            trim:addPrism({ x, y, -0.86 }, 0.16, {
                radiusA = 0.16, radiusB = 0.17, sides = 6, axis = "z", ao = 0.62,
            })
            glow:addPrism({ x, y, -0.94 }, 0.08, {
                radiusA = 0.10, radiusB = 0.12, sides = 6, axis = "z",
            })
        end
    end
end

--- 8. Kraken Torpedo Bay (heavy 4-tube armored torpedo launcher)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildTorpedoBay(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 1.04, 0.78, isMk2)
    -- Heavy armored torpedo pod casing
    hull:addBeveledBox({ 0, 0.40, 0.08 }, { 1.00, 0.62, 1.05 }, 0.16, { ao = 0.88 })
    -- Heavy armor cheek plates & aft blast baffle
    trim:addBox({ 1.06, 0.38, 0.02 }, { 0.12, 0.48, 0.88 }, { ao = 0.74, mirror = true })
    trim:addBox({ 0, 0.40, 1.16 }, { 0.76, 0.42, 0.12 }, { ao = 0.58 })
    -- 2x2 large torpedo launch tubes
    for _, ty in ipairs({ 0.18, 0.62 }) do
        trim:addPrism({ 0.44, ty, -1.04 }, 0.30, {
            radiusA = 0.24, radiusB = 0.26, sides = 8, axis = "z", ao = 0.66, mirror = true,
        })
        glow:addPrism({ 0.44, ty, -1.18 }, 0.10, {
            radiusA = 0.16, radiusB = 0.18, sides = 8, axis = "z", mirror = true,
        })
    end
end

--- 9. Mining Laser Mk I Tool (industrial cutter yoke with dual emitter prongs)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildMiningTool(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.86, 0.68, isMk2)
    hull:addBeveledBox({ 0, 0.24, 0.14 }, { 0.66, 0.40, 0.72 }, 0.12, { ao = 0.90 })
    -- Industrial protective roll-cage bars
    trim:addStrut({ -0.64, 0.56, 0.65 }, { -0.64, 0.56, -0.55 }, 0.06, { ao = 0.72, mirror = true })
    -- Dual forward cutter prongs framing the central crystal
    trim:addBox({ 0.32, 0.24, -1.05 }, { 0.10, 0.14, 0.68 }, { ao = 0.78, foreScaleY = 0.6, mirror = true })
    trim:addVentGrille({ 0, 0.64, 0.24 }, { 0.36, 0.05, 0.28 }, 3, { ao = 0.66 })
    -- Glowing amber-gold cutting focus lens
    glow:addPrism({ 0, 0.24, -1.05 }, 0.90, { radiusA = 0.14, radiusB = 0.20, sides = 6, axis = "z" })
    glow:addBox({ 0.66, 0.24, 0.14 }, { 0.05, 0.14, 0.42 }, { mirror = true })
end

--- 10. Tractor Beam Mk I Tool (twin articulated extractor claws + cyan tractor core)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildSalvageTool(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.86, 0.68, isMk2)
    hull:addBeveledBox({ 0, 0.24, 0.16 }, { 0.64, 0.40, 0.68 }, 0.12, { ao = 0.88 })
    -- Twin angled grapple/extractor prongs converging slightly toward -Z
    trim:addBox({ 0.40, 0.26, -0.92 }, { 0.09, 0.14, 0.60 }, { ao = 0.78, yaw = 0.16, mirror = true })
    trim:addBox({ 0, 0.54, -0.82 }, { 0.12, 0.08, 0.52 }, { ao = 0.78, pitch = -0.18 })
    trim:addHullRibs({ 0, 0.24, 0.18 }, { 0.68, 0.42, 0.46 }, 2, { ao = 0.70 })
    -- Glowing teal salvage extractor emitter
    glow:addPrism({ 0, 0.24, -0.86 }, 0.55, { radiusA = 0.18, radiusB = 0.22, sides = 8, axis = "z" })
end

--- 11. Nebula Siphon Tool (flared hexagonal magnetic ram-scoop intake)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildGasScoopTool(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.86, 0.68, isMk2)
    -- Compression canister housing + reinforcement collar
    hull:addPrism({ 0, 0.28, 0.28 }, 0.92, { radiusA = 0.46, radiusB = 0.42, sides = 8, axis = "z", ao = 0.86 })
    trim:addPrism({ 0, 0.28, 0.28 }, 0.18, { radiusA = 0.50, radiusB = 0.50, sides = 8, axis = "z", ao = 0.70 })
    -- Wide flared hexagonal ram-scoop funnel opening forward (-Z)
    hull:addPrism({ 0, 0.28, -0.68 }, 0.95, {
        radiusA = 0.88, radiusB = 0.44, sides = 6, axis = "z", ao = 0.90, capA = false,
    })
    -- Recessed dark intake turbine core & vanes inside the funnel (solid from front)
    trim:addPrism({ 0, 0.28, -0.58 }, 0.65, {
        radiusA = 0.76, radiusB = 0.42, sides = 6, axis = "z", ao = 0.36, capA = true, capB = false,
    })
    trim:addPrism({ 0, 0.28, -0.96 }, 0.30, {
        radiusA = 0.16, radiusB = 0.28, sides = 6, axis = "z", ao = 0.74,
    })
    -- Glowing magnetic intake ring
    glow:addTorus({ 0, 0.28, -1.14 }, 0.80, 0.06, { ringSegs = 12, tubeSegs = 6, axis = "z" })
end

--- 12. Sunwell Collector Tool (parabolic slatted flux-capture dish + central spire)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildCollectorTool(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.86, 0.68, isMk2)
    hull:addBox({ 0, 0.24, 0.25 }, { 0.48, 0.36, 0.54 }, { ao = 0.85 })
    -- Solid parabolic collector dish facing forward (-Z)
    hull:addPrism({ 0, 0.32, -0.22 }, 0.30, {
        radiusA = 0.72, radiusB = 0.30, sides = 10, axis = "z", ao = 0.86,
    })
    hull:addPrism({ 0, 0.32, -0.48 }, 0.26, {
        radiusA = 0.94, radiusB = 0.72, sides = 10, axis = "z", ao = 0.92,
    })
    trim:addTorus({ 0, 0.32, -0.60 }, 0.92, 0.06, { ringSegs = 10, tubeSegs = 4, axis = "z", ao = 0.78 })
    -- 3 support tripod struts bracing the capture spire
    for i = 0, 2 do
        local ang = (i / 3) * math.pi * 2
        trim:addStrut(
            { math.cos(ang) * 0.82, 0.32 + math.sin(ang) * 0.82, -0.60 },
            { 0, 0.32, -1.26 },
            0.035, { sides = 4, ao = 0.72 })
    end
    -- Glowing violet flux capture spire
    glow:addPrism({ 0, 0.32, -1.04 }, 0.80, { radiusA = 0.05, radiusB = 0.14, sides = 6, axis = "z" })
end

--- 13. Rift Harrow (a yoke of long hooked tines held out ahead of the ship)
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param isMk2 boolean
local function buildHarrowTool(hull, glow, trim, isMk2)
    addTurretBase(hull, glow, trim, 0.86, 0.68, isMk2)
    hull:addBeveledBox({ 0, 0.26, 0.24 }, { 0.40, 0.34, 0.56 }, 0.10, { ao = 0.86 })
    -- The yoke across the front, and the arms that carry it
    hull:addBeveledBox({ 0, 0.30, -0.52 }, { 1.02, 0.16, 0.14 }, 0.06, { ao = 0.88 })
    trim:addStrut({ 0.26, 0.30, 0.00 }, { 0.72, 0.30, -0.50 }, 0.07, { mirror = true, sides = 6, ao = 0.74 })
    -- Tines: straight, then hooked down
    for _, x in ipairs({ 0.18, 0.54, 0.90 }) do
        trim:addStrut({ x, 0.30, -0.60 }, { x, 0.36, -1.42 }, 0.050, { mirror = true, sides = 6, ao = 0.78 })
        trim:addStrut({ x, 0.36, -1.42 }, { x, 0.10, -1.66 }, 0.036, { mirror = true, sides = 6, ao = 0.72 })
        glow:addPrism({ x, 0.355, -1.40 }, 0.07, { radius = 0.062, sides = 6, axis = "z", mirror = true })
    end
end

local BUILDERS = {
    laser      = buildLaser,
    laserBolt  = buildLaserBolt,
    plasma     = buildPlasma,
    flak       = buildFlak,
    railgun     = buildRailgun,
    capitalBeam = buildCapitalBeam,
    missile     = buildMissilePod,
    torpedo     = buildTorpedoBay,
    mining      = buildMiningTool,
    -- The Lunar Lance: the capital array's citadel and barrels
    moon        = buildCapitalBeam,
    -- The Planetary Lance: the same, bigger (its mount scales it)
    planet      = buildCapitalBeam,
    salvage    = buildSalvageTool,
    scoop      = buildGasScoopTool,
    collector  = buildCollectorTool,
    harrow     = buildHarrowTool,
}

local WEAPON_TEX = {
    laser      = "02_gray",
    laserBolt  = "02_gray",
    railgun    = "02_gray",
    scoop      = "02_gray",
    collector  = "02_gray",
    harrow     = "02_gray",
    plasma     = "01",
    flak        = "01",
    capitalBeam = "01",
    torpedo     = "01",
    missile    = "02_green",
    mining     = "02_tan",
    moon       = "01",
    planet     = "01",
    salvage    = "02_tan",
}

local TOOL_COLORS = {
    mining    = { 1.00, 0.76, 0.18 },
    moon      = { 0.80, 1.00, 0.88 },
    planet    = { 1.00, 0.78, 0.45 },
    salvage   = { 0.22, 0.95, 0.86 },
    scoop     = { 0.35, 0.85, 1.00 },
    collector = { 0.78, 0.38, 1.00 },
    harrow    = { 0.80, 0.66, 1.00 },
}

local TOOL_PAINT = {
    mining    = { 0.95, 0.72, 0.15, 0.65 },
    moon      = { 0.82, 0.86, 0.90, 0.60 },
    planet    = { 0.66, 0.70, 0.76, 0.62 },
    salvage   = { 0.18, 0.72, 0.68, 0.55 },
    scoop     = { 0.32, 0.62, 0.88, 0.55 },
    collector = { 0.58, 0.34, 0.85, 0.55 },
    harrow    = { 0.36, 0.34, 0.42, 0.62 },
}

--- Classify a WeaponDefinition (or mounted tool kind) into a turret archetype key.
---@param weapon WeaponDefinition|nil
---@param toolKind string|nil "mining"|"moon"|"planet"|"salvage"|"scoop"|"collector"|"harrow"
---@return string archetype, boolean isMk2, number[] glowRGB, number[]|nil hullPaint
function WeaponModels.classify(weapon, toolKind)
    if toolKind and BUILDERS[toolKind] then
        return toolKind, false, TOOL_COLORS[toolKind] or { 0.4, 0.9, 1.0 }, TOOL_PAINT[toolKind]
    end

    local W = Enums and Enums.Weapon and Enums.Weapon.Type or {}
    local id = weapon and (weapon.baseWeaponId or weapon.id) or 0
    local name = weapon and tostring(weapon.name or ""):lower() or ""
    local isMk2 = (id == W.PlasmaMk2 or id == W.LaserBoltMk2 or id == W.FlakCannonMk2
        or id == W.RailgunMk2 or id == W.CapitalBeamMk2 or name:find("mk ii", 1, true) ~= nil)

    local archetype = "laser"
    if id == W.CapitalBeam or id == W.CapitalBeamMk2
        or (weapon and weapon.combatRole == (Enums.Weapon and Enums.Weapon.CombatRole.CapitalHeavy))
    then
        archetype = "capitalBeam"
    elseif id == W.Railgun or id == W.RailgunMk2 or id == W.LanceRail or id == W.ShadeRail
        or id == W.LanceRailMk2 or id == W.ShadeRailMk2
        or name:find("railgun", 1, true) then
        archetype = "railgun"
    elseif id == W.FlakCannon or id == W.FlakCannonMk2 or id == W.ReaverFlak or id == W.ReaverFlakMk2
        or name:find("flak", 1, true) then
        archetype = "flak"
    elseif id == W.MissileTorpedo or name:find("torpedo", 1, true) then
        archetype = "torpedo"
    elseif id == W.MissileRocket or name:find("rocket", 1, true) or name:find("missile", 1, true)
        or (weapon and weapon.launcherFamilyId == (Enums.Weapon and Enums.Weapon.LauncherFamily.Missile))
    then
        archetype = "missile"
    elseif id == W.Plasma or id == W.PlasmaMk2 or id == W.VanguardPulse or id == W.VanguardPulseMk2
        or name:find("plasma", 1, true) then
        archetype = "plasma"
    elseif id == W.LaserBolt or id == W.LaserBoltMk2 or id == W.BulwarkBeam or id == W.CorsairBeam
        or id == W.SovereignLance or id == W.BulwarkBeamMk2 or id == W.CorsairBeamMk2
        or name:find("bolt", 1, true) then
        archetype = "laserBolt"
    end

    local glowRGB = { 0.35, 0.85, 1.0 }
    if weapon then
        local visual = WeaponRegistry:getPresentation(weapon)
        if visual and visual.bodyColor then
            glowRGB = { visual.bodyColor.r, visual.bodyColor.g, visual.bodyColor.b }
        elseif visual and visual.color then
            local c = Color.from(visual.color)
            glowRGB = { c.r, c.g, c.b }
        end
    end

    local hullPaint = isMk2
        and { 0.92, 0.76, 0.28, 0.62 } -- gold-trimmed Mk II hardware
        or { glowRGB[1] * 0.85, glowRGB[2] * 0.85, glowRGB[3] * 0.85, 0.35 }

    return archetype, isMk2, glowRGB, hullPaint
end

--- Return cached `MeshWithMaterial[]` and primary `bodyMesh` for a turret.
---@param weapon WeaponDefinition|nil WeaponDefinition
---@param toolKind string|nil
---@return MeshWithMaterial[] meshes, Mesh bodyMesh
function WeaponModels.getTurretMeshes(weapon, toolKind)
    local archetype, isMk2, glowRGB, hullPaint = WeaponModels.classify(weapon, toolKind)
    local key = string.format("%s|%s|%d_%d_%d",
        archetype,
        isMk2 and "mk2" or "std",
        roundColor(glowRGB[1]),
        roundColor(glowRGB[2]),
        roundColor(glowRGB[3]))

    local cached = modelCache[key]
    if cached then
        return cached.meshes, cached.bodyMesh
    end

    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local builder = BUILDERS[archetype] or buildLaser
    builder(hull, glow, trim, isMk2)

    local hullMesh = hull:getMesh()
    local trimMesh = trim:getMesh()
    local glowMesh = glow:getMesh()
    local hullTex = WEAPON_TEX[archetype] or "01"
    local hullMat = MeshBuilder.metalMaterial(hullPaint, { 0.20, 1.8, 0.35, 0.1 }, hullTex, 0.86)
    local trimMat = MeshBuilder.shipTrim()
    local glowMat = MeshBuilder.emissiveMaterial(glowRGB[1], glowRGB[2], glowRGB[3])

    local meshes = MeshBuilder.assemble({
        { mesh = hullMesh, material = hullMat },
        { mesh = trimMesh, material = trimMat },
        { mesh = glowMesh, material = glowMat },
    })

    modelCache[key] = { meshes = meshes, bodyMesh = hullMesh }
    return meshes, hullMesh
end

--- Clear cached turret models (useful on reload/tests).
function WeaponModels.clearCache()
    modelCache = {}
end

return WeaponModels
