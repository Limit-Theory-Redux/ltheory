local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local Factions = require("Modules.NPC.Factions")
local Units = require("Shared.Units")

--- What the player's own modules do to who sees whom, who can leave, and who
--- keeps their nerve: the sensor and deception modules, and the two that
--- answer the ship's death.
---
--- Nothing here is stored but what a ship is doing right now. An effect that
--- runs for a while is its ability's own timer (`AbilitySystem:isActive`), so
--- there is one clock for it; what is known of another ship sits on that
--- ship's record and goes with it.
---@class (exact) Deception
---@field REACH { hush: number, silence: number, dread: number, bell: number }
---@field watchIn number seconds to the next look round
---@field escapeIn number|nil seconds until a Deathless Bulkhead throws the ship clear
---@field masked fun(game: Meridian): boolean
---@field signature fun(game: Meridian): number
---@field sensorScale fun(game: Meridian): number
---@field silencedScale fun(record: NpcContact|nil): number
---@field astern fun(game: Meridian, pos: NpcPoint): boolean
---@field hushed fun(game: Meridian|nil, pos: NpcPoint): boolean
---@field tethered fun(game: Meridian): NpcRecord|nil
---@field revealed fun(game: Meridian, record: NpcRecord|nil): boolean
---@field ledger fun(game: Meridian, record: NpcRecord|nil): string[]|nil
---@field update fun(game: Meridian, dt: number)
---@field reset fun()
---@field rearm fun(game: Meridian)
---@field sendHome fun(game: Meridian, dock: StationDock|nil): integer|nil
local Deception = {
    REACH = {
        hush = Units.km(60),
        silence = Units.km(60),
        dread = Units.km(40),
        bell = Units.km(300),
    },
    watchIn = 0,
    escapeIn = nil,
}

--- Deathless Bulkhead: the sliver of hull it keeps, how long the ship holds
--- together before it is thrown clear, and how far.
local SLIVER = 0.04
local HOLD_TOGETHER = 1.5
local THROW = { Units.km(1500), Units.km(2500) }
--- Dread Standard: how much weaker a ship must be, how hurt, and the odds.
local DREAD = { weaker = 0.7, hull = 0.75, chance = 0.45 }
--- How long a ship stays named once a wake or a bell gave it away.
local NAMED_FOR = 90

--- How far round (as a cosine) the blind side of a Cyclops begins.
local BLIND_ASTERN = -0.25

---@return number
local function simTime() return Meridian and Meridian.simTime or 0 end

---@param a NpcPoint
---@param b NpcPoint
---@return number
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@param ship Entity
---@return number shield and hull together, at their fullest
local function toughness(ship)
    local defense = ship:get(ConstructComponents.Defense)
    local health = ship:get(CoreComponents.Health)
    return (defense and defense:getMaxShield() or 0) + (health and health:getMaxHealth() or 0)
end

--- Whether `pos` is behind a hull that can't see behind itself (Cyclops).
---@param game Meridian
---@param pos NpcPoint
---@return boolean
function Deception.astern(game, pos)
    if game:fitStat("blindAft", 0) <= 0 or not game.playerShip then return false end
    local cmp = game.playerShip:get(PhysicsComponents.RigidBody)
    local body = cmp and cmp:getRigidBody()
    if not body then return false end
    local at, ahead = body:getPos(), body:getRot():getForward()
    local away = distance(pos, at)
    if away <= 0.01 then return false end
    return ((pos.x - at.x) * ahead.x + (pos.y - at.y) * ahead.y + (pos.z - at.z) * ahead.z) / away < BLIND_ASTERN
end

--- Whether the ship is broadcasting someone else's name (Falseface Beacon).
---@param game Meridian
---@return boolean
function Deception.masked(game)
    return AbilitySystem:isActive(game.playerShip, "falseFace")
end

--- What the ship's signature is cut to (Censer Array); 1 with nothing burning.
---@param game Meridian
---@return number
function Deception.signature(game)
    if not AbilitySystem:isActive(game.playerShip, "censer") then return 1 end
    local loadout = game.playerShip and game.playerShip:get(ConstructComponents.Loadout)
    local fitted = loadout and loadout:findAbility("censer")
    return 1 - (fitted and fitted.ability and fitted.ability.magnitude or 0)
end

--- How far the ship's own sensors reach, as a share (Silence Engine).
---@param game Meridian
---@return number
function Deception.sensorScale(game)
    return AbilitySystem:isActive(game.playerShip, "silence") and 0.5 or 1
end

--- How far another ship's sensors reach, as a share (Silence Engine).
---@param record NpcContact|nil
---@return number
function Deception.silencedScale(record)
    return record and record.silencedUntil and simTime() < record.silencedUntil and 0.5 or 1
end

--- Whether a Hushbox keeps a distress call at `pos` from getting out.
---@param game Meridian|nil
---@param pos NpcPoint
---@return boolean
function Deception.hushed(game, pos)
    if not game or not game.playerShip or game.docked or game.playerDead or game:fitStat("hush", 0) <= 0 then return false end
    local here = game:shipPosition()
    return here ~= nil and distance(here, pos) <= Deception.REACH.hush
end

--- The ship tied to this one by a Conjoined Fate, while both live.
---@param game Meridian
---@return NpcRecord|nil
function Deception.tethered(game)
    if not AbilitySystem:isActive(game.playerShip, "conjoinedFate") or not game.npcs then return nil end
    for _, record in ipairs(game.npcs.records) do
        if record.tethered and game.npcs:isAlive(record) then return record end
    end
    return nil
end

--- Whether a ship is named on the map however far off it is: it fights in
--- sight of a Crowsight Array, or a wake or a bell gave it away.
---@param game Meridian
---@param record NpcRecord|nil
---@return boolean
function Deception.revealed(game, record)
    if not record then return false end
    if record.namedUntil and simTime() < record.namedUntil then return true end
    return game:fitStat("crowsight", 0) > 0 and game.npcs ~= nil and game.npcs:isFighting(record)
end

--- What a Black Ledger says of a ship; nil without one fitted.
---@param game Meridian
---@param record NpcRecord|nil
---@return string[]|nil
function Deception.ledger(game, record)
    if not record or game:fitStat("ledger", 0) <= 0 then return nil end
    local Manifests = require("Modules.Economy.Managers.Manifests")
    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
    local carried = Manifests.carried(record)
    local economy = Config.game.economy
    local lines = {
        "cargo: " .. (#carried == 0 and "empty" or PlayerWallet.format(math.floor(Manifests.worth(carried)))),
    }
    local contract = require("Modules.Economy.Managers.BountyBoard"):contractOn(record)
    if contract then
        lines[2] = string.format("bounty: %s '%s'", contract.tierName or "?", contract.callsign)
    elseif Factions.isHostile(Factions.here(economy.bountyIssuer), record.faction) then
        lines[2] = "bounty: " .. PlayerWallet.format(economy.bounties[record.role] or economy.defaultBounty)
    else
        lines[2] = "bounty: none"
    end
    return lines
end

--- Warpscent Tracker: the locked ship's wake is followed while it is at warp,
--- and it stays named where it comes out.
---@param game Meridian
---@param here NpcPoint
local function followWakes(game, here)
    local NpcWarp = require("Modules.NPC.Managers.NpcWarp")
    for _, record in ipairs(game.npcs.records) do
        if game.npcs:isAlive(record) and record.body then
            if NpcWarp.isActive(record) then
                if record.wake or game:isTarget(record.entity) then
                    record.wake = true
                    record.namedUntil = simTime() + NAMED_FOR
                end
            elseif record.wake then
                record.wake = nil
                record.namedUntil = simTime() + NAMED_FOR
                local d = distance(record.body:getPos(), here)
                game:logMessage(string.format("Warpscent Tracker: %s came out of warp %s away.", record.label,
                    require("Config.Gen.UniverseScaleConfig"):formatDistance(d)), { 0.55, 0.85, 1.0 })
            end
        end
    end
end

--- Dread Standard: a weaker ship in the fight, once it is hurt, may run. Each
--- is asked once. A bounty target has its own mind (`fleeAt`).
---@param game Meridian
---@param here NpcPoint
local function spreadDread(game, here)
    local ours = toughness(game.playerShip)
    for _, record in ipairs(game.npcs.records) do
        local health = record.entity:isValid() and record.entity:get(CoreComponents.Health)
        if health and not record.dreaded and not record.fleeAt and game.npcs:isAlive(record)
            and Factions.isHostile(record.faction, Factions.Player) and game.npcs:isFighting(record)
            and health:getCurrentHealth() < health:getMaxHealth() * DREAD.hull
            and toughness(record.entity) <= ours * DREAD.weaker
            and distance(record.body:getPos(), here) <= Deception.REACH.dread
        then
            record.dreaded = true
            if game.npcs.rng:getUniform() < DREAD.chance then
                record.fleeAt = 1
                game:logMessage(string.format("%s breaks and runs from your standard.", record.label), { 0.95, 0.80, 0.40 })
            end
        end
    end
end

--- Somewhere in the open: far from here, and out of every gravity well.
---@param game Meridian
---@param here NpcPoint
---@return Position
local function clearSpace(game, here)
    local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
    local rng = game.npcs and game.npcs.rng or RNG.Create(math.floor(simTime()) + 1)
    local spot = Position(here.x, here.y, here.z)
    for _ = 1, 24 do
        local dir, d = rng:getDir3(), rng:getUniformRange(THROW[1], THROW[2])
        spot = Position(here.x + dir.x * d, here.y + dir.y * d * 0.3, here.z + dir.z * d)
        if GravityWellSystem:depthAt(spot) <= 0 then break end
    end
    return spot
end

--- Deathless Bulkhead: armed while it hasn't been spent since the last
--- station; once it has caught a killing blow, the ship is thrown clear.
---@param game Meridian
---@param dt number
local function deathless(game, dt)
    local ship = game.playerShip
    local health = ship and ship:get(CoreComponents.Health)
    if not ship or not health then return end
    local record = require("Modules.Constructs.Managers.PlayerFleet"):active()
    local fitted = game:fitStat("lastStand", 0) > 0
    health:setLastStand(fitted and not (record and record.lastStandSpent) and SLIVER or 0)
    if health:isHeld() and not Deception.escapeIn then
        Deception.escapeIn = HOLD_TOGETHER
        if record then record.lastStandSpent = true end
        game:alert("DEATHLESS BULKHEAD", "The hull held. Warping clear.", { 1.0, 0.75, 0.35 })
    end
    if not Deception.escapeIn then return end
    Deception.escapeIn = Deception.escapeIn - dt
    if Deception.escapeIn > 0 then return end
    Deception.escapeIn = nil
    local here = game:shipPosition()
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if here and body then
        require("Modules.Constructs.Systems.TravelDriveSystem"):reset(ship)
        require("Modules.Constructs.Systems.AutoPilotSystem"):disengage(ship)
        game:clearAllTargets()
        body:setPos(clearSpace(game, here))
        body:setVelocity(Vec3f(0, 0, 0))
        body:setVelocityA(Vec3f(0, 0, 0))
        game:startArrivalGrace()
    end
    health:release()
    game:notify("Clear of the fight. The bulkhead is spent until you dock.", { 1.0, 0.75, 0.35 })
end

--- Every step in flight.
---@param game Meridian
---@param dt number
function Deception.update(game, dt)
    local ship = game.playerShip
    if not ship or not ship:isValid() then return end
    deathless(game, dt)
    if not game.npcs or game.docked then return end
    -- Someone else's name is no good to a ship that is shooting
    if Deception.masked(game) and game.playerBattery and game.playerBattery:isFiring() then
        AbilitySystem:stop(ship, "falseFace")
        game:notify("Your guns gave you away: the false name is dropped.", { 1.0, 0.75, 0.35 })
    end
    Deception.watchIn = Deception.watchIn - dt
    if Deception.watchIn > 0 then return end
    Deception.watchIn = 1
    local here = game:shipPosition()
    if not here then return end
    if game:fitStat("warpscent", 0) > 0 then followWakes(game, here) end
    if game:fitStat("dread", 0) > 0 then spreadDread(game, here) end
    if game:fitStat("crowsight", 0) > 0 then
        local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
        for _, site in ipairs(SalvageSites.sites) do
            if not site.discovered then SalvageSites:discoverSite(site, game, true) end
        end
    end
end

--- A new world: nothing half done carries over.
function Deception.reset()
    Deception.watchIn, Deception.escapeIn = 0, nil
end

--- Docked: the bulkhead is set again.
---@param game Meridian
function Deception.rearm(game)
    Deception.escapeIn = nil
    if game.playerShip then
        AbilitySystem:stop(game.playerShip, "falseFace")
        local health = game.playerShip:get(CoreComponents.Health)
        if health then health:release() end
    end
    local record = require("Modules.Constructs.Managers.PlayerFleet"):active()
    if record and record.lastStandSpent then
        record.lastStandSpent = nil
        if game:fitStat("lastStand", 0) > 0 then
            game:logMessage("Your Deathless Bulkhead has been set again.", { 0.6, 0.9, 1.0 })
        end
    end
end

--- Dead Man's Covenant: a share of every stack aboard goes to storage at the
--- station the pilot comes back to. The rest is scuttled with the hold.
---@param game Meridian
---@param dock StationDock|nil
---@return integer|nil units sent home; nil with no covenant signed
function Deception.sendHome(game, dock)
    local share = game:fitStat("covenant", 0)
    if share <= 0 or not dock or not dock.key then return nil end
    local store = require("Modules.Economy.Managers.PlayerFactories"):hangar(dock.key)
    local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
    local hold = PlayerCargo:get()
    if not hold then return nil end
    local sent = 0
    for _, entry in ipairs(PlayerCargo:list()) do
        local units = math.floor((entry.units or 0) * share + 0.5)
        -- Stolen goods arrive just as hot
        if entry.item and units > 0 then sent = sent + hold:moveTo(store, entry.item.id, units, simTime()) end
    end
    return sent
end

return Deception
