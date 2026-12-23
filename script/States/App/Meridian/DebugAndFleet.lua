-- Meridian domain controller: DebugAndFleet
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local CoreComponentsAll = D.CoreComponentsAll
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local PlayerWallet = D.PlayerWallet
    local PlayerCargo = D.PlayerCargo
    local PlayerFactories = D.PlayerFactories
    local PlayerFleet = D.PlayerFleet
    local ShipFittingSystem = D.ShipFittingSystem
    local Fittings = D.Fittings

------------------------------------------------------------------------------
-- The debug menu (~, UI/HmGui/Views/Gameplay/DebugMenu.lua): for testing
------------------------------------------------------------------------------

function Meridian:toggleDebugMenu()
    self:uiCoordinator():toggleDebugMenu()
end

---@param n number
function Meridian:debugGiveCredits(n)
    PlayerWallet:add(n, "Debug")
    self:notify(string.format("Debug: +%s", PlayerWallet.format(n)), { 1.0, 0.6, 0.25 })
end

--- Units of an item into the hold (the hangar when docked), room or not.
---@param def ItemDefinition
---@param n integer
function Meridian:debugGiveItem(def, n)
    local store = self.docked and self.docked.key and PlayerFactories:hangar(self.docked.key) or PlayerCargo:get()
    store:restore(def.id, n)
    self:notify(string.format("Debug: +%d %s (%s)", n, def.displayName, self.docked and "storage" or "hold"),
        { 1.0, 0.6, 0.25 })
end

--- A new, empty ship of a hull, flown where the ship is now (docked or not).
---@param hull HullDefinition
function Meridian:debugFlyHull(hull)
    self.pendingShipChange = { debugHull = hull }
end

--- The best weapon that fits in every mount of the ship (tools stay), then
--- the ship rebuilt so every mount is in its battery.
function Meridian:debugArmShip()
    local ship = PlayerFleet:active()
    if not ship or not self.playerShip then return end
    PlayerFleet:record(self.playerShip)
    local order = { s = 1, m = 2, l = 3, c = 4 }
    ---@type FittingDefinition[]
    local weapons = {}
    for _, def in ipairs(Fittings:getAll()) do
        if def:isWeapon() and not def:isTool() then weapons[#weapons + 1] = def end
    end
    local armed = 0
    for _, mount in ipairs(ShipFittingSystem:mounts(self.playerShip)) do
        local current = ship.weapons[mount.mountId] and Fittings:get(ship.weapons[mount.mountId])
        if not (current and current:isTool()) then
            local best = nil
            for _, def in ipairs(weapons) do
                if ShipFittingSystem:weaponFits(def, mount.sizeClass) and (not best
                        or (order[def.sizeClass] or 0) > (order[best.sizeClass] or 0)) then
                    best = def
                end
            end
            if best then
                ship.weapons[mount.mountId] = best.id
                armed = armed + 1
            end
        end
    end
    self.pendingShipChange = { debugRebuild = true }
    self:notify(string.format("Debug: %d %s armed", armed, armed == 1 and "mount" or "mounts"), { 1.0, 0.6, 0.25 })
end

function Meridian:debugRepair()
    if not self.playerShip then return end
    local health = self.playerShip:get(CoreComponentsAll.Health)
    if health then health:setCurrentHealth(health:getMaxHealth()) end
    local defense = self.playerShip:get(ConstructComponents.Defense)
    if defense then defense:setCurrentShield(defense:getMaxShield()) end
end

--- An NPC of a role beside the ship.
---@param role string
function Meridian:debugSpawn(role)
    local here = self:shipPosition()
    if not (here and self.npcs) then return end
    self.npcs:spawnWithEscorts(role, self.npcs:near(here, 3))
    self:notify("Debug: spawned a " .. role, { 1.0, 0.6, 0.25 })
end

--- Straight to a system: no gate, no drive, no fuel.
---@param systemId integer
function Meridian:debugJump(systemId)
    if systemId == self.currentSystemId or not self.galaxy then return end
    if self.docked then
        self:notify("Debug: undock first.", { 1.0, 0.6, 0.25 })
        return
    end
    self:setDebugMenuOpen(false)
    self:startJump({ destination = self.galaxy.systems[systemId] }, true)
end

--- Carry out a queued change of ship (`flyShip`, `commissionHull`), between
--- frames.
function Meridian:processShipChange()
    local pending = self.pendingShipChange
    if not pending then return end
    self.pendingShipChange = nil
    -- The debug menu's: a new ship of a hull, or the same one rebuilt, where
    -- it is, docked or not
    if pending.debugHull or pending.debugRebuild then
        local rbCmp = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if not rb then return end
        local p, facing = rb:getPos(), rb:getRot():getForward()
        if pending.debugHull then
            PlayerFleet:record(self.playerShip)
            local ship = PlayerFleet:commission(pending.debugHull, nil)
            if ship then PlayerFleet:setActive(ship, nil) end
        end
        local dock = self.docked
        self:respawnPlayerShip(Position(p.x, p.y, p.z), facing)
        if dock then self:dockPlayer(dock) end
        if pending.debugHull then
            self:notify("Debug: now flying a " .. pending.debugHull.displayName, { 1.0, 0.6, 0.25 })
        end
        return
    end
    local dock = self.docked
    if not dock then
        self:notify("Ships are changed at a station.", { 1.0, 0.7, 0.3 })
        return false
    end
    local hangar = dock.key and PlayerFactories:hangar(dock.key)
    -- What is on the ship now is what it keeps, whoever fitted it
    PlayerFleet:record(self.playerShip)
    local previous = PlayerFleet:active()

    local ship = pending.ship ---@type PlayerShip|nil
    if pending.hull then
        -- A hull out of the hangar becomes a ship of the player's
        if not hangar or hangar:count(pending.hull.itemId) < 1 then
            self:notify("That hull is not in this hangar.", { 1.0, 0.4, 0.3 })
            return false
        end
        if hangar:remove(pending.hull.itemId, 1) < 1 then
            self:notify("That hull is not in this hangar.", { 1.0, 0.4, 0.3 })
            return false
        end
        ship = PlayerFleet:commission(pending.hull, dock.key)
        if not ship then
            hangar:add(pending.hull.itemId, 1)
            self:notify("That hull cannot be made into a ship.", { 1.0, 0.4, 0.3 })
            return false
        end
    end
    if not ship then return false end

    local ok, reason = PlayerFleet:setActive(ship, dock.key)
    if not ok then
        self:notify("Cannot take that ship: " .. (reason or "unable to switch to that ship"), { 1.0, 0.4, 0.3 })
        return false
    end

    -- Rebuild the ship where it is docked, in the new frame
    local body = self.playerShip and self.playerShip:get(PhysicsComponents.RigidBody)
    local rb = body and body:getRigidBody()
    local position = rb and rb:getPos() or Position(dock.position.x, dock.position.y, dock.position.z)
    self:respawnPlayerShip(Position(position.x, position.y, position.z), nil)
    -- Docked again: the new ship is inside the station, as the old one was
    self:dockPlayer(dock)
    self:notify(string.format("Now flying %s (%s stays here%s)", ship.name,
        previous and previous.name or "nothing",
        previous and PlayerFleet.fittingCount(previous) > 0 and ", fitted as it is" or ""),
        { 0.6, 0.9, 1.0 })
    return true
end

--- Take everything out of one of the player's ships and leave it in this
--- station's hangar.
---@param ship PlayerShip
---@return boolean stripped
function Meridian:stripShip(ship)
    local dock = self.docked
    if not ship then return false end
    if not dock then
        self:notify("A ship is stripped at a station.", { 1.0, 0.7, 0.3 })
        return false
    end
    local hangar = dock.key and PlayerFactories:hangar(dock.key)
    if ship.id == (PlayerFleet.activeId or -1) then PlayerFleet:record(self.playerShip) end
    local taken, reason = PlayerFleet:strip(ship, hangar, self.playerShip)
    if taken < 1 then
        self:notify("Nothing came off: " .. (reason or "no fittings could be removed"), { 1.0, 0.7, 0.3 })
        return false
    end
    if ship.id == (PlayerFleet.activeId or -1) then self:applyFitToShip() end
    self:notify(string.format("%s stripped: %d %s in storage.", ship.name, taken, taken == 1 and "fitting" or "fittings"),
        { 0.6, 0.9, 1.0 })
    return true
end

--- Give a ship's bare hull back as an item to sell. Only an empty ship, and
--- not the one being flown.
---@param ship PlayerShip
---@return boolean done
function Meridian:decommissionShip(ship)
    local dock = self.docked
    if not ship or not dock then return false end
    local hangar = dock.key and PlayerFactories:hangar(dock.key)
    local ok, reason = PlayerFleet:decommission(ship, hangar)
    if not ok then
        self:notify("Cannot break that ship up: " .. (reason or "unable to decommission that ship"), { 1.0, 0.4, 0.3 })
        return false
    end
    self:notify(string.format("%s broken up: the hull is in the hangar.", ship.name),
        { 0.6, 0.9, 1.0 })
    return true
end

end
