local Cache = require("Render.Cache")
local DrawEx = require("UI.DrawEx")
local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")

--- Icons for the places in a system: the same set on the system map and over
--- the game world, so a thing looks the same in both. Drawn in
--- tools/ui-icons/poi-icons.svg on a 24-unit grid and rendered to white
--- textures (res/tex2d/poi-icon/), which are tinted here.
---
---     star  planet  moon  station  gate  belt  asteroid
---     ship-small  ship-medium  ship-large  ship-capital
---     anomaly  gas  radiation  salvage  cache  signal
---
--- A planet's icon is its family's frame (a ring for rocky worlds, a ringed
--- planet for giants, a diamond for exotics) with its type's glyph inside,
--- `planet-<Type>` (tools/ui-icons/planet-icons.svg), in its family's colour;
--- drawn small, the frame alone (`planet-family-<family>`).
---
--- A ship is a four-point star by its hull class: small plain, medium with a
--- centre cut, large in a diamond, capital in two (`PoiIcons.shipKind`).
---
---     PoiIcons.draw(PoiIcons.kindOf(entity), x, y, 9)
---@alias PoiIconEntry { anomaly?: boolean|nil, zoneKind?: string|nil, resourceZone?: { kind?: string }|boolean|nil, salvageCache?: boolean|nil, lootCanister?: boolean|nil, salvage?: boolean|nil, salvageSite?: boolean|nil, salvageHulk?: boolean|nil, signature?: boolean|nil, entity?: Entity|nil }

---@class (exact) PoiIcons
---@field COLORS table<string, UIRgbColor>
---@field FAMILY_COLORS table<string, UIRgbColor>
---@field PLANET_FAMILY table<string, string>
---@field isPlanet fun(kind: string|nil): boolean
---@field planetKind fun(entity: Entity|nil): string
---@field shipKind fun(entity: Entity|nil): string
---@field kindOf fun(entity: Entity|nil): string|nil
---@field kindOfEntry fun(e: PoiIconEntry): string|nil
---@field draw fun(kind: string|nil, x: number, y: number, r: number, rgb?: UIRgbColor|number[]|nil, alpha?: number)
local PoiIcons = {}

--- The colour of each kind, { r, g, b }: what an icon is drawn in unless
--- the caller has a better one (a planet's own colour, a faction's): light,
--- soft pastels that sit quietly on the dark map
PoiIcons.COLORS = {
    star = { 1.00, 0.91, 0.66 },
    planet = { 0.66, 0.80, 0.96 },
    moon = { 0.84, 0.86, 0.89 },
    station = { 0.66, 0.95, 0.66 }, -- soft green: apart from the signals' cream and the stars' gold
    gate = { 0.66, 0.89, 0.93 },
    belt = { 0.89, 0.82, 0.69 },
    asteroid = { 0.86, 0.79, 0.71 },
    ["ship-small"] = { 0.93, 0.94, 0.95 },
    ["ship-medium"] = { 0.93, 0.94, 0.95 },
    ["ship-large"] = { 0.93, 0.94, 0.95 },
    ["ship-capital"] = { 0.93, 0.94, 0.95 },
    anomaly = { 0.80, 0.72, 0.95 },
    gas = { 0.68, 0.91, 0.81 },
    radiation = { 0.95, 0.89, 0.62 },
    rift = { 0.80, 0.72, 0.95 },
    salvage = { 0.66, 0.89, 0.85 },
    cache = { 0.95, 0.75, 0.82 },
    signal = { 0.91, 0.85, 0.66 },
}

--- Each planet family's colour
PoiIcons.FAMILY_COLORS = {
    rocky = { 0.56, 0.83, 0.77 },
    giant = { 0.91, 0.72, 0.42 },
    exotic = { 0.77, 0.61, 1.00 },
}

--- Each planet icon's family (planet-<Type> and planet-family-<family>)
---@type table<string, string>
PoiIcons.PLANET_FAMILY = {}
for family, rgb in pairs(PoiIcons.FAMILY_COLORS) do
    PoiIcons.COLORS["planet-family-" .. family] = rgb
    PoiIcons.PLANET_FAMILY["planet-family-" .. family] = family
end
for _, planetType in pairs(Enums.Gen.PlanetTypes) do
    local family = PlanetTables.family(planetType)
    PoiIcons.COLORS["planet-" .. planetType] = PoiIcons.FAMILY_COLORS[family]
    PoiIcons.PLANET_FAMILY["planet-" .. planetType] = family
end

--- Below this radius (pixels, centre to edge) a planet's glyph would blur:
--- its family's frame alone
local GLYPH_FROM_R = 9

--- Whether a kind is a planet's (the generic "planet" or a type's).
---@param kind string|nil
---@return boolean
function PoiIcons.isPlanet(kind)
    return kind == "planet" or (kind ~= nil and PoiIcons.PLANET_FAMILY[kind] ~= nil)
end

--- A planet's icon by its type (its Type component's subtype); "planet"
--- when it has none.
---@param entity Entity|nil
---@return string
function PoiIcons.planetKind(entity)
    local typeCmp = entity and entity.get and entity:get(require("Modules.Core.Components").Type)
    local kind = typeCmp and ("planet-" .. tostring(typeCmp:getSubtype())) or nil
    return kind and PoiIcons.PLANET_FAMILY[kind] and kind or "planet"
end

--- The kinds by an entity's type (its name, e.g. "PlanetEntity(12)"); first
--- match wins, so the longer names come first
local BY_TYPE = {
    { "AsteroidBeltEntity", "belt" },
    { "AsteroidRingEntity", "belt" },
    { "AsteroidEntity", "asteroid" },
    { "StarEntity", "star" },
    { "PlanetEntity", "planet" },
    { "MoonEntity", "moon" },
    { "SpaceStationEntity", "station" },
    { "JumpGateEntity", "gate" },
}

--- A ship's icon by its hull class (Targetable's size class); a ship without
--- one is drawn as medium.
---@param entity Entity|nil
---@return string
function PoiIcons.shipKind(entity)
    local targetable = entity and entity.get
        and entity:get(require("Modules.Constructs.Components").Targetable)
    local size = targetable and targetable:getSizeClass()
    if size == "small" or size == "large" or size == "capital" then return "ship-" .. size end
    return "ship-medium"
end

--- The icon for an entity, by its type; nil when it has none.
---@param entity Entity|nil
---@return string|nil
function PoiIcons.kindOf(entity)
    -- A gate carries a Name ("Gate to ..."), which is what it prints as:
    -- known by its gate instead
    if entity and entity.get and entity:get(require("Modules.Navigation.Components").JumpGate) then
        return "gate"
    end
    local name = entity and tostring(entity) or ""
    if name:find("SpaceshipEntity", 1, true) then return PoiIcons.shipKind(entity) end
    if name:find("PlanetEntity", 1, true) then return PoiIcons.planetKind(entity) end
    for _, t in ipairs(BY_TYPE) do
        if name:find(t[1], 1, true) then return t[2] end
    end
    return nil
end

--- The icon for an exploration or sensor entry (the system map's extras,
--- the overview's rows): what its flags say it is, else its entity's type.
---@param e PoiIconEntry
---@return string|nil
function PoiIcons.kindOfEntry(e)
    if e.anomaly then return "anomaly" end
    local zoneKind = e.zoneKind or (type(e.resourceZone) == "table" and e.resourceZone.kind) or nil
    if e.resourceZone or zoneKind then
        return (zoneKind == "gas" or zoneKind == "rift") and zoneKind or "radiation"
    end
    if e.salvageCache or e.lootCanister then return "cache" end
    if e.salvage or e.salvageSite or e.salvageHulk then return "salvage" end
    if e.signature then return "signal" end
    return PoiIcons.kindOf(e.entity)
end

--- A crisp filled disc: a fan of triangles (DrawEx.Circle is a soft glow)
---@param x number
---@param y number
---@param r number
---@param c Color
local function disc(x, y, r, c)
    local n = math.max(10, math.min(28, math.floor(r * 2.5)))
    local px, py = x + r, y
    for i = 1, n do
        local ang = i / n * math.pi * 2
        local nx, ny = x + math.cos(ang) * r, y + math.sin(ang) * r
        DrawEx.SimpleTri(x, y, px, py, nx, ny, c)
        px, py = nx, ny
    end
end

--- Load an icon texture with a GPU-generated mip chain so it stays smooth drawn small.
---@param kind string
---@return Tex2D
local function texture(kind)
    return Cache.Texture("poi-icon/" .. kind, true)
end

--- The texture's side for an icon `r` pixels from its centre to its edge:
--- the 24-unit grid fills 120 of the texture's 128 pixels, and the shapes
--- reach about 22 units across
local SIDE_PER_R = 2 * (128 / 120) * (24 / 22)

--- Draw an icon centred on (x, y), `r` pixels from the centre to its edge.
---@param kind string|nil one of the kinds above (nil or unknown: a dot)
---@param x number
---@param y number
---@param r number
---@param rgb UIRgbColor|number[]|nil { r, g, b } (default: the kind's colour)
---@param alpha number|nil
function PoiIcons.draw(kind, x, y, r, rgb, alpha)
    local a = alpha or 1
    local c = rgb or (kind and PoiIcons.COLORS[kind]) or PoiIcons.COLORS["ship-medium"]
    if kind and PoiIcons.COLORS[kind] then
        local family = PoiIcons.PLANET_FAMILY[kind]
        if family and r < GLYPH_FROM_R then kind = "planet-family-" .. family end
        local side = r * SIDE_PER_R
        DrawEx.IconSmooth(texture(kind), x, y, side, side, Color(c[1], c[2], c[3], a))
    else
        disc(x, y, math.max(2, r * 0.35), Color(c[1], c[2], c[3], a))
    end
end

return PoiIcons
