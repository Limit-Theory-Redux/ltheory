-- The player's ship in the main game state, built and swapped for another: installs its methods on the
-- LimitTheoryRedux class.
local ConstructComponents = require('Modules.Constructs.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local PlayerArmament = require('Modules.Player.Managers.PlayerArmament')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local HullStyles = require('Shared.Definitions.HullStyleDefs')
local SaveArchetypes = require('Core.Save.SaveArchetypes')

---Builds a ship and makes it the player's: with what a ship needs to be flown by hand and by the
---autopilot, and a fighter's weapons for its hull.
---@param game table
---@param shipType integer Enums.ShipType
---@param config ShipGenConfig Placed (`position`) and with a flight profile
---@param seed integer
local function build(game, shipType, config, seed)
    local handle = game.constructManager:createShip({ seed = seed, shipType = shipType, config = config })
    local ship = handle.root
    game.playerShipHandle, game.playerShip = handle, ship

    ship:add(ConstructComponents.TravelDrive())
    ship:add(ConstructComponents.AutoPilot())
    ship:add(ConstructComponents.ShipFlightControl())
    ship:add(ConstructComponents.ControlInput())
    ship:add(PhysicsComponents.GravityWell(ConstructComponents.FlightProfile.ProfileOf(ship).linearDrag))
    PlayerArmament:arm(game.weaponCombat, game.constructManager, handle, config, seed)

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

    --- Build a ship that flies as a fighter for the player.
    ---@param position Position
    ---@param shipType integer Enums.ShipType
    ---@param hullIdx integer index into Config.game.shipHulls (size)
    ---@param seed integer
    ---@param generation table|nil A styled hull's generation (`HullStyleDefs.generationOf`); nil for the
    ---ship type's legacy hull
    function LimitTheoryRedux:createPlayerShip(position, shipType, hullIdx, seed, generation)
        -- A styled hull is sized as an NPC's of its kind (the Solo hull's scale).
        local hull = generation and Enums.ShipHulls.Solo or hullIdx
        build(self, shipType, {
            position = position,
            scale = Config.game.shipHulls.scale[hull],
            isKinematic = false,
            -- The Legacy basic and capital generators size the hull by its
            -- index; the fighter's has its own size
            hull = (generation or shipType ~= Enums.ShipType.Fighter) and hull or nil,
            flightProfile = Enums.FlightProfile.Solo,
            generation = generation, loadout = "Player", -- its modules (`Loadouts`)
        }, seed)
        -- A save rebuilds it from its seed and hull (`States/GameSave`).
        self.playerShipHull, self.playerShipStyled = hullIdx, generation ~= nil
        SaveArchetypes.mark(self.playerShip, "player.ship")
    end

    --- Swap the player's ship for a new one in the same place that flies as a fighter, whatever its hull.
    ---@param shipType integer Enums.ShipType
    ---@param hullIdx integer index into Config.game.shipHulls
    ---@param seed integer
    function LimitTheoryRedux:replacePlayerShip(shipType, hullIdx, seed)
        local position = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
        swap(self, function() self:createPlayerShip(position, shipType, hullIdx, seed) end)
    end

end
