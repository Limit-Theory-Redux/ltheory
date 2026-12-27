local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local NavConfig = require("Config.Navigation.NavConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PlanFlight = require("Shared.Helpers.PlanFlight")

---Things the autopilot can fly to though they are not entities with a body the whole way: a rock of a
---belt or ring (an entry of the field's data, an entity only while the player is near it) and a wreck
---(a body only while it is seen). `AutoPilotSystem:engagePlace` flies to a point beside one.
---@class AutoPilotPlaces
local AutoPilotPlaces = {}

---@class AutoPilotPlace
---@field key string The same for every place made of one thing
---@field name string What the HUD calls it
---@field radius fun(): gameunit
---@field position fun(): Position|nil Its centre now; nil once it is gone
---@field entity fun(): Entity|nil The entity it is now, if it is one
---@field frame fun(): Entity|nil The body it keeps its place from (a ring's planet); nil for none
---@field stopRadii number|nil Where a ship stops, in its radii from its centre
---@field stopGap gameunit|nil Or how far from its surface (exactly one of the two)
---@field aimedRadius gameunit|nil Its radius when the autopilot last aimed at it

local function fields()
    return require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
end

---The key of a belt's or ring's rock.
---@param field Entity
---@param index integer
---@return string
function AutoPilotPlaces.rockKey(field, index)
    return string.format("rock:%s:%d", tostring(field.id), index)
end

---A rock of a belt or ring, by its index in the field's asteroid data.
---@param field Entity
---@param index integer
---@return AutoPilotPlace|nil Nil when the field has no such rock (cleared)
function AutoPilotPlaces.rock(field, index)
    local Fields = fields()
    local rock = Fields.rockOf(field, index)
    if not rock then return nil end
    return {
        key = AutoPilotPlaces.rockKey(field, index),
        name = Fields.rockName(index),
        radius = function() return rock.scale end,
        position = function() return Fields.rockPosition(field, index) end,
        entity = function() return Fields:rockEntity(field, index) end,
        frame = function() return Fields.carrierOf(field) end,
        stopRadii = NavConfig.approachRadii.asteroid,
    }
end

---A wreck (`WreckSystem`), whether its hulk is built or not.
---@param wreck Entity
---@return AutoPilotPlace
function AutoPilotPlaces.wreck(wreck)
    local function hulk()
        local handle = require("Modules.Salvage.Systems.WreckSystem").hulks[wreck.id]
        local root = handle and handle.root
        return root and Registry:hasEntity(root) and root or nil
    end
    local name = wreck:get(require("Modules.Core.Components").Name)
    return {
        key = "wreck:" .. tostring(wreck.id),
        name = name and name:getName() or "Wreck",
        radius = function() return PlanFlight.radiusOf(hulk()) end,
        position = function()
            return Registry:hasEntity(wreck) and require("Shared.Query.QueryKinds").positionOf(wreck) or nil
        end,
        entity = function() return Registry:hasEntity(wreck) and wreck or nil end,
        frame = function() return nil end,
        stopGap = ScaleConfig:toGameUnits(NavConfig.genericGapM, "starSystem"),
    }
end

---Where a ship stops at a place: off its surface on the side the ship comes from, as at an entity of its
---kind; where the ship is, when it is nearer than that already.
---@param place AutoPilotPlace
---@param ship Entity With a rigid body
---@return Position|nil point Nil once the place is gone
---@return Entity|nil frame The entity the point keeps its offset from
---@return Position|nil centre The place's centre
function AutoPilotPlaces.stop(place, ship)
    local centre = place.position()
    if not centre then return nil end
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    local radii = place.stopRadii and (profile.approachRadii and profile.approachRadii.asteroid or place.stopRadii)
    local off = PlanFlight.standOff(place.radius(), PlanFlight.radiusOf(ship), profile, place.stopGap, radii)
    local from = ship:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local dist = from:distance(centre)
    local frame = place.frame()
    if dist <= off then return from, frame, centre end
    return PlanFlight.standOffGoal(from, centre, dist, dist, off), frame, centre
end

return AutoPilotPlaces
