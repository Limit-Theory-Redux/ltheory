local PhysicsComponents = require("Modules.Physics.Components")
local StarHazard = require("Modules.Exploration.Managers.StarHazard")
local GameRules = require("Shared.GameRules")
local CoreComponents = require("Modules.Core.Components")
local Actions = require("Modules.NPC.Actions")
local ConstructComponents = require("Modules.Constructs.Components")
local NpcComponents = require("Modules.NPC.Components")
local Factions = require("Modules.NPC.Factions")
local Comms = require("Modules.NPC.Comms")
local Think = require("Modules.NPC.Jobs.Think")
local GunshipRecipe = require("Modules.NPC.Managers.GunshipRecipe")
local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
local Loaded = require("Shared.Helpers.Loaded")
local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
local MiningField = require("Modules.NPC.Managers.MiningField")
local Moons = require("Modules.CelestialObjects.Managers.Moons")
local RenderComp = require("Modules.Rendering.Components").Render
local EconomyComponents = require("Modules.Economy.Components")
local Avoidance = require("Modules.NPC.Managers.Avoidance")
local NpcWarp = require("Modules.NPC.Managers.NpcWarp")
local Demand = require("Modules.Economy.Managers.Demand")
local Hulls = require("Shared.Registries.Hulls")
local HullSizeClass = require("Shared.Helpers.HullSizeClass")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local FlightModifierHelper = require("Modules.Constructs.Systems.FlightModifierHelper")
local CombatStatusHelper = require("Modules.Constructs.Systems.CombatStatusHelper")
local Deception = require("Modules.Constructs.Systems.Deception")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local NpcLifecycle = require("Modules.NPC.NpcLifecycle")
local NpcLifecycleState = NpcLifecycle.State

---@type table<string, number>
local SIZE_CLASS_LOUDNESS = { small = 0.3, medium = 0.5, large = 0.7, capital = 0.9 }

--- The class of a ship's hull, "M" where it has none.
---@param record NpcRecord
---@return string
local function hullClassOf(record)
    local loadout = record.entity:isValid() and record.entity:get(ConstructComponents.Loadout)
    return loadout and loadout.hullClass or "M"
end

--- A station a ship can dock at. Meridian makes one for each of the
--- system's stations, and one for each of the player's outposts.
---@class (exact) StationDock
---@field entity Entity the station
---@field label string its name
---@field key string what the hangar, leases and the economy file it under
---@field position Position
---@field radius number
---@field faction string its owner (Factions)
---@field outpost PlayerStation|nil the player's own outpost
---@field hideout boolean|nil the system's pirate hideout
---@field playerHideout boolean|nil a hideout built by the player
---@field revealed boolean|nil the hideout has been found out
---@field scannedClean boolean|nil analysed by the player: not the hideout

--- The system's places, where jobs send the pilots.
---@class (exact) SystemPlaces
---@field stations Position[]
---@field docks StationDock[]|nil
---@field gates JumpGatePlacement[]
---@field pointsOfInterest Position[]
---@field belts Entity[]|nil

--- An escorted convoy's run (MissionsAndLaw starts it, Actions/Convoy flies it).
---@class (exact) NpcConvoyRun
---@field contract Contract|nil the escort contract, while it stands
---@field total number the route's length
---@field marks number[] where along it (0..1) the ambush waves come
---@field nextMark integer
---@field totalWaves integer
---@field hold boolean waiting for the escort
---@field speed number cruise speed
---@field ambushers NpcRecord[]
---@field ambushed boolean|nil a wave is attacking it now
---@field remaining number|nil how far it has left to go
---@field arrived boolean|nil reached its warp point
---@field abandoned boolean|nil
---@field escortDist number|nil how far the player's ship is from it
---@field departedSaid boolean|nil
---@field waitingSaid boolean|nil

--- A gate hauler's errand: where it takes the imports it carries.
---@class (exact) NpcImportRun
---@field dock StationDock|nil
---@field orders table<integer, integer>

--- What a ship's hold carries: one kind of item at a time.
---@class (exact) NpcCargo
---@field count integer units aboard
---@field capacity integer
---@field itemId integer|nil
---@field item string|nil the item's display name, for the HUD and the logs
---@field buyPrice number|nil what a player worker paid a unit

---@class (exact) NpcAssignment
---@field nodes? fun(): NpcPoint[]
---@field escort? fun(): NpcContact|nil
---@field slot? NpcPoint

--- NpcSystem's record of one of its ships (`npc` in the actions and jobs).
---@class (exact) NpcRecord
---@field faction string its realm or clan (Factions)
---@field role string its role in Config.game.npc.roles
---@field toughness number hull plus shield as spawned
---@field handle ConstructHandle its ConstructHandle
---@field entity Entity
---@field body RigidBody
---@field pilot PilotComponent
---@field battery WeaponBattery|nil a gunship's weapons
---@field cargo NpcCargo
---@field manifest ItemStack[]|nil what it carries (its wreck drops some)
---@field plunderSubsidy number|nil hideout plunder credits committed to this merchant's load
---@field plunder ItemStack[]|nil what a pirate took from haulers
---@field label string
---@field plainLabel string|nil its label before it became a convoy
---@field labelEntry WorldLabel its entry in `game.labeledEntities`
---@field lifecycle StateMachine|nil validated NPC lifecycle state machine (NpcLifecycleState)
---@field wreckTimer number|nil seconds its wreck has left (active only in `wreck` state)
---@field dead boolean|nil true once destroyed (entered `wreck` state)
---@field removed boolean|nil
---@field removing boolean|nil
---@field fleeAt number|nil a bounty target's hull share at which it runs
---@field fleeing boolean|nil
---@field escaped boolean|nil it ran through a gate
---@field leftVia JumpGatePlacement|nil the gate it left through
---@field lastHullFraction number|nil hull fraction snapshotted before entity teardown
---@field bountyTier integer|nil
---@field convoy NpcConvoyRun|nil
---@field importRun NpcImportRun|nil
---@field combatTarget Entity|nil
---@field charge NpcRecord|nil the ship it guards
---@field isGuard boolean|nil
---@field lurkSpot { x: number, y: number, z: number }|nil
---@field _interdictedUntil? number
---@field silencedUntil? number sim time a Silence Engine stops halving its sensors
---@field namedUntil? number sim time until which the player's map names it however far off (Deception)
---@field tethered? boolean tied to the player by a Conjoined Fate
---@field wake? boolean a Warpscent Tracker is on its wake
---@field dreaded? boolean it has faced a Dread Standard already
---@field playerUnit? PlayerUnit
---@field holdPosition boolean|nil a player's wingman told to hold
---@field killedByPlayer boolean|nil
---@field blamedAt number|nil
---@field stormKey string|nil the dock a pirate lord's raid storms
---@field grudge boolean|nil
---@field _lastDistress number|nil
---@field guards NpcRecord[]|nil the ships guarding it
---@field slot NpcPoint|nil a guard's place beside its charge, in the charge's frame
---@field siegeSystemId integer|nil the system a player faction's siege is for
---@field campaignSystemId integer|nil the system a sovereign campaign defender belongs to
---@field campaignRole string|nil "flagship"|"escort"|"defender" role within a sovereign campaign theater
---@field killer NpcRecord|nil the NPC that shot it down
---@field unit PlayerUnit|nil the player's own ship this flies as
---@field carried boolean|nil a fighter from the bays of the player's own Roc
---@field armyShip ArmyShip|nil live PlayerArmy warship record
---@field armyFleet ArmyFleet|nil live PlayerArmy fleet record
---@field tacticalOrder string|nil temporary Fleet Order Wheel override ("escort"|"patrol"|"guard")
---@field assignment NpcAssignment|nil a player combat unit's patrol or escort
---@field lunarMoon Entity|nil the moon a lunar extraction ship works
---@field scannedAt number|nil when it last scanned the player
---@field markContract Contract|nil the contract it is the mark of
---@field hailed boolean|nil the player hailed it
---@field _bountyTauntedEngage boolean|nil already emitted engage taunt for this bounty target
---@field bounty number|nil bounty amount on this NPC
---@field quietUntil number|nil simTime until which the NPC lies low after a scan/pulse
---@field rock MiningRock|nil asteroid rock currently claimed by this miner

--- The star system's NPC ships: it builds them, gives them jobs (Think),
--- runs their action stacks, flies them, and removes the dead and the ones
--- that left. One per game (`game.npcs`), like the weapon combat system;
--- `clear()` when the scene goes.
---
--- NPC ships are kinematic: NpcSystem moves them itself (accelerate toward
--- the pilot's goal, slow down on arrival, turn toward the way it flies), so
--- they fly the same on every machine and frame rate. A long leg is warped
--- (Managers/NpcWarp), as the player's travel drive does it. Their weapons are a
--- WeaponBattery like any armed ship's: it aims and fires at the hostile
--- teams in range by itself.
---
--- It is also the pilots' view of the world (`ctx` in the actions): the
--- system's places, the ships around, an RNG.
---@class (exact) NpcPlayerContact
---@field entity Entity
---@field faction string
---@field detection? number
---@field dead? boolean
---@field removed? boolean
---@field body? RigidBody|nil
---@field pilot? PilotComponent|nil
---@field lifecycle? StateMachine|nil
---@field silencedUntil? number|nil
---@field battery? WeaponBattery|nil
---@field manifest? ItemStack[]|nil
---@field cargo? NpcCargo|nil
---@field plunder? ItemStack[]|nil

---@alias NpcContact NpcRecord|NpcPlayerContact

---@class (exact) NpcMapEntry
---@field entity Entity
---@field label string
---@field color number[]
---@field faction string
---@field role string
---@field record NpcRecord
---@field sizeClass string

---@class (exact) NpcHostilityLevel
---@field name? string
---@field description? string
---@field color? number[]
---@field npcs? table<string, integer>

---@param self NpcSystem
---@param game Meridian
local function initNpcSystem(self, game)
    self.game = game
    self.records = {}
    self.shaping = {}
    self.flight = NpcFlight.Create()
    self.mostDetection = 1
    self.places = { stations = {}, gates = {}, pointsOfInterest = {} }
    self.rng = RNG.Create(1)
    self.player = nil
    self.playerHidden = false   -- docked: not a contact at all
    self.playerDetection = 1    -- cloaked: seen only this fraction as far
    self.playerMasked = false
    self.spawnCount = 0
    self.mining = MiningField()
    self.byEntity = {} -- entity -> record
end

---@class (exact) NpcSystem
---@field game Meridian
---@field records NpcRecord[]
---@field places SystemPlaces
---@field rng RNG
---@field player NpcPlayerContact|nil
---@field playerHidden boolean
---@field playerMasked boolean a Falseface Beacon runs: no pilot picks the player out
---@field playerDetection number
---@field spawnCount integer
---@field mining MiningField
---@field byEntity table<Entity, NpcRecord>
---@field populating boolean|nil filling a new system (the loading screen is up)
---@field shaping NpcRecord[] ships whose collision shape is still being worked out (ShipGenerator)
---@field flight NpcFlight moves the ships and paths them round planets and stations
---@field contactIndex ContactIndex|nil where the contacts are (indexContacts)
---@field contactList NpcContact[]|nil the contacts indexed this step
---@field mostDetection number the widest any contact is seen (its detection), this step
---@field level NpcHostilityLevel|nil
---@field systemId integer|nil
---@field replenish number|nil
---@field Lifecycle { Active: NpcLifecycleState, Docked: NpcLifecycleState, Fleeing: NpcLifecycleState, Leaving: NpcLifecycleState, Wreck: NpcLifecycleState, Removing: NpcLifecycleState, Removed: NpcLifecycleState }
---@overload fun(game: Meridian): NpcSystem
local NpcSystem = Class("NpcSystem", initNpcSystem)

NpcSystem.Lifecycle = NpcLifecycleState

local createLifecycle = NpcLifecycle.create
local ensureLifecycle = NpcLifecycle.ensure

-------------------------------------------------------------------------------
-- The world the pilots see

--- The system's places, where jobs send the pilots.
---@param places SystemPlaces
function NpcSystem:setPlaces(places)
    self.places = places
end

--- How visible the player's ship is to the pilots: hidden (docked) or seen
--- only `detection` times as far (cloaked).
---@param hidden boolean
---@param detection number
---@param masked boolean seen, but taken for someone else
function NpcSystem:setPlayerVisibility(hidden, detection, masked)
    self.playerMasked = masked
    self.playerHidden = hidden
    self.playerDetection = detection
end

--- The player's ship: a contact like the NPCs (faction "player").
---@param entity Entity|nil
function NpcSystem:setPlayer(entity)
    self.player = entity and { entity = entity, faction = Factions.Player } or nil
end

--- A ship (an entity), as opposed to a place {x, y, z}: Entity.is, never a
--- test of type() or of the methods it has (see Core/Structures/Class.lua).
local isEntity = require("Core.ECS.Entity").is

--- Where a target is: a position {x, y, z} as it is, a ship's body
--- position; nil for a ship that is gone.
---@param target Entity|NpcPoint
---@return NpcPoint|nil
function NpcSystem:positionOf(target)
    if not isEntity(target) then
        ---@cast target -Entity
        return target
    end
    ---@cast target -NpcPoint
    if not target:isValid() then return nil end
    local bodyComponent = target:get(PhysicsComponents.RigidBody)
    local body = bodyComponent and bodyComponent:getRigidBody()
    return body and body:getPos() or nil
end

--- Whether a ship entity or NPC record is still alive (not destroyed, wreck,
--- removing, or removed).
---@param target NpcRecord|NpcPlayerContact|Entity|NpcPoint|nil
---@return boolean
function NpcSystem:isAlive(target)
    if not target then return false end
    if isEntity(target) then
        ---@cast target -NpcRecord, -NpcPlayerContact, -NpcPoint
        if not target:isValid() then return false end
        local health = target:get(CoreComponents.Health)
        return not (health and health:isDestroyed())
    end
    return NpcLifecycle:isAlive(target)
end

--- Whether an NPC record is currently docked at a station.
---@param record NpcRecord|nil
---@return boolean
function NpcSystem:isDocked(record)
    return NpcLifecycle:isDocked(record)
end

--- Whether an NPC record is live and undocked in space.
---@param record NpcRecord|nil
---@return boolean
function NpcSystem:isActive(record)
    return NpcLifecycle:isActive(record)
end

--- Whether an NPC record is live, undocked in space, and backed by a valid entity.
---@param record NpcRecord|nil
---@return boolean
function NpcSystem:isTargetable(record)
    return NpcLifecycle:isTargetable(record)
end

--- Whether an NPC record is currently in the `wreck` state.
---@param record NpcRecord|nil
---@return boolean
function NpcSystem:isWreck(record)
    return NpcLifecycle:isWreck(record)
end

--- Whether an NPC record was destroyed (currently a wreck, or destroyed before removal).
---@param record NpcRecord|nil
---@return boolean
function NpcSystem:isDead(record)
    return NpcLifecycle:isDead(record)
end

--- Whether an NPC record is currently being removed by `NpcSystem:remove`.
---@param record NpcRecord|nil
---@return boolean
function NpcSystem:isRemoving(record)
    return NpcLifecycle:isRemoving(record)
end

--- Whether an NPC record has been removed from `NpcSystem`.
---@param record NpcRecord|nil
---@return boolean
function NpcSystem:isRemoved(record)
    return NpcLifecycle:isRemoved(record)
end

--- The system's gates that are lit (Gatefire).
---@return JumpGatePlacement[]
function NpcSystem:openGates()
    ---@type JumpGatePlacement[]
    local out = {}
    for _, gate in ipairs(self.places.gates) do
        if not gate.destination or Gatefire.state(self.systemId or 1, gate.destination.id) ~= "dark" then
            out[#out + 1] = gate
        end
    end
    return out
end

--- Whether a gate is out, or too low on gatefire for this ship.
---@param record NpcRecord
---@param gate JumpGatePlacement
---@return boolean
function NpcSystem:gateRefuses(record, gate)
    return gate.destination ~= nil
        and Gatefire.toll(self.systemId or 1, gate.destination.id, hullClassOf(record)) == nil
end

--- Transition a live NPC record into the `leaving` state (departing through a jump gate).
---@param record NpcRecord
---@param gate JumpGatePlacement|nil
function NpcSystem:markLeaving(record, gate)
    if not record or not self:isAlive(record) then return end
    if gate then record.leftVia = gate end
    ensureLifecycle(record):to(NpcLifecycleState.Leaving, "leaving system")
end

---@param npc NpcRecord
---@param pos NpcPoint|Position {x, y, z}
---@return number
function NpcSystem:distance(npc, pos)
    local p = npc.body:getPos()
    local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- Every ship a pilot can see: the NPCs and the player.
---@return NpcContact[]
function NpcSystem:contacts()
    ---@type NpcContact[]
    local list = {}
    for _, record in ipairs(self.records) do
        if self:isActive(record) then list[#list + 1] = record end
    end
    if self.player and not self.playerHidden and not self.playerMasked and self:isAlive(self.player.entity) then
        self.player.detection = self.playerDetection
        list[#list + 1] = self.player
    end
    return list
end

-- The cubes of the contact index (ContactIndex) are about a sensor's reach
local CONTACT_CELL = 5e5

--- Index where every contact is (ContactIndex), for `contactsWithin`: once
--- a step, so a search looks only at the ships near it.
---@return ContactIndex index, NpcContact[] list
function NpcSystem:indexContacts()
    local list = self:contacts()
    local index = self.contactIndex or ContactIndex.Create()
    self.contactIndex = index
    index:clear(CONTACT_CELL)
    local most = 1
    for i, contact in ipairs(list) do
        local pos = self:positionOf(contact.entity)
        if pos then index:add(i, pos.x, pos.y, pos.z) end
        local det = contact.detection or 1
        if det > most then most = det end
    end
    self.contactList, self.mostDetection = list, most
    return index, list
end

--- The contacts (as `contacts` lists them at the start of the step) within
--- `radius` of `pos`, nearest first, and how far each is.
---@param pos NpcPoint
---@param radius number
---@return NpcContact[] contacts, number[] distances
function NpcSystem:contactsWithin(pos, radius)
    local index, list = self.contactIndex, self.contactList
    if not index or not list then index, list = self:indexContacts() end
    ---@type NpcContact[]
    local found = {}
    ---@type number[]
    local distances = {}
    for k = 0, index:query(pos.x, pos.y, pos.z, radius) - 1 do
        local contact = list[index:getFound(k)]
        if contact and self:isAlive(contact) and contact.entity:isValid() then
            found[#found + 1] = contact
            distances[#found] = index:getFoundDistance(k)
        end
    end
    return found, distances
end

--- Estimate cargo value aboard a contact (for cargo-aware pirate targeting).
---@param contact NpcContact
---@return number
local function contactCargoValue(contact)
    local Manifests = package.loaded["Modules.Economy.Managers.Manifests"]
        or require("Modules.Economy.Managers.Manifests")
    if contact.manifest or contact.cargo or contact.plunder then
        return Manifests.worth(Manifests.carried(contact))
    end
    -- Player ship hold value
    if contact.faction == Factions.Player then
        local PlayerCargo = Loaded.get("Modules.Economy.Managers.PlayerCargo")
        if PlayerCargo and PlayerCargo.list then
            local total = 0
            for _, row in ipairs(PlayerCargo:list()) do
                local def = row.item
                local price = def and def.startEquilibriumPrice or 0
                total = total + price * (row.units or 0)
            end
            return total
        end
    end
    return 0
end

--- Whether a hauler has remnant or gatefire aboard.
---@param contact NpcRecord|{ faction: string, entity: Entity, detection?: number, dead?: boolean, manifest?: ItemStack[], cargo?: NpcCargo, plunder?: ItemStack[] }
---@return boolean
local function carriesFuel(contact)
    local Freight = require("Modules.Economy.Managers.Freight")
    for _, stack in ipairs(contact.manifest or {}) do
        if Freight.neighboursOnly(stack.id) then return true end
    end
    return false
end

--- The nearest ship within `range` whose faction, or its kind, is in `factions` (in that
--- order of preference: a ship of an earlier faction wins over a nearer one
--- of a later), or nil. When `opts.preferCargo` is true, loaded haulers and
--- high-value cargo ships score as much closer/more attractive prey.
---@param npc NpcContact
---@param range number
---@param factions string[]
---@param opts { preferCargo?: boolean }|nil
---@return Entity|nil
function NpcSystem:findShip(npc, range, factions, opts)
    ---@type table<string, integer>
    local rank = {}
    for i, faction in ipairs(factions) do rank[faction] = i end
    ---@type Entity|nil, number, number
    local best, bestRank, bestScore = nil, math.huge, math.huge
    local preferCargo = opts and opts.preferCargo == true
    -- Sensors (Legacy Elements/Components/Sensor): a better rating sees
    -- further; a cloaked contact is seen only a fraction as far
    local sensor = (npc.pilot and npc.pilot.stats.sensor or 1) * Deception.silencedScale(npc)
    local origin = (npc.body and npc.body:getPos()) or self:positionOf(npc.entity)
    if not origin then return nil end
    if not self.contactList then self:indexContacts() end
    local near, distances = self:contactsWithin(origin, range * sensor * self.mostDetection)
    for k, contact in ipairs(near) do
        local r = rank[contact.faction] or rank[Factions.kind(contact.faction)]
        if r and contact.entity ~= npc.entity then
            local d = distances[k]
            local reach = range * sensor * (contact.detection or 1)
            if d <= reach then
                local score = d
                if preferCargo then
                    local worth = contactCargoValue(contact)
                    -- (the gates' fuel, and what it is made of, before anything)
                    if worth > 0 and carriesFuel(contact) then d = d * 0.5 end
                    if worth > 0 then
                        -- Loaded ships pull pirate attention strongly (up to 3.5x effective priority)
                        score = d / (1.0 + math.min(2.5, worth / 2500.0))
                    else
                        -- Empty ships are less interesting than loaded haulers
                        score = d * 1.35
                    end
                end
                if r < bestRank or (r == bestRank and score < bestScore) then
                    best, bestRank, bestScore = contact.entity, r, score
                end
            end
        end
    end
    return best
end

--- The nearest hostile ship within `range` (preferring the factions in
--- `prefer`, in order), or nil.
---@param npc NpcContact
---@param range number
---@param prefer string[]|nil
---@param opts { preferCargo?: boolean }|nil
---@return Entity|nil
function NpcSystem:findHostile(npc, range, prefer, opts)
    ---@type string[]
    local factions = {}
    for _, faction in ipairs(prefer or {}) do
        if Factions.isHostile(npc.faction, faction) then factions[#factions + 1] = faction end
    end
    for _, faction in ipairs(Factions.hostileTeams(npc.faction)) do
        local listed = false
        for _, f in ipairs(factions) do listed = listed or f == faction end
        if not listed then factions[#factions + 1] = faction end
    end
    return self:findShip(npc, range, factions, opts)
end

--- Broadcast a distress call when a lawful ship is threatened by a hostile,
--- alerting up to 2 nearby non-fighting Security (or unattached Mercenary)
--- ships to intercept the attacker.
---@param victim NpcRecord NPC record under threat
---@param attacker Entity hostile ship entity
function NpcSystem:broadcastDistress(victim, attacker)
    if not victim or not attacker or not self:isAlive(attacker) then return end
    local now = (self.game and self.game.simTime) or 0
    if victim._lastDistress and (now - victim._lastDistress) < 12.0 then return end
    victim._lastDistress = now

    local pos = self:positionOf(attacker) or (victim.body and victim.body:getPos())
    if not pos or Deception.hushed(self.game, pos) then return end
    local isPirateVictim = Factions.isPirate(victim.faction)
    ---@type { rec: NpcRecord, dist: number }[]
    local responders = {}
    for _, record in ipairs(self.records) do
        if record ~= victim and self:isActive(record) and not self:isFighting(record)
            and ((isPirateVictim and record.role == "pirate" and record.faction == victim.faction)
                or (not isPirateVictim and (record.role == "security" or (record.role == "mercenary" and not record.charge))))
        then
            local d = self:distance(record, pos)
            if d <= 35.0 then
                responders[#responders + 1] = { rec = record, dist = d }
            end
        end
    end
    table.sort(responders, function(a, b) return a.dist < b.dist end)
    ---@type NpcRecord[]
    local dispatched = {}
    for i = 1, math.min(2, #responders) do
        local r = responders[i].rec
        r.pilot:pushAction(Actions.Attack(attacker))
        dispatched[#dispatched + 1] = r
        Log.Debug("NPC: %s responding to distress call from %s", tostring(r.label), tostring(victim.label))
    end

    -- Player-facing distress alert and responder dispatch when within sensor range
    local game = self.game
    if game and not game.docked and not game.playerDead and game.shipPosition and game.sensorRange then
        local playerPos = game:shipPosition()
        local victimPos = victim.body and victim.body:getPos() or pos
        if playerPos and victimPos then
            local dx = playerPos.x - victimPos.x
            local dy = playerPos.y - victimPos.y
            local dz = playerPos.z - victimPos.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist <= game:sensorRange() then
                local alerted = Comms.emitDistress(game, victim, attacker)
                if alerted and dispatched[1] then
                    Comms.emitResponderDispatch(game, dispatched[1], victim)
                end
            end
        end
    end
end

---@param npc NpcRecord
---@param field string
---@return boolean
local function stackHas(npc, field)
    for _, action in ipairs(npc.pilot.actions) do
        if action[field] then return true end
    end
    return false
end

---@param npc NpcRecord
---@return boolean
function NpcSystem:isFighting(npc) return stackHas(npc, "isAttack") end

--- Whether a pilot is out to shoot this very ship.
---@param npc NpcRecord
---@param entity Entity
---@return boolean
function NpcSystem:isAttacking(npc, entity)
    for _, action in ipairs(npc.pilot.actions) do
        if action.isAttack and action.target == entity then return true end
    end
    return false
end

---@param npc NpcRecord
---@return boolean
function NpcSystem:isFleeing(npc) return stackHas(npc, "isFlee") end

--- Whether a guard's charge is still there to guard (alive, in the system).
---@param charge NpcContact|nil a record
---@return boolean
function NpcSystem:isGuarding(charge)
    if not charge or not self:isAlive(charge) then return false end
    if charge == self.player then
        return not self.playerHidden and self:isAlive(charge.entity)
    end
    if charge.lifecycle and charge.lifecycle:is(NpcLifecycleState.Leaving) then return false end
    return charge.pilot ~= nil and not charge.pilot.leaving
end

--- Whether a ship may dock at a station (Legacy Dockable: not banned): the
--- station is there and its owner isn't hostile to the ship's faction.
---@param npc { faction: string } a ship's record, or only its faction
---@param dock StationDock
---@return boolean
function NpcSystem:canDock(npc, dock)
    return dock ~= nil and dock.entity:isValid() and not Factions.isHostile(dock.faction, npc.faction)
end

--- Where ships dock and undock: above the station by its radius (Legacy
--- DockAt put the dock 1.25 radii along the station's up).
---@param dock StationDock
---@return { x: number, y: number, z: number }
function NpcSystem:dockingPoint(dock)
    local p = dock.position
    return { x = p.x, y = p.y + dock.radius * 1.25 + 0.05, z = p.z }
end

--- The nearest station a ship may dock at, or nil.
---@param npc NpcRecord
---@return StationDock|nil
function NpcSystem:nearestDock(npc)
    local best, bestDist = nil, math.huge
    for _, dock in ipairs(self.places.docks or {}) do
        if self:canDock(npc, dock) then
            local d = self:distance(npc, dock.position)
            if d < bestDist then best, bestDist = dock, d end
        end
    end
    return best
end

--- The ores of the system's belts some station the miner sells to still
--- wants: one whose lines use it and that holds less than
--- `Config.game.mining.surplusAt` targets of it, or a player's outpost
--- bidding for it. Empty when every station is full: the miners haul
--- instead (Think).
---@param npc { faction: string } a ship's record, or only its faction
---@return table<integer, boolean>
function NpcSystem:oreWanted(npc)
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local isPirate = Factions.isPirate(npc.faction)
    local surplusAt = Config.game.mining.surplusAt
    local ores = self.mining:ores()
    ---@type table<integer, boolean>
    local wanted = {}
    for _, dock in ipairs(self.places.docks or {}) do
        local st = dock.entity
        if st and st:isValid() and self:canDock(npc, dock) then
            if dock.outpost then
                for id in pairs(ores) do
                    if MarketSystem:playerDemand(st, id, MarketSystem:minerFloor(id)) >= 1 then wanted[id] = true end
                end
            elseif (dock.hideout == true) == isPirate then
                local stock = st:get(EconomyComponents.Stock)
                local prodCmp = st:get(EconomyComponents.Production)
                for _, recipe in ipairs(prodCmp and prodCmp:getRecipes() or {}) do
                    for _, entry in ipairs(recipe.inputs) do
                        local id = entry.item.id
                        if ores[id] and not wanted[id] then
                            local held = stock and stock:count(id) or 0
                            if held < StationTradeSystem:targetStock(st, id) * surplusAt then wanted[id] = true end
                        end
                    end
                end
            end
        end
    end
    return wanted
end

--- A station whose lines need more Raw Remnant, for a system that supplies
--- its own (RemnantOps), or nil.
---@param npc { faction: string } a ship's record, or only its faction
---@return StationDock|nil
function NpcSystem:remnantHub(npc)
    local raw = require("Modules.Economy.Managers.RemnantOps").rawId()
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    for _, dock in ipairs(self.places.docks or {}) do
        local st = dock.entity
        if st and st:isValid() and not dock.outpost and st.remnantSupply == raw and self:canDock(npc, dock) then
            local stock = st:get(EconomyComponents.Stock)
            local held = stock and stock:count(raw) or 0
            if held < StationTradeSystem:targetStock(st, raw) * Config.game.mining.surplusAt then return dock end
        end
    end
    return nil
end

--- The rifts with a load worth the trip (Config.game.remnant) and no other
--- miner at them.
---@param npc NpcRecord|nil
---@return MiningRock[]
local function freeRifts(npc)
    ---@type MiningRock[]
    local free = {}
    for _, rock in ipairs(require("Modules.Exploration.Managers.Rifts").rocks()) do
        local by = rock.claimed
        if rock.yield >= Config.game.remnant.minLoad and not (by and by ~= npc and not by.removed and not by.dead) then
            free[#free + 1] = rock
        end
    end
    return free
end

--- The nearest free rift for a miner to rake, and the station that refines
--- what comes out; nil when either is missing.
---@param npc NpcRecord
---@return MiningRock|nil, StationDock|nil
function NpcSystem:riftWork(npc)
    local hub = self:remnantHub(npc)
    if not hub then return nil, nil end
    ---@type MiningRock|nil, number
    local best, bestDist = nil, math.huge
    for _, rock in ipairs(freeRifts(npc)) do
        local d = self:distance(npc, rock.position)
        if d < bestDist then best, bestDist = rock, d end
    end
    return best, best and hub or nil
end

--- Whether a lawful miner jumping in now would find an ore a station of
--- the system wants (`oreWanted`), or a rift to rake for one.
---@return boolean
function NpcSystem:oreWantedHere()
    local stats = Config.game.npc.roles.miner
    local probe = { faction = Factions.here(Factions.kind(stats and stats.faction or "trader")) }
    return next(self:oreWanted(probe)) ~= nil or (#freeRifts(nil) > 0 and self:remnantHub(probe) ~= nil)
end

--- Compute local ore demand weights (`itemId -> weight` in `1.0..2.8`) across
--- dockable stations so NPC miners prioritize ores local refineries are short on.
--- Pirate miners query hideout demand; lawful miners query lawful stations.
---@param npc NpcRecord|nil
---@return table<integer, number>
function NpcSystem:oreDemand(npc)
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local Items = require("Shared.Registries.Items")
    local isPirate = npc ~= nil and Factions.isPirate(npc.faction)
    ---@type table<integer, number>
    local demand = {}
    for _, dock in ipairs(self.places.docks or {}) do
        local st = dock.entity
        local matches = isPirate and dock.hideout or (not isPirate and not dock.hideout)
        if st and st:isValid() and matches and not dock.outpost then
            local prodCmp = st:get(EconomyComponents.Production)
            for _, recipe in ipairs(prodCmp and prodCmp:getRecipes() or {}) do
                for _, entry in ipairs(recipe.inputs) do
                    local id = entry.item.id
                    local def = Items:getDefinition(id)
                    local eq = (def and def.startEquilibriumPrice) or 10
                    local ratio = StationTradeSystem:basePrice(st, id) / math.max(1, eq)
                    local w = math.max(1.0, math.min(2.8, 0.9 + ratio * 0.7))
                    if not demand[id] or w > demand[id] then demand[id] = w end
                end
            end
        end
    end
    return demand
end

--- The best station a miner may sell a hold of `itemId` at: balances travel
--- distance against price paid / refinery demand (player outposts still qualify
--- whenever the owner bids for at least `units` at or above the miner floor).
---@param npc NpcRecord
---@param itemId integer|nil
---@param units integer
---@return StationDock|nil
function NpcSystem:sellDock(npc, itemId, units)
    local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local Items = require("Shared.Registries.Items")
    local eq = (itemId and Items:getDefinition(itemId) and Items:getDefinition(itemId).startEquilibriumPrice) or 10
    local best, bestScore = nil, math.huge
    for _, dock in ipairs(self.places.docks or {}) do
        local ok = self:canDock(npc, dock)
        local priceWeight = 1.0
        if ok and dock.outpost then
            ok = itemId ~= nil and MarketSystem:playerDemand(dock.entity, itemId,
                MarketSystem:minerFloor(itemId)) >= math.max(1, units)
            priceWeight = 1.35
        elseif ok and itemId then
            local val = StationTradeSystem:basePrice(dock.entity, itemId)
            priceWeight = math.max(0.7, math.min(2.2, val / math.max(1, eq)))
        end
        if ok then
            local d = self:distance(npc, dock.position)
            local score = (d + 2.0) / priceWeight
            if score < bestScore then best, bestScore = dock, score end
        end
    end
    return best
end

--- Put an NPC's label on the maps and the overview, or take it off.
---@param self NpcSystem
---@param record NpcRecord the NPC's record
---@param shown boolean
local function showLabel(self, record, shown)
    local labels = self.game.labeledEntities
    if not labels then return end -- no scene
    for i = #labels, 1, -1 do
        if labels[i] == record.labelEntry then table.remove(labels, i) end
    end
    if shown then table.insert(labels, record.labelEntry) end
end

--- A ship docks (Legacy Dockable:addDocked): inside the station, hidden,
--- out of reach of weapons, its own weapons quiet.
---@param npc NpcRecord
---@param dock StationDock
function NpcSystem:dock(npc, dock)
    npc.pilot.docked = dock
    ensureLifecycle(npc):to(NpcLifecycleState.Docked, "docked")
    NpcWarp.stop(npc)
    -- Its fuel and spares for the time it has flown come out of the station's stock
    if dock.entity and dock.entity:isValid() and not dock.outpost then
        Demand:resupply(dock.entity, (npc.pilot.flown or 0) / 3600, self.rng)
    end
    npc.pilot.flown = 0
    -- A worker (or hired station crew) that docks is one of the station's hands until it leaves
    if (npc.role == "worker" or npc.role == "hiredWorker") and dock.entity and dock.entity:isValid() then
        local workforce = dock.entity:get(EconomyComponents.Workforce)
        if workforce then workforce:arrive(npc) end
    end
    npc.pilot:clearGoal()
    npc.pilot.velocity.x, npc.pilot.velocity.y, npc.pilot.velocity.z = 0, 0, 0
    local render = npc.entity:get(RenderComp)
    if render then render:setVisible(false) end
    local targetable = npc.entity:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(false) end
    npc.body:setCollidable(false)
    if npc.battery then npc.battery:setAIActive(false) end
    npc.body:setPos(Position(dock.position.x, dock.position.y, dock.position.z))
    showLabel(self, npc, false)
end

---@param npc NpcRecord
local function leaveWorkforce(npc)
    local dock = npc.pilot and npc.pilot.docked
    if dock and (npc.role == "worker" or npc.role == "hiredWorker") and dock.entity and dock.entity:isValid() then
        local workforce = dock.entity:get(EconomyComponents.Workforce)
        if workforce then workforce:leave(npc) end
    end
end

--- Shared ship teardown executed on both destruction and removal: leaves any
--- station workforce, clears dock state, stops warp, and disables weapon AI.
---@param record NpcRecord
local function teardownShip(record)
    leaveWorkforce(record)
    if record.pilot then
        record.pilot.docked = nil
        NpcWarp.stop(record)
    end
    if record.battery then record.battery:setAIActive(false) end
end

--- A docked ship comes out at the docking point (Legacy Undock).
---@param npc NpcRecord
function NpcSystem:undock(npc)
    local dock = npc.pilot.docked
    if not dock then return end
    leaveWorkforce(npc)
    npc.pilot.docked = nil
    ensureLifecycle(npc):to(NpcLifecycleState.Active, "undocked")
    local p = self:dockingPoint(dock)
    npc.body:setPos(Position(p.x, p.y, p.z))
    local render = npc.entity:get(RenderComp)
    if render then render:setVisible(true) end
    local targetable = npc.entity:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(true) end
    npc.body:setCollidable(true)
    if npc.battery then npc.battery:setAIActive(true) end
    showLabel(self, npc, true)
end

--- Whether a pilot can still see a ship it is after: the player's ship
--- vanishes when it docks, and when cloaked is seen only close by (half
--- again its cloaked detection range, so a chase isn't dropped at once).
---@param npc NpcRecord
---@param entity Entity
---@return boolean
function NpcSystem:canSee(npc, entity)
    local record = self.byEntity[entity]
    if record then return not self:isDocked(record) end -- inside a station
    if not self.player or entity ~= self.player.entity then return true end
    if self.playerHidden then return false end
    local silenced = Deception.silencedScale(npc)
    if self.playerDetection >= 1 and silenced >= 1 then return true end
    local pos = self:positionOf(entity)
    if not pos then return false end
    local stats = npc.pilot.stats
    local reach = (stats.detectRange or 6) * (stats.sensor or 1) * silenced * self.playerDetection * 1.5
    return self:distance(npc, pos) <= reach
end

--- The NPC record of a ship, or nil (not an NPC, or gone).
---@param entity Entity
---@return NpcRecord|nil
function NpcSystem:recordOf(entity)
    return self.byEntity[entity]
end

--- After the standings changed: who each armed NPC's weapons engage.
function NpcSystem:refreshHostility()
    for _, record in ipairs(self.records) do
        if record.battery then
            ---@type table<string, boolean>
            local set = {}
            for _, team in ipairs(Factions.hostileTeams(record.faction)) do set[team] = true end
            -- A ship with a grudge (the player robbed its charge) fires
            -- on the player whatever the standing
            if record.grudge then set[Factions.Player] = true end
            record.battery.hostileTeams = set
        end
    end
end

-- Where guards keep station, in the charge's frame (forward is -Z): beside
-- it and a little behind, alternating sides
---@param index integer
---@return { x: number, y: number, z: number }
local function guardSlot(index)
    local side = (index % 2 == 1) and -1 or 1
    local row = math.ceil(index / 2)
    return { x = side * 0.6 * row, y = 0.12, z = 0.45 * row }
end

--- A guard starts guarding a ship.
---@param guard NpcRecord record
---@param charge NpcRecord record
function NpcSystem:assignGuard(guard, charge)
    charge.guards = charge.guards or {}
    table.insert(charge.guards, guard)
    guard.isGuard = true
    guard.charge = charge
    guard.slot = guardSlot(#charge.guards)
end

--- The nearest hauler of the guard's faction that has room for another
--- guard (its role's escort count), or nil.
---@param guard NpcRecord record
---@return NpcRecord|nil
function NpcSystem:findUnguarded(guard)
    local best, bestDist = nil, math.huge
    for _, record in ipairs(self.records) do
        local escorts = record.pilot.stats.escorts
        if record ~= guard and record.faction == guard.faction and escorts
            and self:isGuarding(record) then
            local live = 0
            for _, g in ipairs(record.guards or {}) do
                if self:isAlive(g) then live = live + 1 end
            end
            if live < escorts.max then
                local d = self:distance(guard, record.body:getPos())
                if d < bestDist then best, bestDist = record, d end
            end
        end
    end
    return best
end

-------------------------------------------------------------------------------
-- Ships

--- Build an NPC ship of a role (Config.game.npc.roles) and its pilot. A
--- ship that fails to build is logged and skipped: the game goes on without
--- it.
--- Push a candidate spawn position safely outside all celestial bodies
--- (planets, moons, star) and station structures so ships never spawn stuck
--- inside geometry.
---@param position NpcPoint|Position {x, y, z}
---@return NpcPoint {x, y, z}
function NpcSystem:clearSpawnPosition(position)
    ---@type number, number, number
    local px, py, pz = position.x, position.y, position.z
    local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")
    for _, b in ipairs(TravelDriveSystem.bodies or {}) do
        local bPos, bRadius = TravelDriveSystem.bodyPlace(b.entity)
        if bPos and bRadius > 0 then
            ---@type number, number, number
            local dx, dy, dz = px - bPos.x, py - bPos.y, pz - bPos.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            local minClear = bRadius * 1.40 + 2.0
            if dist < minClear then
                local nx, ny, nz = 1.0, 0.0, 0.0
                if dist > 1e-6 then
                    nx, ny, nz = dx / dist, dy / dist, dz / dist
                else
                    local dir = self.rng:getDir3()
                    local rx, ry, rz = dir.x, dir.y * 0.25, dir.z
                    local len = math.sqrt(rx * rx + ry * ry + rz * rz)
                    if len > 1e-6 then nx, ny, nz = rx / len, ry / len, rz / len end
                end
                local safe = bRadius * 1.55 + 2.5
                px, py, pz = bPos.x + nx * safe, bPos.y + ny * safe, bPos.z + nz * safe
            end
        end
    end
    for _, dock in ipairs((self.places and self.places.docks) or {}) do
        local dp = dock.position
        local dr = dock.radius or 0.5
        if dp then
            ---@type number, number, number
            local dx, dy, dz = px - dp.x, py - dp.y, pz - dp.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            local minClear = dr * 1.8 + 0.6
            if dist < minClear then
                local nx, ny, nz = 0.0, 1.0, 0.0
                if dist > 1e-6 then
                    nx, ny, nz = dx / dist, dy / dist, dz / dist
                end
                local safe = dr * 2.2 + 1.0
                px, py, pz = dp.x + nx * safe, dp.y + ny * safe, dp.z + nz * safe
            end
        end
    end
    return { x = px, y = py, z = pz }
end

--- The ArmedShipBuilder recipe of a `role`'s gunship.
---@param seed GameSeed
---@param role string
---@param stats NpcRoleStats the role's (Config.game.npc.roles)
---@return ArmedShipRecipe
local function gunshipRecipe(seed, role, stats)
    ---@type GunshipStats
    local recipeStats = {
        maxHealth = stats.maxHealth,
        maxShield = stats.maxShield,
        shieldRegen = stats.shieldRegen,
        armor = stats.armor or 0,
        sizeClass = stats.sizeClass,
        archetype = stats.archetype,
        role = role,
        offenseTier = stats.offenseTier,
    }
    local hull = stats.hull and Hulls:get(stats.hull) or nil
    return GunshipRecipe.build(seed, Factions.kind(stats.faction), recipeStats, hull)
end

---@param role string
---@param position NpcPoint|Position {x, y, z}
---@param seed GameSeed
---@param overrides NpcRoleStats|nil stats on top of the role's (a bounty target's:
---  tougher, bigger), and `label`
---@return NpcRecord|nil record
function NpcSystem:spawn(role, position, seed, overrides)
    -- Never in the star's radiation, then clear of bodies and docks
    position = self:clearSpawnPosition(StarHazard.keepOut(self.game, position))
    local stats = Config.game.npc.roles[role]
    if not stats then
        Log.Warn("NPC: no role %s in Config.game.npc.roles", tostring(role))
        return nil
    end
    if overrides then
        ---@param a NpcRoleStats
        ---@param b NpcRoleStats
        ---@return NpcRoleStats
        local function mergeStats(a, b)
            ---@generic T
            ---@param bv T|nil
            ---@param av T|nil
            ---@return T|nil
            local function pick(bv, av)
                if bv ~= nil then return bv end
                return av
            end
            return {
                faction = pick(b.faction, a.faction),
                sizeClass = pick(b.sizeClass, a.sizeClass),
                maxHealth = pick(b.maxHealth, a.maxHealth),
                maxShield = pick(b.maxShield, a.maxShield),
                shieldRegen = pick(b.shieldRegen, a.shieldRegen),
                armor = pick(b.armor, a.armor),
                archetype = pick(b.archetype, a.archetype),
                offenseTier = pick(b.offenseTier, a.offenseTier),
                hull = pick(b.hull, a.hull),
                sensor = pick(b.sensor, a.sensor),
                maxSpeed = pick(b.maxSpeed, a.maxSpeed),
                accel = pick(b.accel, a.accel),
                turnRate = pick(b.turnRate, a.turnRate),
                escorts = pick(b.escorts, a.escorts),
                stops = pick(b.stops, a.stops),
                armed = pick(b.armed, a.armed),
                gunship = pick(b.gunship, a.gunship),
                job = pick(b.job, a.job),
                cargo = pick(b.cargo, a.cargo),
                cargoCapacity = pick(b.cargoCapacity, a.cargoCapacity),
                label = pick(b.label, a.label),
                weapon = pick(b.weapon, a.weapon),
                flee = pick(b.flee, a.flee),
                fleeFrom = pick(b.fleeFrom, a.fleeFrom),
                engage = pick(b.engage, a.engage),
                bounty = pick(b.bounty, a.bounty),
                range = pick(b.range, a.range),
                detectRange = pick(b.detectRange, a.detectRange),
                leash = pick(b.leash, a.leash),
                fireRange = pick(b.fireRange, a.fireRange),
                orbitRange = pick(b.orbitRange, a.orbitRange),
                fleeRange = pick(b.fleeRange, a.fleeRange),
                speed = pick(b.speed, a.speed),
                drag = pick(b.drag, a.drag),
                patrol = pick(b.patrol, a.patrol),
                patrolRange = pick(b.patrolRange, a.patrolRange),
                mine = pick(b.mine, a.mine),
                trade = pick(b.trade, a.trade),
                work = pick(b.work, a.work),
                pirate = pick(b.pirate, a.pirate),
                security = pick(b.security, a.security),
                scale = pick(b.scale, a.scale),
                thrusterScale = pick(b.thrusterScale, a.thrusterScale),
                color = pick(b.color, a.color),
                fleeThreshold = pick(b.fleeThreshold, a.fleeThreshold),
                aggroRange = pick(b.aggroRange, a.aggroRange),
                pursueRange = pick(b.pursueRange, a.pursueRange),
                idleMin = pick(b.idleMin, a.idleMin),
                idleMax = pick(b.idleMax, a.idleMax),
                dockTime = pick(b.dockTime, a.dockTime),
            }
        end
        stats = mergeStats(stats, overrides)
    end
    -- The role names a kind; the ship is that kind's faction here (the
    -- realm or the clan of this system), unless the caller names a realm or clan
    local kind = Factions.kind(stats.faction)
    local named = overrides and overrides.faction
    local faction = (named and Factions.polity(named)) and named or Factions.here(kind)
    local game = self.game
    local sizeClass = HullSizeClass.resolve(stats.sizeClass)
    -- A ship arriving mid-flight works its collision shape out off the main
    -- thread (ShipGenerator); the loading screen can wait for it
    local deferShape = not self.populating

    local ok, result = pcall(function()
        -- How tough it is as spawned (a bounty target's or warlord's
        -- overrides included): what its wreck may hold depends on it
        local toughness = (stats.maxHealth or 0) + (stats.maxShield or 0)
        ---@type ConstructHandle
        local handle
        ---@type Entity
        local entity
        ---@type RigidBody
        local body
        ---@type WeaponBattery|nil
        local battery = nil
        if stats.gunship then
            local construction = ArmedShipBuilder:build(gunshipRecipe(seed, role, stats), {
                constructManager = game.constructManager,
                shipConfig = {
                    position = Position(position.x, position.y, position.z),
                    scale = stats.scale,
                    isKinematic = true,
                    deferShape = deferShape,
                },
            })
            construction.shipBody:setCollidable(true)
            handle = construction.shipHandle
            entity = construction.ship
            body = construction.shipBody
            entity:add(ConstructComponents.Targetable(faction, sizeClass))
            battery = game.weaponCombat:addBattery(WeaponBattery(construction, {
                name = (stats.label or role) .. " " .. self.spawnCount,
                aiActive = true,
                team = faction,
                hostileTeams = Factions.hostileTeams(faction),
            }))
        else
            handle = game.constructManager:createTarget({
                seed = seed,
                shipType = Enums.ShipType.Basic,
                hull = stats.hull,
                role = role,
                archetype = stats.archetype,
                faction = kind,
                position = Position(position.x, position.y, position.z),
                scale = stats.scale,
                isKinematic = true,
                deferShape = deferShape,
                collidable = true,
                maxHealth = stats.maxHealth,
                maxShield = stats.maxShield,
                shieldRegen = stats.shieldRegen,
                sizeClass = sizeClass,
                team = faction,
            })
            entity = handle.root
            body = handle.rigidBody
        end
        -- Unified post-spawn component attachment across all NPC archetypes
        -- (gunships, traders, miners, haulers).
        if not entity:get(ConstructComponents.ShipFlightControl) then
            entity:add(ConstructComponents.ShipFlightControl())
        end
        local pilot = NpcComponents.Pilot(faction, stats)
        entity:add(pilot)
        local r, g, b = Factions.color(faction)
        local label = stats.label and Factions.shipLabel(faction, stats.label, (tostring(seed):gsub("%a+$", ""))) or Factions.name(faction)
        ---@type WorldLabel
        local labelEntry = {
            entity = entity,
            label = label,
            color = { r, g, b },
            category = "npc",
        }
        ---@type NpcRecord
        local record = {
            faction = faction,
            role = role,
            toughness = toughness,
            handle = handle,
            entity = entity,
            body = body,
            battery = battery,
            pilot = pilot,
            cargo = { count = 0, capacity = stats.cargo or 10 },
            -- What a hauler carries (Config.game.manifests): what its wreck drops
            -- (a trader's is the freight it is given: Freight, bringImports)
            manifest = require("Modules.Economy.Managers.Manifests").roll(role, self.rng),
            label = label,
            labelEntry = labelEntry,
        }
        labelEntry.npcRecord = record
        record.lifecycle = createLifecycle(record)
        return record
    end)
    if not ok then
        Log.Warn("NPC: could not build a %s (seed %s): %s", role, tostring(seed), tostring(result))
        return nil
    end

    local record = result
    self.spawnCount = self.spawnCount + 1
    table.insert(game.labeledEntities, record.labelEntry)
    table.insert(self.records, record)
    self.byEntity[record.entity] = record
    if deferShape and not record.body:updateDeferredShape() then table.insert(self.shaping, record) end
    return record
end

--- A bounty target below its flee share of hull: off to the nearest gate,
--- guns still firing back (its escorts stay and fight).
---@param record NpcRecord
function NpcSystem:checkFlee(record)
    if CombatStatusHelper.isInterdicted(record) then return end
    local health = record.entity:isValid() and record.entity:get(CoreComponents.Health)
    if not health or health:getMaxHealth() <= 0 then return end
    if health:getCurrentHealth() / health:getMaxHealth() > record.fleeAt then return end
    local gates = self.places and self.places.gates or {}
    if #gates == 0 then return end
    local pos = record.body:getPos()
    local best, bestD = nil, math.huge
    for _, gate in ipairs(gates) do
        local q = gate.position
        local d = (pos.x - q.x) ^ 2 + (pos.y - q.y) ^ 2 + (pos.z - q.z) ^ 2
        if d < bestD then best, bestD = gate, d end
    end
    ensureLifecycle(record):to(NpcLifecycleState.Fleeing, "bounty fleeing")
    record.pilot:clearActions(record)
    record.pilot:pushAction(Actions.LeaveSystem(best))
    if self.game and self.game.onBountyFleeing then self.game:onBountyFleeing(record, best) end
end

--- Remove an NPC ship now (its battery goes with it on the next weapons step).
---@param record NpcRecord
---@param why string|nil for the log (testing: debug.traceNpcLoss)
function NpcSystem:remove(record, why)
    if not record or self:isRemoved(record) or self:isRemoving(record) then return end
    if Config.game.debug and Config.game.debug.traceNpcLoss then
        Log.Info("NPC removed: %s (%s) -- %s", tostring(record.label), tostring(record.role), why or "?")
    end
    -- What NpcSystem destroys itself is not a loss to trace
    local fsm = ensureLifecycle(record)
    fsm:to(NpcLifecycleState.Removing, why or "remove")
    self.byEntity[record.entity] = nil
    self.flight:forget(record.entity.id)
    AbilitySystem:clearShip(record.entity)
    for i, r in ipairs(self.records) do
        if r == record then table.remove(self.records, i) break end
    end
    for i = #self.game.labeledEntities, 1, -1 do
        if self.game.labeledEntities[i] == record.labelEntry then
            table.remove(self.game.labeledEntities, i)
        end
    end
    teardownShip(record)
    if self.game.player and self.game.player:getOrbitTarget() == record.entity then
        self.game.player:setOrbitTarget(nil)
    end
    if record.entity and record.entity:isValid() then
        local health = record.entity:get(CoreComponents.Health)
        if health and health:getMaxHealth() > 0 then
            record.lastHullFraction = health:getCurrentHealth() / health:getMaxHealth()
        end
    end
    self.game.constructManager:destroy(record.handle)
    fsm:to(NpcLifecycleState.Removed, why or "remove")
end

--- How many live NPCs of a role the system has (guards not counted: they
--- come with their charges).
---@param role string
---@return integer
function NpcSystem:count(role)
    local n = 0
    for _, record in ipairs(self.records) do
        if record.role == role and self:isAlive(record) and not record.isGuard then n = n + 1 end
    end
    return n
end

--- The live NPCs as map entries: { entity, label, color }.
---@return NpcMapEntry[]
function NpcSystem:mapEntries()
    ---@type NpcMapEntry[]
    local list = {}
    for _, record in ipairs(self.records) do
        if self:isActive(record) then
            list[#list + 1] = { entity = record.entity, label = record.label, color = record.labelEntry.color,
                faction = record.faction, role = record.role, record = record,
                sizeClass = record.pilot.stats.sizeClass or "medium" }
        end
    end
    return list
end

--- How loud a ship is to sensors, 0..1: its hull's size, and what it is
--- doing. Firing and mining are loud, running hard a little louder; a
--- pirate lying in wait among the rocks of a field is hard to hear.
--- (Meridian:mapNpcs turns it into how far off the signature shows,
--- how far off the ship is identified, and how closely it is placed.)
---@param record NpcRecord
---@return number loudness, boolean hiding
function NpcSystem:loudness(record)
    local stats = record.pilot.stats
    local loud = SIZE_CLASS_LOUDNESS[stats.sizeClass or "medium"] or 0.5
    local activity = record.pilot:getActivity() or ""
    local battery = record.battery
    if battery and battery:isFiring() then
        loud = loud + 0.35
    end
    if activity:find("^Mining") then loud = loud + 0.2 end
    local v = record.pilot.velocity
    if v and stats.maxSpeed and math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z) > stats.maxSpeed * 0.7 then
        loud = loud + 0.1
    end
    local hiding = false
    local l = record.lurkSpot
    if l and record.body and (activity == "Lurking" or activity == "Marauding") then
        local p = record.body:getPos()
        local dx, dy, dz = p.x - l.x, p.y - l.y, p.z - l.z
        if dx * dx + dy * dy + dz * dz < 9 then
            hiding = true
            loud = loud - 0.35
        end
    end
    return math.max(0.05, math.min(1, loud)), hiding
end

--- Remove every NPC (the scene is going).
function NpcSystem:clear()
    for i = #self.records, 1, -1 do
        self:remove(self.records[i], "the scene was cleared")
    end
    self.records = {}
    self.shaping = {}
    self.contactList = nil
    self.player = nil
end

-------------------------------------------------------------------------------
-- Populating a system

--- A spot near `pos`, spread by up to `spread`.
---@param pos NpcPoint
---@param spread number
---@return { x: number, y: number, z: number }
function NpcSystem:near(pos, spread)
    local dir = self.rng:getDir3()
    local r = spread * (0.4 + 0.6 * self.rng:getUniform())
    return { x = pos.x + dir.x * r, y = pos.y + dir.y * r * 0.3, z = pos.z + dir.z * r }
end

---@param game Meridian|nil
---@param spot { x: number, y: number, z: number }|nil
---@return { x: number, y: number, z: number }|nil
local function pushClearOfStar(game, spot)
    if not spot or not game or not game.starEntity or not game.starEntity:isValid() then
        return spot
    end
    local tr = game.starEntity:get(PhysicsComponents.Transform)
    if not tr then return spot end
    local sp = tr:getPos()
    local radius = tr:getScale() or 1
    local minDist = math.max(radius * Config.game.starHazard.outer * 1.25, 20.0)
    local dx = spot.x - sp.x
    local dy = spot.y - sp.y
    local dz = spot.z - sp.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist >= minDist then return spot end
    if dist < 1e-4 then dx, dy, dz, dist = 1, 0, 0, 1 end
    local target = minDist * 1.15
    local k = target / dist
    return { x = sp.x + dx * k, y = sp.y + dy * k, z = sp.z + dz * k }
end

--- Where a ship of a role starts: blockade runners arrive at Jump Gates,
--- pirates at gates and belts (where traffic passes); the rest at stations.
---@param role string
---@return NpcPoint|nil
function NpcSystem:startingSpot(role)
    local places = self.places
    local stats = Config.game.npc.roles[role]
    ---@type NpcPoint[]
    local pool = {}
    if stats.stops == "blockade" then
        for _, gate in ipairs(places.gates) do pool[#pool + 1] = gate.position end
        if #pool == 0 then
            for _, p in ipairs(places.stations) do pool[#pool + 1] = p end
        end
    elseif stats.faction == Factions.Pirate then
        for _, gate in ipairs(places.gates) do pool[#pool + 1] = gate.position end
        for _, p in ipairs(places.pointsOfInterest) do pool[#pool + 1] = p end
    else
        for _, p in ipairs(places.stations) do pool[#pool + 1] = p end
        if #pool == 0 then
            for _, p in ipairs(places.pointsOfInterest) do pool[#pool + 1] = p end
        end
    end
    if #pool == 0 then return nil end
    -- Prefer spawn anchors that are well outside the star's exclusion zone
    ---@type Position|nil, number|nil
    local starPos, minStarDist
    if self.game and self.game.starEntity and self.game.starEntity:isValid() then
        local tr = self.game.starEntity:get(PhysicsComponents.Transform)
        if tr then
            starPos = tr:getPos()
            minStarDist = math.max((tr:getScale() or 1) * Config.game.starHazard.outer * 1.25, 20.0)
        end
    end
    if starPos and minStarDist then
        ---@type NpcPoint[]
        local safe = {}
        local minSq = minStarDist * minStarDist
        for _, p in ipairs(pool) do
            local dx, dy, dz = p.x - starPos.x, p.y - starPos.y, p.z - starPos.z
            if dx * dx + dy * dy + dz * dz >= minSq then
                safe[#safe + 1] = p
            end
        end
        if #safe > 0 then pool = safe end
    end
    local spot = self:near(pool[self.rng:getInt(1, #pool)], Config.game.npc.spawnSpread)
    return pushClearOfStar(self.game, spot)
end

--- A ship of a role and, if the role has escorts, its guards beside it.
---@param role string
---@param spot NpcPoint|Position {x, y, z}
---@return NpcRecord|nil record
function NpcSystem:spawnWithEscorts(role, spot)
    local record = self:spawn(role, spot, self.rng:get64())
    local escorts = record and record.pilot.stats.escorts
    if record and escorts then
        for _ = 1, self.rng:getInt(escorts.min, escorts.max) do
            local guard = self:spawn(escorts.role, self:near(spot, 0.6), self.rng:get64())
            if guard then self:assignGuard(guard, record) end
        end
    end
    return record
end

-- The roles in the order a system is filled and topped up
local ROLES = { "security", "trader", "blockadeRunner", "miner", "pirate", "pirateScout", "pirateMerchant", "pirateMiner" }

--- Compute the desired live NPC count for `role` in `systemId`, combining the
--- hostility level's base count with owning polity doctrine modifiers
--- (`patrolMult`, `raidMult`, `guildProtection`), recent border-raid or
--- capture bonuses, and active `MarketEvents:liveRoleBonus`, strictly capped
--- per role to prevent frame drops or unwinnable gate camps.
---@param role string
---@param systemId integer|nil
---@return integer
function NpcSystem:desiredCount(role, systemId)
    local level = self.level
    if not level then return 0 end
    local base = GameRules:npcCount(role, level.npcs[role] or 0)
    local sysId = systemId or self.systemId or (self.game and self.game.currentSystemId)
    local delta = 0

    local Polities = Loaded.get("Modules.NPC.Polities")
    if Polities and sysId and Polities.ownerOf then
        local owner = Polities:ownerOf(sysId)
        if owner and Polities.modifiersOf then
            local mod = Polities:modifiersOf(owner)
            if role == "security" and base > 0 then
                local scaled = math.floor(base * mod.patrolMult + 0.5)
                if scaled == base then
                    if mod.patrolMult >= 1.15 then
                        scaled = base + 1
                    elseif mod.patrolMult <= 0.85 and base > 1 then
                        scaled = base - 1
                    end
                end
                delta = delta + (scaled - base)
            elseif (role == "pirate" or role == "pirateScout") and base > 0 then
                local scaled = math.floor(base * mod.raidMult + 0.5)
                if scaled == base then
                    if mod.raidMult >= 1.15 then
                        scaled = base + 1
                    elseif mod.raidMult <= 0.85 and base > 1 then
                        scaled = base - 1
                    end
                end
                delta = delta + (scaled - base)
            elseif (role == "trader" or role == "blockadeRunner") and base > 0 then
                if mod.guildProtection >= 1.15 then
                    delta = delta + 1
                elseif mod.guildProtection <= 0.85 and base > 1 then
                    delta = delta - 1
                end
            end
        end

        local raid = Polities.recentRaid and Polities:recentRaid(sysId) or nil
        if raid then
            if role == "pirate" or role == "security" then
                delta = delta + 1
            end
        else
            local cap = Polities.recentCapture and Polities:recentCapture(sysId) or nil
            if cap and owner then
                if owner.kind == "pirate" and role == "pirate" then
                    delta = delta + 1
                elseif owner.kind ~= "pirate" and role == "security" then
                    delta = delta + 1
                end
            end
        end
    end

    local MarketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
    local eventBonus = (MarketEvents and MarketEvents.liveRoleBonus) and MarketEvents:liveRoleBonus(role) or 0
    local totalExtra = delta + eventBonus
    local maxExtra = base > 0 and 3 or 1
    if totalExtra > maxExtra then totalExtra = maxExtra end
    return math.max(0, base + totalExtra)
end

--- Fill the system with the NPCs its hostility level calls for.
---@param level NpcHostilityLevel Config.game.hostility.levels[n]
---@param seed GameSeed the system's seed
---@param systemId integer
---@param now number the game clock
function NpcSystem:populate(level, seed, systemId, now)
    self.rng = RNG.Create(seed + 3)
    self.mining:build(self.places.belts or {}, seed + 4, systemId, now)
    self.level = level
    self.systemId = systemId
    self.replenish = Config.game.npc.replenishInterval
    local totalWanted = 0
    for _, role in ipairs(ROLES) do totalWanted = totalWanted + self:desiredCount(role, systemId) end
    local spawned = 0
    local ls = Loaded.get("UI.LoadingScreen")
    self.populating = true
    self:prebuildHulls()
    for _, role in ipairs(ROLES) do
        for _ = 1, self:desiredCount(role, systemId) do
            local spot = self:startingSpot(role)
            if spot then self:spawnWithEscorts(role, spot) end
            spawned = spawned + 1
            if ls and ls.tick and totalWanted > 0 then
                ls.tick(0.82 + 0.12 * (spawned / totalWanted))
            end
        end
    end
    self.populating = false
    ---@type table<string, integer>
    local counts = {}
    for _, record in ipairs(self.records) do
        counts[record.role] = (counts[record.role] or 0) + 1
    end
    ---@type string[]
    local parts = {}
    for role, n in pairs(counts) do parts[#parts + 1] = string.format("%d %s", n, role) end
    table.sort(parts)
    Log.Info("NPC: %s system: %s", level.name, table.concat(parts, ", "))
end

--- Every gunship hull variant the roles can spawn (GunshipRecipe,
--- ShipGenerator's cache), built now with their collision shapes started on
--- worker threads: a gunship arriving later builds neither.
function NpcSystem:prebuildHulls()
    local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
    ---@type string[]
    local roles = {}
    for role in pairs(Config.game.npc.roles) do roles[#roles + 1] = role end
    table.sort(roles)
    for _, role in ipairs(roles) do
        local stats = Config.game.npc.roles[role]
        if stats.gunship then
            for variant = 0, ShipGenerator.meshVariants - 1 do
                local ship = gunshipRecipe(variant, role, stats).ship
                if ship then
                    ShipGenerator:prebuild(variant, ship.shipType, ship.config)
                end
            end
        end
    end
end

--- One missing ship (below the level's count) arrives through a gate, with
--- its escorts.
function NpcSystem:replenishOne()
    local level = self.level
    if not level or #self.places.gates == 0 then return end
    -- A ship shot down is not replaced until its station has built it again
    -- (Attrition); one that left through a gate is
    local Attrition = require("Modules.Economy.Managers.Attrition")
    local needsParts = Config.game.attrition and Config.game.attrition.respawnNeedsParts
    ---@type table<string, integer>
    local desiredOf = {}
    for _, role in ipairs({ "pirate", "pirateScout", "pirateMerchant", "pirateMiner", "blockadeRunner", "trader", "miner", "security" }) do
        local building = needsParts and Attrition:open(role) or 0
        local desired = self:desiredCount(role, self.systemId)
        desiredOf[role] = desired
        local have = self:count(role) + building
        local spawnAs = role
        if role == "miner" then
            -- A miner's place is a trader's while no station wants ore: the
            -- traders over the level's count hold the miners' places
            have = have + math.max(0, self:count("trader") - (desiredOf.trader or 0))
            if have < desired and not self:oreWantedHere() then spawnAs = "trader" end
        end
        if have < desired then
            local gates = self:openGates()
            if #gates == 0 then return end
            local gate = gates[self.rng:getInt(1, #gates)]
            -- (a gate down to its embers lets a share of them through)
            if gate.destination and Gatefire.state(gate.destination.id, self.systemId or 1) == "ember"
                and self.rng:getUniform() >= Config.game.gatefire.emberTraffic then
                return
            end
            local record = self:spawnWithEscorts(spawnAs, self:near(gate.position, gate.radius * 3))
            if record then
                if gate.destination then
                    Gatefire.passage(gate.destination.id, self.systemId or 1, hullClassOf(record))
                end
                self:bringImports(record, gate)
            end
            return
        end
    end
end

--- A trader jumping in through a gate brings what the system's stations
--- are short of and cannot make (Freight): its hold, and its first run.
---@param record NpcRecord
---@param gate JumpGatePlacement
function NpcSystem:bringImports(record, gate)
    if record.pilot.stats.stops ~= "stations" then return end
    local Freight = require("Modules.Economy.Managers.Freight")
    ---@type Entity[]
    local stations = {}
    ---@type table<Entity, StationDock>
    local dockOf = {}
    for _, dock in ipairs(self.places.docks or {}) do
        if not dock.outpost and not dock.hideout and dock.entity:isValid() and self:canDock(record, dock) then
            stations[#stations + 1] = dock.entity
            dockOf[dock.entity] = dock
        end
    end
    local from = gate.destination and gate.destination.id
    local station, orders = Freight.importRun(stations, self.rng, self.mining:ores(), from)
    if not station or not orders then return end
    Freight.departFrom(from, orders)
    record.manifest = {}
    for _, order in ipairs(orders) do
        record.manifest[#record.manifest + 1] = { id = order.id, units = order.units }
    end
    record.importRun = { dock = dockOf[station], orders = orders }
end

-------------------------------------------------------------------------------
-- Each frame


--- Fly a ship toward its pilot's goal (NpcFlight): accelerate up to top
--- speed, brake to stop at the goal, round what is in the way, turn toward
--- the way it is going.
---@param flight NpcFlight
---@param record NpcRecord
---@param dt number
local function steer(flight, record, dt)
    local pilot = record.pilot
    local stats, v, goal = pilot.stats, pilot.velocity, pilot.goal
    if goal then
        local speedMult = FlightModifierHelper.abilitySpeedMultiplier(record.entity)
        flight:steer(record.entity.id, record.body, true, goal.x, goal.y, goal.z, goal.range,
            stats.maxSpeed * goal.speedFactor * speedMult, stats.accel,
            stats.turnRate * FlightModifierHelper.gaze(record.entity), v.x, v.y, v.z, dt)
    else
        flight:steer(record.entity.id, record.body, false, 0, 0, 0, 0, 0, stats.accel, stats.turnRate,
            v.x, v.y, v.z, dt)
    end
    v.x, v.y, v.z = flight:getVelX(), flight:getVelY(), flight:getVelZ()
    local transform = record.entity:get(PhysicsComponents.Transform)
    if transform then transform:setPos(record.body:getPos()) end
end

--- Before the physics step: jobs, actions, flying.
---@param dt number
function NpcSystem:update(dt)
    if dt <= 0 then return end
    Profiler.Begin('NPC.Mining')
    self.mining:update(dt)
    Moons.update(dt)
    require("Modules.CelestialObjects.Managers.Planets").update(dt)
    Profiler.End()
    -- What the pilots path round this step (Avoidance)
    Profiler.Begin('NPC.Index')
    Avoidance.gather(self.flight, self.places and self.places.docks)
    -- Where every ship is, for the searches this step
    self:indexContacts()
    Profiler.End()

    Profiler.Begin('NPC.Pilots')
    for _, record in ipairs(self.records) do
        local fsm = ensureLifecycle(record)
        if self:isAlive(record) then
            -- Shields recharge (DefenseComponent:update had no caller)
            local defense = record.entity:isValid() and record.entity:get(ConstructComponents.Defense)
            if defense then defense:update(dt) end

            if not self:isAlive(record.entity) then
                AbilitySystem:clearShip(record.entity)
                if Config.game.debug and Config.game.debug.traceNpcLoss then
                    -- Every part of isAlive's verdict, and the verdict again
                    local e = record.entity
                    local valid = isEntity(e) and e:isValid()
                    local health = valid and e:get(CoreComponents.Health)
                    Log.Info("NPC lost: %s (%s): type %s, is an entity %s, valid %s, health %s (%s of %s, "
                        .. "isDestroyed %s), isAlive again %s",
                        tostring(record.label), tostring(record.role), typeName(e),
                        tostring(isEntity(e)), tostring(valid),
                        tostring(health), tostring(health and health:getCurrentHealth()),
                        tostring(health and health:getMaxHealth()),
                        tostring(health and health:isDestroyed()), tostring(self:isAlive(e)))
                end
                -- Destroyed: the weapon system explodes it; the wreck goes later
                fsm:to(NpcLifecycleState.Wreck, "destroyed")
                record.wreckTimer = Config.game.npc.wreckTime
                -- Blown apart: the hull and its guns go with the blast (the
                -- record stays the wreck time, for what it drops and the log)
                local wreck = record.entity
                local render = wreck and wreck:isValid() and wreck:get(RenderComp)
                if render then render:setVisible(false) end
                for _, turret in ipairs(record.battery and record.battery.turrets or {}) do
                    local te = turret.entity
                    local tr = te and te:isValid() and te:get(RenderComp)
                    if tr then tr:setVisible(false) end
                end
                -- What it leaves behind (Meridian: a cargo canister)
                if self.game and self.game.onNpcDestroyed then self.game:onNpcDestroyed(record) end
                record.pilot:clearActions(record)
                record.pilot:clearGoal()
                teardownShip(record)
            else
                AbilitySystem:update(record.entity, dt)
                local pilot = record.pilot
                -- A bounty target badly hurt runs for the nearest gate
                -- (`fleeAt`: its hull share); out through it, it escaped
                if record.fleeAt and not fsm:is(NpcLifecycleState.Fleeing) and not record.fleeing then
                    self:checkFlee(record)
                end
                -- Think: an idle pilot gets a job
                if pilot:isIdle() then
                    local job = Think.chooseJob(record, self)
                    if job then pilot:pushAction(job) end
                end
                -- Every action watches; the top one acts
                for i = #pilot.actions, 1, -1 do
                    local action = pilot.actions[i]
                    if action then action:onUpdatePassive(record, self, dt) end
                end
                local top = pilot:currentAction()
                if top then
                    if not top.started then
                        top.started = true
                        top:onStart(record, self)
                    end
                    top:onUpdate(record, self, dt)
                end
                if not self:isDocked(record) then
                    pilot.flown = (pilot.flown or 0) + dt
                    if not NpcWarp.step(self, record, dt) then steer(self.flight, record, dt) end
                end
                -- Keep world labels clean (name / contract only; activity lives on the target/overview pane)
                record.labelEntry.label = record.label
            end
        end
    end

    Profiler.End()

    -- Wrecks go after their explosion; ships that left through a gate go now
    Profiler.Begin('NPC.Cleanup')
    for i = #self.records, 1, -1 do
        local record = self.records[i]
        local fsm = ensureLifecycle(record)
        if fsm:is(NpcLifecycleState.Wreck) then
            record.wreckTimer = (record.wreckTimer or 0) - dt
            if record.wreckTimer <= 0 then self:remove(record, "wreck cleared") end
        elseif fsm:is(NpcLifecycleState.Leaving) or (record.pilot and record.pilot.leaving) then
            -- Got away (a bounty target that ran: BountyBoard makes it a nemesis)
            if fsm:is(NpcLifecycleState.Fleeing) or record.fleeing then record.escaped = true end
            fsm:to(NpcLifecycleState.Leaving, "left through a gate")
            -- Its guards jump out with it
            for _, guard in ipairs(record.guards or {}) do
                if self:isAlive(guard) then self:markLeaving(guard) end
            end
            -- What it carries arrives at the far end (Freight)
            local gate = record.leftVia
            if gate and gate.destination then
                Gatefire.passage(self.systemId or 1, gate.destination.id, hullClassOf(record))
            end
            if gate and record.manifest and #record.manifest > 0 then
                require("Modules.Economy.Managers.Freight").arriveAt(
                    gate.destination and gate.destination.id, record.manifest)
            end
            self:remove(record, "left through a gate")
        end
    end

    -- Ships that arrived with a stand-in collision shape take the real one
    -- once a worker thread has it
    for i = #self.shaping, 1, -1 do
        local record = self.shaping[i]
        if not self:isAlive(record) or not record.entity:isValid() or record.body:updateDeferredShape() then
            table.remove(self.shaping, i)
        end
    end

    Profiler.End()

    -- Reinforcements
    if self.level then
        self.replenish = self.replenish - dt
        if self.replenish <= 0 then
            self.replenish = Config.game.npc.replenishInterval
            self:replenishOne()
        end
    end
end

return NpcSystem
