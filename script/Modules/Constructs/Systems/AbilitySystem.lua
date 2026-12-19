local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")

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
---@class AbilitySystem
local AbilitySystem = {}

--- ability key -> { timer = seconds left of cooldown, active = seconds left of effect }
---@private
AbilitySystem.state = {}

--- A new game, or a new ship: nothing is cooling down.
function AbilitySystem:reset()
    self.state = {}
end

--- An ability's timers, made on first use.
---@private
---@param key string
---@return { timer: number, active: number }
function AbilitySystem:slot(key)
    local entry = self.state[key]
    if not entry then
        entry = { timer = 0, active = 0 }
        self.state[key] = entry
    end
    return entry
end

------------------------------------------------------------------------------
-- What the abilities do
------------------------------------------------------------------------------

--- Each handler: fire the thing, and say whether it fired.
---@type table<string, fun(ship: Entity, fitting: FittingDefinition, game: table): boolean, string|nil>
local HANDLERS = {}

--- Shield booster: puts a share of the shield's maximum straight back.
HANDLERS.shieldBoost = function(ship, fitting, game)
    local defense = ship:get(ConstructComponents.Defense)
    if not defense then return false, "no shields to boost" end
    local maximum = defense:getMaxShield()
    local current = defense:getCurrentShield()
    if current >= maximum then return false, "the shield is already full" end
    local restored = math.min(maximum - current, maximum * (fitting.ability.magnitude or 0.5))
    defense:setCurrentShield(current + restored)
    game:logMessage(string.format("Shield booster: +%d shield", math.floor(restored)), { 0.6, 0.9, 1.0 })
    return true
end

--- Wyrmfire Burner: a hard burn for a few seconds. The thrust multiplier is
--- written onto the flight control and taken off again when it runs out.
HANDLERS.afterburner = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "nothing to burn with" end
    flight.abilityThrustScale = fitting.ability.magnitude or 2.0
    game:logMessage(string.format("Wyrmfire Burner: %g× thrust for %gs",
        flight.abilityThrustScale, fitting.ability.duration or 5), { 0.6, 0.9, 1.0 })
    return true
end

--- Hull repair pulse: welds back a share of the hull. The free counterpart
--- to paying a station for it.
HANDLERS.repairPulse = function(ship, fitting, game)
    local health = ship:get(CoreComponents.Health)
    if not health then return false, "no hull to weld" end
    local maximum = health:getMaxHealth()
    local current = health:getCurrentHealth()
    if current >= maximum then return false, "the hull needs no repair" end
    local repaired = math.min(maximum - current, maximum * (fitting.ability.magnitude or 0.2))
    health:setCurrentHealth(current + repaired)
    game:logMessage(string.format("Repair pulse: +%d hull", math.floor(repaired)), { 0.6, 0.9, 1.0 })
    return true
end

--- Survey scanner: reads the rock in reach, and says what is in it. It reads
--- further than the laser cuts, and what it reads stays known.
HANDLERS.surveyScan = function(_ship, fitting, game)
    local reach = fitting.ability.magnitude or 2.5
    local info = game.mineableRock and game:mineableRock(true, reach) or nil
    if not info then return false, "nothing in scanner range" end
    local AsteroidOre = require("Shared.Helpers.AsteroidOre")
    if game.markSurveyed then game:markSurveyed(info) end
    if info.moon then require("Modules.Progression.Academy"):note("moonSurvey", 1) end
    local found = info.lance and string.format("%s ×%d (%s)", info.rock.item, math.floor(info.rock.yield), info.lance)
        or AsteroidOre.describeEntity(info.entity)
    game:notify(string.format("Survey: %s", found),
        { 0.5, 1.0, 0.7 })
    return true
end

--- Mirage Shroud: floods enemy targeting sensors for a short window, cutting
--- incoming turret and missile accuracy via `TurretHitModel`.
HANDLERS.chaff = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "no ship flight control" end
    local mag = fitting.ability.magnitude or 0.55
    flight.chaffStrength = mag
    game:logMessage(string.format("Mirage Shroud deployed: -%d%% incoming accuracy for %gs",
        math.floor(mag * 100 + 0.5), fitting.ability.duration or 6), { 0.55, 0.92, 1.0 })
    return true
end

--- Maelstrom Anchor: slows the locked target's thrust so heavy guns can track
--- fast orbiters.
---@param _ship Entity
---@param fitting FittingDefinition
---@param game table
---@return boolean, string|nil
HANDLERS.gravTether = function(_ship, fitting, game)
    local target = game and game.target
    if not target or not target:isValid() then return false, "lock a target first" end
    local tgtFlight = target:get(ConstructComponents.ShipFlightControl)
    if not tgtFlight then return false, "target has no flight drive" end
    local slow = fitting.ability.magnitude or 0.50
    local dur = fitting.ability.duration or 8
    tgtFlight.gravTetherScale = math.max(0.25, 1.0 - slow)
    tgtFlight.gravTetherUntil = Engine:getTime() + dur
    game:logMessage(string.format("Maelstrom Anchor locked: -%d%% target thrust for %gs",
        math.floor(slow * 100 + 0.5), dur), { 0.45, 0.85, 1.0 })
    return true
end

--- Aether Sightline: boosts turret tracking and optimal range for a burst window.
---@param ship Entity
---@param fitting FittingDefinition
---@param game table
---@return boolean, string|nil
HANDLERS.fireControl = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "no ship flight control" end
    local boost = fitting.ability.magnitude or 0.45
    flight.fireControlTrack = 1.0 + boost
    flight.fireControlRange = 1.0 + boost * 0.55
    game:logMessage(string.format("Aether Sightline active: +%d%% tracking for %gs",
        math.floor(boost * 100 + 0.5), fitting.ability.duration or 8), { 0.55, 0.95, 0.85 })
    return true
end

--- Fury Conduit: surges weapon damage for a decisive burst window.
---@param ship Entity
---@param fitting FittingDefinition
---@param game table
---@return boolean, string|nil
HANDLERS.weaponOverclock = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "no ship flight control" end
    local boost = fitting.ability.magnitude or 0.35
    flight.weaponOverclockDmg = 1.0 + boost
    game:logMessage(string.format("Fury Conduit engaged: +%d%% weapon damage for %gs",
        math.floor(boost * 100 + 0.5), fitting.ability.duration or 7), { 1.0, 0.72, 0.35 })
    return true
end

--- Aegis Bastion: projects a temporary damage-reduction barrier that cuts all
--- incoming shield and hull damage (ideal for bracing against telegraphed heavy salvos).
---@param ship Entity
---@param fitting FittingDefinition
---@param game table
---@return boolean, string|nil
HANDLERS.damageBarrier = function(ship, fitting, game)
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if not flight then return false, "no ship flight control" end
    local reduction = math.min(0.80, math.max(0.10, fitting.ability.magnitude or 0.60))
    flight.damageBarrierMult = 1.0 - reduction
    game:logMessage(string.format("Aegis Bastion braced: -%d%% incoming damage for %gs",
        math.floor(reduction * 100 + 0.5), fitting.ability.duration or 5), { 0.45, 0.90, 1.0 })
    return true
end

------------------------------------------------------------------------------
-- Driving them
------------------------------------------------------------------------------

--- Fire an ability, if one is fitted for it and it is not cooling down.
---@param ship Entity
---@param abilityKey string
---@param game table the game state (for messages and for what it knows)
---@return boolean fired, string|nil reason
function AbilitySystem:trigger(ship, abilityKey, game)
    if not ship or not ship:isValid() then return false, "no ship" end
    local loadout = ship:get(ConstructComponents.Loadout)
    local fitting = loadout and loadout:findAbility(abilityKey)
    if not fitting then return false, "nothing fitted for that" end

    local entry = self:slot(abilityKey)
    if entry.timer > 0 then
        return false, string.format("%s: %.0fs", fitting.displayName, entry.timer)
    end
    local handler = HANDLERS[abilityKey]
    if not handler then return false, "that module does nothing yet" end

    local fired, reason = handler(ship, fitting, game)
    if not fired then return false, reason end
    entry.timer = fitting.ability.cooldown or 0
    entry.active = fitting.ability.duration or 0
    return true
end

--- Cooldowns tick down, and effects that run for a while end.
---@param ship Entity
---@param dt number
function AbilitySystem:update(ship, dt)
    for key, entry in pairs(self.state) do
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
            end
        end
    end
end

--- What a module is doing now, for the HUD: `{ fitting, slot, ready,
--- cooldown, remaining, active }`, in slot order.
---@param ship Entity
---@return table[]
function AbilitySystem:status(ship)
    local rows = {}
    local loadout = ship and ship:isValid() and ship:get(ConstructComponents.Loadout)
    if not loadout then return rows end
    for _, row in ipairs(loadout:listAbilities()) do
        local key = row.fitting.ability.key
        local entry = self.state[key] or { timer = 0, active = 0 }
        rows[#rows + 1] = {
            fitting = row.fitting,
            slot = row.slot,
            key = key,
            cooldown = row.fitting.ability.cooldown or 0,
            remaining = entry.timer,
            active = entry.active,
            ready = entry.timer <= 0,
        }
    end
    return rows
end

return AbilitySystem
