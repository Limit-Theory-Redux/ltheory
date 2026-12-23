--[[----------------------------------------------------------------------------
  test-npc-combat-and-bounties: headless LuaJIT domain test suite exercising:
    1. Modules.NPC.Actions.Attack: orbit doctrine selection (small brawler vs
       medium skirmisher vs heavy broadside/standoff), telegraphed heavy salvo
       warning/overclock/expiry cycle, leash breakoff, and dead-target exit.
    2. Modules.Economy.Managers.BountyBoard: tier config & labels, offer
       posting & acceptance, kill voucher creation & cashing (credits, standing,
       commendations), nemesis escalation on escape/player loss, and snapshot/
       restore round-trip.
    3. Modules.NPC.Systems.NpcSystem: ship record lifecycle transitions
       (registration, visibility/cloaking, alive -> dead wreck timer ->
       removal, leaving via gate -> escaped/removed, and clear()).
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-npc%-combat%-and%-bounties%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
local env = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })

local HeadlessEnv = require("lib.headless_env")
local Registry = env.Registry
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = env.PhysicsComponents

-- Preload light ArmedShipBuilder and Planets stubs so NpcSystem runs cleanly headless
HeadlessEnv.setPreload("Modules.Constructs.Managers.ArmedShipBuilder", function()
    return {
        destroy = function() end,
    }
end)
HeadlessEnv.setPreload("Modules.CelestialObjects.Managers.Planets", function()
    return {
        update = function() end,
    }
end)

local Attack = require("Modules.NPC.Actions.Attack")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local NpcSystem = require("Modules.NPC.Systems.NpcSystem")
local NpcComponents = require("Modules.NPC.Components")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Reputation = require("Modules.NPC.Reputation")
local Factions = require("Modules.NPC.Factions")
local Polities = require("Modules.NPC.Polities")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

---@param ship Entity
---@param faction string
---@param role string
---@param label string
---@return NpcRecord
local function makeNpcRecord(ship, faction, role, label)
    local pilot = NpcComponents.Pilot(role, Config.game.npc.roles[role] or {
        maxSpeed = 1.0, accel = 0.5, turnRate = 1.0, sensorRange = 20.0,
    })
    local rbComp = assert(ship:get(PhysicsComponents.RigidBody))
    ---@type RigidBody
    local rb = rbComp:getRigidBody()
    local health = assert(ship:get(CoreComponents.Health))
    local defense = assert(ship:get(ConstructComponents.Defense))
    local stubHandle = { entity = ship }
    ---@cast stubHandle ConstructHandle
    local stubLabel = { entity = ship, label = label }
    ---@cast stubLabel WorldLabel
    ---@type NpcRecord
    local rec = {
        faction = faction,
        role = role,
        toughness = health:getMaxHealth() + defense:getMaxShield(),
        handle = stubHandle,
        entity = ship,
        body = rb,
        pilot = pilot,
        battery = nil,
        cargo = { count = 0, capacity = 20 },
        label = label,
        labelEntry = stubLabel,
    }
    return rec
end

--------------------------------------------------------------------------------
-- 1. Attack action: orbit doctrines, telegraphed heavy salvos, leash breakoff
--------------------------------------------------------------------------------
print("Test 1: Attack orbit doctrine selection and telegraphed heavy salvos")
do
    local playerShip = env.makeMockShip({
        name = "PlayerTarget",
        pos = { x = 0, y = 0, z = 0 },
        team = Factions.Player,
        sizeClass = "medium",
        health = 1000,
        shield = 500,
    })
    local game = env.makeMockGame({ playerShip = playerShip, seed = 301 })
    HeadlessEnv.setGlobal("Meridian", game)

    local npcs = NpcSystem(game --[[@as Meridian]])
    npcs.rng = RNG.Create(301)
    npcs:setPlayer(playerShip)

    -- Small brawler vs Medium skirmisher vs Heavy cruiser doctrines
    local smallShip = env.makeMockShip({
        name = "SmallRaider", pos = { x = 3, y = 0, z = 0 }, team = Factions.Pirate, sizeClass = "small",
    })
    local medShip = env.makeMockShip({
        name = "MedSkirmisher", pos = { x = 4, y = 0, z = 0 }, team = Factions.Pirate, sizeClass = "medium",
    })
    local heavyShip = env.makeMockShip({
        name = "HeavyCruiser", pos = { x = 5, y = 0, z = 0 }, team = Factions.Pirate, sizeClass = "large",
    })

    local recSmall = makeNpcRecord(smallShip, Factions.Pirate, "pirate", "Small Raider")
    local recMed = makeNpcRecord(medShip, Factions.Pirate, "pirate", "Med Skirmisher")
    local recHeavy = makeNpcRecord(heavyShip, Factions.Pirate, "pirate", "Heavy Dread")

    ---@class (exact) HeadlessAttackAction : NpcAction
    ---@field orbitRadius number
    ---@field isHeavy boolean
    ---@field started boolean
    ---@field volleyCd number
    ---@field volleyCharge number
    ---@field volleyActive number
    ---@field onStart fun(self: HeadlessAttackAction, rec: NpcRecord, npcs: NpcSystem)
    ---@field onUpdate fun(self: HeadlessAttackAction, rec: NpcRecord, npcs: NpcSystem, dt: number)

    local atkSmall = Attack(playerShip) --[[@as HeadlessAttackAction]]
    atkSmall:onStart(recSmall, npcs)
    local atkMed = Attack(playerShip) --[[@as HeadlessAttackAction]]
    atkMed:onStart(recMed, npcs)
    local atkHeavy = Attack(playerShip) --[[@as HeadlessAttackAction]]
    atkHeavy:onStart(recHeavy, npcs)

    check(atkSmall.orbitRadius < atkMed.orbitRadius and atkMed.orbitRadius < atkHeavy.orbitRadius,
        string.format("orbit radii scale with hull size (S=%.2f < M=%.2f < L=%.2f)",
            atkSmall.orbitRadius, atkMed.orbitRadius, atkHeavy.orbitRadius))
    check(not atkSmall.isHeavy and not atkMed.isHeavy and atkHeavy.isHeavy,
        "only heavy/capital ships enable heavy salvo doctrine")

    -- Trigger telegraphed heavy salvo lifecycle: cooldown -> 2.5s charge -> 3.0s active overclock -> clear
    recHeavy.pilot:pushAction(atkHeavy)
    atkHeavy.started = true
    atkHeavy.volleyCd = 0.2

    atkHeavy:onUpdate(recHeavy, npcs, 0.3)
    check(atkHeavy.volleyCharge > 0 and #game.messages >= 1,
        "heavy ship telegraphs salvo warning when volleyCd reaches 0")

    local heavyFlight = assert(heavyShip:get(ConstructComponents.ShipFlightControl))
    check(heavyFlight.weaponOverclockDmg == nil, "weaponOverclockDmg is nil while salvo is charging")

    -- Step through 2.5s charge window
    for _ = 1, 6 do
        atkHeavy:onUpdate(recHeavy, npcs, 0.5)
    end
    check(atkHeavy.volleyActive > 0 and heavyFlight.weaponOverclockDmg == 1.65,
        "telegraphed salvo activates weaponOverclockDmg = 1.65 after charge")

    -- Step through 3.0s active window
    for _ = 1, 7 do
        atkHeavy:onUpdate(recHeavy, npcs, 0.5)
    end
    check(atkHeavy.volleyActive <= 0 and heavyFlight.weaponOverclockDmg == nil,
        "heavy salvo clears weaponOverclockDmg after active duration expires")

    -- Leash breakoff when beyond leash distance
    local anchorShip = env.makeMockShip({ name = "LeashAnchor", pos = { x = 100, y = 0, z = 0 } })
    local leashedAtk = Attack(playerShip, { entity = anchorShip, distance = 5.0 }) --[[@as HeadlessAttackAction]]
    recSmall.pilot:pushAction(leashedAtk)
    leashedAtk:onStart(recSmall, npcs)
    leashedAtk:onUpdate(recSmall, npcs, 0.1)
    check(recSmall.pilot:isIdle(), "Attack finishes immediately when ship exceeds leash distance")

    -- Dead target finishes Attack
    local deadTarget = env.makeMockShip({ name = "DeadTarget", pos = { x = 2, y = 0, z = 0 }, health = 100 })
    assert(deadTarget:get(CoreComponents.Health)):setCurrentHealth(0)
    local deadAtk = Attack(deadTarget) --[[@as HeadlessAttackAction]]
    recMed.pilot:pushAction(deadAtk)
    deadAtk:onStart(recMed, npcs)
    deadAtk:onUpdate(recMed, npcs, 0.1)
    check(recMed.pilot:isIdle(), "Attack finishes when target is dead")

    HeadlessEnv.setGlobal("Meridian", nil)
    for _, e in ipairs({ playerShip, smallShip, medShip, heavyShip, anchorShip, deadTarget }) do
        Registry:destroyEntity(e, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- 2. BountyBoard: tier generation, offers, voucher cashing, nemesis escalation
--------------------------------------------------------------------------------
print("Test 2: BountyBoard tier generation, voucher cashing, and nemesis escalation")
do
    local galaxy = GalaxyGenerator:generate(
        404,
        { position = Position(0, 0, 0), name = "BountyHome" },
        ScaleConfig.universe,
        Config.game.galaxy
    )
    Polities:generate(galaxy, 404, 1, 1)

    PlayerWallet:reset()
    Reputation:reset()
    BountyBoard:reset()

    local t1 = BountyBoard.tier(1)
    local t5 = BountyBoard.tier(5)
    check(t1 ~= nil and t5 ~= nil and t5.credits > t1.credits,
        string.format("higher bounty tiers pay more credits (T5 %d > T1 %d)", t5.credits, t1.credits))
    check(type(BountyBoard.shipClass(3)) == "string" and #BountyBoard.shipClass(3) > 0,
        "BountyBoard.shipClass returns hull label")
    check(type(BountyBoard.escortSummary(5)) == "string",
        "BountyBoard.escortSummary formats escort composition")

    local game = env.makeMockGame({ seed = 404, currentSystemId = 1 })
    ---@type NpcRecord|nil
    local spawnedTarget = nil
    rawset(game, "galaxy", galaxy)
    rawset(game, "currentHostility", function() return nil, 3 end)
    rawset(game, "areaOf", function() return "Outer Belt" end)
    rawset(game, "npcs", {
        places = { stations = { Position(0, 0, 0) }, gates = {}, pointsOfInterest = { Position(20, 0, 0) } },
        startingSpot = function() return { x = 20, y = 0, z = 0 } end,
    })
    ---@param _ HeadlessMockGame
    ---@param offer { callsign: string }
    ---@return NpcRecord
    rawset(game, "spawnBountyTarget", function(_, offer)
        local targetShip = env.makeMockShip({
            name = "Bounty_" .. offer.callsign,
            pos = { x = 20, y = 0, z = 0 },
            team = Factions.Pirate,
        })
        spawnedTarget = makeNpcRecord(targetShip, Factions.Pirate, "pirate", offer.callsign)
        return spawnedTarget
    end)

    -- Post offer, accept it, claim kill voucher, and cash in
    local offer = BountyBoard:post(game --[[@as Meridian]], 2, "Red Kestrel", nil, 1)
    check(offer ~= nil and #BountyBoard.offers == 1, "BountyBoard:post adds offer with dossier")
    check(offer ~= nil and offer.offense ~= nil and offer.clanName ~= nil,
        "BountyBoard.buildDossier attaches offense and clanName")

    local accOk = BountyBoard:accept(assert(offer), game --[[@as Meridian]])
    check(accOk and #BountyBoard.contracts == 1 and #BountyBoard.offers == 0,
        "BountyBoard:accept moves offer to active contracts and spawns target")

    local claimedContract, voucher = BountyBoard:claim(assert(spawnedTarget))
    check(claimedContract ~= nil and voucher ~= nil, "BountyBoard:claim awards voucher on target kill")
    local vCount, vCreds, vComm = BountyBoard:voucherTotal()
    check(vCount == 1 and vCreds == BountyBoard.tier(2).credits and vComm == BountyBoard.tier(2).commendations,
        "voucherTotal matches tier reward bundle")

    local beforeCreds = PlayerWallet:get()
    local paid = BountyBoard:cash()
    check(paid ~= nil and paid.count == 1 and paid.credits == vCreds,
        "BountyBoard:cash pays out all held vouchers")
    check(PlayerWallet:get() == beforeCreds + vCreds,
        "PlayerWallet credited with cashed bounty voucher")
    check(#BountyBoard.vouchers == 0 and BountyBoard.commendations == vComm,
        "vouchers cleared and commendations incremented on cash-in")
    check(BountyBoard:cash() == nil, "BountyBoard:cash returns nil when no vouchers remain")

    -- Nemesis escalation on escape and player defeat
    local escOffer = BountyBoard:post(game --[[@as Meridian]], 2, "Grim Viper", nil, 1)
    check(escOffer ~= nil, "posted second offer for nemesis test")
    if escOffer then
        local nem1 = BountyBoard:promote(escOffer, "escaped")
        check(nem1.tier == 3 and nem1.escapes == 1 and nem1.wins == 0,
            "promote('escaped') escalates nemesis tier from 2 to 3")
        local nem2 = BountyBoard:promote(escOffer, "won")
        check(nem2.tier == 4 and nem2.escapes == 1 and nem2.wins == 1,
            "promote('won') escalates nemesis tier again and tracks wins")
        local top = BountyBoard:topNemesis()
        check(top ~= nil and top.callsign == "Grim Viper" and top.tier == 4,
            "topNemesis returns highest-tier nemesis")
    end

    -- Snapshot / restore round-trip
    local snap = BountyBoard:snapshot()
    BountyBoard:reset()
    check(BountyBoard.kills == 0 and BountyBoard:topNemesis() == nil, "BountyBoard:reset clears state")
    BountyBoard:restore(snap)
    check(BountyBoard.kills == 1 and BountyBoard.commendations == vComm,
        "BountyBoard:restore recovers kills and commendations")
    local restoredTop = BountyBoard:topNemesis()
    check(restoredTop ~= nil and restoredTop.callsign == "Grim Viper" and restoredTop.tier == 4,
        "BountyBoard:restore recovers nemesis roster")

    -- Fleeing bounty target preserves damaged hull across gate jump teardown
    local neighbours = BountyBoard.neighbours(galaxy, 1)
    local destId = neighbours[1]
    check(destId ~= nil, "system 1 has a neighbouring system for gate-chase test")
    if destId then
        local chaseOffer = BountyBoard:post(game --[[@as Meridian]], 2, "Iron Jackal", nil, 1)
        check(chaseOffer ~= nil, "posted offer for gate-chase hull preservation test")
        if chaseOffer then
            local chaseOk = BountyBoard:accept(chaseOffer, game --[[@as Meridian]])
            local fleeRec = chaseOffer.record
            check(chaseOk and fleeRec ~= nil, "accepted gate-chase bounty and spawned target")
            if fleeRec then
                rawset(game, "labeledEntities", {})
                rawset(game, "constructManager", {
                    ---@param _ ConstructManager
                    ---@param handle { entity?: Entity }|nil
                    destroy = function(_, handle)
                        if handle and handle.entity and handle.entity:isValid() then
                            Registry:destroyEntity(handle.entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
                        end
                    end,
                })
                local chaseNpcs = NpcSystem(game --[[@as Meridian]])
                chaseNpcs.records[#chaseNpcs.records + 1] = fleeRec
                chaseNpcs.byEntity[fleeRec.entity] = fleeRec

                local targetHealth = assert(fleeRec.entity:get(CoreComponents.Health))
                targetHealth:setCurrentHealth(targetHealth:getMaxHealth() * 0.35)
                fleeRec.leftVia = {
                    entity = fleeRec.entity,
                    poi = "Jump Gate",
                    destination = galaxy.systems[destId],
                    position = Position(10, 0, 0),
                    axis = Vec3f(1, 0, 0),
                    radius = 1,
                }

                chaseNpcs:remove(fleeRec, "left through a gate")
                check(not fleeRec.entity:isValid() and fleeRec.removed == true,
                    "NpcSystem:remove destroys target entity and marks record removed")
                check(fleeRec.lastHullFraction ~= nil and math.abs(fleeRec.lastHullFraction - 0.35) < 1e-6,
                    "NpcSystem:remove snapshots lastHullFraction before entity teardown")

                local _, _, followed = BountyBoard:voidGone(game --[[@as Meridian]])
                check(#followed == 1 and followed[1].systemId == destId,
                    "BountyBoard:voidGone follows fleeing target to destination system")
                check(#followed == 1 and math.abs((followed[1].hull or 1) - 0.35) < 1e-6,
                    "BountyBoard:voidGone preserves damaged hull from lastHullFraction")

                rawset(game, "currentSystemId", destId)
                BountyBoard:enterSystem(game --[[@as Meridian]])
                local respawned = chaseOffer.record
                local respawnHealth = respawned and respawned.entity:get(CoreComponents.Health)
                check(respawnHealth ~= nil and math.abs((respawnHealth:getCurrentHealth() / respawnHealth:getMaxHealth()) - 0.35) < 1e-6,
                    "BountyBoard:enterSystem respawns target with prior damaged hull")
                if respawned and respawned.entity:isValid() then
                    Registry:destroyEntity(respawned.entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
                end
                rawset(game, "currentSystemId", 1)
                chaseNpcs:clear()
            end
        end
    end

    if spawnedTarget and spawnedTarget.entity:isValid() then
        Registry:destroyEntity(spawnedTarget.entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- 3. NpcSystem: ship record lifecycle transitions
--------------------------------------------------------------------------------
print("Test 3: NpcSystem ship record lifecycle transitions")
do
    local playerShip = env.makeMockShip({
        name = "LifecyclePlayer", pos = { x = 0, y = 0, z = 0 }, team = Factions.Player,
    })
    local game = env.makeMockGame({ playerShip = playerShip, seed = 505 })
    local destroyedEvents = 0
    rawset(game, "labeledEntities", {})
    rawset(game, "constructManager", {
        ---@param _ ConstructManager
        ---@param handle { entity?: Entity }|nil
        destroy = function(_, handle)
            if handle and handle.entity and handle.entity:isValid() then
                Registry:destroyEntity(handle.entity, Registry.DESTROY_MODE.DESTROY_CHILDREN)
            end
        end,
    })
    rawset(game, "onNpcDestroyed", function() destroyedEvents = destroyedEvents + 1 end)

    local npcs = NpcSystem(game --[[@as Meridian]])
    npcs.rng = RNG.Create(505)
    npcs:setPlayer(playerShip)

    local npcShip1 = env.makeMockShip({
        name = "NpcPatrol1", pos = { x = 5, y = 0, z = 0 }, team = Factions.Security, health = 200,
    })
    local npcShip2 = env.makeMockShip({
        name = "NpcFleeing", pos = { x = 8, y = 0, z = 0 }, team = Factions.Pirate, health = 200,
    })

    local rec1 = makeNpcRecord(npcShip1, Factions.Security, "security", "Patrol-1")
    local rec2 = makeNpcRecord(npcShip2, Factions.Pirate, "pirate", "Raider-2")
    npcs.records[#npcs.records + 1] = rec1
    npcs.byEntity[npcShip1] = rec1
    npcs.records[#npcs.records + 1] = rec2
    npcs.byEntity[npcShip2] = rec2

    -- Visibility / cloaking
    check(npcs:canSee(rec1, playerShip), "NPC sees visible nearby player")
    npcs:setPlayerVisibility(true, 1.0, false)
    check(not npcs:canSee(rec1, playerShip), "NPC cannot see hidden (docked) player")
    npcs:setPlayerVisibility(false, 1.0, false)

    -- Transition 1: alive -> dead (health = 0) -> wreck timer -> removed
    assert(npcShip1:get(CoreComponents.Health)):setCurrentHealth(0)
    npcs:update(0.1)
    check(rec1.lifecycle ~= nil and rec1.lifecycle:is("wreck")
        and rec1.wreckTimer ~= nil and rec1.wreckTimer > 0 and rec1.dead == true,
        "NpcSystem:update transitions 0-HP record into wreck state with dedicated wreckTimer")
    check(destroyedEvents == 1, "NpcSystem invokes game:onNpcDestroyed once on death")

    -- Step past wreckTime to trigger removal
    npcs:update((Config.game.npc.wreckTime or 5) + 1.0)
    check(rec1.removed == true and npcs.byEntity[npcShip1] == nil,
        "expired wreck record is removed from NpcSystem and byEntity index")

    -- Transition 2: fleeing pilot leaves via gate -> escaped & removed
    assert(npcShip2:get(CoreComponents.Health)):setCurrentHealth(70)
    rec2.fleeing = true
    rec2.pilot.leaving = true
    npcs:update(0.1)
    check(rec2.escaped == true and rec2.removed == true,
        "fleeing NPC with pilot.leaving transitions to escaped and removed")
    check(not rec2.entity:isValid() and rec2.lastHullFraction ~= nil and math.abs(rec2.lastHullFraction - 0.35) < 1e-6,
        "fleeing NPC snapshots lastHullFraction before entity destruction")
    check(#npcs.records == 0, "all departed/destroyed records cleaned from NpcSystem.records")

    npcs:clear()
    Registry:destroyEntity(playerShip, Registry.DESTROY_MODE.DESTROY_CHILDREN)
end

print(string.format("\ntest-npc-combat-and-bounties: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
