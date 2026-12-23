local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local Factions = require("Modules.NPC.Factions")

--- Shared combat-status helper for interdiction checks and allied-target
--- queries across `AbilitySystem`, `NpcSystem`, and `NpcWarp`.
---@class (exact) CombatStatusHelper
---@field isInterdicted fun(record: NpcRecord|nil, now?: number): boolean
---@field findNearbyAllies fun(ship: Entity|nil, game: Meridian|nil, radius: number): NpcRecord[]
local CombatStatusHelper = {}

--- Resolve the faction identity of `ship` (player, NPC record, or Targetable team).
---@param ship Entity
---@param game Meridian|nil
---@return string|nil
local function resolveFaction(ship, game)
    local playerShip = (game and game.playerShip) or (Meridian and Meridian.playerShip)
    if playerShip ~= nil and ship == playerShip then
        return Factions.Player
    end
    local rec = game and game.npcs and game.npcs.byEntity and game.npcs.byEntity[ship]
    if rec and rec.faction then
        return rec.faction
    end
    local targetable = ship:get(ConstructComponents.Targetable)
    if targetable and targetable.getTeam then
        return targetable:getTeam()
    end
    return nil
end

--- Whether `record` is currently pinned by an interdiction pulse
--- (`_interdictedUntil`). Clears `_interdictedUntil` once `now` (default
--- `Engine:getTime()`) has reached or passed it.
---@param record NpcRecord|nil
---@param now? number
---@return boolean
function CombatStatusHelper.isInterdicted(record, now)
    if not record then return false end
    local untilTime = record._interdictedUntil
    if not untilTime then return false end
    local currentTime = now
    if currentTime == nil and Engine and Engine.getTime then
        currentTime = Engine:getTime()
    end
    if currentTime and currentTime >= untilTime then
        record._interdictedUntil = nil
        return false
    end
    return true
end

--- Return valid, alive, non-hostile NPC records within `radius` (game units)
--- of `ship`, excluding `ship` itself.
---@param ship Entity|nil
---@param game Meridian|nil
---@param radius number
---@return NpcRecord[]
function CombatStatusHelper.findNearbyAllies(ship, game, radius)
    ---@type NpcRecord[]
    local allies = {}
    if not ship or not ship:isValid() or not game or not game.npcs then
        return allies
    end
    local records = game.npcs.records
    if not records or radius <= 0 then
        return allies
    end
    local casterFaction = resolveFaction(ship, game)
    if not casterFaction then
        return allies
    end
    local tr = ship:get(PhysicsComponents.Transform)
    local pos = tr and tr:getPos()
    if not pos then
        return allies
    end
    local radiusSq = radius * radius
    for _, npc in ipairs(records) do
        local ent = npc.entity
        if not npc.dead and not npc.removed and ent and ent ~= ship and ent:isValid() then
            local health = ent:get(CoreComponents.Health)
            local alive = true
            if health then
                if (health.isDestroyed and health:isDestroyed()) or health:getCurrentHealth() <= 0 then
                    alive = false
                end
            end
            if alive then
                local npcFaction = npc.faction
                if not npcFaction then
                    local nTgt = ent:get(ConstructComponents.Targetable)
                    if nTgt and nTgt.getTeam then
                        npcFaction = nTgt:getTeam()
                    end
                end
                if npcFaction and not Factions.isHostile(casterFaction, npcFaction) then
                    local nTr = ent:get(PhysicsComponents.Transform)
                    local nPos = nTr and nTr:getPos()
                    if nPos then
                        local dx = nPos.x - pos.x
                        local dy = nPos.y - pos.y
                        local dz = nPos.z - pos.z
                        if (dx * dx + dy * dy + dz * dz) <= radiusSq then
                            allies[#allies + 1] = npc
                        end
                    end
                end
            end
        end
    end
    return allies
end

return CombatStatusHelper
