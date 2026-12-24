-- Helpers the map modes share for their layers in the player's system (`MapMode` zones, lanes,
-- systemLegend): distances between entries, counts by a key, the ships' weapon reach and jobs, and
-- short numbers and names.

local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

local SystemMarks = {}

---An entry's position this frame (its body's, or a mark's own).
---@return Position
function SystemMarks.posOf(entry)
    if entry.where then return entry.where() or entry.last or Position(0, 0, 0) end
    if entry.pos then return entry.pos end
    if entry.rb then return entry.rb:getPos() end
    return entry.transform:getPos()
end

---The distance between two entries, game units.
function SystemMarks.distance(a, b)
    local p, q = SystemMarks.posOf(a), SystemMarks.posOf(b)
    return math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2)
end

---The entries of `view` that `keep(entry)` accepts, counted by `keyOf(entry)` (nil: not counted).
---@return table<any, integer> counts, any[] keys in first-seen order, table<any, table> first entry of each
function SystemMarks.count(view, keyOf)
    local counts, order, first = {}, {}, {}
    for _, e in ipairs(view.entries or {}) do
        local key = keyOf(e)
        if key ~= nil then
            if not counts[key] then
                counts[key] = 0
                order[#order + 1] = key
                first[key] = e
            end
            counts[key] = counts[key] + 1
        end
    end
    return counts, order, first
end

---Whether an entity still exists (a ship may be destroyed between a scan and a frame).
function SystemMarks.alive(entity)
    return entity ~= nil and Registry:hasEntity(entity)
end

-- Weapon reach by ship id: a ship's turrets do not change while it flies.
local weaponReach = {}

---The longest reach of a ship's weapons (its turrets' weapons), game units; 0 without weapons.
---@param ship Entity
function SystemMarks.weaponRange(ship)
    local id = ship.id
    local cached = weaponReach[id]
    if cached then return cached end
    local Constructs = require("Modules.Constructs.Components")
    local WeaponResolver = require("Shared.Content.WeaponResolver")
    local best = 0
    local kids = ship:get(CoreComponents.Children)
    if kids then
        for child in kids:iterChildren() do
            local turret = Registry:hasEntity(child) and child:get(Constructs.Turret)
            if turret then
                local w = WeaponResolver:resolve({ weaponId = turret.weaponId, weaponRef = turret.weaponRef })
                best = math.max(best, w and w.range or 0)
            end
        end
    end
    weaponReach[id] = best
    return best
end

---How far a station's security answers an attack, game units (`CombatAgentSystem.guardRange`).
function SystemMarks.guardRange()
    local combat = require("Modules.Factions.Systems.CombatAgentSystem")
    return combat.guardRange or ScaleConfig:toGameUnits(40e3, "starSystem")
end

---A ship's economy job (its commander's `EconomyAgentComponent`), or nil.
---@return EconomyJob|nil job, EconomyAgentComponent|nil agent
function SystemMarks.jobOf(ship)
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local Economy = require("Modules.Economy.Components")
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    return agent and agent.job, agent
end

---The entity of an id, while it exists.
function SystemMarks.entityOf(id)
    if not id then return nil end
    local e = Registry:getEntityById(id)
    return e and Registry:hasEntity(e) and e or nil
end

---Where an entity is (its virtual body's place for one not in the scene, such as a wreck; else its
---rigid body's or transform's), or nil when it has none.
---@return Position|nil
function SystemMarks.where(entity)
    if not entity then return nil end
    local Presence = require("Modules.Presence")
    local virtual = entity:get(Presence.Components.VirtualBody)
    if virtual then
        local body = Presence.System:bodyOf(entity)
        if body then return body:getPos() end
        return virtual:getPosition()
    end
    local Physics = require("Modules.Physics.Components")
    local rb = entity:get(Physics.RigidBody)
    local body = rb and rb:getRigidBody()
    if body then return body:getPos() end
    local transform = entity:get(Physics.Transform)
    return transform and transform:getPos() or nil
end

---Forgets what was cached of the ships (a new system).
function SystemMarks.reset()
    weaponReach = {}
end

---An item's name to read: "IronOre" reads "Iron Ore".
function SystemMarks.itemName(itemId)
    local Items = require("Shared.Registries.Items")
    local def = itemId and Items:getDefinition(itemId)
    return def and def.name and (def.name:gsub("(%l)(%u)", "%1 %2")) or "?"
end

---The colour of a style row ({ r, g, b, name, ... }): its first three.
function SystemMarks.rgb(t)
    return t and { t[1], t[2], t[3] } or nil
end

---A count of units, short: 950, 12.4k, 3.1M.
function SystemMarks.units(n)
    if n >= 1e6 then return string.format("%.1fM", n / 1e6) end
    if n >= 1e4 then return string.format("%.0fk", n / 1e3) end
    if n >= 1e3 then return string.format("%.1fk", n / 1e3) end
    return string.format("%d", math.floor(n + 0.5))
end

return SystemMarks
