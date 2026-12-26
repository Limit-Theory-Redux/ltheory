local Query = require("Shared.Query.Query")
local QueryKinds = require("Shared.Query.QueryKinds")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MissionManager = require("Modules.Missions.Managers.MissionManager")

-- Design: doc/script/missions.md

---What offers missions. A source listens to world events, decides whether what happened concerns
---the player and offers a mission kind (`offer`): the thing it heard of is given to the kind's role
---of the same name, the kind's other roles are bound in the world, and the mission is made when they
---bind. Each source keeps the keys it has offered (saved), so one thing makes one mission: a key is
---the entity the mission came from (a wreck, a contract's project) or a name (a tutorial's id).
---@class MissionSources
local MissionSources = Class("MissionSources", function(self)
    ---@type table<string, MissionSource>
    self.sources = {}
    ---@type table<string, table<string, boolean>> Per source, the keys offered ("#<entity id>" or a name)
    self.offered = {}
    ---@type table<string, fun()> The world event kinds listened to, with their unsubscribe
    self.listening = {}
    ---@type fun(mission: Entity)|nil Told of each mission offered (the mission system)
    self.onOffered = nil
end)

---@class MissionSource
---@field name string
---@field events WorldEventKind[] What it listens to
---@field heard fun(sources: MissionSources, kind: string, payload: table) Offers what concerns the player

---Adds a source and listens to its events.
---@param name string
---@param def { events: WorldEventKind[], heard: fun(sources: MissionSources, kind: string, payload: table) }
---@return MissionSource
function MissionSources:register(name, def)
    assert(not self.sources[name], "MissionSources: " .. name .. " is registered already")
    local source = { name = name, events = def.events or {}, heard = def.heard }
    self.sources[name] = source
    for _, kind in ipairs(source.events) do
        if not self.listening[kind] then
            self.listening[kind] = WorldEvents:subscribe(kind, function(payload) self:dispatch(kind, payload) end)
        end
    end
    return source
end

---@param kind string
---@param payload table
function MissionSources:dispatch(kind, payload)
    if not PlayerManager:getShip() then return end
    local names = {}
    for name, source in pairs(self.sources) do
        for _, k in ipairs(source.events) do
            if k == kind then names[#names + 1] = name break end
        end
    end
    -- In the same order every run: a source's offers draw seeds and bind against the same world.
    table.sort(names)
    for _, name in ipairs(names) do self.sources[name].heard(self, kind, payload) end
end

---@param key Entity|string
---@return string
local function keyOf(key)
    return rawtype(key) == "string" and key or ("#" .. key.id)
end

---Whether a source has offered a key.
---@param source string
---@param key Entity|string
---@return boolean
function MissionSources:hasOffered(source, key)
    local keys = self.offered[source]
    return keys ~= nil and keys[keyOf(key)] == true
end

---A number from text, for seeds.
local function hash(text)
    local h = 5381
    for i = 1, #text do h = (h * 33 + text:byte(i)) % 2147483647 end
    return h
end

---@class MissionOffer
---@field kind string A `MissionDefs` id
---@field key Entity|string What it comes from
---@field given table<string, any>|nil Things for the kind's roles of these names (each must match its role)
---@field causes table[]|nil
---@field seed integer|nil Added to the key's own
---@field again boolean|nil Offered even when the key was offered before (a contract tracked again)

---Offers a mission of a kind for a key the source has not offered yet (or again, when the offer says): binds the kind's roles (the
---given ones first) and makes the mission. Nil when the key was offered already, a given thing does
---not match its role, or a required role found nothing; the key counts as offered only once a
---mission is made.
---@param source string
---@param offer MissionOffer
---@return Entity|nil
function MissionSources:offer(source, offer)
    local def = assert(MissionDefs.get(offer.kind), "MissionSources: no mission kind " .. tostring(offer.kind))
    if not offer.again and self:hasOffered(source, offer.key) then return nil end
    local key = keyOf(offer.key)
    local ctx = Query.context({ seed = hash(source .. key) + (offer.seed or 0), player = PlayerManager:getShip() })
    for _, role in ipairs(def.roles) do
        local thing = offer.given and offer.given[role.name]
        if thing ~= nil then
            local kind = QueryKinds.get(role.select.kind)
            if not kind.exists(thing) then return nil end
            ctx.roles[role.name], ctx.kinds[role.name] = thing, kind
        end
    end
    local ok, missing = Query.bind(def.roles, ctx)
    if not ok then
        Log.Debug("[Missions] %s: %s not offered, no %s", source, def.id, missing)
        return nil
    end
    -- The given things are matched once every role is bound, so a selector relative to another
    -- role can be tested.
    for _, role in ipairs(Query.order(def.roles)) do
        local thing = offer.given and offer.given[role.name]
        if thing ~= nil and not Query.matches(role.select, thing, ctx) then
            Log.Debug("[Missions] %s: %s not offered, the given %s does not match its role", source, def.id, role.name)
            return nil
        end
    end
    for _, role in ipairs(def.roles) do
        if role.tells then QueryKinds.tell(role.select.kind, ctx.roles[role.name]) end
    end
    local mission = MissionManager:create({
        kind = def.id, ctx = ctx, causes = offer.causes,
        keyId = rawtype(offer.key) ~= "string" and offer.key.id or nil,
        keyName = rawtype(offer.key) == "string" and offer.key or nil,
    })
    if not mission then return nil end
    self.offered[source] = self.offered[source] or {}
    self.offered[source][key] = true
    if self.onOffered then self.onOffered(mission) end
    return mission
end

---Forgets the keys offered (the game ended). The sources stay registered.
function MissionSources:clear()
    self.offered = {}
end

return MissionSources()
