local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local SensorComponents = require("Modules.Sensors.Components")
local DockingComponents = require("Modules.Docking.Components")
local PlayerComponents = require("Modules.Player.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local CoreComponents = require("Modules.Core.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerArmament = require("Modules.Player.Managers.PlayerArmament")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local HullStyles = require("Shared.Definitions.HullStyleDefs")
local SavedBody = require("Shared.Helpers.SavedBody")
local ShipPower = require("Modules.Fitting.ShipPower")

local ShipData = ConstructComponents.ShipData

-- Design: doc/script/player.md ("Flying another of your ships")

---The player flies another of their ships: one docked at the station the player is docked at (`fly`), or with
---both in open space one near or far (`flyInSpace`; `ShipSwitch` offers it). The ship they leave joins the fleet
---with its hold: docked, with a captain on a dock order (`moored`), or holding where it is. The ship they board
---leaves the fleet, its captain, orders and project. What was the player's about the old ship follows them: the
---taken contract, escorts, Follow and Guard orders, escort projects.
---
---A ship keeps how it is built and saved whoever flies it. Each has the spawner's entry: a fleet ship in
---the spawner's ships, the flown one here (`flown`; none for the ship New Game built while the player
---has never left it).
---@class PlayerShipSwap
---@field flown PlayerShipEntry|nil
---@overload fun(self: PlayerShipSwap): PlayerShipSwap class internal
---@overload fun(): PlayerShipSwap class external
local PlayerShipSwap = Class("PlayerShipSwap", function(self)
    self:clear()
end)

---A spawner's entry of a ship (`SpawnedShip`), with how to build one of the player's own build again.
---@class PlayerShipEntry
---@field entity Entity
---@field handle table
---@field name string
---@field kind string A key of `ShipKindDefs`
---@field seed integer
---@field generation table|nil
---@field hull integer
---@field battery WeaponBattery|nil
---@field playerBuild { shipType: integer, hullIdx: integer, styled: boolean }|nil

-- The kind the ship New Game built flies as in the fleet: a fighter's hull and weapons.
local OWN_BUILD_KIND = "Fighter"

---Forgets the flown ship (the game ended).
function PlayerShipSwap:clear()
    ---@type PlayerShipEntry|nil
    self.flown = nil
end

local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

local function agentCommands()
    return require("Modules.Economy.Managers.AgentCommands")
end

---@param entity Entity
---@return string
local function nameOf(entity)
    local name = entity:get(NameComponent)
    return name and name:getTrueName() or tostring(entity)
end

---@param ship Entity
---@return PlayerShipEntry|nil entry
---@return integer|nil index In the spawner's ships
local function fleetEntry(ship)
    for i, entry in ipairs(spawner():getAgents()) do
        if entry.entity == ship then return entry, i end
    end
    return nil
end

---The entry of the flown ship when it is `ship`, under its name now.
---@param ship Entity
---@return PlayerShipEntry|nil
function PlayerShipSwap:flownEntry(ship)
    local entry = self.flown
    if not entry or entry.entity ~= ship then return nil end
    entry.name = nameOf(ship)
    return entry
end

---The flown ship's kind in words ("Hauler") when it is one taken from the fleet; nil otherwise. Its hull's
---data names the generator's type, a fighter for a hauler too.
---@param ship Entity
---@return string|nil
function PlayerShipSwap:kindOf(ship)
    local entry = self.flown
    return entry and entry.entity == ship and ShipKinds[entry.kind].name or nil
end

---Why the player can't fly `ship` now: "undocked" while they are not docked, "none" for a ship that
---isn't in their fleet, "away" while it isn't docked where they are, "wreck" for a destroyed one; nil
---when they can.
---@param ship Entity
---@return string|nil
function PlayerShipSwap:blocker(ship)
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local flown = PlayerManager:getShip()
    if not flown or not DockingSystem:isDocked(flown) then return "undocked" end
    if not require("Modules.Player.Managers.PlayerFleet"):owns(ship) then return "none" end
    local station = Registry:alive(flown:get(DockingComponents.Docking):getStation())
    local PlayerShipSales = require("Modules.Player.Managers.PlayerShipSales")
    if not station or not PlayerShipSales.isDockedAt(station, ship) then return "away" end
    local health = ship:get(CoreComponents.Health)
    if health and health:isDestroyed() then return "wreck" end
    return nil
end

---Why the player can't take over `ship` in open space (`flyInSpace`): "docked" while either ship is at a port,
---"travel" with the travel drive of the ship flown on, "jump" while either opens a wormhole or goes through a gate,
---else as `blocker`; nil when they can.
---@param ship Entity
---@return string|nil
function PlayerShipSwap:spaceBlocker(ship)
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local flown = PlayerManager:getShip()
    if not flown or not require("Modules.Player.Managers.PlayerFleet"):owns(ship) then return "none" end
    if DockingSystem:phaseOf(flown) or DockingSystem:phaseOf(ship) then return "docked" end
    local drive = flown:get(ConstructComponents.TravelDrive)
    if drive and (drive:isActive() or drive:getState() == "charging") then return "travel" end
    local WormholeDriveSystem = require("Modules.Travel.Systems.WormholeDriveSystem")
    local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
    for _, one in ipairs({ flown, ship }) do
        if WormholeDriveSystem:isBusy(one) or GatePassageSystem:isPassing(one) then return "jump" end
        local health = one:get(CoreComponents.Health)
        if health and health:isDestroyed() then return "wreck" end
    end
    return nil
end

---Puts a ship among the spawner's, its weapons (`construction`) on their own AI.
---@param game LimitTheoryRedux
---@param entry PlayerShipEntry
---@param construction ArmedShipConstruction|nil
local function joinFleet(game, entry, construction)
    entry.battery = nil
    if construction and game.weaponCombat then
        local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
        entry.battery = game.weaponCombat:addBattery(WeaponBattery(construction,
            { name = entry.name, aiActive = true, team = FactionManager.INDEPENDENT_TEAM }))
    end
    local agents = spawner():getAgents()
    agents[#agents + 1] = entry
end

---The entry of the ship the player flies; for the one New Game built, made from what the game knows.
---@param game LimitTheoryRedux
---@param ship Entity
---@return PlayerShipEntry
function PlayerShipSwap:entryOfFlown(game, ship)
    if self.flown and self.flown.entity == ship then return self.flown end
    local handle, styled = game.playerShipHandle, game.playerShipStyled
    local data = ship:get(ShipData)
    return {
        entity = ship, handle = handle, name = nameOf(ship), kind = OWN_BUILD_KIND, seed = handle.seed,
        generation = styled and HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter") or nil,
        hull = styled and Enums.ShipHulls.Solo or game.playerShipHull,
        playerBuild = {
            shipType = data and data:getShipType() or Enums.ShipType.Fighter, hullIdx = game.playerShipHull,
            styled = styled ~= false,
        },
    }
end

---Takes a fleet ship out of the fleet: what its captain was doing ends, its crew goes ashore.
---@param ship Entity
---@return PlayerShipEntry|nil entry
---@return string|nil gaveUp The contract its captain gave up, if they worked one
local function leaveFleet(ship)
    local entry, index = fleetEntry(ship)
    if not entry then return nil end
    require("Modules.Presence").DormantShips:wake(ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    local gaveUp = agent and agentCommands():stopWork(ship, agent) or nil
    PeopleManager:disembark(ship)
    table.remove(spawner():getAgents(), index)
    return entry, gaveUp
end

---A ship that waits for the departure lane stays in its port: whoever asked for it is off it.
---@param ship Entity
local function stayDocked(ship)
    local docking = ship:get(DockingComponents.Docking)
    if docking then docking.wantsOut, docking.wantsOutSince = nil, nil end
end

---Gives the player the controls and weapons of a ship taken out of the fleet.
---@param game LimitTheoryRedux
---@param entry PlayerShipEntry
function PlayerShipSwap:board(game, entry)
    local ship = entry.entity
    self.flown = entry
    local battery = entry.battery
    local construction = battery and battery.construction
    if battery and game.weaponCombat then game.weaponCombat:removeBattery(battery) end
    entry.battery = nil

    for _, component in ipairs({ ConstructComponents.TravelDrive, ConstructComponents.ControlInput,
        ConstructComponents.AutoPilot, ConstructComponents.ShipFlightControl }) do
        if not ship:get(component) then ship:add(component()) end
    end
    if not ship:get(PhysicsComponents.GravityWell) then
        ship:add(PhysicsComponents.GravityWell(ConstructComponents.FlightProfile.ProfileOf(ship).linearDrag))
    end
    -- The player's own ship has no label in the world.
    for i = #(game.labeledEntities or {}), 1, -1 do
        if game.labeledEntities[i].entity == ship then table.remove(game.labeledEntities, i) end
    end

    game.playerShip, game.playerShipHandle = ship, entry.handle
    local build = entry.playerBuild
    if build then game.playerShipHull, game.playerShipStyled = build.hullIdx, build.styled end
    PlayerArmament:adopt(game.weaponCombat, construction)
end

---Takes the player's controls off the ship they left: it flies as a fleet ship does.
---@param ship Entity
local function strip(ship)
    for _, component in ipairs({ ConstructComponents.AutoPilot, ConstructComponents.ShipFlightControl,
        SensorComponents.Sensor }) do
        if ship:get(component) then ship:remove(component) end
    end
    local power = ShipPower.of(ship)
    if power then power:clearAsks() end
    local input = ship:get(ConstructComponents.ControlInput)
    if input then input:clearAxes() end
end

---Mans the ship the player left and orders it to stay docked at `station`, or without one to hold where it is.
---@param entry PlayerShipEntry
---@param station Entity|nil
local function moor(entry, station)
    local ship, s, player = entry.entity, spawner(), PlayerManager:getPlayer()
    -- Its team as a fleet ship's, its weapons' too.
    FactionManager:enlist(ship)
    local name = ship:get(NameComponent)
    if not name:getOwnName() then name:rename(s:nextName(ShipKinds[entry.kind].name)) end
    entry.name = name:getName()
    s:man(ship, ShipKinds[entry.kind], player)
    local inventory = ship:get(Economy.Inventory)
    require("Modules.Economy.Managers.EconomySetup").equipAgent(ship, {
        kind = entry.kind, capacity = inventory:getCapacity(), accepts = inventory:getAccepts(), owner = player,
    })
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    if station then
        agentCommands():issue(ship, agent, "dock", station)
        agent.moored = true
        agent.activity = "docked at " .. nameOf(station)
    else
        agentCommands():issue(ship, agent, "hold")
    end
    s:announce(ship, entry.name, "ship")
end

---A project condition with every "Gone" of `old` (an entity id) reading `new`.
---@param condition table|nil
---@param old integer
---@param new integer
local function moveGone(condition, old, new)
    if type(condition) ~= "table" then return end
    if condition[1] == "Gone" and condition.entity == old then condition.entity = new end
    for _, part in ipairs(condition) do moveGone(part, old, new) end
end

---What others did about the ship the player flew, they do about the one they fly now: Follow and Guard
---orders, escorts under way, the player's escort projects and ships that gave up to it. (Standing escort
---orders move in `PlayerManager:setShip`.)
---@param old Entity
---@param new Entity
local function retarget(old, new)
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        if (agent.command == "follow" or agent.command == "guard") and agent.commandTargetId == old.id then
            agent.commandTargetId = new.id
            local ship = PeopleManager:postOf(commander)
            if ship and agent.command == "follow" then
                agentCommands():leaveWing(ship)
                require("Modules.Economy.Systems.EconomyAgentSystem"):dropOrder(agent)
                agent.commandApplied = false
            end
        end
        -- A hired escort goes over to the new ship; one under standing orders ends, and is taken again.
        local job = agent.job
        if job and job.kind == "escort" and not job.follow and job.wardId == old.id then job.wardId = new.id end
    end
    for _, combat in Registry:view(Factions.CombatAgent) do
        if combat.ward == old.id then combat.ward = new.id end
    end
    -- A ship that waits to be taken over waits for the player, not for the hull they flew.
    for _, surrender in ipairs(require("Modules.Factions.Systems.SurrenderSystem").list) do
        if surrender.victor == old.id then surrender.victor = new.id end
    end
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local player = PlayerManager:getPlayer()
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Escort" and data:isOpen() and data.ownerId == player.id and data.target.ward == old.id then
            data.target.ward = new.id
            data.condition = require("Shared.Definitions.ProjectDefs").get("Escort").done(data.target)
            moveGone(data.failIf, old.id, new.id)
            if data.contract then data.contract.ward = new.id end
        end
    end
end

---Moves the security contract the player has taken to the ship they fly now.
---@param old Entity
---@param new Entity
local function moveContract(old, new)
    local contract = old:get(PlayerComponents.Contract)
    if not contract then return end
    local moved = PlayerComponents.Contract(contract)
    moved.onPost = contract.onPost
    old:remove(PlayerComponents.Contract)
    new:add(moved)
end

---The player, docked, flies `ship` from now on (`blocker`); the ship they flew stays docked, in the
---fleet.
---@param ship Entity
---@return boolean done
---@return string|nil gaveUp The contract the captain of `ship` gave up, if they worked one
function PlayerShipSwap:fly(ship)
    if self:blocker(ship) then return false end
    return self:swapTo(ship, require("Modules.Player.Systems.PlayerDockingSystem"):station())
end

---The player, in open space, flies `ship` from now on (`spaceBlocker`), wherever it is in the system; the ship they
---flew holds where it is, in the fleet. A journey plotted for the ship left ends, and a travel drive the captain of
---`ship` had on stops: its way is the player's now.
---@param ship Entity
---@return boolean done
---@return string|nil gaveUp As `fly`
function PlayerShipSwap:flyInSpace(ship)
    if self:spaceBlocker(ship) then return false end
    require("Modules.Travel.Managers.GalaxyRoute"):clear()
    local done, gaveUp = self:swapTo(ship, nil)
    if not done then return false end
    local drive, input = ship:get(ConstructComponents.TravelDrive), ship:get(ConstructComponents.ControlInput)
    if drive:getState() ~= "idle" then
        drive:setHeld(false)
        drive:setPace(nil, nil)
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end
    -- The camera is in another place: the ships there wake now.
    require("Modules.Presence").DormantShips:lookAgain()
    return true, gaveUp
end

---The player goes from the ship they fly to `ship`.
---@private
---@param ship Entity
---@param station Entity|nil Where both are docked; nil in open space
---@return boolean done
---@return string|nil gaveUp
function PlayerShipSwap:swapTo(ship, station)
    local game = require("Modules.Player.Managers.FarAssets").game
    if not game or not fleetEntry(ship) then return false end
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    local PlayerAim = require("Modules.Player.Managers.PlayerAim")
    local old = PlayerManager:getShip()
    local left = self:entryOfFlown(game, old)
    require("Modules.Player.Managers.PlayerMining"):finish(old)
    local picked = PlayerAim:getPicked()

    local construction = PlayerArmament:release()
    local entry, gaveUp = leaveFleet(ship)
    stayDocked(ship)
    stayDocked(old)
    PlayerManager:setShip(ship)
    self:board(game, entry)
    game.player:setShip(ship)
    if station then
        -- Docked: its port holds it until it leaves, when the player gets the controls.
        require("Modules.Constructs.Systems.ControlOwnerSystem"):setManual(ship, false)
        PlayerDockingSystem.docking, PlayerDockingSystem.lastPhase = true, Enums.DockingPhase.Docked
    else
        PlayerDockingSystem.docking, PlayerDockingSystem.lastPhase = false, nil
    end
    PlayerDockingSystem.inReach, PlayerDockingSystem.waitingAt = nil, nil
    if PlayerDockingSystem:getCourse() == ship then PlayerDockingSystem:setCourse(nil) end

    strip(old)
    retarget(old, ship)
    moveContract(old, ship)
    joinFleet(game, left, construction)
    moor(left, station)

    -- A target picked stays picked, but for the ship boarded.
    PlayerAim:clear()
    if picked and picked ~= ship then PlayerAim:pick(picked) end
    require("Modules.Player.Managers.PlayerShipSales").pick(nil)
    require("Modules.Player.Managers.PlayerAssets"):rebuild()
    Log.Info("Player: flies %s now, %s stays %s", nameOf(ship), left.name,
        station and "docked at " .. nameOf(station) or "where it is")
    return true, gaveUp
end

---The player, whose ship `lost` is destroyed, goes on in `ship`: one of the spawner's, whose crew goes ashore
---first, or one just built for them (`LimitTheoryRedux:createPlayerShip`). Others' orders about the lost ship are
---about this one now. The lost ship is left as it is, with nobody at its controls, for whoever makes it a wreck.
---@param game LimitTheoryRedux
---@param ship Entity
---@param lost Entity
function PlayerShipSwap:goOn(game, ship, lost)
    local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    local PlayerAim = require("Modules.Player.Managers.PlayerAim")
    local entry = leaveFleet(ship)
    if entry then PlayerArmament:release() else self:clear() end
    PlayerManager:setShip(ship)
    if entry then
        self:board(game, entry)
    elseif PlayerArmament.battery then
        PlayerArmament.battery.team = FactionManager:teamOf(ship) or PlayerArmament.battery.team
    end
    if game.player:getOrbitTarget() == lost then game.player:setOrbitTarget(nil) end
    game.player:setShip(ship)

    stayDocked(ship)
    local phase = DockingSystem:phaseOf(ship)
    if phase == Enums.DockingPhase.Approaching or phase == Enums.DockingPhase.Failed then
        DockingSystem:release(ship)
        phase = nil
    end
    -- In a port, or on its glide in or out of one: the port has the controls until the ship is out.
    if phase then require("Modules.Constructs.Systems.ControlOwnerSystem"):setManual(ship, false) end
    PlayerDockingSystem.docking, PlayerDockingSystem.lastPhase = phase ~= nil, phase
    PlayerDockingSystem.inReach, PlayerDockingSystem.waitingAt = nil, nil
    PlayerDockingSystem:setCourse(nil)

    retarget(lost, ship)
    PlayerAim:clear()
    require("Modules.Player.Managers.PlayerShipSales").pick(nil)
    require("Modules.Player.Managers.PlayerAssets"):rebuild()
    Log.Info("Player: goes on in %s", nameOf(ship))
end

---A load: a flown ship taken from the fleet was rebuilt as a fleet ship, and the player takes it again.
---@param game LimitTheoryRedux
function PlayerShipSwap:resume(game)
    self:clear()
    local ship = PlayerManager:getShip()
    if not ship then return end
    local entry, index = fleetEntry(ship)
    if not entry then return end
    table.remove(spawner():getAgents(), index)
    self:board(game, entry)
end

---What a save keeps to build a fleet ship of the player's own build again (`player.ship`); nil for any
---other ship, the flown one too.
---@param ship Entity
---@return table|nil recipe
function PlayerShipSwap:parkedRecipe(ship)
    if ship == PlayerManager:getShip() then return nil end
    local entry = fleetEntry(ship)
    local build = entry and entry.playerBuild
    if not build then return nil end
    local body = SavedBody.capture(ship)
    local dormant = ship:get(require("Modules.Presence.Components").Dormant)
    if body and dormant and dormant.position then
        local p = dormant.position
        body.pos = { p.x, p.y, p.z }
    end
    return {
        parked = true, seed = entry.seed, shipType = build.shipType, hullIdx = build.hullIdx, styled = build.styled,
        name = entry.name, kind = entry.kind, body = body, dormant = dormant ~= nil,
    }
end

---Builds a fleet ship of the player's own build from its recipe.
---@param game LimitTheoryRedux
---@param recipe table
---@param generation table|nil
---@return Entity ship
function PlayerShipSwap:buildParked(game, recipe, generation)
    local handle, config = game:buildPlayerHull(SavedBody.position(recipe.body), recipe.shipType, recipe.hullIdx,
        recipe.seed, generation)
    local ship = handle.root
    joinFleet(game, {
        entity = ship, handle = handle, name = recipe.name, kind = recipe.kind, seed = recipe.seed,
        generation = config.generation, hull = generation and Enums.ShipHulls.Solo or recipe.hullIdx,
        playerBuild = { shipType = recipe.shipType, hullIdx = recipe.hullIdx, styled = recipe.styled },
    }, PlayerArmament.build(game.constructManager, handle, config, recipe.seed, PlayerArmament.OWN_BUILD))
    SavedBody.apply(ship, recipe.body)
    spawner():announce(ship, recipe.name, "ship")
    return ship
end

---After its components loaded: its weapons fire for its owner's team, and a virtual one sleeps again.
---@param ship Entity
---@param recipe table
function PlayerShipSwap:finishParked(ship, recipe)
    local entry = fleetEntry(ship)
    if entry and entry.battery then
        local ownership = ship:get(Economy.Ownership)
        entry.battery.team = ownership and FactionManager:teamOf(ownership:getOwner())
            or FactionManager.INDEPENDENT_TEAM
    end
    if recipe.dormant then require("Modules.Presence").DormantShips:sleep(ship) end
end

return PlayerShipSwap()
