local Registry = require("Core.ECS.Registry")
local SaveGame = require("Core.Save.SaveGame")
local SaveContext = require("Core.Save.SaveContext")
local EntitySerializer = require("Core.Save.EntitySerializer")
local SimClock = require("Shared.Helpers.SimClock")
local Presence = require("Modules.Presence")
local Salvage = require("Modules.Salvage.Components")
local Factions = require("Modules.Factions.Components")

-- Design: doc/script/presence.md

---The wrecks in the star systems the player is not in. A jump tears down the system the player leaves;
---its wrecks are first written into a record of that system (`leave`), the way a save writes the world
---(`EntitySerializer`, of the wrecks alone), and come back from it when the player enters the system
---again (`enter`): where they lay, with the cargo, the scrap and the log they had. A site's wrecks
---(`SitePiece`) are its site's to make again.
---
---Kept are at most `perSystem` wrecks a system and `inAll` over every system. Past the first the
---emptiest go, of equally empty ones the oldest; past the second those of the system left longest ago.
---@class LeftWrecks
---@overload fun(self: LeftWrecks): LeftWrecks class internal
---@overload fun(): LeftWrecks class external
local LeftWrecks = Class("LeftWrecks", function(self)
    self.perSystem = 40
    self.inAll = 400
    self:clear()
end)

---@class LeftWreck
---@field name string
---@field x number Where it lay (game units)
---@field y number
---@field z number
---@field units number Units of scrap and cargo left in it
---@field lostAt number The economy's time its ship was lost (or it was first left behind, without a log)
---@field seen boolean The player had it in contact
---@field faction string|nil The names of the factions its log tells of: they are other entities on return
---@field killerFaction string|nil

---@class LeftWrecksSystem
---@field at number The economy's time the player left
---@field sections table<string, { version: integer, data: table }> The wrecks, as `EntitySerializer` writes them
---@field wrecks LeftWreck[] What is known of each without building it, by its index in `sections`

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---Forgets every record (a game ended or another begins).
function LeftWrecks:clear()
    ---@type table<integer, LeftWrecksSystem>
    self.bySystem = {}
end

---The wrecks left in a system; none for the system the player is in.
---@param systemId integer
---@return LeftWreck[]
function LeftWrecks:of(systemId)
    local system = self.bySystem[systemId]
    return system and system.wrecks or {}
end

---@return integer
function LeftWrecks:count()
    local n = 0
    for _, system in pairs(self.bySystem) do n = n + #system.wrecks end
    return n
end

---A faction's name, while it is there.
---@param faction Entity|nil
---@return string|nil
local function factionName(faction)
    faction = Registry:alive(faction)
    local data = faction and faction:get(Factions.Faction)
    return data and data:getName()
end

---Units of scrap and cargo left in a wreck.
---@param data WreckComponent
---@return number
local function unitsIn(data)
    local units = data:getScrap()
    for _, quantity in pairs(data:getCargo()) do units = units + quantity end
    return units
end

---What is noted of a wreck beside its saved self.
---@param found { wreck: Entity, units: number, lostAt: number }
---@return LeftWreck
local function note(found)
    local wreck = found.wreck
    local data, log = wreck:get(Salvage.Wreck), wreck:get(Salvage.WreckLog)
    local p = wreck:get(Presence.Components.VirtualBody):getPosition()
    return {
        name = data:getName(), x = p.x, y = p.y, z = p.z, units = found.units, lostAt = found.lostAt,
        seen = data:isSeen(), faction = log and factionName(log.faction),
        killerFaction = log and factionName(log.killerFaction),
    }
end

---Keeps the wrecks of the system the player leaves, before the teardown destroys them.
---@param systemId integer|nil
---@return integer count The wrecks kept
function LeftWrecks:leave(systemId)
    if not systemId then return 0 end
    local SitePiece = require("Modules.Sites.Components").SitePiece
    local WreckSystem = require("Modules.Salvage.Systems.WreckSystem")
    -- What was done to a hulk in the scene is its wreck's; one broken up or emptied goes.
    WreckSystem:update()
    local at, found = now(), {}
    for order, wreck in ipairs(WreckSystem:getWrecks()) do
        if not wreck:get(SitePiece) then
            require("Modules.Salvage.Managers.WreckLogs").seal(wreck)
            local log = wreck:get(Salvage.WreckLog)
            found[#found + 1] = { wreck = wreck, order = order, units = unitsIn(wreck:get(Salvage.Wreck)),
                lostAt = log and log.lostAt or at }
        end
    end
    table.sort(found, function(a, b)
        if a.units ~= b.units then return a.units > b.units end
        if a.lostAt ~= b.lostAt then return a.lostAt > b.lostAt end
        return a.order > b.order
    end)
    self.bySystem[systemId] = nil
    if #found == 0 then return 0 end
    SaveGame.loadSchemas()
    local only, kept = {}, math.min(#found, self.perSystem)
    for i = 1, kept do only[found[i].wreck.id] = true end
    local ctx, sections, wrecks = SaveContext("save"), {}, {}
    for _, s in ipairs(EntitySerializer.save(ctx, Registry, { only = only })) do
        sections[s.id] = { version = s.version, data = s.data }
    end
    for i = 1, kept do wrecks[ctx.indexOf[found[i].wreck.id]] = note(found[i]) end
    self.bySystem[systemId] = { at = at, sections = sections, wrecks = wrecks }
    self:trim(systemId)
    Log.Info("LeftWrecks: %d of %d wrecks kept in system %d", kept, #found, systemId)
    return kept
end

---Lets go of the wrecks of the systems left longest ago while there are more than `inAll`.
---@param keep integer The system just left: its wrecks stay
function LeftWrecks:trim(keep)
    local count = self:count()
    while count > self.inAll do
        local oldest
        for id, system in pairs(self.bySystem) do
            local other = oldest and self.bySystem[oldest]
            if id ~= keep and (not other or system.at < other.at or (system.at == other.at and id < oldest)) then
                oldest = id
            end
        end
        if not oldest then return end
        count = count - #self.bySystem[oldest].wrecks
        self.bySystem[oldest] = nil
    end
end

---The live system's factions by name.
---@return table<string, Entity>
local function factionsByName()
    local byName = {}
    for faction, data in Registry:view(Factions.Faction) do byName[data:getName()] = faction end
    return byName
end

---Brings back the wrecks of the system the player enters, once its factions are there. They are the
---live system's again: their records go.
---@param systemId integer|nil
---@return Entity[] wrecks
function LeftWrecks:enter(systemId)
    local system = systemId and self.bySystem[systemId]
    if not system then return {} end
    self.bySystem[systemId] = nil
    SaveGame.loadSchemas()
    local ctx = SaveContext("load")
    local entities = EntitySerializer.load(ctx, Registry, system.sections)
    local out, factions, at = {}, factionsByName(), now()
    for i, left in ipairs(system.wrecks) do
        local wreck = entities[i]
        local data = wreck and Registry:hasEntity(wreck) and wreck:get(Salvage.Wreck)
        if data then
            -- As cold as the time since its loss makes it.
            data:setLostAt(SimClock:now() - math.max(0, at - left.lostAt))
            local log = wreck:get(Salvage.WreckLog)
            if log then
                log.faction = left.faction and factions[left.faction]
                log.killerFaction = left.killerFaction and factions[left.killerFaction]
            end
            out[#out + 1] = wreck
        end
    end
    local lines = ctx:reportLines()
    if #lines > 0 then Log.Info("LeftWrecks: %s", table.concat(lines, "; ")) end
    Log.Info("LeftWrecks: %d wrecks back in system %d", #out, systemId)
    return out
end

-- Saving ----------------------------------------------------------------------------------------------

---The records as plain data, in the systems' order (nil for none).
---@return table[]|nil
function LeftWrecks:data()
    local out = {}
    for id, system in pairs(self.bySystem) do
        out[#out + 1] = { system = id, at = system.at, sections = system.sections, wrecks = system.wrecks }
    end
    table.sort(out, function(a, b) return a.system < b.system end)
    return #out > 0 and out or nil
end

---Loads the records from `data` (`LeftWrecks:data`).
---@param data table[]
function LeftWrecks:load(data)
    self:clear()
    for _, d in ipairs(data) do
        if d.system and d.sections then
            self.bySystem[d.system] = { at = d.at or 0, sections = d.sections, wrecks = d.wrecks or {} }
        end
    end
end

return LeftWrecks()
