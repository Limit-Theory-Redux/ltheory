local CoreComponents = require("Modules.Core.Components")
local Sfx = require("Shared.Audio.Sfx")
local CameraImpulse = require("Modules.Cameras.Managers.CameraImpulse")

---A loose body striking a ship (wreck debris): its kinetic energy as damage,
---to the shield first and then the hull, with an impact spark flash and SFX.
local DebrisImpact = {}

local sparkSerial = 0

---The damage of a sphere of `radiusM` metres at `density` kg/m^3 striking at `speed` m/s:
---its kinetic energy (MJ) x `damagePerMJ`, at most `maxDamage`.
---@param cfg { density: number, damagePerMJ: number, maxDamage: number }
---@param radiusM number
---@param speed number
---@return number
function DebrisImpact.damage(cfg, radiusM, speed)
    local mass = cfg.density * (4 / 3) * math.pi * (radiusM ^ 3)
    return math.min(cfg.maxDamage, 0.5 * mass * speed * speed / 1e6 * cfg.damagePerMJ)
end

---Deals `damage` to `ship` (its shield first, then its hull) at world point `pos`,
---with a transient impact light flash and hit audio.
---@param ship Entity
---@param damage number
---@param pos Position
---@param spark table { color: number[], intensity: number, radius: number, duration: number }
---@return number absorbed The share the shield took
function DebrisImpact.strike(ship, damage, pos, spark)
    local Constructs = require("Modules.Constructs.Components")
    local defense = ship:get(Constructs.Defense)
    local health = ship:get(CoreComponents.Health)
    local absorbed = 0
    local hullDamage = damage
    if defense and damage > 0 then
        hullDamage, absorbed = defense:applyDamage(damage)
    end
    if health and hullDamage > 0 and not health:isDestroyed() then
        health:setCurrentHealth(math.max(0, health:getCurrentHealth() - hullDamage))
    end
    if Meridian and ship == Meridian.playerShip then
        Sfx.play("shield_fizz", 0.7, 0.6)
        CameraImpulse.emit("debrisImpact", damage)
    end
    sparkSerial = sparkSerial + 1
    require("Modules.Constructs.Entities.ImpactEffectEntity")(sparkSerial, {
        position = pos,
        color = Color.from(spark.color),
        intensity = spark.intensity * math.min(2, 0.5 + damage / 40),
        radius = spark.radius,
        duration = spark.duration,
        targetId = ship and ship.id or nil,
    })
    return absorbed
end

return DebrisImpact
