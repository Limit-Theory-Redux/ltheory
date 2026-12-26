-- The map's autopilot: what it flies to for the selection, and its key or button.

local TravelComponents = require("Modules.Travel.Components")
local GalaxyRoute = require("Modules.Travel.Managers.GalaxyRoute")
local DiscoveryRenderSystem = require("Modules.UI.Systems.DiscoveryRenderSystem")

return function(MapView)
    local same = MapView.same

    ---The gate of the player's system that leads to the galaxy's system `id`, or nil.
    ---@param id integer
    ---@return table|nil entry
    function MapView:gateToward(id)
        return self.gateByToward and self.gateByToward[id] or nil
    end

    ---The route of jumps to the selected galaxy system through systems the player knows
    ---(`GalaxyRoute.plan`), the player's system first, or nil.
    ---@return integer[]|nil
    function MapView:selectedRoute()
        local s = self.selected
        if not (s and s.system and self.here and self.data.graph) or s.system == self.here then return nil end
        return GalaxyRoute.journey(self.data.graph, self.here, s.system)
    end

    ---What the autopilot flies to for the selection: the selected body or ship, or for a galaxy system
    ---the gate of the player's system that leads there, or toward it on the route through known systems.
    ---@return Entity|nil
    function MapView:pilotTarget()
        local entity = self:selectedEntity()
        if entity then return entity end
        local s = self.selected
        -- The route's first gate, which is not the direct one when that link is closed and there is a
        -- way round.
        local route = s and s.system and self:selectedRoute()
        local gate = route and self:gateToward(route[2]) or s and s.system and self:gateToward(s.system)
        return gate and gate.entity or nil
    end

    ---Where the autopilot flies for a selected battle, ore field or discovery mark: the place, or the middle of where a
    ---detected thing may be (as it is now: it narrows as the thing is resolved); nil for anything else or
    ---a mark that no longer shows.
    ---@return Position|nil
    function MapView:pilotPoint()
        if self.away then return nil end
        local s = self.selected
        if s and s.entry and (s.entry.kind == "field" or s.entry.kind == "battle") then return s.entry.pos end
        local mark = s and s.entry and s.entry.mark
        mark = mark and DiscoveryRenderSystem.markOf(mark.thing)
        return mark and mark.pos or nil
    end

    ---Whether the autopilot's target for the selection is a gate (it is flown through, which jumps).
    ---@return boolean
    function MapView:pilotJumps()
        local entity = self:pilotTarget()
        return entity ~= nil and entity:get(TravelComponents.Gate) ~= nil
    end

    ---What the autopilot's key or button does now: "engage" flies to the selection (a body or another
    ---ship that the autopilot does not fly to already, or through a gate: one selected, or the one to a
    ---selected system), "cancel" hands the controls back (the autopilot flies, to the selection or with
    ---nothing else to fly to selected), nil nothing.
    ---@return "engage"|"cancel"|nil
    function MapView:pilotAction()
        local pilot = self.pilot
        if not pilot then return nil end
        local course = self:courseTo()
        if course then return GalaxyRoute:leadsTo(course) and "cancel" or "engage" end
        if self:pilotPoint() then return "engage" end
        local active = pilot.active()
        local place = self:pilotPlace()
        if place then return active and pilot.placeKey() == place.key and "cancel" or "engage" end
        local entity = self:pilotTarget()
        if entity and not same(entity, self.playerShip) and not (active and same(entity, pilot.target())) then
            return "engage"
        end
        return active and "cancel" or nil
    end

    ---Does what the autopilot's key or button does now (`pilotAction`).
    function MapView:runPilotAction()
        local action = self:pilotAction()
        local point, place, course = self:pilotPoint(), self:pilotPlace(), self:courseTo()
        if action == "engage" and course then
            -- A thing in a system the player left: the journey there, then on to it.
            GalaxyRoute:begin(course.path, course)
        elseif action == "engage" and point then
            self.pilot.engagePoint(point)
        elseif action == "engage" and place then
            self.pilot.engagePlace(place)
        elseif action == "engage" then
            -- A system beyond the next: the journey, gate after gate.
            local route = self:selectedRoute()
            if route and #route > 2 then
                GalaxyRoute:begin(route)
                return
            end
            self.pilot.engage(self:pilotTarget())
        elseif action == "cancel" then
            self.pilot.cancel()
        end
    end
end
