--[[----------------------------------------------------------------------------
  test-fleet-economy-and-capitals: headless LuaJIT test harness verifying:
    1. Capped 6x12 Dreadnought Carrier army over 24 simulated hours:
       - 0 credits on garrison
       - 0 credits on patrol in quiet/safe systems (and quiet report)
       - <= 75% upkeep offset and < 9,100 cr/hr globally on patrol in hostile systems
       - hull attrition on active patrol ticks
    2. Raid diminishing returns (sqrt(power)) and per-system raid cooldown
    3. PlayerArmy snapshot/restore backward compatibility
    4. Authoritative capital guards across Polities:claimForPlayer,
       PlayerArmy:dispatch, resolveFleetOrder, and PlayerFaction:scheduleSiege
    5. Non-capital invasion rebalance: 2 Dreadnought Carriers (power = 720)
       cannot capture a full-control hostility-5 system in < 5 ticks (140s)
       and suffer hull attrition each tick; even a 12-Carrier fleet takes >= 5 ticks.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]test%-fleet%-economy%-and%-capitals%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

local nameCount = 0
package.loaded["Core.ECS.Words"] = { getCoolName = function()
    nameCount = nameCount + 1
    return "System " .. nameCount
end }
package.loaded["Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator"] = {
    ---@param rng HeadlessRNG
    ---@param _ integer|nil
    ---@param radius number
    ---@return { x: number, y: number, z: number }
    universePosition = function(rng, _, radius)
        local d = rng:getDir3()
        local r = radius * rng:getUniform() ^ (1 / 3)
        return { x = d.x * r, y = d.y * r, z = d.z * r }
    end,
}
package.loaded["Shared.Audio.Sfx"] = setmetatable({}, { __index = function() return function() end end })

local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Polities = require("Modules.NPC.Polities")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerArmy = require("Modules.NPC.PlayerArmy")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local SovereignResearch = require("Modules.NPC.SovereignResearch")

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

---@param galaxy Galaxy
---@return Meridian
local function makeMockGame(galaxy)
    local mock = {
        galaxy = galaxy,
        currentSystemId = 1,
        alerts = {} --[[@as { title: string, text: string }[] ]],
        logs = {} --[[@as string[] ]],
        notifies = {} --[[@as string[] ]],
    }
    ---@param title string
    ---@param text string
    function mock:alert(title, text)
        self.alerts[#self.alerts + 1] = { title = title, text = text }
    end
    ---@param text string
    function mock:logMessage(text)
        self.logs[#self.logs + 1] = text
    end
    ---@param text string
    function mock:notify(text)
        self.notifies[#self.notifies + 1] = text
    end
    return mock --[[@as Meridian]]
end

local origWalletAdd = PlayerWallet.add
---@param onAdd fun(amount: number)
---@param fn fun()
local function withWalletSpy(onAdd, fn)
    rawset(PlayerWallet, "add", function(self, amount, reason)
        onAdd(amount)
        return origWalletAdd(self, amount, reason)
    end)
    fn()
    rawset(PlayerWallet, "add", origWalletAdd)
end

local function buildCappedCarrierArmy(sysId, order, galaxy)
    PlayerArmy:reset()
    PlayerWallet.balance = 1e9
    for _ = 1, PlayerArmy.MAX_FLEETS do
        local fleet = assert(PlayerArmy:createFleet(nil, sysId))
        for _ = 1, PlayerArmy.MAX_SHIPS_PER_FLEET do
            local ok, err = PlayerArmy:recruitSquadron(fleet.id, "carrier", sysId)
            assert(ok, "recruit carrier failed: " .. tostring(err))
        end
        if order then
            local ok, err = PlayerArmy:dispatch(fleet.id, sysId, order, galaxy)
            assert(ok, "dispatch failed: " .. tostring(err))
        end
    end
end

local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
-- Build a deterministic galaxy and polities once
local galaxy = GalaxyGenerator:generate(42, { position = Position(0, 0, 0), name = "Home" }, ScaleConfig.universe, Config.game.galaxy)
Polities:generate(galaxy, 42, 1, 1)
SovereignResearch:reset()

-- Find a non-capital system to found the player faction in
local founderSys = nil
for _, sys in ipairs(galaxy.systems) do
    local owner = Polities:ownerOf(sys.id)
    if owner and owner.capital ~= sys.id then
        founderSys = sys.id
        break
    end
end
assert(founderSys, "expected at least one non-capital system")

PlayerFaction:reset()
PlayerStations:reset()
PlayerWallet.balance = 1e9
local outpostKind = assert(next(Config.game.outposts.kinds), "expected at least one outpost kind")
PlayerStations:restore({
    nextId = 2,
    stations = {
        { id = 1, kind = outpostKind, systemId = founderSys, name = "Test Hub", anchorId = "test:1", position = { x = 0, y = 0, z = 0 }, income = {} },
    },
})
local foundedOk, foundedErr = PlayerFaction:found("Test Vanguard", 1, founderSys, "lawful")
assert(foundedOk, "failed to found test faction: " .. tostring(foundedErr))

--------------------------------------------------------------------------------
-- 1. 24-hour garrison test: 6x12 Carriers earn 0 credits and fortify owned system
--------------------------------------------------------------------------------
print("Test 1: 24-hour garrison test (6x12 Dreadnought Carriers)")
do
    local game = makeMockGame(galaxy)
    buildCappedCarrierArmy(founderSys, "garrison", galaxy)
    local earned = 0
    withWalletSpy(function(amount) earned = earned + amount end, function()
        -- Step 24 simulated hours in 42s increments
        for _ = 1, math.floor(86400 / 42) do
            PlayerArmy:update(game, 42)
        end
    end)
    check(earned == 0, string.format("garrison earned 0 credits over 24h (got %d)", earned))
    check(Polities:controlOf(founderSys) >= 0.72, "garrison fortified owned system")
end

--------------------------------------------------------------------------------
-- 2. 24-hour quiet-system patrol test: 6x12 Carriers earn 0 credits
--------------------------------------------------------------------------------
print("Test 2: 24-hour quiet-system patrol test (6x12 Dreadnought Carriers)")
do
    local game = makeMockGame(galaxy)
    -- Construct a quiet system (hostility = 1, no rival neighbors)
    local quietSysId = 999
    galaxy.systems[quietSysId] = { id = quietSysId, name = "Quiet Core", hostility = 1, seed = 999, position = Position(0, 0, 0), links = {} }
    Polities.adjacent[quietSysId] = {}
    Polities.hold[quietSysId] = {
        owner = Polities.list[1].id,
        shares = { [Polities.list[1].id] = 1.0 },
    }
    buildCappedCarrierArmy(quietSysId, "patrol", galaxy)
    local startHp = PlayerArmy.fleetHealthPct(PlayerArmy.fleets[1])
    local earned = 0
    withWalletSpy(function(amount) earned = earned + amount end, function()
        for _ = 1, math.floor(86400 / 42) do
            PlayerArmy:update(game, 42)
        end
    end)
    check(earned == 0, string.format("quiet patrol earned 0 credits over 24h (got %d)", earned))
    check(PlayerArmy.fleets[1].lastReport and PlayerArmy.fleets[1].lastReport:find("quiet"),
        "quiet patrol reports sector is quiet: " .. tostring(PlayerArmy.fleets[1].lastReport))
    check(PlayerArmy.fleetHealthPct(PlayerArmy.fleets[1]) == startHp, "quiet patrol takes 0 attrition")
    galaxy.systems[quietSysId] = nil
    Polities.adjacent[quietSysId] = nil
    Polities.hold[quietSysId] = nil
end

--------------------------------------------------------------------------------
-- 3. 24-hour hostile-system patrol test: 6x12 Carriers capped < 9,100 cr/hr & <= 75% upkeep
--------------------------------------------------------------------------------
print("Test 3: 24-hour hostile-system patrol test (6x12 Dreadnought Carriers)")
do
    local game = makeMockGame(galaxy)
    local hostileSysId = 998
    galaxy.systems[hostileSysId] = { id = hostileSysId, name = "Blood Fringe", hostility = 5, seed = 998, position = Position(0, 0, 0), links = {} }
    Polities.adjacent[hostileSysId] = {}
    Polities.hold[hostileSysId] = {
        owner = Polities.list[1].id,
        shares = { [Polities.list[1].id] = 1.0 },
    }
    buildCappedCarrierArmy(hostileSysId, "patrol", galaxy)
    local totalUpkeepHr = PlayerArmy:totalUpkeepPerHour()
    local earned = 0
    local attritionObserved = false
    -- Simulate 24 hours; top up ship HP after checking attrition so all 6x12
    -- carriers stay alive continuously for the worst-case income ceiling check.
    local step = 42
    local steps = math.floor(86400 / step)
    withWalletSpy(function(amount) earned = earned + amount end, function()
        for _ = 1, steps do
            PlayerArmy:update(game, step)
            for _, f in ipairs(PlayerArmy.fleets) do
                for _, s in ipairs(f.ships) do
                    if s.hp < s.maxHp then
                        attritionObserved = true
                        s.hp = s.maxHp
                    end
                end
            end
        end
    end)
    local earnedPerHr = earned / 24.0
    check(earnedPerHr > 0, string.format("hostile patrol earns > 0 cr/hr (got %.1f)", earnedPerHr))
    check(earnedPerHr < 9100, string.format("hostile patrol < 9,100 cr/hr globally (got %.1f)", earnedPerHr))
    check(earnedPerHr <= totalUpkeepHr * 0.75,
        string.format("hostile patrol <= 75%% upkeep (%.1f <= %.1f)", earnedPerHr, totalUpkeepHr * 0.75))
    check(attritionObserved, "hostile patrol applies hull attrition on active ticks")

    -- Also verify single Interceptor Wing stays <= 75% of its 600 cr/hr upkeep
    PlayerArmy:reset()
    PlayerWallet.balance = 1e9
    local smallFleet = assert(PlayerArmy:createFleet("Scout", hostileSysId))
    assert(PlayerArmy:recruitSquadron(smallFleet.id, "interceptor", hostileSysId))
    assert(PlayerArmy:dispatch(smallFleet.id, hostileSysId, "patrol", galaxy))
    local smallUpkeep = PlayerArmy.fleetUpkeep(smallFleet)
    local smallEarned = 0
    withWalletSpy(function(amount) smallEarned = smallEarned + amount end, function()
        for _ = 1, math.floor(3600 / 42) do
            PlayerArmy:update(game, 42)
            for _, s in ipairs(smallFleet.ships) do s.hp = s.maxHp end
        end
    end)
    check(smallEarned <= smallUpkeep * 0.75,
        string.format("single interceptor patrol <= 75%% upkeep (%d <= %.1f)", smallEarned, smallUpkeep * 0.75))

    galaxy.systems[hostileSysId] = nil
    Polities.adjacent[hostileSysId] = nil
    Polities.hold[hostileSysId] = nil
end

--------------------------------------------------------------------------------
-- 4. Raid diminishing returns & per-system cooldown + snapshot backward compat
--------------------------------------------------------------------------------
print("Test 4: Raid diminishing returns, per-system cooldown, and save backward compatibility")
do
    local game = makeMockGame(galaxy)
    local targetSys = nil
    for _, sys in ipairs(galaxy.systems) do
        local owner = Polities:ownerOf(sys.id)
        if owner and not owner.isPlayer and owner.capital ~= sys.id then
            targetSys = sys.id
            break
        end
    end
    assert(targetSys, "expected non-player non-capital system")
    PlayerArmy:reset()
    PlayerWallet.balance = 1e9
    local f = assert(PlayerArmy:createFleet("Raiders", targetSys))
    for _ = 1, 4 do assert(PlayerArmy:recruitSquadron(f.id, "cruiser", targetSys)) end
    assert(PlayerArmy:dispatch(f.id, targetSys, "raid", galaxy))

    ---@type number[]
    local lootEvents = {}
    withWalletSpy(function(amount) lootEvents[#lootEvents + 1] = amount end, function()
        -- Tick 1: should loot and set cooldown
        PlayerArmy:update(game, 34)
        local firstLoot = lootEvents[1] or 0
        check(firstLoot > 0 and firstLoot < 5000,
            string.format("first raid pays diminishing-returns loot (%d cr)", firstLoot))
        check((PlayerArmy.raidCooldowns[targetSys] or 0) > 0, "raid sets per-system cooldown")
        -- Tick 2 (within cooldown): should yield 0 loot
        local countBefore = #lootEvents
        PlayerArmy:update(game, 34)
        check(#lootEvents == countBefore, "second raid within cooldown yields 0 loot")
        -- Snapshot/restore round-trip preserves cooldown
        local snap = PlayerArmy:snapshot()
        PlayerArmy:restore(snap)
        check((PlayerArmy.raidCooldowns[targetSys] or 0) > 0, "snapshot/restore preserves raidCooldowns")
        -- Legacy save without raidCooldowns or patrolBudget restores cleanly
        snap.raidCooldowns = nil
        snap.patrolBudget = nil
        PlayerArmy:restore(snap)
        check(PlayerArmy.patrolBudget == 0 and next(PlayerArmy.raidCooldowns) == nil,
            "legacy save without new fields restores cleanly with defaults")
    end)
end

--------------------------------------------------------------------------------
-- 5. Authoritative capital guards across all realm capitals
--------------------------------------------------------------------------------
print("Test 5: Authoritative capital guards")
do
    local game = makeMockGame(galaxy)
    local capitalsTested = 0
    for _, polity in ipairs(Polities.list) do
        if polity.capital and not polity.isPlayer then
            local capId = assert(polity.capital)
            local origOwner = Polities:ownerOf(capId)
            capitalsTested = capitalsTested + 1

            local claimOk = Polities:claimForPlayer(capId, 0.72)
            check(claimOk == false and Polities:ownerOf(capId) == origOwner,
                string.format("Polities:claimForPlayer rejects capital %d (%s)", capId, polity.name))

            local siegeOk, siegeErr = PlayerFaction:scheduleSiege(capId)
            check(siegeOk == false and siegeErr == "a capital is never given up",
                string.format("PlayerFaction:scheduleSiege rejects capital %d with expected message", capId))

            PlayerArmy:reset()
            PlayerWallet.balance = 1e9
            local f = assert(PlayerArmy:createFleet("Invaders", capId))
            assert(PlayerArmy:recruitSquadron(f.id, "carrier", capId))
            local dispOk, dispErr = PlayerArmy:dispatch(f.id, capId, "invade", galaxy)
            check(dispOk == false and dispErr == "a capital is never given up",
                string.format("PlayerArmy:dispatch rejects invade on capital %d with expected message", capId))

            -- Force invade order directly to verify resolveFleetOrder guard too
            f.order = "invade"
            f.targetSystemId = capId
            f.actionTimer = 0
            PlayerArmy:update(game, 28)
            check(f.order == "idle" and Polities:ownerOf(capId) == origOwner
                and f.lastReport and f.lastReport:find("a capital is never given up", 1, true) ~= nil,
                string.format("resolveFleetOrder blocks invade on capital %d", capId))
        end
    end
    check(capitalsTested > 0, string.format("tested %d realm capitals", capitalsTested))
end

--------------------------------------------------------------------------------
-- 6. Non-capital invasion rebalance: >= 5 ticks (140s) and hull attrition
--------------------------------------------------------------------------------
print("Test 6: Non-capital invasion rebalance")
do
    local game = makeMockGame(galaxy)
    local invSys = 997
    local rivalPolity = Polities.list[1]
    galaxy.systems[invSys] = { id = invSys, name = "Fortress Bastion", hostility = 5, seed = 997, position = Position(0, 0, 0), links = {} }
    Polities.adjacent[invSys] = {}
    Polities.hold[invSys] = {
        owner = rivalPolity.id,
        shares = { [rivalPolity.id] = 1.0 },
    }

    -- Two Dreadnought Carriers (power = 720) vs full-control hostility-5 non-capital
    PlayerArmy:reset()
    PlayerWallet.balance = 1e9
    local twoCarriers = assert(PlayerArmy:createFleet("Strike 2", invSys))
    assert(PlayerArmy:recruitSquadron(twoCarriers.id, "carrier", invSys))
    assert(PlayerArmy:recruitSquadron(twoCarriers.id, "carrier", invSys))
    check(PlayerArmy.fleetPower(twoCarriers) == 720, "two carriers have power 720")
    assert(PlayerArmy:dispatch(twoCarriers.id, invSys, "invade", galaxy))

    local capturedBefore5 = false
    local attritionEveryTick = true
    for _ = 1, 4 do
        local prevHp = 0
        for _, s in ipairs(twoCarriers.ships) do prevHp = prevHp + s.hp end
        PlayerArmy:update(game, 28)
        local curHp = 0
        for _, s in ipairs(twoCarriers.ships) do curHp = curHp + s.hp end
        if twoCarriers.order ~= "idle" and curHp >= prevHp then
            attritionEveryTick = false
        end
        if PlayerFaction:ownsSystem(invSys) then
            capturedBefore5 = true
        end
    end
    check(not capturedBefore5, "two carriers cannot capture full-control hostility-5 system in < 5 ticks (112s)")
    check(attritionEveryTick, "two carriers suffer hull attrition on active invasion ticks")

    -- Even an overwhelming 12-Carrier fleet cannot capture in fewer than 5 ticks (140s)
    Polities.hold[invSys] = {
        owner = rivalPolity.id,
        shares = { [rivalPolity.id] = 1.0 },
    }
    PlayerArmy:reset()
    PlayerWallet.balance = 1e9
    local megaFleet = assert(PlayerArmy:createFleet("Armada", invSys))
    for _ = 1, 12 do assert(PlayerArmy:recruitSquadron(megaFleet.id, "carrier", invSys)) end
    assert(PlayerArmy:dispatch(megaFleet.id, invSys, "invade", galaxy))
    for _ = 1, 4 do
        PlayerArmy:update(game, 28)
    end
    check(not PlayerFaction:ownsSystem(invSys),
        string.format("12-carrier armada still has not captured after 4 ticks (ctrl=%.2f)", Polities:controlOf(invSys)))
    PlayerArmy:update(game, 28)
    check(PlayerFaction:ownsSystem(invSys), "12-carrier armada captures on tick 5 (140s)")

    galaxy.systems[invSys] = nil
    Polities.adjacent[invSys] = nil
    Polities.hold[invSys] = nil
end

print(string.format("\ntest-fleet-economy-and-capitals: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
