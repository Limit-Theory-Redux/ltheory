-- TEMPORARY combat probe (LTR_HITPROBE=1): delete after diagnosis
local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local mode = os.getenv("LTR_HITPROBE")
-- "1": log only; "auto": also fly to the nearest ship and attack it
local P = { on = mode == "1" or mode == "auto", auto = mode == "auto", t = 0 }
---@param e Entity?
---@return Position|false|nil, number|false|nil
local function pos(e)
    local c = e and e:isValid() and e:get(PhysicsComponents.RigidBody)
    local b = c and c:getRigidBody()
    return b and b:getPos(), c and c:getRadius()
end
---@alias HitProbeComp WeaponProjectile|{ sourceShip?: Entity, targetEntity?: Entity, targetBody?: RigidBodyComponent, range?: number, _rpgMult?: number, getDamage?: fun(self: unknown): number }

---@param comp HitProbeComp
---@param hit boolean
---@param chance number?
function P.roll(comp, hit, chance)
    if not P.on or comp.sourceShip ~= Meridian.playerShip then return end
    local a, b = pos(comp.sourceShip), pos(comp.targetEntity)
    local d = a and b and math.sqrt((a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2) or -1
    Log.Info("PROBE roll hit=%s chance=%.2f dist=%.2f range=%s", tostring(hit), chance or -1, d, tostring(comp.range))
end
---@param comp HitProbeComp
---@param what string
---@param ent Entity?
function P.done(comp, what, ent)
    if not P.on or comp.sourceShip ~= Meridian.playerShip then return end
    local _, r = pos(comp.targetEntity)
    Log.Info("PROBE end %s target=%s hitEnt=%s targetRadius=%s targetBody=%s", what,
        tostring(comp.targetEntity and comp.targetEntity.id), tostring(ent and ent.id), tostring(r), tostring(comp.targetBody))
end
---@param comp HitProbeComp
---@param total number
---@param hull number
---@param absorbed number
---@param shield number?
---@param regen number?
---@param hp number
function P.damage(comp, total, hull, absorbed, shield, regen, hp)
    if not P.on or comp.sourceShip ~= Meridian.playerShip then return end
    Log.Info("PROBE dmg base=%.2f rpgMult=%.2f total=%.2f hull=%.2f absorbed=%.2f shieldNow=%s regen=%s hp=%.1f",
        comp:getDamage(), comp._rpgMult or 1, total, hull, absorbed, tostring(shield), tostring(regen), hp)
end
---@param game Meridian
---@param dt number
function P.tick(game, dt)
    if not P.on or not game.playerShip or not game.npcs then return end
    P.t = P.t + dt
    if P.t < 1 then return end
    P.t = 0
    local me = pos(game.playerShip)
    if game.target and game.target:isValid() then
        local h = game.target:get(CoreComponents.Health)
        Log.Info("PROBE target hp=%.1f/%.1f attacking=%s battery=%s", h and h:getCurrentHealth() or -1,
            h and h:getMaxHealth() or -1, tostring(game.attacking), tostring(game.playerBattery ~= nil))
        return
    end
    if not P.auto then return end
    local best, bd
    for _, npc in ipairs(game:mapNpcs()) do
        local p = npc.entity:isValid() and pos(npc.entity)
        if p and me and npc.faction then
            local d = (p.x-me.x)^2+(p.y-me.y)^2+(p.z-me.z)^2
            if not bd or d < bd then best, bd = npc, d end
        end
    end
    if not best then Log.Info("PROBE no npc") return end
    local p = pos(best.entity)
    ---@cast p Position
    local rb = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    rb:setPos(Position(p.x + 3, p.y + 1, p.z + 3))
    game.hostilityAccepted = game.hostilityAccepted or {}
    game.hostilityAccepted[best.faction] = true
    game:attackTarget(best.entity, best.label, best.faction)
    Log.Info("PROBE attacking %s (%s)", tostring(best.label), tostring(best.faction))
end
return P
