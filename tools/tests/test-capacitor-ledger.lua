--[[----------------------------------------------------------------------------
  test-capacitor-ledger: headless LuaJIT regression & allocation test for
  WeaponSystem/Capacitor:
    1. Zero-allocation empty-ledger fast path on rechargeCapacitors and
       refreshCapacitorReservations.
    2. Multi-bank candidate preference and demand priority ordering.
    3. Competing reservations, refresh promotion on recharge, and discharge
       isolation across multiple banks.
    4. commitFireReservation success, failure, and scratch-table cleanup.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-capacitor%-ledger%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })

local ConstructComponents = require("Modules.Constructs.Components")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")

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

local baseWeaponId = assert(WeaponRegistry._order[1], "WeaponRegistry must contain at least one weapon")
local baseWeapon = assert(WeaponRegistry:get(baseWeaponId), "WeaponRegistry must resolve first weapon")

---@param overrides { capacitorCost: number, mountSizeClass?: string, capacitorGroup?: integer }
---@return WeaponDefinition
local function makeWeapon(overrides)
    return setmetatable({
        capacitorCost = overrides.capacitorCost,
        mountSizeClass = overrides.mountSizeClass,
        capacitorGroup = overrides.capacitorGroup,
        capacityPolicy = nil,
    }, { __index = baseWeapon }) --[[@as WeaponDefinition]]
end

--------------------------------------------------------------------------------
-- 1. Zero-allocation empty-ledger fast path
--------------------------------------------------------------------------------
print("Test 1: Zero-allocation empty-ledger fast path")
do
    local cap = ConstructComponents.WeaponCapacitor({
        banks = {
            { id = "laser", groupId = Enums.Weapon.CapacitorGroup.Laser, charge = 50, maxCharge = 200, chargeRate = 10 },
            { id = "plasma", groupId = Enums.Weapon.CapacitorGroup.Plasma, charge = 50, maxCharge = 200, chargeRate = 10 },
        },
    })

    -- Warm up before measuring
    for _ = 1, 20 do
        WeaponSystem:rechargeCapacitors(cap, 1 / 60)
    end

    if jit then jit.off() end
    collectgarbage("collect")
    collectgarbage("stop")
    local beforeKb = collectgarbage("count")
    for _ = 1, 2000 do
        WeaponSystem:rechargeCapacitors(cap, 1 / 60)
    end
    local afterKb = collectgarbage("count")
    collectgarbage("restart")
    if jit then jit.on() end

    local allocatedKb = afterKb - beforeKb
    check(allocatedKb < 0.01,
        string.format("empty-ledger rechargeCapacitors allocates 0 KB over 2000 ticks (got %.4f KB)", allocatedKb))
end

--------------------------------------------------------------------------------
-- 2. Multi-bank candidate preference and demand priority ordering
--------------------------------------------------------------------------------
print("Test 2: Multi-bank candidate preference and demand priority ordering")
do
    local cap = ConstructComponents.WeaponCapacitor({
        banks = {
            {
                id = "flex_shared",
                groupId = Enums.Weapon.CapacitorGroup.Laser,
                supportedSizeClasses = { "s", "m", "l" },
                charge = 100,
                maxCharge = 100,
                chargeRate = 0,
            },
            {
                id = "exact_small_laser",
                groupId = Enums.Weapon.CapacitorGroup.Laser,
                supportedSizeClasses = { "s" },
                charge = 60,
                maxCharge = 60,
                chargeRate = 0,
            },
            {
                id = "exact_large_plasma",
                groupId = Enums.Weapon.CapacitorGroup.Plasma,
                supportedSizeClasses = { "l" },
                charge = 80,
                maxCharge = 80,
                chargeRate = 0,
            },
        },
    })

    local smallLaser = makeWeapon({
        capacitorCost = 50,
        mountSizeClass = "s",
        capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
    })
    local largePlasma = makeWeapon({
        capacitorCost = 120,
        mountSizeClass = "l",
        capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    })

    local res = WeaponSystem:reserveFirePlan(
        Enums.Weapon.FireMode.Volley,
        { shots = { "m_small", "m_large" } },
        { m_small = smallLaser, m_large = largePlasma },
        cap,
        "prio-1",
        "owner-prio"
    )
    check(res.ready == true, "multi-bank volley reservation is ready")

    local smallUsedExact = false
    local largeUsedExactAndFlex = 0
    for _, alloc in ipairs(res.allocations or {}) do
        if alloc.mountId == "m_small" and alloc.bankId == "exact_small_laser" and approx(alloc.amount, 50) then
            smallUsedExact = true
        elseif alloc.mountId == "m_large" then
            largeUsedExactAndFlex = largeUsedExactAndFlex + alloc.amount
        end
    end
    check(smallUsedExact, "small laser draws from exact_small_laser before flex_shared")
    check(approx(largeUsedExactAndFlex, 120), "large plasma splits across exact_large_plasma and flex_shared")

    check(WeaponSystem:commitFireReservation(cap, "prio-1", "owner-prio"),
        "commitFireReservation succeeds for multi-bank split volley")
    local banks = cap:getBanks()
    check(approx(banks[1].charge, 60) and approx(banks[2].charge, 10) and approx(banks[3].charge, 0),
        string.format("bank charges updated accurately (flex=%.1f exactS=%.1f exactL=%.1f)",
            banks[1].charge, banks[2].charge, banks[3].charge))
end

--------------------------------------------------------------------------------
-- 3. Competing reservations, refresh promotion, and discharge isolation
--------------------------------------------------------------------------------
print("Test 3: Competing reservations, refresh promotion, and discharge isolation")
do
    local cap = ConstructComponents.WeaponCapacitor({
        banks = {
            { id = "b1", charge = 60, maxCharge = 100, chargeRate = 25 },
            { id = "b2", charge = 40, maxCharge = 100, chargeRate = 25 },
        },
    })

    local w80 = makeWeapon({ capacitorCost = 80, mountSizeClass = "m" })
    local w60 = makeWeapon({ capacitorCost = 60, mountSizeClass = "m" })

    local resA = WeaponSystem:reserveFirePlan(
        Enums.Weapon.FireMode.Volley,
        { shots = { "a1" } },
        { a1 = w80 },
        cap,
        "req-a",
        "owner-a"
    )
    check(resA.ready == true, "owner-a reserves 80 of 100 available charge")

    local resB = WeaponSystem:reserveFirePlan(
        Enums.Weapon.FireMode.Volley,
        { shots = { "b1" } },
        { b1 = w60 },
        cap,
        "req-b",
        "owner-b"
    )
    check(resB.ready == false and approx(resB.allocated, 20),
        "owner-b only gets remaining 20 unreserved charge and is not ready")

    check(not WeaponSystem:dischargeCapacitors(cap, 1),
        "dischargeCapacitors refuses drain when all 100 charge is reserved across owners")

    -- Recharge 1.0s (+25 per bank = +50 total, now 150 total >= 140 needed)
    WeaponSystem:rechargeCapacitors(cap, 1.0)
    local refreshedB = cap:getReservation("req-b")
    check(refreshedB ~= nil and refreshedB.ready == true,
        "rechargeCapacitors refreshes ledger and promotes owner-b to ready")

    check(WeaponSystem:dischargeCapacitors(cap, 10),
        "dischargeCapacitors allows draining exact 10 unreserved headroom")
    check(not WeaponSystem:dischargeCapacitors(cap, 1),
        "dischargeCapacitors blocks draining into reserved charge")

    check(WeaponSystem:commitFireReservation(cap, "req-a", "owner-a"),
        "owner-a commits after recharge")
    check(WeaponSystem:commitFireReservation(cap, "req-b", "owner-b"),
        "owner-b commits after recharge")
    local banks = cap:getBanks()
    check(approx(banks[1].charge + banks[2].charge, 0),
        "total remaining charge is 0 after both commits and unreserved drain")
end

--------------------------------------------------------------------------------
-- 4. commitFireReservation failure paths & scratch cleanup
--------------------------------------------------------------------------------
print("Test 4: commitFireReservation failure paths and scratch cleanup")
do
    local cap = ConstructComponents.WeaponCapacitor({
        banks = {
            { id = "main", charge = 100, maxCharge = 100, chargeRate = 0 },
        },
    })
    local w50 = makeWeapon({ capacitorCost = 50, mountSizeClass = "s" })

    local res = WeaponSystem:reserveFirePlan(
        Enums.Weapon.FireMode.Volley,
        { shots = { "m1" } },
        { m1 = w50 },
        cap,
        "req-fail",
        "owner-1"
    )
    check(res.ready == true, "reservation ready before failure tests")

    check(not WeaponSystem:commitFireReservation(cap, "req-fail", "wrong-owner"),
        "commitFireReservation rejects mismatched owner")

    -- Externally drop bank charge below reserved amount
    cap:getBanks()[1].charge = 10
    check(not WeaponSystem:commitFireReservation(cap, "req-fail", "owner-1"),
        "commitFireReservation fails when bank charge dropped below reserved amount")
    check(approx(cap:getBanks()[1].charge, 10),
        "failed commit leaves bank charge untouched")

    -- Restore charge and verify commit succeeds cleanly (scratch tables were cleared)
    cap:getBanks()[1].charge = 80
    check(WeaponSystem:commitFireReservation(cap, "req-fail", "owner-1"),
        "commitFireReservation succeeds after charge restored and scratch tables cleared")
    check(approx(cap:getBanks()[1].charge, 30),
        "subsequent commit deducts exact reserved amount")
end

print(string.format("\ntest-capacitor-ledger: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
