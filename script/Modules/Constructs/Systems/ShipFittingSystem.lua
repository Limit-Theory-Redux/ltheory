local Fittings = require("Shared.Registries.Fittings")
local FittingDefinition = require("Shared.Types.FittingDefinition")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
local Copy = require("Shared.Copy")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local ModuleTraits = require("Modules.Constructs.Systems.ModuleTraits")

--- Fitting a ship out: taking a weapon or a module out of a hangar and
--- bolting it on, taking it off again, and working out what the ship is
--- after.
---
--- The rules:
---  * A fitting is an item. Fitting takes one unit out of the store it comes
---    from; unfitting puts one back. Nothing is created.
---  * A weapon goes in a mount of its size class or bigger (a railgun does
---    not fit a medium mount; a pulse turret in a large one is a waste but
---    allowed). The mount's turret then resolves that weapon every frame, so
---    the gun *is* what was fitted.
---  * A module goes in any free slot (the hull decides how many there are)
---    of a hull its size class or bigger: S, M, L, C, as EVE has them. A C
---    module (the jump drive) goes only in a capital.
---  * `apply` works the stats out from the hull's base and the fit, every
---    time either changes: `add` effects summed, `scale` effects multiplied,
---    then written to the ship's components. Nothing else writes those, so a
---    refit can be undone exactly.
---@class (exact) ShipFittingSystem
---@field CLASS_NAMES table<string, string>
---@field formatMountName fun(mountId: string|nil): string
local ShipFittingSystem = {}

local Stat = FittingDefinition.Stat

--- Hull and module size classes, smallest first.
local CLASS_ORDER = { S = 1, M = 2, L = 3, C = 4 }
ShipFittingSystem.CLASS_NAMES = { S = "small", M = "medium", L = "large", C = "capital" }

---@param sizeClass string|nil
---@return string|nil
local function className(sizeClass)
    if type(sizeClass) ~= "string" then return nil end
    return ShipFittingSystem.CLASS_NAMES[string.upper(sizeClass)]
end

--- The base stats a ship starts from, before anything is fitted. Kept on the
--- loadout the first time `apply` runs, so taking a module off puts the ship
--- back exactly where it was.
---@param ship Entity
---@param loadout LoadoutComponent
---@return table<string, number>
local function baseStats(ship, loadout)
    if loadout.base then return loadout.base end
    local defense = ship:get(ConstructComponents.Defense)
    local health = ship:get(CoreComponents.Health)
    loadout.base = {
        maxShield = defense and defense:getMaxShield() or 0,
        shieldRegen = defense and defense:getShieldRegen() or 0,
        armor = defense and defense:getArmor() or 0,
        maxHealth = health and health:getMaxHealth() or 0,
        cargoMass = loadout.baseCargoMass or 0,
    }
    return loadout.base
end

--- What the hull and everything on it come to.
---@param ship Entity
---@param parts? FittingDefinition[] what to work out in place of what is fitted (a refit being weighed up)
---@return table<string, number> stats
function ShipFittingSystem:computeStats(ship, parts)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return {} end
    local base = baseStats(ship, loadout)

    local stats = {
        [Stat.MaxShield] = base.maxShield,
        [Stat.ShieldRegen] = base.shieldRegen,
        [Stat.Armor] = base.armor,
        [Stat.MaxHealth] = base.maxHealth,
        [Stat.CargoMass] = base.cargoMass,
        [Stat.Thrust] = 1,
        [Stat.Turn] = 1,
        [Stat.ScanRange] = 1,
        [Stat.MiningRate] = 1,
        -- The books a trader can read from here: the configured reach, which
        -- a datalink module adds to
        [Stat.MarketReach] = Config.game.market and Config.game.market.remoteJumps or 0,
        -- Hunting: how far off signatures show, and how closely they are placed
        [Stat.SignatureRange] = 1,
        [Stat.SignatureAccuracy] = 1,
        -- No jump drive, no reach
        [Stat.JumpRange] = 0,
        -- Smuggler's hold: tonnes a security scan cannot see
        [Stat.HiddenCargo] = 0,
        [Stat.WeaponDamage] = 1,
        [Stat.WeaponTracking] = 1,
        [Stat.WeaponRange] = 1,
        [Stat.ShieldResist] = 0,
        [Stat.WarpSpool] = 1,
    }

    -- Smooth diminishing returns when stacking multiple positive bonuses to the
    -- same stat (1st = 100%, 2nd = 82%, 3rd = 58%, 4th = 34%, 5th+ = 18%).
    -- Negative tradeoffs still apply in full so diverse builds beat pure stacking.
    local STACK_PENALTY = { 1.00, 0.82, 0.58, 0.34, 0.18 }
    local addPos = {} ---@type table<string, number[]>
    local scalePos = {} ---@type table<string, number[]>

    ---@type FittingDefinition[]
    local fitted = {}
    for i, def in ipairs(parts or loadout:listAll()) do fitted[i] = def end
    -- What the hull does by itself goes with whatever is fitted
    if loadout.trait then fitted[#fitted + 1] = loadout.trait end
    for _, def in ipairs(fitted) do
        local addEffects = def.effects and def.effects.add
        if addEffects then
            for stat, value in pairs(addEffects) do
                if value > 0 then
                    addPos[stat] = addPos[stat] or {}
                    addPos[stat][#addPos[stat] + 1] = value
                else
                    stats[stat] = (stats[stat] or 0) + value
                end
            end
        end
    end
    for stat, list in pairs(addPos) do
        table.sort(list, function(a, b) return a > b end)
        for i, v in ipairs(list) do
            local mult = STACK_PENALTY[i] or STACK_PENALTY[#STACK_PENALTY]
            stats[stat] = (stats[stat] or 0) + v * mult
        end
    end

    for _, def in ipairs(fitted) do
        local scaleEffects = def.effects and def.effects.scale
        if scaleEffects then
            for stat, value in pairs(scaleEffects) do
                if value > 1 then
                    scalePos[stat] = scalePos[stat] or {}
                    scalePos[stat][#scalePos[stat] + 1] = value
                else
                    stats[stat] = (stats[stat] or 1) * value
                end
            end
        end
    end
    for stat, list in pairs(scalePos) do
        table.sort(list, function(a, b) return a > b end)
        for i, v in ipairs(list) do
            local mult = STACK_PENALTY[i] or STACK_PENALTY[#STACK_PENALTY]
            stats[stat] = (stats[stat] or 1) * (1 + (v - 1) * mult)
        end
    end

    -- The player's own ship: their faction's hull refit (SovereignResearch)
    if loadout.flownByPlayer then
        local scale, add = require("Modules.NPC.SovereignResearch"):shipEffects()
        for stat, value in pairs(add) do stats[stat] = (stats[stat] or 0) + value end
        for stat, value in pairs(scale) do stats[stat] = (stats[stat] or 1) * value end
    end
    return stats
end

--- Work the fit out and write it to the ship. Call it after any change to
--- the loadout.
---@param ship Entity
---@return table<string, number> stats
function ShipFittingSystem:apply(ship)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return {} end
    local stats = self:computeStats(ship)
    loadout:setStats(stats)

    -- Shields, armour and hull
    local defense = ship:get(ConstructComponents.Defense)
    if defense then
        local maxShield = math.max(0, math.floor(stats[Stat.MaxShield] + 0.5))
        defense:setMaxShield(maxShield)
        defense:setShieldRegen(stats[Stat.ShieldRegen])
        defense:setArmor(stats[Stat.Armor])
        defense:setShieldResist(stats[Stat.ShieldResist] or 0)
        defense:setExposedArmor(stats[Stat.ExposedArmor] or 0)
    end
    local health = ship:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(math.max(1, math.floor(stats[Stat.MaxHealth] + 0.5)))
    end

    -- Handling: the flight system reads these scales
    local flight = ship:get(ConstructComponents.ShipFlightControl)
    if flight then
        flight.fitThrustScale = stats[Stat.Thrust]
        flight.fitTurnScale = stats[Stat.Turn]
    end

    -- The guns & mounted tools: each mount's turret resolves whatever is fitted
    -- and swaps its 3D turret model to match (including tools like Mining Laser Mk I,
    -- Tractor Beam Mk I, Nebula Siphon, Sunwell Collector).
    local canRender = rawget(_G, "Mesh") ~= nil
    local RenderComp = canRender and require("Modules.Rendering.Components").Render or nil
    local WeaponRegistry = canRender and require("Shared.Registries.WeaponRegistry") or nil
    local WeaponModels = canRender and require("Shared.Gen.Models.WeaponModels") or nil

    local sworn = ModuleTraits.swornMount(loadout)
    for _, mount in ipairs(self:mounts(ship)) do
        local def = loadout:getWeapon(mount.mountId)
        mount.turret.silenced = sworn ~= nil and mount.mountId ~= sworn or nil
        if def and def.weaponId then
            mount.turret.weaponId = def.weaponId
            mount.turret.weaponRef = nil
        end
        if canRender and RenderComp and WeaponRegistry and WeaponModels and mount.entity and mount.entity:isValid() then
            local rend = mount.entity:get(RenderComp)
            local turret = mount.turret
            if rend and turret then
                local toolKind = def and def.tool and def.tool.kind or nil
                local weaponDef = WeaponRegistry:resolveIdentity(turret.weaponId, turret.weaponRef)
                local ok, meshes = pcall(WeaponModels.getTurretMeshes, weaponDef, toolKind)
                if ok and meshes then
                    rend:setMeshes(meshes)
                end
                if mount.body and weaponDef and weaponDef.turretScale and not toolKind then
                    mount.body:setScale(math.max(weaponDef.turretScale, mount.minimumTurretScale or 0))
                elseif mount.body and toolKind then
                    -- The Lunar Lance is a capital-sized array, not a tool head
                    local toolScale = toolKind == "planet" and 0.0015 or toolKind == "moon" and 0.0011 or 0.00062
                    mount.body:setScale(math.max(toolScale, mount.minimumTurretScale or 0))
                end
            end
        end
    end

    -- External fitted modules: rebuild bolt-on module pods onto the ship's
    -- RenderComponent without touching its base hull meshes.
    if canRender and ship.get then
        local rend = ship:get(RenderComp)
        if rend then
            if not ship._baseRenderMeshes then
                local existing = rend:getMeshes() or {}
                ---@type MeshWithMaterial[]
                local base = {}
                for i = 1, #existing do base[i] = existing[i] end
                ship._baseRenderMeshes = base
            end
            local shipData = ship:get(ConstructComponents.ShipData)
            local meta = shipData and shipData:getGenerationMetadata()
            local dims = meta and meta.dimensions or nil
            local ModuleModels = require("Shared.Gen.Models.ModuleModels")
            local ok, modMeshes = pcall(ModuleModels.buildForLoadout, loadout, dims)
            ---@type MeshWithMaterial[]
            local combined = {}
            for i = 1, #ship._baseRenderMeshes do
                combined[#combined + 1] = ship._baseRenderMeshes[i]
            end
            if ok and modMeshes then
                for i = 1, #modMeshes do
                    combined[#combined + 1] = modMeshes[i]
                end
            end
            rend:setMeshes(combined)
        end
    end
    return stats
end

--- Human-readable name for a weapon mount id (e.g. `mid_pd_port` -> `Port Midships Point Defense`).
local MOUNT_SIDE = {
    port = "Port",
    starboard = "Starboard",
    stbd = "Starboard",
    center = "Centerline",
    centre = "Centerline",
}
local MOUNT_TOKEN = {
    fore = "Bow",
    mid = "Midships",
    aft = "Stern",
    pd = "Point Defense",
    outer = "Outer",
    inner = "Inner",
    heavy = "Heavy",
    flak = "Flak",
    railgun = "Railgun",
    battery = "Battery",
    spinal = "Spinal",
    dorsal = "Dorsal",
    ventral = "Ventral",
    bottom = "Ventral",
    top = "Dorsal",
    underside = "Ventral",
    broadside = "Broadside",
    turret = "Turret",
    bay = "Bay",
}

---@param mountId string|nil
---@return string
function ShipFittingSystem.formatMountName(mountId)
    if not mountId or mountId == "" then return "Weapon Mount" end
    ---@type string|nil
    local side = nil
    ---@type string|nil
    local surface = nil
    ---@type string[]
    local parts = {}
    for tok in tostring(mountId):lower():gmatch("[^_%-%s]+") do
        if MOUNT_SIDE[tok] then
            side = MOUNT_SIDE[tok]
        elseif tok == "bottom" or tok == "ventral" or tok == "underside" or tok == "top" or tok == "dorsal" then
            surface = MOUNT_TOKEN[tok]
        else
            parts[#parts + 1] = MOUNT_TOKEN[tok] or (tok:sub(1, 1):upper() .. tok:sub(2))
        end
    end
    ---@type string[]
    local out = {}
    if side then out[#out + 1] = side end
    if surface then out[#out + 1] = surface end
    for _, p in ipairs(parts) do out[#out + 1] = p end
    return #out > 0 and table.concat(out, " ") or tostring(mountId)
end

--- The ship's weapon mounts: `{ mountId, sizeClass, turret, entity, body }` each, in a
--- stable order.
---@param ship Entity
---@return { mountId: string, sizeClass: string|nil, turret: TurretComponent, entity: Entity|nil, body: RigidBody|nil, minimumTurretScale: number|nil }[]
function ShipFittingSystem:mounts(ship)
    ---@type { mountId: string, sizeClass: string|nil, turret: TurretComponent, entity: Entity|nil, body: RigidBody|nil, minimumTurretScale: number|nil }[]
    local rows = {}
    ---@type WeaponMount[]|nil
    local handle = ship.turretHandles or ship.turrets
    if handle then
        for _, turret in ipairs(handle) do
            local component = turret.component or turret
            if component and component.getMountId then
                rows[#rows + 1] = {
                    mountId = component:getMountId(),
                    sizeClass = component.mountSizeClass,
                    turret = component,
                    entity = turret.entity,
                    body = turret.body,
                    minimumTurretScale = turret.minimumTurretScale,
                }
            end
        end
    end
    table.sort(rows, function(a, b) return a.mountId < b.mountId end)
    return rows
end

--- Tell the system where a ship's mounts live (the armed-ship builder knows;
--- the ship entity does not).
---@param ship Entity
---@param turrets WeaponMount[] the builder's turret records ({ component = ..., mountId = ... })
function ShipFittingSystem:setMounts(ship, turrets)
    ship.turretHandles = turrets
end

--- Whether a weapon can go in a mount: its size class or larger.
---@param def FittingDefinition
---@param sizeClass string|nil
---@return boolean
function ShipFittingSystem:weaponFits(def, sizeClass)
    if not def or not def:isWeapon() then return false end
    if not sizeClass or not def.sizeClass then return true end
    if not WeaponMountSizing:isValid(sizeClass) or not WeaponMountSizing:isValid(def.sizeClass) then
        return false
    end
    return WeaponMountSizing:fits(sizeClass, def.sizeClass)
end

--- Fit a weapon into a mount, out of `store`. Whatever was there goes back
--- into the store.
---@param ship Entity
---@param store StockComponent where the goods come from and go back to
---@param mountId string
---@param def FittingDefinition
---@return boolean fitted, string|nil reason
function ShipFittingSystem:fitWeapon(ship, store, mountId, def)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "this ship cannot be refitted" end
    ---@type { mountId: string, sizeClass: string|nil, turret: TurretComponent, entity: Entity|nil, body: RigidBody|nil, minimumTurretScale: number|nil }|nil
    local mount
    for _, candidate in ipairs(self:mounts(ship)) do
        if candidate.mountId == mountId then mount = candidate end
    end
    if not mount then return false, "no such mount" end
    if not self:weaponFits(def, mount.sizeClass) then
        local mountClass = className(mount.sizeClass)
        if not mountClass then
            return false, "this mount will not take it"
        end
        return false, string.format("%s %s mount will not take it",
            Copy.indefiniteArticle(mountClass), mountClass)
    end
    if not store or store:count(def.itemId) < 1 then return false, "none in storage" end
    if store:remove(def.itemId, 1) < 1 then return false, "none in storage" end

    local previous = loadout:getWeapon(mountId)
    loadout:setWeapon(mountId, def)
    if previous then store:add(previous.itemId, 1) end
    self:apply(ship)
    return true
end

--- Take the weapon out of a mount, into `store`. A mount with nothing in it
--- keeps the gun it was built with, so the ship is never unarmed by a refit.
---@param ship Entity
---@param store StockComponent|nil
---@param mountId string
---@return boolean removed, string|nil reason
function ShipFittingSystem:unfitWeapon(ship, store, mountId)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "nothing fitted there" end
    local def = loadout:getWeapon(mountId)
    if not def then return false, "nothing fitted there" end
    loadout:setWeapon(mountId, nil)
    if store then store:add(def.itemId, 1) end
    self:apply(ship)
    return true
end

--- Whether a standard module can go on a hull of this class: its own class or bigger.
---@param def FittingDefinition
---@param hullClass string|nil nil: no class known (fits)
---@return boolean
function ShipFittingSystem:moduleFits(def, hullClass)
    if not def or def.slot ~= FittingDefinition.Slot.Module then return false end
    if not hullClass then return true end
    return (CLASS_ORDER[hullClass] or 0) >= (CLASS_ORDER[def.moduleClass or "S"] or 1)
end

--- Whether an Auxiliary (A) module can go on a hull of this class.
---@param def FittingDefinition
---@param hullClass string|nil
---@return boolean
function ShipFittingSystem:auxiliaryFits(def, hullClass)
    if not def or not def:isAuxiliary() then return false end
    if not hullClass then return true end
    return (CLASS_ORDER[hullClass] or 0) >= (CLASS_ORDER[def.moduleClass or "S"] or 1)
end

--- Whether a Keystone (K) core can go on this hull (Capital-only).
---@param def FittingDefinition
---@param hullClass string|nil
---@return boolean
function ShipFittingSystem:keystoneFits(def, hullClass)
    if not def or not def:isKeystone() then return false end
    if not hullClass then return false end
    return hullClass == "C"
end

--- Fit a module into a slot, out of `store`.
---@param ship Entity
---@param store StockComponent|nil
---@param slot integer
---@param def FittingDefinition
---@return boolean fitted, string|nil reason
function ShipFittingSystem:fitModule(ship, store, slot, def)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "this ship cannot be refitted" end
    if def.slot ~= FittingDefinition.Slot.Module then return false, "that does not fit a standard module slot" end
    if slot < 1 or slot > loadout:getModuleSlots() then return false, "no such slot" end
    if not self:moduleFits(def, loadout.hullClass) then
        local reqClass = className(def.moduleClass or "S")
        if not reqClass then
            return false, "this module needs a bigger hull"
        end
        local article = Copy.indefiniteArticle(reqClass)
        return false, string.format("%s %s module needs %s %s hull or bigger",
            article, reqClass, article, reqClass)
    end
    if not store or store:count(def.itemId) < 1 then return false, "none in storage" end
    if store:remove(def.itemId, 1) < 1 then return false, "none in storage" end

    local previous = loadout:getModule(slot)
    loadout:setModule(slot, def)
    if previous then store:add(previous.itemId, 1) end
    self:apply(ship)
    return true
end

--- Take a module out of a slot, into `store`.
---@param ship Entity
---@param store StockComponent|nil
---@param slot integer
---@return boolean removed, string|nil reason
function ShipFittingSystem:unfitModule(ship, store, slot)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "nothing fitted there" end
    local def = loadout:getModule(slot)
    if not def then return false, "nothing fitted there" end
    loadout:setModule(slot, nil)
    if store then store:add(def.itemId, 1) end
    self:apply(ship)
    return true
end

--- Fit an Auxiliary (A) module into a dedicated Auxiliary slot, out of `store`.
---@param ship Entity
---@param store StockComponent|nil
---@param slot integer
---@param def FittingDefinition
---@return boolean fitted, string|nil reason
function ShipFittingSystem:fitAuxiliary(ship, store, slot, def)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "this ship cannot be refitted" end
    if not def:isAuxiliary() then return false, "that goes in a different slot" end
    if slot < 1 or slot > loadout:getAuxiliarySlots() then return false, "no such auxiliary slot" end
    if not self:auxiliaryFits(def, loadout.hullClass) then
        local reqClass = className(def.moduleClass or "S")
        if not reqClass then
            return false, "this auxiliary needs a bigger hull"
        end
        local article = Copy.indefiniteArticle(reqClass)
        return false, string.format("%s %s auxiliary needs %s %s hull or bigger",
            article, reqClass, article, reqClass)
    end
    if not store or store:count(def.itemId) < 1 then return false, "none in storage" end
    if store:remove(def.itemId, 1) < 1 then return false, "none in storage" end

    local previous = loadout:getAuxiliary(slot)
    loadout:setAuxiliary(slot, def)
    if previous then store:add(previous.itemId, 1) end
    self:apply(ship)
    return true
end

--- Take an Auxiliary (A) module out of its slot, into `store`.
---@param ship Entity
---@param store StockComponent|nil
---@param slot integer
---@return boolean removed, string|nil reason
function ShipFittingSystem:unfitAuxiliary(ship, store, slot)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "nothing fitted there" end
    local def = loadout:getAuxiliary(slot)
    if not def then return false, "nothing fitted there" end
    loadout:setAuxiliary(slot, nil)
    if store then store:add(def.itemId, 1) end
    self:apply(ship)
    return true
end

--- Fit a Capital Keystone (K) core into a Capital's Keystone slot, out of `store`.
---@param ship Entity
---@param store StockComponent|nil
---@param slot integer
---@param def FittingDefinition
---@return boolean fitted, string|nil reason
function ShipFittingSystem:fitKeystone(ship, store, slot, def)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "this ship cannot be refitted" end
    if not def:isKeystone() then return false, "only a Keystone core fits here" end
    if slot < 1 or slot > loadout:getKeystoneSlots() then return false, "no keystone slot on this hull" end
    if not self:keystoneFits(def, loadout.hullClass) then
        return false, "keystone cores require a capital hull"
    end
    if not store or store:count(def.itemId) < 1 then return false, "none in storage" end
    if store:remove(def.itemId, 1) < 1 then return false, "none in storage" end

    local previous = loadout:getKeystone(slot)
    loadout:setKeystone(slot, def)
    if previous then store:add(previous.itemId, 1) end
    self:apply(ship)
    return true
end

--- Take a Capital Keystone (K) core out of its slot, into `store`.
---@param ship Entity
---@param store StockComponent|nil
---@param slot integer
---@return boolean removed, string|nil reason
function ShipFittingSystem:unfitKeystone(ship, store, slot)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return false, "nothing fitted there" end
    local def = loadout:getKeystone(slot)
    if not def then return false, "nothing fitted there" end
    loadout:setKeystone(slot, nil)
    if store then store:add(def.itemId, 1) end
    self:apply(ship)
    return true
end

--- Everything in `store` that could be fitted somewhere on this ship, for
--- the refit screen: `{ fitting, units, fitsHere }`.
---@param _ship Entity
---@param store StockComponent
---@return { fitting: FittingDefinition, units: integer }[]
function ShipFittingSystem:fittableFrom(_ship, store)
    ---@type { fitting: FittingDefinition, units: integer }[]
    local rows = {}
    if not store then return rows end
    for _, row in ipairs(store:list()) do
        local def = Fittings:forItem(row.item.id)
        if def then
            rows[#rows + 1] = { fitting = def, units = row.units }
        end
    end
    table.sort(rows, function(a, b)
        if a.fitting.slot ~= b.fitting.slot then return a.fitting.slot < b.fitting.slot end
        return a.fitting.id < b.fitting.id
    end)
    return rows
end

--- Put everything on the ship back into a store (changing hulls).
---@param ship Entity
---@param store StockComponent
---@return integer stripped how many fittings came off
function ShipFittingSystem:strip(ship, store)
    local loadout = ship:get(ConstructComponents.Loadout)
    if not loadout then return 0 end
    local count = 0
    for _, mount in ipairs(self:mounts(ship)) do
        if self:unfitWeapon(ship, store, mount.mountId) then count = count + 1 end
    end
    for slot = 1, loadout:getModuleSlots() do
        if self:unfitModule(ship, store, slot) then count = count + 1 end
    end
    for slot = 1, loadout:getAuxiliarySlots() do
        if self:unfitAuxiliary(ship, store, slot) then count = count + 1 end
    end
    for slot = 1, loadout:getKeystoneSlots() do
        if self:unfitKeystone(ship, store, slot) then count = count + 1 end
    end
    return count
end

return ShipFittingSystem
