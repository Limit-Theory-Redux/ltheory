-- Meridian domain controller: OverviewAndAutopilot
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class Meridian
    local Meridian = MeridianClass
    local ShipVoice = D.ShipVoice
    local PhysicsComponents = D.PhysicsComponents
    local AutoPilotSystem = D.AutoPilotSystem
    local CursorManager = D.CursorManager
    local SystemOverview = D.SystemOverview
    local PlayerStations = D.PlayerStations
    local PlayerCargo = D.PlayerCargo
    local PlayerFactories = D.PlayerFactories
    local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
    local ShowInfo = require("UI.HmGui.Views.Gameplay.ShowInfo")

--- The autopilot's colour in the messages the overview's actions leave.
local AUTOPILOT_MESSAGE_COLOR = { 0.51, 0.92, 1.0 }

------------------------------------------------------------------------------
-- The overview: what is in the system, and what to do about it
-- (Modules/Navigation/Systems/SystemOverview.lua lists it,
-- UI/HmGui/Views/Gameplay/OverviewPanel.lua draws it)
------------------------------------------------------------------------------

--- Whether the overview can be up at all: in flight, with no map, no pause
--- menu and no jump under way. Docked, the station screen has the cursor.
---@return boolean
function Meridian:overviewAvailable()
    return self.playerShip ~= nil and self.playerShip:isValid()
        and not self.docked and (self.mapMode or 0) == 0
        and not self.pauseMenuOpen and not self.jump
end

--- Whether the overview is on the screen now.
---@return boolean
function Meridian:overviewShowing()
    return self.overviewShown == true and self:overviewAvailable()
end

--- The drawer (WindowsPanel): `id` is the tab to show ("inventory",
--- "ship", "standings", "career" or "holdings"). Opening a tab shows it in
--- place of the one open; the open tab's key closes the drawer.
---@param id string
function Meridian:toggleWindow(id)
    self.drawerTab = self.drawerTab ~= id and id or nil
end

--- Whether the drawer is on the screen now (in flight, no map or menu).
---@return boolean
function Meridian:windowsShowing()
    return self.drawerTab ~= nil and self:overviewAvailable()
end

--- Escape in flight: put away what is open on the screen, one layer a
--- press -- a question (answered no), the overview's context menu, then
--- every window and the expanded overview together. Returns whether there
--- was anything; with nothing open, Escape brings up the game menu instead.
---@return boolean
function Meridian:dismissOpenUI()
    if self.debugMenuOpen then
        self.debugMenuOpen = false
        return true
    end
    if self:confirmationShowing() then
        self:answerConfirmation(false)
        return true
    end
    if require("UI.HmGui.Views.Gameplay.OverviewPanel").closeMenu() then
        return true
    end
    if require("UI.HmGui.Views.Gameplay.TargetsPanel").closeMenu() then
        return true
    end
    if ContextMenu.close() then
        return true
    end
    if ShowInfo.close() then
        return true
    end
    local closed = false
    if self:windowsShowing() then
        self.drawerTab = nil
        closed = true
    end
    if self:overviewShowing() then
        self:setOverview(false)
        closed = true
    end
    return closed
end

--- Open or close the overview.
---@param shown boolean
function Meridian:setOverview(shown)
    self.overviewShown = shown and true or false
    if self.overviewShown then SystemOverview:update(self, 0, true) end
end

--- Each frame: the cursor and the mouse go to the overview while it shows
--- and back to the camera when it goes, the list stays current, and the
--- things the overview started (a look, a dock or a jump on arrival) are
--- seen through.
---@param dt number
function Meridian:updateOverview(dt)
    -- The cursor is the UI's while the overview, a flight overlay, or a question is on screen
    local available = self:overviewAvailable()
    local overview = self.overviewShown == true and available
    local overlay = available and (ShowInfo.isOpen() or ContextMenu.isOpen())
    -- (A boolean: a nil here would read as a change every frame, and the
    -- camera's cursor would be put back each frame -- no free cursor on
    -- Space, no free look on the right button)
    local showing = (overview or overlay or self:confirmationShowing() or self:windowsShowing()
        or (self.debugMenuOpen and not self.docked)) and true or false
    if showing ~= (self.overviewHoldsCursor == true) then
        self.overviewHoldsCursor = showing
        if self.player then self.player:setMouseSteering(not showing) end
        -- Closed in flight: the camera's own cursor comes back. (Closed by
        -- docking or a map: whatever opened takes the cursor itself.)
        if not showing and self.player and not self.docked and (self.mapMode or 0) == 0 then
            self.player:setMode(self.player:getMode())
        end
    end
    if showing then
        -- Freed every frame, since a camera switch re-grabs it
        CursorManager:free()
    end
    -- The list is kept current whenever it is on screen, brief or expanded
    if available then SystemOverview:update(self, dt) end

    -- A look at something ends when it goes, or when the camera leaves it.
    -- Docking and jumping take the camera themselves: the look is just
    -- forgotten, and the camera left to them.
    if self.lookingAt then
        if self.docked or self.jump then
            self.lookingAt, self.lookReturnMode = nil, nil
        elseif not self.lookingAt:isValid()
                or (self.player and self.player:getMode() ~= Enums.CameraMode.Orbit) then
            self:lookAtShip()
        end
    end
    self:processArrivalAction(dt)
    self:updateTargeting()
end

--- The radius to frame an entity by.
---@param entity Entity
---@return number
local function radiusOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then return body:getBoundingRadius() end
    local transform = entity:get(PhysicsComponents.Transform)
    return transform and transform:getScale() or 1
end

--- Point the orbit camera at something: it circles that, framed by its size,
--- until the player stops looking (the overview's menu) or switches camera.
--- The orbit camera is not a piloting one, so the ship flies on its
--- autopilot or not at all while the player looks.
---@param entity Entity
---@param name string|nil for the message
function Meridian:lookAt(entity, name)
    if not entity or not entity:isValid() or not self.player then return end
    if SystemOverview.same(entity, self.playerShip) then
        self:lookAtShip(true)
        return
    end
    -- The camera to go back to: the one the player was in before the first
    -- look, not a look before this one
    if not self.lookingAt then self.lookReturnMode = self.player:getMode() end
    self.lookingAt = entity
    self:setOrbitFocus(entity, self:orbitDistances(math.max(radiusOf(entity), 1e-3)))
    if name then
        self:notify(string.format("Looking at %s  ·  Stop looking from the overview", name),
            { 0.6, 0.9, 1.0 })
    end
end

--- The orbit camera back on the player's own ship.
---@param returnToCamera boolean|nil also go back to the camera the player
---  was in before looking (Stop looking); nil when the player has already
---  switched camera themselves
function Meridian:lookAtShip(returnToCamera)
    local mode = self.lookReturnMode
    self.lookingAt, self.lookReturnMode = nil, nil
    if not self.player then return end
    self.player:setOrbitTarget(nil)
    if returnToCamera and mode and mode ~= self.player:getMode() then
        self.player:setMode(mode)
    end
end

--- Fly to something on the autopilot. It stops short of it by its size.
---@param entity Entity
---@param name string|nil for the message
---@param arrivalRange number|nil stop this close (default: by the target's size)
---@return boolean engaged
function Meridian:approach(entity, name, arrivalRange)
    if not entity or not entity:isValid() or not self.playerShip then return false end
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return false
    end
    self.arrivalAction = nil
    -- A course between systems is left alone: if this is the course's gate
    -- the jump keeps it, and any other gate drops it (startJump)
    AutoPilotSystem:engageEntity(self.playerShip, entity, arrivalRange)
    if name then self:notify("Autopilot: approaching " .. name, AUTOPILOT_MESSAGE_COLOR) end
    return true
end

--- Fly to a place in space (a signal's estimate, a last sighting).
---@param pos Position
---@param name string|nil
---@param arrivalRange number|nil
---@return boolean
function Meridian:approachPoint(pos, name, arrivalRange)
    if not pos or not self.playerShip then return false end
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return false
    end
    self.arrivalAction = nil
    AutoPilotSystem:engagePosition(self.playerShip, pos, arrivalRange)
    if name then self:notify("Autopilot: to " .. name, AUTOPILOT_MESSAGE_COLOR) end
    return true
end

--- Cancel any pending arrival action (docking coast or jump gate approach).
function Meridian:clearArrivalAction()
    self.arrivalAction = nil
end

--- Dock at a station: now, if it is in range; otherwise fly there and dock
--- on arrival.
---@param dock StationDock the station's dock (npcs.places.docks)
function Meridian:dockAt(dock)
    if not dock or not dock.entity:isValid() then return end
    local inRange, refused = self:dockInRange()
    if inRange and SystemOverview.same(inRange.entity, dock.entity) then
        self:dockPlayer(dock)
        self:autosave()
        return
    end
    if refused and SystemOverview.same(refused.entity, dock.entity) then
        self:notify(self:dockRefusal(refused) or "Docking refused.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("docking_denied")
        return
    end
    -- Stop well inside docking range, so the dock happens on arrival
    if self:approach(dock.entity, nil, dock.radius * Config.game.docking.rangeFactor * 0.7) then
        self.arrivalAction = { kind = "dock", entity = dock.entity }
        self:notify(string.format("Autopilot: docking at %s", dock.label), AUTOPILOT_MESSAGE_COLOR)
    end
end

--- Designate a station as the player's home station for quick navigate & dock.
---@param dock StationDock
function Meridian:setHomeStation(dock)
    if not dock or not dock.key then return end
    self.homeStation = {
        key = dock.key,
        systemId = self.currentSystemId or 1,
        name = dock.label or "Station",
    }
    self:notify(string.format("Home station set: %s", self.homeStation.name), { 0.45, 0.92, 0.85 })
    require("Modules.Progression.Academy"):note("home")
end

--- Whether `entity` is the player's designated home station in the current system.
---@param entity Entity|nil
---@return boolean
function Meridian:isHomeEntity(entity)
    local home = self.homeStation
    if not entity or not home or not home.key then return false end
    if home.systemId ~= (self.currentSystemId or 1) then return false end
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key == home.key and dock.entity == entity then
            return true
        end
    end
    return false
end

--- The orbit radius "Orbit at optimal" uses around `entity` (game units): just
--- inside the shortest fitted gun's optimal range, clear of the target's hull.
---@param entity Entity|nil
---@return number
function Meridian:orbitRangeFor(entity)
    if not (self.playerShip and self.playerShip:isValid()) then return 3.5 end
    return AutoPilotSystem:optimalOrbitRange(self.playerShip, entity, self.playerBattery)
end

--- Whether the player's ship is orbiting `entity` (nil: anything).
---@param entity Entity|nil
---@return boolean
function Meridian:isOrbitingEntity(entity)
    local ship = self.playerShip
    if not (ship and ship:isValid() and AutoPilotSystem:isOrbiting(ship)) then return false end
    if not entity then return true end
    local ap = ship:get(require("Modules.Constructs.Components").AutoPilot)
    return ap ~= nil and ap:getTargetEntity() == entity
end

--- Orbit `entity` (nil: the locked target) at optimal weapon range, or stop
--- if already orbiting it: the O key and the right-click "Orbit at optimal".
---@param entity Entity|nil
function Meridian:orbitAtOptimal(entity)
    local ship = self.playerShip
    if self.docked or not (ship and ship:isValid()) then return end
    entity = entity or self.target
    if self:isOrbitingEntity(entity) or (not entity and self:isOrbitingEntity(nil)) then
        AutoPilotSystem:disengage(ship)
        self:notify("Orbit stopped.", { 0.75, 0.85, 1.0 })
        return
    end
    if not (entity and entity:isValid()) then
        self:notify("Lock a target first to orbit it.", { 1.0, 0.75, 0.35 })
        return
    end
    self.course = nil
    self:clearArrivalAction()
    local range = self:orbitRangeFor(entity)
    AutoPilotSystem:engageOrbit(ship, entity, range)
    local key = require("Input.ControlsHelp").keyOf(require("Input.ActionBindings.GeneralActions").OrbitTarget)
    local distance = require("Config.Gen.UniverseScaleConfig"):formatDistance(range)
    self:notify(string.format("Orbiting at %s (%s to stop).", distance, key or "O"),
        AUTOPILOT_MESSAGE_COLOR)
end

--- Autopilot to the player's home station and dock there (routing across jump
--- gates if the home station is in another system).
function Meridian:navigateHome()
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return
    end
    local home = self.homeStation
    if not home or not home.key then
        self:notify("No home station set. Dock at a station and click SET HOME.", { 1.0, 0.75, 0.35 })
        return
    end
    if home.systemId == (self.currentSystemId or 1) then
        self.pendingHomeDock = false
        local places = self.npcs and self.npcs.places
        for _, dock in ipairs(places and places.docks or {}) do
            if dock.key == home.key and dock.entity and dock.entity:isValid() then
                self:dockAt(dock)
                return
            end
        end
        self:notify("Home station not found in this system.", { 1.0, 0.45, 0.35 })
        return
    end
    local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
    local route = self.galaxy and GalaxyGenerator:route(self.galaxy, self.currentSystemId, home.systemId)
    if not route or #route == 0 then
        self:notify("No jump route to home station.", { 1.0, 0.45, 0.35 })
        return
    end
    self.pendingHomeDock = true
    self:setCourse(route)
    self:notify(string.format("Autopilot: routing home to %s (%d jump%s)",
        home.name or "Home", #route, #route == 1 and "" or "s"), AUTOPILOT_MESSAGE_COLOR)
end

--- Jump through a gate: now, if it is in range; otherwise fly there and
--- jump on arrival.
---@param gate JumpGatePlacement
function Meridian:jumpVia(gate)
    if not gate or not gate.entity:isValid() then return end
    local near = self:gateInRange()
    if near and SystemOverview.same(near.entity, gate.entity) then
        self:spoolGate(near)
        return
    end
    -- Into the gate's activation range, where the jump happens
    if self:approach(gate.entity, nil, Config.game.jumpGates.activationRange * 0.5) then
        self.arrivalAction = { kind = "jump", entity = gate.entity }
        self:notify(string.format("Autopilot: jumping to %s", gate.destination.name),
            AUTOPILOT_MESSAGE_COLOR)
    end
end

--- What the overview asked to happen on arrival: dock or jump the moment
--- the ship is in range, and let it go if the autopilot stops short (it
--- arrived somewhere else, or the player took the controls).
---@param dt number|nil
function Meridian:processArrivalAction(dt)
    local action = self.arrivalAction
    if not action then return end
    if self.docked or self.jump or not action.entity:isValid() or not self.playerShip then
        self.arrivalAction = nil
        return
    end
    if action.kind == "dock" then
        local dock, refused = self:dockInRange()
        if dock and SystemOverview.same(dock.entity, action.entity) then
            if not action.dockTimer then
                -- Let the player enjoy a brief slow final approach to the station
                -- instead of snapping straight to the docked menu on range entry.
                action.dockTimer = 2.5
                AutoPilotSystem:disengage(self.playerShip)
                self:notify(string.format("Approaching %s — docking clamps engaging...", dock.label),
                    AUTOPILOT_MESSAGE_COLOR)
                return
            end
            -- Gently damp velocity during the final approach coast
            local rbCmp = self.playerShip:get(PhysicsComponents.RigidBody)
            local rb = rbCmp and rbCmp:getRigidBody()
            if rb and rb.getVelocity and rb.setVelocity then
                local v = rb:getVelocity()
                local damp = math.exp(-1.8 * math.max(dt or 0, 0))
                rb:setVelocity(Vec3f(v.x * damp, v.y * damp, v.z * damp))
            end
            action.dockTimer = action.dockTimer - (dt or 0)
            if action.dockTimer <= 0 then
                self.arrivalAction = nil
                self:dockPlayer(dock)
                self:autosave()
            end
            return
        elseif action.dockTimer then
            -- Player flew back out of docking range during the approach delay
            self.arrivalAction = nil
            self:notify("Docking approach canceled.", { 0.85, 0.75, 0.55 })
            return
        end
        if refused and SystemOverview.same(refused.entity, action.entity) then
            self.arrivalAction = nil
            AutoPilotSystem:disengage(self.playerShip)
            self:notify(self:dockRefusal(refused) or "Docking refused.", { 1.0, 0.4, 0.3 })
            ShipVoice.play("docking_denied")
            return
        end
    elseif action.kind == "deploy" then
        if self:shipDistanceTo(action.anchor.position) <= Config.game.outposts.deployRange then
            self.arrivalAction = nil
            AutoPilotSystem:disengage(self.playerShip)
            self:finishDeploy(action.kind_, action.anchor)
            return
        end
    elseif action.kind == "jump" then
        local gate = self:gateInRange()
        if gate and SystemOverview.same(gate.entity, action.entity) then
            self.arrivalAction = nil
            self:spoolGate(gate)
            return
        end
    end
    if not AutoPilotSystem:isActive(self.playerShip) then
        self.arrivalAction = nil
        local stopped = {
            dock = "Stopped short of the station: not docking.",
            jump = "Stopped short of the gate: not jumping.",
            deploy = "Stopped short of the slot: not deploying.",
        }
        self:notify(stopped[action.kind] or "Autopilot stopped.", { 1.0, 0.7, 0.3 })
    end
end

------------------------------------------------------------------------------
-- Deploying an outpost (PlayerStations): a kit, a free slot on a planet's
-- station ring or along a belt, and the ship there
------------------------------------------------------------------------------

--- How far the player's ship is from a position (math.huge without a ship).
---@param p Position|NpcPoint
---@return number
function Meridian:shipDistanceTo(p)
    local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return math.huge end
    local pos = body:getPos()
    local dx, dy, dz = pos.x - p.x, pos.y - p.y, pos.z - p.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@class OutpostKitSource
---@field kind "hold"|"hangar"
---@field stock StockComponent
---@field key? string
---@field label string

--- Where a kind's kit is to be had in this system: the hold first, then
--- the player's hangars at the stations here.
---@param kind string
---@return OutpostKitSource|nil source
function Meridian:kitSource(kind)
    local def = PlayerStations.kitOf(kind)
    if not def then return nil end
    if PlayerCargo:count(def.id) > 0 then
        return { kind = "hold", stock = PlayerCargo:get(), label = "your hold" }
    end
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        local record = dock.key and PlayerFactories.stations[dock.key]
        if record and record.hangar:count(def.id) > 0 then
            return { kind = "hangar", stock = record.hangar, key = dock.key,
                     label = "your storage at " .. dock.label }
        end
    end
    return nil
end

--- The outpost kinds the player could deploy here and now, in
--- Config.game.outposts.order: { kind, name, source }.
---@return { kind: string, name: string, source: OutpostKitSource }[]
function Meridian:deployableKinds()
    ---@type { kind: string, name: string, source: OutpostKitSource }[]
    local list = {}
    if not self:isTravelGame() then return list end
    for _, kind in ipairs(Config.game.outposts.order) do
        local cfg = PlayerStations.kindOf(kind)
        local source = cfg and self:kitSource(kind)
        if cfg and source then list[#list + 1] = { kind = kind, name = cfg.name, source = source } end
    end
    return list
end

--- Deploy an outpost of `kind` at the nearest free slot of a planet or a
--- belt: now, if the ship is at it; otherwise fly there and deploy on
--- arrival (processArrivalAction).
---@param kind string
---@param parent Entity a planet or an asteroid belt
---@param parentName string|nil
function Meridian:deployOutpost(kind, parent, parentName)
    local cfg = PlayerStations.kindOf(kind)
    if not cfg or not parent or not parent:isValid() or not self.playerShip then return end
    if self.docked then
        self:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return
    end
    if not self:kitSource(kind) then
        self:notify(string.format("No %s here: carry one in your hold, or keep one in storage in this system.",
            PlayerStations.kitOf(kind).name), { 1.0, 0.7, 0.3 })
        return
    end
    local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
    if not rbCmp then return end
    local from = rbCmp:getRigidBody():getPos()
    local anchor = PlayerStations:nearestFreeAnchor(self, parent, from)
    if not anchor then
        self:notify(string.format("No free slot at %s.", parentName or "that"), { 1.0, 0.7, 0.3 })
        return
    end
    if self:shipDistanceTo(anchor.position) <= Config.game.outposts.deployRange then
        self:finishDeploy(kind, anchor)
        return
    end
    self.arrivalAction = nil
    local p = anchor.position
    AutoPilotSystem:engagePosition(self.playerShip, Position(p.x, p.y, p.z),
        Config.game.outposts.deployRange * 0.5)
    self.arrivalAction = { kind = "deploy", kind_ = kind, anchor = anchor, entity = parent }
    self:notify(string.format("Autopilot: deploying a %s at %s", cfg.name, parentName or "the slot"),
        AUTOPILOT_MESSAGE_COLOR)
end

--- The ship is at the slot: spend the kit, record the outpost and build it.
---@param kind string
---@param anchor { id: string, position: NpcPoint, free?: boolean }
---@return Entity|nil station
function Meridian:finishDeploy(kind, anchor)
    local source = self:kitSource(kind)
    local def = PlayerStations.kitOf(kind)
    if not source or not def then
        self:notify("The kit is gone: not deploying.", { 1.0, 0.7, 0.3 })
        return
    end
    -- Someone may have taken the slot meanwhile (another outpost)
    for _, other in ipairs(PlayerStations:anchors(self)) do
        if other.id == anchor.id and not other.free then
            self:notify("That slot is taken now: not deploying.", { 1.0, 0.7, 0.3 })
            return
        end
    end
    if source.stock:remove(def.id, 1) < 1 then return end
    local system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    local record = PlayerStations:deploy(kind, self.currentSystemId or 1, anchor --[[@as OutpostAnchor]], system and system.name)
    if not record then
        source.stock:add(def.id, 1)
        return
    end
    local station = self:buildPlayerStation(record)
    local entry = self.playerStationEntities[#self.playerStationEntities]
    local places = self.npcs and self.npcs.places
    if places then
        local dock = self:openPlayerStation(entry, places.docks)
        if dock then table.insert(places.stations, dock.position) end
    end
    SystemOverview:invalidate()
    if self.mapState then
        self.mapState._entityListBuilt = false
    end
    self:notify(string.format("%s deployed (the kit from %s). Dock to set up its lines and market.",
        record.name, source.label), { 0.3, 1.0, 0.45 })
    ShipVoice.play("outpost_online")
    Log.Info("Outpost: %s (%s) at %s in system %d", record.name, kind, anchor.id, record.systemId)
    self:autosave()
    return station
end

end
