local Factions = require("Modules.NPC.Factions")
local Reputation = require("Modules.NPC.Reputation")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Fittings = require("Shared.Registries.Fittings")
local Items = require("Shared.Registries.Items")
local FeedbackCue = require("Shared.Audio.FeedbackCue")

---@alias FactionRanksSave { merit: table<string, number>, awarded: table<string, integer> }

--- The player's rank with each realm and clan, and the faction gear it
--- earns (Config.game.factionGear).
---
--- Every realm and clan has a gear line of its own (Polity.line), four
--- fittings (res/data/modules.toml `line` and `rank`). Doing a faction's
--- contracts, or cashing bounty vouchers at its stations, earns merit with
--- it; merit reaches ranks 1 to 4. Each new rank's fitting is handed over
--- free at the faction's next dock, into the hangar there, and from then on
--- its docks sell that fitting to a player it is not hostile to.
---
--- Merit is kept per faction id, saved with the game: `reset` on a new game.
---@class (exact) FactionRanks
---@field merit table<string, number>
---@field awarded table<string, integer>
---@field listeners (fun(faction: string, rank: integer))[]
---@field lineOf fun(faction: string|nil): string|nil
---@field gearOf fun(line: string|nil): FittingDefinition[]
---@field gear fun(faction: string|nil): FittingDefinition[]
---@field rollDrop fun(faction: string|nil, toughness: number, rng: RNG): ItemStack|nil
---@field price fun(f: FittingDefinition): integer
local FactionRanks = {
    ---@type table<string, number> faction id -> merit
    merit = {},
    ---@type table<string, integer> faction id -> the highest rank whose fitting was handed over
    awarded = {},
    ---@type (fun(faction: string, rank: integer))[]
    listeners = {},
}

local function cfg() return Config.game.factionGear end

--- A new game.
function FactionRanks:reset()
    self.merit = {}
    self.awarded = {}
end

--- Called with (faction, rank) when the player reaches a new rank.
---@param fn fun(faction: string, rank: integer)
function FactionRanks:onRankUp(fn)
    table.insert(self.listeners, fn)
end

--- A faction's gear line, or nil (the guild, the player, the kinds' stand-ins).
---@param faction string|nil
---@return string|nil
function FactionRanks.lineOf(faction)
    local polity = Factions.polity(faction)
    return polity and polity.line or nil
end

--- A gear line's fittings, by rank.
---@param line string|nil
---@return FittingDefinition[]
function FactionRanks.gearOf(line)
    ---@type FittingDefinition[]
    local out = {}
    if not line then return out end
    for _, f in ipairs(Fittings:getAll()) do
        if f.line == line then out[#out + 1] = f end
    end
    table.sort(out, function(a, b) return (a.rank or 0) < (b.rank or 0) end)
    return out
end

--- A faction's gear line, by rank.
---@param faction string|nil
---@return FittingDefinition[]
function FactionRanks.gear(faction)
    return FactionRanks.gearOf(FactionRanks.lineOf(faction))
end

---@param faction string
---@return number
function FactionRanks:meritOf(faction)
    return self.merit[faction] or 0
end

--- The player's rank with a faction, 0 (none) to 4.
---@param faction string
---@return integer
function FactionRanks:rankOf(faction)
    local merit, rank = self:meritOf(faction), 0
    for i, need in ipairs(cfg().ranks) do
        if merit >= need then rank = i end
    end
    return rank
end

--- The merit the next rank takes, or nil at the top.
---@param faction string
---@return number|nil
function FactionRanks:nextAt(faction)
    return cfg().ranks[self:rankOf(faction) + 1]
end

--- The word for a rank with a faction ("Trusted", "Blooded"), or nil at 0.
---@param faction string
---@param rank integer|nil the player's rank if not given
---@return string|nil
function FactionRanks:title(faction, rank)
    rank = rank or self:rankOf(faction)
    local titles = cfg().titles[Factions.kind(faction)]
    return titles and titles[rank] or nil
end

--- Merit with a faction (only a realm or clan with a gear line keeps it).
--- Tells the listeners of each rank reached.
---@param faction string|nil
---@param amount number
function FactionRanks:addMerit(faction, amount)
    if not faction or amount <= 0 or not FactionRanks.lineOf(faction) then return end
    local before = self:rankOf(faction)
    self.merit[faction] = self:meritOf(faction) + amount
    local after = self:rankOf(faction)
    if after > before then
        FeedbackCue.emit("faction_rank_up")
    end
    for rank = before + 1, after do
        for _, fn in ipairs(self.listeners) do fn(faction, rank) end
    end
end

--- Merit for one of a faction's contracts done, by the contract's kind.
---@param faction string|nil
---@param kind string
function FactionRanks:contractDone(faction, kind)
    self:addMerit(faction, cfg().merit.contract[kind] or 0)
end

--- Merit for bounty vouchers cashed with a faction, by their tiers added up.
---@param faction string|nil
---@param tiers integer
function FactionRanks:bountiesCashed(faction, tiers)
    self:addMerit(faction, tiers * cfg().merit.bounty)
end

--- The fittings a faction owes the player: earned, not yet handed over.
---@param faction string
---@return FittingDefinition[]
function FactionRanks:owed(faction)
    ---@type FittingDefinition[]
    local out = {}
    local rank, given = self:rankOf(faction), self.awarded[faction] or 0
    for _, f in ipairs(FactionRanks.gear(faction)) do
        if f.rank and f.rank > given and f.rank <= rank then out[#out + 1] = f end
    end
    return out
end

--- Hand over what a faction owes, into a hangar at its dock. Stops at the
--- first one the hangar has no room for.
---@param faction string
---@param hangar StockComponent|nil
---@return FittingDefinition[] given
function FactionRanks:handOver(faction, hangar)
    ---@type FittingDefinition[]
    local given = {}
    if not hangar then return given end
    for _, f in ipairs(self:owed(faction)) do
        if hangar:add(f.itemId, 1) < 1 then break end
        self.awarded[faction] = f.rank
        given[#given + 1] = f
    end
    return given
end

--- What a faction's ship leaves of its gear line when the player shoots it
--- down (Config.game.factionGear.drops): nothing, or one fitting, the
--- tougher the ship the higher its rank.
---@param faction string|nil
---@param toughness number the ship's hull plus shields as spawned
---@param rng RNG
---@return ItemStack|nil
function FactionRanks.rollDrop(faction, toughness, rng)
    local gear = FactionRanks.gear(faction)
    if #gear == 0 then return nil end
    local d = cfg().drops
    local tier = d.tiers[#d.tiers]
    for _, t in ipairs(d.tiers) do
        if toughness < t.upTo then
            tier = t
            break
        end
    end
    if rng:getUniform() >= tier.chance then return nil end
    local rank = tier.rank
    if rank > 1 and rng:getUniform() >= d.topShare then rank = rank - 1 end
    for _, f in ipairs(gear) do
        local id = f.itemId
        if f.rank == rank and id then
            ---@type ItemStack
            local stack = { id = id, units = 1 }
            return stack
        end
    end
    return nil
end

--- What a faction's docks ask for one of its fittings.
---@param f FittingDefinition
---@return integer
function FactionRanks.price(f)
    local def = Items:getDefinition(f.itemId)
    local base = def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
    return math.max(1, math.floor(base * cfg().priceFactor + 0.5))
end

--- Whether the player may buy a fitting from a faction, and why not.
---@param faction string
---@param f FittingDefinition
---@return boolean, string|nil reason
function FactionRanks:canBuy(faction, f)
    if f.line == nil or f.line ~= FactionRanks.lineOf(faction) then return false, "not theirs to sell" end
    if self:rankOf(faction) < (f.rank or 1) then
        return false, string.format("needs rank %d (%s)", f.rank or 1, self:title(faction, f.rank or 1) or "")
    end
    if Reputation:isHostile(faction) then return false, "they are hostile to you" end
    return true
end

--- Buy one of a faction's fittings, into a hangar at its dock.
---@param faction string
---@param f FittingDefinition
---@param hangar StockComponent|nil
---@return boolean, string|nil reason
function FactionRanks:buy(faction, f, hangar)
    local ok, why = self:canBuy(faction, f)
    if not ok then return false, why end
    if not hangar then return false, "no storage here" end
    local price = FactionRanks.price(f)
    if not PlayerWallet:has(price) then return false, "not enough credits" end
    if hangar:add(f.itemId, 1) < 1 then return false, "no room in storage" end
    PlayerWallet:remove(price, "Faction gear")
    return true
end

---@return FactionRanksSave
function FactionRanks:snapshot()
    ---@type table<string, number>
    local merit = {}
    ---@type table<string, integer>
    local awarded = {}
    for k, v in pairs(self.merit) do merit[k] = v end
    for k, v in pairs(self.awarded) do awarded[k] = v end
    return { merit = merit, awarded = awarded }
end

---@param state FactionRanksSave
function FactionRanks:restore(state)
    self:reset()
    for k, v in pairs(state.merit) do self.merit[k] = v end
    for k, v in pairs(state.awarded) do self.awarded[k] = v end
end

return FactionRanks
