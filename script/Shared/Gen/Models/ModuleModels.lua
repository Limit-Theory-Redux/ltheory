--- External 3D ship module models fitted onto hull hardpoint bays.
---
--- Each module category in `res/data/modules.toml` gets a recognizable
--- hard-surface sci-fi pod bolted onto the ship hull (flanks, dorsal spine,
--- ventral keel, or aft shoulders) when fitted through `ShipFittingSystem`.
---
--- Because `RenderCoreSystem` draws every entry in a ship's `RenderComponent`
--- mesh list using the ship's single rigid-body transform, module geometry is
--- built directly in the hull's local coordinate space (-Z = forward, +Z = aft,
--- +Y = up, +X = starboard).
local MeshBuilder = require("Shared.Gen.Models.MeshBuilder")

local ModuleModels = {}

--- Classify a FittingDefinition (slot == "module") into a visual module archetype.
---@param def FittingDefinition|nil
---@return string kind, boolean isMk2, number[] glowRGB
function ModuleModels.classify(def)
    local name = tostring((def and def.name) or ""):lower()
    local isMk2 = (def and def.prize == true) or name:find("mk ii", 1, true) ~= nil
    local abilityKey = def and def.ability and def.ability.key or nil

    if name:find("jump drive", 1, true) then
        return "jumpDrive", isMk2, { 0.55, 0.35, 1.00 }
    elseif name:find("cargo pod", 1, true) then
        return "cargoPod", isMk2, { 0.95, 0.72, 0.25 }
    elseif name:find("armour", 1, true) or name:find("armor", 1, true) then
        return "armour", isMk2, { 0.85, 0.62, 0.28 }
    elseif abilityKey == "shieldBoost" or name:find("shield", 1, true) then
        return "shield", isMk2, { 0.25, 0.78, 1.00 }
    elseif abilityKey == "afterburner" or name:find("afterburner", 1, true)
        or name:find("impeller", 1, true) or name:find("thruster", 1, true)
        or name:find("engine", 1, true)
    then
        return "thruster", isMk2, abilityKey == "afterburner"
            and { 1.00, 0.52, 0.18 } or { 0.35, 0.78, 1.00 }
    elseif abilityKey == "surveyScan" or name:find("sensor", 1, true)
        or name:find("scanner", 1, true) or name:find("triangulator", 1, true)
        or name:find("datalink", 1, true)
    then
        return "sensor", isMk2, { 0.25, 0.96, 0.84 }
    elseif abilityKey == "repairPulse" or name:find("repair", 1, true) then
        return "repair", isMk2, { 0.32, 0.96, 0.45 }
    else
        return "computer", isMk2, { 0.40, 0.90, 0.65 }
    end
end

--- Add one module pod's geometry into `hull`, `glow`, and `trim` builders at
--- `(px, py, pz)` scaled by `s` (hull-relative scale) and mirrored if `mirror`.
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param kind string
---@param px number
---@param py number
---@param pz number
---@param s number
---@param mirror boolean
---@param isMk2 boolean
local function emitModule(hull, glow, trim, kind, px, py, pz, s, mirror, isMk2)
    if kind == "cargoPod" then
        -- External strapped octagonal cargo container rack
        hull:addBeveledBox({ px, py, pz }, { 0.24 * s, 0.22 * s, 0.56 * s }, 0.06 * s, { ao = 0.86, mirror = mirror })
        -- Retaining strap bands & end-cap bumper frames on dark trim
        for _, oz in ipairs({ -0.34 * s, 0, 0.34 * s }) do
            trim:addBox({ px, py, pz + oz }, { 0.27 * s, 0.24 * s, 0.045 * s }, { ao = 0.68, mirror = mirror })
        end
        trim:addBox({ px, py - 0.22 * s, pz }, { 0.16 * s, 0.04 * s, 0.48 * s }, { ao = 0.64, mirror = mirror })
        glow:addBox({ px, py + 0.18 * s, pz }, { 0.05 * s, 0.03 * s, 0.36 * s }, { mirror = mirror })

    elseif kind == "armour" then
        -- Bolted heavy sloped reactive-armor shoulder plate
        hull:addBeveledBox({ px, py, pz }, { 0.14 * s, 0.28 * s, 0.68 * s }, 0.05 * s, {
            ao = 0.92, foreScale = 0.85, aftScale = 0.92, mirror = mirror,
        })
        -- Structural rib bolts & backing mount frame
        for _, oz in ipairs({ -0.36 * s, 0, 0.36 * s }) do
            trim:addBox({ px + (px >= 0 and 0.14 or -0.14) * s, py, pz + oz },
                { 0.045 * s, 0.22 * s, 0.08 * s }, { ao = 0.72, mirror = mirror })
        end
        if isMk2 then
            glow:addBox({ px, py + 0.24 * s, pz }, { 0.04 * s, 0.025 * s, 0.44 * s }, { mirror = mirror })
        end

    elseif kind == "shield" then
        -- Ribbed cylindrical shield capacitor bank with glowing field emitter rings
        hull:addPrism({ px, py, pz }, 0.88 * s, {
            radiusA = 0.19 * s, radiusB = 0.19 * s, sides = 8, axis = "z", ao = 0.88, mirror = mirror,
        })
        -- End cap shrouds + containment ribs on dark trim
        for _, oz in ipairs({ -0.44 * s, 0.44 * s }) do
            trim:addPrism({ px, py, pz + oz }, 0.08 * s, {
                radiusA = 0.17 * s, radiusB = 0.17 * s, sides = 8, axis = "z", ao = 0.68, mirror = mirror,
            })
        end
        for _, oz in ipairs({ -0.26 * s, 0, 0.26 * s }) do
            trim:addPrism({ px, py, pz + oz }, 0.06 * s, {
                radiusA = 0.23 * s, radiusB = 0.23 * s, sides = 8, axis = "z", ao = 0.72, mirror = mirror,
            })
            glow:addPrism({ px, py, pz + oz }, 0.025 * s, {
                radiusA = 0.245 * s, radiusB = 0.245 * s, sides = 8, axis = "z", mirror = mirror,
            })
        end

    elseif kind == "thruster" then
        -- Bolt-on auxiliary thruster nacelle / vernier engine pod
        hull:addBeveledBox({ px, py, pz }, { 0.18 * s, 0.18 * s, 0.46 * s }, 0.05 * s, {
            ao = 0.88, foreScale = 0.72, mirror = mirror,
        })
        trim:addHullRibs({ px, py, pz }, { 0.20 * s, 0.20 * s, 0.34 * s }, 2, { ao = 0.68, mirror = mirror })
        trim:addEngineBell({ px, py, pz + 0.50 * s }, 0.15 * s, 0.19 * s, 0.22 * s, {
            sides = 8, ao = 0.74, mirror = mirror,
        })
        -- Glowing exhaust ring
        glow:addPrism({ px, py, pz + 0.58 * s }, 0.05 * s, {
            radiusA = 0.12 * s, radiusB = 0.12 * s, sides = 8, axis = "z", mirror = mirror,
        })

    elseif kind == "sensor" then
        -- Extending dorsal/flank parabolic sensor dish & antenna mast
        hull:addBox({ px, py, pz }, { 0.14 * s, 0.10 * s, 0.24 * s }, { ao = 0.86, mirror = mirror })
        trim:addPrism({ px, py + 0.20 * s, pz }, 0.26 * s, {
            radiusA = 0.045 * s, radiusB = 0.06 * s, sides = 6, axis = "y", ao = 0.74, mirror = mirror,
        })
        hull:addDish({ px, py + 0.34 * s, pz - 0.04 * s }, 0.26 * s, 0.16 * s, {
            sides = 8, axis = "z", ao = 0.92, mirror = mirror,
        })
        trim:addTorus({ px, py + 0.34 * s, pz - 0.14 * s }, 0.25 * s, 0.022 * s, {
            ringSegs = 8, tubeSegs = 4, axis = "z", ao = 0.74, mirror = mirror,
        })
        glow:addPrism({ px, py + 0.34 * s, pz - 0.22 * s }, 0.08 * s, {
            radiusA = 0.04 * s, radiusB = 0.02 * s, sides = 6, axis = "z", mirror = mirror,
        })

    elseif kind == "jumpDrive" then
        -- Prominent capital dorsal folding-space ring & core assembly
        hull:addBeveledBox({ px, py, pz }, { 0.34 * s, 0.20 * s, 0.62 * s }, 0.06 * s, { ao = 0.88 })
        trim:addTorus({ px, py + 0.26 * s, pz }, 0.36 * s, 0.07 * s, {
            ringSegs = 12, tubeSegs = 6, axis = "z", ao = 0.76,
        })
        trim:addHullRibs({ px, py, pz }, { 0.37 * s, 0.18 * s, 0.44 * s }, 2, { ao = 0.68 })
        glow:addTorus({ px, py + 0.26 * s, pz }, 0.28 * s, 0.04 * s, {
            ringSegs = 12, tubeSegs = 6, axis = "z",
        })
        glow:addPrism({ px, py + 0.26 * s, pz }, 0.76 * s, {
            radiusA = 0.09 * s, radiusB = 0.09 * s, sides = 8, axis = "z",
        })

    elseif kind == "repair" then
        -- Armored hull-repair welder bay with twin emitter arms & cooling vent
        hull:addBeveledBox({ px, py, pz }, { 0.20 * s, 0.16 * s, 0.38 * s }, 0.05 * s, { ao = 0.88, mirror = mirror })
        trim:addBox({ px, py + 0.18 * s, pz }, { 0.06 * s, 0.10 * s, 0.22 * s }, { ao = 0.74, mirror = mirror })
        trim:addVentGrille({ px, py + 0.16 * s, pz + 0.16 * s }, { 0.12 * s, 0.035 * s, 0.14 * s }, 3, {
            ao = 0.66, mirror = mirror,
        })
        glow:addBox({ px, py + 0.20 * s, pz - 0.08 * s }, { 0.14 * s, 0.04 * s, 0.10 * s }, { mirror = mirror })

    else -- "computer" / avionics core
        hull:addBeveledBox({ px, py, pz }, { 0.18 * s, 0.14 * s, 0.36 * s }, 0.04 * s, { ao = 0.90, mirror = mirror })
        -- Cooling ridge vanes on dark trim
        for _, oz in ipairs({ -0.18 * s, 0, 0.18 * s }) do
            trim:addBox({ px, py + 0.15 * s, pz + oz }, { 0.15 * s, 0.045 * s, 0.04 * s }, { ao = 0.72, mirror = mirror })
        end
        glow:addBox({ px, py + 0.15 * s, pz - 0.32 * s }, { 0.10 * s, 0.04 * s, 0.04 * s }, { mirror = mirror })
    end
end

local MODULE_TEX = {
    cargoPod  = "02_tan",
    armour    = "01",
    shield    = "02_gray",
    thruster  = "02_gray",
    sensor    = "02_gray",
    jumpDrive = "02_gray",
    repair    = "02_tan",
    computer  = "02_gray",
}

--- Build a standalone centered showcase model for one module kind (e.g. for
--- previews or floating module pods).
---@param kind string
---@param isMk2 boolean|nil
---@return MeshWithMaterial[]
function ModuleModels.buildStandalone(kind, isMk2)
    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    local glow = MeshBuilder.new()
    local glowRGB = ({
        cargoPod  = { 0.95, 0.72, 0.25 },
        armour    = { 0.85, 0.62, 0.28 },
        shield    = { 0.25, 0.78, 1.00 },
        thruster  = { 0.35, 0.78, 1.00 },
        sensor    = { 0.25, 0.96, 0.84 },
        jumpDrive = { 0.55, 0.35, 1.00 },
        repair    = { 0.32, 0.96, 0.45 },
        computer  = { 0.40, 0.90, 0.65 },
    })[kind] or { 0.4, 0.9, 1.0 }

    emitModule(hull, glow, trim, kind, 0, 0, 0, 1.6, false, isMk2 == true)
    local paint = isMk2 and { 0.92, 0.76, 0.28, 0.60 } or { glowRGB[1] * 0.7, glowRGB[2] * 0.7, glowRGB[3] * 0.7, 0.35 }
    local texSet = MODULE_TEX[kind] or "02_gray"
    return MeshBuilder.assemble({
        { mesh = hull, material = MeshBuilder.metalMaterial(paint, { 0.20, 1.6, 0.4, 0.0 }, texSet) },
        { mesh = trim, material = MeshBuilder.trimMaterial("03") },
        { mesh = glow, material = MeshBuilder.emissiveMaterial(glowRGB[1], glowRGB[2], glowRGB[3]) },
    })
end

--- Hardpoint bay offsets (in fractions of hull beam, height, length) for up to
--- 8 fitted module slots. Mirror-able flank modules sit bilaterally so the ship
--- stays sleek and symmetrical; spine/keel modules sit on the centerline.
local SLOT_BAYS = {
    { x =  0.48, y = -0.18, z =  0.08, mirror = true  }, -- Slot 1: lower mid flanks
    { x =  0.46, y =  0.14, z =  0.18, mirror = true  }, -- Slot 2: upper aft-mid flanks
    { x =  0.00, y = -0.44, z =  0.05, mirror = false }, -- Slot 3: ventral keel bay
    { x =  0.00, y =  0.54, z =  0.22, mirror = false }, -- Slot 4: dorsal aft spine
    { x =  0.44, y = -0.14, z = -0.18, mirror = true  }, -- Slot 5: fore-mid flanks
    { x =  0.00, y = -0.44, z = -0.18, mirror = false }, -- Slot 6: fore ventral bay
    { x =  0.48, y =  0.10, z =  0.34, mirror = true  }, -- Slot 7: aft shoulder pods
    { x =  0.00, y =  0.58, z = -0.02, mirror = false }, -- Slot 8: dorsal citadel spine
}

--- Build `MeshWithMaterial[]` for every module currently fitted in `loadout`,
--- sized and positioned against `dimensions` (`{ length, beam, height }`).
---@param loadout LoadoutComponent|nil
---@param dimensions { length?: number, beam?: number, height?: number }|nil { length, beam, height }
---@return MeshWithMaterial[]
function ModuleModels.buildForLoadout(loadout, dimensions)
    if not loadout or not loadout.getModuleSlots then return {} end
    local dims = dimensions or { length = 6.0, beam = 2.2, height = 1.4 }
    local L, B, H = dims.length or 6.0, dims.beam or 2.2, dims.height or 1.4
    local podScale = math.min(B, H) * 0.52

    local hull = MeshBuilder.new()
    local trim = MeshBuilder.new()
    ---@type table<string, { builder: MeshBuilder, rgb: number[] }>
    local glowByKey = {}
    local anyModule = false
    local hasMk2 = false

    local slots = loadout:getModuleSlots() or 0
    for slot = 1, slots do
        local def = loadout:getModule(slot)
        if def then
            anyModule = true
            local kind, isMk2, rgb = ModuleModels.classify(def)
            if isMk2 then hasMk2 = true end
            local bay = SLOT_BAYS[((slot - 1) % #SLOT_BAYS) + 1]
            -- Jump drives and sensors prefer centerline dorsal mounting
            ---@type number, number, number, boolean
            local px, py, pz, mirror
            if kind == "jumpDrive" then
                px, py, pz, mirror = 0, H * 0.56, L * 0.20, false
            elseif kind == "sensor" and bay.mirror then
                px, py, pz, mirror = 0, H * (0.50 + 0.04 * (slot % 3)), L * (-0.12 + 0.14 * (slot % 3)), false
            elseif kind == "thruster" then
                px, py, pz, mirror = B * 0.44, H * (slot % 2 == 0 and 0.14 or -0.14), L * 0.34, true
            else
                px, py, pz, mirror = B * bay.x, H * bay.y, L * bay.z, bay.mirror
            end

            local colorKey = string.format("%.2f_%.2f_%.2f", rgb[1], rgb[2], rgb[3])
            local glowEntry = glowByKey[colorKey]
            if not glowEntry then
                glowEntry = { builder = MeshBuilder.new(), rgb = rgb }
                glowByKey[colorKey] = glowEntry
            end
            emitModule(hull, glowEntry.builder, trim, kind, px, py, pz, podScale, mirror, isMk2)
        end
    end

    if not anyModule then return {} end

    local paint = hasMk2
        and { 0.88, 0.74, 0.30, 0.48 }
        or { 0.45, 0.62, 0.78, 0.32 }
    local entries = {
        { mesh = hull, material = MeshBuilder.metalMaterial(paint, { 0.20, 2.0, 0.4, 0.0 }, "02_gray", 0.86) },
        { mesh = trim, material = MeshBuilder.shipTrim() },
    }
    -- Deterministic order over accent color buckets
    ---@type string[]
    local keys = {}
    for k in pairs(glowByKey) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local g = glowByKey[k]
        entries[#entries + 1] = {
            mesh = g.builder,
            material = MeshBuilder.emissiveMaterial(g.rgb[1], g.rgb[2], g.rgb[3]),
        }
    end
    return MeshBuilder.assemble(entries)
end

return ModuleModels
