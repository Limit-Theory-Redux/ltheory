local Factions = require("Modules.NPC.Factions")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local Reputation = require("Modules.NPC.Reputation")
local Items = require("Shared.Registries.Items")
local ShipVoice = require("Shared.Audio.ShipVoice")
local Comms = require("Modules.NPC.Comms")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local Copy = require("Shared.Copy")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")

--- Station contracts: what a station asks of the player (Config.game.contracts).
---
---   courier   sealed cargo to a station up to `range` jumps away; a deposit
---             held until delivered, lost with the cargo or the deadline
---   procure   N of a good this station's lines use, brought here
---   mining    N of an ore brought here (one this system lacks pays a rare
---             premium)
---   escort    a named trader seen safely to another station or out through
---             a gate, pirates ambushing it on the way
---             (Meridian:updateEscorts flies it)
---
--- A contract is a record (where, what, until when), saved with the game;
--- an escort's ship lives only in its system, and the contract ends with it.
--- Every station keeps its own board, drawn afresh every `refresh` seconds.
---@alias ContractKind "courier"|"procure"|"mining"|"escort"|"suppress"|"raid"|"hit"|"smuggle"|"salvage"|"survey"

--- Target system entry for a multi-system survey expedition contract.
---@class (exact) ContractSurveyTarget
---@field id integer
---@field name string
---@field visited boolean
---@field required integer|nil required active discoveries for this target system
---@field discoveries integer|nil active discoveries logged for this target system
---@field baseline integer|nil discoveries already logged in SystemSurveyLog before acceptance

--- Where an escort goes: a station here, or out through a gate.
---@class (exact) ContractEscortTarget
---@field kind "station"|"gate"
---@field key string|nil the station's key
---@field label string
---@field gateTo integer|nil the system through the gate
---@field position Position|nil

--- An offer on a station's board, and the same record once taken (a
--- contract): which fields it has depends on its kind.
---@class (exact) Contract
---@field kind ContractKind
---@field title string
---@field reward number
---@field tier integer|nil 1..5 contract tier index
---@field tierName string|nil display label for the tier
---@field standing number|nil standing reward on completion
---@field meritBonus integer|nil extra faction merit on completion
---@field briefing string|nil narrative briefing from comms.toml
---@field duration number|nil seconds to do it in, from accepting
---@field postedAt number|nil sim time it went on the board
---@field gateTo integer|nil a fuel contract: the gate it is for, by the system beyond
---@field issuerKey string
---@field issuerLabel string
---@field issuerSystem integer
---@field issuerFaction string|nil
---@field itemId integer|nil the goods (courier, procure, mining, smuggle)
---@field units integer|nil
---@field rare boolean|nil mining: an ore not mined in the issuer's system
---@field shortage boolean|nil drawn from what the station is short of
---@field rebuild boolean|nil procure: for a lost ship the station rebuilds
---@field destKey string|nil courier, smuggle: where it goes
---@field destLabel string|nil
---@field destSystem integer|nil
---@field destMissing boolean|nil the destination turned out not to exist; any station of its system takes it
---@field jumps integer|nil
---@field collateral number|nil the deposit
---@field escortTo ContractEscortTarget|nil
---@field ambushes integer|nil
---@field waveRoles string[]|nil suppress: target pirate ship classes for wave-class payout scaling
---@field convoy string|nil the escorted trader's name
---@field escorts integer|nil raid, hit: the mark's escorts
---@field markName string|nil
---@field record NpcRecord|nil the escorted trader or the mark, while it flies
---@field siteId integer|nil salvage
---@field siteSystem integer|nil
---@field siteName string|nil
---@field siteArchetype string|nil
---@field siteTier integer|nil salvage site tier
---@field defenders integer|nil salvage site defenders for Tier 3+
---@field defenderRoles string[]|nil salvage site defender roles
---@field goal integer|nil salvage cycles to strip or systems to survey
---@field progress integer|nil
---@field surveySystems ContractSurveyTarget[]|nil survey expedition target systems
---@field minScans integer|nil survey: minimum resource/anomaly scans per target system
---@field scanCadenceMult number|nil smuggle: customs scan cadence multiplier
---@field scanRangeMult number|nil smuggle: customs scan range multiplier
---@field interceptorChance number|nil courier: pirate interceptor chance on jump-in
---@field interceptorRoles string[]|nil courier: pirate interceptor roles
---@field interceptorSpawned boolean|nil courier: whether jump-in interceptors already spawned
---@field xpTrack string|nil ProfessionTracks track ID awarded on completion
---@field xpReward integer|nil ProfessionTracks XP awarded on completion
---@field warState string|nil active border-war tag when drawn ("raided"|"captured"|"contested"|"atWar")
---@field id integer|nil once taken
---@field expiresAt number|nil once taken; nil when done
---@field ready boolean|nil the work is done, to hand in
---@field over boolean|nil
---@field warned boolean|nil

---@class (exact) ContractBoardSave
---@field contracts Contract[]
---@field nextId integer
---@field completed integer

--- A station's board.
---@class (exact) ContractBoardBoard
---@field offers Contract[]
---@field checkedAt number|nil
---@field waiting number[]|nil sim times emptied slots refill

---@class (exact) ContractMessage
---@field text string
---@field color number[]

---@class (exact) ContractBoard
---@field boards table<string, ContractBoardBoard>
---@field contracts Contract[]
---@field nextId integer
---@field completed integer
---@field KIND_NAMES table<ContractKind, string>
---@field KIND_COLORS table<ContractKind, number[]>
---@field xpReward fun(contract: Contract|nil): string|nil, integer
---@field tier fun(index: integer|nil): ContractTierConfig
---@field tierColor fun(index: integer|nil): number[]
---@field eligibleTiers fun(hostility: integer|nil, playerRank: integer|nil): integer[]
---@field pickTier fun(r: RNG, hostility: integer|nil, playerRank: integer|nil): integer
---@field kindColor fun(kind: ContractKind): number[]
---@field carries fun(kind: ContractKind): boolean
---@field isMark fun(kind: ContractKind): boolean
---@field handInAt fun(k: Contract): string|nil, string|nil, integer
---@field onHand fun(dock: StationDock|nil, itemId: integer, clean?: boolean, now?: number): integer, StockComponent|nil
---@field releaseConvoy fun(k: Contract)
local ContractBoard = {
    ---@type table<string, ContractBoardBoard> station key -> its board
    boards = {},
    ---@type Contract[]
    contracts = {},
    nextId = 1,
    completed = 0,
}

local SEALED = "Sealed Cargo"
local KIND_NAMES = { courier = "Courier", procure = "Procurement", mining = "Mining", escort = "Escort",
    suppress = "Suppression", raid = "Raid", hit = "Hit", smuggle = "Smuggling", salvage = "Salvage", survey = "Survey" }
ContractBoard.KIND_NAMES = KIND_NAMES
local KIND_COLORS = {
    courier = { 0.55, 0.80, 1.00 }, procure = { 0.95, 0.75, 0.35 },
    mining = { 0.85, 0.60, 0.35 }, escort = { 0.45, 0.95, 0.60 },
    suppress = { 1.00, 0.62, 0.28 },
    raid = { 1.00, 0.45, 0.35 }, hit = { 1.00, 0.30, 0.45 }, smuggle = { 0.80, 0.55, 1.00 },
    salvage = { 0.25, 0.90, 0.84 }, survey = { 0.40, 0.88, 0.96 },
}
ContractBoard.KIND_COLORS = KIND_COLORS

local TIER_COLORS = {
    { 0.68, 0.74, 0.80 },
    { 0.48, 0.86, 0.62 },
    { 0.40, 0.78, 1.00 },
    { 1.00, 0.76, 0.28 },
    { 1.00, 0.40, 0.32 },
}

---@class (exact) ContractTierConfig
---@field name? string
---@field minHostility? integer
---@field minRank? integer
---@field rankAccessMinRank? integer
---@field rankAccessMinHostility? integer
---@field creditMult? number
---@field standing? number
---@field meritBonus? integer
---@field xp? integer
---@field deadlineMult? number
---@field packageMult? number
---@field procureUnitMult? number
---@field miningUnitMult? number
---@field miningPreferRare? boolean
---@field smuggleUnitMult? number
---@field scanCadenceMult? number
---@field scanRangeMult? number
---@field courierInterceptorChance? number
---@field courierInterceptorRoles? string[]
---@field salvageMinSiteTier? integer
---@field salvageCycleMult? number
---@field salvageDefenders? integer
---@field salvageDefenderRoles? string[]
---@field surveySystems? integer[]
---@field surveyMinHostility? integer
---@field surveyMinJumps? integer
---@field surveyMinScans? integer
---@field markHullMult? number
---@field markShieldMult? number
---@field markArmor? integer
---@field markScale? number
---@field markOffenseTier? integer
---@field markEscortStatMult? number
---@field raidMarkRole? string
---@field hitMarkRole? string
---@field raidEscortRoles? string[]
---@field hitEscortRoles? string[]
---@field traderHealthMult? number
---@field escortWaves? integer[]
---@field escortWave1? string[]
---@field escortWaveMid? string[]
---@field escortBoss? string
---@field escortBossScale? number
---@field escortBossGuards? string[]
---@field suppressWaves? integer[]
---@field suppressRoles? string[]

---@type ContractTierConfig
local FALLBACK_TIER = {
    name = "Local",
    minHostility = 0,
    minRank = 0,
    creditMult = 1.0,
    standing = 0.03,
    meritBonus = 0,
    xp = 25,
    deadlineMult = 1.0,
    traderHealthMult = 1.0,
}

local DEFAULT_XP_TRACKS = {
    mining = "prospector",
    salvage = "salvager",
    survey = "explorer",
    courier = "industrialist",
    procure = "industrialist",
    smuggle = "industrialist",
    escort = "vanguard",
    suppress = "vanguard",
    raid = "vanguard",
    hit = "vanguard",
}

--- Return the ProfessionTracks track ID and tier-scaled XP amount for a contract.
---@param contract Contract|nil
---@return string|nil trackId, integer xpAmount
function ContractBoard.xpReward(contract)
    if not contract then return nil, 0 end
    local c = Config.game and Config.game.contracts
    local tracks = (c and c.xpTracks) or DEFAULT_XP_TRACKS
    local trackId = contract.xpTrack or tracks[contract.kind] or DEFAULT_XP_TRACKS[contract.kind]
    if not trackId then return nil, 0 end
    if type(contract.xpReward) == "number" and contract.xpReward > 0 then
        return trackId, math.floor(contract.xpReward + 0.5)
    end
    local tierCfg = ContractBoard.tier(contract.tier)
    local baseXp = tonumber(tierCfg.xp) or 25
    ---@type table<string, number>|nil
    local multMap = c and c.xpMultByKind
    local kindMult = (multMap and tonumber(multMap[contract.kind])) or 1.0
    local xp = math.max(1, math.floor(baseXp * kindMult + 0.5))
    return trackId, xp
end

--- Highest customs scan cadence & range multipliers among active smuggling contracts.
---@return number cadenceMult, number rangeMult
function ContractBoard:activeSmuggleRisk()
    local cadence, range = 1.0, 1.0
    for _, k in ipairs(self.contracts) do
        if k.kind == "smuggle" and not k.ready then
            local tierCfg = ContractBoard.tier(k.tier)
            local cm = tonumber(k.scanCadenceMult) or tonumber(tierCfg.scanCadenceMult) or 1.0
            local rm = tonumber(k.scanRangeMult) or tonumber(tierCfg.scanRangeMult) or 1.0
            if cm > cadence then cadence = cm end
            if rm > range then range = rm end
        end
    end
    return cadence, range
end

---@param index integer|nil
---@return ContractTierConfig
function ContractBoard.tier(index)
    local c = Config.game and Config.game.contracts
    ---@type ContractTierConfig[]|nil
    local tiers = c and c.tiers
    if type(tiers) ~= "table" or #tiers == 0 then
        return FALLBACK_TIER
    end
    local idx = math.max(1, math.min(#tiers, math.floor(tonumber(index) or 1)))
    return tiers[idx] or FALLBACK_TIER
end

---@param index integer|nil
---@return number[]
function ContractBoard.tierColor(index)
    local idx = math.max(1, math.min(#TIER_COLORS, math.floor(tonumber(index) or 1)))
    return TIER_COLORS[idx] or TIER_COLORS[1]
end

--- Eligible contract tier indices for a given system hostility and player faction rank.
--- Tier 1 is always unlocked at zero rank so new players never face an empty board.
---@param hostility integer|nil
---@param playerRank integer|nil
---@return integer[]
function ContractBoard.eligibleTiers(hostility, playerRank)
    local c = Config.game and Config.game.contracts
    ---@type ContractTierConfig[]|nil
    local tiers = c and c.tiers
    if type(tiers) ~= "table" or #tiers == 0 then return { 1 } end
    local h = tonumber(hostility) or 0
    local rank = tonumber(playerRank) or 0
    local out = { 1 }
    for i = 2, #tiers do
        local t = tiers[i]
        local standardOk = h >= (t.minHostility or 0) and rank >= (t.minRank or 0)
        local rankAccessOk = t.rankAccessMinRank ~= nil
            and rank >= t.rankAccessMinRank
            and h >= (t.rankAccessMinHostility or 1)
        if standardOk or rankAccessOk then
            out[#out + 1] = i
        end
    end
    return out
end

---@param r RNG
---@param hostility integer|nil
---@param playerRank integer|nil
---@return integer
function ContractBoard.pickTier(r, hostility, playerRank)
    local eligible = ContractBoard.eligibleTiers(hostility, playerRank)
    if #eligible <= 1 then return 1 end
    -- Favor upper eligible tiers slightly in hostile space while still rolling lower ones
    local total = 0
    for i = 1, #eligible do total = total + i end
    local roll = r:getUniform() * total
    local acc = 0
    for i, idx in ipairs(eligible) do
        acc = acc + i
        if roll <= acc then return idx end
    end
    return eligible[#eligible]
end
---@param kind ContractKind
---@return number[]
function ContractBoard.kindColor(kind) return KIND_COLORS[kind] or { 0.8, 0.8, 0.8 } end

--- Kinds that carry goods to another station (a courier, a smuggler).
---@param kind ContractKind
---@return boolean
function ContractBoard.carries(kind) return kind == "courier" or kind == "smuggle" end
--- Kinds whose target is a ship to destroy (the hideouts' raids and hits).
---@param kind ContractKind
---@return boolean
function ContractBoard.isMark(kind) return kind == "raid" or kind == "hit" end
--- Kinds that live with their system's ships (not saved; void on leaving).
---@param kind ContractKind
---@return boolean
local function ofTheSystem(kind) return kind == "escort" or ContractBoard.isMark(kind) end

--- Where a contract is handed in: key, label, system.
---@param k Contract
---@return string|nil key, string|nil label, integer system
function ContractBoard.handInAt(k)
    if ContractBoard.carries(k.kind) then return k.destKey, k.destLabel, k.destSystem or k.issuerSystem end
    return k.issuerKey, k.issuerLabel, k.issuerSystem
end

local HIT_NAMES = { "Varga", "Oyelaran", "Kessler", "Mbeki", "Sorensen", "Achebe", "Delacroix", "Halvorsen" }

local CALL_A = { "Steady", "Bright", "Patient", "Honest", "Swift", "Golden", "Quiet", "Far" }
local CALL_B = { "Mule", "Barge", "Heron", "Ox", "Lark", "Tortoise", "Pelican", "Drover" }

---@class (exact) ContractBoardConfig
---@field offersPerStation integer
---@field refillDelay number
---@field refresh number
---@field maxActive integer
---@field range integer
---@field standing number
---@field weights table<string, number>
---@field courier { packages: integer[], base: number, perJump: number, perTonne: number, collateral: number, time: { base: number, perJump: number } }
---@field procure { value: number[], premium: number[], time: number[], rebuildPremium: number[] }
---@field mining { units: integer[], localPremium: number[], rarePremium: number[], time: number[] }
---@field escort { base: number, perAmbush: number, hostilityBonus?: number, ambushes: integer[], pirates: integer[], traderHealth: number, cruiseSpeed: number, maxDistance: number, leash: number, leashSeconds: number, time: number }
---@field suppress? { minHostility?: integer, base: number, perWave: number, waves: integer[], hostilityBonus?: number, time: number, roleBonus?: table<string, number> }
---@field salvage { base: number, perSiteTier: number, cyclesPerSiteTier: number, minCycles: number, time: number }
---@field survey? { systems: integer[], base: number, perSystem: number, perJump: number, maxRange: number, offersPerStation?: integer, time: { base: number, perSystem: number }, cartographics: table<string, number> }
---@field xpTracks? table<string, string>
---@field xpMultByKind? table<string, number>
---@field tiers? ContractTierConfig[]

---@return ContractBoardConfig
local function cfg() return Config.game.contracts end

---@type RNG|nil
local rng = nil
---@return RNG
local function random()
    rng = rng or RNG.FromTime()
    return rng
end
---@param r RNG
---@param range number[] { low, high }
---@return number
local function between(r, range) return range[1] + (range[2] - range[1]) * r:getUniform() end
---@param n number
---@param step number
---@return number
local function roundTo(n, step) return math.floor(n / step + 0.5) * step end

--- A new game.
function ContractBoard:reset()
    self.boards = {}
    self.contracts = {}
    self.nextId = 1
    self.completed = 0
end

--- The sealed-cargo item.
local function sealedItem()
    return Items:getByName(SEALED) or Items.byName and Items.byName[SEALED:gsub("[^%w]", "")]
end

------------------------------------------------------------------------------
-- Drawing a station's board

--- What a station's lines use (its recipes' inputs, not waste or virtual).
---@param station Entity|nil
---@return ItemDefinition[]
local function stationNeeds(station)
    local Economy = require("Modules.Economy.Components")
    local production = station and station:get(Economy.Production)
    ---@type table<integer, boolean>
    local seen = {}
    ---@type ItemDefinition[]
    local out = {}
    for _, recipe in ipairs(production and production:getRecipes() or {}) do
        for _, input in ipairs(recipe.inputs or {}) do
            local item = input.item
            if item and not seen[item.id] and item.group ~= "Waste" and item.group ~= "Currency"
                and item.group ~= "Ore" and item.group ~= "Raw Materials" then
                seen[item.id] = true
                out[#out + 1] = item
            end
        end
    end
    return out
end

--- What a station actually wants, most pressing first: the parts of the
--- ships it is rebuilding (Attrition), then the inputs of its lines it is
--- short of (under `freight.importBelow` of its target). `{ item, units, rebuild }`.
---@param station Entity|nil
---@return { item: ItemDefinition, units: integer, rebuild?: AttritionOrder }[]
local function stationWants(station)
    if not station or not station:isValid() then return {} end
    local Attrition = require("Modules.Economy.Managers.Attrition")
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local Economy = require("Modules.Economy.Components")
    ---@type { item: ItemDefinition, units: integer, rebuild?: AttritionOrder }[]
    local out = {}
    ---@type table<integer, boolean>
    local seen = {}
    for _, order in ipairs(Attrition:ordersAt(station)) do
        for _, item in ipairs(order.items) do
            local units = Attrition:wanted(station, item.id)
            if units > 0 and not seen[item.id] then
                seen[item.id] = true
                out[#out + 1] = { item = item, units = units, rebuild = order }
            end
        end
    end
    local stock = station:get(Economy.Stock)
    local floor = Config.game.freight.importBelow
    for _, item in ipairs(stationNeeds(station)) do
        if not seen[item.id] and stock then
            local target = StationTradeSystem:targetStock(station, item.id)
            local held = stock:count(item.id)
            if held < target * floor then
                seen[item.id] = true
                out[#out + 1] = { item = item, units = math.max(1, math.floor(target - held)) }
            end
        end
    end
    return out
end

--- The gate here that a lawful station would pay to have fuelled, and what
--- it is short of; nil when none is low, or it is asked for already.
---@param self ContractBoard
---@param game Meridian
---@param dock StationDock
---@return integer|nil gateTo, number units
local function fuelWanted(self, game, dock)
    if dock.hideout or dock.outpost or Factions.isPirate(dock.faction) then return nil, 0 end
    local gateTo, short = Gatefire.needy(game.galaxy, game.currentSystemId or 1)
    -- What the shelves here hold goes into the tanks anyway: a contract is
    -- for the rest (nor could it be bought here and handed straight in)
    local Economy = require("Modules.Economy.Components")
    for _, station in ipairs(game.stations or {}) do
        local stock = station:isValid() and not station.isHideout and station:get(Economy.Stock)
        if stock then short = short - stock:count(Gatefire.itemId()) end
    end
    if not gateTo or short < 1 then return nil, 0 end
    local board = self.boards[dock.key]
    for _, o in ipairs(board and board.offers or {}) do if o.gateTo == gateTo then return nil, 0 end end
    for _, k in ipairs(self.contracts) do
        if k.gateTo == gateTo and k.issuerKey == dock.key and not k.over then return nil, 0 end
    end
    return gateTo, short
end

--- The ores there are (any system), and which this one has.
---@param game Meridian
---@return ItemDefinition[] all, table<integer, boolean> here
local function oreChoices(game)
    ---@type table<integer, boolean>
    local here = {}
    for _, id in ipairs(game.systemOreIds and game:systemOreIds() or {}) do here[id] = true end
    ---@type ItemDefinition[]
    local all = {}
    for _, def in pairs(Items.byName or {}) do
        if (def.group == "Ore" or def.group == "Raw Materials") and def.startEquilibriumPrice then all[#all + 1] = def end
    end
    table.sort(all, function(a, b) return a.id < b.id end)
    return all, here
end

--- The stations a courier can go to: other stations here, and those of
--- systems within reach (their ledgers: GalaxyEconomy).
---@param game Meridian
---@param dock StationDock
---@return { key: string, label: string, systemId: integer, jumps: integer }[]
local function courierDestinations(game, dock)
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    ---@type { key: string, label: string, systemId: integer, jumps: integer }[]
    local out = {}
    for _, d in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
        if d.key and d.key ~= dock.key and not d.outpost and not d.hideout then
            out[#out + 1] = { key = d.key, label = d.label, systemId = game.currentSystemId, jumps = 0 }
        end
    end
    for key, ledger in pairs(GalaxyEconomy.stations or {}) do
        if ledger.systemId ~= game.currentSystemId then
            local j = BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId, ledger.systemId)
            if j and j >= 1 and j <= cfg().range then
                out[#out + 1] = { key = key, label = ledger.label, systemId = ledger.systemId, jumps = j }
            end
        end
    end
    table.sort(out, function(a, b) return a.key < b.key end)
    return out
end

---@param game Meridian|nil
---@param systemId integer|nil
---@return integer
local function hostilityOf(game, systemId)
    if systemId then
        local okPol, Polities = pcall(require, "Modules.NPC.Polities")
        if okPol and Polities and Polities.hostilityOf and Polities.hold and Polities.hold[systemId] then
            local h = Polities:hostilityOf(systemId)
            if type(h) == "number" then return h end
        end
    end
    if game and game.currentHostility then
        local _, h = game:currentHostility()
        if type(h) == "number" then return h end
    end
    return 0
end

--- Query live border-war state for `systemId` (only called during board refresh/prune/draw).
---@param systemId integer|nil
---@return PolityWarContext
local function warContextOf(systemId)
    if systemId then
        local okPol, Polities = pcall(require, "Modules.NPC.Polities")
        if okPol and Polities and Polities.getWarContext then
            return Polities:getWarContext(systemId)
        end
    end
    ---@type PolityWarContext
    return { tag = "peaceful", summary = "stable", atWar = false }
end

--- Whether `dock` is a pirate hideout whose clan has an active truce with the
--- local system's controlling polity.
---@param game Meridian|nil
---@param dock StationDock|nil
---@return boolean
local function isHideoutTrucedWithLocal(game, dock)
    if not dock or not dock.hideout or not dock.faction or not game or not game.currentSystemId then
        return false
    end
    local okPol, Polities = pcall(require, "Modules.NPC.Polities")
    if not okPol or not Polities or not Polities.ownerOf or not Polities.isTruce then
        return false
    end
    local localOwner = Polities:ownerOf(game.currentSystemId)
    if not localOwner or not localOwner.id or localOwner.id == dock.faction then
        return false
    end
    return Polities:isTruce(dock.faction, localOwner.id) == true
end

---@type table<string, table<ContractKind, number>>
local WAR_WEIGHT_MULTS = {
    raided = { procure = 1.65, escort = 1.85, suppress = 1.85, salvage = 1.70, courier = 0.85, mining = 0.85, survey = 0.75 },
    captured = { procure = 1.75, escort = 1.55, suppress = 1.70, salvage = 1.50, courier = 0.90, mining = 0.90, survey = 0.80 },
    contested = { procure = 1.30, escort = 1.45, suppress = 1.50, salvage = 1.30 },
    atWar = { procure = 1.25, escort = 1.35, suppress = 1.40, salvage = 1.25 },
}

--- Bounded wartime reward multiplier (capped <= 1.20x so direct trade stays competitive).
---@param warCtx PolityWarContext
---@param kind ContractKind
---@return number
local function warRewardMult(warCtx, kind)
    if kind ~= "procure" and kind ~= "escort" and kind ~= "suppress" and kind ~= "salvage" then
        return 1.0
    end
    if warCtx.tag == "raided" then return 1.20 end
    if warCtx.tag == "captured" then return 1.15 end
    if warCtx.tag == "contested" or warCtx.atWar then return 1.10 end
    return 1.0
end

--- Count logged active discoveries (resources, anomalies, salvage sites) in `systemId`.
---@param systemId integer
---@return integer
local function surveyDiscoveryCount(systemId)
    local okLog, SystemSurveyLog = pcall(require, "Modules.Exploration.Managers.SystemSurveyLog")
    if not okLog or not SystemSurveyLog or not SystemSurveyLog.get then return 0 end
    ---@type SystemSurveyRecord|nil
    local rec = SystemSurveyLog:get(systemId)
    if not rec then return 0 end
    local count = 0
    if rec.resources then
        for _ in pairs(rec.resources) do count = count + 1 end
    end
    if rec.anomalies then
        for _ in pairs(rec.anomalies) do count = count + 1 end
    end
    if rec.salvageSites then
        for _ in pairs(rec.salvageSites) do count = count + 1 end
    end
    return count
end

--- Conservative lower bound on discoverable objects (belts/ores, anomalies, salvage sites)
--- in `sysId` so target discovery quotas never exceed what the system can provide.
---@param game Meridian|nil
---@param sysId integer
---@return integer
local function guaranteedDiscoverables(game, sysId)
    local sys = game and game.galaxy and game.galaxy.systems and game.galaxy.systems[sysId]
    if type(sys) == "table" then
        local explicit = rawget(sys, "discoverables")
        if type(explicit) == "number" then
            return math.max(1, math.floor(explicit))
        end
        local b = rawget(sys, "belts")
        local a = rawget(sys, "anomalies")
        local s = rawget(sys, "salvageSites")
        if b ~= nil or a ~= nil or s ~= nil then
            return math.max(1, math.floor((tonumber(b) or 0) + (tonumber(a) or 0) + (tonumber(s) or 0)))
        end
    end
    local minSalvage = 3
    local okExp, ExplorationData = pcall(require, "Shared.Data.ExplorationData")
    if okExp and ExplorationData and ExplorationData.salvage then
        local sc = ExplorationData.salvage()
        if sc and type(sc.sitesPerSystem) == "table" and tonumber(sc.sitesPerSystem[1]) then
            minSalvage = math.max(0, math.floor(tonumber(sc.sitesPerSystem[1]) or 3))
        end
    end
    return math.max(1, minSalvage + 1)
end

--- Build a target entry with tier-scaled discovery quota capped to the system's discoverables.
---@param game Meridian|nil
---@param id integer
---@param name string
---@param wantScans integer
---@return ContractSurveyTarget
local function makeSurveyTarget(game, id, name, wantScans)
    local baseCount = surveyDiscoveryCount(id)
    local available = guaranteedDiscoverables(game, id)
    local remaining = math.max(0, available - baseCount)
    local req = remaining == 0 and 0 or math.max(1, math.min(wantScans, available, remaining))
    return {
        id = id,
        name = name,
        visited = false,
        required = req,
        discoveries = 0,
        baseline = baseCount,
    }
end

--- Refresh per-target discovery baselines when a survey contract is accepted.
---@param game Meridian|nil
---@param offer Contract
local function initSurveyTargetsOnAccept(game, offer)
    if offer.kind ~= "survey" or type(offer.surveySystems) ~= "table" then return end
    local wantScans = math.max(1, offer.minScans or 1)
    for _, target in ipairs(offer.surveySystems) do
        local baseCount = surveyDiscoveryCount(target.id)
        local available = guaranteedDiscoverables(game, target.id)
        local remaining = math.max(0, available - baseCount)
        target.baseline = baseCount
        target.required = remaining == 0 and 0 or math.max(1, math.min(wantScans, available, remaining))
        target.discoveries = 0
        target.visited = false
    end
    offer.progress = 0
    offer.ready = nil
end

--- Pick reachable star systems for a multi-system survey expedition, preferring
--- unvisited or unsubmitted systems within `cfg().survey.maxRange` jumps.
--- At higher contract tiers, prefers higher-hostility or deeper-jump systems.
---@param game Meridian
---@param faction string|nil
---@param r RNG
---@param tierCfg ContractTierConfig|nil
---@return ContractSurveyTarget[] targets, integer totalJumps
local function pickSurveyTargets(game, faction, r, tierCfg)
    local sc = cfg().survey or {}
    local range = sc.maxRange or 4
    local bounds = (tierCfg and tierCfg.surveySystems) or sc.systems or { 2, 3 }
    local want = r:getInt(bounds[1] or 2, bounds[2] or 3)
    local wantScans = math.max(1, (tierCfg and tierCfg.surveyMinScans) or 1)
    local minHostility = (tierCfg and tierCfg.surveyMinHostility) or 0
    local minJumps = (tierCfg and tierCfg.surveyMinJumps) or 1
    local wantDeep = minHostility > 0 or minJumps > 1
    local galaxy = game.galaxy
    if not galaxy or not galaxy.systems then return {}, 0 end
    local SystemSurveyLog = require("Modules.Exploration.Managers.SystemSurveyLog")
    local curId = game.currentSystemId or 1
    local dist = BountyBoard.jumpsFrom(galaxy, curId)
    if not dist then return {}, 0 end
    ---@type { id: integer, name: string, jumps: integer, hostility: integer }[]
    local tierPreferred = {}
    ---@type { id: integer, name: string, jumps: integer, hostility: integer }[]
    local preferred = {}
    ---@type { id: integer, name: string, jumps: integer, hostility: integer }[]
    local fallback = {}
    for _, sys in ipairs(galaxy.systems) do
        if sys.id ~= curId then
            local jumps = dist[sys.id]
            if jumps and jumps >= 1 and jumps <= range then
                local rec = SystemSurveyLog:get(sys.id)
                local unvisited = not (rec and rec.visited)
                local unsold = not (faction and SystemSurveyLog:isSoldTo(sys.id, faction))
                local sysHostility = hostilityOf(game, sys.id)
                local entry = {
                    id = sys.id,
                    name = sys.name or ("System " .. tostring(sys.id)),
                    jumps = jumps,
                    hostility = sysHostility,
                }
                local meetsTier = wantDeep and (sysHostility >= minHostility or jumps >= minJumps)
                if meetsTier and (unvisited or unsold) then
                    tierPreferred[#tierPreferred + 1] = entry
                elseif unvisited or unsold then
                    preferred[#preferred + 1] = entry
                else
                    fallback[#fallback + 1] = entry
                end
            end
        end
    end
    ---@type { id: integer, name: string, jumps: integer, hostility: integer }[]
    local pool = {}
    ---@type table<integer, boolean>
    local seen = {}
    ---@param list { id: integer, name: string, jumps: integer, hostility: integer }[]
    local function appendUnique(list)
        table.sort(list, function(a, b)
            if wantDeep and a.hostility ~= b.hostility then return a.hostility > b.hostility end
            if wantDeep and a.jumps ~= b.jumps then return a.jumps > b.jumps end
            return a.id < b.id
        end)
        for _, e in ipairs(list) do
            if not seen[e.id] then
                seen[e.id] = true
                pool[#pool + 1] = e
            end
        end
    end
    appendUnique(tierPreferred)
    if #pool < want then appendUnique(preferred) end
    if #pool < want then appendUnique(fallback) end
    if #pool == 0 then return {}, 0 end
    ---@type ContractSurveyTarget[]
    local picked = {}
    local totalJumps = 0
    local count = math.min(want, #pool)
    if wantDeep then
        -- Prefer top-ranked deep/hostile targets while preserving light variety within the frontier subset
        local frontCount = math.min(#pool, math.max(count, #tierPreferred))
        ---@type { id: integer, name: string, jumps: integer, hostility: integer }[]
        local front = {}
        for i = 1, frontCount do front[i] = pool[i] end
        for _ = 1, count do
            local idx = r:getInt(1, #front)
            local item = table.remove(front, idx)
            picked[#picked + 1] = makeSurveyTarget(game, item.id, item.name, wantScans)
            totalJumps = totalJumps + (item.jumps or 1)
        end
    else
        for _ = 1, count do
            local idx = r:getInt(1, #pool)
            local item = table.remove(pool, idx)
            picked[#picked + 1] = makeSurveyTarget(game, item.id, item.name, wantScans)
            totalJumps = totalJumps + (item.jumps or 1)
        end
    end
    return picked, totalJumps
end

--- One new offer of a kind for a station, or nil if it has nothing of the kind.
---@param game Meridian
---@param dock StationDock
---@param kind ContractKind
---@param tierOverride integer|nil optional explicit tier index (e.g. 1 to guarantee a Tier 1 offer)
---@return Contract|nil
function ContractBoard:draw(game, dock, kind, tierOverride)
    if (kind == "raid" or kind == "hit") and isHideoutTrucedWithLocal(game, dock) then
        return nil
    end
    local r = random()
    local c = cfg()
    local now = game.simTime or 0
    local curHostility = hostilityOf(game, game.currentSystemId)
    local warCtx = warContextOf(game.currentSystemId)
    local warPayMult = dock.hideout and 1.0 or warRewardMult(warCtx, kind)
    local playerRank = 0
    if dock.faction then
        local okRank, FactionRanks = pcall(require, "Modules.NPC.FactionRanks")
        if okRank and FactionRanks and FactionRanks.rankOf then
            playerRank = FactionRanks:rankOf(dock.faction) or 0
        end
    end
    local tierIdx = tierOverride or ContractBoard.pickTier(r, curHostility, playerRank)
    local tierCfg = ContractBoard.tier(tierIdx)
    ---@type Contract
    local offer = {
        kind = kind, title = "", reward = 0, issuerKey = dock.key, issuerLabel = dock.label, issuerSystem = game.currentSystemId,
        issuerFaction = dock.faction,
        tier = tierIdx,
        tierName = tierCfg.name or "Local",
        standing = tierCfg.standing or c.standing or 0.03,
        meritBonus = tierCfg.meritBonus or 0,
    }
    if kind == "courier" then
        local dests = courierDestinations(game, dock)
        if #dests == 0 then return nil end
        local d = dests[r:getInt(1, #dests)]
        local destHostility = hostilityOf(game, d.systemId)
        local routeHostility = math.max(curHostility, destHostility)
        if not tierOverride and routeHostility > curHostility then
            tierIdx = ContractBoard.pickTier(r, routeHostility, playerRank)
            tierCfg = ContractBoard.tier(tierIdx)
            offer.tier = tierIdx
            offer.tierName = tierCfg.name or "Local"
            offer.standing = tierCfg.standing or c.standing or 0.03
            offer.meritBonus = tierCfg.meritBonus or 0
        end
        local cc = c.courier
        local pkgMult = tierCfg.packageMult or 1.0
        local units = math.max(1, math.floor(r:getInt(cc.packages[1], cc.packages[2]) * pkgMult + 0.5))
        local item = sealedItem()
        if not item then return nil end
        local tonnes = units * (item.mass or 5)
        offer.itemId, offer.units = item.id, units
        offer.destKey, offer.destLabel, offer.destSystem = d.key, d.label, d.systemId
        offer.jumps = d.jumps
        offer.interceptorChance = tierCfg.courierInterceptorChance or 0
        offer.interceptorRoles = tierCfg.courierInterceptorRoles
        ---@type number
        local basePay = cc.base + cc.perJump * d.jumps + cc.perTonne * tonnes
        local mult = (tierCfg.creditMult or 1.0) * (1 + destHostility * 0.12)
        offer.reward = roundTo(basePay * mult, 50)
        offer.collateral = roundTo(offer.reward * cc.collateral, 100)
        offer.duration = math.max(180, roundTo((cc.time.base + cc.time.perJump * d.jumps) * (tierCfg.deadlineMult or 1.0), 30))
        local unitVol = item.volume ~= nil and item.volume or (item.mass or 5)
        local volume = units * unitVol
        offer.title = string.format("Carry %d m³ of sealed cargo to %s%s", volume, d.label,
            d.jumps > 0 and (" in " .. BountyBoard.systemName(game, d.systemId)) or "")
    elseif kind == "procure" and fuelWanted(self, game, dock) then
        -- A gate here is low: gatefire for it before anything else
        local gateTo, short = fuelWanted(self, game, dock)
        local fc = Config.game.gatefire.contract
        local item = Items:getDefinition(Gatefire.itemId())
        if not gateTo or not item then return nil end
        local units = math.max(1, math.min(fc.units, math.floor(short)))
        offer.itemId, offer.units, offer.gateTo, offer.shortage = item.id, units, gateTo, true
        offer.reward = roundTo(units * (item.startEquilibriumPrice or 0) * between(r, fc.premium), 50)
        offer.duration = math.max(600, roundTo(c.procure.time[2] * (tierCfg.deadlineMult or 1.0), 30))
        offer.title = string.format("The gate to %s burns low: bring %d Gatefire here",
            BountyBoard.systemName(game, gateTo), units)
    elseif kind == "procure" then
        -- What the station is really after, if anything: the first want not
        -- already on the board
        ---@type table<integer, boolean>
        local taken = {}
        local board = self.boards[dock.key]
        for _, o in ipairs(board and board.offers or {}) do
            local oid = o.itemId
            if o.kind == "procure" and oid then taken[oid] = true end
        end
        ---@type { item: ItemDefinition, units: integer, rebuild?: AttritionOrder }|nil
        local want
        for _, w in ipairs(stationWants(dock.entity)) do
            if not taken[w.item.id] then want = w break end
        end
        ---@type ItemDefinition
        local item
        ---@type integer
        local units
        ---@type number
        local premium
        local unitMult = tierCfg.procureUnitMult or 1.0
        if want then
            item = want.item
            local price = item.startEquilibriumPrice or Config.game.trade.defaultPrice
            -- No bigger than a large procurement scaled by tier, and never less than one
            units = math.max(1, math.min(want.units, math.floor((c.procure.value[2] * unitMult) / math.max(1, price))))
            premium = want.rebuild and between(r, c.procure.rebuildPremium) or between(r, c.procure.premium)
            offer.rebuild = want.rebuild and true or nil
            offer.shortage = true
            offer.title = want.rebuild
                and string.format("Rebuilding a lost %s: bring %d %s here",
                    Config.game.npc.roles[want.rebuild.role] and Config.game.npc.roles[want.rebuild.role].label
                        and Config.game.npc.roles[want.rebuild.role].label:lower() or want.rebuild.role,
                    units, item.displayName)
                or string.format("Short of %s: bring %d here", item.displayName, units)
        else
            local needs = stationNeeds(dock.entity)
            if #needs == 0 then return nil end
            item = needs[r:getInt(1, #needs)]
            local price = item.startEquilibriumPrice or Config.game.trade.defaultPrice
            units = math.max(1, math.floor((between(r, c.procure.value) * unitMult) / math.max(1, price)))
            premium = between(r, c.procure.premium)
            offer.title = string.format("Bring %d %s here", units, item.displayName)
        end
        -- At a premium on what the station values it at now (short of it,
        -- dearer), capped against base equilibrium value so shortage spikes
        -- cannot compound unchecked with rebuildPremium and tier creditMult
        local basePrice = item.startEquilibriumPrice or Config.game.trade.defaultPrice
        local price = basePrice
        if dock.entity and dock.entity:isValid() then
            local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
            if StationTradeSystem:trades(dock.entity, item.id) then
                price = math.min(StationTradeSystem:basePrice(dock.entity, item.id), basePrice * 1.10)
            end
        end
        offer.itemId, offer.units = item.id, units
        local basePay = units * price * premium
        local bonusShare = math.max(0, (tierCfg.creditMult or 1.0) - 1.0) * 0.15
        offer.reward = math.max(50, roundTo(basePay * (1 + bonusShare) * warPayMult, 50))
        offer.duration = math.max(240, roundTo(between(r, c.procure.time) * (tierCfg.deadlineMult or 1.0), 30))
    elseif kind == "mining" then
        -- A local ore only when the station is short of it, for no more than
        -- it is short (so the board is the station's real need, not a second
        -- market for whatever the laser cuts); else one not mined in this
        -- system, to bring in from elsewhere
        local all, here = oreChoices(game)
        if #all == 0 then return nil end
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        local Economy = require("Modules.Economy.Components")
        local stock = dock.entity and dock.entity:isValid() and dock.entity:get(Economy.Stock)
        ---@type { def: ItemDefinition, missing: number }[]
        local short = {}
        for _, def in ipairs(all) do
            if here[def.id] and stock and StationTradeSystem:trades(dock.entity, def.id) then
                local missing = StationTradeSystem:targetStock(dock.entity, def.id) - stock:count(def.id)
                if missing >= c.mining.units[1] then short[#short + 1] = { def = def, missing = missing } end
            end
        end
        ---@type ItemDefinition[]
        local rares = {}
        for _, def in ipairs(all) do if not here[def.id] then rares[#rares + 1] = def end end
        ---@type ItemDefinition
        local item
        ---@type integer|nil
        local cap
        if tierCfg.miningPreferRare and #rares > 0 then
            item = rares[r:getInt(1, #rares)]
        elseif #short > 0 then
            local pick = short[r:getInt(1, #short)]
            item, cap = pick.def, math.floor(pick.missing)
        else
            if #rares == 0 then return nil end
            item = rares[r:getInt(1, #rares)]
        end
        local rare = not here[item.id]
        local miningMult = tierCfg.miningUnitMult or 1.0
        local units = math.max(1, math.floor(r:getInt(c.mining.units[1], c.mining.units[2]) * miningMult + 0.5))
        if cap then units = math.min(units, cap) end
        -- A local ore at a premium on what the station values it at now (a
        -- glut of it pays less, and shortage spikes are capped against base
        -- equilibrium value so contracts pay a controlled bonus over direct
        -- mining); a rare one off its base value, brought in
        local basePrice = item.startEquilibriumPrice or Config.game.trade.defaultPrice
        local price = basePrice
        if not rare and dock.entity and dock.entity:isValid() then
            if StationTradeSystem:trades(dock.entity, item.id) then
                price = math.min(StationTradeSystem:basePrice(dock.entity, item.id), basePrice * 1.10)
            end
        end
        offer.itemId, offer.units, offer.rare = item.id, units, rare
        offer.shortage = cap ~= nil or nil
        local basePay = units * price * between(r, rare and c.mining.rarePremium or c.mining.localPremium)
        local bonusShare = math.max(0, (tierCfg.creditMult or 1.0) - 1.0) * 0.20
        offer.reward = roundTo(basePay * (1 + bonusShare), 50)
        offer.duration = math.max(300, roundTo(between(r, c.mining.time) * (tierCfg.deadlineMult or 1.0), 30))
        offer.title = string.format("Bring %d %s here%s", units, item.displayName,
            rare and " (not mined in this system)" or "")
    elseif kind == "escort" then
        -- To another station here, or out through a gate
        local places = game.npcs and game.npcs.places or {}
        ---@type ContractEscortTarget[]
        local targets = {}
        for _, d in ipairs(places.docks or {}) do
            if d.key ~= dock.key and not d.outpost then
                targets[#targets + 1] = { kind = "station", key = d.key, label = d.label, position = d.position }
            end
        end
        for _, g in ipairs(places.gates or {}) do
            local to = g.destination and g.destination.id
            if not to or Gatefire.state(game.currentSystemId or 1, to) ~= "dark" then
                targets[#targets + 1] = { kind = "gate", label = "the gate to " .. (g.destination and g.destination.name or "?"),
                    gateTo = to, position = g.position }
            end
        end
        if #targets == 0 then return nil end
        local t = targets[r:getInt(1, #targets)]
        local ec = c.escort
        local waveBounds = tierCfg.escortWaves or ec.ambushes
        local ambushes = math.min(3, r:getInt(waveBounds[1], waveBounds[2]))
        offer.escortTo = t
        offer.ambushes = ambushes
        offer.convoy = CALL_A[r:getInt(1, #CALL_A)] .. " " .. CALL_B[r:getInt(1, #CALL_B)]
        local roleBonusMap = (c.suppress and c.suppress.roleBonus) or {}
        local waveBonus = 0
        for _, roleName in ipairs(tierCfg.escortWave1 or {}) do
            waveBonus = waveBonus + (roleBonusMap[roleName] or 0) * 0.4
        end
        if ambushes >= 3 then
            for _, roleName in ipairs(tierCfg.escortWaveMid or {}) do
                waveBonus = waveBonus + (roleBonusMap[roleName] or 0) * 0.4
            end
        end
        if tierCfg.escortBoss then
            waveBonus = waveBonus + (roleBonusMap[tierCfg.escortBoss] or 0) * 0.6
        end
        for _, roleName in ipairs(tierCfg.escortBossGuards or {}) do
            waveBonus = waveBonus + (roleBonusMap[roleName] or 0) * 0.35
        end
        local hostMult = 1.0 + math.max(0, curHostility - 1) * (ec.hostilityBonus or 0.12)
        offer.reward = roundTo((ec.base + ec.perAmbush * ambushes + waveBonus) * (tierCfg.creditMult or 1.0) * hostMult * warPayMult, 50)
        offer.duration = math.max(300, roundTo(ec.time * (tierCfg.deadlineMult or 1.0), 30))
        offer.title = string.format("Escort '%s' to warp point (%s)", offer.convoy, Copy.plural(ambushes, "wave"))
    elseif kind == "suppress" then
        -- Military pirate-suppression contract in hostile systems
        local sc = c.suppress
        if not sc or curHostility < (sc.minHostility or 2) then return nil end
        local waveBounds = tierCfg.suppressWaves or sc.waves or { 2, 3 }
        local waves = math.max(1, r:getInt(waveBounds[1], waveBounds[2]))
        local waveRoles = tierCfg.suppressRoles or { "pirateRaider", "pirate" }
        local roleBonusMap = sc.roleBonus or {}
        local waveBonus = 0
        for _, roleName in ipairs(waveRoles) do
            waveBonus = waveBonus + (roleBonusMap[roleName] or 150)
        end
        local hostMult = 1.0 + math.max(0, curHostility) * (sc.hostilityBonus or 0.15)
        local goal = waves * math.max(1, #waveRoles)
        offer.ambushes = waves
        offer.waveRoles = waveRoles
        offer.goal = goal
        offer.progress = 0
        local basePay = (sc.base or 900) + (sc.perWave or 700) * waves + waveBonus
        offer.reward = roundTo(basePay * (tierCfg.creditMult or 1.0) * hostMult * warPayMult, 50)
        offer.duration = math.max(360, roundTo((sc.time or 1200) * (tierCfg.deadlineMult or 1.0), 30))
        local leadRole = waveRoles[1] or "pirateRaider"
        local roleCfg = Config.game.npc and Config.game.npc.roles and Config.game.npc.roles[leadRole]
        local leadLabel = (roleCfg and roleCfg.label) or leadRole
        offer.title = string.format("Pirate Suppression: eliminate %s (%s wings, %s)",
            Copy.plural(goal, "hostile"), leadLabel, Copy.plural(waves, "wave"))
    elseif kind == "raid" or kind == "hit" then
        -- A ship to destroy, here: a trader (raid) or a security captain (hit)
        local hc = kind == "raid" and Config.game.hideouts.raid or Config.game.hideouts.hit
        local escortRoles = kind == "raid" and tierCfg.raidEscortRoles or tierCfg.hitEscortRoles
        offer.escorts = (type(escortRoles) == "table" and #escortRoles > 0)
            and #escortRoles
            or r:getInt(hc.escorts[1], hc.escorts[2])
        offer.reward = roundTo((hc.base + hc.perEscort * offer.escorts) * (tierCfg.creditMult or 1.0), 50)
        offer.duration = math.max(300, roundTo(hc.time * (tierCfg.deadlineMult or 1.0), 30))
        if kind == "raid" then
            offer.markName = CALL_A[r:getInt(1, #CALL_A)] .. " " .. CALL_B[r:getInt(1, #CALL_B)]
            offer.title = string.format("Destroy the trader '%s'%s", offer.markName,
                offer.escorts > 0 and (" and its " .. Copy.plural(offer.escorts, "escort")) or "")
        else
            offer.markName = "Captain " .. HIT_NAMES[r:getInt(1, #HIT_NAMES)]
            offer.title = string.format("Eliminate security target %s%s", offer.markName,
                offer.escorts > 0 and (" (" .. Copy.plural(offer.escorts, "escort") .. ")") or "")
        end
    elseif kind == "smuggle" then
        -- Contraband to a lawful station, a deposit for the goods
        local StolenGoods = require("Modules.Economy.Managers.StolenGoods")
        local dests = courierDestinations(game, dock)
        if #dests == 0 then return nil end
        local d = dests[r:getInt(1, #dests)]
        local destHostility = hostilityOf(game, d.systemId)
        local routeHostility = math.max(curHostility, destHostility)
        if not tierOverride and routeHostility > curHostility then
            tierIdx = ContractBoard.pickTier(r, routeHostility, playerRank)
            tierCfg = ContractBoard.tier(tierIdx)
            offer.tier = tierIdx
            offer.tierName = tierCfg.name or "Local"
            offer.standing = tierCfg.standing or c.standing or 0.03
            offer.meritBonus = tierCfg.meritBonus or 0
        end
        ---@type ItemDefinition[]
        local goods = {}
        for _, def in pairs(Items.byName or {}) do
            if StolenGoods.isContraband(def.id) then goods[#goods + 1] = def end
        end
        if #goods == 0 then return nil end
        table.sort(goods, function(a, b) return a.id < b.id end)
        local item = goods[r:getInt(1, #goods)]
        local sc = Config.game.hideouts.smuggle
        local smuggleMult = tierCfg.smuggleUnitMult or 1.0
        local units = math.max(1, math.floor(r:getInt(sc.units[1], sc.units[2]) * smuggleMult + 0.5))
        local value = units * (item.startEquilibriumPrice or 500)
        offer.itemId, offer.units = item.id, units
        offer.destKey, offer.destLabel, offer.destSystem = d.key, d.label, d.systemId
        offer.jumps = d.jumps
        offer.scanCadenceMult = tierCfg.scanCadenceMult or 1.0
        offer.scanRangeMult = tierCfg.scanRangeMult or 1.0
        local basePay = sc.base + sc.perJump * d.jumps + value * (sc.rewardShare - 1)
        offer.reward = roundTo(basePay * (tierCfg.creditMult or 1.0) * (1 + destHostility * 0.10), 50)
        offer.collateral = roundTo(value * sc.collateral, 100)
        offer.duration = math.max(240, roundTo((sc.time.base + sc.time.perJump * d.jumps) * (tierCfg.deadlineMult or 1.0), 30))
        offer.title = string.format("Smuggle %d %s to %s%s", units, item.displayName, d.label,
            d.jumps > 0 and (" in " .. BountyBoard.systemName(game, d.systemId)) or "")
    elseif kind == "salvage" then
        -- Beacon lead to an uncleared salvage site in this system
        local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
        local site = SalvageSites:pickContractSite(r, tierCfg.salvageMinSiteTier or 1)
        if not site then return nil end
        local sal = c.salvage or {}
        local minCycles = sal.minCycles or 2
        local perTier = sal.cyclesPerSiteTier or 2
        local cycleMult = tierCfg.salvageCycleMult or 1.0
        local goal = math.floor(math.max(minCycles, math.floor((site.tier or 1) * perTier * cycleMult + 0.5)))
        offer.siteId = site.id
        offer.siteSystem = site.systemId
        offer.siteName = site.name
        offer.siteArchetype = site.archetypeLabel
        offer.siteTier = site.tier or 1
        offer.defenders = tierCfg.salvageDefenders or 0
        offer.defenderRoles = tierCfg.salvageDefenderRoles
        offer.goal = goal
        offer.progress = 0
        local basePay = (sal.base or 2200) + (site.tier or 1) * (sal.perSiteTier or 1800)
        offer.reward = roundTo(basePay * (tierCfg.creditMult or 1.0) * warPayMult, 50)
        offer.duration = math.max(360, roundTo((sal.time or 2400) * (tierCfg.deadlineMult or 1.0), 30))
        offer.title = string.format("Salvage Lead: recover %s at %s (%s)",
            Copy.plural(goal, "salvage cache"), site.name, site.archetypeLabel)
    elseif kind == "survey" then
        -- Multi-system cartographic survey expedition
        local sc = c.survey or {}
        local targets, totalJumps = pickSurveyTargets(game, dock.faction, r, tierCfg)
        if #targets == 0 then return nil end
        offer.surveySystems = targets
        offer.minScans = math.max(1, tierCfg.surveyMinScans or 1)
        offer.goal = #targets
        offer.progress = 0
        local basePay = (sc.base or 1800) + (sc.perSystem or 1400) * #targets + (sc.perJump or 450) * totalJumps
        offer.reward = roundTo(basePay * (tierCfg.creditMult or 1.0), 50)
        local timeCfg = sc.time or {}
        offer.duration = math.max(360, roundTo(((timeCfg.base or 900) + (timeCfg.perSystem or 600) * #targets) * (tierCfg.deadlineMult or 1.0), 30))
        ---@type string[]
        local names = {}
        for _, t in ipairs(targets) do names[#names + 1] = t.name end
        offer.title = string.format("Survey %s: %s", Copy.plural(#targets, "system"), table.concat(names, ", "))
    end
    local xpTrack, xpAmount = ContractBoard.xpReward(offer)
    offer.xpTrack = xpTrack
    offer.xpReward = xpAmount
    offer.postedAt = now
    if not dock.hideout and (warCtx.tag ~= "peaceful" or warCtx.atWar) then
        offer.warState = warCtx.tag ~= "peaceful" and warCtx.tag or "atWar"
    end
    offer.briefing = Comms.contractBriefing(game, offer)
    if not dock.hideout and warPayMult > 1.0 and offer.briefing then
        local warDetail = warCtx.tag ~= "peaceful" and warCtx.summary or "on active war footing"
        if not offer.briefing:find(warDetail, 1, true) then
            offer.briefing = string.format("%s War-front priority: %s is %s.",
                offer.briefing, BountyBoard.systemName(game, game.currentSystemId), warDetail)
        end
    end
    return offer
end

--- Whether an offer on a board can still be taken up: not older than
--- `refresh`, and what it asks still makes sense (the station still short of
--- what it wants, the salvage site not yet stripped, its station still there).
---@param game Meridian
---@param dock StationDock
---@param offer Contract
---@return boolean
function ContractBoard:offerValid(game, dock, offer)
    local now = game.simTime or 0
    if now - (offer.postedAt or now) > cfg().refresh then return false end
    if not dock.entity or not dock.entity:isValid() then return false end
    if (offer.kind == "raid" or offer.kind == "hit") and isHideoutTrucedWithLocal(game, dock) then
        return false
    end
    if offer.gateTo then
        return Gatefire.needy(game.galaxy, game.currentSystemId or 1) == offer.gateTo
    elseif offer.kind == "procure" then
        for _, w in ipairs(stationWants(dock.entity)) do
            if w.item.id == offer.itemId then return true end
        end
        -- An offer not drawn from a want stands while the lines use it
        if offer.rebuild then return false end
        for _, item in ipairs(stationNeeds(dock.entity)) do
            if item.id == offer.itemId then return true end
        end
        return false
    elseif offer.kind == "mining" and not offer.rare then
        local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
        local Economy = require("Modules.Economy.Components")
        local stock = dock.entity:get(Economy.Stock)
        if not stock or not StationTradeSystem:trades(dock.entity, offer.itemId) then return false end
        local missing = StationTradeSystem:targetStock(dock.entity, offer.itemId) - stock:count(offer.itemId)
        return missing >= cfg().mining.units[1]
    elseif offer.kind == "salvage" then
        local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
        for _, site in ipairs(SalvageSites.sites or {}) do
            if site.id == offer.siteId and site.systemId == offer.siteSystem then return not site.cleared end
        end
        return false
    end
    return true
end

--- Take the offers that no longer stand off a board, and draw new ones in
--- their place. Returns how many went.
---@param game Meridian
---@param dock StationDock
---@param b ContractBoardBoard
---@return integer
function ContractBoard:prune(game, dock, b)
    local gone = 0
    for i = #b.offers, 1, -1 do
        if not self:offerValid(game, dock, b.offers[i]) then
            table.remove(b.offers, i)
            gone = gone + 1
        end
    end
    b.checkedAt = game.simTime or 0
    -- A hideout posts pirate work; controlling polity doctrine weights the mix
    local weights = dock.hideout and Config.game.hideouts.weights or cfg().weights
    ---@type string?
    local factionId = dock.faction
    if not factionId and game and game.currentSystemId then
        local owner = Factions.polities():ownerOf(game.currentSystemId)
        if owner then factionId = owner.id end
    end
    local lore = Factions.lore(factionId)
    local doctrineWeights = lore and lore.contractWeights
    local hideoutTruced = isHideoutTrucedWithLocal(game, dock)
    local warCtx = not dock.hideout and warContextOf(game and game.currentSystemId) or nil
    local warKey = warCtx and (warCtx.tag ~= "peaceful" and warCtx.tag or (warCtx.atWar and "atWar" or nil)) or nil
    local warWeights = warKey and WAR_WEIGHT_MULTS[warKey] or nil
    ---@type { kind: ContractKind, w: number }[]
    local kinds = {}
    local total = 0
    for kind, w in pairs(weights) do
        if not (hideoutTruced and (kind == "raid" or kind == "hit")) then
            local mult = (doctrineWeights and doctrineWeights[kind]) or 1.0
            local warMult = (warWeights and warWeights[kind]) or 1.0
            local effective = w * mult * warMult
            if effective > 0 then
                kinds[#kinds + 1] = { kind = kind, w = effective }
                total = total + effective
            end
        end
    end
    table.sort(kinds, function(a, c) return a.kind < c.kind end)
    if #kinds == 0 or total <= 0 then return gone end
    -- Slots emptied by an accept wait out their delay
    local now, held = game.simTime or 0, 0
    for i = #(b.waiting or {}), 1, -1 do
        if b.waiting[i] > now then held = held + 1 else table.remove(b.waiting, i) end
    end
    local hasTier1 = false
    for _, o in ipairs(b.offers) do
        if (o.tier or 1) == 1 then hasTier1 = true break end
    end
    -- A gate that has run low is the first thing asked for: in place of the
    -- last offer when the board is full
    if fuelWanted(self, game, dock) then
        if #b.offers >= cfg().offersPerStation - held then
            table.remove(b.offers)
            gone = gone + 1
        end
        b.offers[#b.offers + 1] = self:draw(game, dock, "procure", 1)
    end
    local tries = 0
    while #b.offers < cfg().offersPerStation - held and tries < 20 do
        tries = tries + 1
        ---@type number
        local roll = random():getUniform() * total
        local acc, kind = 0, kinds[1].kind
        for _, k in ipairs(kinds) do
            acc = acc + k.w
            if roll <= acc then kind = k.kind break end
        end
        local forceT1 = not hasTier1 and 1 or nil
        local offer = self:draw(game, dock, kind, forceT1)
        if offer then
            if (offer.tier or 1) == 1 then hasTier1 = true end
            b.offers[#b.offers + 1] = offer
        end
    end
    return gone
end

--- How often a board looks over its offers, seconds.
local CHECK_EVERY = 5

--- A station's board: offers that no longer stand are replaced as they go.
---@param game Meridian
---@param dock StationDock the dock record
---@return Contract[] offers
function ContractBoard:board(game, dock)
    if not dock or not dock.key then return {} end
    local now = game.simTime or 0
    local b = self.boards[dock.key]
    if not b then
        b = { offers = {} }
        self.boards[dock.key] = b
        self:prune(game, dock, b)
    elseif now - (b.checkedAt or 0) > CHECK_EVERY then
        self:prune(game, dock, b)
    end
    return b.offers
end

--- A station's REFRESH: only the offers that no longer stand (stale, or
--- no longer possible) are replaced; the rest stay.
---@param game Meridian
---@param dock StationDock
---@return integer replaced
function ContractBoard:redraw(game, dock)
    if not dock or not dock.key then return 0 end
    local b = self.boards[dock.key]
    if not b then
        self:board(game, dock)
        return 0
    end
    return self:prune(game, dock, b)
end

--- Survey expedition board for the Cartographics station tab.
---@param game Meridian
---@param dock StationDock
---@return Contract[] offers
function ContractBoard:surveyBoard(game, dock)
    if not dock or not dock.key then return {} end
    local key = dock.key .. ":survey"
    local now = game.simTime or 0
    local b = self.boards[key]
    if not b then
        b = { offers = {} }
        self.boards[key] = b
    end
    if not b.checkedAt or now - b.checkedAt > CHECK_EVERY then
        for i = #b.offers, 1, -1 do
            if now - (b.offers[i].postedAt or now) > cfg().refresh then
                table.remove(b.offers, i)
            end
        end
        b.checkedAt = now
        local held = 0
        for i = #(b.waiting or {}), 1, -1 do
            if b.waiting[i] > now then held = held + 1 else table.remove(b.waiting, i) end
        end
        local baseCount = (cfg().survey and cfg().survey.offersPerStation) or 3
        ---@type string?
        local factionId = dock.faction
        if not factionId and game and game.currentSystemId then
            local owner = Factions.polities():ownerOf(game.currentSystemId)
            if owner then factionId = owner.id end
        end
        local lore = Factions.lore(factionId)
        local surveyMult = (lore and lore.contractWeights and lore.contractWeights.survey) or 1.0
        local targetCount = math.max(1, math.min(5, math.floor(baseCount * surveyMult + 0.5)))
        local hasT1 = false
        for _, o in ipairs(b.offers) do if (o.tier or 1) == 1 then hasT1 = true break end end
        local tries = 0
        while #b.offers < targetCount - held and tries < 10 do
            tries = tries + 1
            local offer = self:draw(game, dock, "survey", not hasT1 and 1 or nil)
            if offer then
                if (offer.tier or 1) == 1 then hasT1 = true end
                b.offers[#b.offers + 1] = offer
            end
        end
    end
    return b.offers
end

---@param game Meridian
---@param dock StationDock
---@param offer Contract
---@return boolean, string|nil reason
function ContractBoard:acceptSurvey(game, dock, offer)
    local c = cfg()
    if #self.contracts >= c.maxActive then return false, "you have as many contracts as you can work" end
    local key = dock.key .. ":survey"
    local b = self.boards[key]
    ---@type integer|nil
    local index
    for i, o in ipairs(b and b.offers or {}) do if o == offer then index = i break end end
    if not index then return false, "the expedition is gone" end
    table.remove(b.offers, index)
    b.waiting = b.waiting or {}
    b.waiting[#b.waiting + 1] = (game.simTime or 0) + c.refillDelay
    offer.id = self.nextId
    self.nextId = self.nextId + 1
    offer.expiresAt = (game.simTime or 0) + (offer.duration or 1800)
    initSurveyTargetsOnAccept(game, offer)
    self.contracts[#self.contracts + 1] = offer
    return true
end

------------------------------------------------------------------------------
-- Taking one on

---@return boolean, string|nil reason
---@param game Meridian
---@param dock StationDock
---@param offer Contract one of the station board's offers
function ContractBoard:accept(game, dock, offer)
    local c = cfg()
    if #self.contracts >= c.maxActive then return false, "you have as many contracts as you can work" end
    local b = self.boards[dock.key]
    ---@type integer|nil
    local index
    for i, o in ipairs(b and b.offers or {}) do if o == offer then index = i end end
    if not index then return false, "the offer is gone" end
    if ContractBoard.carries(offer.kind) then
        if not PlayerWallet:has(offer.collateral) then return false, "not enough credits for the deposit" end
        local hold = PlayerCargo:get()
        local item = Items:getDefinition(offer.itemId)
        local unitVol = item and (item.volume or item.mass) or 5
        if hold:getFreeVolume() < offer.units * unitVol then return false, "no room in the hold for it" end
        PlayerWallet:remove(offer.collateral, KIND_NAMES[offer.kind] .. " deposit")
        hold:add(offer.itemId, offer.units)
    elseif ContractBoard.isMark(offer.kind) then
        local record = game:spawnMark(offer)
        if not record then return false, "the mark could not be found" end
        offer.record = record
    elseif offer.kind == "escort" then
        local record = game:spawnConvoy(offer, dock)
        if not record then return false, "the trader could not launch" end
        offer.record = record
    elseif offer.kind == "salvage" then
        local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
        SalvageSites:revealSite(offer.siteSystem, offer.siteId, game, offer)
    elseif offer.kind == "survey" then
        initSurveyTargetsOnAccept(game, offer)
    end
    table.remove(b.offers, index)
    -- The slot stays empty a while: a board that refills at once is a
    -- treadmill, not a station's needs
    b.waiting = b.waiting or {}
    b.waiting[#b.waiting + 1] = (game.simTime or 0) + c.refillDelay
    offer.id = self.nextId
    self.nextId = self.nextId + 1
    offer.expiresAt = (game.simTime or 0) + offer.duration
    self.contracts[#self.contracts + 1] = offer
    return true
end

------------------------------------------------------------------------------
-- Handing it in

--- How many of an item the player has here: the hold and this station's
--- hangar.
--- With `clean`, stolen (hot) units do not count: a lawful station's
--- procurement takes no stolen goods (and the clean ones go first).
---@param dock StationDock|nil
---@param itemId integer
---@param clean boolean|nil
---@param now number|nil
---@return integer units, StockComponent|nil hangar
local function onHand(dock, itemId, clean, now)
    local hangar = dock and dock.key and PlayerFactories:hangar(dock.key)
    ---@param store StockComponent|nil
    ---@return integer
    local function n(store)
        if not store then return 0 end
        return store:count(itemId) - (clean and store:hotCount(itemId, now) or 0)
    end
    return n(PlayerCargo:get()) + n(hangar), hangar
end
ContractBoard.onHand = onHand

--- Whether a contract can be handed in at this station.
---@return boolean, string|nil why not
---@param game Meridian
---@param dock StationDock|nil the station docked at
---@param contract Contract
function ContractBoard:canDeliver(game, dock, contract)
    local done = contract.kind == "escort" or ContractBoard.isMark(contract.kind)
    if contract.kind == "escort" and not contract.ready then return false, "an escort ends when the trader arrives" end
    if ContractBoard.isMark(contract.kind) and not contract.ready then
        return false, "it is done when the mark is destroyed"
    end
    if not dock then return false, "dock to hand it in" end
    if done then
        if dock.key ~= contract.issuerKey then return false, "hand in at " .. (contract.issuerLabel or "?") end
        return true
    end
    if ContractBoard.carries(contract.kind) then
        local here = dock.key == contract.destKey
            -- The station it named is not there (a system's provisional
            -- stations): any station of that system takes it
            or (game.currentSystemId == contract.destSystem and contract.destMissing)
        if not here then return false, "deliver at " .. (contract.destLabel or "?") end
    elseif dock.key ~= contract.issuerKey then
        return false, "deliver at " .. (contract.issuerLabel or "?")
    end
    if contract.kind == "salvage" then
        local prog = contract.progress or 0
        local goal = contract.goal or 1
        if prog < goal then
            return false, string.format("%d of %d salvage cycles completed at %s", prog, goal, contract.siteName or "site")
        end
        return true
    end
    if contract.kind == "survey" then
        local prog = contract.progress or 0
        local goal = contract.goal or #(contract.surveySystems or {})
        if prog < goal then
            return false, string.format("%d of %d systems surveyed", prog, goal)
        end
        return true
    end
    if contract.kind == "suppress" then
        local prog = contract.progress or 0
        local goal = contract.goal or 1
        if prog < goal then
            return false, string.format("%d of %d hostiles eliminated", prog, goal)
        end
        return true
    end
    -- Goods asked for by a lawful station must be clean; what a courier or a
    -- smuggler carries is what was handed over
    local clean = not ContractBoard.carries(contract.kind) and not Factions.isPirate(dock.faction)
    local have = onHand(dock, contract.itemId, clean, game.simTime or 0)
    if have < contract.units then return false, string.format("%d of %d on hand", have, contract.units) end
    return true
end

--- Hand a contract in: the goods go, the reward (and a courier's deposit)
--- comes, and standing with the station's owner.
---@return boolean, string|nil
---@param game Meridian
---@param dock StationDock|nil the station docked at
---@param contract Contract
function ContractBoard:deliver(game, dock, contract)
    local ok, why = self:canDeliver(game, dock, contract)
    if not ok or not dock then return false, why or "dock to hand it in" end
    local itemId, units = contract.itemId, contract.units
    if itemId and units then
        -- From the hold, then the hangar here; for a lawful station only the
        -- clean units of each (a store gives its clean ones first)
        local clean = not ContractBoard.carries(contract.kind) and not Factions.isPirate(dock.faction)
        local now = game.simTime or 0
        local need = units
        local _, hangar = onHand(dock, itemId)
        for _, store in ipairs({ PlayerCargo:get(), hangar or false }) do
            if store and need > 0 then
                local can = store:count(itemId) - (clean and store:hotCount(itemId, now) or 0)
                need = need - store:remove(itemId, math.min(need, can))
            end
        end
        -- What was asked for here goes on the station's shelves (and into the
        -- ship it is rebuilding, a hideout's pirates included): it is what the
        -- station wanted
        if contract.gateTo then
            -- Gatefire for a gate goes into its tank
            local here = contract.issuerSystem or game.currentSystemId or 1
            Gatefire.set(here, contract.gateTo, Gatefire.fuel(here, contract.gateTo) + units)
        elseif not ContractBoard.carries(contract.kind) and not dock.outpost
            and dock.entity and dock.entity:isValid() then
            require("Modules.Economy.Systems.StationTradeSystem"):deliver(dock.entity, itemId, units)
        end
    end
    PlayerWallet:add(contract.reward + (contract.collateral or 0),
        string.format("%s contract", KIND_NAMES[contract.kind]))
    -- A smuggler works for the pirates who hired them, not the receiving station
    self:finish(contract, true, contract.kind == "smuggle" and contract.issuerFaction or dock.faction, game)
    return true
end

--- Record salvage progress at a site for any active Salvage Lead contract.
---@param game Meridian|nil
---@param site SalvageSite
---@param amount integer|nil
function ContractBoard:onSalvageProgress(game, site, amount)
    if not site then return end
    for _, k in ipairs(self.contracts) do
        if k.kind == "salvage" and k.siteSystem == site.systemId and k.siteId == site.id then
            local prev = k.progress or 0
            local goal = k.goal or 1
            k.progress = math.min(goal, prev + (amount or 1))
            if site.cleared then k.progress = goal end
            if k.progress >= goal then k.ready = true end
            if prev < goal and k.progress >= goal and game then
                FeedbackCue.emit("salvage_lead_complete")
                game:notify(string.format("Salvage Lead complete! Return to %s to claim %s.",
                    k.issuerLabel or "station", PlayerWallet.format(k.reward or 0)), { 0.45, 0.98, 0.65 })
            end
        end
    end
end

--- Record an active discovery in `systemId` for any active multi-system Survey expedition contract.
--- Each target system requires `target.required` newly logged resources, anomalies, or salvage sites.
---@param game Meridian|nil
---@param systemId integer
function ContractBoard:onSystemSurveyed(game, systemId)
    if not systemId then return end
    local total = surveyDiscoveryCount(systemId)
    for _, k in ipairs(self.contracts) do
        if k.kind == "survey" and type(k.surveySystems) == "table" and not k.ready then
            local defaultReq = math.max(1, k.minScans or 1)
            local completedTarget = false
            local progressNoticeName = nil
            local progressCur, progressReq = 0, defaultReq
            local done = 0
            for _, target in ipairs(k.surveySystems) do
                if target.id == systemId and not target.visited then
                    local req = target.required ~= nil and math.max(0, target.required) or defaultReq
                    local base = target.baseline or 0
                    local count = math.max(0, total - base)
                    local prev = target.discoveries or 0
                    target.discoveries = math.min(req, count)
                    if count >= req then
                        target.visited = true
                        completedTarget = true
                    elseif target.discoveries > prev then
                        progressNoticeName = target.name
                        progressCur, progressReq = target.discoveries, req
                    end
                end
                if target.visited then done = done + 1 end
            end
            if completedTarget then
                local goal = k.goal or #k.surveySystems
                k.progress = math.min(goal, done)
                if k.progress >= goal then
                    k.ready = true
                    k.expiresAt = nil
                    if game and game.notify then
                        game:notify(string.format("Survey expedition complete! Return to %s to claim %s.",
                            k.issuerLabel or "station", PlayerWallet.format(k.reward or 0)), { 0.45, 0.98, 0.65 })
                    end
                elseif game and game.notify then
                    game:notify(string.format("Survey telemetry logged (%d/%s).", k.progress, Copy.plural(goal, "system")),
                        { 0.40, 0.88, 0.96 })
                end
            elseif progressNoticeName and game and game.notify then
                game:notify(string.format("Survey progress in %s: %d/%s logged.",
                    progressNoticeName, progressCur, Copy.plural(progressReq, "discovery", "discoveries")),
                    { 0.40, 0.88, 0.96 })
            end
        end
    end
end

--- A hostile pirate was destroyed by the player: advance active military
--- suppression contracts issued in this system.
---@param game Meridian|nil
---@param _record NpcRecord|nil
function ContractBoard:onPirateKilled(game, _record)
    local sysId = game and game.currentSystemId
    if not sysId then return end
    for _, k in ipairs(self.contracts) do
        if k.kind == "suppress" and not k.ready and k.issuerSystem == sysId then
            local goal = math.max(1, k.goal or 1)
            k.progress = math.min(goal, (k.progress or 0) + 1)
            if k.progress >= goal then
                self:complete(k)
                if game and game.notify then
                    game:notify(string.format("Suppression complete (%d/%d): return to %s for %s.",
                        k.progress, goal, k.issuerLabel or "station", PlayerWallet.format(k.reward)),
                        { 0.45, 0.95, 0.60 })
                end
            elseif game and game.logMessage then
                game:logMessage(string.format("Suppression progress: %d/%d hostiles cleared.", k.progress, goal),
                    { 1.0, 0.72, 0.35 })
            end
        end
    end
end

--- A contract over: off the list; done well, standing and merit
--- (FactionRanks) with the issuer.
--- An escort over (done, failed or void): its trader goes back to being an
--- ordinary trader in the view and the overview, not one still to escort.
---@param k Contract
function ContractBoard.releaseConvoy(k)
    local r = k.kind == "escort" and k.record
    if not r then return end
    -- No longer escorted: just its name, in its faction's colour
    r.label = k.convoy and string.format("'%s'", k.convoy) or r.plainLabel or "Trader"
    if r.convoy then r.convoy.contract = nil end
    if r.labelEntry then
        r.labelEntry.label = r.label
        local cr, cg, cb = require("Modules.NPC.Factions").color(r.faction)
        r.labelEntry.color = { cr, cg, cb }
    end
end

--- A contract whose work is done out there (an escort arrived, a mark
--- destroyed): it waits, with no clock, to be handed in at the station that
--- issued it.
---@param k Contract
function ContractBoard:complete(k)
    k.ready = true
    k.over = true
    k.expiresAt = nil
    ContractBoard.releaseConvoy(k)
    k.record = nil
end

---@param contract Contract
---@param success boolean
---@param faction string|nil who it was done for (default the issuer)
---@param game Meridian|nil optional game reference for ProfessionTracks rank-up alerts
function ContractBoard:finish(contract, success, faction, game)
    for i, k in ipairs(self.contracts) do
        if k == contract then table.remove(self.contracts, i) break end
    end
    ContractBoard.releaseConvoy(contract)
    if success then
        require("Modules.NPC.Influence").contract(contract)
        self.completed = self.completed + 1
        require("Modules.Progression.Academy"):note(contract.kind)
        FeedbackCue.emit("contract_complete")
        ShipVoice.play("contract_complete", { skipCue = true })
        local trackId, xpAmount = ContractBoard.xpReward(contract)
        if trackId and xpAmount > 0 then
            require("Modules.Progression.ProfessionTracks"):addXp(trackId, xpAmount, game)
        end
        faction = faction or contract.issuerFaction
        if faction then
            local standingGain = contract.standing
                or (Factions.isPirate(faction) and Config.game.hideouts.standing or cfg().standing)
            Reputation:modify(faction, standingGain)
            if Factions.isPirate(faction) then
                require("Modules.NPC.Infamy"):job()
            elseif Factions.isLawful(faction) then
                require("Modules.NPC.Renown"):job()
            end
            local FactionRanks = require("Modules.NPC.FactionRanks")
            FactionRanks:contractDone(faction, contract.kind)
            local bonusMerit = contract.meritBonus or 0
            if bonusMerit > 0 then
                FactionRanks:addMerit(faction, bonusMerit)
            end
        end
    end
end

------------------------------------------------------------------------------
-- Each step: deadlines

--- Returns what to tell the player: { text, color } each.
---@param game Meridian
---@param _dt number
---@return ContractMessage[]
function ContractBoard:update(game, _dt)
    ---@type ContractMessage[]
    local out = {}
    local now = game.simTime or 0
    for i = #self.contracts, 1, -1 do
        local k = self.contracts[i]
        -- One that is done has no clock: it waits for the hand-in
        local left = k.ready and math.huge or ((k.expiresAt or now) - now)
        if left <= 0 then
            table.remove(self.contracts, i)
            local itemId = k.itemId
            if ContractBoard.carries(k.kind) and itemId then
                -- The cargo is no longer theirs to deliver (check hold and station hangars)
                local need = k.units or 0
                local hold = PlayerCargo:get()
                need = need - hold:remove(itemId, need)
                if need > 0 then
                    for _, rec in pairs(PlayerFactories.stations or {}) do
                        if rec.hangar then
                            need = need - rec.hangar:remove(itemId, need)
                            if need <= 0 then break end
                        end
                    end
                end
                out[#out + 1] = { text = string.format("%s contract to %s failed: the deposit of %s is forfeit.",
                    KIND_NAMES[k.kind], k.destLabel or "?", PlayerWallet.format(k.collateral or 0)), color = { 1.0, 0.45, 0.35 } }
            elseif ContractBoard.isMark(k.kind) then
                out[#out + 1] = { text = string.format("%s on '%s' ran out of time.", KIND_NAMES[k.kind], k.markName or "?"),
                    color = { 1.0, 0.45, 0.35 } }
            elseif k.kind == "escort" then
                out[#out + 1] = { text = string.format("Escort of '%s' ran out of time.", k.convoy or "?"),
                    color = { 1.0, 0.45, 0.35 } }
                if k.record and k.record.convoy then k.record.convoy.abandoned = true end
                ContractBoard.releaseConvoy(k)
            else
                out[#out + 1] = { text = string.format("%s contract at %s lapsed.", KIND_NAMES[k.kind], k.issuerLabel or "?"),
                    color = { 0.75, 0.75, 0.75 } }
            end
        elseif left <= 90 and not k.warned then
            k.warned = true
            out[#out + 1] = { text = string.format("%s contract: %s left.", KIND_NAMES[k.kind], Copy.plural(math.floor(left), "second")),
                color = { 1.0, 0.75, 0.35 } }
        end
    end
    return out
end

--- Arriving in a system: a courier bound for a station that turned out not
--- to exist here (provisional) may be handed in at any station of it.
---@param game Meridian
function ContractBoard:enterSystem(game)
    ---@type table<string, boolean>
    local keys = {}
    for _, d in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
        if d.key then keys[d.key] = true end
    end
    for _, k in ipairs(self.contracts) do
        if ContractBoard.carries(k.kind) and k.destSystem == game.currentSystemId and not keys[k.destKey] then
            k.destMissing = true
        end
        if k.kind == "courier" and not k.ready and not k.interceptorSpawned then
            local chance = tonumber(k.interceptorChance) or 0
            if chance > 0 and k.destSystem == game.currentSystemId
                and game.spawnCourierInterceptors and random():getUniform() < chance then
                k.interceptorSpawned = true
                game:spawnCourierInterceptors(k)
            end
        end
    end
end

--- Leaving a system: an escort under way there fails (its trader goes
--- with the scene).
---@return ContractMessage[] messages
---@param _game Meridian
function ContractBoard:leaveSystem(_game)
    ---@type ContractMessage[]
    local out = {}
    for i = #self.contracts, 1, -1 do
        local k = self.contracts[i]
        if ofTheSystem(k.kind) and not k.ready then
            table.remove(self.contracts, i)
            ContractBoard.releaseConvoy(k)
            out[#out + 1] = { text = k.kind == "escort"
                and string.format("You left '%s' behind: the escort contract is void.", k.convoy or "?")
                or string.format("You left the system: the %s on '%s' is off.", KIND_NAMES[k.kind]:lower(), k.markName or "?"),
                color = { 1.0, 0.45, 0.35 } }
        end
    end
    return out
end

------------------------------------------------------------------------------
-- Saving (escorts are the system's, and not kept)

---@return ContractBoardSave
function ContractBoard:snapshot()
    local out = {}
    for _, k in ipairs(self.contracts) do
        if not ofTheSystem(k.kind) or k.ready then
            ---@type ContractSurveyTarget[]|nil
            local surveyCopy = nil
            if type(k.surveySystems) == "table" then
                surveyCopy = {}
                for _, t in ipairs(k.surveySystems) do
                    surveyCopy[#surveyCopy + 1] = {
                        id = t.id,
                        name = t.name,
                        visited = t.visited == true,
                        required = t.required,
                        discoveries = t.discoveries,
                        baseline = t.baseline,
                    }
                end
            end
            out[#out + 1] = { ---@type Contract
                ready = k.ready, convoy = k.convoy, markName = k.markName, progress = k.progress, goal = k.goal,
                id = k.id, kind = k.kind, itemId = k.itemId, units = k.units, reward = k.reward, gateTo = k.gateTo,
                tier = k.tier or 1, tierName = k.tierName, standing = k.standing, meritBonus = k.meritBonus,
                briefing = k.briefing, surveySystems = surveyCopy, minScans = k.minScans,
                scanCadenceMult = k.scanCadenceMult, scanRangeMult = k.scanRangeMult,
                interceptorChance = k.interceptorChance, interceptorSpawned = k.interceptorSpawned,
                xpTrack = k.xpTrack, xpReward = k.xpReward,
                collateral = k.collateral, expiresAt = k.expiresAt, rare = k.rare, title = k.title,
                issuerKey = k.issuerKey, issuerLabel = k.issuerLabel, issuerSystem = k.issuerSystem,
                issuerFaction = k.issuerFaction, destKey = k.destKey, destLabel = k.destLabel,
                destSystem = k.destSystem, jumps = k.jumps,
                siteId = k.siteId, siteSystem = k.siteSystem, siteName = k.siteName, siteArchetype = k.siteArchetype,
                siteTier = k.siteTier, defenders = k.defenders,
            }
        end
    end
    return { contracts = out, nextId = self.nextId, completed = self.completed }
end

---@param state ContractBoardSave
function ContractBoard:restore(state)
    self:reset()
    self.nextId = math.floor(tonumber(state.nextId) or 1)
    self.completed = math.floor(tonumber(state.completed) or 0)
    ---@param v number|string|nil
    ---@return integer|nil
    local function int(v)
        local n = tonumber(v)
        return n and math.floor(n)
    end
    for _, k in ipairs(state.contracts) do
        local tierIdx = int(k.tier) or 1
        local tierCfg = ContractBoard.tier(tierIdx)
        local minScans = k.kind == "survey"
            and math.max(1, int(k.minScans) or (tierCfg.surveyMinScans or 1))
            or nil
        ---@type ContractSurveyTarget[]|nil
        local surveySystems = nil
        if type(k.surveySystems) == "table" then
            surveySystems = {}
            for _, t in ipairs(k.surveySystems) do
                local parsedReq = int(t.required)
                local req = parsedReq ~= nil and math.max(0, parsedReq) or math.max(1, minScans or 1)
                local visited = t.visited == true
                local disc = int(t.discoveries)
                if disc == nil then disc = visited and req or 0 end
                surveySystems[#surveySystems + 1] = {
                    id = int(t.id) or 1,
                    name = t.name or "?",
                    visited = visited,
                    required = req,
                    discoveries = math.max(0, math.min(req, disc)),
                    baseline = math.max(0, int(t.baseline) or 0),
                }
            end
        end
        local restored = {
            id = int(k.id), kind = k.kind, itemId = int(k.itemId), units = int(k.units), gateTo = int(k.gateTo),
            reward = tonumber(k.reward) or 0, collateral = tonumber(k.collateral), expiresAt = tonumber(k.expiresAt),
            tier = tierIdx, tierName = k.tierName or tierCfg.name or "Local",
            standing = tonumber(k.standing) or tierCfg.standing,
            meritBonus = int(k.meritBonus) or tierCfg.meritBonus or 0,
            briefing = k.briefing,
            surveySystems = surveySystems,
            minScans = minScans,
            scanCadenceMult = tonumber(k.scanCadenceMult) or (k.kind == "smuggle" and (tierCfg.scanCadenceMult or 1.0) or nil),
            scanRangeMult = tonumber(k.scanRangeMult) or (k.kind == "smuggle" and (tierCfg.scanRangeMult or 1.0) or nil),
            interceptorChance = tonumber(k.interceptorChance) or (k.kind == "courier" and (tierCfg.courierInterceptorChance or 0) or nil),
            interceptorRoles = k.kind == "courier" and tierCfg.courierInterceptorRoles or nil,
            interceptorSpawned = k.interceptorSpawned == true or nil,
            xpTrack = k.xpTrack,
            xpReward = int(k.xpReward),
            rare = k.rare, title = k.title or "", issuerKey = k.issuerKey, issuerLabel = k.issuerLabel,
            issuerSystem = int(k.issuerSystem) or 1, issuerFaction = k.issuerFaction, destKey = k.destKey,
            destLabel = k.destLabel, destSystem = int(k.destSystem), jumps = int(k.jumps),
            ready = k.ready == true or nil, over = k.ready == true or nil, convoy = k.convoy, markName = k.markName,
            progress = int(k.progress), goal = int(k.goal),
            siteId = int(k.siteId), siteSystem = int(k.siteSystem), siteName = k.siteName, siteArchetype = k.siteArchetype,
            siteTier = int(k.siteTier),
            defenders = int(k.defenders) or (k.kind == "salvage" and (tierCfg.salvageDefenders or 0) or nil),
            defenderRoles = k.kind == "salvage" and tierCfg.salvageDefenderRoles or nil,
        }
        if not restored.xpTrack or not restored.xpReward then
            local trackId, xpAmount = ContractBoard.xpReward(restored)
            restored.xpTrack = restored.xpTrack or trackId
            restored.xpReward = restored.xpReward or xpAmount
        end
        self.contracts[#self.contracts + 1] = restored
    end
end

return ContractBoard
