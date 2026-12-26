local ConstructComponents = require("Modules.Constructs.Components")
local ArmamentRecipes = require("Shared.Definitions.ArmamentRecipeDefs")
local PlayerWeaponGroups = require("Modules.Player.Managers.PlayerWeaponGroups")

---The player's ship's weapons: an armament for its hull and style (`ArmamentRecipeDefs`), built onto
---the hull (`ArmedShipBuilder`), and a battery in the game's weapon system with its AI
---off, aimed by hand (`PlayerAim`, `WeaponBattery:setManualAim`), whose trigger the player holds
---(`setTrigger`): the picked weapon group fires where the aim points, at a target or at nothing
---(`PlayerWeaponGroups`; the mining laser's group holds the laser on instead). A star system's
---teardown destroys every battery and leaves the turrets on the hull; `rearm` gives the same
---armament a battery in the next system.
---@class PlayerArmament
---@overload fun(self: PlayerArmament): PlayerArmament class internal
---@overload fun(): PlayerArmament class external
local PlayerArmament = Class("PlayerArmament", function(self)
    self:clear()
end)

-- The armament of the player's own build (`LimitTheoryRedux:buildPlayerHull`): a fighter's.
PlayerArmament.OWN_BUILD = "Fighter"

---Forgets the armament (the game ended, or the ship was replaced).
function PlayerArmament:clear()
    ---@type ArmedShipConstruction|nil
    self.construction = nil
    ---@type WeaponBattery|nil
    self.battery = nil
    ---@type WeaponCombatSystem|nil
    self.weaponCombat = nil
    PlayerWeaponGroups:clear()
end

---Arms the player's ship `handle` (its `config` as built and its `seed`) in the game's weapon system;
---nothing in a game without one, or for a hull with no mounts (logged).
---@param weaponCombat WeaponCombatSystem|nil
---@param constructManager ConstructManager
---@param handle table The ship's `ConstructManager` handle
---@param config table The config the hull was built with
---@param seed integer
---@param recipe string The armament's entry in `ArmamentRecipeDefs`
function PlayerArmament:arm(weaponCombat, constructManager, handle, config, seed, recipe)
    self:clear()
    if not weaponCombat then return end
    self:adopt(weaponCombat, PlayerArmament.build(constructManager, handle, config, seed, recipe))
end

---The weapons of a hull (`handle`, its `config` and `seed`), built onto it; nil, and logged, for one whose
---mounts don't build.
---@param constructManager ConstructManager
---@param handle table
---@param config table
---@param seed integer
---@param recipe string The armament's entry in `ArmamentRecipeDefs`
---@return ArmedShipConstruction|nil
function PlayerArmament.build(constructManager, handle, config, seed, recipe)
    local ok, construction = pcall(function()
        local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
        return ArmedShipBuilder:build(ArmamentRecipes[recipe](seed, config),
            { constructManager = constructManager, shipConfig = config, shipHandle = handle })
    end)
    if not ok then
        Log.Warn("PlayerArmament: the ship flies unarmed: %s", tostring(construction))
        return nil
    end
    return construction
end

---Takes over the weapons of a ship the player boards, aimed by hand; none for an unarmed ship.
---@param weaponCombat WeaponCombatSystem|nil
---@param construction ArmedShipConstruction|nil
function PlayerArmament:adopt(weaponCombat, construction)
    self:clear()
    self.construction = construction
    self:rearm(weaponCombat)
end

---Lets go of the weapons of a ship the player leaves: their battery is removed, the turrets stay.
---@return ArmedShipConstruction|nil
function PlayerArmament:release()
    local construction = self.construction
    if self.battery and self.weaponCombat then self.weaponCombat:removeBattery(self.battery) end
    self:clear()
    return construction
end

---Gives the armament a battery in `weaponCombat` (the system's, after a jump's teardown destroyed the
---last one), its team the ship's as a target.
---@param weaponCombat WeaponCombatSystem|nil
function PlayerArmament:rearm(weaponCombat)
    if not self.construction or not weaponCombat then return end
    local targetable = self.construction.ship:get(ConstructComponents.Targetable)
    local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
    self.weaponCombat = weaponCombat
    self.battery = weaponCombat:addBattery(WeaponBattery(self.construction, {
        name = "player", aiActive = false, team = targetable and targetable:getTeam() or "player",
    }))
end

---Holds or releases the trigger, on the picked weapon group.
---@param held boolean
function PlayerArmament:setTrigger(held)
    PlayerWeaponGroups:setTrigger(held)
end

---Whether the player's ship carries weapons now.
---@return boolean
function PlayerArmament:isArmed()
    return self.battery ~= nil and self.battery:isValid()
end

return PlayerArmament()
