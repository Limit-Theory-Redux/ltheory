local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local CombatStatusHelper = require("Modules.Constructs.Systems.CombatStatusHelper")
local ModuleTraits = require("Modules.Constructs.Systems.ModuleTraits")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local Units = require("Shared.Units")
local Factions = require("Modules.NPC.Factions")

--- The modules that do something on command.
---
--- An active module (`FittingDefinition.ability`) is a key the player presses:
--- it fires, it goes on a cooldown, and some of them run for a while before
--- they do. The system holds the timers, not the modules, so a module taken
--- off and put back on is still cooling down -- the ship was refitted, the
--- part was not repaired.
---
--- What each one does lives in `HANDLERS` below, keyed by the ability's
--- `key`. A handler gets the ship, the fitting and the game state, and
--- returns true if it fired (false puts no cooldown on it: an ability that
--- could not do anything was not used).
---
--- Mining is not here: it is held down rather than triggered, so the state's
--- own mining loop reads the fitted laser directly.
---@class (exact) AbilityTimerEntry
---@field timer number
---@field active number

---@class (exact) AbilitySystem
---@field state table<integer|string, table<string, AbilityTimerEntry>>
---@field _npcNotifyAt table<integer|string, number>
---@field CUES table<string, string>
local AbilitySystem = {}

--- ship id -> (ability key -> { timer = seconds left of cooldown, active = seconds left of effect })
---@private
---@type table<integer|string, table<string, AbilityTimerEntry>>
AbilitySystem.state = {}

--- Per-NPC last tactical HUD notification time (throttles large battles)
---@private
---@type table<integer|string, number>
AbilitySystem._npcNotifyAt = {}

local WAIL_REACH = Units.km(60)
local MEND_REACH = Units.km(30)
local NPC_NOTIFY_RANGE_GU = 6.0 -- 60 km nearby hostile tactical cue radius
local NPC_NOTIFY_COOLDOWN = 4.0 -- minimum seconds between HUD notifications per NPC

---@param ship Entity|nil
---@return integer|string|nil
local function shipStateKey(ship)
    if not ship then return nil end
    if ship.id == nil then return tostring(ship) end
    local n = tonumber(ship.id)
    if n then return math.floor(n) end
    return tostring(ship.id)
end

---@param ship Entity|nil
---@param game Meridian|nil
---@return boolean
local function isPlayerShip(ship, game)
    if not ship then return false end
    local playerShip = (game and game.playerShip) or (Meridian and Meridian.playerShip)
    return playerShip ~= nil and ship == playerShip
end

---@param ship Entity
---@param game Meridian|nil
---@return string
local function shipDisplayLabel(ship, game)
    local rec = game and game.npcs and game.npcs.byEntity and game.npcs.byEntity[ship]
    if rec and rec.label then return rec.label end
    return "Hostile"
end

---@param ship Entity
---@param game Meridian|nil
---@return boolean
local function shouldNotifyNpcAbility(ship, game)
    if not game or not game.notify then return false end
    if game.target == ship then return true end
    local playerShip = game.playerShip
    if not playerShip or not playerShip:isValid() then return false end
    local PhysicsComponents = require("Modules.Physics.Components")
    local sTr = ship:get(PhysicsComponents.Transform)
    local pTr = playerShip:get(PhysicsComponents.Transform)
    local sPos = sTr and sTr:getPos()
    local pPos = pTr and pTr:getPos()
    if not sPos or not pPos then return false end
    local dx = sPos.x - pPos.x
    local dy = sPos.y - pPos.y
    local dz = sPos.z - pPos.z
    return (dx * dx + dy * dy + dz * dz) <= (NPC_NOTIFY_RANGE_GU * NPC_NOTIFY_RANGE_GU)
end

---@param ship Entity
---@param game Meridian|nil
---@param playerMsg string
---@param playerColor number[]
---@param npcCue? string
---@param npcColor? number[]
local function emitAbilityFeedback(ship, game, playerMsg, playerColor, npcCue, npcColor)
    if isPlayerShip(ship, game) then
        if game and game.logMessage then
            game:logMessage(playerMsg, playerColor)
        end
        return
    end
    if not npcCue or not shouldNotifyNpcAbility(ship, game) then
        return
    end
    local key = shipStateKey(ship)
    local now = (game and game.simTime) or (Engine and Engine.getTime and Engine:getTime()) or 0
    if key ~= nil then
        local last = AbilitySystem._npcNotifyAt[key]
        if last and (now - last) < NPC_NOTIFY_COOLDOWN then
            return
        end
        AbilitySystem._npcNotifyAt[key] = now
    end
    if game and game.notify then
        game:notify(string.format("%s: %s", shipDisplayLabel(ship, game), npcCue), npcColor or playerColor)
    end
end

--- A new game, or a new world: nothing is cooling down.
function AbilitySystem:reset()
    self.state = {}
    self._npcNotifyAt = {}
end

--- Clear a ship's ability state and expire any active modifiers (on death or removal).
---@param ship Entity|nil
function AbilitySystem:clearShip(ship)
    local shipKey = shipStateKey(ship)
    if shipKey == nil then return end
    local slots = self.state[shipKey]
    if slots then
        for key, entry in pairs(slots) do
            if entry.active > 0 and ship and ship:isValid() then
                self:expire(ship, key)
            end
        end
        self.state[shipKey] = nil
    end
    self._npcNotifyAt[shipKey] = nil
end

--- An ability's timers for a specific ship, made on first use.
---@private
---@param ship Entity
---@param key string
---@return AbilityTimerEntry
function AbilitySystem:slot(ship, key)
    local shipKey = assert(shipStateKey(ship), "AbilitySystem:slot requires ship with id")
    local slots = self.state[shipKey]
    if not slots then
        slots = {}
        self.state[shipKey] = slots
    end
    local entry = slots[key]
    if not entry then
        entry = { timer = 0, active = 0 }
        slots[key] = entry
    end
    return entry
end

--- Returns true when `abilityKey` is off cooldown for `ship`.
---@param ship Entity|nil
---@param abilityKey string
---@return boolean
function AbilitySystem:isReady(ship, abilityKey)
    local shipKey = shipStateKey(ship)
    if shipKey == nil then return false end
    local slots = self.state[shipKey]
    local entry = slots and slots[abilityKey]
    return not entry or entry.timer <= 0
end

--- Returns true when `abilityKey` is currently active on `ship`.
---@param ship Entity|nil
---@param abilityKey string
---@return boolean
function AbilitySystem:isActive(ship, abilityKey)
    local shipKey = shipStateKey(ship)
    if shipKey == nil then return false end
    local slots = self.state[shipKey]
    local entry = slots and slots[abilityKey]
    return entry ~= nil and entry.active > 0
end

------------------------------------------------------------------------------
-- What the abilities do
------------------------------------------------------------------------------

---@alias AbilityFittingLike FittingDefinition|{ displayName?: string, ability: { key: string, cooldown?: number, duration?: number, magnitude?: number } }

--- Whether any bank of a capacitor has room for charge.
---@param capacitor WeaponCapacitorComponent
---@return boolean
local function hasRoom(capacitor)
    for _, bank in ipairs(capacitor:getBanks()) do
        if bank.charge < bank.maxCharge then return true end
    end
    return false
end

--- Put a share of every bank's capacity straight into it.
---@param capacitor WeaponCapacitorComponent
---@param share number
---@return boolean filled false when there was no room
local function fillCapacitor(capacitor, share)
    if not hasRoom(capacitor) then return false end
    for _, bank in ipairs(capacitor:getBanks()) do
        bank.charge = math.min(bank.maxCharge, bank.charge + bank.maxCharge * share)
    end
    return true
end

--- Each handler: fire the thing, and say whether it fired.
---@type table<string, fun(ship: Entity, fitting: AbilityFittingLike, game: Meridian|nil): boolean, string|nil>
local HANDLERS = {}

--- Shield booster: puts a share of the shield's maximum straight back.
--- Consumes an Aegis Flux Cartridge from the player's hold when available for
--- +40% shield restoration and an immediate reset of the combat recharge delay.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.shieldBoost = function(ship, fitting, game)
    local defense = ship:get(ConstructComponents.Defense)
    if not defense or not defense.setCurrentShield then return false, "no shields to boost" end
    local maximum = defense:getMaxShield()
    local current = defense:getCurrentShield()
    if current >= maximum then return false, "the shield is already full" end
    local mult = 1.0
    local overcharged = false
    if isPlayerShip(ship, game) then
        local Items = require("Shared.Registries.Items")
        local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
        local cartDef = Items:getByName("Aegis Flux Cartridge")
        local cartId = cartDef and cartDef.id or nil
        local hold = cartId and PlayerCargo:get() or nil
        if cartId and hold and hold:count(cartId) >= 1 and hold:remove(cartId, 1) > 0 then
            mult = 1.40
            overcharged = true
            if defense.clearShieldRegenDelay then
                defense:clearShieldRegenDelay()
            end
        end
    end
    local restored = math.min(maximum - current, maximum * (fitting.ability.magnitude or 0.5) * mult)
    defense:setCurrentShield(current + restored)
    if overcharged then
        emitAbilityFeedback(ship, game,
            string.format("Shield booster (Aegis Flux Cartridge): +%d shield, regen unlocked",
                math.floor(restored)),
            { 0.45, 0.95, 1.0 })
    else
        emitAbilityFeedback(ship, game,
            string.format("Shield booster: +%d shield", math.floor(restored)),
            { 0.6, 0.9, 1.0 },
            "shield booster surge",
            { 0.55, 0.88, 1.0 })
    end
    return true
end

--- Emberwake Burner: a hard burn for a few seconds. The thrust multiplier is
--- written onto the flight control and taken off again when it runs out.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.afterburner = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "nothing to burn with" end
    flight.abilityThrustScale = fitting.ability.magnitude or 2.0
    emitAbilityFeedback(ship, game,
        string.format("Emberwake Burner: %g× thrust for %gs",
            flight.abilityThrustScale, fitting.ability.duration or 5),
        { 0.6, 0.9, 1.0 },
        "afterburner surge",
        { 0.6, 0.9, 1.0 })
    return true
end

--- Hull repair pulse: welds back a share of the hull. The free counterpart
--- to paying a station for it.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.repairPulse = function(ship, fitting, game)
    local health = ship:get(CoreComponents.Health)
    if not health then return false, "no hull to weld" end
    local maximum = health:getMaxHealth()
    local current = health:getCurrentHealth()
    if current >= maximum then return false, "the hull needs no repair" end
    local repaired = math.min(maximum - current, maximum * (fitting.ability.magnitude or 0.2))
    health:setCurrentHealth(current + repaired)
    emitAbilityFeedback(ship, game,
        string.format("Repair pulse: +%d hull", math.floor(repaired)),
        { 0.6, 0.9, 1.0 },
        "hull repair pulse",
        { 0.6, 0.9, 1.0 })
    return true
end

--- Survey scanner: reads the rock in reach, and says what is in it. It reads
--- further than the laser cuts, and what it reads stays known.
---@param _ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.surveyScan = function(_ship, fitting, game)
    local reach = fitting.ability.magnitude or 2.5
    local info = game.mineableRock and game:mineableRock(true, reach) or nil
    if not info then return false, "nothing in scanner range" end
    local AsteroidOre = require("Shared.Helpers.AsteroidOre")
    if game.markSurveyed then game:markSurveyed(info) end
    if info.moon then require("Modules.Progression.Academy"):note("moonSurvey", 1) end
    ---@type integer|nil
    local itemId = info.rock and info.rock.itemId or nil
    if not itemId and info.entity then
        local ore = AsteroidOre.ofEntity(info.entity)
        itemId = ore and ore.id or nil
    end
    if itemId and game and game.currentSystemId then
        require("Modules.Exploration.Managers.SystemSurveyLog"):recordResource(
            game.currentSystemId, itemId, "ore", 0, game)
    end
    local found = info.lance and string.format("%s ×%d (%s)", info.rock.item, math.floor(info.rock.yield), info.lance)
        or AsteroidOre.describeEntity(info.entity)
    game:notify(string.format("Survey: %s", found),
        { 0.5, 1.0, 0.7 })
    return true
end

--- Mirage Shroud: floods enemy targeting sensors for a short window, cutting
--- incoming turret and missile accuracy via `TurretHitModel`.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.chaff = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "Flight systems are offline." end
    local mag = fitting.ability.magnitude or 0.55
    flight.chaffStrength = mag
    emitAbilityFeedback(ship, game,
        string.format("Mirage Shroud deployed: -%d%% incoming accuracy for %gs",
            math.floor(mag * 100 + 0.5), fitting.ability.duration or 6),
        { 0.55, 0.92, 1.0 },
        "chaff shroud deployed",
        { 0.55, 0.92, 1.0 })
    return true
end

--- Maelstrom Anchor: slows the locked target's thrust so heavy guns can track
--- fast orbiters.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.gravTether = function(ship, fitting, game)
    local target = game and game.target
    if not target or not target:isValid() then return false, "lock a target first" end
    local tgtFlight = target:get(ConstructComponents.ShipFlightControl)
    if not tgtFlight then return false, "target has no flight drive" end
    local slow = fitting.ability.magnitude or 0.50
    local dur = fitting.ability.duration or 8
    tgtFlight.gravTetherScale = math.max(0.25, 1.0 - slow)
    tgtFlight.gravTetherUntil = Engine:getTime() + dur
    emitAbilityFeedback(ship, game,
        string.format("Maelstrom Anchor locked: -%d%% target thrust for %gs",
            math.floor(slow * 100 + 0.5), dur),
        { 0.45, 0.85, 1.0 })
    return true
end

--- Aether Sightline: boosts turret tracking and optimal range for a burst window.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.fireControl = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "Flight systems are offline." end
    local boost = fitting.ability.magnitude or 0.45
    flight.fireControlTrack = 1.0 + boost
    flight.fireControlRange = 1.0 + boost * 0.55
    emitAbilityFeedback(ship, game,
        string.format("Aether Sightline active: +%d%% tracking for %gs",
            math.floor(boost * 100 + 0.5), fitting.ability.duration or 8),
        { 0.55, 0.95, 0.85 },
        "fire control overclock",
        { 0.55, 0.95, 0.85 })
    return true
end

--- Fury Conduit: surges weapon damage for a decisive burst window.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.weaponOverclock = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "Flight systems are offline." end
    local boost = fitting.ability.magnitude or 0.35
    flight.weaponOverclockDmg = 1.0 + boost
    emitAbilityFeedback(ship, game,
        string.format("Fury Conduit engaged: +%d%% weapon damage for %gs",
            math.floor(boost * 100 + 0.5), fitting.ability.duration or 7),
        { 1.0, 0.72, 0.35 },
        "weapon overclock active",
        { 1.0, 0.68, 0.30 })
    return true
end

--- Aegis Bastion: projects a temporary damage-reduction barrier that cuts all
--- incoming shield and hull damage (ideal for bracing against telegraphed heavy salvos).
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.damageBarrier = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "Flight systems are offline." end
    local reduction = math.min(0.80, math.max(0.10, fitting.ability.magnitude or 0.60))
    flight.damageBarrierMult = 1.0 - reduction
    emitAbilityFeedback(ship, game,
        string.format("Aegis Bastion braced: -%d%% incoming damage for %gs",
            math.floor(reduction * 100 + 0.5), fitting.ability.duration or 5),
        { 0.45, 0.90, 1.0 },
        "damage barrier raised",
        { 0.45, 0.90, 1.0 })
    return true
end

--- Graviton Tether Array (A · L): AoE gravitic drag field slowing all hostiles
--- within 25 km (2.5 GU) so heavy turrets can track fast orbiters.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.gravField = function(ship, fitting, game)
    local PhysicsComponents = require("Modules.Physics.Components")
    local tr = ship:get(PhysicsComponents.Transform)
    local pos = tr and tr:getPos()
    if not pos then return false, "Cannot determine ship position." end
    local slow = math.min(0.65, math.max(0.15, fitting.ability.magnitude or 0.40))
    local dur = fitting.ability.duration or 8
    local radius = 2.5 -- 25 km
    local count = 0
    local ships = game.npcs and game.npcs.records or {}
    for _, npc in ipairs(ships) do
        local ent = npc.entity
        -- (npc.unit: one of the player's own escorts)
        if ent and ent:isValid() and ent ~= ship and not npc.unit then
            local nTr = ent:get(PhysicsComponents.Transform)
            local nPos = nTr and nTr:getPos()
            if nPos and pos:distance(nPos) <= radius then
                local nFlight = ent:get(ConstructComponents.ShipFlightControl)
                if nFlight then
                    nFlight.gravTetherScale = math.max(0.25, 1.0 - slow)
                    nFlight.gravTetherUntil = Engine:getTime() + dur
                    count = count + 1
                end
            end
        end
    end
    if count == 0 then return false, "no ships within 25 km" end
    emitAbilityFeedback(ship, game,
        string.format("Graviton Tether Array: slowed %d ship%s by %d%% for %gs",
            count, count == 1 and "" or "s", math.floor(slow * 100 + 0.5), dur),
        { 0.45, 0.85, 1.0 },
        "graviton tether pulse",
        { 0.45, 0.85, 1.0 })
    return true
end

local REPAIR_DRONE_RADIUS = Units.km(25) -- 2.5 GU

--- Restore a fraction of hull and shields on `ent`.
---@param ent Entity
---@param hullFrac number
---@param shieldFrac number
---@return number hullRep, number shdRep
local function repairEntity(ent, hullFrac, shieldFrac)
    local health = ent:get(CoreComponents.Health)
    local defense = ent:get(ConstructComponents.Defense)
    local hullRep, shdRep = 0, 0
    if health then
        local cur, mx = health:getCurrentHealth(), health:getMaxHealth()
        if cur < mx then
            hullRep = math.min(mx - cur, mx * hullFrac)
            health:setCurrentHealth(cur + hullRep)
        end
    end
    if defense then
        local cur, mx = defense:getCurrentShield(), defense:getMaxShield()
        if cur < mx then
            shdRep = math.min(mx - cur, mx * shieldFrac)
            defense:setCurrentShield(cur + shdRep)
        end
    end
    return hullRep, shdRep
end

--- Repair Transfer Drone Bay (A · L): restores hull & shields on self and
--- damaged nearby allied NPCs within 25 km (2.5 GU).
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.repairDrone = function(ship, fitting, game)
    local hullFrac = fitting.ability.magnitude or 0.18
    local hullRep, shdRep = repairEntity(ship, hullFrac, 0.25)
    local alliesRepaired = 0
    for _, ally in ipairs(CombatStatusHelper.findNearbyAllies(ship, game, REPAIR_DRONE_RADIUS)) do
        local aHull, aShd = repairEntity(ally.entity, hullFrac, 0.25)
        if aHull > 0 or aShd > 0 then
            alliesRepaired = alliesRepaired + 1
        end
    end
    if hullRep <= 0 and shdRep <= 0 and alliesRepaired == 0 then
        return false, "hull and shields are already full"
    end
    ---@type string
    local msg
    if alliesRepaired > 0 then
        msg = string.format("Repair Transfer Drones: +%d hull, +%d shield (+%d allied ship%s repaired)",
            math.floor(hullRep + 0.5), math.floor(shdRep + 0.5),
            alliesRepaired, alliesRepaired == 1 and "" or "s")
    else
        msg = string.format("Repair Transfer Drones: +%d hull, +%d shield",
            math.floor(hullRep + 0.5), math.floor(shdRep + 0.5))
    end
    emitAbilityFeedback(ship, game,
        msg,
        { 0.55, 0.95, 0.72 },
        "repair drones active",
        { 0.55, 0.95, 0.72 })
    return true
end

--- Interdiction Pulse Generator (A · M): pins nearby hostiles within 30 km
--- (3.0 GU) for 10s, blocking escape and cutting thrust.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.interdictPulse = function(ship, fitting, game)
    local PhysicsComponents = require("Modules.Physics.Components")
    local tr = ship:get(PhysicsComponents.Transform)
    local pos = tr and tr:getPos()
    if not pos then return false, "Cannot determine ship position." end
    local dur = fitting.ability.duration or 10
    local radius = 3.0 -- 30 km
    local count = 0
    local ships = game.npcs and game.npcs.records or {}
    for _, npc in ipairs(ships) do
        local ent = npc.entity
        -- (npc.unit: one of the player's own escorts)
        if ent and ent:isValid() and ent ~= ship and not npc.unit then
            local nTr = ent:get(PhysicsComponents.Transform)
            local nPos = nTr and nTr:getPos()
            if nPos and pos:distance(nPos) <= radius then
                local nFlight = ent:get(ConstructComponents.ShipFlightControl)
                if nFlight then
                    nFlight.gravTetherScale = math.min(nFlight.gravTetherScale or 1.0, 0.75)
                    nFlight.gravTetherUntil = Engine:getTime() + dur
                end
                npc._interdictedUntil = Engine:getTime() + dur
                count = count + 1
            end
        end
    end
    if count == 0 then return false, "no targets within 30 km" end
    emitAbilityFeedback(ship, game,
        string.format("Interdiction Pulse: pinned %d ship%s for %gs",
            count, count == 1 and "" or "s", dur),
        { 1.0, 0.68, 0.35 },
        "interdiction pulse",
        { 1.0, 0.68, 0.35 })
    return true
end

--- Cloaking Field Array (A · S): boosts cloak capacitor and engages stealth.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.cloakField = function(ship, fitting, game)
    if not game.cloak or not game.setCloak then return false, "no cloak system on this ship" end
    local bonus = fitting.ability.duration or 15
    local maxC = (Config.game and Config.game.cloak and Config.game.cloak.maxCharge) or 30
    game.cloak.charge = math.min(maxC, (game.cloak.charge or 0) + bonus)
    game:setCloak(true)
    emitAbilityFeedback(ship, game,
        string.format("Cloaking Field Array engaged (+%gs charge)", bonus),
        { 0.55, 0.85, 1.0 })
    return true
end

--- Orbital Foundry Core (K · C): refines raw ores in the ship's cargo hold
--- directly in space, at a yield penalty (default 75% efficiency = 25% loss)
--- compared to a station refinery.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.onboardRefine = function(ship, fitting, game)
    local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
    local Items = require("Shared.Registries.Items")
    local Productions = require("Shared.Registries.Productions")
    local hold = PlayerCargo:get()
    if not hold then return false, "no cargo hold" end

    local yieldMult = math.max(0.25, math.min(0.95, fitting.ability.magnitude or 0.75))
    local refinedBatches, totalProduced = 0, 0
    local lastName = nil

    for _, recipe in ipairs(Productions:getAll()) do
        if recipe.class == "Refinery" and recipe.inputs and #recipe.inputs == 1 and recipe.outputs then
            local inp = recipe.inputs[1]
            local have = hold:count(inp.item.id)
            ---@type integer
            local runs = math.floor(have / math.max(1, inp.count))
            if runs > 0 then
                -- Cap per pulse so mobile refining feels physical and deliberate
                if runs > 10 then runs = 10 end
                if hold:remove(inp.item.id, runs * inp.count) >= runs * inp.count then
                    for _, out in ipairs(recipe.outputs) do
                        if not Items.isWaste(out.item) then
                            local qty = math.floor(runs * out.count * yieldMult)
                            if qty > 0 then
                                hold:add(out.item.id, qty)
                                totalProduced = totalProduced + qty
                                lastName = out.item.displayName or out.item.name
                            end
                        end
                    end
                    refinedBatches = refinedBatches + math.floor(runs)
                end
            end
        end
    end

    if refinedBatches == 0 then
        return false, "no refinable ore in cargo hold"
    end
    emitAbilityFeedback(ship, game,
        string.format("Orbital Foundry refined %d batch%s into %d %s (%d%% mobile yield)",
            refinedBatches, refinedBatches == 1 and "" or "es",
            totalProduced, lastName or "materials", math.floor(yieldMult * 100 + 0.5)),
        { 0.95, 0.80, 0.40 })
    return true
end

--- Barrow Anchor: roots the ship where it is and cuts what gets through.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.barrowAnchor = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "Flight systems are offline." end
    local cut = fitting.ability.magnitude or 0.65
    flight.rooted = 1 - cut
    emitAbilityFeedback(ship, game, string.format("Barrow Anchor down: -%d%% damage taken for %gs, engines cut",
        math.floor(cut * 100 + 0.5), fitting.ability.duration or 0), { 0.45, 0.90, 1.0 })
    return true
end

--- Bloodprice Covenant: part of the shield for twice that share of the capacitor.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.bloodprice = function(ship, fitting, game)
    local defense = ship:get(ConstructComponents.Defense)
    local capacitor = game and game.playerBattery and game.playerBattery.weaponCapacitor
    if not defense or not capacitor then return false, "no capacitor to fill" end
    local share = fitting.ability.magnitude or 0.3
    local price = defense:getMaxShield() * share
    if defense:getCurrentShield() < price then return false, "not enough shield to pay with" end
    if not fillCapacitor(capacitor, share * 2) then return false, "the capacitor is already full" end
    defense:setCurrentShield(defense:getCurrentShield() - price)
    emitAbilityFeedback(ship, game, string.format("Bloodprice paid: -%d shield, +%d%% capacitor",
        math.floor(price + 0.5), math.floor(share * 200 + 0.5)), { 1.0, 0.45, 0.45 })
    return true
end

--- Baleful Eye: the locked target's guns do less.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.balefulEye = function(ship, fitting, game)
    local target = game and game.target
    if not target or not target:isValid() then return false, "lock a target first" end
    local flight = target:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "the target has no guns to turn" end
    local cut = fitting.ability.magnitude or 0.3
    flight.curseMult = 1 - cut
    flight.curseUntil = Engine:getTime() + (fitting.ability.duration or 10)
    emitAbilityFeedback(ship, game, string.format("Baleful Eye turned: -%d%% target gun damage for %gs",
        math.floor(cut * 100 + 0.5), fitting.ability.duration or 10), { 0.75, 0.55, 1.0 })
    return true
end

--- Overdue Clock (K · C): shield and hull go back to what they were.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.overdueClock = function(ship, fitting, game)
    local past = ModuleTraits.past(ship, fitting.ability.magnitude or 8)
    local defense = ship:get(ConstructComponents.Defense)
    local health = ship:get(CoreComponents.Health)
    if not past or not defense or not health then return false, "the clock hasn't started" end
    local shield, hull = past.shield - defense:getCurrentShield(), past.hull - health:getCurrentHealth()
    if shield <= 0 and hull <= 0 then return false, "nothing lost to turn back" end
    -- (it never takes: what has been repaired since stays repaired)
    defense:setCurrentShield(math.max(defense:getCurrentShield(), past.shield))
    health:setCurrentHealth(math.max(health:getCurrentHealth(), past.hull))
    emitAbilityFeedback(ship, game, string.format("Overdue Clock: +%d shield, +%d hull",
        math.floor(math.max(0, shield) + 0.5), math.floor(math.max(0, hull) + 0.5)), { 0.95, 0.80, 0.40 })
    return true
end

--- How much ore one firing of a Foundry Heart takes, m3.
local FOUNDRY_ORE = 40

--- Foundry Heart (K · C): ore from the hold into hull plate and a full capacitor.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.foundryHeart = function(ship, fitting, game)
    local hold = require("Modules.Economy.Managers.PlayerCargo"):get()
    local health = ship:get(CoreComponents.Health)
    local capacitor = game and game.playerBattery and game.playerBattery.weaponCapacitor
    if not hold or not health then return false, "no cargo hold" end
    local hurt = health:getMaxHealth() - health:getCurrentHealth()
    if hurt <= 0 and not (capacitor and hasRoom(capacitor)) then return false, "nothing to repair" end
    -- The cheapest ore aboard burns first
    ---@type { id: integer, units: integer, volume: number, price: number }[]
    local ores = {}
    local volume = 0
    for _, row in ipairs(hold:list()) do
        if row.item.group == "Ore" then
            ores[#ores + 1] = { id = row.item.id, units = row.units, volume = row.item.volume or 1,
                price = row.item.startEquilibriumPrice or 0 }
            volume = volume + row.units * (row.item.volume or 1)
        end
    end
    if volume < FOUNDRY_ORE then return false, string.format("needs %d m³ of ore in the hold", FOUNDRY_ORE) end
    table.sort(ores, function(a, b) return a.price < b.price or (a.price == b.price and a.id < b.id) end)
    ---@type number
    local left = FOUNDRY_ORE
    for _, ore in ipairs(ores) do
        if left <= 0 then break end
        local take = math.min(ore.units, math.ceil(left / ore.volume))
        hold:remove(ore.id, take)
        left = left - take * ore.volume
    end
    local mended = math.min(hurt, health:getMaxHealth() * (fitting.ability.magnitude or 0.2))
    health:setCurrentHealth(health:getCurrentHealth() + mended)
    if capacitor then fillCapacitor(capacitor, 1) end
    emitAbilityFeedback(ship, game, string.format("Foundry Heart: +%d hull, capacitor full, %d m³ of ore burned",
        math.floor(mended + 0.5), FOUNDRY_ORE), { 0.95, 0.80, 0.40 })
    return true
end

--- Every living ship within `reach` of this one.
---@param game Meridian
---@param reach number game units
---@return NpcRecord[]
local function shipsWithin(game, reach)
    ---@type NpcRecord[]
    local near = {}
    local here = game:shipPosition()
    if not here or not game.npcs then return near end
    for _, record in ipairs(game.npcs.records) do
        if game.npcs:isAlive(record) and record.body and game.npcs:distance(record, here) <= reach then
            near[#near + 1] = record
        end
    end
    return near
end

--- Banshee: the wail. Every enemy in earshot shoots worse for a while.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.wail = function(ship, fitting, game)
    local cut, lasts = fitting.ability.magnitude or 0.5, fitting.ability.duration or 10
    local count = 0
    for _, record in ipairs(shipsWithin(game, WAIL_REACH)) do
        local flight = record.entity:get(ConstructComponents.ShipFlightControl)
        -- (npc.unit: one of the player's own escorts)
        if flight and not record.unit and (Factions.isHostile(Factions.Player, record.faction)
            or game.npcs:isAttacking(record, ship)) then
            flight.jamMult = 1 - cut
            flight.jamUntil = Engine:getTime() + lasts
            count = count + 1
        end
    end
    if count == 0 then return false, "no enemies within 60 km" end
    emitAbilityFeedback(ship, game, string.format("%s: -%d%% accuracy for %gs on %d ship%s", fitting.displayName,
        math.floor(cut * 100 + 0.5), lasts, count, count == 1 and "" or "s"), { 0.75, 0.55, 1.0 })
    return true
end

--- Chimera, rigged for repair: welds this ship and the friends beside it.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.mend = function(ship, fitting, game)
    ---@type Entity[]
    local patients = { ship }
    for _, ally in ipairs(CombatStatusHelper.findNearbyAllies(ship, game, MEND_REACH)) do
        patients[#patients + 1] = ally.entity
    end
    local mended = 0
    for _, patient in ipairs(patients) do
        local health = patient:get(CoreComponents.Health)
        if health and health:getCurrentHealth() < health:getMaxHealth() then
            health:setCurrentHealth(math.min(health:getMaxHealth(),
                health:getCurrentHealth() + health:getMaxHealth() * (fitting.ability.magnitude or 0.2)))
            mended = mended + 1
        end
    end
    if mended == 0 then return false, "no one here needs repair" end
    emitAbilityFeedback(ship, game, string.format("%s: +%d%% hull on %d ship%s", fitting.displayName,
        math.floor((fitting.ability.magnitude or 0.2) * 100 + 0.5), mended, mended == 1 and "" or "s"),
        { 0.6, 0.9, 1.0 })
    return true
end

--- Falseface Beacon and a Selkie's skin: the ship passes for another. No use once someone has
--- already picked it out, and gone the moment its guns fire (Deception).
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.falseFace = function(ship, fitting, game)
    if not game.npcs then return false, "no one here to fool" end
    for _, record in ipairs(game.npcs.records) do
        if game.npcs:isAlive(record) and game.npcs:isAttacking(record, ship) then
            return false, string.format("%s already knows who you are", record.label)
        end
    end
    game:setPlayerTargetable(false)
    emitAbilityFeedback(ship, game, string.format("%s: you pass for another ship for %gs, or until you fire",
        fitting.displayName, fitting.ability.duration or 0), { 0.75, 0.55, 1.0 })
    return true
end

--- Silence Engine: every ship near, this one too, sees half as far.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.silence = function(ship, fitting, game)
    local Deception = require("Modules.Constructs.Systems.Deception")
    local lasts = fitting.ability.duration or 8
    local near = shipsWithin(game, Deception.REACH.silence)
    for _, record in ipairs(near) do record.silencedUntil = (game.simTime or 0) + lasts end
    emitAbilityFeedback(ship, game, string.format("Silence Engine: sensors halved for %gs, yours and %d ship%s nearby",
        lasts, #near, #near == 1 and "" or "s"), { 0.75, 0.55, 1.0 })
    return true
end

--- Conjoined Fate: ties the locked target to this ship. Neither can warp.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.conjoinedFate = function(ship, fitting, game)
    local target = game.target
    local record = target and game.npcs and game.npcs:recordOf(target)
    if not record or not game.npcs:isAlive(record) then return false, "lock a ship first" end
    local here = game:shipPosition()
    if not here or game.npcs:distance(record, here) > Units.km(60) then return false, "the target is beyond 60 km" end
    local lasts = fitting.ability.duration or 20
    record.tethered = true
    record._interdictedUntil = Engine:getTime() + lasts
    emitAbilityFeedback(ship, game, string.format("Conjoined Fate: you and %s are tied together for %gs. Neither can warp",
        record.label, lasts), { 1.0, 0.68, 0.35 })
    return true
end

--- Censer Array: burns one Censer Resin to blur the ship's signature.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.censer = function(ship, fitting, game)
    local resin = require("Shared.Registries.Items"):getByName("Censer Resin")
    local hold = require("Modules.Economy.Managers.PlayerCargo"):get()
    if not resin or not hold or hold:remove(resin.id, 1) < 1 then return false, "needs 1 Censer Resin in the hold" end
    emitAbilityFeedback(ship, game, string.format("Censer lit: seen from %d%% less far for %gs",
        math.floor((fitting.ability.magnitude or 0) * 100 + 0.5), fitting.ability.duration or 0), { 0.95, 0.80, 0.40 })
    return true
end

--- Vesper Bell: names every ship in reach, hiding or not, and is heard by all
--- of them. The bell can't be rung from under a cloak.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.vesperBell = function(ship, fitting, game)
    local here = game:shipPosition()
    if not here then return false, "Cannot determine ship position." end
    if game.cloak and game.cloak.active then game:setCloak(false) end
    local SignalTracker = require("Modules.Sensors.SignalTracker")
    local near = shipsWithin(game, require("Modules.Constructs.Systems.Deception").REACH.bell)
    local heard = 0
    for _, record in ipairs(near) do
        record.namedUntil = (game.simTime or 0) + (fitting.ability.magnitude or 60)
        if SignalTracker:alert(game, record, here) then heard = heard + 1 end
    end
    emitAbilityFeedback(ship, game, string.format("Vesper Bell: %d ship%s revealed. %d hostile ship%s heard it",
        #near, #near == 1 and "" or "s", heard, heard == 1 and "" or "s"), { 0.95, 0.80, 0.40 })
    return true
end

--- One batch in a Cutting Still: what goes in, and what comes out.
local STILL = { remnant = 3, slag = 3, cut = 4 }
--- One batch in a Nidhogg's still, and how much more it makes beside a rift.
local ROOT_STILL = { remnant = 3, stillwater = 6, refined = 2, rift = 1.5 }

--- Cutting Still: Raw Remnant and slag from the hold into Cut Remnant. A
--- batch goes wrong `magnitude` of the time, in one of three ways as likely
--- as each other: it curdles, it burns the hull, or it burns more remnant.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.cuttingStill = function(ship, fitting, game)
    local Items = require("Shared.Registries.Items")
    local hold = require("Modules.Economy.Managers.PlayerCargo"):get()
    local raw, slag, cut = Items:getByName("Raw Remnant"), Items:getByName("Anodized Slag"), Items:getByName("Cut Remnant")
    if not hold or not raw or not slag or not cut then return false, "no cargo hold" end
    if hold:count(raw.id) < STILL.remnant or hold:count(slag.id) < STILL.slag then
        return false, string.format("needs %d Raw Remnant and %d Anodized Slag in the hold", STILL.remnant, STILL.slag)
    end
    hold:remove(raw.id, STILL.remnant)
    hold:remove(slag.id, STILL.slag)
    local roll, wrong = math.random(), fitting.ability.magnitude or 0
    if roll >= wrong then
        hold:add(cut.id, STILL.cut)
        emitAbilityFeedback(ship, game, string.format("Cutting Still: %d Cut Remnant", STILL.cut), { 0.95, 0.80, 0.40 })
        return true
    end
    local health = ship:get(CoreComponents.Health)
    ---@type string
    local message
    if roll < wrong / 3 then
        message = "Cutting Still: the batch curdled. Nothing to show for it"
    elseif roll < wrong * 2 / 3 and health then
        -- (it scorches, but never finishes a ship off)
        local current = health:getCurrentHealth()
        local burned = math.max(0, math.min(current - 1, health:getMaxHealth() * 0.12))
        health:setCurrentHealth(current - burned)
        message = string.format("Cutting Still: fire on board. -%d hull, batch lost", math.floor(burned + 0.5))
    else
        local more = hold:remove(raw.id, math.min(STILL.remnant, hold:count(raw.id)))
        message = string.format("Cutting Still: fire in the hold. %d Raw Remnant lost", STILL.remnant + more)
    end
    emitAbilityFeedback(ship, game, message, { 1.0, 0.45, 0.45 })
    return true
end

--- Roc: sends the fighters out of its bays, or calls them back.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.launchBays = function(ship, fitting, game)
    local said, problem = require("Modules.Constructs.Managers.CarrierBays").toggle(game, math.floor(fitting.ability.magnitude or 2))
    if not said then return false, problem end
    emitAbilityFeedback(ship, game, said, { 1.0, 0.82, 0.45 })
    return true
end

--- Nidhogg: washes the raw remnant aboard as it flies. Gravity spoils it, and
--- the tear itself does half the work.
---@param ship Entity
---@param fitting FittingDefinition
---@param game Meridian
---@return boolean, string|nil
HANDLERS.riftRefine = function(ship, fitting, game)
    local Items = require("Shared.Registries.Items")
    local hold = require("Modules.Economy.Managers.PlayerCargo"):get()
    local raw, water, refined = Items:getByName("Raw Remnant"), Items:getByName("Stillwater"), Items:getByName("Refined Remnant")
    local pos = game:shipPosition()
    if not hold or not pos or not raw or not water or not refined then return false, "no cargo hold" end
    if require("Modules.Physics.Systems.GravityWellSystem"):depthAt(pos) > 0 then
        return false, "gravity spoils it: fly clear of the well"
    end
    ---@type integer
    local batches = math.floor(math.min(fitting.ability.magnitude or 4, hold:count(raw.id) / ROOT_STILL.remnant,
        hold:count(water.id) / ROOT_STILL.stillwater))
    if batches < 1 then
        return false, string.format("needs %d Raw Remnant and %d Stillwater in the hold", ROOT_STILL.remnant, ROOT_STILL.stillwater)
    end
    local beside = require("Modules.Exploration.Managers.Rifts").at(pos) ~= nil
    local made = math.floor(batches * ROOT_STILL.refined * (beside and ROOT_STILL.rift or 1))
    hold:remove(raw.id, batches * ROOT_STILL.remnant)
    hold:remove(water.id, batches * ROOT_STILL.stillwater)
    hold:add(refined.id, made)
    emitAbilityFeedback(ship, game, string.format("%s: %d Refined Remnant%s", fitting.displayName, made,
        beside and ", the rift helping" or ""), { 0.85, 0.55, 1.0 })
    return true
end

------------------------------------------------------------------------------
-- Driving them
------------------------------------------------------------------------------

--- FeedbackCue event emitted when each active ability fires.
---@type table<string, string>
local ABILITY_CUES = {
    shieldBoost     = "ability_shield_boost",
    afterburner     = "ability_afterburner",
    repairPulse     = "ability_repair_pulse",
    surveyScan      = "ability_survey_scan",
    chaff           = "ability_chaff",
    gravTether      = "ability_grav_tether",
    fireControl     = "ability_fire_control",
    weaponOverclock = "ability_weapon_overclock",
    damageBarrier   = "ability_damage_barrier",
    gravField       = "ability_grav_field",
    repairDrone     = "ability_repair_drone",
    interdictPulse  = "ability_interdict_pulse",
    cloakField      = "ability_cloak_field",
    onboardRefine   = "ability_onboard_refine",
    riftRefine      = "ability_onboard_refine",
    launchBays      = "ability_repair_drone",
    barrowAnchor    = "ability_damage_barrier",
    bloodprice      = "ability_weapon_overclock",
    balefulEye      = "ability_grav_tether",
    overdueClock    = "ability_shield_boost",
    foundryHeart    = "ability_onboard_refine",
    falseFace       = "ability_cloak_field",
    wail            = "ability_interdict_pulse",
    mend            = "ability_repair_drone",
    silence         = "ability_interdict_pulse",
    conjoinedFate   = "ability_grav_tether",
    censer          = "ability_chaff",
    vesperBell      = "ability_survey_scan",
    cuttingStill    = "ability_onboard_refine",
}

AbilitySystem.CUES = ABILITY_CUES

--- Fire an ability, if one is fitted for it (or supplied via `fittingOverride`
--- for NPCs) and it is not cooling down.
---@param ship Entity
---@param abilityKey string
---@param game Meridian|nil the game state (for messages and for what it knows)
---@param fittingOverride? AbilityFittingLike
---@return boolean fired, string|nil reason
function AbilitySystem:trigger(ship, abilityKey, game, fittingOverride)
    if not ship or not ship:isValid() then return false, "no ship" end
    local loadout = ship:get(ConstructComponents.Loadout)
    ---@type AbilityFittingLike|nil
    local fitting = (loadout and loadout:findAbility(abilityKey)) or fittingOverride
    if not fitting or not fitting.ability then return false, "nothing fitted for that" end

    local entry = self:slot(ship, abilityKey)
    if entry.timer > 0 then
        return false, string.format("%s: %.0fs", fitting.displayName or abilityKey, entry.timer)
    end
    local handler = HANDLERS[abilityKey]
    if not handler then return false, "This module cannot be activated." end

    local fired, reason = handler(ship, fitting, game)
    if not fired then return false, reason end
    entry.timer = fitting.ability.cooldown or 0
    entry.active = fitting.ability.duration or 0
    local cue = ABILITY_CUES[abilityKey]
    local playerShip = (game and game.playerShip) or (Meridian and Meridian.playerShip)
    if cue and (playerShip == nil or ship == playerShip) then
        FeedbackCue.emit(cue)
    end
    return true
end

--- Keep an effect another ship put on this one running for `seconds`, after
--- which it ends as the ship's own would.
---@param ship Entity
---@param abilityKey string
---@param seconds number
function AbilitySystem:hold(ship, abilityKey, seconds)
    local entry = self:slot(ship, abilityKey)
    entry.active = math.max(entry.active, seconds)
end

--- End a running effect early. Its cooldown goes on.
---@param ship Entity
---@param abilityKey string
function AbilitySystem:stop(ship, abilityKey)
    local entry = self:slot(ship, abilityKey)
    if entry.active <= 0 then return end
    entry.active = 0
    self:expire(ship, abilityKey)
end

--- Cooldowns tick down, and effects that run for a while end.
---@param ship Entity|nil
---@param dt number
function AbilitySystem:update(ship, dt)
    local shipKey = shipStateKey(ship)
    if shipKey == nil then return end
    if not ship or not ship:isValid() then
        self.state[shipKey] = nil
        self._npcNotifyAt[shipKey] = nil
        return
    end
    local slots = self.state[shipKey]
    if not slots then return end
    for key, entry in pairs(slots) do
        if entry.timer > 0 then entry.timer = math.max(0, entry.timer - dt) end
        if entry.active > 0 then
            entry.active = math.max(0, entry.active - dt)
            if entry.active == 0 then self:expire(ship, key) end
        end
    end
end

--- An effect that was running has run out.
---@param ship Entity
---@param abilityKey string
function AbilitySystem:expire(ship, abilityKey)
    if ship and ship:isValid() then
        if abilityKey == "conjoinedFate" and Meridian and Meridian.npcs then
            for _, record in ipairs(Meridian.npcs.records) do record.tethered = nil end
        elseif abilityKey == "falseFace" and Meridian then
            Meridian:setPlayerTargetable(not Meridian:unseen())
        end
        local flight = ship:get(ConstructComponents.ShipFlightControl)
        if flight then
            if abilityKey == "afterburner" then
                flight.abilityThrustScale = nil
            elseif abilityKey == "chaff" then
                flight.chaffStrength = nil
            elseif abilityKey == "fireControl" then
                flight.fireControlTrack = nil
                flight.fireControlRange = nil
            elseif abilityKey == "weaponOverclock" then
                flight.weaponOverclockDmg = nil
            elseif abilityKey == "damageBarrier" then
                flight.damageBarrierMult = nil
            elseif abilityKey == "barrowAnchor" then
                flight.rooted = nil
            end
        end
    end
end

--- What a module is doing now, for the HUD: `{ fitting, slot, ready,
--- cooldown, remaining, active }`, in slot order.
---@param ship Entity
---@return { fitting: FittingDefinition, slot: integer, key: string, cooldown: number, remaining: number, active: number, ready: boolean }[]
function AbilitySystem:status(ship)
    ---@type { fitting: FittingDefinition, slot: integer, key: string, cooldown: number, remaining: number, active: number, ready: boolean }[]
    local rows = {}
    local loadout = ship and ship:isValid() and ship:get(ConstructComponents.Loadout)
    if not loadout then return rows end
    local shipKey = shipStateKey(ship)
    local slots = shipKey ~= nil and self.state[shipKey] or nil
    for _, row in ipairs(loadout:listAbilities()) do
        local ability = row.fitting.ability
        local key = ability and ability.key or ""
        local entry = (slots and slots[key]) or { timer = 0, active = 0 }
        rows[#rows + 1] = {
            fitting = row.fitting,
            slot = row.slot,
            key = key,
            cooldown = ability and ability.cooldown or 0,
            remaining = entry.timer,
            active = entry.active,
            ready = entry.timer <= 0,
        }
    end
    return rows
end

--- Status of one active fitting on a ship, without allocating tables.
---@param ship Entity|nil
---@param def FittingDefinition
---@return boolean ready, number cooldown, number remaining, number active
function AbilitySystem:fittingStatus(ship, def)
    if not ship or not ship:isValid() or not def:isActive() then return true, 0, 0, 0 end
    local ability = def.ability
    local cooldown = ability and ability.cooldown or 0
    local key = ability and ability.key or ""
    local shipKey = shipStateKey(ship)
    local slots = shipKey ~= nil and self.state[shipKey] or nil
    local entry = slots and slots[key] or nil
    if not entry then
        return true, cooldown, 0, 0
    end
    local remaining = entry.timer
    return remaining <= 0, cooldown, remaining, entry.active
end

return AbilitySystem
