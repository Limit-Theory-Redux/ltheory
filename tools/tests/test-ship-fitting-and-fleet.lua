--[[----------------------------------------------------------------------------
  test-ship-fitting-and-fleet: headless LuaJIT domain test suite exercising:
    1. ShipFittingSystem: stat aggregation, diminishing returns, exact refit
       reversal, and invalid refit rejection (size, slot, stock).
    2. PlayerFleet: commissioning, parking, switching active ships, stripping,
       decommissioning guards, and record/restore flows onto rebuilt entities.
    3. AbilitySystem: cooldown gating, timed effect expiry, and shield boost
       standard vs Aegis Flux Cartridge overcharge consumption.
    4. WeaponSystem/Capacitor: drain, recharge clamping, insufficient-charge
       refusal, and fire-plan capacitor reservations.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-ship%-fitting%-and%-fleet%.lua$") or "."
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
local ConstructComponents = require("Modules.Constructs.Components")
local EconomyComponents = require("Modules.Economy.Components")
local Items = require("Shared.Registries.Items")
local Hulls = require("Shared.Registries.Hulls")
local Fittings = require("Shared.Registries.Fittings")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")

local ShipFittingSystem = require("Modules.Constructs.Systems.ShipFittingSystem")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local FittingDefinition = require("Shared.Types.FittingDefinition")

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

---@param a number
---@param b number
---@param eps? number
---@return boolean
local function approx(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-4)
end

-- Helper: find real fittings from the registry by predicate
---@param pred fun(def: FittingDefinition): boolean
---@return FittingDefinition|nil
local function findFitting(pred)
    for _, def in ipairs(Fittings:getAll()) do
        if pred(def) then return def end
    end
    return nil
end

local rng = HeadlessEnv.createRNG(101)
local _ = rng:getUniform() -- deterministic seed exercise

--------------------------------------------------------------------------------
-- 1. ShipFittingSystem: stat aggregation, refit reversal, invalid refits
--------------------------------------------------------------------------------
print("Test 1: ShipFittingSystem stat aggregation, refit reversal, and invalid refits")
do
    local shieldMod = findFitting(function(def)
        return def.slot == FittingDefinition.Slot.Module
            and (def.moduleClass == "S" or def.moduleClass == nil)
            and def.effects ~= nil
            and def.effects.add ~= nil
            and (def.effects.add[FittingDefinition.Stat.MaxShield] or 0) > 0
    end)
    local largeMod = findFitting(function(def)
        return def.slot == FittingDefinition.Slot.Module
            and (def.moduleClass == "L" or def.moduleClass == "C")
    end)
    local smallWeapon = findFitting(function(def)
        return def:isWeapon() and def.sizeClass == "s"
    end)
    local largeWeapon = findFitting(function(def)
        return def:isWeapon() and (def.sizeClass == "l" or def.sizeClass == "c")
    end)

    check(shieldMod ~= nil, "found small MaxShield fitting in registry")
    check(largeMod ~= nil, "found large/capital module fitting in registry")
    check(smallWeapon ~= nil, "found small weapon fitting in registry")
    check(largeWeapon ~= nil, "found large/capital weapon fitting in registry")

    if shieldMod and largeMod and smallWeapon and largeWeapon then
        local ship = env.makeMockShip({
            name = "TestFittingShip",
            hullClass = "S",
            moduleSlots = 3,
            health = 500,
            shield = 200,
            shieldRegen = 8,
            armor = 25,
            mounts = {
                { mountId = "bow_s", sizeClass = "s", weaponId = tostring(smallWeapon.weaponId) },
            },
        })
        local store = EconomyComponents.Stock(10000)
        store:add(shieldMod.itemId, 2)
        store:add(largeMod.itemId, 1)
        store:add(smallWeapon.itemId, 1)
        store:add(largeWeapon.itemId, 1)

        local baseStats = ShipFittingSystem:apply(ship)
        local baseShield = baseStats[FittingDefinition.Stat.MaxShield]
        local bonus = shieldMod.effects.add[FittingDefinition.Stat.MaxShield]

        -- Fit 1st shield module
        local ok1, err1 = ShipFittingSystem:fitModule(ship, store, 1, shieldMod)
        check(ok1, "fitModule succeeds for valid small module: " .. tostring(err1))
        check(store:count(shieldMod.itemId) == 1, "fitModule removes 1 unit from store")

        local defComp = assert(ship:get(ConstructComponents.Defense))
        check(defComp:getMaxShield() == math.floor(baseShield + bonus + 0.5),
            "1st module applies 100% MaxShield bonus")

        -- Fit 2nd identical shield module -> diminishing returns (82% on 2nd stack)
        local ok2 = ShipFittingSystem:fitModule(ship, store, 2, shieldMod)
        check(ok2, "fitModule succeeds for 2nd stacked module")
        local scaleEff = shieldMod.effects.scale and shieldMod.effects.scale[FittingDefinition.Stat.MaxShield]
        local expectedTwoVal = baseShield + bonus * (1.0 + 0.82)
        if scaleEff then
            if scaleEff > 1 then
                expectedTwoVal = expectedTwoVal * scaleEff * (1 + (scaleEff - 1) * 0.82)
            else
                expectedTwoVal = expectedTwoVal * scaleEff * scaleEff
            end
        end
        local expectedTwo = math.floor(expectedTwoVal + 0.5)
        check(defComp:getMaxShield() == expectedTwo,
            string.format("2nd stacked module applies 82%% diminishing return (%d == %d)",
                defComp:getMaxShield(), expectedTwo))

        -- Refit reversal: unfit both modules and verify exact restoration
        local u1 = ShipFittingSystem:unfitModule(ship, store, 2)
        local u2 = ShipFittingSystem:unfitModule(ship, store, 1)
        check(u1 and u2, "unfitModule succeeds for both slots")
        check(store:count(shieldMod.itemId) == 2, "unfitModule returns both units to store")
        check(defComp:getMaxShield() == math.floor(baseShield + 0.5),
            "unfitting restores exact base MaxShield")

        -- Invalid refits
        local badClass, reasonClass = ShipFittingSystem:fitModule(ship, store, 1, largeMod)
        check(not badClass and reasonClass ~= nil, "rejects large/capital module on small hull")

        local badSlot, reasonSlot = ShipFittingSystem:fitModule(ship, store, 99, shieldMod)
        check(not badSlot and reasonSlot ~= nil, "rejects out-of-range module slot")

        local emptyStore = EconomyComponents.Stock(1000)
        local noStock, reasonStock = ShipFittingSystem:fitModule(ship, emptyStore, 1, shieldMod)
        check(not noStock and reasonStock ~= nil, "rejects fitting when store has zero stock")

        local badWeapon, reasonWeapon = ShipFittingSystem:fitWeapon(ship, store, "bow_s", largeWeapon)
        check(not badWeapon and reasonWeapon ~= nil, "rejects large weapon in small mount")

        local okWeapon = ShipFittingSystem:fitWeapon(ship, store, "bow_s", smallWeapon)
        check(okWeapon, "fits small weapon into small mount")
        local unfitW = ShipFittingSystem:unfitWeapon(ship, store, "bow_s")
        check(unfitW and store:count(smallWeapon.itemId) == 1, "unfitWeapon restores weapon to store")

        Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- 1b. The Refit tab's preview: what a swap would come to, before it is made
--------------------------------------------------------------------------------
print("Test 1b: refit preview matches the refit, and reads right")
do
    local FitPreview = require("UI.HmGui.Views.Gameplay.StationTabs.FitPreview")
    local HullOutline = require("Shared.Gen.Models.HullOutline")
    local gun = findFitting(function(def) return def:isWeapon() and not def:isTool() and def.sizeClass == "s" end)
    ---@type FittingDefinition[]
    local modules = {}
    for _, def in ipairs(Fittings:getAll()) do
        if def.slot == FittingDefinition.Slot.Module and (def.moduleClass or "S") == "S" and def.effects then
            modules[#modules + 1] = def
        end
    end
    check(gun ~= nil and #modules > 2, "found a gun and small modules to preview")
    if gun then
        local ship = env.makeMockShip({
            name = "PreviewShip", hullClass = "S", moduleSlots = 2, health = 500, shield = 200, shieldRegen = 8, armor = 25,
            mounts = { { mountId = "bow_s", sizeClass = "s", weaponId = tostring(gun.weaponId) } },
        })
        local store = EconomyComponents.Stock(100000)
        for _, def in ipairs(modules) do store:add(def.itemId, 2) end
        ShipFittingSystem:fitModule(ship, store, 1, modules[1])
        local loadout = assert(ship:get(ConstructComponents.Loadout))
        local same = true
        for _, def in ipairs(modules) do
            local parts = loadout:listAll()
            for i = #parts, 1, -1 do if parts[i] == loadout:getModule(2) then table.remove(parts, i) break end end
            parts[#parts + 1] = def
            local trial = ShipFittingSystem:computeStats(ship, parts)
            check(ShipFittingSystem:fitModule(ship, store, 2, def), "fitted " .. def.displayName)
            for stat, value in pairs(ShipFittingSystem:computeStats(ship)) do
                if not approx(trial[stat] or 0, value) then same = false end
            end
        end
        check(same, "a previewed fit comes to what fitting it does, for every small module")

        local base = ShipFittingSystem:computeStats(ship, {})
        local none = FitPreview.figures(base, {}, 500)
        local armed = FitPreview.figures(base, { gun, gun }, 500)
        check(none.dps == 0 and none.range == 0 and none.tracking == 0, "no guns: no DPS, range or tracking")
        check(armed.dps > 0 and approx(armed.dps, 2 * FitPreview.figures(base, { gun }, 500).dps), "two guns: twice the DPS")
        check(armed.cargo == 500, "the hold is what it was given")
    end

    ---@param key string
    ---@param before number
    ---@param after number
    ---@return FitRow|nil
    local function row(key, before, after)
        for _, f in ipairs(FitPreview.FIGURES) do
            if f.key == key then return FitPreview.row(f, before, after) end
        end
        return nil
    end
    local up, down, still = row("maxShield", 1000, 1250), row("thrust", 1, 0.94), row("armor", 5, 5)
    check(up ~= nil and up.sign == 1 and up.change == "+25%" and up.after == "1,250", "a gain reads +25%")
    check(down ~= nil and down.sign == -1 and down.change == "-6%", "a loss reads -6%")
    check(still ~= nil and still.sign == 0 and still.change == "", "no change says nothing")
    local fresh, resist = row("dps", 0, 72), row("shieldResist", 0.1, 0.15)
    check(fresh ~= nil and fresh.change == "new", "a figure up from nothing reads new")
    check(resist ~= nil and resist.change == "+5 pts", "a share changes in points")
    check(FittingDefinition.percentChange(0.94) == -6 and FittingDefinition.percentChange(1.25) == 25
        and FittingDefinition.percentChange(0.70) == -30, "a scale's percentage is rounded, not one too many")

    local zero = FitPreview.figures({}, {}, 0)
    ---@type table<string, number>
    local other = {}
    for k, v in pairs(zero) do other[k] = v end
    zero.maxShield, zero.maxHealth, zero.armor, zero.shieldRegen, zero.thrust = 100, 100, 100, 100, 1
    other.maxShield, other.maxHealth, other.armor, other.shieldRegen, other.thrust = 110, 150, 120, 130, 0.5
    local gains, costs = FitPreview.changes(zero, other, 3)
    check(#gains == 3 and gains[1].label == "Hull Integrity" and gains[3].label == "Armor", "the three biggest gains, biggest first")
    check(#costs == 1 and costs[1].label == "Thrust", "and the costs apart from them")

    -- A 2 x 10 box with a 6-wide tail from z = 5 on
    ---@type table<integer, number>
    local xs = { [0] = -1, 1, 1, -1, -3, 3, 3, -3 }
    ---@type table<integer, number>
    local zs = { [0] = -5, -5, 5, 5, 5, 5, 10, 10 }
    local plan = HullOutline.plan(xs, zs, { 0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7 }, 15)
    check(plan ~= nil and plan.length == 15 and plan.bow == -5 and plan.halfBeam == 3, "hull plan takes the hull's length and beam")
    check(plan ~= nil and approx(plan.halfWidths[2], 1) and approx(plan.halfWidths[14], 3), "hull plan is narrow at the bow, wide at the tail")
    check(HullOutline.plan({}, {}, {}, 10) == nil, "a mesh with nothing in it has no plan")
end

--------------------------------------------------------------------------------
-- 2. PlayerFleet: commissioning, parking, switching, strip, decommission, restore
--------------------------------------------------------------------------------
print("Test 2: PlayerFleet commissioning, parking, switching, and restore flows")
do
    local starter = PlayerFleet:reset("Harpy")
    check(starter ~= nil and PlayerFleet:active() == starter, "PlayerFleet:reset commissions active starter ship")

    local harpyHull = assert(Hulls:getByName("Harpy"))
    local parked = PlayerFleet:commission(harpyHull, "sys1:hub")
    check(parked ~= nil and parked.stationKey == "sys1:hub", "PlayerFleet:commission parks new ship at station")
    check(#PlayerFleet:parkedAt("sys1:hub") == 1, "parkedAt lists commissioned parked ship")

    -- Invalid switches
    local sameOk = PlayerFleet:setActive(assert(starter), "sys1:hub")
    check(not sameOk, "setActive rejects switching to already-active ship")
    local wrongStOk = PlayerFleet:setActive(assert(parked), "sys2:other")
    check(not wrongStOk, "setActive rejects switching to ship parked at another station")

    -- Valid switch
    local swOk = PlayerFleet:setActive(assert(parked), "sys1:hub")
    check(swOk, "setActive switches to parked ship at matching station")
    check(parked ~= nil and PlayerFleet:active() == parked and parked.stationKey == nil,
        "newly active ship has nil stationKey")
    check(starter ~= nil and starter.stationKey == "sys1:hub", "previous ship is parked at station")

    -- Grant a module and weapon, restore onto a freshly built entity, and record
    local smallMod = findFitting(function(def)
        return def.slot == FittingDefinition.Slot.Module and (def.moduleClass == "S" or def.moduleClass == nil)
    end)
    local smallWep = findFitting(function(def)
        return def:isWeapon() and def.sizeClass == "s"
    end)
    check(smallMod ~= nil and smallWep ~= nil, "found module and weapon for fleet restore")

    if smallMod and smallWep and starter and parked then
        check(PlayerFleet:grantModule(smallMod, 1), "grantModule assigns module to active ship")
        check(PlayerFleet:grantWeapon(smallWep), "grantWeapon queues pending weapon on active ship")

        local rebuilt = env.makeMockShip({
            name = "RebuiltActiveShip",
            hullName = "Harpy",
            mounts = {
                { mountId = "bow_port", sizeClass = "s", weaponId = tostring(smallWep.weaponId) },
            },
        })
        local spareStore = EconomyComponents.Stock(10000)
        local returned, lost = PlayerFleet:restore(rebuilt, rebuilt.turretHandles, spareStore)
        check(returned == 0 and lost == 0, "PlayerFleet:restore places all fittings cleanly without handback")

        local loadout = assert(rebuilt:get(ConstructComponents.Loadout))
        check(loadout:getModule(1) == smallMod, "restore applied granted module onto entity loadout")
        check(loadout:getWeapon("bow_port") == smallWep, "restore placed pending weapon into small mount")

        -- Switch back to starter so `parked` is parked with fittings, then test decommission guard
        local swBack = PlayerFleet:setActive(starter, "sys1:hub")
        check(swBack, "switched back to starter ship")

        local hangar = EconomyComponents.Stock(100000)
        local decomFlying = PlayerFleet:decommission(starter, hangar)
        check(not decomFlying, "decommission refuses currently flown ship")

        local decomFitted = PlayerFleet:decommission(parked, hangar)
        check(not decomFitted, "decommission refuses ship that still has fittings")

        local stripped = PlayerFleet:strip(parked, hangar, nil)
        check(stripped == 2, string.format("PlayerFleet:strip removed 2 fittings (got %d)", stripped))
        check(PlayerFleet.fittingCount(parked) == 0, "stripped ship has 0 fittings")

        local decomOk = PlayerFleet:decommission(parked, hangar)
        check(decomOk, "decommission succeeds after ship is parked and stripped")
        check(hangar:count(harpyHull.itemId) == 1, "decommission returns bare hull item to hangar")

        Registry:destroyEntity(rebuilt, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- 3. AbilitySystem: cooldown gating, effect expiry, shield boost cartridge
--------------------------------------------------------------------------------
print("Test 3: AbilitySystem cooldown gating and shield boost cartridge consumption")
do
    AbilitySystem:reset()

    local boosterFit = findFitting(function(def)
        return def.ability ~= nil and def.ability.key == "shieldBoost"
    end)
    local burnerFit = findFitting(function(def)
        return def.ability ~= nil and def.ability.key == "afterburner"
    end)
    check(boosterFit ~= nil, "found shieldBoost fitting in registry")
    check(burnerFit ~= nil, "found afterburner fitting in registry")

    if boosterFit and burnerFit then
        local ship = env.makeMockShip({
            name = "AbilityTestShip",
            hullClass = "M",
            moduleSlots = 4,
            health = 500,
            shield = 1000,
            shieldRegen = 10,
            armor = 20,
        })
        local game = env.makeMockGame({ playerShip = ship, seed = 202 })
        HeadlessEnv.setGlobal("Meridian", game)

        local loadout = assert(ship:get(ConstructComponents.Loadout))
        loadout:setModule(1, boosterFit)
        loadout:setModule(2, burnerFit)

        local defComp = assert(ship:get(ConstructComponents.Defense))
        local flightComp = assert(ship:get(ConstructComponents.ShipFlightControl))

        -- Full shield -> refused, no cooldown set
        defComp:setCurrentShield(1000)
        local fullOk = AbilitySystem:trigger(ship, "shieldBoost", game --[[@as Meridian]])
        check(not fullOk, "shieldBoost refuses when shield is already full")
        local function shieldBoostRemaining()
            for _, row in ipairs(AbilitySystem:status(ship)) do
                if row.key == "shieldBoost" then return row.remaining end
            end
            return 0
        end
        check(shieldBoostRemaining() == 0, "refused ability does not incur cooldown")

        -- Standard shieldBoost without cartridge
        PlayerCargo:reset()
        defComp:setCurrentShield(200)
        local boostOk = AbilitySystem:trigger(ship, "shieldBoost", game --[[@as Meridian]])
        check(boostOk, "shieldBoost succeeds when shield is damaged")
        local expectedStd = 200 + 1000 * (boosterFit.ability.magnitude or 0.5)
        check(approx(defComp:getCurrentShield(), math.min(1000, expectedStd), 0.5),
            string.format("standard shieldBoost restores expected shield (%.1f)", defComp:getCurrentShield()))

        -- Cooldown gating prevents immediate re-trigger
        defComp:setCurrentShield(200)
        local cdBlocked = AbilitySystem:trigger(ship, "shieldBoost", game --[[@as Meridian]])
        check(not cdBlocked, "cooldown gating blocks immediate shieldBoost re-trigger")

        -- Advance time past cooldown
        AbilitySystem:update(ship, (boosterFit.ability.cooldown or 20) + 1)
        check(shieldBoostRemaining() == 0, "AbilitySystem:update expires cooldown timer")

        -- Overcharged shieldBoost with Aegis Flux Cartridge (+40% bonus)
        local cartDef = Items:getByName("Aegis Flux Cartridge")
        check(cartDef ~= nil, "Aegis Flux Cartridge exists in Items registry")
        if cartDef then
            local hold = assert(PlayerCargo:get())
            hold:add(cartDef.id, 2)
            defComp:setCurrentShield(100)
            local overOk = AbilitySystem:trigger(ship, "shieldBoost", game --[[@as Meridian]])
            check(overOk, "overcharged shieldBoost fires with cartridge in hold")
            check(hold:count(cartDef.id) == 1, "shieldBoost consumes exactly 1 Aegis Flux Cartridge")
            local expectedOver = math.min(1000, 100 + 1000 * (boosterFit.ability.magnitude or 0.5) * 1.40)
            check(approx(defComp:getCurrentShield(), expectedOver, 0.5),
                string.format("cartridge grants +40%% shield restoration (%.1f vs %.1f)",
                    defComp:getCurrentShield(), expectedOver))
        end

        -- Afterburner duration & expiry
        local abOk = AbilitySystem:trigger(ship, "afterburner", game --[[@as Meridian]])
        check(abOk and flightComp.abilityThrustScale ~= nil and flightComp.abilityThrustScale > 1.0,
            "afterburner activates abilityThrustScale on ShipFlightControl")
        AbilitySystem:update(ship, (burnerFit.ability.duration or 5) + 0.5)
        check(flightComp.abilityThrustScale == nil, "afterburner clears abilityThrustScale on expiry")

        HeadlessEnv.setGlobal("Meridian", nil)
        Registry:destroyEntity(ship, Registry.DESTROY_MODE.DESTROY_CHILDREN)
    end
end

--------------------------------------------------------------------------------
-- 4. WeaponSystem/Capacitor: drain, recharge clamping, and reservations
--------------------------------------------------------------------------------
print("Test 4: WeaponSystem/Capacitor drain, recharge limits, and reservations")
do
    local cap = ConstructComponents.WeaponCapacitor({
        banks = {
            { id = "main", charge = 60, maxCharge = 100, chargeRate = 20 },
            { id = "aux", charge = 30, maxCharge = 50, chargeRate = 10 },
        },
    })

    -- Drain within budget across banks
    check(WeaponSystem:dischargeCapacitors(cap, 75), "dischargeCapacitors succeeds within total bank charge")
    local banks = cap:getBanks()
    check(approx(banks[1].charge, 0) and approx(banks[2].charge, 15),
        string.format("drain spills from main (%.1f) into aux (%.1f)", banks[1].charge, banks[2].charge))

    -- Refuse drain exceeding available charge without mutating banks
    check(not WeaponSystem:dischargeCapacitors(cap, 20), "dischargeCapacitors refuses cost exceeding charge")
    check(approx(banks[2].charge, 15), "failed discharge leaves remaining bank charge intact")

    -- Recharge clamps at maxCharge
    WeaponSystem:rechargeCapacitors(cap, 10.0)
    check(approx(banks[1].charge, 100) and approx(banks[2].charge, 50),
        "rechargeCapacitors clamps banks at maxCharge")

    -- Reservation isolates charge from competing discharge until released
    local firstWeaponId = WeaponRegistry._order[1]
    local weaponDef = firstWeaponId and WeaponRegistry:get(firstWeaponId) or nil
    check(weaponDef ~= nil, "WeaponRegistry provides a weapon definition")
    if weaponDef then
        local testWeapon = setmetatable({
            capacitorCost = 120,
            mountSizeClass = weaponDef.mountSizeClass,
            capacitorGroup = weaponDef.capacitorGroup,
            capacityPolicy = weaponDef.capacityPolicy,
        }, { __index = weaponDef })

        local res = WeaponSystem:reserveFirePlan(
            Enums.Weapon.FireMode.Volley,
            { shots = { "m1" } },
            { m1 = testWeapon --[[@as WeaponDefinition]] },
            cap,
            "req-1",
            "owner-1"
        )
        check(res ~= nil and res.ready == true, "reserveFirePlan reserves 120 charge across banks")
        check(not WeaponSystem:dischargeCapacitors(cap, 40),
            "dischargeCapacitors respects reserved charge (only 30 free of 150)")
        check(WeaponSystem:dischargeCapacitors(cap, 25),
            "dischargeCapacitors succeeds within unreserved headroom")
        check(WeaponSystem:releaseFireReservation(cap, "req-1", "owner-1"),
            "releaseFireReservation releases reservation")
        check(WeaponSystem:dischargeCapacitors(cap, 100),
            "released reservation charge becomes available for discharge")
    end
end

--------------------------------------------------------------------------------
-- 5. ActionBar: every active fitting, whatever slot it sits in, is on the bar
--------------------------------------------------------------------------------
print("Test 5: the action bar holds modules, auxiliaries and keystones")
do
    local ActionBar = require("Modules.Constructs.Managers.ActionBar")
    local booster = assert(Fittings:getByName("Last Light"))
    local passive = assert(Fittings:getByName("Aegis Cell"))
    local pulse = assert(Fittings:getByName("Interdiction Pulse Generator"))
    local foundry = assert(Fittings:getByName("Orbital Foundry Core"))
    local loadout = ConstructComponents.Loadout(2, 1, 1)
    loadout:setModule(1, passive)
    loadout:setModule(2, booster)
    loadout:setAuxiliary(1, pulse)
    loadout:setKeystone(1, foundry)
    check(table.concat(ActionBar.refs(loadout), " ") == "m:2 a:1 k:1",
        "an active module, auxiliary and keystone each get a ref; a passive module gets none")
    check(ActionBar.fitting(loadout, "m:2") == booster and ActionBar.fitting(loadout, "a:1") == pulse
        and ActionBar.fitting(loadout, "k:1") == foundry, "each ref leads back to its fitting")
    check(ActionBar.fitting(loadout, "a:2") == nil and ActionBar.fitting(loadout, "x:1") == nil,
        "an empty slot or an unknown ref leads to nothing")
end

print(string.format("\ntest-ship-fitting-and-fleet: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
