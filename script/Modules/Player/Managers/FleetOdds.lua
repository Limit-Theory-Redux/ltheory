local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ConstructComponents = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local AdmiralSystem = require("Modules.Factions.Systems.AdmiralSystem")
local BattleSystem = require("Modules.Factions.Systems.BattleSystem")
local BattleReports = require("Modules.Player.Managers.BattleReports")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerStance = require("Modules.Player.Managers.PlayerStance")
local CombatPower = require("Shared.Combat.CombatPower")
local EntityPosition = require("Shared.Helpers.EntityPosition")

-- Design: doc/script/battles.md ("Before a fight")

---How the player's ships compare with an enemy before a fight: the sum an admiral does for theirs
---(`AdmiralSystem:situation`), with the same ranges, and only from what the player can know. An enemy one of the
---player's ships or stations sees, as far as an admiral's do, or that their sensor identifies counts as it is; one
---the sensor only classes makes the sum a guess; one nobody made out is left out.
---@class FleetOdds
local FleetOdds = Class("FleetOdds", function(self)
    self.kept, self.count = {}, 0
end)

---@class FleetComparison
---@field own number The ships' strength, with that of the side they would help
---@field low number The enemy's is at least this
---@field high number And at most this
---@field others integer Enemies near the target that would fight for it
---@field known boolean Whether the target itself was made out
---@field exact boolean Whether the enemy's strength is no guess
---@field balance number `CombatPower.balance`, for the player's ships
---@field standing integer `CombatPower.standing`, for them

-- How long an answer is kept, seconds: menus and labels ask for it every frame.
local KEEP_S = 1
-- And how many answers.
local KEEP_MOST = 16

FleetOdds.WORDS = { [-2] = "clear loss", [-1] = "likely loss", [0] = "even", [1] = "likely win", [2] = "clear win" }

---@param side Combatant[]
---@param enemies Combatant[]
---@return number
local function strength(side, enemies) return CombatPower.strength(side, enemies, Config.game.battles.hitBySize) end

---@param ships Entity[]
---@return Combatant[]
local function measured(ships)
    local side = {}
    for _, ship in ipairs(ships) do side[#side + 1] = AdmiralSystem:measure(ship) end
    return side
end

---An answer, kept for `KEEP_S`.
---@generic T
---@param key string
---@param make fun(): T
---@return T
function FleetOdds:keep(key, make)
    local now = Engine:getTime()
    local was = self.kept[key]
    if was and now - was.at < KEEP_S then return was.value end
    if not was then
        if self.count >= KEEP_MOST then self.kept, self.count = {}, 0 end
        self.count = self.count + 1
    end
    local value = make()
    self.kept[key] = { at = now, value = value }
    return value
end

---@param ships Entity[]
---@return string
local function keyOf(ships)
    local sum = 0
    for _, ship in ipairs(ships) do sum = sum + ship.id end
    return #ships .. ":" .. sum
end

---How strong ships are, whomever they fight; 0 for unarmed ones.
---@param ships Entity[]
---@return number
function FleetOdds:strengthOf(ships)
    return self:keep(keyOf(ships), function() return strength(measured(ships), {}) end)
end

---@param own number
---@param low number
---@param high number
---@param others integer
---@param known boolean
---@return FleetComparison
local function compared(own, low, high, others, known)
    local balance = CombatPower.balance(own, (low + high) * 0.5)
    return { own = own, low = low, high = high, others = others, known = known, exact = low == high,
        balance = balance, standing = CombatPower.standing(balance, 0) }
end

---How ships compare with a hostile ship or station and those of its friends near it.
---@param ships Entity[]
---@param target Entity
---@return FleetComparison|nil nil when none of the ships is armed
function FleetOdds:against(ships, target)
    if #ships == 0 or not Registry:hasEntity(target) then return nil end
    return self:keep(keyOf(ships) .. ">" .. target.id, function()
        local side = measured(ships)
        if #side == 0 then return nil end
        local cfg, flown = Config.game.admirals, PlayerManager:getShip()
        local sight = ScaleConfig:toGameUnits(cfg.sightM, "starSystem")
        local eyes, tiers = {}, BattleReports.tiersNow()
        for _, asset in ipairs(PlayerAssets:list()) do eyes[#eyes + 1] = EntityPosition.Get(asset.entity) end
        ---Whether the player makes an enemy out: "seen", "sensed", or nil.
        local function made(entity, at)
            local tier = tiers[entity.id] or 0
            if tier >= 3 then return "seen" end
            for _, eye in ipairs(eyes) do if eye:distance(at) <= sight then return "seen" end end
            return tier >= 2 and "sensed" or nil
        end
        local enemies, others, guess, known = {}, 0, false, false
        local at = EntityPosition.Get(target)
        local function count(entity, where, isTarget)
            local how = made(entity, where)
            if not how then return end
            local station = entity:get(ConstructComponents.SpaceStation) ~= nil
            local one
            if station then one = AdmiralSystem:measureStation(entity) else one = AdmiralSystem:measure(entity) end
            if isTarget then known = true end
            if not one then return end
            enemies[#enemies + 1] = one
            guess = guess or how == "sensed"
            if not isTarget then others = others + 1 end
        end
        count(target, at, true)
        local rows = {}
        ContactIndex:visit(at.x, at.y, at.z, ScaleConfig:toGameUnits(cfg.placeM, "starSystem"), function(row)
            if row.source == "body" and not row.destroyed and row.id ~= target.id then rows[#rows + 1] = row.entity end
        end)
        for _, entity in ipairs(rows) do
            if Registry:hasEntity(entity) and entity:get(ConstructComponents.WeaponControl)
                and flown and PlayerStance.of(entity, flown) == "hostile" then
                count(entity, EntityPosition.Get(entity), false)
            end
        end
        local theirs = strength(enemies, side)
        local low, high = theirs, theirs
        if guess then low, high = BattleReports.guessOf(theirs, target.id, 0) end
        return compared(strength(side, enemies), low, high, others, known)
    end)
end

---How a battle would stand with ships sent into it, on the side against the player's enemies.
---@param ships Entity[]
---@param report BattleReport
---@return FleetComparison|nil nil when none of the ships is armed and not in it yet, or no side is an enemy
function FleetOdds:joining(ships, report)
    if #ships == 0 or #report.sides < 2 then return nil end
    return self:keep(keyOf(ships) .. "+" .. report.id, function()
        local foe = report.sides[1].stance == "hostile" and 1 or report.sides[2].stance == "hostile" and 2
        if not foe then return nil end
        local battle, inIt = BattleSystem:getBattle(report.id), {}
        for _, side in ipairs(battle and battle.sides or {}) do
            for _, id in ipairs(side.ids) do inIt[id] = true end
        end
        local new = {}
        for _, ship in ipairs(ships) do if not inIt[ship.id] then new[#new + 1] = ship end end
        local side = measured(new)
        if #side == 0 then return nil end
        local friend, enemy = report.sides[3 - foe], report.sides[foe]
        -- Those both sides fight are no help.
        local helped = friend.stance ~= "hostile" and (friend.low + friend.high) * 0.5 or 0
        local enemies = report.source == "seen" and battle and battle.sides[foe] and battle.sides[foe].ships or {}
        return compared(helped + strength(side, enemies), enemy.low, enemy.high, 0, true)
    end)
end

return FleetOdds()
