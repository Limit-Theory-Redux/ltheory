local Items = require("Shared.Registries.Items")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local ExplorationData = require("Shared.Data.ExplorationData")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local Sfx = require("Shared.Audio.Sfx")
local Copy = require("Shared.Copy")

--- Reverse Engineering & Data Decoding: converts salvaged data items
--- (Volatile Circuit, Encrypted Field Array, Encrypted Flight Record, Xeno Relics, Overcharged Core Fragment)
--- into Blueprint Copies (BPCs), rare Mk II modules, hidden site/anomaly leads,
--- and Explorer profession XP.
---@class (exact) DataResearch
---@field PROGRAMS DataResearchProgram[]
---@field available fun(stationKey: string|nil, itemId: integer): integer
---@field list fun(stationKey: string|nil): { program: DataResearchProgram, def: ItemDefinition, have: integer }[]
---@field decode fun(game: Meridian, stationKey: string|nil, program: DataResearchProgram): boolean, string
local DataResearch = {}

---@type DataResearchProgram[]
DataResearch.PROGRAMS = {
    {
        item = "Volatile Circuit",
        cost = 2,
        bpcRuns = { 1, 2 },
        rareModChance = 0.08,
        revealLead = "salvage",
        xp = 15,
        summary = "1-2 runs of a random recipe, maybe a salvage site's location (+15 Explorer XP)",
    },
    {
        item = "Encrypted Field Array",
        cost = 2,
        bpcRuns = { 2, 3 },
        rareModChance = 0.18,
        revealLead = "salvage",
        xp = 25,
        summary = "2-3 runs of a factory or hullworks recipe, sometimes a Mk II module (+25 Explorer XP)",
    },
    {
        item = "Encrypted Flight Record",
        cost = 1,
        bpcRuns = { 3, 4 },
        rareModChance = 0.35,
        revealLead = "anomaly",
        xp = 45,
        summary = "3-4 runs of a random recipe, often a Mk II module, and an unstable anomaly's location (+45 Explorer XP)",
    },
    {
        item = "Xeno Relics",
        cost = 1,
        bpcRuns = { 2, 4 },
        rareModChance = 0.65,
        revealLead = "anomaly",
        xp = 55,
        summary = "Most likely a rare Mk II module, and runs of a high-grade recipe (+55 Explorer XP)",
    },
    {
        item = "Overcharged Core Fragment",
        cost = 1,
        bpcRuns = { 4, 5 },
        rareModChance = 1.00,
        revealLead = "anomaly",
        xp = 90,
        summary = "A Mk II module for certain, 4-5 runs of a random recipe and an anomaly lead (+90 Explorer XP)",
    },
}

---@param name string
---@return ItemDefinition|nil
local function itemDef(name)
    local def = Items:getByName(name)
    if def then return def end
    return Items.byName and Items.byName[name:gsub("[^%w]", "")]
end

--- How many units of `itemId` are available across hold + docked hangar.
---@param stationKey string|nil
---@param itemId integer
---@return integer
function DataResearch.available(stationKey, itemId)
    local hold = PlayerCargo:get()
    local hangar = stationKey and PlayerFactories:hangar(stationKey)
    return (hold and hold:count(itemId) or 0) + (hangar and hangar:count(itemId) or 0)
end

--- Consume `count` units from hangar first, then ship hold.
---@param stationKey string|nil
---@param itemId integer
---@param count integer
---@return boolean
local function consume(stationKey, itemId, count)
    local need = count
    local hangar = stationKey and PlayerFactories:hangar(stationKey)
    if hangar then need = need - hangar:remove(itemId, need) end
    if need > 0 then
        local hold = PlayerCargo:get()
        if hold then need = need - hold:remove(itemId, need) end
    end
    return need <= 0
end

---@alias DataResearchProgram { item: string, cost: integer, bpcRuns: integer[], rareModChance: number, label?: string, desc?: string, revealLead?: string, xp?: number, summary?: string }

--- List all decode programs with current available counts.
---@param stationKey string|nil
---@return { program: DataResearchProgram, def: ItemDefinition, have: integer }[]
function DataResearch.list(stationKey)
    ---@type { program: DataResearchProgram, def: ItemDefinition, have: integer }[]
    local out = {}
    for _, p in ipairs(DataResearch.PROGRAMS) do
        local def = itemDef(p.item)
        if def then
            out[#out + 1] = {
                program = p,
                def = def,
                have = DataResearch.available(stationKey, def.id),
            }
        end
    end
    return out
end

--- Execute a reverse-engineering decode. Returns ok, message.
---@param game Meridian
---@param stationKey string|nil
---@param program DataResearchProgram
---@return boolean, string
function DataResearch.decode(game, stationKey, program)
    local def = itemDef(program.item)
    if not def then return false, "Unknown data item." end
    if DataResearch.available(stationKey, def.id) < program.cost then
        return false, string.format("Need %d %s.", program.cost, def.displayName)
    end
    consume(stationKey, def.id, program.cost)
    require("Modules.Progression.Academy"):note("decode")

    local rng = RNG.FromTime()
    ---@type string[]
    local rewards = {}

    -- 1. Limited runs of a blueprint
    local recipe = PlayerBlueprints:randomDrop(rng)
    if recipe then
        local runs = rng:getInt(program.bpcRuns[1], program.bpcRuns[2])
        PlayerBlueprints:grantCopy(recipe.id, runs)
        rewards[#rewards + 1] = string.format("%s of %s", Copy.plural(runs, "run"), recipe.displayName)
    end

    -- 2. Rare Mk II module recovery
    local bonusChance = program.rareModChance * ProfessionTracks:multiplier("explorer")
    if rng:getUniform() < bonusChance then
        local pool = ExplorationData.salvage().rareModulePool
        if pool and #pool > 0 then
            local modName = pool[rng:getInt(1, #pool)]
            local modDef = itemDef(modName)
            if modDef then
                local hangar = stationKey and PlayerFactories:hangar(stationKey)
                local targetStore = hangar or PlayerCargo:get()
                if targetStore then
                    targetStore:add(modDef.id, 1)
                    rewards[#rewards + 1] = modDef.displayName .. " (in storage)"
                end
            end
        end
    end

    -- 3. Hidden site / Unstable Anomaly coordinates lead
    if program.revealLead == "anomaly" then
        local anom = require("Modules.Exploration.Managers.UnstableAnomalies"):revealOne(game)
        if anom then
            rewards[#rewards + 1] = "Anomaly coords -> " .. anom.destName
        end
    elseif program.revealLead == "salvage" then
        local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
        for _, s in ipairs(SalvageSites.sites or {}) do
            if not s.discovered and not s.cleared then
                SalvageSites:discoverSite(s, game, true)
                rewards[#rewards + 1] = "Salvage coords: " .. s.name
                break
            end
        end
    end

    ProfessionTracks:addXp("explorer", program.xp, game)
    require("Modules.NPC.Influence").intel()
    if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.75) end
    local msg = string.format("Decoded %s -> %s", def.displayName,
        #rewards > 0 and table.concat(rewards, "  ·  ") or "data logged")
    return true, msg
end

return DataResearch
