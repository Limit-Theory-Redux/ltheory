local Productions = require("Shared.Registries.Productions")
local ProductionDefinition = require("Shared.Types.ProductionDefinition")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")

--- The player's Blueprint Library:
---   * Permanent Schematics (BPOs): unlocked once, usable at any station with
---     manufacturing capacity. Completing runs builds automatic Mastery
---     (Core -> Skilled -> Master) for faster builds and lower fees — no
---     tedious ME/TE research queues.
---   * Overclocked Copies (BPCs): limited-run schematics (e.g. looted from
---     bounties or wrecks) that build faster and with a smaller station fee
---     (Config.game.progression.copies).
---@class (exact) PlayerBlueprints
---@field owned table<integer, { runs: integer }>
---@field copies table<integer, integer>
---@field version integer
---@field runMargin fun(recipe: ProductionDefinition): number
---@field licenseCost fun(recipe: ProductionDefinition): integer
---@field masteryLadder fun(recipe: ProductionDefinition|nil): { tier: string, need: integer, speed: number, fee: number, bonusChance: number }[]
---@field copyBonus fun(): { speedMult: number, feeMult: number }
local PlayerBlueprints = {
    owned = {},  -- recipeId -> { runs = integer }
    copies = {}, -- recipeId -> integer (remaining BPC runs)
    version = 0,
}

---@param recipe ProductionDefinition
---@return number
local function recipeOutputValue(recipe)
    local value = 0
    for _, entry in ipairs(recipe.outputs or {}) do
        local price = entry.item.startEquilibriumPrice or Config.game.trade.defaultPrice
        value = value + price * entry.count
    end
    return value
end

local function progression() return Config.game.progression end

--- Starter schematics unlocked on a new career
--- (Config.game.progression.starterSchematics): the basic alloys and
--- materials, so a miner can turn to industry at once.
function PlayerBlueprints:reset()
    self.owned = {}
    self.copies = {}
    self.version = self.version + 1
    local starter = progression().starterSchematics
    ---@type table<string, boolean>
    local classes = {}
    ---@type table<string, boolean>
    local named = {}
    for _, class in ipairs(starter.classes or {}) do classes[class] = true end
    for _, name in ipairs(starter.include or {}) do named[name] = true end
    for _, recipe in ipairs(Productions:getAll()) do
        local val = recipeOutputValue(recipe)
        if named[recipe.displayName]
            or (classes[recipe.class] and val > 0 and val <= starter.maxOutputValue) then
            self.owned[recipe.id] = { runs = 0 }
        end
    end
end

function PlayerBlueprints:ensureInit()
    if next(self.owned) == nil and next(self.copies) == nil then
        self:reset()
    end
end

---@param recipeId integer
---@return boolean
function PlayerBlueprints:owns(recipeId)
    self:ensureInit()
    return self.owned[recipeId] ~= nil
end

---@param recipeId integer
---@return integer
function PlayerBlueprints:copyRuns(recipeId)
    self:ensureInit()
    return self.copies[recipeId] or 0
end

---@param recipeId integer
---@return boolean
function PlayerBlueprints:canBuild(recipeId)
    return self:owns(recipeId) or self:copyRuns(recipeId) > 0
end

---@param recipe ProductionDefinition
---@return number
local function recipeInputValue(recipe)
    local value = 0
    for _, entry in ipairs(recipe.inputs or {}) do
        local price = entry.item.startEquilibriumPrice or Config.game.trade.defaultPrice
        value = value + price * entry.count
    end
    return value
end

--- What one run of a recipe earns a renter at equilibrium prices: the
--- outputs less the inputs and the station's cut (no Mastery).
---@param recipe ProductionDefinition
---@return number
function PlayerBlueprints.runMargin(recipe)
    local out = recipeOutputValue(recipe)
    local cfg = Config.game.factory
    local fee = math.max(cfg.rentMinFee, math.ceil(out * cfg.rentShare))
    return out - recipeInputValue(recipe) - fee
end

---@param recipe ProductionDefinition
---@param outValue number
---@return number
local function paybackRunsFor(recipe, outValue)
    local cfg = Config.game.factory.licence
    local tiers = cfg.paybackTiers
    if tiers then
        local bestMin, bestRuns = -1, nil
        for _, tier in ipairs(tiers) do
            if outValue >= tier.minOutputValue and tier.minOutputValue > bestMin then
                local tierRuns = tier[recipe.class] or tier.Factory
                if tierRuns then
                    bestMin = tier.minOutputValue
                    bestRuns = tierRuns
                end
            end
        end
        if bestRuns then return bestRuns end
    end
    return cfg.paybackRuns[recipe.class] or cfg.paybackRuns.Factory
end

--- Purchase price of a permanent schematic (BPO): what `paybackRuns` runs
--- of it earn at equilibrium prices (Config.game.factory.licence), scaled
--- by output value tier (`paybackTiers`). A recipe with a thin margin (or
--- none) is priced off `minMarginShare` of its output instead, so it is
--- never close to free.
---@param recipe ProductionDefinition
---@return integer
function PlayerBlueprints.licenseCost(recipe)
    local cfg = Config.game.factory.licence
    local outValue = recipeOutputValue(recipe)
    local perRun = math.max(PlayerBlueprints.runMargin(recipe), outValue * cfg.minMarginShare)
    local runs = paybackRunsFor(recipe, outValue)
    return math.max(cfg.minimum, math.floor(perRun * runs / 50 + 0.5) * 50)
end

--- Buy a permanent schematic (BPO) into the library.
---@param recipe ProductionDefinition
---@return boolean ok, string|nil reason
function PlayerBlueprints:buyLicense(recipe)
    self:ensureInit()
    if not recipe then return false, "invalid recipe" end
    if self.owned[recipe.id] then return false, "already owned" end
    local cost = PlayerBlueprints.licenseCost(recipe)
    if not PlayerWallet:has(cost) then
        return false, string.format("need %s", PlayerWallet.format(cost))
    end
    PlayerWallet:remove(cost, "License: " .. recipe.displayName)
    self.owned[recipe.id] = { runs = 0 }
    self.version = self.version + 1
    require("Modules.Progression.Academy"):note("unlock")
    return true
end

--- Award limited-run Overclocked BPCs (e.g. from bounty targets / loot).
---@param recipeId integer
---@param runs integer
function PlayerBlueprints:grantCopy(recipeId, runs)
    self:ensureInit()
    runs = math.max(1, math.floor(runs or 1))
    self.copies[recipeId] = (self.copies[recipeId] or 0) + runs
    self.version = self.version + 1
end

--- Consume 1 BPC run if using a copy (returns true if a copy run was used).
---@param recipeId integer
---@return boolean
function PlayerBlueprints:consumeCopy(recipeId)
    local rem = self.copies[recipeId] or 0
    if rem <= 0 then return false end
    if rem <= 1 then
        self.copies[recipeId] = nil
    else
        self.copies[recipeId] = rem - 1
    end
    self.version = self.version + 1
    return true
end

--- Record a completed run for Mastery progression.
---@param recipeId integer
function PlayerBlueprints:recordCompletion(recipeId)
    self:ensureInit()
    local entry = self.owned[recipeId]
    if entry then
        entry.runs = (entry.runs or 0) + 1
        self.version = self.version + 1
    end
end

--- Runs of `recipe` needed to reach each mastery tier, highest first
--- (Config.game.progression.mastery: scaled by the recipe's run time, so
--- short runs need more of them).
---@param recipe ProductionDefinition|nil
---@return { tier: string, need: integer, speed: number, fee: number, bonusChance: number }[]
function PlayerBlueprints.masteryLadder(recipe)
    local cfg = progression().mastery
    local duration = recipe and recipe.duration or cfg.refSeconds
    local scale = (cfg.refSeconds / math.max(1, duration)) ^ cfg.exponent
    ---@type { tier: string, need: integer, speed: number, fee: number, bonusChance: number }[]
    local ladder = {}
    local above = math.huge
    for _, level in ipairs(cfg.tiers) do
        local need = 0
        if level.runs > 0 then
            need = math.floor(level.runs * scale + 0.5)
            need = math.max(level.minRuns, math.min(level.maxRuns, need))
            need = math.min(need, above - 1)
        end
        above = need
        ladder[#ladder + 1] = { tier = level.tier, need = need, speed = level.speed, fee = level.fee,
            bonusChance = level.bonusChance or 0 }
    end
    return ladder
end

--- Mastery tier & bonuses for an owned schematic, by its completed runs
--- against `masteryLadder`, plus the next tier and the runs it needs.
---@param recipeId integer
---@return { tier: string, runs: integer, speedMult: number, feeMult: number, bonusChance: number, nextTier: string|nil, nextRuns: integer|nil }
function PlayerBlueprints:mastery(recipeId)
    self:ensureInit()
    local entry = self.owned[recipeId]
    local runs = entry and (entry.runs or 0) or 0
    local ladder = PlayerBlueprints.masteryLadder(Productions:getDefinition(recipeId))
    ---@type { tier: string, need: integer, speed: number, fee: number, bonusChance: number }|nil
    local best
    ---@type { tier: string, need: integer, speed: number, fee: number, bonusChance: number }|nil
    local nextUp
    for _, level in ipairs(ladder) do
        if runs >= level.need then best = level break end
        nextUp = level
    end
    best = best or ladder[#ladder]
    return { tier = best.tier, runs = runs, speedMult = best.speed, feeMult = best.fee,
             bonusChance = best.bonusChance, nextTier = nextUp and nextUp.tier, nextRuns = nextUp and nextUp.need }
end

--- An Overclocked copy's bonuses (Config.game.progression.copies).
---@return { speedMult: number, feeMult: number }
function PlayerBlueprints.copyBonus()
    local copies = progression().copies
    return { speedMult = copies.speed, feeMult = copies.fee }
end

--- Pick a random mid/high-tier Factory or Hullworks blueprint for a BPC drop.
---@param rng RNG|nil
---@return ProductionDefinition|nil
function PlayerBlueprints:randomDrop(rng)
    ---@type ProductionDefinition[]
    local pool = {}
    local minValue = progression().copyDrops.minOutputValue
    for _, recipe in ipairs(Productions:getAll()) do
        if recipe.class == ProductionDefinition.Class.Factory
            or recipe.class == ProductionDefinition.Class.Hullworks then
            if recipeOutputValue(recipe) >= minValue then
                pool[#pool + 1] = recipe
            end
        end
    end
    if #pool == 0 then return nil end
    local idx = rng and rng:getInt(1, #pool) or math.random(1, #pool)
    return pool[idx]
end

function PlayerBlueprints:save()
    self:ensureInit()
    ---@type table<string, { runs: integer }>
    local ownedOut = {}
    ---@type table<string, integer>
    local copiesOut = {}
    for id, data in pairs(self.owned) do
        ownedOut[tostring(id)] = { runs = data.runs or 0 }
    end
    for id, runs in pairs(self.copies) do
        if runs > 0 then copiesOut[tostring(id)] = runs end
    end
    return { owned = ownedOut, copies = copiesOut }
end

---@param data { owned: table<string, { runs: integer }>, copies: table<string, integer> }
function PlayerBlueprints:restore(data)
    self:reset()
    self.owned = {}
    for id, entry in pairs(data.owned) do
        local n = tonumber(id)
        if n then
            self.owned[math.floor(n)] = { runs = entry.runs }
        end
    end
    self.copies = {}
    for id, runs in pairs(data.copies) do
        local n = tonumber(id)
        if n then
            self.copies[math.floor(n)] = runs
        end
    end
end

return PlayerBlueprints
