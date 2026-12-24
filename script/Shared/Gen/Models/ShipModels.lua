--- Procedural ship models for every hull class and NPC/player role.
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
local GLOW_INTENSITY = 0.79

-- Faction/role hull paint accents (for Materials.Metal paintColor),
-- emissive accent colors (cockpit glass, bridge strips, nav beacons), and
-- texture set pairings (`hullTex` + contrasting `trimTex`).
local PALETTES = {
    player          = { paint = { 0.30, 0.72, 0.96, 0.55 }, glow = { 0.35, 0.88, 1.00 }, trim = { 0.25, 0.95, 0.55 }, hullTex = "02_gray",  trimTex = "03" },
    security        = { paint = { 0.25, 0.55, 1.00, 0.65 }, glow = { 0.35, 0.75, 1.00 }, trim = { 0.85, 0.95, 1.00 }, hullTex = "02_gray",  trimTex = "03" },
    pirate          = { paint = { 0.92, 0.24, 0.16, 0.68 }, glow = { 1.00, 0.45, 0.15 }, trim = { 1.00, 0.25, 0.18 }, hullTex = "03",       trimTex = "01" },
    vesperate       = { paint = { 0.90, 0.88, 0.82, 0.70 }, glow = { 0.80, 0.66, 1.00 }, trim = { 0.62, 0.48, 0.90 }, hullTex = "02_gray",  trimTex = "01" },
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
    wisp            = { paint = { 0.94, 0.55, 0.18, 0.62 }, glow = { 0.55, 0.90, 1.00 }, trim = { 0.95, 0.70, 0.30 }, hullTex = "02_gray",  trimTex = "03" },
    banshee         = { paint = { 0.36, 0.30, 0.52, 0.66 }, glow = { 0.70, 0.55, 1.00 }, trim = { 0.75, 0.60, 1.00 }, hullTex = "02_gray",  trimTex = "03" },
    gargoyle        = { paint = { 0.42, 0.44, 0.42, 0.62 }, glow = { 1.00, 0.62, 0.22 }, trim = { 0.90, 0.60, 0.30 }, hullTex = "01",       trimTex = "03" },
    gorgon          = { paint = { 0.30, 0.46, 0.34, 0.66 }, glow = { 0.55, 1.00, 0.45 }, trim = { 0.70, 0.90, 0.45 }, hullTex = "01",       trimTex = "03" },
    selkie          = { paint = { 0.34, 0.40, 0.46, 0.68 }, glow = { 0.45, 0.85, 0.95 }, trim = { 0.55, 0.80, 0.90 }, hullTex = "02_gray",  trimTex = "03" },
    chimera         = { paint = { 0.66, 0.42, 0.26, 0.62 }, glow = { 1.00, 0.80, 0.40 }, trim = { 0.90, 0.65, 0.35 }, hullTex = "02_tan",   trimTex = "03" },
    roc             = { paint = { 0.58, 0.44, 0.26, 0.58 }, glow = { 1.00, 0.82, 0.45 }, trim = { 0.95, 0.75, 0.40 }, hullTex = "01",       trimTex = "03" },
    cyclops         = { paint = { 0.62, 0.26, 0.18, 0.66 }, glow = { 1.00, 0.42, 0.18 }, trim = { 1.00, 0.45, 0.22 }, hullTex = "01",       trimTex = "03" },
    nidhogg         = { paint = { 0.34, 0.30, 0.24, 0.66 }, glow = { 0.85, 0.45, 1.00 }, trim = { 0.80, 0.50, 0.95 }, hullTex = "02_tan",   trimTex = "03" },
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
    wisp            = "02_gray",
    banshee         = "02_gray",
    gargoyle        = "01",
    gorgon          = "01",
    selkie          = "02_gray",
    chimera         = "02_tan",
    roc             = "01",
    cyclops         = "01",
    nidhogg         = "02_tan",
}

---@class (exact) ShipPalette
---@field paint number[]
---@field glow number[]
---@field trim? number[]
---@field hullTex? string
---@field trimTex? string

---@param archetype string|nil
---@param faction string|nil
---@return ShipPalette
local function paletteFor(archetype, faction)
    if archetype and PALETTES[archetype] then return PALETTES[archetype] end
    if faction and PALETTES[faction] then return PALETTES[faction] end
    return PALETTES.default
end

-- Distance to the extraction beam's origin, in half-lengths from the centre.
ShipModels.BOW_MUZZLE = { bakunawa = 1.09, jormungandr = 1.11 }

---@class (exact) ShipDims
---@field length number
---@field beam number
---@field height number

---@class (exact) ShipEngineSpec
---@field x number
---@field y number
---@field z number
---@field radius number
---@field plume? string
---@field jetLength? number
---@field skirt? number

-- All profiles are in fractions of the hull's half-extents. Only armor and
-- load-bearing members go in hull (the collision and weapon seating mesh).
---@class (exact) ShipModelFrame
---@field __index ShipModelFrame
---@field driveStyle string
---@field hull MeshBuilder
---@field glow MeshBuilder
---@field trim MeshBuilder
---@field engines ShipEngineSpec[]
---@field b number
---@field h number
---@field l number
---@field variant number
local Frame = {}
Frame.__index = Frame

---@param x number
---@param y number
---@param z number
---@return number[]
function Frame:point(x, y, z)
    return { self.b * x, self.h * y, self.l * z }
end

-- Stations: distance along the keel, half-width, half-height, elevation,
-- lateral offset. For wings the station runs outboard, width becomes half
-- chord and the final offset is the sweep (+ aft).
---@param mesh MeshBuilder
---@param rows number[][]
---@param paired boolean|nil
---@param wing boolean|nil
function Frame:profile(mesh, rows, paired, wing)
    ---@type { z: number, x: number, y: number, yOff: number, xOff: number, topW: number, botW: number }[]
    local stations = {}
    for i, row in ipairs(rows) do
        stations[i] = {
            z = row[1] * (wing and self.b or self.l),
            x = row[2] * (wing and self.l or self.b),
            y = row[3] * self.h,
            yOff = (row[4] or 0) * self.h,
            xOff = (row[5] or 0) * (wing and -self.l or self.b),
            topW = wing and 0.73 or 0.63,
            botW = wing and 0.70 or 0.56,
        }
    end
    mesh:addChinedLoft(stations, {
        axis = wing and "x" or "z", panelUV = true, mirror = paired, ao = mesh == self.trim and 0.62 or 0.94,
    })
end

---@param mesh MeshBuilder
---@param rows number[][]
function Frame:wing(mesh, rows)
    self:profile(mesh, rows, true, true)
end

---@param mesh MeshBuilder
---@param x number
---@param y number
---@param z number
---@param w number
---@param h number
---@param l number
---@param paired boolean|nil
function Frame:box(mesh, x, y, z, w, h, l, paired)
    mesh:addBox(self:point(x, y, z), self:point(w, h, l), {
        mirror = paired, ao = mesh == self.trim and 0.60 or 0.90,
    })
end

---@param a number[]
---@param b number[]
---@param radius number
function Frame:brace(a, b, radius)
    self.trim:addStrut(self:point(unpack(a)), self:point(unpack(b)), radius * self.h,
        { mirror = true, sides = 6, ao = 0.73 })
end

-- Heat exchangers set into a dark bed with crosswise vanes.
---@param x number
---@param y number
---@param z number
---@param width number
---@param length number
---@param count integer
function Frame:vent(x, y, z, width, length, count)
    self:box(self.trim, x, y, z, width, 0.035, length, x > 0)
    for i = 1, count do
        self.trim:addBox(self:point(x, y + 0.046, z + length * ((2 * i - 1) / count - 1)),
            self:point(width * 0.92, 0.027, length * 0.45 / count),
            { mirror = x > 0, pitch = -0.38, ao = 0.98 })
    end
end

-- Drive sections run from the mounting flange around the lip and back
-- down the inside wall. Each pair is { axial position, radius } in nozzle
-- radii. The luminous throat sits behind the rim rather than on its face.
-- Every nozzle is round, like the jet it shapes (`width` and `height` would
-- stretch one, in nozzle radii).
local drives = {
    vector = {
        shape = { { -1.65, 1.06 }, { -1.25, 1.14 }, { -0.31, 0.89 }, { 0, 0.94 },
            { 0, 0.83 }, { -0.31, 0.69 }, { -0.48, 0.67 } },
        petals = 8, vanes = 4, hub = 0.30, plume = "fusion", length = 0.78,
    },
    blade = {
        shape = { { -1.60, 0.85 }, { -0.54, 1.13 }, { 0, 1 }, { 0, 0.88 }, { -0.35, 0.78 } },
        plume = "ion", length = 0.91,
    },
    turbine = {
        shape = { { -1.96, 1.02 }, { -1.71, 1.17 }, { -0.62, 1.17 }, { -0.49, 1.04 },
            { -0.19, 1.04 }, { -0.13, 1.12 }, { 0, 1.09 }, { 0, 0.92 }, { -0.41, 0.79 } },
        petals = 8, vanes = 8, hub = 0.37, plume = "fusion", length = 0.86,
    },
    bell = {
        shape = { { -1.64, 1.06 }, { -1.32, 0.96 }, { -1.18, 0.68 }, { -0.87, 0.66 },
            { -0.51, 0.77 }, { -0.10, 1.04 }, { 0, 1.05 }, { 0, 0.92 },
            { -0.46, 0.67 }, { -0.85, 0.55 } },
        petals = 8, plume = "chemical", length = 0.52,
    },
    impeller = {
        shape = { { -1.52, 0.83 }, { -1.10, 1.07 }, { -0.29, 1.06 },
            { 0, 0.90 }, { 0, 0.76 }, { -0.28, 0.69 } },
        vanes = 6, hub = 0.28, plume = "pulse", length = 0.57,
    },
    torch = {
        shape = { { -1.65, 1.16 }, { -1.21, 1.05 }, { -0.92, 0.81 },
            { 0, 1.04 }, { 0, 0.91 }, { -0.44, 0.72 } },
        petals = 6, vanes = 3, hub = 0.23, plume = "afterburner", length = 0.64,
    },
}

-- Moving leaves overlap the fixed rim. Encode an outward direction and
-- hinge distance per vertex for wvp_drive; no per-frame mesh rebuilds.
---@param mesh MeshBuilder
---@param cx number
---@param cy number
---@param cz number
---@param rx number
---@param ry number
---@param r number
---@param outer number
---@param count integer
---@param reach number
local function nozzlePetals(mesh, cx, cy, cz, rx, ry, r, outer, count, reach)
    local step = 2 * math.pi / count
    local arm = math.min(0.95, reach * r)
    for i = 0, count - 1 do
        local angle = (i + 0.5) * step
        local direction = math.atan2(rx * math.sin(angle), ry * math.cos(angle))
        local slot = math.floor(direction * 96 / (2 * math.pi) + 0.5) % 96
        local phi = slot * 2 * math.pi / 96
        local base, tip = 8 + slot, 8 + slot + arm
        ---@param side number
        ---@param inner? boolean
        ---@param endPoint? boolean
        ---@return number[]
        local function corner(side, inner, endPoint)
            local a = angle + side * step * (endPoint and 0.391 or 0.478)
            local distance = endPoint and arm or 0
            local size = outer + (inner and -0.044 or 0.048)
            return {
                cx + rx * size * math.cos(a) - distance * math.sin(0.28) * math.cos(phi),
                cy + ry * size * math.sin(a) - distance * math.sin(0.28) * math.sin(phi),
                cz - 0.055 * r + distance * math.cos(0.28),
            }
        end
        local a, b = corner(-1), corner(1)
        local c, d = corner(1, false, true), corner(-1, false, true)
        local e, f = corner(-1, true), corner(1, true)
        local g, h = corner(1, true, true), corner(-1, true, true)
        mesh:addQuad(a, b, c, d, 0.78, { base, base, tip, tip })
        mesh:addQuad(f, e, h, g, 0.40, { base, base, tip, tip })
        mesh:addQuad(d, c, g, h, 1.00, { tip, tip, tip, tip })
        mesh:addQuad(a, d, h, e, 0.59, { base, tip, tip, base })
        mesh:addQuad(c, b, f, g, 0.59, { tip, base, base, tip })
    end
end

---@param x number
---@param y number
---@param lip number
---@param radius number
---@param style string|nil
function Frame:drive(x, y, lip, radius, style)
    local cx, cy, cz = unpack(self:point(x, y, lip))
    local r = radius * self.h
    local paired = x > 0
    style = style or self.driveStyle
    local design = drives[style]
    local rx, ry = (design.width or 1) * r, (design.height or 1) * r
    local sides = 24
    ---@param i number
    ---@param z number
    ---@param size number
    ---@return number[]
    local function point(i, z, size)
        local angle = i * math.pi * 2 / sides
        return { cx + math.cos(angle) * rx * size, cy + math.sin(angle) * ry * size, cz + z * r }
    end

    -- The second texture coordinate carries the metal finish on these
    -- surfaces (metal.glsl). Keep the assembly in the existing trim batch.
    ---@param mesh MeshBuilder
    ---@param z1 number
    ---@param a number
    ---@param z2 number
    ---@param b number
    ---@param ao number
    ---@param startFinish number
    ---@param endFinish number
    ---@param segments integer|nil
    local function strip(mesh, z1, a, z2, b, ao, startFinish, endFinish, segments)
        local first, second = point(0, z1, a), point(0, z2, b)
        local finish = { startFinish, startFinish, endFinish, endFinish }
        local period = segments and sides / segments
        for i = 1, sides do
            local nextA, nextB = point(i, z1, a), point(i, z2, b)
            if not period or i % period ~= 0 then
                mesh:addQuadSym(first, nextA, nextB, second, ao, paired, finish)
            end
            first, second = nextA, nextB
        end
    end

    local shape = design.shape
    local root = -math.max(2.7, 0.34 * self.l / r)
    strip(self.trim, root, 0.91, shape[1][1], shape[1][2], 0.62, 2, 2.32)
    ---@type number, number
    local mouth, rim
    for i = 2, #shape do
        local a, b = shape[i - 1], shape[i]
        if b[1] < a[1] then
            -- A flared liner with a silver leading edge and a dark throat.
            strip(self.trim, a[1], a[2], b[1], b[2], 0.87, 4 - a[1], 4 - b[1])
        elseif b[1] == a[1] then
            mouth = b[2]
            rim = a[2]
            strip(self.trim, a[1], a[2], b[1], b[2], 0.98, 2.47, 3)
        else
            strip(self.trim, a[1], a[2], b[1], b[2], 0.74, 2.46, 2.12)
        end
    end

    local leaves = style == "turbine" and 12 or design.petals or 8
    local reach = style == "blade" and 0.30 or style == "bell" and 0.41 or 0.56
    nozzlePetals(self.trim, cx, cy, cz, rx, ry, r, rim, leaves, reach)
    if paired then nozzlePetals(self.trim, -cx, cy, cz, rx, ry, r, rim, leaves, reach) end

    -- Clamp the actuator pack to the feed duct with a raised retaining
    -- collar. The stepped shoulder is visible even on unshrouded engines.
    local flange, outer = shape[1][1], shape[1][2]
    strip(self.trim, flange - 0.30, 0.95, flange - 0.23, outer + 0.105, 0.93, 2.09, 2.76)
    strip(self.trim, flange - 0.23, outer + 0.105, flange - 0.08, outer + 0.105, 0.98, 2.58, 2.39)
    strip(self.trim, flange - 0.08, outer + 0.105, flange, outer, 1, 2.93, 2.22)

    -- Overlapping shrouds leave gaps for the actuator rods. Keep the
    -- actuators on the outside of the nozzle, clear of the exhaust.
    if design.petals then
        local a, b = shape[2], shape[3]
        if style == "bell" then a, b = shape[4], shape[6] end
        strip(self.trim, a[1] - 0.065, a[2] * 0.96, a[1], a[2] + 0.085, 0.89, 2.21, 2.82, design.petals)
        strip(self.trim, a[1], a[2] + 0.085, b[1], b[2] + 0.05, 0.98, 2.45, 2.84, design.petals)
        strip(self.trim, b[1], b[2] + 0.05, b[1], b[2], 1, 3, 2.34, design.petals)
        local step = sides / design.petals
        for i = step, sides, step * 2 do
            local u = i - 0.5
            self.trim:addStrut(point(u, a[1] - 0.16, a[2] - 0.08), point(u, a[1], a[2] + 0.08),
                0.093 * r, { sides = 6, mirror = paired })
            self.trim:addStrut(point(u, a[1], a[2] + 0.08), point(u, b[1], b[2]),
                0.054 * r, { sides = 5, ao = 1, mirror = paired, caps = false })
        end
    end

    -- A shadowed combustion chamber behind a narrow, interrupted arc of
    -- light. Never cover the mouth with an emissive cap, even on the small
    -- auxiliary drives. The plume has its own throttle-dependent glow.
    local throat = shape[#shape]
    local depth, bore = -0.88, throat[2] * 0.86
    strip(self.trim, throat[1], throat[2], depth, bore, 0.65, 4.71, 5)
    local hub = design.hub or 0.13
    strip(self.trim, depth, bore, depth - 0.17, hub, 0.38, 2.52, 2)
    -- Leave depth clearance for the heat ripple, including on tiny hulls.
    -- The slots carry the nozzle radius for wvp_drive at a quarter scale,
    -- so that a tall capital hull (r of 2 or more) stays below the petals'
    -- range, which starts at 8.
    local slot = 6 + math.min(r * 0.25, 1.9)
    strip(self.glow, depth + 0.074, bore - 0.021, depth + 0.044, bore - 0.105,
        1, slot, slot, design.vanes or 6)

    if design.vanes then
        -- Swept stator blades connect the liner to a projecting, stepped
        -- centerbody. The exposed edge and the pitched face catch different
        -- light as the camera moves around the engine.
        local tip = style == "impeller" and 0.14 or style == "vector" and -0.22 or -0.04
        local sweep = style == "vector" and 0 or style == "impeller" and -1.7 or 1.25
        for i = 0, sides - 1, sides / design.vanes do
            local u = i + sweep
            local a, b = point(i, -0.49, hub * 0.93), point(u, -0.18, mouth)
            local c, d = point(u + 0.46, -0.18, mouth), point(i + 0.55, -0.49, hub * 0.93)
            local e, g = point(i + 1, depth, hub * 0.95), point(u + 1.1, depth, bore)
            self.trim:addQuadSym(a, b, c, d, 0.98, paired, { 2.48, 3, 3, 2.48 })
            self.trim:addQuadSym(d, c, g, e, 0.86, paired, { 2.68, 2.75, 2, 2 })
            self.trim:addQuadSym(a, e, g, b, 0.59, paired)
        end
        strip(self.trim, depth - 0.17, hub, -0.44, hub, 0.76, 2.16, 2.77)
        strip(self.trim, -0.44, hub, tip, hub * 0.52, 0.98, 2.36, 2.92)
        strip(self.trim, tip, hub * 0.52, tip - 0.12, hub * 0.31, 0.62, 2.74, 2)
        hub = hub * 0.31
        depth = tip - 0.12
    else
        if style == "blade" then
            -- Parallel guide fins divide the ion aperture. They stop short
            -- of the round liner.
            for _, sign in ipairs({ -1, 1 }) do
                self.trim:addBox({ cx + sign * rx * 0.29, cy, cz - r * 0.46 },
                    { rx * 0.028, ry * 0.70, r * 0.41 }, { mirror = paired, ao = 0.94 })
            end
        else
            -- Regenerative cooling grooves along the bell interior.
            strip(self.trim, -0.095, mouth - 0.084, -0.42, 0.65, 0.91, 2.75, 2.24, 8)
        end
        depth = depth - 0.17
    end
    self.trim:addPrism({ cx, cy, cz + r * (depth - 0.03) }, r * 0.06,
        { rxA = rx * hub, ryA = ry * hub, sides = 12, capA = false, mirror = paired, ao = 0.22 })

    -- The plume system uses the opposite Z convention.
    ---@param px number
    ---@return ShipEngineSpec
    local function engine(px)
        return { x = px, y = cy, z = -cz, radius = r * 0.92, plume = design.plume,
            jetLength = design.length, skirt = reach * 0.70 }
    end
    self.engines[#self.engines + 1] = engine(cx)
    if paired then self.engines[#self.engines + 1] = engine(-cx) end
end

-- Aft pump housing and return lines between paired thrusters. Each pipe
-- terminates inside a feed duct, well ahead of the converging section.
---@param z number
---@param x number
---@param y number
---@param ductZ number
function Frame:manifold(z, x, y, ductZ)
    self.hull:addBeveledBox(self:point(0, 0, z), self:point(0.175, 0.29, 0.052),
        self.h * 0.061, { aftScale = 0.86 })
    self:box(self.trim, 0, 0, z + 0.051, 0.106, 0.204, 0.017)
    for i = -2, 2 do
        self.hull:addBox(self:point(0, i * 0.073, z + 0.072), self:point(0.099, 0.015, 0.017),
            { pitch = -0.42, ao = 0.76 })
    end
    for _, sign in ipairs({ -1, 1 }) do
        local bend = { x * 0.60, sign * 0.141, z + 0.045 }
        ---@param a number[]
        ---@param b number[]
        ---@param thickness number
        local function pipe(a, b, thickness)
            self.hull:addStrut(self:point(unpack(a)), self:point(unpack(b)), thickness * self.h,
                { mirror = true, sides = 7, ao = 0.82 })
        end
        pipe({ 0.123, sign * 0.141, z + 0.027 }, bend, 0.042)
        pipe(bend, { x, y * sign, ductZ }, 0.042)
        self.trim:addPrism(self:point(unpack(bend)), self.h * 0.112,
            { axis = "x", radius = self.h * 0.065, sides = 8, mirror = true })
    end
end


-- Stepped bridge with a narrow ribbon of windows under the brow.
---@param y number
---@param z number
---@param width number
---@param offset number|nil
function Frame:bridge(y, z, width, offset)
    local x = offset or 0
    self:profile(self.hull, {
        { z - 0.22, width * 0.48, 0.09, y - 0.14, x },
        { z - 0.06, width, 0.16, y - 0.03, x },
        { z + 0.10, width * 0.82, 0.19, y, x },
        { z + 0.23, width * 0.45, 0.10, y - 0.12, x },
    })
    self:box(self.trim, x, y + 0.14, z, width * 0.86, 0.062, 0.088)
    for i = -3, 3 do
        local pane = i == 0 and 0.103 or 0.071
        self:box(self.glow, x + i * width * 0.22, y + 0.156, z - 0.09, width * pane, 0.014, 0.005)
    end
    -- Sloped armored visor with a clear sight line below the overhang.
    self:profile(self.hull, {
        { z - 0.109, width * 0.79, 0.016, y + 0.204, x },
        { z - 0.055, width * 0.92, 0.047, y + 0.219, x },
        { z + 0.058, width * 0.61, 0.054, y + 0.196, x },
        { z + 0.135, width * 0.32, 0.066, y + 0.074, x },
    })
    self.trim:addSensorMast(self:point(x, y + 0.22, z + 0.032), self.h * (0.30 + self.variant * 0.15),
        self.h * 0.033)
end

-- A framed, low-slung canopy. Only the wraparound sight line is luminous.
---@param y number
---@param z number
function Frame:canopy(y, z)
    self:profile(self.trim, {
        { z - 0.29, 0.063, 0.04, y - 0.10 }, { z - 0.09, 0.165, 0.14, y + 0.07 },
        { z + 0.09, 0.17, 0.17, y + 0.08 }, { z + 0.28, 0.10, 0.08, y - 0.06 },
    })
    self:profile(self.glow, {
        { z - 0.235, 0.082, 0.018, y + 0.022 }, { z - 0.09, 0.168, 0.042, y + 0.103 },
        { z + 0.045, 0.173, 0.024, y + 0.11 },
    })
    self:profile(self.hull, {
        { z - 0.07, 0.092, 0.035, y + 0.19 }, { z + 0.09, 0.115, 0.063, y + 0.22 },
        { z + 0.36, 0.064, 0.071, y - 0.05 },
    })
end

-- A part turned on a lathe round the line of flight: rows of distance along
-- the keel and radius (in half-heights). Rows running aft face outward, rows
-- running forward face inward, so one list can go up the inside of an open
-- bell, over its lip and back down the outside.
---@param mesh MeshBuilder
---@param x number
---@param y number
---@param rows number[][]
---@param sides integer
function Frame:lathe(mesh, x, y, rows, sides)
    ---@param row number[]
    ---@param i integer
    ---@return number[]
    local function at(row, i)
        local a = i * 2 * math.pi / sides
        local r = row[2] * self.h
        return { self.b * x + math.cos(a) * r, self.h * y + math.sin(a) * r, self.l * row[1] }
    end
    for k = 2, #rows do
        local a, b = rows[k - 1], rows[k]
        for i = 0, sides - 1 do
            mesh:addQuadSym(at(a, i), at(a, i + 1), at(b, i + 1), at(b, i), b[1] < a[1] and 0.62 or 0.9, x > 0)
        end
    end
end

-- A pipe bent smoothly through `points`, both sides of the ship, with a
-- clamp where it passes each one between its ends. The radius runs from
-- `radius` to `last` (in half-heights).
---@param mesh MeshBuilder
---@param points number[][]
---@param radius number
---@param last number
function Frame:conduit(mesh, points, radius, last)
    local steps = 5
    local n = #points - 1
    ---@type number[]
    local from = points[1]
    for k = 1, n do
        local p0, p1, p2, p3 = points[math.max(1, k - 1)], points[k], points[k + 1], points[math.min(n + 1, k + 2)]
        for i = 1, steps do
            local t = i / steps
            ---@type number[]
            local to = {}
            for axis = 1, 3 do -- Catmull-Rom
                local a, b, c, d = p0[axis], p1[axis], p2[axis], p3[axis]
                to[axis] = 0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t
                    + (3 * b - a - 3 * c + d) * t * t * t)
            end
            local size = radius + (last - radius) * (k - 1 + t) / n
            mesh:addStrut(self:point(unpack(from)), self:point(unpack(to)), size * self.h,
                { mirror = true, sides = 8, ao = 0.86, caps = false })
            if i == 1 and k > 1 then
                self.trim:addStrut(self:point(unpack(from)), self:point(unpack(to)), size * 1.3 * self.h,
                    { mirror = true, sides = 8, ao = 0.7 })
            end
            from = to
        end
    end
end

-- How far out the side of a profile is at `z` along the keel.
---@param rows number[][]
---@param z number
---@return number
local function flank(rows, z)
    for i = 2, #rows do
        local a, b = rows[i - 1], rows[i]
        if z <= b[1] or i == #rows then
            local t = math.max(0, math.min(1, (z - a[1]) / (b[1] - a[1])))
            return a[2] + (a[5] or 0) + (b[2] + (b[5] or 0) - a[2] - (a[5] or 0)) * t
        end
    end
    return rows[1][2]
end

-- Lit ports along both flanks of a profile, each standing just proud of it.
---@param rows number[][]
---@param y number
---@param first number
---@param last number
---@param count integer
---@param height number
function Frame:ports(rows, y, first, last, count, height)
    local pitch = (last - first) / math.max(1, count - 1)
    for i = 0, count - 1 do
        local z = first + i * pitch
        self:box(self.glow, flank(rows, z) - 0.004, y, z, 0.012, height, pitch * (i % 3 == 1 and 0.20 or 0.31), true)
    end
end

-- Imp, Wraith and raiders. A narrow keel between two intake trunks.
-- The raised scythes of the raiders reverse the interceptor's sweep.
---@param f ShipModelFrame
---@param kind string
local function interceptor(f, kind)
    local raider = kind == "pirate" or kind == "pirateScout"
    local stealth = kind == "wraith"
    local tip = 1.28 + 0.18 * f.variant
    local sweep = 0.48 + 0.16 * f.variant
    f:profile(f.hull, {
        { raider and -0.76 or -1.06, 0.052, 0.075, -0.14 },
        { -0.57, 0.24, 0.23, -0.055 }, { -0.20, 0.37, 0.39 },
        { 0.14, 0.35, 0.43 }, { 0.59, 0.27, 0.28, -0.04 }, { 0.82, 0.11, 0.14 },
    })
    f:canopy(0.37, -0.10)
    f:profile(f.hull, {
        { raider and -0.94 or -0.52, 0.045, 0.09, -0.16, 0.40 },
        { -0.22, 0.18, 0.22, -0.025, 0.44 }, { 0.18, 0.23, 0.36, 0, 0.49 },
        { 0.55, 0.215, 0.39, 0, 0.53 }, { 0.79, 0.17, 0.30, 0, 0.53 },
    }, true)
    -- Intake liners and running lights under the shoulder plates.
    f:profile(f.trim, {
        { -0.43, 0.062, 0.057, -0.11, 0.44 }, { -0.17, 0.107, 0.11, -0.04, 0.554 },
        { 0.26, 0.065, 0.10, 0, 0.67 }, { 0.55, 0.031, 0.055, 0, 0.70 },
    }, true)
    f:box(f.glow, 0.682, 0, -0.027, 0.027, 0.025, 0.042, true)
    f:vent(0.53, 0.38, 0.44, 0.106, 0.103, 5)
    f:drive(0.53, 0, 1.01, 0.285)
    if raider then
        local reach = kind == "pirate" and -0.92 or -0.64
        f:wing(f.hull, {
            { 0.49, 0.31, 0.19, 0, 0.26 }, { 0.91, 0.29, 0.15, 0.31, 0.17 },
            { tip, 0.15, 0.09, 0.47, -0.27 }, { tip + 0.08, 0.028, 0.04, 0.17, reach },
        })
        f:wing(f.trim, {
            { 0.53, 0.22, 0.14, -0.06, 0.34 }, { 0.81, 0.15, 0.095, -0.51, 0.16 },
            { 1.14, 0.025, 0.036, -0.81, -0.31 },
        })
        f:box(f.glow, tip + 0.08, 0.17, reach, 0.017, 0.041, 0.03, true)
    elseif stealth then
        f:wing(f.hull, {
            { 0.10, 0.84, 0.23, -0.02, -0.02 }, { 0.63, 0.46, 0.18, -0.08, 0.24 },
            { 1.12, 0.12, 0.054, -0.18, 0.70 }, { 1.26, 0.016, 0.022, -0.23, 0.96 },
        })
        f:wing(f.trim, { { 0.25, 0.23, 0.16, -0.11, 0.55 }, { 0.97, 0.06, 0.04, -0.19, 0.90 } })
        f:drive(0, 0, 0.96, 0.19)
    else
        f:wing(f.hull, {
            { 0.30, 0.34, 0.17, -0.08, 0.06 }, { 0.81, 0.28, 0.12, -0.15, 0.22 },
            { tip, 0.11, 0.05, -0.31, sweep }, { tip + 0.10, 0.04, 0.023, -0.26, sweep + 0.16 },
        })
        f:wing(f.trim, { { 0.45, 0.15, 0.11, 0, 0.45 }, { tip * 0.88, 0.04, 0.05, -0.27, sweep + 0.21 } })
        f:profile(f.trim, {
            { -0.07, 0.026, 0.054, -0.25, 1.10 }, { 0.37, 0.055, 0.11, -0.25, 1.10 },
            { 0.55, 0.04, 0.08, -0.25, 1.10 },
        }, true)
        f:box(f.glow, 1.10, -0.25, -0.07, 0.022, 0.029, 0.01, true)
        f:wing(f.hull, { { 0.54, 0.18, 0.16, 0.15, 0.55 }, { 0.81, 0.07, 0.09, 0.80, 0.80 },
            { 0.86, 0.027, 0.03, 0.90, 0.89 } })
    end
end

-- Harpy and patrol craft. A deep ventral gun carriage below widely
-- separated outrigger drives, with a second blade above each drive.
---@param f ShipModelFrame
---@param kind string
local function escort(f, kind)
    local patrol = kind == "security"
    local span = patrol and 0.82 or 1.02 + 0.12 * f.variant
    f:profile(f.hull, {
        { -1.01, 0.15, 0.15, -0.26 }, { -0.78, 0.29, 0.29, -0.19 },
        { -0.34, 0.54, 0.44, -0.09 }, { 0.05, 0.60, 0.52 },
        { 0.51, 0.49, 0.45, 0.04 }, { 0.82, 0.29, 0.32 },
    })
    -- Split cheek plates guard a recessed targeting rail.
    f:profile(f.trim, {
        { -0.94, 0.023, 0.036, -0.059, 0.092 },
        { -0.70, 0.05, 0.045, 0.131, 0.16 },
        { -0.41, 0.056, 0.039, 0.301, 0.23 },
    }, true)
    f:profile(f.trim, {
        { -1.04, 0.048, 0.08, -0.31 }, { -0.43, 0.21, 0.16, -0.49 },
        { 0.17, 0.18, 0.14, -0.51 }, { 0.58, 0.09, 0.07, -0.36 },
    })
    f:canopy(0.49, 0.03)
    f:wing(f.trim, { { 0.28, 0.46, 0.21, 0, 0.10 }, { span, 0.21, 0.19, -0.13, 0.32 } })
    f:wing(f.hull, { { 0.31, 0.30, 0.16, 0.10, -0.12 }, { span, 0.11, 0.14, -0.03, 0.15 } })
    f:profile(f.hull, {
        { patrol and -0.58 or -0.20, 0.081, 0.12, -0.08, span - 0.09 },
        { 0.12, 0.20, 0.29, -0.11, span }, { 0.53, 0.22, 0.38, -0.13, span },
        { 0.73, 0.17, 0.29, -0.13, span },
    }, true)
    f:wing(f.hull, {
        { span, 0.24, 0.18, 0.05, 0.39 }, { span + 0.19, 0.12, 0.10, 0.41, 0.50 },
        { span + 0.32, 0.046, 0.034, patrol and 1.02 or 0.64, 0.75 },
    })
    f:profile(f.trim, {
        { 0.11, 0.034, 0.052, -0.13, span + 0.187 },
        { 0.30, 0.055, 0.125, -0.13, span + 0.204 },
        { 0.64, 0.025, 0.086, -0.13, span + 0.19 },
    }, true)
    for i = 0, 4 do
        f:box(f.glow, span + 0.25 - 0.005 * i, -0.119, 0.30 + i * 0.04, 0.009, 0.048, 0.009, true)
    end
    f:brace({ 0.37, -0.25, 0.50 }, { span, -0.24, 0.57 }, 0.10)
    f:box(f.glow, span - 0.09, -0.075, patrol and -0.58 or -0.20, 0.069, 0.035, 0.008, true)
    f:vent(0, 0.49, 0.48, 0.15, 0.13, 6)
    f:drive(span, -0.13, 0.95, 0.255, "vector")
    f:drive(0, 0, 1.07, 0.33)
end

-- Capital ships: a continuous dark waist between a keel and a broken
-- weather deck. The shoulders widen and move aft with displacement.
local tiers = { compact = 1, medium = 2, large = 3, capital = 4 }
---@param f ShipModelFrame
---@param kind string
local function naval(f, kind)
    local tier = tiers[kind]
    local bow = 0.09 + 0.055 * tier
    local shoulder = 0.25 + tier * 0.07
    local beam = 0.65 + 0.09 * tier
    local spread = beam - 0.11
    f:profile(f.hull, {
        { -1.04, bow, 0.11, -0.17 }, { -0.61, 0.48, 0.25, -0.23 },
        { 0.09, 0.69, 0.38, -0.27 }, { shoulder, beam, 0.32, -0.26 },
        { 0.82, beam * 0.91, 0.23, -0.22 },
    })
    f:profile(f.trim, {
        { -1.01, bow, 0.08 }, { -0.61, 0.48, 0.13 }, { 0.09, 0.69, 0.17 },
        { shoulder, beam, 0.17 }, { 0.84, beam * 0.90, 0.14 },
    })
    f:profile(f.hull, {
        { -1.02, bow * 0.88, 0.065, 0.08 }, { -0.61, 0.51, 0.17, 0.19 },
        { 0.09, 0.73, 0.24, 0.26 }, { shoulder, beam * 1.04, 0.26, 0.26 },
        { 0.81, beam * 0.93, 0.16, 0.18 },
    })
    -- Keel battery, stepped prow plates and a raised command spine.
    f:profile(f.hull, {
        { -0.86, 0.086, 0.049, 0.21 }, { -0.29, 0.17, 0.11, 0.38 },
        { 0.36, 0.26, 0.13, 0.56 }, { 0.74, 0.19, 0.14, 0.45 },
    })
    f:bridge(0.70, 0.38, 0.25)
    f:vent(0, 0.59, 0.655, 0.11, 0.072, 5)
    -- The battery's hydraulic lines rise with the spine. Their housings
    -- close over the pipe ends ahead of the guns and at the bridge.
    f:brace({ 0.072, 0.383, -0.56 }, { 0.112, 0.512, -0.25 }, 0.026)
    f:brace({ 0.112, 0.512, -0.25 }, { 0.131, 0.638, 0.17 }, 0.026)
    f:profile(f.trim, {
        { -0.78, 0.023, 0.029, 0.282 }, { -0.43, 0.065, 0.049, 0.428 },
        { 0.05, 0.073, 0.075, 0.573 }, { 0.23, 0.042, 0.041, 0.645 },
    })
    for _, z in ipairs({ -0.55, -0.26, 0.16 }) do
        local y = z < -0.29 and 0.49 + (z + 0.29) * 0.405 or 0.49 + (z + 0.29) * 0.308
        f.hull:addBeveledBox(f:point(0, y + 0.022, z), f:point(0.15 + z * 0.11, 0.068, 0.023),
            f.h * 0.026)
    end
    f:profile(f.hull, {
        { 0.01 - tier * 0.09, 0.036, 0.095, -0.02, 0.56 },
        { 0.29, 0.18, 0.39, -0.06, spread }, { 0.58, 0.24, 0.45, -0.06, spread },
        { 0.85, 0.20, 0.32, -0.06, spread },
    }, true)
    for i = 0, 3 + tier do
        local z = 0.39 + 0.42 * i / (3 + tier)
        local x = spread + 0.19 - math.abs(z - 0.58) * 0.19
        f:box(f.trim, x, -0.04, z, 0.071, 0.17, 0.023, true)
        if i ~= 1 and i ~= 4 then
            f:box(f.glow, x + 0.072, -0.01, z, 0.005, 0.043, 0.007, true)
        end
    end
    for i = 0, 12 do
        local z = -0.59 + i * 0.049
        local x = 0.49 + 0.30 * (z + 0.61)
        if i ~= 3 and i ~= 8 and i ~= 9 then
            f:box(f.glow, x, 0.017, z, 0.012, 0.011, i % 3 == 0 and 0.006 or 0.012, true)
        end
    end
    if tier == 1 then
        f:wing(f.hull, { { 0.55, 0.28, 0.12, 0.04, 0.40 }, { 1.20, 0.06, 0.05, -0.56, 0.71 } })
    elseif tier == 2 then
        f:wing(f.hull, { { 0.38, 0.33, 0.21, 0.08, 0.31 }, { 0.75, 0.16, 0.14, 0.62, 0.48 },
            { 0.86, 0.04, 0.07, 1.04, 0.59 } })
    else
        -- Split forecastle and two additional engines on the upper tier.
        f:profile(f.hull, {
            { -1.10, 0.054, 0.107, 0.01, bow }, { -0.72, 0.125, 0.20, 0.015, 0.42 },
            { -0.32, 0.105, 0.26, 0.03, 0.51 }, { -0.11, 0.064, 0.12, 0.01, 0.56 },
        }, true)
        f:profile(f.hull, {
            { 0.20, 0.095, 0.15, 0.36, 0.45 }, { 0.55, 0.17, 0.25, 0.39, 0.46 },
            { 0.84, 0.15, 0.24, 0.32, 0.46 },
        }, true)
        f:drive(0.46, 0.32, 1.00, 0.211, "blade")
        f:vent(0.46, 0.612, 0.604, 0.088, 0.079, 5)
        if tier == 4 then
            f:profile(f.hull, {
                { -0.21, 0.08, 0.09, -0.51 }, { 0.13, 0.15, 0.28, -0.73 },
                { 0.51, 0.09, 0.45, -0.77 }, { 0.72, 0.05, 0.12, -0.36 },
            })
            f:wing(f.hull, { { 0.65, 0.29, 0.17, 0.18, 0.35 }, { 1.24, 0.12, 0.14, 0.32, 0.64 },
                { 1.35, 0.044, 0.075, 0.41, 0.87 } })
        end
    end
    f:drive(spread, -0.06, 1.04, 0.286)
    f:drive(0, 0, 1.10, 0.38)
end

-- Freight train with armored saddle tanks and exposed locking bands.
---@param f ShipModelFrame
---@param kind string
local function freighter(f, kind)
    local bulk = kind == "behemoth"
    local fast = kind == "pirateMerchant" or kind == "blockadeRunner"
    local count = bulk and 5 or fast and 2 or 3
    f:profile(f.hull, {
        { -1.01, 0.22, 0.20, 0.04 }, { -0.84, 0.52, 0.47, 0.01 },
        { -0.60, 0.32, 0.33 }, { 0.42, 0.32, 0.36 },
        { 0.63, 0.84, 0.53 }, { 0.86, 0.73, 0.39 },
    })
    f:bridge(0.56, -0.75, 0.25)
    f:profile(f.trim, {
        { -0.72, 0.16, 0.14, 0.30 }, { 0.57, 0.16, 0.15, 0.38 },
    })
    local step = 1.12 / count
    local height = bulk and 0.77 or fast and 0.38 or 0.57
    for i = 1, count do
        local z = -0.64 + step * (i - 0.5)
        f.hull:addBeveledBox(f:point(0.60, -0.035, z), f:point(0.38, height, step * 0.46),
            0.15 * f.b, { mirror = true, ao = i % 2 == 0 and 0.80 or 0.97 })
        for _, sign in ipairs({ -1, 1 }) do
            f.trim:addBeveledBox(f:point(0.60, -0.035, z + sign * step * 0.30),
                f:point(0.397, height + 0.032, step * 0.042), 0.14 * f.b, { mirror = true, ao = 0.55 })
        end
        f:box(f.trim, 0.98, 0.02, z, 0.012, 0.145, step * 0.16, true)
        f:box(f.glow, 0.995, 0.09, z, 0.005, 0.016, step * 0.09, true)
    end
    if fast then
        f:wing(f.hull, { { 0.45, 0.35, 0.16, 0, 0.46 }, { 1.39, 0.054, 0.064, -0.34, 0.89 } })
    end
    f:drive(0.54, 0, 1.07, 0.33)
    f:drive(0, -0.10, 1.03, 0.24)
end

-- Salvage tugs and ore cutters have an open maw between hydraulic arms.
---@param f ShipModelFrame
---@param kind string
local function industrial(f, kind)
    local barge = kind == "scarab"
    local tug = kind == "worker" or kind == "hiredWorker"
    local reach = tug and -0.84 or -1.04
    local jaw = barge and 0.74 or 0.61
    f:profile(f.hull, {
        { -0.59, 0.23, 0.15, 0.08 }, { -0.36, 0.43, 0.39, 0.07 },
        { 0.08, 0.78, 0.57 }, { 0.49, 0.86, 0.56 }, { 0.80, 0.71, 0.43 },
    })
    f:bridge(0.62, -0.06, 0.30)
    f:profile(f.hull, {
        { reach + 0.12, 0.11, 0.17, -0.11, jaw }, { -0.42, 0.19, 0.30, -0.11, jaw },
        { -0.06, 0.27, 0.44, -0.035, 0.64 }, { 0.52, 0.23, 0.40, 0, 0.68 },
        { 0.82, 0.18, 0.32, 0, 0.58 },
    }, true)
    f:brace({ jaw - 0.12, -0.20, reach + 0.10 }, { 0.38, -0.22, -0.07 }, 0.087)
    f:brace({ jaw, 0.045, reach + 0.10 }, { 0.68, 0.36, -0.06 }, 0.064)
    f.trim:addPrism(f:point(jaw, -0.11, reach + 0.107), f.l * 0.23,
        { radiusA = f.h * 0.40, radiusB = f.h * 0.29, mirror = true, sides = 10 })
    f.glow:addPrism(f:point(jaw, -0.11, reach), f.l * 0.024, { radius = f.h * 0.235, mirror = true })
    for i = -1, 1 do
        f:box(f.trim, jaw + i * 0.11, -0.11, reach - 0.02, 0.024, 0.23, 0.017, true)
    end
    if tug then
        f:wing(f.hull, { { 0.49, 0.20, 0.22, 0, 0.26 }, { 1.05, 0.13, 0.46, 0, 0.27 } })
        f:drive(0, 0, 1.03, 0.26)
    else
        for i = 0, barge and 2 or 1 do
            local z = 0.16 + 0.21 * i
            f.hull:addPrism(f:point(0.50, 0.03, z), f.h * 1.19, {
                axis = "y", radius = f.l * 0.10, sides = 8, mirror = true,
            })
            f.trim:addPrism(f:point(0.50, 0.63, z), f.h * 0.09, {
                axis = "y", radius = f.l * 0.085, mirror = true,
            })
        end
    end
    if barge then
        f:manifold(0.824, 0.49, 0.247, 0.885)
        f:drive(0.49, 0.247, 1.01, 0.198)
        f:drive(0.49, -0.247, 1.01, 0.198)
    else
        if not tug then f:manifold(0.818, 0.55, 0.14, 0.875) end
        f:drive(0.55, 0, 1.06, 0.31)
    end
end

-- Phoenix: forward scoops flare into two staggered, ribbed collector sails.
---@param f ShipModelFrame
local function harvester(f)
    f:profile(f.hull, {
        { -0.87, 0.12, 0.19, -0.18 }, { -0.32, 0.36, 0.40 },
        { 0.18, 0.43, 0.52 }, { 0.53, 0.32, 0.45 }, { 0.85, 0.18, 0.29 },
    })
    f:bridge(0.56, 0.14, 0.21)
    for _, sign in ipairs({ -1, 1 }) do
        local tip = sign > 0 and 1.14 or 0.89
        f:wing(f.hull, {
            { 0.21, 0.48, 0.16, 0.10 * sign, 0.01 }, { 0.61, 0.39, 0.12, 0.40 * sign, -0.24 },
            { tip, 0.10, 0.051, sign * 0.92, -0.91 },
        })
        for i = -1, 1 do
            f:brace({ 0.61, sign * 0.51, -0.24 + i * 0.24 }, { tip, sign * 0.93, -0.91 + i * 0.057 }, 0.038)
        end
        f:box(f.glow, tip, sign * 0.92, -0.95, 0.012, 0.042, 0.048, true)
    end
    f:wing(f.trim, { { 0.24, 0.31, 0.20, -0.02, 0.24 }, { 0.59, 0.19, 0.24, 0, 0.35 } })
    f:drive(0.51, 0, 0.69, 0.21)
    f:drive(0, 0, 1.05, 0.28)
end

-- Segmented field coils. Dark continuous conduit behind spaced ceramic
-- shoes, with a thin luminous inner winding.
---@param f ShipModelFrame
---@param z number
---@param radius number
---@param count integer
local function coil(f, z, radius, count)
    local r = radius * f.b
    local c = f:point(0, 0, z)
    f.trim:addTorus(c, r, r * 0.09, { axis = "z", ringSegs = count * 4, tubeSegs = 4, minorRy = r * 0.13 })
    f.glow:addTorus(c, r * 0.93, r * 0.027, { axis = "z", ringSegs = count * 4, tubeSegs = 4 })
    for i = 0, count - 1 do
        local angle = i * 2 * math.pi / count
        f.hull:addTorus(c, r * 1.03, r * 0.131, {
            axis = "z", ringSegs = 6, tubeSegs = 4, minorRy = r * 0.19,
            arcStart = angle + 0.34 / count, arcEnd = angle + 5.94 / count,
        })
    end
    for _, sign in ipairs({ -1, 1 }) do
        f:brace({ 0.16, 0.05 * sign, z + 0.067 },
            { radius * 0.78, radius * f.b / f.h * 0.62 * sign, z }, 0.082)
    end
end

---@param f ShipModelFrame
---@param kind string
local function extractor(f, kind)
    local planet = kind == "jormungandr"
    local reach = ShipModels.BOW_MUZZLE[kind]
    f:profile(f.hull, {
        { -0.45, 0.23, 0.24 }, { -0.22, 0.56, 0.41 }, { 0.18, 0.69, 0.56 },
        { 0.58, 0.77, 0.64 }, { 0.79, 0.61, 0.44 },
    })
    f:bridge(0.75, 0.49, 0.28)
    f.trim:addPrism(f:point(0, 0, -reach * 0.5 + 0.01), f.l * (reach - 0.02),
        { radiusA = f.b * 0.12, radiusB = f.b * 0.225, sides = 12 })
    f.glow:addPrism(f:point(0, 0, -reach + 0.015), f.l * 0.03, { radius = f.b * 0.088 })
    local count = planet and 5 or 3
    for i = 1, count do
        local z = -1.025 + 0.59 * (i - 1) / (count - 1)
        local r = f.b * (0.18 + i * 0.029)
        f.hull:addPrism(f:point(0, 0, z), f.l * 0.067, { radiusA = r * 0.79, radiusB = r })
        f.glow:addPrism(f:point(0, 0, z + 0.036), f.l * 0.012, { radius = r * 0.88 })
    end
    -- Wide, level shelves clear the forward capital barbettes and the coils.
    f:profile(f.hull, {
        { -0.42, 0.12, 0.09, 0.14, 0.34 }, { -0.34, 0.25, 0.19, 0.29, 0.34 },
        { -0.12, 0.26, 0.21, 0.31, 0.34 }, { -0.06, 0.15, 0.13, 0.19, 0.34 },
    }, true)
    coil(f, planet and 0.215 or 0.30, 0.99, 8)
    if planet then coil(f, 0.42, 1.05, 8) end
    f:profile(f.hull, {
        { 0.27, 0.087, 0.25, 0, 0.68 }, { 0.48, 0.18, 0.47, 0, 0.68 },
        { 0.76, 0.17, 0.39, 0, 0.65 },
    }, true)
    f:drive(0.45, 0, 0.95, 0.30)
    f:drive(0, -0.19, 0.92, 0.24)
end

-- Sphinx and the autonomous scout use a faceted sensor head, with an
-- array of small lenses and articulated feelers around the main optic.
---@param f ShipModelFrame
---@param kind string
local function survey(f, kind)
    local drone = kind == "drone"
    f:profile(f.hull, {
        { -0.83, 0.21, 0.39 }, { -0.53, 0.48, 0.67 }, { -0.24, 0.52, 0.57 },
        { 0.11, 0.24, 0.36 }, { 0.68, 0.21, 0.27 }, { 0.83, 0.14, 0.20 },
    })
    f.trim:addPrism(f:point(0, 0, -0.82), f.l * 0.14, { radius = f.h * 0.40, sides = 12 })
    f.glow:addPrism(f:point(0, 0, -0.89), f.l * 0.04, { radius = f.h * 0.27, sides = 12 })
    for i = -1, 1 do
        f.glow:addPrism(f:point(0.225, i * 0.19, -0.77), f.l * 0.10,
            { radius = f.h * 0.076, mirror = true })
    end
    for _, sign in ipairs({ -1, 1 }) do
        f:wing(f.hull, {
            { 0.28, 0.23, 0.17, 0.12 * sign, -0.43 }, { 0.67, 0.13, 0.11, 0.52 * sign, -0.28 },
            { 0.82, 0.058, 0.06, 0.43 * sign, drone and 0.25 or -0.05 },
        })
        local joint = { 0.54, 0.82 * sign, 0.57 }
        f:brace({ 0.29, 0.35 * sign, -0.30 }, joint, 0.068)
        f:brace(joint, { 0.36, 0.54 * sign, 0.96 }, 0.041)
        f:box(f.glow, 0.36, 0.54 * sign, 0.96, 0.018, 0.039, 0.021, true)
    end
    if drone then
        f:wing(f.hull, { { 0.14, 0.19, 0.14, 0, 0.22 }, { 0.64, 0.11, 0.084, 0.06, 0.26 } })
    else
        f:wing(f.hull, {
            { 0.10, 0.20, 0.17, 0.14, 0.12 }, { 0.55, 0.17, 0.125, 0.13, 0.16 },
            { 0.74, 0.10, 0.08, 0.10, 0.19 },
        })
        coil(f, 0.37, 0.86, 6)
        f:bridge(0.67, -0.37, 0.20)
    end
    f:drive(0, 0, 0.99, 0.25)
end

-- Three twin-hull ships, each built around a different payload.
---@param f ShipModelFrame
---@param kind string
local function twin(f, kind)
    local rail = kind == "basilisk"
    local carrier = kind == "titan"
    local x = rail and 0.40 or 0.58
    local width = rail and 0.22 or 0.39
    f:profile(f.hull, {
        { rail and -0.42 or -0.66, 0.21, 0.14, -0.13 }, { -0.23, 0.59, 0.26, -0.04 },
        { 0.34, 0.76, 0.45 }, { 0.76, 0.48, 0.38 }, { 0.86, 0.29, 0.26 },
    })
    f:profile(f.hull, {
        { -1.02, width * (rail and 0.32 or 0.71), rail and 0.14 or 0.31, -0.08, x },
        { -0.58, width, 0.40, -0.02, x }, { -0.01, width, 0.49, 0, x },
        { 0.54, width, 0.52, 0, x }, { 0.83, width * 0.84, 0.36, -0.04, x },
    }, true)
    if rail then
        f:profile(f.trim, {
            { -1.12, 0.065, 0.11, 0, 0.29 }, { -0.39, 0.098, 0.22, 0, 0.23 },
            { 0.06, 0.11, 0.22, 0, 0.18 },
        }, true)
        -- Accelerator coils nest inside the booms, with a coolant return
        -- on top and a pair of heat exchangers downstream of the gun beds.
        f:brace({ 0.29, 0.096, -1.10 }, { 0.23, 0.221, -0.39 }, 0.036)
        for i, z in ipairs({ -1.044, -0.89, -0.685, -0.553, -0.421 }) do
            local t = (z + 1.12) / 0.73
            local cx = 0.29 - t * 0.06
            f.hull:addBeveledBox(f:point(cx, 0, z), f:point(0.081 + t * 0.032, 0.157 + t * 0.11,
                i == 2 and 0.048 or 0.028), f.h * 0.054, { mirror = true })
            f:box(f.glow, cx - 0.082 - t * 0.032, 0, z, 0.006, 0.087, 0.012, true)
        end
        f:vent(x, 0.51, 0.412, 0.091, 0.097, 5)
        f:brace({ 0.401, 0.505, 0.50 }, { 0.401, 0.384, 0.735 }, 0.043)
        f:wing(f.hull, { { 0.40, 0.34, 0.19, 0, 0.39 }, { 0.96, 0.13, 0.10, -0.30, 0.68 } })
        f:bridge(0.56, 0.34, 0.22)
        f:drive(x, 0, 1.04, 0.32)
    elseif carrier then
        -- Long launch trenches, recessed guide lights and an offset island.
        f:profile(f.hull, {
            { 0.03, 0.116, 0.11, 0.33, -0.21 }, { 0.30, 0.16, 0.18, 0.51, -0.21 },
            { 0.62, 0.15, 0.21, 0.51, -0.21 },
        })
        f:bridge(0.77, 0.40, 0.19, -0.23)
        for _, side in ipairs({ -1, 1 }) do
            local edge = x + side * 0.207
            f:profile(f.hull, {
                { -0.97, 0.046, 0.13, 0.32, edge }, { -0.59, 0.081, 0.15, 0.49, edge },
                { 0.65, 0.081, 0.13, 0.51, edge }, { 0.84, 0.047, 0.08, 0.37, edge },
            }, true)
            for i = 0, 12 do
                f:box(f.glow, edge, 0.641, -0.59 + i * 0.10, 0.01, 0.009, i % 4 == 0 and 0.021 or 0.008, true)
            end
        end
        f:box(f.trim, x, 0.492, 0.01, 0.15, 0.05, 0.69, true)
        f:drive(0.32, -0.10, 1.06, 0.30)
        f:drive(0.74, -0.05, 1.02, 0.245, "blade")
    else
        f:bridge(0.55, 0.27, 0.24)
        for i = 0, 3 do
            local z = -0.71 + i * 0.39
            f.hull:addBeveledBox(f:point(0.86, 0, z), f:point(0.19, 0.41, 0.175),
                f.h * 0.19, { mirror = true, aftScale = 0.79 })
            f:box(f.trim, 1.022, 0, z, 0.029, 0.128, 0.113, true)
            f:box(f.glow, 1.055, 0, z, 0.006, 0.024, 0.085, true)
        end
        f:vent(x, 0.51, 0.42, 0.14, 0.15, 6)
        f:manifold(0.865, x, 0.225, 0.89)
        f:drive(x, 0.225, 1.01, 0.181)
        f:drive(x, -0.225, 1.01, 0.181)
    end
end

-- Wisp: a needle on two long drive trunks. One crate rides in a belly
-- cradle, and everything else was left behind to save weight.
---@param f ShipModelFrame
local function courier(f)
    f:profile(f.hull, {
        { -1.10, 0.03, 0.05, -0.08 }, { -0.74, 0.15, 0.20, -0.04 }, { -0.30, 0.27, 0.38, 0.03 },
        { 0.20, 0.25, 0.42, 0.08 }, { 0.70, 0.17, 0.30, 0.10 }, { 0.92, 0.08, 0.14, 0.10 },
    })
    f:profile(f.trim, { { -1.05, 0.012, 0.02, -0.01 }, { -0.60, 0.05, 0.03, 0.19 }, { -0.36, 0.05, 0.03, 0.30 } })
    f:canopy(0.40, -0.18)
    -- A spine fairs the canopy into the tail, between two coolant lines
    f:profile(f.hull, {
        { 0.10, 0.05, 0.05, 0.50 }, { 0.30, 0.085, 0.09, 0.51 }, { 0.62, 0.07, 0.10, 0.42 }, { 0.88, 0.03, 0.05, 0.27 },
    })
    f:brace({ 0.13, 0.47, 0.16 }, { 0.11, 0.40, 0.56 }, 0.035)
    f:brace({ 0.11, 0.40, 0.56 }, { 0.06, 0.24, 0.84 }, 0.035)
    -- Drive trunks, half the ship's length, each breathing through a scoop
    local trunk = {
        { -0.36, 0.105, 0.19, -0.02, 0.56 }, { -0.12, 0.18, 0.32, 0, 0.58 }, { 0.30, 0.22, 0.42, 0.02, 0.60 },
        { 0.74, 0.21, 0.40, 0.02, 0.60 }, { 0.90, 0.17, 0.33, 0.02, 0.60 },
    }
    f:profile(f.hull, trunk, true)
    f:lathe(f.trim, 0.56, -0.02, {
        { -0.352, 0.03 }, { -0.352, 0.15 }, { -0.41, 0.17 }, { -0.43, 0.20 }, { -0.42, 0.235 }, { -0.33, 0.25 },
    }, 16)
    f.trim:addPrism(f:point(0.56, -0.02, -0.40), f.l * 0.10, { radiusA = f.h * 0.012, radiusB = f.h * 0.085,
        sides = 12, mirror = true })
    f:ports(trunk, 0.05, 0.02, 0.50, 7, 0.045)
    f:box(f.trim, 0.815, -0.13, 0.30, 0.012, 0.030, 0.30, true)
    f:vent(0.60, 0.44, 0.46, 0.10, 0.16, 6)
    -- Pylons: a broad one ahead, and pumps between the drives
    f:wing(f.hull, { { 0.16, 0.24, 0.17, 0.08, 0.06 }, { 0.50, 0.19, 0.13, 0.02, 0.10 } })
    f:wing(f.trim, { { 0.16, 0.05, 0.22, 0.08, -0.04 }, { 0.48, 0.04, 0.17, 0.02, 0.02 } })
    f:wing(f.hull, { { 0.10, 0.10, 0.12, 0.10, 0.64 }, { 0.50, 0.11, 0.14, 0.04, 0.66 } })
    f:manifold(0.83, 0.60, 0.10, 0.86)
    -- Canards forward, blades aft
    f:wing(f.hull, { { 0.14, 0.12, 0.08, -0.02, -0.62 }, { 0.62, 0.035, 0.03, -0.12, -0.44 } })
    f:wing(f.hull, { { 0.72, 0.24, 0.12, 0.12, 0.52 }, { 1.05, 0.12, 0.08, 0.72, 0.76 }, { 1.18, 0.03, 0.03, 1.10, 0.96 } })
    f:wing(f.hull, { { 0.72, 0.16, 0.10, -0.12, 0.58 }, { 0.96, 0.05, 0.05, -0.62, 0.78 } })
    f:box(f.glow, 1.18, 1.10, 0.95, 0.012, 0.035, 0.028, true)
    -- The crate, strapped into its cradle
    f.hull:addBeveledBox(f:point(0, -0.72, 0.10), f:point(0.26, 0.30, 0.22), 0.06 * f.h, { ao = 0.95 })
    for _, z in ipairs({ -0.03, 0.10, 0.23 }) do
        f.trim:addBeveledBox(f:point(0, -0.72, z), f:point(0.275, 0.325, 0.013), 0.07 * f.h, { ao = 0.7 })
        f:box(f.trim, 0.279, -0.62, z, 0.016, 0.06, 0.020, true)
    end
    f:box(f.trim, 0, -0.39, 0.10, 0.13, 0.05, 0.27)
    f:brace({ 0.16, -0.10, -0.12 }, { 0.22, -0.52, -0.06 }, 0.05)
    f:brace({ 0.16, -0.10, 0.34 }, { 0.22, -0.52, 0.27 }, 0.05)
    f:drive(0.60, 0.02, 1.10, 0.36, "vector")
end

-- Banshee: a throat between two fans of tuned aerials, spread from the wrist
-- of each boom like the fingers of a bat's wing.
---@param f ShipModelFrame
local function jammer(f)
    local body = {
        { -0.46, 0.10, 0.20 }, { -0.28, 0.24, 0.46 }, { 0.12, 0.31, 0.60, 0.04 },
        { 0.56, 0.25, 0.48, 0.02 }, { 0.84, 0.15, 0.28 },
    }
    f:profile(f.hull, body)
    f:canopy(0.58, 0.12)
    -- The horn: a corrugated bell, open to a lit throat
    f:lathe(f.trim, 0, -0.06, {
        { -0.50, 0.04 }, { -0.50, 0.17 }, { -0.57, 0.20 }, { -0.575, 0.26 }, { -0.635, 0.29 }, { -0.64, 0.35 },
        { -0.70, 0.39 }, { -0.705, 0.45 }, { -0.775, 0.52 }, { -0.79, 0.57 },
    }, 24)
    f:lathe(f.hull, 0, -0.06, {
        { -0.79, 0.57 }, { -0.80, 0.61 }, { -0.785, 0.65 }, { -0.745, 0.65 }, { -0.735, 0.58 }, { -0.62, 0.43 },
        { -0.52, 0.34 }, { -0.36, 0.31 },
    }, 24)
    f.glow:addPrism(f:point(0, -0.06, -0.505), f.l * 0.016, { radius = f.h * 0.115, sides = 16 })
    for i = 0, 5 do -- stays, from the lip to the collar
        local a = (i + 0.5) * math.pi / 3
        local c, d = math.cos(a) * f.h, math.sin(a) * f.h
        f.trim:addStrut({ c * 0.62, d * 0.62 - 0.06 * f.h, -0.755 * f.l }, { c * 0.40, d * 0.40 - 0.06 * f.h, -0.40 * f.l },
            f.h * 0.032, { sides = 6 })
    end
    f:lathe(f.trim, 0, -0.06, { { -0.45, 0.30 }, { -0.44, 0.44 }, { -0.39, 0.44 }, { -0.38, 0.30 } }, 16)
    -- Arm that carries the aerials. Its leading edge runs out flush with the
    -- housing of the first one.
    f:wing(f.hull, {
        { 0.12, 0.34, 0.24, 0, 0.14 }, { 0.42, 0.265, 0.20, 0.04, 0.065 },
        { 0.64, 0.186, 0.16, 0.08, -0.086 }, { 0.76, 0.084, 0.13, 0.10, -0.193 },
    })
    -- Each aerial: a housing in the arm's edge, a stiff lower mast, insulators,
    -- and a thin whip with a lamp at its end. Rows are the root, the bearing
    -- (degrees from dead ahead, outboard) and the length in half-beams. The
    -- leading one stands square to the hull; each one inboard of it points
    -- further astern, and its whip bends further aft.
    for _, tine in ipairs({
        { 0.765, -0.245, 90, 0.67 }, { 0.755, -0.155, 107, 0.66 }, { 0.725, -0.06, 124, 0.64 },
        { 0.670, 0.03, 141, 0.64 }, { 0.600, 0.11, 158, 0.70 },
    }) do
        local root = f:point(tine[1], 0.02 + 0.09 * tine[1], tine[2])
        local mast, whip = math.rad(tine[3]), math.rad(tine[3] + (tine[3] - 90) * 0.12)
        local reach = tine[4] * f.b
        ---@param from number[]
        ---@param bearing number
        ---@param distance number
        ---@return number[]
        local function along(from, bearing, distance)
            return { from[1] + math.sin(bearing) * distance, from[2], from[3] - math.cos(bearing) * distance }
        end
        local joint = along(root, mast, reach * 0.46)
        local tip = along(joint, whip, reach * 0.54)
        f.hull:addBeveledBox(along(root, mast, f.l * 0.02), { f.b * 0.043, f.h * 0.155, f.l * 0.09 }, f.h * 0.04,
            { mirror = true, foreScale = 0.72, yaw = -mast })
        f.hull:addStrut(root, joint, f.h * 0.058, { mirror = true, sides = 8 })
        f.trim:addStrut(joint, tip, f.h * 0.031, { mirror = true, sides = 6, ao = 0.95 })
        for i = 0, 2 do
            f.trim:addPrism(along(joint, whip, f.l * 0.022 * i), f.l * 0.011, { radius = f.h * (0.092 - i * 0.012),
                sides = 10, mirror = true, ao = 0.9, yaw = -whip })
        end
        f.trim:addPrism(along(tip, whip, f.l * -0.03), f.l * 0.018, { radius = f.h * 0.055, sides = 8, mirror = true,
            yaw = -whip })
        f.glow:addPrism(along(tip, whip, f.l * 0.012), f.l * 0.026, { radiusA = f.h * 0.014, radiusB = f.h * 0.040,
            sides = 8, mirror = true, yaw = -whip })
    end
    -- The bus that feeds them, along the arm
    f:conduit(f.trim, { { 0.27, 0.22, 0.10 }, { 0.44, 0.28, 0.05 }, { 0.62, 0.28, -0.06 }, { 0.73, 0.25, -0.19 } }, 0.040, 0.030)
    f:ports(body, 0.04, -0.12, 0.40, 6, 0.030)
    -- Dorsal and ventral stabilisers
    f:profile(f.hull, { { 0.18, 0.02, 0.10, 0.66 }, { 0.54, 0.035, 0.36, 0.86 }, { 0.90, 0.025, 0.24, 1.12 } })
    f:profile(f.hull, { { 0.24, 0.02, 0.08, -0.55 }, { 0.58, 0.03, 0.22, -0.70 }, { 0.84, 0.02, 0.12, -0.82 } })
    f:box(f.glow, 0, 1.36, 0.895, 0.010, 0.022, 0.018)
    f:profile(f.hull, { { 0.10, 0.07, 0.20, 0, 0.42 }, { 0.40, 0.13, 0.33, 0, 0.42 }, { 0.80, 0.085, 0.21, 0, 0.42 } }, true)
    f:vent(0.42, 0.33, 0.46, 0.065, 0.11, 6)
    f:manifold(0.80, 0.42, 0.10, 0.76)
    f:drive(0.42, 0, 0.95, 0.17, "impeller")
end

-- Gargoyle: a hunched shell with four arms, each ending in a gun platform.
-- It perches: lift nozzles under every platform hold it still, and the two
-- after ones carry drives of their own.
---@param f ShipModelFrame
local function sentinel(f)
    local body = {
        { -0.80, 0.18, 0.18, -0.26 }, { -0.52, 0.38, 0.40, -0.10 }, { -0.08, 0.52, 0.60, 0.08 },
        { 0.40, 0.46, 0.54, 0.16 }, { 0.76, 0.28, 0.32, 0.10 },
    }
    f:profile(f.hull, body)
    -- Overlapping back plates, each with its after edge lifted over the next
    for i, plate in ipairs({ { -0.50, 0.33, 0.27 }, { -0.24, 0.42, 0.52 }, { 0.03, 0.45, 0.64 }, { 0.30, 0.41, 0.64 } }) do
        local z, w, y = plate[1], plate[2], plate[3]
        f:profile(f.hull, {
            { z, w * 0.80, 0.05, y - 0.02 }, { z + 0.045, w * 0.97, 0.13, y + 0.03 },
            { z + 0.235, w * 1.04, 0.14, y + 0.09 }, { z + 0.275, w * 0.98, 0.09, y + 0.10 },
        })
        f:box(f.trim, 0, y + 0.06, z + 0.285, w * 0.80, 0.055, 0.020)
        f:box(f.trim, w * 0.72, y + 0.19, z + 0.13, 0.030, 0.045, 0.060, true)
        if i == 2 then f:box(f.glow, 0, y + 0.225, z + 0.10, 0.10, 0.012, 0.010) end
    end
    -- Brow and two eyes
    f:profile(f.hull, { { -0.90, 0.20, 0.05, 0.02 }, { -0.66, 0.36, 0.09, 0.22 }, { -0.44, 0.30, 0.08, 0.40 } })
    f:box(f.trim, 0, -0.08, -0.775, 0.19, 0.09, 0.03)
    f:box(f.glow, 0.105, -0.055, -0.805, 0.058, 0.022, 0.006, true)
    f:profile(f.hull, { { -0.86, 0.10, 0.05, -0.33 }, { -0.70, 0.20, 0.10, -0.40 }, { -0.36, 0.22, 0.10, -0.56 } })
    -- Ventral keel, with its own row of cooling slots
    f:profile(f.trim, { { -0.30, 0.10, 0.10, -0.50 }, { 0.10, 0.20, 0.16, -0.56 }, { 0.52, 0.14, 0.12, -0.42 } })
    f:ports(body, 0.06, 0.02, 0.24, 3, 0.035)
    for _, s in ipairs({ -1, 1 }) do
        local fore = s < 0
        local z, y = fore and -0.46 or 0.56, fore and -0.28 or 0.02
        local root = fore and -0.16 or 0.30
        f:wing(f.hull, {
            { 0.30, 0.17, 0.26, 0.02, root }, { 0.62, 0.12, 0.20, y * 0.4 + 0.18, (root + z) * 0.5 },
            { 0.88, 0.13, 0.18, y, z },
        })
        -- An elbow joint, and the ram that works it
        local bend = { 0.62, y * 0.4 + 0.18, (root + z) * 0.5 }
        f.trim:addPrism(f:point(unpack(bend)), f.l * 0.19, { radius = f.h * 0.235, sides = 12, mirror = true })
        f:brace({ 0.36, -0.22, root }, { 0.84, y - 0.10, z }, 0.055)
        f:brace({ 0.36, -0.22, root }, { 0.60, (y - 0.32) * 0.5, (root + z) * 0.5 }, 0.085)
        -- Gun platform at the wrist, with a lift nozzle under it
        f.trim:addPrism(f:point(0.92, y, z), f.h * 0.42, { axis = "y", radius = f.b * 0.20, sides = 16, mirror = true })
        f.hull:addPrism(f:point(0.92, y + 0.20, z), f.h * 0.16, { axis = "y", radiusA = f.b * 0.23, radiusB = f.b * 0.17,
            sides = 16, mirror = true })
        f.hull:addPrism(f:point(0.92, y - 0.15, z), f.h * 0.11, { axis = "y", radius = f.b * 0.215, sides = 16, mirror = true })
        f.trim:addPrism(f:point(0.92, y - 0.30, z), f.h * 0.20, { axis = "y", radiusA = f.b * 0.135, radiusB = f.b * 0.10,
            sides = 16, mirror = true, capA = false })
        for _, side in ipairs({ -1, 1 }) do
            f.glow:addTorus(f:point(side * 0.92, y - 0.02, z), f.b * 0.201, f.b * 0.005,
                { axis = "y", ringSegs = 24, tubeSegs = 4 })
            f.trim:addTorus(f:point(side * 0.92, y - 0.40, z), f.b * 0.128, f.b * 0.016,
                { axis = "y", ringSegs = 16, tubeSegs = 6 })
            f.glow:addPrism(f:point(side * 0.92, y - 0.24, z), f.h * 0.02, { axis = "y", radius = f.b * 0.075, sides = 16 })
        end
        for i = 0, 5 do -- shoes round the platform
            local a = (i + 0.5) * math.pi / 3
            f.trim:addBox({ f.b * (0.92 + 0.207 * math.cos(a)), f.h * (y + 0.07), f.l * z + f.b * 0.207 * math.sin(a) },
                { f.b * 0.020, f.h * 0.06, f.b * 0.038 }, { yaw = -a, mirror = true, ao = 0.75 })
        end
    end
    f:vent(0, 0.53, 0.66, 0.16, 0.08, 5)
    f:manifold(0.76, 0.30, 0.08, 0.72)
    f:drive(0.92, 0.02, 0.98, 0.18, "bell")
    f:drive(0.30, 0.08, 0.96, 0.20, "bell")
    f:drive(0, -0.22, 0.95, 0.15, "bell")
end

-- Gorgon: one great lens at the bow, and the feed lines that power it
-- coiling back over the hull.
---@param f ShipModelFrame
local function gazer(f)
    local body = {
        { -0.62, 0.30, 0.30 }, { -0.40, 0.50, 0.46 }, { 0.02, 0.56, 0.50 }, { 0.44, 0.64, 0.46 },
        { 0.74, 0.60, 0.40 }, { 0.90, 0.40, 0.28 },
    }
    f:profile(f.hull, body)
    -- A stepped spine from the lens to the bridge
    f:profile(f.hull, {
        { -0.44, 0.10, 0.07, 0.42 }, { -0.28, 0.20, 0.12, 0.47 }, { 0.10, 0.23, 0.13, 0.52 }, { 0.40, 0.17, 0.10, 0.50 },
    })
    f:vent(0, 0.62, -0.08, 0.10, 0.14, 7)
    f:profile(f.trim, { { -0.50, 0.12, 0.08, -0.44 }, { 0.00, 0.24, 0.14, -0.52 }, { 0.50, 0.20, 0.12, -0.46 } })
    f:bridge(0.62, 0.48, 0.24)
    f:ports(body, 0.03, -0.34, 0.06, 9, 0.024)
    -- The eye: a lens at the bottom of a stepped barrel, behind a segmented iris
    local r = 0.66
    f:lathe(f.trim, 0, 0, {
        { -0.80, 0.05 * r }, { -0.80, 0.52 * r }, { -0.86, 0.56 * r }, { -0.865, 0.66 * r }, { -0.92, 0.70 * r },
        { -0.925, 0.80 * r }, { -0.975, 0.86 * r }, { -0.98, 0.94 * r }, { -0.96, 1.0 * r }, { -0.63, 0.66 * r },
    }, 24)
    f.glow:addPrism(f:point(0, 0, -0.81), f.l * 0.03, { radiusA = r * f.h * 0.34, radiusB = r * f.h * 0.50, sides = 24 })
    f.glow:addTorus(f:point(0, 0, -0.893), r * f.h * 0.685, r * f.h * 0.014, { axis = "z", ringSegs = 32, tubeSegs = 4 })
    for i = 0, 7 do
        local a = i * math.pi / 4
        f.hull:addTorus(f:point(0, 0, -0.97), r * f.h * 1.02, r * f.h * 0.15, {
            axis = "z", ringSegs = 6, tubeSegs = 6, minorRy = f.l * 0.050, arcStart = a + 0.06, arcEnd = a + math.pi / 4 - 0.06,
        })
        -- The iris's rams, down the outside of the barrel
        local c, d = math.cos(a) * f.h * r, math.sin(a) * f.h * r
        f.trim:addStrut({ c * 0.98, d * 0.98, -0.93 * f.l }, { c * 0.76, d * 0.76, -0.64 * f.l }, f.h * 0.030, { sides = 6 })
    end
    f:lathe(f.trim, 0, 0, { { -0.665, 0.40 }, { -0.655, 0.54 }, { -0.61, 0.54 }, { -0.60, 0.40 } }, 20)
    -- Feed lines: each leaves the iris, bows outward and dives into a socket
    -- in the hull, with a lit band round it at its widest
    for _, path in ipairs({
        { { 0.20, 0.54, -0.92 }, { 0.46, 0.98, -0.60 }, { 0.52, 1.02, -0.30 }, { 0.40, 0.78, -0.04 }, { 0.34, 0.42, 0.14 } },
        { { 0.38, 0.30, -0.92 }, { 0.84, 0.56, -0.62 }, { 0.98, 0.62, -0.26 }, { 0.88, 0.44, 0.08 }, { 0.56, 0.24, 0.28 } },
        { { 0.39, -0.24, -0.92 }, { 0.88, -0.48, -0.66 }, { 1.06, -0.54, -0.28 }, { 0.94, -0.38, 0.10 }, { 0.56, -0.20, 0.32 } },
        { { 0.20, -0.54, -0.92 }, { 0.42, -0.96, -0.64 }, { 0.50, -1.00, -0.34 }, { 0.42, -0.74, -0.04 }, { 0.34, -0.40, 0.14 } },
    }) do
        f:conduit(f.hull, path, 0.098, 0.074)
        local mid, socket = path[3], path[5]
        f.glow:addPrism(f:point(mid[1], mid[2], mid[3] - 0.004), f.l * 0.007, { radius = f.h * 0.121, sides = 12, mirror = true })
        f.trim:addPrism(f:point(unpack(socket)), f.l * 0.07, { radius = f.h * 0.16, sides = 10, mirror = true })
    end
    -- Drive blocks on the quarters, intakes ahead and heat sinks above
    local block = {
        { 0.12, 0.08, 0.14, 0, 0.70 }, { 0.42, 0.20, 0.38, 0, 0.74 }, { 0.86, 0.17, 0.33, 0, 0.72 },
    }
    f:profile(f.hull, block, true)
    f:profile(f.trim, { { 0.10, 0.045, 0.09, 0, 0.72 }, { 0.30, 0.10, 0.16, 0, 0.83 }, { 0.50, 0.04, 0.10, 0, 0.92 } }, true)
    f:ports(block, 0.04, 0.50, 0.72, 5, 0.040)
    f:vent(0.73, 0.39, 0.56, 0.10, 0.14, 6)
    f:manifold(0.885, 0.72, 0.12, 0.84)
    f:drive(0.72, 0, 1.03, 0.29)
    f:drive(0, -0.02, 1.08, 0.25)
end

-- Selkie: a smooth false skin in four shells, standing a hand's breadth off
-- the dark ship inside it.
---@param f ShipModelFrame
local function selkie(f)
    -- The ship inside
    local inner = {
        { -0.98, 0.10, 0.10 }, { -0.60, 0.40, 0.32 }, { 0, 0.60, 0.46 }, { 0.50, 0.62, 0.46 }, { 0.92, 0.40, 0.32 },
    }
    f:profile(f.trim, inner)
    -- Its skin: upper and lower shells either side of a lit seam
    f:profile(f.hull, {
        { -1.08, 0.05, 0.05, 0.06, 0.07 }, { -0.74, 0.20, 0.18, 0.20, 0.24 }, { -0.30, 0.31, 0.26, 0.32, 0.38 },
        { 0.02, 0.35, 0.28, 0.36, 0.44 },
    }, true)
    f:profile(f.hull, {
        { 0.07, 0.36, 0.29, 0.37, 0.45 }, { 0.46, 0.34, 0.27, 0.36, 0.45 }, { 0.80, 0.24, 0.19, 0.28, 0.38 },
        { 0.94, 0.14, 0.10, 0.22, 0.32 },
    }, true)
    f:profile(f.hull, {
        { -1.04, 0.05, 0.05, -0.10, 0.07 }, { -0.70, 0.21, 0.16, -0.22, 0.24 }, { -0.20, 0.34, 0.24, -0.34, 0.40 },
        { 0.40, 0.36, 0.25, -0.36, 0.44 }, { 0.80, 0.24, 0.17, -0.27, 0.38 }, { 0.94, 0.14, 0.09, -0.20, 0.32 },
    }, true)
    -- The seam: standoffs that hold the skin away, and light between them
    for i = 0, 10 do
        local z = -0.70 + i * 0.145
        f:box(f.glow, flank(inner, z) + 0.055, -0.01, z, 0.012, 0.018, 0.046, true)
        f:box(f.trim, flank(inner, z + 0.072) + 0.06, -0.01, z + 0.072, 0.045, 0.11, 0.013, true)
    end
    f:canopy(0.50, -0.44)
    -- The spine shows where the shells part: a coolant run and its vents
    f:profile(f.trim, { { -0.06, 0.05, 0.05, 0.52 }, { 0.14, 0.085, 0.10, 0.53 }, { 0.62, 0.075, 0.09, 0.47 }, { 0.86, 0.04, 0.05, 0.36 } })
    f:vent(0, 0.60, 0.34, 0.060, 0.17, 8)
    f:brace({ 0.105, 0.50, -0.04 }, { 0.115, 0.52, 0.42 }, 0.032)
    f:brace({ 0.115, 0.52, 0.42 }, { 0.085, 0.36, 0.84 }, 0.032)
    -- Flippers, each with a dark root the skin closes round
    f:wing(f.trim, { { 0.56, 0.20, 0.15, -0.12, 0.02 }, { 0.84, 0.13, 0.115, -0.25, 0.14 } })
    f:wing(f.hull, { { 0.66, 0.26, 0.11, -0.16, 0.02 }, { 1.02, 0.18, 0.08, -0.34, 0.24 }, { 1.26, 0.05, 0.03, -0.46, 0.50 } })
    f:wing(f.hull, { { 0.44, 0.18, 0.10, 0.20, 0.78 }, { 0.80, 0.10, 0.06, 0.38, 0.98 }, { 0.98, 0.03, 0.03, 0.46, 1.14 } })
    f:box(f.glow, 1.262, -0.46, 0.50, 0.008, 0.022, 0.034, true)
    f:box(f.glow, 0.982, 0.46, 1.14, 0.008, 0.022, 0.024, true)
    -- The guns it hides, behind shutters on the shoulders
    f:vent(0.42, 0.615, -0.10, 0.12, 0.10, 6)
    -- Drives, in a stern the skin does not reach
    f:profile(f.hull, { { 0.80, 0.16, 0.26, 0, 0.30 }, { 0.97, 0.13, 0.25, 0, 0.30 } }, true)
    f:manifold(0.90, 0.30, 0.10, 0.92)
    f:drive(0.30, 0, 1.08, 0.29, "vector")
end

-- Chimera: a keel with three open bays, and in each a part of a different
-- ship. Nothing matches, side to side or end to end.
---@param f ShipModelFrame
local function chimera(f)
    -- The keel, and a warship's prow on it
    f:profile(f.trim, { { -0.60, 0.20, 0.24 }, { -0.20, 0.24, 0.30 }, { 0.50, 0.26, 0.32 }, { 0.80, 0.24, 0.26 } })
    local prow = {
        { -1.08, 0.10, 0.16, -0.10 }, { -0.80, 0.36, 0.38, -0.04 }, { -0.50, 0.44, 0.46 }, { -0.34, 0.34, 0.36 },
    }
    f:profile(f.hull, prow)
    f:profile(f.hull, { { -1.00, 0.08, 0.06, -0.30 }, { -0.76, 0.22, 0.11, -0.42 }, { -0.44, 0.20, 0.09, -0.46 } })
    f:ports(prow, 0.02, -0.72, -0.48, 5, 0.028)
    f:canopy(0.42, -0.60)
    -- Bay frames, tied fore and aft by the lines that feed the bays
    for _, z in ipairs({ -0.30, 0.10, 0.50 }) do
        f.hull:addTorus(f:point(0, 0, z), f.h * 0.52, f.h * 0.075, { axis = "z", ringSegs = 16, tubeSegs = 6, minorRy = f.l * 0.026 })
        f:brace({ 0.20, 0.10, z }, { 0.62, 0.10, z }, 0.075)
        f:brace({ 0.20, -0.24, z }, { 0.56, -0.10, z }, 0.045)
        f:box(f.trim, 0.29, 0.30, z - 0.028, 0.034, 0.045, 0.012, true)
        f:box(f.glow, 0.29, 0.30, z - 0.042, 0.017, 0.018, 0.004, true)
    end
    f:conduit(f.trim, { { 0.18, -0.38, -0.40 }, { 0.25, -0.44, -0.10 }, { 0.25, -0.44, 0.30 }, { 0.22, -0.32, 0.62 } }, 0.055, 0.055)
    -- Port: a freighter's tank. Starboard: a gun deck. One each side.
    for i, z in ipairs({ -0.10, 0.30 }) do
        f.hull:addBeveledBox(f:point(-0.74, 0, z), f:point(0.28, 0.44, 0.16), 0.12 * f.b, { ao = i == 1 and 0.95 or 0.88 })
        for _, band in ipairs({ -0.09, 0.09 }) do
            f.trim:addBeveledBox(f:point(-0.74, 0, z + band), f:point(0.292, 0.462, 0.016), 0.122 * f.b, { ao = 0.7 })
            f:box(f.trim, -1.036, 0, z + band, 0.012, 0.07, 0.026)
        end
        f.trim:addPrism(f:point(-0.74, 0.46, z), f.h * 0.07, { axis = "y", radius = f.b * 0.085, sides = 12 })
        f:box(f.glow, -1.022, 0.18, z, 0.006, 0.030, 0.035)
    end
    f.trim:addStrut(f:point(-0.74, 0.55, -0.10), f:point(-0.74, 0.55, 0.30), f.h * 0.045, { sides = 8 })
    f:profile(f.hull, {
        { -0.56, 0.07, 0.10, -0.02, 0.72 }, { -0.28, 0.23, 0.28, 0, 0.74 }, { 0.20, 0.25, 0.32, 0, 0.74 },
        { 0.52, 0.17, 0.22, 0, 0.72 },
    })
    f:box(f.trim, 0.74, 0.29, -0.02, 0.15, 0.05, 0.16)
    for i = -2, 2 do f:box(f.trim, 0.74, 0.345, -0.02 + i * 0.058, 0.135, 0.018, 0.014) end
    f:box(f.trim, 0.975, 0.02, 0.05, 0.016, 0.075, 0.19)
    for i = -2, 2 do f:box(f.glow, 0.993, 0.02, 0.05 + i * 0.070, 0.004, 0.030, i % 2 == 0 and 0.026 or 0.016) end
    -- Dorsal: a harvester's folded arm over a repair bay
    f:profile(f.hull, { { -0.24, 0.10, 0.10, 0.50 }, { 0.04, 0.21, 0.18, 0.62 }, { 0.40, 0.18, 0.18, 0.62 }, { 0.58, 0.08, 0.10, 0.52 } })
    local shoulder, elbow, wrist = f:point(0.05, 0.76, 0.30), f:point(0.16, 1.18, 0.34), f:point(0.05, 1.02, -0.22)
    f.trim:addPrism(shoulder, f.h * 0.16, { axis = "y", radiusA = f.b * 0.13, radiusB = f.b * 0.09, sides = 12 })
    f.trim:addStrut(shoulder, elbow, f.h * 0.075, { sides = 8 })
    f.hull:addStrut(elbow, wrist, f.h * 0.060, { sides = 8 })
    f.trim:addPrism(elbow, f.b * 0.13, { axis = "x", radius = f.h * 0.120, sides = 16 })
    -- Its ram, its wrist, and three folded fingers round a work lamp
    f.trim:addStrut(f:point(0.13, 1.03, 0.30), f:point(0.10, 1.04, 0.02), f.h * 0.030, { sides = 6 })
    f.trim:addPrism(wrist, f.l * 0.045, { radius = f.h * 0.095, sides = 12 })
    for i = 0, 2 do
        local a = math.pi * (0.5 + i * 2 / 3)
        local c, d = math.cos(a) * f.h, math.sin(a) * f.h
        local knuckle = { wrist[1] + c * 0.125, wrist[2] + d * 0.125, wrist[3] - f.l * 0.060 }
        f.trim:addStrut({ wrist[1] + c * 0.06, wrist[2] + d * 0.06, wrist[3] - f.l * 0.015 }, knuckle, f.h * 0.028, { sides = 6 })
        f.trim:addStrut(knuckle, { wrist[1] + c * 0.045, wrist[2] + d * 0.045, wrist[3] - f.l * 0.125 }, f.h * 0.022, { sides = 6 })
    end
    f.glow:addPrism({ wrist[1], wrist[2], wrist[3] - f.l * 0.028 }, f.l * 0.014, { radius = f.h * 0.045, sides = 12 })
    -- Aft: two drives off one ship and a third off another
    f:profile(f.hull, { { 0.50, 0.34, 0.34 }, { 0.70, 0.66, 0.46 }, { 0.90, 0.56, 0.36 } })
    f:vent(0.40, 0.42, 0.77, 0.13, 0.08, 5)
    f:profile(f.trim, { { 0.60, 0.08, 0.08, 0.44 }, { 0.72, 0.13, 0.13, 0.46 }, { 0.92, 0.11, 0.11, 0.36 } })
    f:wing(f.hull, { { 0.50, 0.17, 0.14, 0, 0.72 }, { 1.02, 0.08, 0.07, -0.30, 0.90 } })
    f:box(f.glow, 1.022, -0.30, 0.90, 0.008, 0.030, 0.036, true)
    f:manifold(0.89, 0.46, 0.10, 0.86)
    f:drive(0.46, 0, 1.04, 0.27, "turbine")
    f:drive(0, 0.10, 1.12, 0.21, "blade")
end

-- Roc: a hangar under a pair of folded wings, and in each open bay a small
-- ship slung nose out.
---@param f ShipModelFrame
local function carrier(f)
    f:profile(f.hull, {
        { -1.04, 0.05, 0.12, 0.02 }, { -0.74, 0.17, 0.38, 0.05 }, { -0.20, 0.24, 0.54, 0.05 },
        { 0.40, 0.27, 0.58, 0.05 }, { 0.80, 0.22, 0.42, 0.04 }, { 0.92, 0.14, 0.28, 0.04 },
    })
    f:bridge(0.74, 0.44, 0.13)
    -- Roof wings, three plates each, stepping down and back
    f:wing(f.hull, { { 0.14, 0.62, 0.16, 0.46, 0.10 }, { 0.58, 0.52, 0.15, 0.40, 0.18 }, { 0.80, 0.42, 0.11, 0.26, 0.28 } })
    f:wing(f.hull, { { 0.80, 0.36, 0.13, 0.24, 0.32 }, { 0.98, 0.27, 0.11, -0.02, 0.44 }, { 1.06, 0.18, 0.07, -0.28, 0.54 } })
    for i = 0, 4 do
        local x = 0.22 + i * 0.14
        f:box(f.trim, x, 0.565 - i * 0.034, 0.12 + i * 0.03, 0.010, 0.03, 0.44 - i * 0.03, true)
    end
    -- Bay: floor rail, back wall and cradle arms
    f:wing(f.hull, { { 0.16, 0.42, 0.10, -0.44, 0.22 }, { 0.70, 0.34, 0.08, -0.42, 0.28 } })
    f:profile(f.hull, { { 0.40, 0.22, 0.42, 0, 0.55 }, { 0.62, 0.24, 0.46, 0, 0.55 }, { 0.86, 0.18, 0.34, 0, 0.54 } }, true)
    for i = 0, 5 do f:box(f.glow, 0.30 + i * 0.08, -0.33, -0.20, 0.014, 0.012, 0.012, true) end
    f:brace({ 0.55, 0.34, 0.06 }, { 0.55, 0.12, 0.06 }, 0.06)
    f:brace({ 0.55, 0.34, 0.30 }, { 0.55, 0.12, 0.30 }, 0.06)
    -- The chicks
    f:profile(f.hull, {
        { -0.62, 0.012, 0.03, -0.06, 0.55 }, { -0.36, 0.055, 0.12, -0.03, 0.55 }, { 0.02, 0.075, 0.17, 0, 0.55 },
        { 0.34, 0.055, 0.11, 0, 0.55 },
    }, true)
    f:profile(f.glow, { { -0.27, 0.018, 0.02, 0.10, 0.55 }, { -0.16, 0.036, 0.035, 0.13, 0.55 }, { -0.04, 0.02, 0.02, 0.15, 0.55 } }, true)
    for _, s in ipairs({ -1, 1 }) do
        f:profile(f.trim, {
            { -0.02, 0.05, 0.035, -0.04, 0.55 + s * 0.08 }, { 0.14, 0.07, 0.03, -0.09, 0.55 + s * 0.13 },
            { 0.28, 0.02, 0.02, -0.12, 0.55 + s * 0.19 },
        }, true)
    end
    f:drive(0.54, 0, 1.03, 0.27)
    f:drive(0, 0.02, 1.08, 0.24)
end

-- Cyclops: one enormous gun with an engine room bolted behind it. The
-- stern is a blank wall.
---@param f ShipModelFrame
local function siege(f)
    local bore = f.h * 0.50
    f.trim:addPrism(f:point(0, 0.16, -0.46), f.l * 1.16, { radiusA = bore * 0.70, radiusB = bore * 0.86, sides = 16 })
    for i, z in ipairs({ -1.02, -0.80, -0.58, -0.36, -0.14 }) do
        f.hull:addPrism(f:point(0, 0.16, z), f.l * (i == 1 and 0.11 or 0.13), { radiusA = bore * (0.94 + i * 0.03),
            radiusB = bore * (0.98 + i * 0.03), sides = 16 })
        f.glow:addPrism(f:point(0, 0.16, z + 0.10), f.l * 0.014, { radius = bore * 0.89, sides = 16 })
    end
    f.hull:addTorus(f:point(0, 0.16, -1.08), bore * 0.80, bore * 0.20, { axis = "z", ringSegs = 24, tubeSegs = 6 })
    f.trim:addPrism(f:point(0, 0.16, -1.079), f.l * 0.01, { radius = bore * 0.74, sides = 20 })
    f.glow:addPrism(f:point(0, 0.16, -1.086), f.l * 0.004, { radius = bore * 0.40, sides = 20 })
    -- Recoil rails and the cheeks that carry them
    f:profile(f.hull, {
        { -0.74, 0.07, 0.10, -0.28, 0.44 }, { -0.46, 0.17, 0.26, -0.22, 0.52 }, { 0.10, 0.30, 0.46, -0.10, 0.62 },
        { 0.56, 0.34, 0.60, 0, 0.62 }, { 0.84, 0.32, 0.56, 0, 0.60 },
    }, true)
    f:brace({ 0.34, 0.50, -0.70 }, { 0.34, 0.62, 0.16 }, 0.055)
    f:brace({ 0.40, -0.12, -0.70 }, { 0.46, -0.10, 0.04 }, 0.065)
    -- Breech and engine room
    f:profile(f.hull, {
        { -0.10, 0.44, 0.60, 0.12 }, { 0.12, 0.58, 0.82, 0.08 }, { 0.56, 0.62, 0.86, 0.04 }, { 0.86, 0.56, 0.74, 0 },
    })
    for i = 0, 2 do
        f.hull:addBeveledBox(f:point(0, 0.92, 0.10 + i * 0.22), f:point(0.30, 0.10, 0.08), f.h * 0.05)
        f:box(f.trim, 0.985, -0.02, 0.24 + i * 0.20, 0.03, 0.30, 0.06, true)
    end
    -- The wheelhouse, tucked under the barrel
    f:profile(f.hull, { { -0.44, 0.10, 0.10, -0.56 }, { -0.26, 0.22, 0.20, -0.62 }, { 0.20, 0.26, 0.24, -0.62 } })
    f:profile(f.glow, { { -0.425, 0.13, 0.018, -0.55 }, { -0.36, 0.19, 0.022, -0.56 } })
    -- The blank stern
    f.hull:addBeveledBox(f:point(0, 0.02, 0.90), f:point(0.94, 0.70, 0.05), f.h * 0.14)
    f:drive(0.70, -0.24, 1.05, 0.22, "bell")
    f:drive(0.30, -0.36, 1.05, 0.19, "bell")
end

-- Nidhogg: jaws at the bow to hold on beside a rift, and behind them the
-- retorts where remnant is boiled down.
---@param f ShipModelFrame
local function refinery(f)
    f:profile(f.hull, {
        { -0.52, 0.26, 0.40 }, { -0.36, 0.38, 0.52 }, { 0.20, 0.30, 0.40 }, { 0.62, 0.42, 0.50 }, { 0.90, 0.32, 0.36 },
    })
    -- Six hooked jaws round a dark throat
    f.trim:addPrism(f:point(0, 0, -0.60), f.l * 0.18, { radiusA = f.h * 0.52, radiusB = f.h * 0.40, sides = 12 })
    f.glow:addPrism(f:point(0, 0, -0.685), f.l * 0.014, { radius = f.h * 0.34, sides = 12 })
    for i = 0, 5 do
        local a = (i + 0.5) * math.pi / 3
        local c, s = math.cos(a), math.sin(a)
        ---@param r number
        ---@param z number
        ---@return number[]
        local function at(r, z) return { c * r * f.h, s * r * f.h, z * f.l } end
        f.hull:addStrut(at(0.54, -0.46), at(1.00, -0.66), f.h * 0.15, { sides = 6 })
        f.hull:addStrut(at(1.00, -0.66), at(0.96, -0.90), f.h * 0.12, { sides = 6 })
        f.hull:addStrut(at(0.96, -0.90), at(0.54, -1.10), f.h * 0.075, { sides = 6 })
        f.trim:addStrut(at(0.62, -0.62), at(0.90, -0.84), f.h * 0.045, { sides = 6 })
    end
    -- Retorts: three pairs of banded pressure vessels, piped to the spine
    for i, z in ipairs({ -0.16, 0.16, 0.48 }) do
        local r = f.h * (0.50 - 0.03 * i)
        f.hull:addPrism(f:point(0.70, 0.02, z), f.h * 1.02, { axis = "y", radius = r, sides = 14, mirror = true })
        for _, s in ipairs({ -1, 1 }) do
            f.hull:addPrism({ 0.70 * f.b, 0.02 * f.h + s * f.h * 0.62, z * f.l }, f.h * 0.22, {
                axis = "y", radiusA = s > 0 and r or r * 0.52, radiusB = s > 0 and r * 0.52 or r, sides = 14, mirror = true })
            f.trim:addPrism({ 0.70 * f.b, 0.02 * f.h + s * f.h * 0.42, z * f.l }, f.h * 0.07, {
                axis = "y", radius = r * 1.06, sides = 14, mirror = true })
        end
        f.glow:addPrism(f:point(0.70, 0.02, z), f.h * 0.05, { axis = "y", radius = r * 1.015, sides = 14, mirror = true })
        f:brace({ 0.70, 0.78, z }, { 0.30, 0.62, z + 0.08 }, 0.070)
        f:brace({ 0.70, -0.74, z }, { 0.30, -0.40, z + 0.08 }, 0.070)
    end
    -- Stack and spine pipes
    f:brace({ 0.13, 0.58, -0.30 }, { 0.13, 0.60, 0.70 }, 0.075)
    f.trim:addPrism(f:point(0, 0.98, 0.34), f.h * 0.86, { axis = "y", radiusA = f.h * 0.17, radiusB = f.h * 0.12, sides = 10 })
    f.glow:addPrism(f:point(0, 1.42, 0.34), f.h * 0.03, { axis = "y", radius = f.h * 0.085, sides = 10 })
    f:bridge(0.60, 0.70, 0.18)
    f:profile(f.hull, { { 0.58, 0.14, 0.28, 0, 0.44 }, { 0.90, 0.16, 0.32, 0, 0.46 } }, true)
    f:drive(0.46, 0, 1.04, 0.26, "bell")
end

local builders = {
    solo = interceptor, fighter = interceptor, pirate = interceptor, pirateScout = interceptor,
    wraith = interceptor, small = escort, security = escort, mercenary = escort,
    compact = naval, medium = naval, large = naval, capital = naval,
    trader = freighter, hiredTrader = freighter, pirateMerchant = freighter,
    blockadeRunner = freighter, behemoth = freighter,
    miner = industrial, pirateMiner = industrial, hiredMiner = industrial, scarab = industrial,
    worker = industrial, hiredWorker = industrial, phoenix = harvester, hiredHarvester = harvester,
    bakunawa = extractor, jormungandr = extractor, drone = survey, sphinx = survey,
    basilisk = twin, titan = twin, minotaur = twin,
    wisp = courier, banshee = jammer, gargoyle = sentinel, gorgon = gazer, selkie = selkie, chimera = chimera,
    roc = carrier, cyclops = siege, nidhogg = refinery,
}

local driveStyles = {
    [interceptor] = "vector", wraith = "blade", pirate = "torch", pirateScout = "torch",
    [industrial] = "bell", [freighter] = "bell", blockadeRunner = "vector", pirateMerchant = "torch",
    [survey] = "impeller", [extractor] = "impeller", [harvester] = "blade",
    basilisk = "vector", minotaur = "torch", security = "vector",
    selkie = "vector", gargoyle = "bell", banshee = "impeller",
}

---@param hull MeshBuilder
---@param glow MeshBuilder
---@param trim MeshBuilder
---@param dims ShipDims
---@return ShipEngineSpec[]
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
--- Build hull + glow (+ optional dark trim) geometry into existing MeshBuilders
--- for any named archetype (called by `CapitalHullGenerator` as well as
--- standalone ship builders).
---@param archetype string
---@param hull MeshBuilder
---@param glow MeshBuilder
---@param dims ShipDims
---@param rng RNG|nil
---@param trim MeshBuilder|nil
---@return ShipEngineSpec[] engines
function ShipModels.emitArchetype(archetype, hull, glow, dims, rng, trim)
    if archetype == "defensePlatform" then
        return buildDefensePlatformGeometry(hull, glow, trim or hull, dims)
    end
    local build = builders[archetype] or escort
    local frame = setmetatable({
        driveStyle = driveStyles[archetype] or driveStyles[build] or "turbine",
        hull = hull, glow = glow, trim = trim or hull, engines = {},
        b = dims.beam * 0.5, h = dims.height * 0.5, l = dims.length * 0.5,
        variant = rng and rng:getUniform() or 0.5,
    }, Frame)
    build(frame, archetype)
    return frame.engines
end

-- Finish families in metal.glsl: interceptor, line ship, industrial,
-- raider, field coil, carrier, stealth, railgun. Dimensions locate detail
-- relative to each silhouette instead of repeating a tile over the model.
local finishes = {
    [interceptor] = 1, [escort] = 1, [naval] = 2, [twin] = 2,
    [industrial] = 3, [freighter] = 3, [harvester] = 5,
    [survey] = 5, [extractor] = 5,
    pirate = 4, pirateScout = 4, pirateMiner = 4, pirateMerchant = 4,
    titan = 6, wraith = 7, blockadeRunner = 7, basilisk = 8,
    gorgon = 2, chimera = 3, selkie = 7, banshee = 5, gargoyle = 2,
    roc = 6, cyclops = 8, nidhogg = 3,
}

---@param archetype string
---@param faction string|nil
---@param customMaterial MaterialInstance|nil
---@param wearSeed number|nil
---@param dims { length: number, beam: number, height: number }|nil
---@return MaterialInstance hull
---@return MaterialInstance glow
---@return ShipPalette palette
---@return MaterialInstance trim
function ShipModels.materialsFor(archetype, faction, customMaterial, wearSeed, dims)
    local pal = paletteFor(archetype, faction)
    local hullTex = ARCHETYPE_TEX[archetype] or pal.hullTex or "01"
    local trimTex = pal.trimTex or (hullTex == "03" and "01" or "03")
    dims = dims or ShipModels.defaultDimensions(archetype)
    local finish = finishes[archetype] or finishes[builders[archetype]] or 1
    local pattern = { dims.beam * 0.5, dims.length * 0.5, finish, 1.0 + (wearSeed or 0.12) }
    local hullMat = customMaterial
        or MeshBuilder.metalMaterial(pal.paint, pattern, hullTex, 1.0)
    local materials = require("Shared.Registries.Materials")
    local glowMat = MeshBuilder.emissiveMaterial(pal.glow[1], pal.glow[2], pal.glow[3], GLOW_INTENSITY, materials.DriveGlow)
    local trimMat = MeshBuilder.shipTrim(trimTex, materials.DriveMetal, dims)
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
---@param engines HullEnginePoint[] the emitted engines
---@param archetype string
---@param faction string|nil
---@return HullLampPoint[]
function ShipModels.lampsOf(glow, engines, archetype, faction)
    local pal = paletteFor(archetype, faction)
    local parts = glow:takeParts()
    ---@type { x: number, y: number, z: number, size: number, r: number, g: number, b: number }[]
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
---@param archetype string
---@return ShipDims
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
    elseif archetype == "wisp" then
        return { length = 5.4, beam = 1.7, height = 0.95 }
    elseif archetype == "banshee" then
        return { length = 4.6, beam = 3.4, height = 1.30 }
    elseif archetype == "gargoyle" then
        return { length = 3.6, beam = 3.6, height = 1.80 }
    elseif archetype == "gorgon" then
        return { length = 6.4, beam = 2.7, height = 1.80 }
    elseif archetype == "selkie" then
        return { length = 5.8, beam = 2.6, height = 1.45 }
    elseif archetype == "chimera" then
        return { length = 5.8, beam = 3.1, height = 1.60 }
    elseif archetype == "roc" then
        return { length = 6.8, beam = 4.2, height = 1.70 }
    elseif archetype == "cyclops" then
        return { length = 7.4, beam = 2.5, height = 2.00 }
    elseif archetype == "nidhogg" then
        return { length = 6.8, beam = 3.4, height = 2.10 }
    end
    return { length = 5.0, beam = 2.2, height = 1.3 }
end

--- Build a complete standalone ship model (`{ mesh, meshes, engines, dimensions }`).
---@param seed GameSeed
---@param archetype string
---@param opts { faction?: string, dimensions?: ShipDims, material?: MaterialInstance }|nil { faction?, dimensions?, material? }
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
        rng:getUniform(), dims)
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
