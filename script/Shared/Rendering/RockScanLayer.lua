---The scan view of a rock as a layer over it: the rock's mesh drawn once more, over the lit rock, with the material
---of a scanner's projection (`Materials.AsteroidScan`). Off a rock it costs nothing.
---@class RockScanLayer
local RockScanLayer = {}

local Materials = require("Shared.Registries.Materials")

-- The shader's `scanSpots`.
local MOST_SPOTS = 24
-- What the layer takes over from the rock's material: its seed, and where its veins are.
local OF_THE_ROCK = { "surfA", "veinXform" }

---@type table<Material, Material> A rock's layer, by the rock's material
local layers = setmetatable({}, { __mode = "k" })

---@type { render: RenderComponent, plain: MeshWithMaterial[], covered: MeshWithMaterial[] }|nil
local worn

---Makes the layer of a rock ready, from its material and the places its deposit is worked from.
---A spot's fourth value (`scanSpots.w`) is free: 0 in every spot.
---@param material Material An `AsteroidProc`
---@param spots Vec3f[] Unit directions in the rock's axes (`YieldComponent:getSpots`)
function RockScanLayer.write(material, spots)
    local layer = layers[material] or Materials.AsteroidScan:instance()
    layers[material] = layer
    local from, to = material:params(), layer:params()
    for _, name in ipairs(OF_THE_ROCK) do to[name] = from[name] end
    local n = math.min(#spots, MOST_SPOTS)
    for i = 1, n do
        local at, spot = (i - 1) * 4, spots[i]
        to.scanSpots[at], to.scanSpots[at + 1], to.scanSpots[at + 2] = spot.x, spot.y, spot.z
    end
    local cfg = Config.render.rockScan
    local colour = cfg.colour
    to.shell.x, to.shell.y, to.shell.z, to.shell.w = colour[1], colour[2], colour[3], cfg.hides
    -- The veins in the same colour, only paler
    local function pale(c) return cfg.veinLight * (c + (1 - c) * cfg.veinPale) end
    to.vein.x, to.vein.y, to.vein.z, to.vein.w = pale(colour[1]), pale(colour[2]), pale(colour[3]), cfg.least
    to.form.x, to.form.y, to.form.z, to.form.w = cfg.slices, cfg.slicesPerRadius, cfg.rim, cfg.body
    to.scan.x, to.scan.y = n, Config.game.mining.veinCos
    for _, name in ipairs({ "texNoise", "texVeins" }) do
        layer:setTexture(name, material.textures[name], nil, false)
    end
    layer:commit()
end

---Takes the layer off the rock that has it.
local function takeOff()
    if worn and worn.render:getMeshes() == worn.covered then worn.render:setMeshes(worn.plain) end
    worn = nil
end

---Puts the layer on a rock, and off the one that had it; nil only takes it off.
---@param rock Entity|nil
function RockScanLayer.show(rock)
    if not rock and not worn then return end
    -- Loaded here: the materials, which this file is loaded with, come before the modules.
    local render = rock and rock:get(require("Modules.Rendering.Components").Render)
    if worn and worn.render == render and render:getMeshes() == worn.covered then return end
    takeOff()
    local plain = render and render:getMeshes()
    if not plain then return end
    local covered = {}
    for i, part in ipairs(plain) do covered[i] = part end
    for _, part in ipairs(plain) do
        local layer = layers[part.material]
        -- Its mesh is read from the rock's part each time: the level of detail changes there as the ship moves, and
        -- the layer lies on the rock only on the same triangles.
        if layer then covered[#covered + 1] = setmetatable({ material = layer }, { __index = part }) end
    end
    if #covered == #plain then return end
    render:setMeshes(covered)
    worn = { render = render, plain = plain, covered = covered }
end

return RockScanLayer
