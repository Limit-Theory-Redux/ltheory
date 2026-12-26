local Player = require("Modules.Player.Components")
local Economy = require("Modules.Economy.Components")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")

---The weapon groups of the player's ship, and which one the trigger fires. The groups are kept on the
---ship (`WeaponGroupsComponent`, saved with it); each frame `sync` brings them in step with the ship's
---mounts (its weapon battery's): by default a group for the direct-fire weapons (guns and beams), one
---for the missiles, and last the mining laser's. A mount no group holds joins the first group of its
---kind (or a new one, before the mining laser's); a mount gone leaves its group, and a group left
---without mounts goes.
---
---The mouse wheel picks the group while the player steers (`turn`: down the next, up the one before,
---round the ends); the trigger fires the picked group (`setTrigger`): its mounts alone get ready to
---fire (`firingMounts`, which `PlayerAim` passes to the battery), and the mining laser's turns the
---laser on while the trigger is held (the mine key still turns it on and off). `feed` is the HUD's
---view of them (the `weapons` feed).
---@class PlayerWeaponGroups
---@overload fun(self: PlayerWeaponGroups): PlayerWeaponGroups class internal
---@overload fun(): PlayerWeaponGroups class external
local PlayerWeaponGroups = Class("PlayerWeaponGroups", function(self)
    -- Between two picks by the wheel at least this long (seconds), so a touchpad's burst of small
    -- turns picks once.
    self.turnGapS = 0.12
    self:clear()
end)

-- The group kinds, in the order their groups come.
local RANK = { guns = 1, missiles = 2, mining = 3 }
PlayerWeaponGroups.KINDS = { "guns", "missiles", "mining" }

---Forgets the ship and battery it followed (the game ended).
function PlayerWeaponGroups:clear()
    self.ship, self.battery, self.cmp = nil, nil, nil
    -- Engine time of the last pick by the wheel.
    self.turnedAt = -math.huge
    -- Whether the trigger holds the mining laser, and whether the trigger turned it on (only then
    -- does letting go turn it off).
    self.miningHeld, self.miningStarted = false, false
end

---The group kind of a weapon: "missiles" for a guided one, else "guns".
---@param weapon table
---@return string
function PlayerWeaponGroups.kindOf(weapon)
    return weapon.effect and weapon.effect.guidance and "missiles" or "guns"
end

---A weapon's icon on the HUD: "beam", "missile" or "gun".
---@param weapon table
---@return string
function PlayerWeaponGroups.iconOf(weapon)
    local effect = weapon.effect
    if effect and effect.kind == Enums.Weapon.Effect.Beam then return "beam" end
    return effect and effect.guidance and "missile" or "gun"
end

---The battery's weapons by mount name, in its order.
---@param battery WeaponBattery|nil
---@return { id: string, weapon: table }[]
local function mountsOf(battery)
    local list = {}
    for _, mount in ipairs(battery and battery:isValid() and battery.turrets or {}) do
        local weapon = WeaponSystem:resolveWeapon(mount.component)
        if weapon then list[#list + 1] = { id = mount.mountId, weapon = weapon } end
    end
    return list
end

---The first group of `kind`, or a new one put after the groups of its kind and those before it.
---@param groups WeaponGroup[]
---@param kind string
---@return WeaponGroup
local function groupOfKind(groups, kind)
    local at = #groups + 1
    for i, group in ipairs(groups) do
        if group.kind == kind then return group end
        if (RANK[group.kind] or 0) > RANK[kind] then
            at = i
            break
        end
    end
    local group = { kind = kind, mounts = {} }
    table.insert(groups, at, group)
    return group
end

---Brings the groups in step with the mounts (see the class).
---@param cmp WeaponGroupsComponent
---@param mounts { id: string, weapon: table }[]
local function reconcile(cmp, mounts)
    local kindOf, held, groups = {}, {}, {}
    for _, m in ipairs(mounts) do kindOf[m.id] = PlayerWeaponGroups.kindOf(m.weapon) end
    for _, group in ipairs(cmp.groups) do
        local kept = {}
        for _, id in ipairs(group.mounts) do
            if kindOf[id] and not held[id] then kept[#kept + 1], held[id] = id, true end
        end
        if #kept > 0 or group.kind == "mining" then groups[#groups + 1] = { kind = group.kind, mounts = kept } end
    end
    for _, m in ipairs(mounts) do
        if not held[m.id] then
            local list = groupOfKind(groups, kindOf[m.id]).mounts
            list[#list + 1] = m.id
        end
    end
    groupOfKind(groups, "mining")
    cmp.groups = groups
    cmp.picked = math.max(1, math.min(math.floor(tonumber(cmp.picked) or 1), #groups))
end

---The groups `ship` has in step with `battery`'s mounts, as `sync` would leave them, and the picked
---group's number; read without changing the ship (a ship never flown has the default groups).
---@param ship Entity
---@param battery WeaponBattery|nil
---@return WeaponGroup[] groups, integer picked
function PlayerWeaponGroups.groupsOf(ship, battery)
    local cmp = ship:get(Player.WeaponGroups)
    local view = { groups = cmp and cmp.groups or {}, picked = cmp and cmp.picked or 1 }
    reconcile(view, mountsOf(battery))
    return view.groups, view.picked
end

---Follows the player's ship and its battery (nil: unarmed), bringing the ship's groups in step when
---either is new or the groups were loaded. Call once a frame, before the other calls.
---@param ship Entity|nil
---@param battery WeaponBattery|nil
---@return WeaponGroupsComponent|nil
function PlayerWeaponGroups:sync(ship, battery)
    if not ship then
        self:holdMining(false)
        self.ship, self.battery, self.cmp = nil, nil, nil
        return nil
    end
    -- Another ship: the trigger lets go of the last one's mining laser.
    if ship ~= self.ship then self:holdMining(false) end
    local cmp = ship:get(Player.WeaponGroups) or ship:add(Player.WeaponGroups())
    if ship ~= self.ship or battery ~= self.battery or cmp ~= self.cmp then
        reconcile(cmp, mountsOf(battery))
        self.ship, self.battery, self.cmp = ship, battery, cmp
    end
    return cmp
end

---How many groups the ship has (0 before `sync`).
---@return integer
function PlayerWeaponGroups:count()
    return self.cmp and #self.cmp.groups or 0
end

---The picked group, or nil before `sync`.
---@return WeaponGroup|nil
function PlayerWeaponGroups:picked()
    return self.cmp and self.cmp.groups[self.cmp.picked]
end

---Picks group `n` (1 for the first); nothing for a group the ship hasn't.
---@param n integer
function PlayerWeaponGroups:pick(n)
    if self.cmp and self.cmp.groups[n] then self.cmp.picked = n end
end

---The wheel turned `notches` (down negative): picks the next group down, the one before up, round
---the ends; one a turn, `turnGapS` apart. Whether it picked.
---@param notches number
---@param now number Engine time
---@return boolean
function PlayerWeaponGroups:turn(notches, now)
    local count = self:count()
    if count < 2 or math.abs(notches) < 1e-4 or now - self.turnedAt < self.turnGapS then return false end
    self.turnedAt = now
    local step = notches < 0 and 1 or -1
    self.cmp.picked = (self.cmp.picked - 1 + step) % count + 1
    return true
end

---The mounts the picked group fires, by name (none for the mining laser's); nil before `sync`, when
---every mount fires.
---@return table<string, boolean>|nil
function PlayerWeaponGroups:firingMounts()
    local group = self:picked()
    if not group then return nil end
    local set = {}
    for _, id in ipairs(group.mounts) do set[id] = true end
    return set
end

---Holds the mining laser on with the trigger, or lets it go: let go, it turns off only when the
---trigger turned it on.
---@param held boolean
function PlayerWeaponGroups:holdMining(held)
    if held == self.miningHeld then return end
    self.miningHeld = held
    if not (self.ship and self.ship:isValid()) then
        self.miningStarted = false
        return
    end
    local PlayerMining = require("Modules.Player.Managers.PlayerMining")
    if held then
        self.miningStarted = not self.ship:get(Economy.Mining)
        if self.miningStarted then PlayerMining:toggle(self.ship) end
    elseif self.miningStarted then
        self.miningStarted = false
        PlayerMining:finish(self.ship)
    end
end

---Holds or releases the trigger: the picked group's weapons fire, or the mining laser is held on.
---@param held boolean
function PlayerWeaponGroups:setTrigger(held)
    local group = self:picked()
    local mining = group ~= nil and group.kind == "mining"
    self:holdMining(held and mining)
    local battery = self.battery
    if battery and battery:isValid() then battery:setTriggerHeld(held and not mining) end
end

---@class HudWeaponGroup
---@field kind string
---@field icons string[] Its weapons' icons ("gun", "beam", "missile", "mining"), one a mount
---@field firing boolean
---@field charge number|nil The mining laser's charge while it is on, 0..1
---@field recharging boolean It is empty, and fires again once refilled

---The HUD's view of the groups: each group's kind, its weapons' icons and whether it fires now, and
---the picked group's number; nil before `sync`.
---@return { groups: HudWeaponGroup[], picked: integer }|nil
function PlayerWeaponGroups:feed()
    local cmp = self.cmp
    if not cmp then return nil end
    local weapons = {}
    for _, m in ipairs(mountsOf(self.battery)) do weapons[m.id] = m.weapon end
    local triggered = self.battery ~= nil and self.battery:isValid() and self.battery.manualTrigger == true
    local run = self.ship and self.ship:get(Economy.Mining)
    local groups = {}
    for i, group in ipairs(cmp.groups) do
        local icons = {}
        if group.kind == "mining" then icons[1] = "mining" end
        for _, id in ipairs(group.mounts) do
            if weapons[id] then icons[#icons + 1] = PlayerWeaponGroups.iconOf(weapons[id]) end
        end
        local firing = i == cmp.picked and triggered
        local laser = group.kind == "mining" and run or nil
        if group.kind == "mining" then firing = laser ~= nil end
        groups[i] = { kind = group.kind, icons = icons, firing = firing, charge = laser and laser.charge,
            recharging = laser ~= nil and laser.recharging == true }
    end
    return { groups = groups, picked = cmp.picked }
end

return PlayerWeaponGroups()
