local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CombatLog = require("Modules.Constructs.Systems.CombatLog")
local ShipVoice = require("Shared.Audio.ShipVoice")

local REPORT_INTERVAL = 0.5
local HULL_THRESHOLDS = { 0.75, 0.5, 0.25 }

--- A star burns what flies too close (Config.game.starHazard): within
--- `outer` of its radius its radiation drains the shields, then the hull,
--- harder the closer, and near `inner` nothing lasts long. It is what stops
--- a course straight at the star from being a short cut.
---@class (exact) StarHazard
---@field warnTimer number
---@field bannered string|nil The warning shown as a banner this time in the heat: "high", "critical" or nil
---@field heat number how hard it is burning now, 0..1 (the HUD may read it)
---@field reportTimer number
---@field pendingDamage number
---@field pendingHullDamage number
---@field heatAt fun(game: Meridian, pos: Position|nil): number, number
---@field keepOut fun(game: Meridian|nil, pos: { x: number, y: number, z: number }): { x: number, y: number, z: number }
local StarHazard = {
    warnTimer = 0,
    bannered = nil,
    heat = 0,
    reportTimer = 0,
    pendingDamage = 0,
    pendingHullDamage = 0,
}

--- Where the star is and how big. Its size is its transform's scale
--- (UniverseManager sets the radius there); a body, if it has one, may
--- not carry it.
---@param star Entity
---@return Position|nil, number
local function placeOf(star)
    local t = star:get(PhysicsComponents.Transform)
    if t and t:getScale() > 0 then return t:getPos(), t:getScale() end
    local rbCmp = star:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() end
    return nil, 0
end

--- How hard the star burns at `pos`: 0 outside the hazard, 1 at `inner`.
---@param game Meridian
---@param pos Position|nil
---@return number heat
---@return number radii how far from the star's centre, in its radii
function StarHazard.heatAt(game, pos)
    local star = game.starEntity
    if not (star and star:isValid() and pos) then return 0, math.huge end
    local c, radius = placeOf(star)
    if not c or radius <= 0 then return 0, math.huge end
    local cfg = Config.game.starHazard
    local dx, dy, dz = pos.x - c.x, pos.y - c.y, pos.z - c.z
    local radii = math.sqrt(dx * dx + dy * dy + dz * dz) / radius
    if radii >= cfg.outer then return 0, radii end
    local t = (cfg.outer - radii) / math.max(1e-6, cfg.outer - cfg.inner)
    return math.min(1, t) ^ 2, radii
end

--- How far from the star's centre nothing is placed (spawns, places ships
--- fly to, points of interest): a margin past where its radiation starts,
--- so nothing the player is sent to sets off the warning.
local KEEP_OUT = 1.25 -- of `outer`

--- `pos`, or (inside the keep-out round the star) the point straight out from
--- the star's centre at the keep-out's edge. Always a fresh table.
---@param game Meridian|nil Meridian (nil, or no star: `pos` as it is)
---@param pos {x: number, y: number, z: number}
---@return {x: number, y: number, z: number}
function StarHazard.keepOut(game, pos)
    local out = { x = pos.x, y = pos.y, z = pos.z }
    local star = game and game.starEntity
    if not (star and star:isValid()) then return out end
    local c, radius = placeOf(star)
    if not c or radius <= 0 then return out end
    local minDist = radius * Config.game.starHazard.outer * KEEP_OUT
    local dx, dy, dz = pos.x - c.x, pos.y - c.y, pos.z - c.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d >= minDist then return out end
    if d < 1e-6 then dx, dy, dz, d = 1, 0, 0, 1 end
    local k = minDist * 1.05 / d
    -- (flattened toward the system's plane, where everything else is)
    return { x = c.x + dx * k, y = c.y + dy * k * 0.3, z = c.z + dz * k }
end

--- Each frame in flight: burn the player's ship while it is too close.
---@param game Meridian
---@param dt number
function StarHazard:update(game, dt)
    self.heat = 0
    if game.docked or game.jump or game.playerDead or game.debugGod then return end
    local ship = game.playerShip
    if not (ship and ship:isValid()) then return end
    local heat = StarHazard.heatAt(game, game:shipPosition())
    self.heat = heat
    if heat <= 0 then
        self.warnTimer = 0
        self.bannered = nil
        self.reportTimer = 0
        self.pendingDamage = 0
        self.pendingHullDamage = 0
        return
    end
    local cfg = Config.game.starHazard

    -- The shields take it first; what gets through burns the hull
    local defense = ship:get(ConstructComponents.Defense)
    local health = ship:get(CoreComponents.Health)
    local shield = defense and defense:getCurrentShield() or 0
    local damage, hullDamage = 0, 0
    local shieldBroke, hullCrossed, killed = false, false, false
    if defense and shield > 0 then
        local drain = cfg.shieldDrain * defense:getMaxShield() * heat * dt
        local nextShield = math.max(0, shield - drain)
        defense:setCurrentShield(nextShield)
        damage = shield - nextShield
        shieldBroke = nextShield <= 0
    elseif health then
        local hp = health:getCurrentHealth()
        local maxHp = health:getMaxHealth()
        local burn = cfg.hullBurn * maxHp * heat * dt
        local nextHp = math.max(0, hp - burn)
        health:setCurrentHealth(nextHp)
        damage = hp - nextHp
        hullDamage = damage
        killed = hp > 0 and nextHp <= 0
        if maxHp > 0 and not killed then
            local prevFrac = hp / maxHp
            local nextFrac = nextHp / maxHp
            for _, th in ipairs(HULL_THRESHOLDS) do
                if prevFrac > th and nextFrac <= th then
                    hullCrossed = true
                    break
                end
            end
        end
    end

    if damage > 0 or killed then
        self.pendingDamage = self.pendingDamage + damage
        self.pendingHullDamage = self.pendingHullDamage + hullDamage
        self.reportTimer = self.reportTimer - dt
        if killed or shieldBroke or hullCrossed or self.reportTimer <= 0 then
            CombatLog:reportHazard(ship, "Stellar radiation", self.pendingDamage, self.pendingHullDamage, killed,
                game.simTime)
            self.pendingDamage = 0
            self.pendingHullDamage = 0
            self.reportTimer = REPORT_INTERVAL
        end
    end

    self.warnTimer = self.warnTimer - dt
    if self.warnTimer <= 0 then
        self.warnTimer = 4.0
        local critical = shield <= 0
        local text = string.format("%s: %s. Turn away from the star.",
            critical and "Stellar radiation: the hull is burning" or "Stellar radiation",
            critical and "it will not last long this close" or "the shields are soaking it up")
        local color = critical and { 1.0, 0.28, 0.25 } or { 1.0, 0.7, 0.3 }
        -- A banner on entering the heat and when the hull starts to burn; the
        -- reminders after that go to the log
        local level = critical and "critical" or "high"
        if self.bannered ~= level and self.bannered ~= "critical" then
            self.bannered = level
            game:alert("RADIATION", text, color)
        else
            game:notify(text, color)
        end
        ShipVoice.play(critical and "radiation_critical" or "radiation_high")
    end
end

return StarHazard
