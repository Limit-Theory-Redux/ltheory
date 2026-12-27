-- The player's ship in the main game state, built and swapped for another: installs its methods on the
-- LimitTheoryRedux class.
local CoreComponents = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local ShipKinds = require('Shared.Definitions.ShipKindDefs')
local SaveArchetypes = require('Core.Save.SaveArchetypes')
local StartPlace = require('States.App.LTheoryRedux.StartPlace')

-- How far from the old ship a hull looks for room, in halves of its radius: for the largest hulls, well
-- clear of a station.
local ROOM_STEPS = 24
-- The room a hull needs against its size (its scale): its nose, wings and turrets reach past it.
local HULL_REACH = 1.4

---Builds a hull that can fly, unarmed and with no one at its controls.
---@param game table
---@param shipType integer Enums.ShipType
---@param config ShipGenConfig Placed (`position`) and with a flight profile
---@param seed integer
---@return table handle
local function buildHull(game, shipType, config, seed)
    local handle = game.constructManager:createShip({ seed = seed, shipType = shipType, config = config })
    local ship = handle.root
    ship:add(ConstructComponents.TravelDrive())
    ship:add(ConstructComponents.ControlInput())
    ship:add(PhysicsComponents.GravityWell(ConstructComponents.FlightProfile.ProfileOf(ship).linearDrag))
    return handle
end

---Makes a new hull the player's ship: flown by hand and by the autopilot, with its weapons.
---@param game table
---@param handle table
---@param config ShipGenConfig The one it was built with
---@param seed integer
---@param armament string|nil Its weapons, an `ArmamentRecipeDefs` entry; nil: it has none
local function takeOver(game, handle, config, seed, armament)
    local ship = handle.root
    game.playerShipHandle, game.playerShip = handle, ship

    ship:add(ConstructComponents.AutoPilot())
    ship:add(ConstructComponents.ShipFlightControl())
    if armament then
        PlayerArmament:arm(game.weaponCombat, game.constructManager, handle, config, seed, armament)
    else
        PlayerArmament:clear()
    end

    local at = config.position
    Log.Info("Player ship spawned at (%.1f, %.1f, %.1f)", at.x, at.y, at.z)
end

---Destroys the player's ship and gives the player the one `create` builds instead.
---@param game table
---@param create fun()
local function swap(game, create)
    local player = game.player
    -- The orbit camera goes back to following the ship (the new one)
    if player:getOrbitTarget() == game.playerShip then player:setOrbitTarget(nil) end
    game.constructManager:destroy(game.playerShipHandle)
    create()
    player:setShip(game.playerShip)
    PlayerManager:setShip(game.playerShip)
    -- The first person view hides the hull it looks out of when it is switched to.
    if player:getMode() == Enums.CameraMode.FirstPerson then player:setMode(Enums.CameraMode.FirstPerson) end
end

---The nearest spot with room for a hull of `radius` in place of the player's ship: where the ship is,
---else behind, above, below, beside or ahead of it. Nil when there is none within `ROOM_STEPS`.
---@param game table
---@param body RigidBody The ship's
---@param radius number
---@return Position|nil
local function roomFor(game, body, radius)
    local at, rot = body:getPos(), body:getRot()
    local ahead, up, right = rot:getForward(), rot:getUp(), rot:getRight()
    local ways = { { ahead, -1 }, { up, 1 }, { up, -1 }, { right, 1 }, { right, -1 }, { ahead, 1 } }
    for step = 0, ROOM_STEPS do
        for _, way in ipairs(ways) do
            local axis, off = way[1], way[2] * step * radius / 2
            local spot = Position(at.x + axis.x * off, at.y + axis.y * off, at.z + axis.z * off)
            if game.world:queryRadius(spot, radius, body).len == 0 then return spot end
        end
    end
    return nil
end

---Puts the player's ship somewhere, at rest.
---@param ship Entity
---@param at Position
---@param rotation Quat
local function place(ship, at, rotation)
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    body:setPos(at)
    body:setRot(rotation)
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    -- What reads the start before the first physics step reads the Transform.
    local transform = ship:get(PhysicsComponents.Transform)
    transform:setPos(at)
    transform:setRot(rotation)
    Log.Info("Player ship placed at (%.1f, %.1f, %.1f)", at.x, at.y, at.z)
end

---@param LimitTheoryRedux table
return function(LimitTheoryRedux)

    --- Spawn the player's ship where the scenario says, or at the default spot: a fighter in the
    --- independents' hull style (`HullStyleDefs`), as the ships the player buys are built (the player
    --- has no faction).
    function LimitTheoryRedux:spawnPlayerShip()
        local spawnPos = self.scenario.spawnShip and self.scenario.spawnShip(self) or self:defaultShipSpawn()
        local generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter")
        self:createPlayerShip(spawnPos, Enums.ShipType.Fighter, 1, self.rng:get31(), generation)
    end

    --- Moves the player's ship to where the scenario has it start among the stations (`placeShip`), at rest.
    --- It stays where it was spawned when the scenario has no such place.
    function LimitTheoryRedux:placePlayerShip()
        if not self.scenario.placeShip or not self.playerShip then return end
        local at, rotation = self.scenario.placeShip(self)
        if at then place(self.playerShip, at, rotation) end
    end

    --- A plain fighter for the player to go on in (`Succession`), before `station`, else where a new game starts.
    --- It is the player's ship at once; the one they flew stays where it is.
    ---@param station Entity|nil
    ---@param seed integer
    ---@return Entity ship
    function LimitTheoryRedux:createNextShip(station, seed)
        local at, rotation
        if station then at, rotation = StartPlace.before(self, station) end
        if not at and self.scenario.placeShip then at, rotation = self.scenario.placeShip(self) end
        at = at or self.scenario.spawnShip and self.scenario.spawnShip(self) or self:defaultShipSpawn()
        -- The weapons of the ship they flew fire no more.
        PlayerArmament:release()
        self:createPlayerShip(at, Enums.ShipType.Fighter, 1, seed,
            HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter"))
        if rotation then place(self.playerShip, at, rotation) end
        return self.playerShip
    end

    --- Build a ship that flies as a fighter for the player.
    ---@param position Position
    ---@param shipType integer Enums.ShipType
    ---@param hullIdx integer index into Config.game.shipHulls (size)
    ---@param seed integer
    ---@param generation table|nil A styled hull's generation (`HullStyleDefs.generationOf`); nil for the
    ---ship type's legacy hull
    function LimitTheoryRedux:createPlayerShip(position, shipType, hullIdx, seed, generation)
        local handle, config = self:buildPlayerHull(position, shipType, hullIdx, seed, generation)
        takeOver(self, handle, config, seed, PlayerArmament.OWN_BUILD)
        -- A save rebuilds it from its seed and hull (`States/GameSave`).
        self.playerShipHull, self.playerShipStyled = hullIdx, generation ~= nil
    end

    --- A hull of the player's own build, unarmed and uncontrolled: the one they fly (`createPlayerShip`),
    --- or the one they left to fly another (`PlayerShipSwap`).
    ---@param position Position
    ---@param shipType integer Enums.ShipType
    ---@param hullIdx integer index into Config.game.shipHulls (size)
    ---@param seed integer
    ---@param generation table|nil As `createPlayerShip`'s
    ---@return table handle, table config
    function LimitTheoryRedux:buildPlayerHull(position, shipType, hullIdx, seed, generation)
        -- A styled hull is sized as an NPC's of its kind (the Solo hull's scale).
        local hull = generation and Enums.ShipHulls.Solo or hullIdx
        local config = {
            position = position,
            scale = Config.game.shipHulls.scale[hull],
            isKinematic = false,
            -- The Legacy basic and capital generators size the hull by its
            -- index; the fighter's has its own size
            hull = (generation or shipType ~= Enums.ShipType.Fighter) and hull or nil,
            flightProfile = Enums.FlightProfile.Solo,
            generation = generation, loadout = "Player", -- its modules (`Loadouts`)
        }
        local handle = buildHull(self, shipType, config, seed)
        SaveArchetypes.mark(handle.root, "player.ship")
        self:strengthenPlayerHull(handle.root)
        return handle, config
    end

    --- Gives a ship of the player's own build a fighter's hull strength, damaged as much as it was. One saved
    --- with a weaker hull has it once loaded (`States/GameSave`).
    ---@param ship Entity
    function LimitTheoryRedux:strengthenPlayerHull(ship)
        local health, strength = ship:get(CoreComponents.Health), ShipKinds.Fighter.hullHealth
        if not health or health:getMaxHealth() >= strength then return end
        local share = health:getCurrentHealth() / health:getMaxHealth()
        health:setMaxHealth(strength)
        health:setCurrentHealth(strength * share)
    end

    --- Swap the player's ship for a new one in the same place that flies as a fighter, whatever its hull.
    ---@param shipType integer Enums.ShipType
    ---@param hullIdx integer index into Config.game.shipHulls
    ---@param seed integer
    function LimitTheoryRedux:replacePlayerShip(shipType, hullIdx, seed)
        local position = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
        swap(self, function() self:createPlayerShip(position, shipType, hullIdx, seed) end)
    end

    --- Swap the player's ship for one of a ship kind (`ShipKindDefs`), at rest and facing the same way:
    --- the kind's hull in the independents' style, at its size, with its flight profile and weapons. It
    --- takes the old ship's place, or the nearest spot its hull has room. A save doesn't keep the kind,
    --- so this is for scenarios that can't be saved (`canSave`).
    ---@param kindName string
    ---@param seed integer
    ---@return boolean ok False when the ship stays: it is docking or docked, or there is no room
    ---@return string|nil why
    function LimitTheoryRedux:replacePlayerShipByKind(kindName, seed)
        local kind = assert(ShipKinds[kindName], "no ship kind " .. tostring(kindName))
        if DockingSystem:phaseOf(self.playerShip) then return false, "Undock first" end
        local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        local config = SpawnerSystem.hullConfigOf(kind, {})
        config.scale = SpawnerSystem.scaleOf(config, seed)
        config.position = roomFor(self, body, config.scale * HULL_REACH)
        if not config.position then return false, "No room here for a " .. kindName end
        config.rotation = body:getRot()
        local armament = kind.armed and (kind.armament or "Fighter") or nil
        swap(self, function()
            takeOver(self, buildHull(self, Enums.ShipType.Fighter, config, seed), config, seed, armament)
        end)
        return true
    end

end
