---Which approach spec a ship follows to a target: the one an order names, else one at the radii the ship's
---flight profile has for the target's kind, else the default of the kind, else a stand-off of
---`NavConfig.genericGapM` from the hull. The kinds are found by their marker components (the default specs
---are data: Shared/Definitions/ApproachSpecDefs.lua).
-- Design: doc/script/nav/navigation.md

local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ApproachSpec        = require("Shared.Types.ApproachSpec")
local NavConfig           = require("Config.Navigation.NavConfig")

---A kind of target: its key in `NavConfig.approachRadii`, its marker component and its default spec.
---@class ApproachTargetKind
---@field key string
---@field marker table
---@field spec ApproachSpecId

---@type ApproachTargetKind[]
local KINDS = {
    { key = "planet",   marker = CelestialComponents.Planet,       spec = Enums.ApproachSpec.PlanetStandOff },
    { key = "moon",     marker = CelestialComponents.Moon,         spec = Enums.ApproachSpec.MoonStandOff },
    { key = "asteroid", marker = CelestialComponents.Asteroid,     spec = Enums.ApproachSpec.AsteroidStandOff },
    { key = "station",  marker = ConstructComponents.SpaceStation, spec = Enums.ApproachSpec.StationApproach },
}

---@type ApproachSpec|nil The spec of a target of no kind, made on first use
local generic = nil

-- The specs made from a profile's radii, by profile and kind. Weak keys: the cache keeps no profile alive.
local ownSpecs = setmetatable({}, { __mode = "k" })

---@param target Entity
---@return ApproachTargetKind|nil
local function kindOf(target)
    for _, kind in ipairs(KINDS) do
        if target:get(kind.marker) then return kind end
    end
    return nil
end

---@param profile FlightProfile
---@param kind ApproachTargetKind
---@return number|nil radii The profile's own for the kind
local function ownRadii(profile, kind)
    return profile.approachRadii and profile.approachRadii[kind.key]
end

---A spec of the same form as `default`, at `radii`: a stand-off, or a point ahead of the nose.
---@param default ApproachSpec
---@param radii number Target radii
---@return ApproachSpec
local function specAt(default, radii)
    if default:isPoint() then
        return ApproachSpec.new { name = default.name, kind = Enums.ApproachKind.Point,
            offsetRadii = { right = 0, up = 0, forward = radii } }
    end
    return ApproachSpec.new { name = default.name, kind = Enums.ApproachKind.StandOff, radii = radii }
end

---@class ApproachSpecs
local ApproachSpecs = {}

---The radii a ship of `profile` has for a target of this kind: the profile's own, else `NavConfig`'s.
---@param target Entity
---@param profile FlightProfile
---@return number|nil radii Target radii; nil for a target of no kind
function ApproachSpecs.RadiiFor(target, profile)
    local kind = kindOf(target)
    if not kind then return nil end
    return ownRadii(profile, kind) or NavConfig.approachRadii[kind.key]
end

---@param target Entity
---@param named ApproachSpec|nil The spec the order names
---@param profile FlightProfile The ship's
---@return ApproachSpec
function ApproachSpecs.For(target, named, profile)
    if named then return named end
    local kind = kindOf(target)
    if not kind then
        generic = generic or ApproachSpec.new { name = "generic", kind = Enums.ApproachKind.StandOff,
            gapM = NavConfig.genericGapM }
        return generic
    end
    local radii = ownRadii(profile, kind)
    if not radii then return ApproachSpec.Of(kind.spec) end
    local specs = ownSpecs[profile]
    if not specs then
        specs = {}
        ownSpecs[profile] = specs
    end
    specs[kind.key] = specs[kind.key] or specAt(ApproachSpec.Of(kind.spec), radii)
    return specs[kind.key]
end

return ApproachSpecs
