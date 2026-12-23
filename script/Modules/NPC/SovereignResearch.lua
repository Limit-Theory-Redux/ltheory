local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local Items = require("Shared.Registries.Items")
local FactionRanks = require("Modules.NPC.FactionRanks")
local Fittings = require("Shared.Registries.Fittings")

---@alias SovereignResearchSave { hubKey: string|nil, hubLabel: string|nil, rank: integer, active: SovereignActive|nil, owed: integer[], done: table<string, boolean>, patterns: integer[], arrays: integer[] }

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
---@class (exact) SovereignResearch
---@field hubKey string|nil
---@field hubLabel string|nil
---@field rank integer
---@field active SovereignActive|nil
---@field owed integer[]
---@field done table<string, boolean>
---@field patterns table<integer, boolean>
---@field arrays table<integer, boolean>
---@field retry number
---@field LINE string
---@field gear fun(): FittingDefinition[]
---@field gearAt fun(rank: integer): FittingDefinition|nil
---@field isOwnStation fun(dock: StationDock|nil): boolean
---@field isOwnKey fun(key: string|nil): boolean
---@field ownStationCount fun(): integer
---@field shortOf fun(cost: SovereignCost, hangar: StockComponent|nil): string|nil
---@field pay fun(cost: SovereignCost, hangar: StockComponent, reason: string): boolean
---@field hubCost fun(): SovereignCost
---@field projects fun(): SovereignProject[]
---@field project fun(id: string): SovereignProject|nil
---@field patternOf fun(f: FittingDefinition|nil): FittingDefinition|nil
---@field allPatterns fun(): { pattern: FittingDefinition, from: FittingDefinition }[]
---@field patternCost fun(from: FittingDefinition): SovereignCost, number
---@field arrayCost fun(): SovereignCost
---@field activeName fun(a: SovereignActive): string
---@field buildPrice fun(f: FittingDefinition): integer
local SovereignResearch = {
    ---@type string|nil the hub station's key
    hubKey = nil,
    ---@type string|nil its name, for the screens
    hubLabel = nil,
    --- the highest rank researched (0 to 4)
    rank = 0,
    ---@type SovereignActive|nil the research running
    active = nil,
    ---@type integer[] item ids finished whose fitting the hub had no room for yet
    owed = {},
    ---@type table<string, boolean> projects researched, by id
    done = {},
    ---@type table<integer, boolean> Mk II patterns researched, by the pattern's item id
    patterns = {},
    ---@type table<integer, boolean> systems with a scanner array posted
    arrays = {},
    --- seconds before the next try to hand over what is owed
    retry = 0,
}

SovereignResearch.LINE = "sovereign"

---@class (exact) SovereignCost
---@field credits number
---@field items { [1]: string, [2]: integer }[] item names and units, from the hub's storage

---@class (exact) SovereignRank: SovereignCost
---@field rank? integer
---@field minutes number
---@field systems integer the systems the faction must hold

--- A project (Config.game.sovereignGear.projects).
---@class (exact) SovereignProject: SovereignCost
---@field id string
---@field category string
---@field group string|nil one of three to specialise in
---@field path string|nil "lawful" or "pirate" only
---@field requires string|nil a project done first
---@field name string
---@field text string
---@field minutes number
---@field systems integer
---@field scale table<string, number>|nil
---@field add table<string, number>|nil
---@field ship { scale: table<string, number>|nil, add: table<string, number>|nil }|nil

--- What is being researched: a rank of the line, a project, or a Mk II
--- pattern (its item id).
---@class (exact) SovereignActive
---@field rank integer|nil
---@field project string|nil
---@field pattern integer|nil
---@field left number seconds left

---@class (exact) SovereignArrayCost: SovereignCost
---@field borderLoss number

---@class (exact) SovereignGearConfig
---@field hub SovereignCost
---@field ranks SovereignRank[]
---@field projects SovereignProject[]
---@field patterns { creditsPerRank: number, minutesPerRank: number }
---@field arrays SovereignArrayCost
---@field buildFactor number
---@field poolFactor number

---@return SovereignGearConfig
local function cfg() return Config.game.sovereignGear end

--- A new game.
function SovereignResearch:reset()
    self.hubKey, self.hubLabel = nil, nil
    self.rank = 0
    self.active = nil
    self.owed = {}
    self.done = {}
    self.patterns = {}
    self.arrays = {}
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
    return SovereignResearch.isOwnKey(dock.key)
end

--- Whether a station key is one of the player's own stations.
---@param key string|nil
---@return boolean
function SovereignResearch.isOwnKey(key)
    if not key then return false end
    return PlayerStations.isOwnedKey(key) or require("Modules.NPC.PirateLord").seized[key] ~= nil
end

--- How many stations the player has: outposts and dens held.
---@return integer
function SovereignResearch.ownStationCount()
    local n = #PlayerStations:all()
    for _ in pairs(require("Modules.NPC.PirateLord").seized) do n = n + 1 end
    return n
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
function SovereignResearch.pay(cost, hangar, reason)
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
    if not SovereignResearch.pay(cfg().hub, hangar, "Research hub") then return false, "could not pay" end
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
    if self.active then return false, "research is already running" end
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
    if not nextRank or not SovereignResearch.pay(nextRank, hangar, "Sovereign research") then return false, "could not pay" end
    self.active = { rank = nextRank.rank, left = nextRank.minutes * 60 }
    return true, nil
end

--- Put what is owed into the hub's storage, as far as it has room.
---@param hangar StockComponent|nil
---@return FittingDefinition[] given
function SovereignResearch:handOver(hangar)
    ---@type FittingDefinition[]
    local given = {}
    if not hangar then return given end
    ---@type integer[]
    local still = {}
    for _, itemId in ipairs(self.owed) do
        local f = Fittings:forItem(itemId)
        if f and hangar:add(itemId, 1) >= 1 then
            given[#given + 1] = f
        elseif f then
            still[#still + 1] = itemId
        end
    end
    self.owed = still
    return given
end

------------------------------------------------------------------------------
-- Projects

--- Every project, as configured.
---@return SovereignProject[]
function SovereignResearch.projects()
    return cfg().projects
end

---@param id string
---@return SovereignProject|nil
function SovereignResearch.project(id)
    for _, p in ipairs(cfg().projects) do
        if p.id == id then return p end
    end
    return nil
end

--- Whether a project is researched.
---@param id string
---@return boolean
function SovereignResearch:has(id)
    return self.done[id] == true
end

--- The project researched in a group of three, if any.
---@param group string
---@return SovereignProject|nil
function SovereignResearch:chosen(group)
    for _, p in ipairs(cfg().projects) do
        if p.group == group and self.done[p.id] then return p end
    end
    return nil
end

--- Whether a project's effects hold now (researched, and on the path it
--- is for).
---@param p SovereignProject
---@return boolean
local function inForce(p)
    if not SovereignResearch.done[p.id] then return false end
    if p.path == "pirate" then return require("Modules.NPC.PlayerFaction"):isPirate() end
    return true
end

--- Every researched project's `scale` of a key, multiplied (1 with none).
--- Keys: fortifyCost, fortifyGain, garrison, borderLoss (PlayerFaction,
--- Polities), tariff, claimCost, fleetPower, fleetUpkeep, siegeDefenders
--- (PlayerArmy, PlayerFaction), industrySpeed, storage (PlayerFactories),
--- holdCapacity (the ship's hold), reparations, drift, calm (Reputation),
--- plunder (PirateLord).
---@param key string
---@return number
function SovereignResearch:scale(key)
    local v = 1
    for _, p in ipairs(cfg().projects) do
        if p.scale and p.scale[key] and inForce(p) then v = v * p.scale[key] end
    end
    return v
end

--- Every researched project's `add` of a key, summed (0 with none). Keys:
--- reprocessYield (PlayerFactories), fenceRate, contrabandSell (PirateLord).
---@param key string
---@return number
function SovereignResearch:bonus(key)
    local v = 0
    for _, p in ipairs(cfg().projects) do
        if p.add and p.add[key] and inForce(p) then v = v + p.add[key] end
    end
    return v
end

--- What the hull refits do to the player's ship's fit: stat scales and adds.
---@return table<string, number> scale, table<string, number> add
function SovereignResearch:shipEffects()
    ---@type table<string, number>
    local scale = {}
    ---@type table<string, number>
    local add = {}
    for _, p in ipairs(cfg().projects) do
        if p.ship and inForce(p) then
            for k, v in pairs(p.ship.scale or {}) do scale[k] = (scale[k] or 1) * v end
            for k, v in pairs(p.ship.add or {}) do add[k] = (add[k] or 0) + v end
        end
    end
    return scale, add
end

--- Whether a project may be researched at all now (not counting its cost),
--- and why not.
---@param p SovereignProject
---@return boolean, string|nil
function SovereignResearch:projectOpen(p)
    if self.done[p.id] then return false, "researched" end
    if p.group then
        local taken = self:chosen(p.group)
        if taken then return false, "you specialized in " .. taken.name end
    end
    if p.path == "pirate" and not require("Modules.NPC.PlayerFaction"):isPirate() then
        return false, "for the Black Flag"
    end
    if p.path == "lawful" and require("Modules.NPC.PlayerFaction"):isPirate() then
        return false, "not for the Black Flag"
    end
    if p.requires and not self.done[p.requires] then
        local need = SovereignResearch.project(p.requires)
        return false, "research " .. (need and need.name or p.requires) .. " first"
    end
    return true, nil
end

--- Whether a project may be started at this dock now, and why not.
---@param dock StationDock|nil
---@param hangar StockComponent|nil
---@param p SovereignProject
---@return boolean, string|nil
function SovereignResearch:canProject(dock, hangar, p)
    if not self:isHub(dock) then return false, "research is done at the hub" end
    if self.active then return false, "research is already running" end
    local open, why = self:projectOpen(p)
    if not open then return false, why end
    if systemsHeld() < p.systems then
        return false, string.format("hold %d system%s (you hold %d)", p.systems, p.systems == 1 and "" or "s",
            systemsHeld())
    end
    local short = self.shortOf(p, hangar)
    if short then return false, short end
    return true, nil
end

--- Start a project's research.
---@param dock StationDock|nil
---@param hangar StockComponent|nil
---@param p SovereignProject
---@return boolean, string|nil
function SovereignResearch:startProject(dock, hangar, p)
    local ok, why = self:canProject(dock, hangar, p)
    if not ok then return false, why end
    if not hangar then return false, "no storage here" end
    if not self.pay(p, hangar, "Research: " .. p.name) then return false, "could not pay" end
    self.active = { project = p.id, left = p.minutes * 60 }
    return true, nil
end

------------------------------------------------------------------------------
-- Mk II patterns: reverse-engineering captured realm and clan gear

--- The Mk II pattern made from a fitting, if there is one.
---@param f FittingDefinition|nil
---@return FittingDefinition|nil
function SovereignResearch.patternOf(f)
    if not f or not f.line then return nil end
    for _, p in ipairs(Fittings:getAll()) do
        if p.pattern == f.displayName then return p end
    end
    return nil
end

--- Every Mk II pattern, with the fitting each is made from, by line and rank.
---@return { pattern: FittingDefinition, from: FittingDefinition }[]
function SovereignResearch.allPatterns()
    ---@type { pattern: FittingDefinition, from: FittingDefinition }[]
    local out = {}
    for _, p in ipairs(Fittings:getAll()) do
        local from = p.pattern and Fittings:getByName(p.pattern)
        if from then out[#out + 1] = { pattern = p, from = from } end
    end
    table.sort(out, function(a, b)
        if a.from.line ~= b.from.line then return (a.from.line or "") < (b.from.line or "") end
        return (a.from.rank or 0) < (b.from.rank or 0)
    end)
    return out
end

--- What reverse-engineering a fitting costs (besides the fitting itself).
---@param from FittingDefinition
---@return SovereignCost cost, number minutes
function SovereignResearch.patternCost(from)
    local c = cfg().patterns
    local rank = from.rank or 1
    ---@type SovereignCost
    local cost = { credits = c.creditsPerRank * rank, items = {} }
    return cost, c.minutesPerRank * rank
end

--- Whether a fitting may be reverse-engineered here now, and why not.
---@param dock StationDock|nil
---@param hangar StockComponent|nil
---@param from FittingDefinition
---@return boolean, string|nil
function SovereignResearch:canPattern(dock, hangar, from)
    if not self:isHub(dock) then return false, "research is done at the hub" end
    if self.active then return false, "research is already running" end
    local pattern = self.patternOf(from)
    if not pattern or not pattern.itemId then return false, "no pattern to take from it" end
    if self.patterns[pattern.itemId] then return false, "researched" end
    if not hangar or hangar:count(from.itemId) < 1 then
        return false, "a captured " .. from.displayName .. " in storage here"
    end
    local cost = self.patternCost(from)
    local short = self.shortOf(cost, hangar)
    if short then return false, short end
    return true, nil
end

--- Take a captured fitting apart to learn its Mk II.
---@param dock StationDock|nil
---@param hangar StockComponent|nil
---@param from FittingDefinition
---@return boolean, string|nil
function SovereignResearch:startPattern(dock, hangar, from)
    local ok, why = self:canPattern(dock, hangar, from)
    if not ok then return false, why end
    local pattern = self.patternOf(from)
    if not hangar or not pattern or not pattern.itemId then return false, "no pattern to take from it" end
    local cost, minutes = self.patternCost(from)
    if not self.pay(cost, hangar, "Reverse-engineering: " .. from.displayName) then return false, "could not pay" end
    hangar:remove(from.itemId, 1)
    self.active = { pattern = pattern.itemId, left = minutes * 60 }
    return true, nil
end

------------------------------------------------------------------------------
-- Scanner arrays

--- Whether a scanner array is posted in a system.
---@param systemId integer
---@return boolean
function SovereignResearch:hasArray(systemId)
    return self.arrays[systemId] == true and require("Modules.NPC.PlayerFaction"):ownsSystem(systemId)
end

--- What posting an array costs (credits, and materials from the hold or
--- the storage where the player is docked).
---@return SovereignCost
function SovereignResearch.arrayCost()
    return cfg().arrays
end

--- Whether an array may be posted in a system now, and why not.
---@param systemId integer
---@param hangar StockComponent|nil where the materials come from
---@return boolean, string|nil
function SovereignResearch:canPostArray(systemId, hangar)
    if not self.done.scanner_arrays then return false, "research Scanner Arrays first" end
    if not require("Modules.NPC.PlayerFaction"):ownsSystem(systemId) then return false, "only in a system you hold" end
    if self.arrays[systemId] then return false, "an array is posted here" end
    local short = self.shortOf(cfg().arrays, hangar)
    if short then return false, short end
    return true, nil
end

--- Post a scanner array in a system.
---@param systemId integer
---@param hangar StockComponent|nil
---@return boolean, string|nil
function SovereignResearch:postArray(systemId, hangar)
    local ok, why = self:canPostArray(systemId, hangar)
    if not ok then return false, why end
    if not hangar or not self.pay(cfg().arrays, hangar, "Scanner array") then return false, "could not pay" end
    self.arrays[systemId] = true
    return true, nil
end

--- How much of a raid gets through in a system: the doctrine's and the
--- array's (1: all of it).
---@param systemId integer
---@return number
function SovereignResearch:borderLoss(systemId)
    local v = self:scale("borderLoss")
    if self:hasArray(systemId) then v = v * cfg().arrays.borderLoss end
    return v
end

------------------------------------------------------------------------------
-- Research running

--- The name of what is being researched.
---@param a SovereignActive
---@return string
function SovereignResearch.activeName(a)
    if a.rank then
        local f = SovereignResearch.gearAt(a.rank)
        return f and f.displayName or ("Rank " .. a.rank)
    end
    local id = a.project
    if id then
        local p = SovereignResearch.project(id)
        return p and p.name or id
    end
    local f = a.pattern and Fittings:forItem(a.pattern)
    return f and f.displayName or "a pattern"
end

--- A project finished: what it changes at once.
---@param game Meridian
---@param p SovereignProject
local function projectDone(game, p)
    if p.id == "pooled_storage" then
        require("Modules.Economy.Managers.PlayerFactories"):poolStorage()
    end
    if p.ship or (p.scale and p.scale.holdCapacity) then
        -- The ship flying now takes the refit at once
        local ship = game.playerShip
        if ship and ship:isValid() then
            require("Modules.Constructs.Systems.ShipFittingSystem"):apply(ship)
            game:applyFitToShip()
        end
    end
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
    local PlayerFaction = require("Modules.NPC.PlayerFaction")
    local name = self.activeName(a)
    local proj = a.project
    if proj then
        self.done[proj] = true
        local p = SovereignResearch.project(proj)
        if p then projectDone(game, p) end
        game:alert("RESEARCH", string.format("%s: %s researched.%s", PlayerFaction.name, name,
            p and (" " .. p.text) or ""), PlayerFaction:color())
        return
    end
    ---@type integer|nil
    local itemId
    if a.rank then
        self.rank = math.max(self.rank, a.rank)
        local f = self.gearAt(a.rank)
        itemId = f and f.itemId
    else
        local pat = a.pattern
        if pat then
            self.patterns[pat] = true
            itemId = pat
        end
    end
    if itemId then self.owed[#self.owed + 1] = itemId end
    local hangar = self.hubKey and require("Modules.Economy.Managers.PlayerFactories"):hangar(self.hubKey) or nil
    self:handOver(hangar)
    game:alert("RESEARCH", string.format("%s: %s researched. %s at %s; the hub builds more of it.",
        PlayerFaction.name, name,
        #self.owed == 0 and "One is in storage" or "One waits for room in storage", self.hubLabel or "the hub"),
        PlayerFaction:color())
end

--- What the hub asks to build one researched fitting.
---@param f FittingDefinition
---@return integer
function SovereignResearch.buildPrice(f)
    return math.max(1, math.floor(FactionRanks.price(f) * cfg().buildFactor + 0.5))
end

--- Whether the hub can build a fitting: a rank of the line researched, or
--- a Mk II pattern.
---@param f FittingDefinition
---@return boolean
function SovereignResearch:knows(f)
    if f.pattern then return f.itemId ~= nil and self.patterns[f.itemId] == true end
    return f.line == SovereignResearch.LINE and (f.rank or 1) <= self.rank
end

--- Build one researched fitting at the hub, into its storage.
---@param dock StationDock|nil
---@param f FittingDefinition
---@param hangar StockComponent|nil
---@return boolean, string|nil
function SovereignResearch:build(dock, f, hangar)
    if not self:isHub(dock) then return false, "built at the hub" end
    if not self:knows(f) then return false, "not researched yet" end
    if not hangar then return false, "no storage here" end
    local price = self.buildPrice(f)
    if not PlayerWallet:has(price) then return false, "not enough credits" end
    if hangar:add(f.itemId, 1) < 1 then return false, "no room in storage" end
    PlayerWallet:remove(price, "Hub build: " .. f.displayName)
    return true, nil
end

---@param t table<string, boolean>
---@return table<string, boolean>
local function copySet(t)
    ---@type table<string, boolean>
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

---@return SovereignResearchSave
function SovereignResearch:snapshot()
    ---@type integer[]
    local owed = {}
    for i, r in ipairs(self.owed) do owed[i] = r end
    local a = self.active
    ---@type integer[]
    local patterns = {}
    ---@type integer[]
    local arrays = {}
    for id in pairs(self.patterns) do patterns[#patterns + 1] = id end
    for id in pairs(self.arrays) do arrays[#arrays + 1] = id end
    return {
        hubKey = self.hubKey, hubLabel = self.hubLabel, rank = self.rank,
        active = a and { rank = a.rank, project = a.project, pattern = a.pattern, left = a.left } or nil,
        owed = owed,
        done = copySet(self.done),
        patterns = patterns,
        arrays = arrays,
    }
end

---@param state SovereignResearchSave|nil
function SovereignResearch:restore(state)
    self:reset()
    if not state then return end
    self.hubKey, self.hubLabel = state.hubKey, state.hubLabel
    self.rank = state.rank or 0
    local a = state.active
    if a then self.active = { rank = a.rank, project = a.project, pattern = a.pattern, left = a.left } end
    for i, r in ipairs(state.owed or {}) do self.owed[i] = r end
    self.done = copySet(state.done or {})
    for _, id in ipairs(state.patterns or {}) do self.patterns[id] = true end
    for _, id in ipairs(state.arrays or {}) do self.arrays[id] = true end
end

return SovereignResearch
