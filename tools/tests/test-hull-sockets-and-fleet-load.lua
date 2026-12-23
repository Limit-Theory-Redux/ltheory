--[[----------------------------------------------------------------------------
  test-hull-sockets-and-fleet-load: regression tests for medium hull socket
  alignment, legacy saved-ship oversized weapon unequip in PlayerFleet:restore,
  and NPC GunshipRecipe + LoadoutGenerator socket legality.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-hull%-sockets%-and%-fleet%-load%.lua$")
    return dir or "."
end)()

---@type { setup: fun(opts: { repoRoot?: string, loadGameConfig?: boolean, quietWarn?: boolean }) }
local HeadlessEnv = dofile(repoRoot .. "/tools/lib/headless_env.lua")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true, quietWarn = true })

require("Core.LuaExtensions.TableEx")
require("Shared.Definitions")
require("Shared.Definitions.WeaponDefs")

local Hulls = require("Shared.Registries.Hulls")
local Fittings = require("Shared.Registries.Fittings")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local GunshipRecipe = require("Modules.NPC.Managers.GunshipRecipe")
local LoadoutGenerator = require("Modules.Constructs.Managers.Generators.LoadoutGenerator")
local LoadoutComponent = require("Modules.Constructs.Components.LoadoutComponent")
local ConstructComponents = require("Modules.Constructs.Components")

local passed, failed = 0, 0

---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        print("  FAIL  " .. msg)
    end
end

-- ---------------------------------------------------------------------------
-- Test 1: Medium combat hulls have M-class ForeHeavy sockets; lance frames & IDs intact
-- ---------------------------------------------------------------------------
print("Test 1: Hull socket class alignment & permanent IDs")
do
    local mediumCombat = {
        { id = 3,  name = "Griffin" },
        { id = 4,  name = "Manticore" },
        { id = 13, name = "Basilisk" },
        { id = 14, name = "Minotaur" },
    }
    for _, spec in ipairs(mediumCombat) do
        local hull = Hulls:getByName(spec.name)
        check(hull ~= nil and hull.id == spec.id,
            string.format("%s preserves permanent hull id %d", spec.name, spec.id))
        local foreHeavy = nil
        for _, s in ipairs(hull and hull.sockets or {}) do
            if s.pairId == Enums.Weapon.MountPairId.ForeHeavy then
                foreHeavy = s
            end
        end
        check(foreHeavy ~= nil and foreHeavy.mountSizeClass == Enums.Weapon.MountSizeClass.M,
            string.format("%s ForeHeavy socket is size M", spec.name))
        if foreHeavy then
            check(not WeaponMountSizing:fits(foreHeavy.mountSizeClass, Enums.Weapon.MountSizeClass.L),
                string.format("%s ForeHeavy rejects L weapon via WeaponMountSizing:fits", spec.name))
            check(WeaponMountSizing:fits(foreHeavy.mountSizeClass, Enums.Weapon.MountSizeClass.M),
                string.format("%s ForeHeavy accepts M weapon via WeaponMountSizing:fits", spec.name))
        end
    end

    -- Non-combat mining lance frames must remain untouched (C-size ForeHeavy)
    for _, spec in ipairs({ { id = 15, name = "Bakunawa" }, { id = 16, name = "Jormungandr" } }) do
        local hull = Hulls:getByName(spec.name)
        check(hull ~= nil and hull.id == spec.id,
            string.format("%s preserves permanent hull id %d", spec.name, spec.id))
        local foreHeavy = nil
        for _, s in ipairs(hull and hull.sockets or {}) do
            if s.pairId == Enums.Weapon.MountPairId.ForeHeavy then
                foreHeavy = s
            end
        end
        check(foreHeavy ~= nil and foreHeavy.mountSizeClass == Enums.Weapon.MountSizeClass.C,
            string.format("%s retains C-size ForeHeavy lance socket", spec.name))
    end
end

-- ---------------------------------------------------------------------------
-- Test 2: PlayerFleet:restore unequips legacy L weapons on Manticore cleanly
-- ---------------------------------------------------------------------------
print("Test 2: Legacy saved ship with L weapons on Manticore unequipped to storage")
do
    local manticore = assert(Hulls:getByName("Manticore"))
    PlayerFleet:reset("Manticore")
    local ship = assert(PlayerFleet:active())

    ---@param weaponTypeId integer
    ---@return FittingDefinition|nil
    local function findWeaponFitting(weaponTypeId)
        for _, f in ipairs(Fittings:getAll()) do
            if f:isWeapon() and f.weaponId == weaponTypeId then
                return f
            end
        end
        return nil
    end

    local railFit = assert(findWeaponFitting(Enums.Weapon.Type.Railgun), "Railgun fitting missing")
    local torpFit = assert(findWeaponFitting(Enums.Weapon.Type.MissileTorpedo), "Torpedo fitting missing")
    local plasmaFit = assert(findWeaponFitting(Enums.Weapon.Type.Plasma), "Plasma fitting missing")

    -- Simulate a legacy save that had L weapons fitted in Manticore's ForeHeavy sockets
    -- alongside a valid M weapon in MidOuter.
    ship.weapons = {
        fore_heavy_port = railFit.id,
        fore_heavy_starboard = torpFit.id,
        mid_outer_port = plasmaFit.id,
    }

    -- Minimal fake entity with LoadoutComponent and turrets matching updated Manticore sockets
    local loadout = LoadoutComponent(manticore.moduleSlots, 0, 0)
    local entity = {
        _valid = true,
        isValid = function(self) return self._valid end,
        get = function(_, comp)
            if comp == ConstructComponents.Loadout then return loadout end
            return nil
        end,
        add = function(_, instance)
            loadout = instance
            return instance
        end,
    }

    ---@param mountId string
    ---@param sizeClass string
    ---@return { component: { mountSizeClass: string, getMountId: fun(): string } }
    local function makeTurret(mountId, sizeClass)
        return {
            component = {
                mountSizeClass = sizeClass,
                getMountId = function() return mountId end,
            },
        }
    end

    local turrets = {
        makeTurret("fore_heavy_port", Enums.Weapon.MountSizeClass.M),
        makeTurret("fore_heavy_starboard", Enums.Weapon.MountSizeClass.M),
        makeTurret("mid_outer_port", Enums.Weapon.MountSizeClass.M),
        makeTurret("mid_outer_starboard", Enums.Weapon.MountSizeClass.M),
    }

    local stored = {} ---@type table<integer, integer>
    local spare = {
        add = function(_, itemId, qty)
            stored[itemId] = (stored[itemId] or 0) + qty
            return qty
        end,
    }

    local returned, lost = PlayerFleet:restore(entity --[[@as Entity]], turrets --[[@as WeaponMount[] ]], spare --[[@as StockComponent]])
    check(returned == 2 and lost == 0,
        string.format("restore returned 2 oversized L weapons with 0 lost (got returned=%d, lost=%d)", returned, lost))
    check(stored[railFit.itemId] == 1,
        "legacy L Railgun moved safely into storage")
    check(stored[torpFit.itemId] == 1,
        "legacy L Torpedo moved safely into storage")
    check(ship.weapons.fore_heavy_port == nil and ship.weapons.fore_heavy_starboard == nil,
        "oversized L weapons removed from ship.weapons record")
    check(ship.weapons.mid_outer_port == plasmaFit.id,
        "legal M Plasma remains equipped in mid_outer_port")
end

-- ---------------------------------------------------------------------------
-- Test 3: GunshipRecipe + LoadoutGenerator produces valid armaments for every hull with weapons
-- ---------------------------------------------------------------------------
print("Test 3: GunshipRecipe + LoadoutGenerator socket legality across hulls")
do
    ---@type HullDefinition[]
    local armedHulls = {}
    for _, hull in pairs(Hulls:getAll()) do
        if hull.sockets and #hull.sockets > 0 then armedHulls[#armedHulls + 1] = hull end
    end
    check(#armedHulls >= 8, "the armed hulls were found")
    for _, hull in ipairs(armedHulls) do
        local hullName = hull.name
        local recipe = GunshipRecipe.build(12345, "pirate", {
            maxHealth = hull.stats.maxHealth,
            maxShield = hull.stats.maxShield,
            shieldRegen = hull.stats.shieldRegen,
            role = "pirate",
            offenseTier = 3,
        }, hull)

        -- Resolve procedural weapon mountSizeClass as WeaponGenerator does
        ---@type table<string, { weapon: { id: integer, ref: string, mountSizeClass: string }, identity: { weaponId: integer, weaponRef: string } }>
        local generatedByKey = {}
        for _, spec in ipairs(recipe.proceduralWeapons or {}) do
            local base = assert(WeaponRegistry:get(spec.args.baseWeaponId --[[@as integer]]),
                "missing base weapon: " .. tostring(spec.args.baseWeaponId))
            local weapon = {
                id = base.id,
                ref = spec.key,
                mountSizeClass = spec.args.mountSizeClass or base.mountSizeClass,
            }
            generatedByKey[spec.key] = {
                weapon = weapon,
                identity = { weaponId = weapon.id, weaponRef = weapon.ref },
            }
        end

        -- Expand mirrored socket pairs into mount records for LoadoutGenerator:build
        ---@type { mountId: string, pairId: string, zone: string, surfaceBand: string, mountSizeClass: string, mountRole: string, side: string }[]
        local mounts = {}
        if hull.sockets then
            for _, s in ipairs(hull.sockets) do
                for _, side in ipairs({ "port", "starboard" }) do
                    mounts[#mounts + 1] = {
                        mountId = s.pairId .. "_" .. side,
                        pairId = s.pairId,
                        zone = s.zone,
                        surfaceBand = s.surfaceBand,
                        mountSizeClass = s.mountSizeClass,
                        mountRole = s.mountRole,
                        side = side,
                    }
                end
            end
        end

        local ok, resultOrErr = pcall(function()
            ---@param entry { generatedKey: string }
            ---@return { id: integer, ref: string, mountSizeClass: string }
            ---@return { weaponId: integer, weaponRef: string }
            return LoadoutGenerator:build(mounts, nil, recipe.loadoutPolicy, function(entry)
                local gen = assert(generatedByKey[entry.generatedKey],
                    "missing generated weapon: " .. tostring(entry.generatedKey))
                return gen.weapon, gen.identity
            end)
        end)
        check(ok, string.format("GunshipRecipe + LoadoutGenerator succeeded for %s (%s)",
            hullName, ok and "ok" or tostring(resultOrErr)))
        if ok and resultOrErr then
            ---@type { resolvedLoadout?: { mountId: string, weapon: { mountSizeClass: string } }[] }
            local result = resultOrErr
            local allFit = true
            for _, resolved in ipairs(result.resolvedLoadout or {}) do
                local mountSize = nil
                for _, m in ipairs(mounts) do
                    if m.mountId == resolved.mountId then mountSize = m.mountSizeClass end
                end
                if not WeaponMountSizing:fits(mountSize, resolved.weapon.mountSizeClass) then
                    allFit = false
                end
            end
            check(allFit, string.format("all resolved weapons on %s satisfy WeaponMountSizing:fits", hullName))
        end
    end
end

-- ---------------------------------------------------------------------------
-- Test 4: L & C capacitor draw scales for large/capital vs smaller reactors
-- ---------------------------------------------------------------------------
print("Test 4: Weapon capacitor draw scaling across reactor classes")
do
    local rail = assert(WeaponRegistry:get(Enums.Weapon.Type.Railgun))
    local torp = assert(WeaponRegistry:get(Enums.Weapon.Type.MissileTorpedo))
    local sunspr = assert(WeaponRegistry:get(Enums.Weapon.Type.CapitalBeam))
    local hydra = assert(Hulls:getByName("Hydra"))
    local leviathan = assert(Hulls:getByName("Leviathan"))
    local griffin = assert(Hulls:getByName("Griffin"))

    local railCapRate = rail.capacitorCost / rail.cooldown
    local torpCapRate = torp.capacitorCost / torp.cooldown
    local sunsprCapRate = sunspr.capacitorCost / sunspr.cooldown

    check(4 * railCapRate < hydra.capacitor.chargeRate,
        string.format("Hydra (%.0f cap/s) sustains 4x Railgun (%.1f cap/s)",
            hydra.capacitor.chargeRate, 4 * railCapRate))
    check(4 * torpCapRate < hydra.capacitor.chargeRate,
        string.format("Hydra (%.0f cap/s) sustains 4x Torpedo (%.1f cap/s)",
            hydra.capacitor.chargeRate, 4 * torpCapRate))
    check(2 * sunsprCapRate + 2 * railCapRate < leviathan.capacitor.chargeRate,
        string.format("Leviathan (%.0f cap/s) sustains 2x Sunspear + 2x Railgun (%.1f cap/s)",
            leviathan.capacitor.chargeRate, 2 * sunsprCapRate + 2 * railCapRate))
    check(4 * railCapRate > griffin.capacitor.chargeRate,
        string.format("4x Railgun (%.1f cap/s) exceeds Griffin reactor (%.0f cap/s)",
            4 * railCapRate, griffin.capacitor.chargeRate))
    check(2 * sunspr.capacitorCost <= leviathan.capacitor.maxCharge,
        string.format("Leviathan capacitor (%.0f) supports 2x Sunspear volley (%.0f)",
            leviathan.capacitor.maxCharge, 2 * sunspr.capacitorCost))
end

print(string.format("\ntest-hull-sockets-and-fleet-load: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
