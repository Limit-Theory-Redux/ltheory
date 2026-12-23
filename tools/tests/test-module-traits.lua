--[[----------------------------------------------------------------------------
  test-module-traits: what modules do beyond raising a stat
  (Modules/Constructs/Systems/ModuleTraits.lua and the abilities that came with
  them), fitted by name to real ships.

  Usage:
      luajit tools/tests/test-module-traits.lua
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-module%-traits%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
local env = HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })

local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Fittings = require("Shared.Registries.Fittings")
local ShipFittingSystem = require("Modules.Constructs.Systems.ShipFittingSystem")
local AbilitySystem = require("Modules.Constructs.Systems.AbilitySystem")
local ModuleTraits = require("Modules.Constructs.Systems.ModuleTraits")
local FitPreview = require("UI.HmGui.Views.Gameplay.StationTabs.FitPreview")
local FlightModifierHelper = require("Modules.Constructs.Systems.FlightModifierHelper")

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
---@return boolean
local function near(a, b) return math.abs(a - b) < 1e-3 end

---@param name string
---@return FittingDefinition
local function fitting(name) return (assert(Fittings:getByName(name), name)) end

--- A ship with these fitted, at `x` game units along the axis.
---@param x number
---@param names string[] modules, then any keystone
---@param mounts? { mountId: string, sizeClass: string, weaponId?: string|integer }[]
---@return Entity ship, DefenseComponent defense, HealthComponent health, LoadoutComponent loadout
local function shipWith(x, names, mounts)
    local ship = env.makeMockShip({ name = "Traits", hullClass = "C", moduleSlots = 6, health = 1000, shield = 1000,
        shieldRegen = 10, armor = 0, pos = { x = x, y = 0, z = 0 }, mounts = mounts })
    local loadout = assert(ship:get(ConstructComponents.Loadout))
    loadout:setKeystoneSlots(1)
    loadout:setAuxiliarySlots(1)
    local slot = 0
    for _, name in ipairs(names) do
        local def = fitting(name)
        if def:isKeystone() then
            loadout:setKeystone(1, def)
        elseif def:isAuxiliary() then
            loadout:setAuxiliary(1, def)
        else
            slot = slot + 1
            loadout:setModule(slot, def)
        end
    end
    ShipFittingSystem:apply(ship)
    local defense = assert(ship:get(ConstructComponents.Defense))
    local health = assert(ship:get(CoreComponents.Health))
    defense:setCurrentShield(defense:getMaxShield())
    health:setCurrentHealth(health:getMaxHealth())
    return ship, defense, health, loadout
end

print("1. Passive modules")
do
    local ship, _, health = shipWith(0, { "Nightmare Spur" })
    check(near(ModuleTraits.thrustScale(ship, 0), 1), "Nightmare Spur: nothing at full hull")
    health:setCurrentHealth(health:getMaxHealth() * 0.5)
    check(near(ModuleTraits.thrustScale(ship, 0), 1.35), "Nightmare Spur: half its 70% at half hull")

    ship = shipWith(0, { "Gravewalk Drive" })
    check(near(ModuleTraits.thrustScale(ship, 0), 1) and near(ModuleTraits.thrustScale(ship, 1), 1.9),
        "Gravewalk Drive: nothing in deep space, all of it at the bottom of a well")

    local _, defense = shipWith(0, { "Penitent Plating" })
    local shielded = defense:getArmor()
    defense:setCurrentShield(0)
    local bare = defense:applyDamage(100)
    check(near(shielded, 2) and near(bare, 100 * 10 / (10 + 16)), "Penitent Plating: 14 armor more once the shield is down")

    ship, _, health = shipWith(0, { "Ossuary Bulkheads" })
    health:setCurrentHealth(100)
    ModuleTraits.onSalvage(ship, 2)
    check(near(health:getCurrentHealth(), 100 + health:getMaxHealth() * 0.08), "Ossuary Bulkheads: 4% of the hull a unit salvaged")
end

print("2. Taking a hit")
do
    local ship, defense, health = shipWith(0, { "Mournveil" })
    local all = defense:getMaxShield() + health:getMaxHealth()
    check(near(ModuleTraits.incoming(ship, all * 0.1, "rail"), all * 0.1), "Mournveil: a small hit passes")
    check(ModuleTraits.incoming(ship, all * 0.5, "rail") == 0, "Mournveil: a huge one is swallowed")
    check(ModuleTraits.incoming(ship, all * 0.5, "rail") > 0, "Mournveil: then it is dark")

    ship, defense, health = shipWith(0, { "Ashen Mantle" })
    all = defense:getMaxShield() + health:getMaxHealth()
    local first = ModuleTraits.incoming(ship, all * 0.1, "laser")
    for _ = 1, 20 do ModuleTraits.incoming(ship, all * 0.1, "laser") end
    check(near(first, all * 0.1) and near(ModuleTraits.incoming(ship, 100, "laser"), 68),
        "Ashen Mantle: learns a weapon that keeps hitting, to 32%")
    check(near(ModuleTraits.incoming(ship, 100, "torpedo"), 100), "Ashen Mantle: and knows nothing of the others")

    ship = shipWith(0, { "Thornward" })
    local close, closeShield = shipWith(1, {})
    local far, farShield = shipWith(5, {})
    ModuleTraits.struck(ship, close, 100)
    ModuleTraits.struck(ship, far, 100)
    check(near(closeShield:getMaxShield() - closeShield:getCurrentShield(), 18), "Thornward: 18% back at an attacker 10 km off")
    check(farShield:getCurrentShield() == farShield:getMaxShield(), "Thornward: nothing at one 50 km off")

    local flagship, lent = shipWith(0, { "Hollow Crown" })
    local escort, own = shipWith(1, {})
    local flight = assert(escort:get(ConstructComponents.ShipFlightControl))
    flight.shieldPatron = flagship
    check(near(ModuleTraits.incoming(escort, 100, nil), 100), "Hollow Crown: an escort's own shield goes first")
    own:setCurrentShield(0)
    local before = lent:getCurrentShield()
    check(ModuleTraits.incoming(escort, 100, nil) == 0 and near(before - lent:getCurrentShield(), 100),
        "Hollow Crown: then the flagship's takes the hit")
end

print("3. Abilities")
do
    AbilitySystem:reset()
    local ship, defense, health = shipWith(0, { "Barrow Anchor", "Bloodprice Covenant", "Baleful Eye", "Overdue Clock" })
    local target = shipWith(1, {})
    local game = env.makeMockGame({ playerShip = ship, seed = 7 })
    game.target = target
    local meridian = game --[[@as Meridian]]
    local flight = assert(ship:get(ConstructComponents.ShipFlightControl))

    check(AbilitySystem:trigger(ship, "barrowAnchor", meridian) and near(flight.rooted or 1, 0.35)
        and FlightModifierHelper.abilitySpeedMultiplier(ship) == 0, "Barrow Anchor: a third of a hit gets through, engines cut")
    AbilitySystem:update(ship, 11)
    check(flight.rooted == nil and FlightModifierHelper.abilitySpeedMultiplier(ship) == 1, "Barrow Anchor: lifts on its own")

    check(AbilitySystem:trigger(ship, "balefulEye", meridian) and near(FlightModifierHelper.curse(target), 0.7),
        "Baleful Eye: the target's guns do 30% less")

    local capacitor = ConstructComponents.WeaponCapacitor({ banks = { { maxCharge = 200, charge = 0, chargeRate = 1 } } })
    ---@type table<string, WeaponCapacitorComponent>
    local battery = { weaponCapacitor = capacitor }
    meridian.playerBattery = battery --[[@as WeaponBattery]]
    local bank = assert(capacitor:getBanks()[1])
    bank.charge = 0
    local full = defense:getCurrentShield()
    check(AbilitySystem:trigger(ship, "bloodprice", meridian) and near(bank.charge, 100)
        and near(full - defense:getCurrentShield(), defense:getMaxShield() * 0.25),
        "Bloodprice Covenant: a quarter of the shield buys half the capacitor")

    defense:setCurrentShield(defense:getMaxShield())
    for _ = 1, 10 do ModuleTraits.update(ship, 1) end
    defense:setCurrentShield(0)
    health:setCurrentHealth(50)
    for _ = 1, 3 do ModuleTraits.update(ship, 1) end
    check(AbilitySystem:trigger(ship, "overdueClock", meridian) and near(defense:getCurrentShield(), defense:getMaxShield())
        and near(health:getCurrentHealth(), health:getMaxHealth()), "Overdue Clock: shield and hull as they were 8 s ago")
end

print("4. After a kill")
do
    AbilitySystem:reset()
    local ship = shipWith(0, { "Warhorn Array" })
    local ally = shipWith(1, {})
    local game = env.makeMockGame({ playerShip = ship })
    local meridian = game --[[@as Meridian]]
    ---@type table<string, Entity|string>
    local record = { entity = ally, faction = require("Modules.NPC.Factions").Player }
    ---@type table<string, NpcRecord[]|table<Entity, NpcRecord>>
    local npcs = { records = { record --[[@as NpcRecord]] }, byEntity = {} }
    meridian.npcs = npcs --[[@as NpcSystem]]
    ModuleTraits.onKill(ship, meridian)
    local flight = assert(ally:get(ConstructComponents.ShipFlightControl))
    check(near(flight.fireControlTrack or 1, 1.35), "Warhorn Array: an ally 10 km off tracks 35% better")
    AbilitySystem:update(ally, 13)
    check(flight.fireControlTrack == nil, "Warhorn Array: for 12 s")
end

print("5. Keystones")
do
    local ship, defense = shipWith(0, { "Famine Heart" })
    defense:setCurrentShield(0)
    defense:update(10)
    check(defense:getCurrentShield() == 0, "Famine Heart: the shield never recharges")
    ModuleTraits.onKill(ship, env.makeMockGame({ playerShip = ship }) --[[@as Meridian]])
    check(near(defense:getCurrentShield(), defense:getMaxShield() * 0.45), "Famine Heart: a kill restores 45% of it")

    local vowed, _, _, loadout = shipWith(0, { "Vow Engine" }, {
        { mountId = "a_small", sizeClass = "s" }, { mountId = "b_large", sizeClass = "l" }, { mountId = "c_large", sizeClass = "l" },
    })
    loadout:setWeapon("a_small", fitting("Rimefrost Projector"))
    loadout:setWeapon("b_large", fitting("Ribsplitter"))
    loadout:setWeapon("c_large", fitting("Nail Driver"))
    local stats = ShipFittingSystem:apply(vowed)
    local firing = {} ---@type string[]
    for _, mount in ipairs(ShipFittingSystem:mounts(vowed)) do
        if not mount.turret.silenced then firing[#firing + 1] = mount.mountId end
    end
    check(#firing == 1 and firing[1] == "b_large", "Vow Engine: only the largest gun fires")
    local alone = FitPreview.figures({ weaponDamage = 1 }, { fitting("Ribsplitter") }, 0)
    local sworn = FitPreview.figures(stats, loadout:listAll(), 0)
    check(near(sworn.dps or 0, (alone.dps or 0) * 2), "Vow Engine: the refit page shows that gun alone, at double damage")
    loadout:setKeystone(1, nil)
    ShipFittingSystem:apply(vowed)
    local silent = 0
    for _, mount in ipairs(ShipFittingSystem:mounts(vowed)) do if mount.turret.silenced then silent = silent + 1 end end
    check(silent == 0, "Vow Engine: taken off, every gun fires again")
end

print(string.format("\ntest-module-traits: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
