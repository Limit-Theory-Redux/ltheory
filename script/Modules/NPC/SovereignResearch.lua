local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local Items = require("Shared.Registries.Items")
local FactionRanks = require("Modules.NPC.FactionRanks")

--- The player's own faction's gear line ("sovereign", res/data/modules.toml)
--- and the research hub that unlocks it (Config.game.sovereignGear).
---
--- Once the faction is founded, one of the player's stations (an outpost,
--- or a den held) can be made its research hub, paid for in credits and in
--- materials from that station's storage. At the hub each rank of the line
--- is researched in turn: credits and materials up front, a number of
--- systems held, then some minutes of game time. A finished rank puts its
--- fitting into the hub's storage, and from then on the hub builds more
--- of it for credits. Only one research runs at a time; moving the hub
--- costs a new hub's price and keeps what is researched.
---@class SovereignResearch
local SovereignResearch = {
    ---@type string|nil the hub station's key
    hubKey = nil,
    ---@type string|nil its name, for the screens
    hubLabel = nil,
    --- the highest rank researched (0 to 4)
    rank = 0,
    ---@type { rank: integer, left: number }|nil the research running: seconds left
    active = nil,
    ---@type integer[] ranks finished whose fitting the hub had no room for yet
    owed = {},
    --- seconds before the next try to hand over what is owed
    retry = 0,
}

SovereignResearch.LINE = "sovereign"

---@class SovereignCost
---@field credits number
---@field items { [1]: string, [2]: integer }[] item names and units, from the hub's storage

---@class SovereignRank: SovereignCost
---@field rank integer
---@field minutes number
---@field systems integer the systems the faction must hold

local function cfg() return Config.game.sovereignGear end

--- A new game.
function SovereignResearch:reset()
    self.hubKey, self.hubLabel = nil, nil
    self.rank = 0
    self.active = nil
    self.owed = {}
end

--- The line's fittings, by rank.
---@return FittingDefinition[]
function SovereignResearch.gear()
    return FactionRanks.gearOf(SovereignResearch.LINE)
end

--- A rank's fitting.
---@param rank integer
---@return FittingDefinition|nil
function SovereignResearch.gearAt(rank)
    for _, f in ipairs(SovereignResearch.gear()) do
        if f.rank == rank then return f end
    end
    return nil
end

--- Whether a dock is one of the player's own stations: an outpost, or a
--- den held.
---@param dock StationDock|nil
---@return boolean
function SovereignResearch.isOwnStation(dock)
    if not dock or not dock.key then return false end
    return PlayerStations.isOwnedKey(dock.key) or require("Modules.NPC.PirateLord").seized[dock.key] ~= nil
end

--- Whether a dock is the hub.
---@param dock StationDock|nil
---@return boolean
function SovereignResearch:isHub(dock)
    return dock ~= nil and self.hubKey ~= nil and dock.key == self.hubKey
end

--- What is missing of a cost from a station's storage and the wallet:
--- nil when it is all there, else a line saying what is short.
---@param cost SovereignCost
---@param hangar StockComponent|nil
---@return string|nil
function SovereignResearch.shortOf(cost, hangar)
    if not PlayerWallet:has(cost.credits) then return "not enough credits" end
    if not hangar then return "no storage here" end
    for _, entry in ipairs(cost.items) do
        local def = Items:getByName(entry[1])
        local have = def and hangar:count(def.id) or 0
        if have < entry[2] then
            return string.format("%d more %s in storage here", entry[2] - have, entry[1])
        end
    end
    return nil
end

--- Take a cost: the credits from the wallet, the materials from storage.
---@param cost SovereignCost
---@param hangar StockComponent
---@param reason string the wallet's ledger line
---@return boolean
local function pay(cost, hangar, reason)
    if SovereignResearch.shortOf(cost, hangar) then return false end
    if not PlayerWallet:remove(cost.credits, reason) then return false end
    for _, entry in ipairs(cost.items) do
        local def = Items:getByName(entry[1])
        if def then hangar:remove(def.id, entry[2]) end
    end
    return true
end

--- What making a station the hub costs.
---@return SovereignCost
function SovereignResearch.hubCost()
    return cfg().hub
end

--- Whether a station may be made the hub, and why not.
---@param dock StationDock|nil
---@param hangar StockComponent|nil its storage
---@return boolean, string|nil
function SovereignResearch:canDesignate(dock, hangar)
    if not require("Modules.NPC.PlayerFaction").founded then return false, "found your faction first" end
    if not self.isOwnStation(dock) then return false, "only one of your own stations can be the hub" end
    if self:isHub(dock) then return false, "this is the hub" end
    if self.active then return false, "research is running at the hub" end
    local short = self.shortOf(cfg().hub, hangar)
    if short then return false, short end
    return true, nil
end

--- Make a station the hub, paying for it.
---@param dock StationDock|nil
---@param hangar StockComponent|nil
---@return boolean, string|nil
function SovereignResearch:designate(dock, hangar)
    local ok, why = self:canDesignate(dock, hangar)
    if not ok then return false, why end
    if not (dock and hangar) then return false, "no storage here" end
    if not pay(cfg().hub, hangar, "Research hub") then return false, "could not pay" end
    self.hubKey, self.hubLabel = dock.key, dock.label
    return true, nil
end

--- The next rank's research: its cost and needs, or nil at the top.
---@return SovereignRank|nil
function SovereignResearch:nextRank()
    local r = cfg().ranks[self.rank + 1]
    if not r then return nil end
    ---@type SovereignRank
    local out = { rank = self.rank + 1, credits = r.credits, items = r.items, minutes = r.minutes, systems = r.systems }
    return out
end

--- How many systems the player's faction holds.
---@return integer
local function systemsHeld()
    return #require("Modules.NPC.PlayerFaction"):ownedSystems()
end

--- Whether the next rank may be researched now, at this dock, and why not.
---@param dock StationDock|nil
---@param hangar StockComponent|nil
---@return boolean, string|nil
function SovereignResearch:canResearch(dock, hangar)
    if not self:isHub(dock) then return false, "research is done at the hub" end
    if self.active then return false, "a research is already running" end
    local nextRank = self:nextRank()
    if not nextRank then return false, "every rank is researched" end
    if systemsHeld() < nextRank.systems then
        return false, string.format("hold %d system%s (you hold %d)", nextRank.systems,
            nextRank.systems == 1 and "" or "s", systemsHeld())
    end
    local short = self.shortOf(nextRank, hangar)
    if short then return false, short end
    return true, nil
end

--- Start the next rank's research.
---@param dock StationDock|nil
---@param hangar StockComponent|nil
---@return boolean, string|nil
function SovereignResearch:startResearch(dock, hangar)
    local ok, why = self:canResearch(dock, hangar)
    if not ok then return false, why end
    if not hangar then return false, "no storage here" end
    local nextRank = self:nextRank()
    if not nextRank or not pay(nextRank, hangar, "Sovereign research") then return false, "could not pay" end
    self.active = { rank = nextRank.rank, left = nextRank.minutes * 60 }
    return true, nil
end

--- Put what is owed into the hub's storage, as far as it has room.
---@param hangar StockComponent|nil
---@return FittingDefinition[] given
function SovereignResearch:handOver(hangar)
    local given = {}
    if not hangar then return given end
    local still = {}
    for _, rank in ipairs(self.owed) do
        local f = self.gearAt(rank)
        if f and hangar:add(f.itemId, 1) >= 1 then
            given[#given + 1] = f
        elseif f then
            still[#still + 1] = rank
        end
    end
    self.owed = still
    return given
end

--- Each frame: the research runs on (docked, in flight, anywhere).
---@param game Meridian
---@param dt number
function SovereignResearch:update(game, dt)
    -- Like any industry job: a finished fitting waits for room in the
    -- hub's storage, and comes in once there is some
    if #self.owed > 0 and self.hubKey then
        self.retry = self.retry - dt
        if self.retry <= 0 then
            self.retry = 2
            local hangar = require("Modules.Economy.Managers.PlayerFactories"):hangar(self.hubKey)
            for _, f in ipairs(self:handOver(hangar)) do
                game:alert("RESEARCH", string.format("%s: in storage at %s.", f.displayName,
                    self.hubLabel or "the hub"), require("Modules.NPC.PlayerFaction"):color())
            end
        end
    end
    local a = self.active
    if not a then return end
    a.left = a.left - dt
    if a.left > 0 then return end
    self.active = nil
    self.rank = math.max(self.rank, a.rank)
    self.owed[#self.owed + 1] = a.rank
    local f = self.gearAt(a.rank)
    local hangar = self.hubKey and require("Modules.Economy.Managers.PlayerFactories"):hangar(self.hubKey) or nil
    self:handOver(hangar)
    game:alert("RESEARCH", string.format("%s: %s researched. %s at %s; the hub builds more of it.",
        require("Modules.NPC.PlayerFaction").name, f and f.displayName or ("rank " .. a.rank),
        #self.owed == 0 and "One is in storage" or "One waits for room in storage", self.hubLabel or "the hub"),
        require("Modules.NPC.PlayerFaction"):color())
end

--- What the hub asks to build one researched fitting.
---@param f FittingDefinition
---@return integer
function SovereignResearch.buildPrice(f)
    return math.max(1, math.floor(FactionRanks.price(f) * cfg().buildFactor + 0.5))
end

--- Build one researched fitting at the hub, into its storage.
---@param dock StationDock|nil
---@param f FittingDefinition
---@param hangar StockComponent|nil
---@return boolean, string|nil
function SovereignResearch:build(dock, f, hangar)
    if not self:isHub(dock) then return false, "built at the hub" end
    if (f.rank or 1) > self.rank then return false, "not researched yet" end
    if not hangar then return false, "no storage here" end
    local price = self.buildPrice(f)
    if not PlayerWallet:has(price) then return false, "not enough credits" end
    if hangar:add(f.itemId, 1) < 1 then return false, "no room in storage" end
    PlayerWallet:remove(price, "Sovereign gear")
    return true, nil
end

---@return table
function SovereignResearch:snapshot()
    local owed = {}
    for i, r in ipairs(self.owed) do owed[i] = r end
    return {
        hubKey = self.hubKey, hubLabel = self.hubLabel, rank = self.rank,
        active = self.active and { rank = self.active.rank, left = self.active.left } or nil,
        owed = owed,
    }
end

---@param state table|nil
function SovereignResearch:restore(state)
    self:reset()
    if type(state) ~= "table" then return end
    self.hubKey, self.hubLabel = state.hubKey, state.hubLabel
    self.rank = state.rank or 0
    if state.active then self.active = { rank = state.active.rank, left = state.active.left } end
    for i, r in ipairs(state.owed or {}) do self.owed[i] = r end
end

return SovereignResearch
