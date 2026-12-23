local CoreComponents = require("Modules.Core.Components")

---A loose body striking a ship (a rock, a wreck's piece): its kinetic energy as damage, to the shield
---first (its bubble lights) and then the hull, with a spark burst where it struck.
local DebrisImpact = {}

local sparkSerial = 0

---The damage of a sphere of `radiusM` metres at `density` kg/m^3 striking at `speed` m/s:
---its kinetic energy (MJ) x `damagePerMJ`, at most `maxDamage`.
---@param cfg { density: number, damagePerMJ: number, maxDamage: number }
---@param radiusM number
---@param speed number
---@return number
function DebrisImpact.damage(cfg, radiusM, speed)
    local mass = cfg.density * 4 / 3 * math.pi * radiusM ^ 3
    return math.min(cfg.maxDamage, 0.5 * mass * speed * speed / 1e6 * cfg.damagePerMJ)
end

---Deals `damage` to `ship` (its shield first, then its hull) at world point `pos`, with sparks of
---`spark` ({ color, intensity, radius, duration }) brighter for more damage.
---@param ship Entity
---@param damage number
---@param pos Position
---@param spark table
---@return number absorbed The share the shield took
function DebrisImpact.strike(ship, damage, pos, spark)
    local Constructs = require("Modules.Constructs.Components")
    local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
    local defense = ship:get(Constructs.Defense)
    local health = ship:get(CoreComponents.Health)
    local absorbed = 0
    if defense and damage > 0 then
        absorbed = math.min(defense:getCurrentShield(), damage)
        defense:setCurrentShield(defense:getCurrentShield() - absorbed)
    end
    if absorbed > 0 then
        ShieldSystem:absorbed(ship.id)
        ShieldSystem:hit(ship.id, pos, damage)
    end
    local rest = damage - absorbed
    if health and rest > 0 and not health:isDestroyed() then
        health:setCurrentHealth(health:getCurrentHealth() - rest)
        require("Shared.Helpers.DamageEvents"):report(health:getEntityId(), nil, rest)
    end
    -- The transient light expires on its own (PointLightSystem). The hit's ship and damage size the
    -- burst and keep a hit on the ship the camera follows from blinding, as a weapon's hit is.
    sparkSerial = sparkSerial + 1
    require("Modules.Constructs.Entities.ImpactEffectEntity")(sparkSerial, {
        position = pos,
        color = Color(spark.color[1], spark.color[2], spark.color[3], 1.0),
        intensity = spark.intensity * math.min(2, 0.5 + damage / 40),
        radius = spark.radius,
        duration = spark.duration,
        kind = absorbed > 0 and "shield" or "kinetic",
        damage = damage,
        targetId = ship.id,
    })
    return absorbed
end

return DebrisImpact
