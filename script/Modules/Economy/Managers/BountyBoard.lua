local Factions = require("Modules.NPC.Factions")
local Comms = require("Modules.NPC.Comms")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Reputation = require("Modules.NPC.Reputation")
local Copy = require("Shared.Copy")

--- Bounty contracts (Config.game.bounties).
---
--- The board: a station posts named pirates, each of a difficulty (a tier,
--- Petty to Kingpin, by the system's hostility), with where it lurks. Taking
--- one on builds the target there (Meridian:spawnBountyTarget): a
--- ship of its tier, tougher and bigger up the list, with escorts. It is
--- tracked in gold on the maps, at the screen edge and on the HUD's guides.
---
--- The kill (the player's, or their own ships'): a voucher, worth the
--- tier's bundle -- credits, standing with security, commendations -- cashed
--- on docking at any station that is not a pirate's, lost if the ship is.
--- The wreck drops prizes (Mk II fittings) as well as its loot.
---
--- Nemeses: a target that gets away (it runs for a gate when badly hurt) or
--- kills the player comes back a tier up, posted again on some board or
--- hunting the player. Vouchers cashed earn renown (Renown.lua), which
--- makes the pirates come for the player once it is high enough
--- (Meridian:updateRevenge).
---
--- Offers and contracts are the system's (a jump ends them); vouchers,
--- commendations and nemeses are the player's, and saved.
--- Where a contract's target was last seen in the player's system
--- (Meridian:bountyLead): its search area grows with its age.
---@class BountyLead
---@field x number
---@field y number
---@field z number
---@field systemId integer
---@field t number sim time of the sighting
---@field source string who saw it, short ("patrol report", "near Ostrava Hub"...)

--- A target that got away (or killed the player), remembered a tier up.
---@class BountyNemesis
---@field callsign string
---@field tier integer
---@field escapes integer
---@field wins integer
---@field posted boolean|nil on the board this system visit

--- A bounty on the board, and the same record once taken (a contract).
---@class BountyContract
---@field tier integer
---@field tierName string
---@field callsign string
---@field kind string "Pirate", "Pirate scout", "Nemesis" or "Hunter"
---@field reward number
---@field systemId integer|nil where it lurks
---@field systemName string|nil
---@field spot { x: number, y: number, z: number }|nil where it waits (nil: placed on arrival)
---@field area string|nil said on the board: where it is
---@field nemesis BountyNemesis|nil
---@field postedAt number|nil
---@field homeId integer|nil the system it was taken in
---@field arrivedFrom integer|nil the system it fled from
---@field expiresAt number|nil
---@field wanderTimer number|nil
---@field hull number|nil 0..1 as it was last seen
---@field record NpcRecord|nil its ship, while in the player's system
---@field revenge boolean|nil a revenge leader tracked off the board
---@field warned boolean|nil
---@field lead BountyLead|nil where it was last seen (Meridian:updateBountyLeads)
---@field leadRefreshedAt number|nil
---@field sighting BountySighting|nil how the sensors have it now, for the tracker
---@field shownOffset NpcPoint|nil where the sensors put it, from where it is
---@field clanFaction string|nil pirate clan faction id (Factions.here)
---@field clanName string|nil pirate clan display name
---@field offense string|nil deterministic crime summary from comms.toml
---@field tauntKey string|nil deterministic taunt seed key
---@field nemesisRemark string|nil deterministic nemesis remark when nemesis is present
---@field warState string|nil active border-war tag when posted ("raided"|"captured"|"contested"|"atWar")

--- How a bounty target shows to the sensors now.
---@class BountySighting
---@field kind "identified"|"signal"|"lead"
---@field strength string|nil a signal's
---@field age number|nil a lead's, seconds
---@field source string|nil a lead's

--- A bounty contract as saved: its nemesis by callsign.
---@class BountyContractSave
---@field callsign string
---@field tier integer
---@field kind string
---@field reward number
---@field systemId integer|nil
---@field systemName string|nil
---@field homeId integer|nil
---@field arrivedFrom integer|nil
---@field expiresAt number|nil
---@field hull number|nil
---@field spot { x: number, y: number, z: number }|nil
---@field nemesis string|nil

---@class BountyBoardSave
---@field vouchers BountyVoucher[]
---@field commendations integer
---@field kills integer
---@field nemeses BountyNemesis[]
---@field contracts BountyContractSave[]

---@class BountyVoucher
---@field callsign string
---@field tier integer
---@field credits integer
---@field standing number
---@field commendations integer

---@class BountyPaid
---@field count integer
---@field credits integer
---@field standing number
---@field commendations integer
---@field xp integer|nil

---@class BountyMessage
---@field text string
---@field color number[]
---@field quiet boolean|nil log only

---@class BountyBoard
---@field drawnSystem integer|nil
---@field checkedAt number|nil
local BountyBoard = {
    ---@type BountyContract[]
    offers = {},
    ---@type BountyContract[]
    contracts = {},
    -- The player's (saved)
    ---@type BountyVoucher[]
    vouchers = {},
    commendations = 0,
    kills = 0,
    ---@type table<string, BountyNemesis> callsign -> nemesis
    nemeses = {},
    refillAt = 0,        -- sim time before which an emptied slot is not refilled
}

-- Callsign words: an adjective and an animal, tool or omen. Big pools, and a
-- new callsign avoids words a live one already uses (see newCallsign).
local ADJECTIVES = {
    "Grim", "Rusty", "Silent", "Crooked", "Black", "Hollow", "Red", "Lucky",
    "Ragged", "Cold", "Sly", "Mad", "Iron", "Pale", "Wicked", "Lame",
    "Ashen", "Bitter", "Bleak", "Blind", "Bloody", "Brazen", "Broken", "Burnt",
    "Cinder", "Cracked", "Cruel", "Cursed", "Dead", "Dire", "Dusty", "Feral",
    "Fickle", "Gaunt", "Gilded", "Greasy", "Grey", "Hungry", "Jagged", "Lean",
    "Limping", "Lonely", "Mangy", "Mean", "Murky", "Nasty", "Old", "One-Eyed",
    "Patchy", "Restless", "Rotten", "Salty", "Savage", "Scarred", "Shabby", "Sharp",
    "Smiling", "Sour", "Starved", "Stray", "Sullen", "Tarnished", "Twitchy", "Vile",
}
local NOUNS = {
    "Kestrel", "Jackal", "Magpie", "Viper", "Hound", "Crow", "Moth", "Lamprey",
    "Shrike", "Weasel", "Gull", "Stoat", "Pike", "Wasp", "Rook", "Eel",
    "Adder", "Badger", "Barracuda", "Buzzard", "Cobra", "Cormorant", "Coyote", "Cutlass",
    "Dingo", "Ferret", "Gannet", "Gar", "Grackle", "Hatchet", "Hornet", "Hyena",
    "Jay", "Krait", "Lynx", "Mako", "Marten", "Mink", "Mongrel", "Mosquito",
    "Nettle", "Ocelot", "Piranha", "Polecat", "Raptor", "Ratchet", "Raven", "Scorpion",
    "Shiv", "Skua", "Spider", "Starling", "Stingray", "Tick", "Toad", "Vulture",
    "Wolverine", "Wraith", "Wrench", "Barb", "Cleaver", "Grub", "Leech", "Locust",
}

--- The tiers' colours, Petty (dim) to Dreadnought (mythic)
local TIER_COLORS = {
    { 0.70, 0.74, 0.80 }, { 0.55, 0.85, 0.55 }, { 0.40, 0.75, 1.00 },
    { 1.00, 0.80, 0.30 }, { 1.00, 0.50, 0.25 }, { 1.00, 0.30, 0.45 },
    { 0.88, 0.25, 0.95 },
}

---@class BountyTierConfig
---@field name string
---@field role string|nil
---@field escorts integer|nil
---@field escortRoles string[]|nil
---@field escortRole string|nil
---@field credits integer
---@field standing number
---@field commendations integer
---@field xp integer|nil
---@field prize number|nil
---@field weaponShare number|nil
---@field sizeClass string|nil
---@field armor number|nil
---@field offenseTier number|nil
---@field flee number|nil
---@field scale number|nil
---@field health number|nil
---@field shield number|nil

---@class BountyBoardConfig
---@field maxOffers integer
---@field maxContracts integer
---@field refillDelay number
---@field refresh? number
---@field chaseBonus number
---@field range integer
---@field postRange integer
---@field postHereChance number
---@field warnAt number
---@field nemesisPostChance number
---@field time { base: number, perTier: number }
---@field wander { interval: number, chance: number }
---@field requisitionPrice table<string, integer>
---@field revenge { minHostility: integer, interval: { min: number, max: number }, distance: number }
---@field tiersByHostility table<integer, integer[]>
---@field tiers BountyTierConfig[]

---@return BountyBoardConfig
local function cfg()
    return Config.game.bounties --[[@as BountyBoardConfig]]
end

--- A tier's settings by index (1 Petty .. 7 Dreadnought)
---@param index integer
---@return BountyTierConfig
function BountyBoard.tier(index)
    ---@type BountyTierConfig[]
    local tiers = cfg().tiers
    return tiers[math.max(1, math.min(#tiers, index or 1))]
end

--- The ship archetype / hull class label for a bounty tier (e.g. "Pirate cruiser").
---@param index integer
---@return string
function BountyBoard.shipClass(index)
    local t = BountyBoard.tier(index)
    local rolesMap = Config.game.npc.roles --[[@as table<string, { label?: string }>]]
    local role = t and t.role and rolesMap[t.role]
    if role and role.label then return role.label end
    return t and t.role == "pirateScout" and "Pirate scout" or "Pirate"
end

--- Readable summary of a bounty tier's escort composition (e.g. "5 (2 Pirate cruiser, 3 Pirate destroyer)").
---@param index integer
---@return string
function BountyBoard.escortSummary(index)
    local t = BountyBoard.tier(index)
    local count = t and t.escorts or 0
    if count <= 0 then return "none" end
    local roles = t.escortRoles
    local rolesMap = Config.game.npc.roles --[[@as table<string, { label?: string }>]]
    ---@type table<string, integer>
    local counts = {}
    ---@type string[]
    local order = {}
    for i = 1, count do
        local rName = (roles and roles[i]) or (roles and roles[#roles]) or t.escortRole or "pirate"
        local role = rolesMap[rName]
        local label = role and role.label or rName
        if not counts[label] then
            counts[label] = 0
            order[#order + 1] = label
        end
        counts[label] = counts[label] + 1
    end
    ---@type string[]
    local parts = {}
    for _, label in ipairs(order) do
        parts[#parts + 1] = string.format("%d %s", counts[label], label)
    end
    if #parts == 1 then return parts[1] end
    return string.format("%d (%s)", count, table.concat(parts, ", "))
end

--- A tier's colour {r, g, b}
---@param index integer|nil
---@return number[]
function BountyBoard.tierColor(index)
    return TIER_COLORS[math.max(1, math.min(#TIER_COLORS, index or 1))]
end

---@type RNG|nil
local rng = nil
---@return RNG
local function random()
    rng = rng or RNG.FromTime()
    return rng
end

--- A new callsign (not one in use)
---@param self BountyBoard
---@return string
local function newCallsign(self)
    -- The callsigns in use, and every word in them
    ---@type table<string, boolean>, table<string, boolean>
    local inUse, words = {}, {}
    ---@param name string|nil
    local function note(name)
        if not name then return end
        inUse[name] = true
        for w in name:gmatch("%S+") do words[w] = true end
    end
    for name in pairs(self.nemeses) do note(name) end
    for _, o in ipairs(self.offers) do note(o.callsign) end
    for _, c in ipairs(self.contracts) do note(c.callsign) end

    local function draw()
        return ADJECTIVES[random():getInt(1, #ADJECTIVES)] .. " " .. NOUNS[random():getInt(1, #NOUNS)]
    end
    -- First: no word shared with a live callsign; then: only not the same name
    for _ = 1, 40 do
        local name = draw()
        local a, n = name:match("^(%S+) (%S+)$")
        if not (words[a] or words[n]) then return name end
    end
    for _ = 1, 20 do
        local name = draw()
        if not inUse[name] then return name end
    end
    return draw()
end

--- A callsign for a new named pirate (a revenge hunter's).
---@return string
function BountyBoard:newCallsign()
    return newCallsign(self)
end

--- A new game: nothing posted, nothing owed, no one remembering.
function BountyBoard:reset()
    self:resetSystem()
    self.contracts = {}
    self.vouchers = {}
    self.commendations = 0
    self.kills = 0
    self.nemeses = {}
    self.refillAt = 0
end

--- A jump: the board is the system's (the contracts are the player's, and
--- go on: `leaveSystem`).
function BountyBoard:resetSystem()
    self.offers = {}
    self.drawnSystem = nil
    self.checkedAt = nil
end

------------------------------------------------------------------------------
-- Systems and jumps

--- Cached single-source shortest-path hop counts keyed weakly by galaxy table
--- so replaced galaxies are garbage-collected without leaking memory.
---@type table<Galaxy, table<integer, table<integer, integer>>>
local jumpDistCache = setmetatable({}, { __mode = "k" })

--- Single-source shortest-path hop counts from `from` to every reachable
--- system in `galaxy` (cached per `(galaxy, from)`).
---@param galaxy Galaxy|nil
---@param from integer|nil
---@return table<integer, integer>|nil
function BountyBoard.jumpsFrom(galaxy, from)
    if not galaxy or not from then return nil end
    local byGalaxy = jumpDistCache[galaxy]
    if not byGalaxy then
        byGalaxy = {}
        jumpDistCache[galaxy] = byGalaxy
    end
    local dist = byGalaxy[from]
    if dist then return dist end

    ---@type table<integer, integer>
    dist = { [from] = 0 }
    local systems = galaxy.systems
    local links = galaxy.links
    if systems and links then
        ---@type integer[]
        local queue = { from }
        local head, tail = 1, 1
        while head <= tail do
            local id = queue[head]
            head = head + 1
            local nextHops = dist[id] + 1
            local system = systems[id]
            local sysLinks = system and system.links
            if sysLinks then
                for i = 1, #sysLinks do
                    local link = links[sysLinks[i]]
                    if link then
                        local other = link.a == id and link.b or link.a
                        if dist[other] == nil then
                            dist[other] = nextHops
                            tail = tail + 1
                            queue[tail] = other
                        end
                    end
                end
            end
        end
    end
    byGalaxy[from] = dist
    return dist
end

--- How many jumps between two systems through the gate network (nil when
--- unreachable).
---@param galaxy Galaxy|nil
---@param a integer
---@param b integer
---@return integer|nil
function BountyBoard.jumpsBetween(galaxy, a, b)
    if not galaxy or not a or not b then return nil end
    if a == b then return 0 end
    local dist = BountyBoard.jumpsFrom(galaxy, a)
    return dist and dist[b] or nil
end

--- The systems next to one.
---@return integer[]
---@param galaxy Galaxy|nil
---@param id integer the system
function BountyBoard.neighbours(galaxy, id)
    ---@type integer[]
    local out = {}
    if not galaxy then return out end
    local system = galaxy.systems[id]
    for _, linkId in ipairs(system and system.links or {}) do
        local link = galaxy.links[linkId]
        out[#out + 1] = link.a == id and link.b or link.a
    end
    return out
end

--- The systems within `range` jumps of one (itself included).
---@return integer[]
---@param galaxy Galaxy|nil
---@param id integer the system
---@param range integer jumps
function BountyBoard.within(galaxy, id, range)
    ---@type integer[]
    local out = {}
    if not galaxy then return { id } end
    local dist = BountyBoard.jumpsFrom(galaxy, id)
    if not dist then return out end
    for other in pairs(galaxy.systems) do
        local j = dist[other]
        if j and j <= range then out[#out + 1] = other end
    end
    table.sort(out)
    return out
end

local DEFAULT_BOUNTY_XP = { 20, 35, 60, 95, 140, 200, 320 }

--- Combat profession XP awarded when cashing a voucher of `tierIndex`.
---@param tierIndex integer|nil
---@return integer
function BountyBoard.xpForTier(tierIndex)
    local idx = math.max(1, math.floor(tonumber(tierIndex) or 1))
    local t = BountyBoard.tier(idx)
    if t and type(t.xp) == "number" and t.xp > 0 then
        return math.floor(t.xp + 0.5)
    end
    return DEFAULT_BOUNTY_XP[math.min(idx, #DEFAULT_BOUNTY_XP)] or 20
end

---@class (exact) BountyWarContext
---@field tag "raided"|"captured"|"contested"|"peaceful"
---@field summary string
---@field atWar boolean
---@field minTierShift integer
---@field maxTierShift integer
---@field payoutMult number
---@field attackerName string|nil
---@field prevOwnerName string|nil

--- Query live border-war state for `systemId` to scale bounty tiers and payouts.
---@param systemId integer|nil
---@return BountyWarContext
local function warContextOf(systemId)
    ---@type BountyWarContext
    local ctx = {
        tag = "peaceful",
        summary = "stable",
        atWar = false,
        minTierShift = 0,
        maxTierShift = 0,
        payoutMult = 1.0,
    }
    if not systemId then return ctx end
    local okPol, Polities = pcall(require, "Modules.NPC.Polities")
    if not okPol or not Polities then return ctx end
    local owner = Polities.ownerOf and Polities:ownerOf(systemId) or nil
    if Polities.warStatus then
        local tag, summary = Polities:warStatus(systemId)
        if tag == "raided" or tag == "captured" or tag == "contested" or tag == "peaceful" then
            ctx.tag = tag
        end
        if type(summary) == "string" and #summary > 0 then
            ctx.summary = summary
        end
    end
    if Polities.recentRaid then
        local raid = Polities:recentRaid(systemId)
        if raid then
            local truced = owner and owner.id and raid.attacker and Polities.isTruce
                and Polities:isTruce(owner.id, raid.attacker)
            if not truced then
                ctx.attackerName = raid.attackerName
            end
        end
    end
    if Polities.recentCapture then
        local cap = Polities:recentCapture(systemId)
        if cap then
            ctx.prevOwnerName = cap.prevOwnerName
        end
    end
    if owner and owner.id and Polities.isAtWar and type(Polities.list) == "table" then
        for _, other in ipairs(Polities.list) do
            if other and other.id and other.id ~= owner.id
                and other.kind == owner.kind
                and Polities:isAtWar(owner.id, other.id)
            then
                ctx.atWar = true
                break
            end
        end
        if not ctx.atWar and Polities.galaxy and Polities.galaxy.systems and Polities.galaxy.links then
            local sys = Polities.galaxy.systems[systemId]
            for _, linkId in ipairs(sys and sys.links or {}) do
                local link = Polities.galaxy.links[linkId]
                local nbId = link and (link.a == systemId and link.b or (link.b == systemId and link.a or nil)) or nil
                local nbOwner = nbId and Polities:ownerOf(nbId) or nil
                if nbOwner and nbOwner.id and nbOwner.id ~= owner.id and Polities:isAtWar(owner.id, nbOwner.id) then
                    ctx.atWar = true
                    break
                end
            end
        end
    end
    if ctx.tag == "raided" then
        ctx.minTierShift = 1
        ctx.maxTierShift = 1
        ctx.payoutMult = 1.25
    elseif ctx.tag == "captured" then
        ctx.minTierShift = 1
        ctx.maxTierShift = 1
        ctx.payoutMult = 1.20
    elseif ctx.tag == "contested" or ctx.atWar then
        ctx.minTierShift = 0
        ctx.maxTierShift = 1
        ctx.payoutMult = 1.12
    end
    return ctx
end

---@param game Meridian
---@param id integer the system
---@return string
local function systemName(game, id)
    local system = game.galaxy and game.galaxy.systems[id]
    return system and system.name or "?"
end
BountyBoard.systemName = systemName

------------------------------------------------------------------------------
-- The board

--- Whether a posted offer still stands: not older than `refresh`, and its
--- nemesis (if one) still about.
---@param game Meridian
---@param offer BountyContract
---@return boolean
function BountyBoard:offerValid(game, offer)
    local now = game.simTime or 0
    if now - (offer.postedAt or now) > (cfg().refresh or 300) then return false end
    if offer.nemesis and self.nemeses[offer.callsign] ~= offer.nemesis then return false end
    return true
end

--- How often the board looks over its offers, seconds.
local CHECK_EVERY = 5

--- Take the offers that no longer stand off the board (a nemesis taken off
--- may be posted again), then bring it up to `maxOffers`: a nemesis now and
--- then, the rest new targets of the tiers this system posts. Returns how
--- many went.
---@param game Meridian
---@return integer
function BountyBoard:prune(game)
    local gone = 0
    for i = #self.offers, 1, -1 do
        local o = self.offers[i]
        if not self:offerValid(game, o) then
            if o.nemesis then o.nemesis.posted = nil end
            table.remove(self.offers, i)
            gone = gone + 1
        end
    end
    self.checkedAt = game.simTime or 0
    local c = cfg()
    local here = game.currentSystemId or 1
    -- Just after an accept the board stays short: no rerolling for a
    -- better target
    if (game.simTime or 0) < self.refillAt then return gone end

    -- A nemesis, if one is not already posted or hunted here
    if #self.offers < c.maxOffers and random():getUniform() < (c.nemesisPostChance or 0.5) then
        for name, n in pairs(self.nemeses) do
            local busy = false
            for _, o in ipairs(self.offers) do if o.callsign == name then busy = true end end
            for _, k in ipairs(self.contracts) do if k.callsign == name then busy = true end end
            if not busy and not n.posted then
                if self:post(game, n.tier, name, n) then
                    n.posted = true -- once per system visit
                end
                break
            end
        end
    end
    -- The rest: here, or a system within reach of here, of the tiers that
    -- system posts
    local nearby = BountyBoard.within(game.galaxy, here, c.postRange or 0)
    ---@type integer[]
    local away = {}
    for _, id in ipairs(nearby) do if id ~= here then away[#away + 1] = id end end
    local tries = 0
    while #self.offers < c.maxOffers and tries < 10 do
        tries = tries + 1
        local where = here
        if #away > 0 and random():getUniform() > (c.postHereChance or 0.6) then
            where = away[random():getInt(1, #away)]
        end
        local system = game.galaxy and game.galaxy.systems[where]
        local hostility = system and system.hostility
        if where == here then
            local _, h = game:currentHostility()
            hostility = h
        end
        local range = c.tiersByHostility[hostility or 1] or { 1, 2 }
        local warCtx = warContextOf(where)
        local maxTier = #(c.tiers or {})
        if maxTier < 1 then maxTier = 7 end
        local lo = math.min(maxTier, math.max(1, (range[1] or 1) + warCtx.minTierShift))
        local hi = math.min(maxTier, math.max(lo, (range[2] or lo) + warCtx.maxTierShift))
        self:post(game, random():getInt(lo, hi), newCallsign(self), nil, where, warCtx)
    end
    return gone
end

--- Keep the board up: offers that no longer stand are replaced as they go.
---@param game Meridian
function BountyBoard:refresh(game)
    if not game.npcs or not game.npcs.places then return end
    local here = game.currentSystemId
    local now = game.simTime or 0
    if self.drawnSystem == here and self.checkedAt and (now - self.checkedAt) < CHECK_EVERY then return end
    self.drawnSystem = here
    self:prune(game)
end

--- The station's REFRESH: only the offers that no longer stand are replaced.
---@param game Meridian
---@return integer replaced
function BountyBoard:redraw(game)
    if not game.npcs or not game.npcs.places then return 0 end
    self.drawnSystem = game.currentSystemId
    return self:prune(game)
end

--- Attach deterministic clan affiliation, offense summary, taunt key, and
--- nemesis remark to a bounty offer or restored contract.
---@param game Meridian|nil
---@param offer BountyContract
---@return BountyContract
function BountyBoard.buildDossier(game, offer)
    if offer.offense and offer.clanName and offer.tauntKey
        and (not offer.nemesis or offer.nemesisRemark) then
        return offer
    end
    local dossier = Comms.bountyDossier(game, offer)
    offer.clanFaction = offer.clanFaction or dossier.clanFaction
    offer.clanName = offer.clanName or dossier.clanName
    offer.offense = offer.offense or dossier.offense
    offer.tauntKey = offer.tauntKey or dossier.tauntKey
    if offer.nemesis and not offer.nemesisRemark then
        offer.nemesisRemark = dossier.nemesisRemark
    end
    return offer
end

--- Put an offer up: where the target lurks (here, or another system: it is
--- placed there when the player arrives), its tier, its worth.
---@param where integer|nil the system (default here)
---@param warCtx BountyWarContext|nil optional war-front context for payout/state scaling
---@return BountyContract|nil offer
---@param game Meridian
---@param tierIndex integer
---@param callsign string
---@param nemesis BountyNemesis|nil
function BountyBoard:post(game, tierIndex, callsign, nemesis, where, warCtx)
    local here = assert(game.currentSystemId, "bounties are posted in a system")
    where = where or here
    ---@type { x: number, y: number, z: number }|nil
    local spot
    ---@type string|nil
    local area
    if where == here then
        spot = game.npcs:startingSpot("pirate")
        if not spot then return nil end
        area = game:areaOf(spot)
    else
        local jumps = BountyBoard.jumpsBetween(game.galaxy, here, where) or 0
        area = string.format("in %s, %d jump%s away", systemName(game, where), jumps, jumps == 1 and "" or "s")
    end
    local t = BountyBoard.tier(tierIndex)
    local payMult = (warCtx and warCtx.payoutMult) or 1.0
    local reward = t.credits
    if payMult > 1.0 then
        reward = math.max(t.credits, math.floor((t.credits * payMult) / 50 + 0.5) * 50)
    end
    local warState = nil
    if warCtx and (warCtx.tag ~= "peaceful" or warCtx.atWar) then
        warState = warCtx.tag ~= "peaceful" and warCtx.tag or "atWar"
    end
    ---@type BountyContract
    local offer = {
        tier = tierIndex,
        tierName = t.name,
        callsign = callsign,
        kind = nemesis and "Nemesis" or BountyBoard.shipClass(tierIndex),
        reward = reward,
        spot = spot,
        area = area,
        systemId = where,
        nemesis = nemesis,
        postedAt = game.simTime or 0,
        warState = warState,
    }
    BountyBoard.buildDossier(game, offer)
    if warCtx and warCtx.attackerName and offer.offense and not offer.offense:find(warCtx.attackerName, 1, true) then
        offer.offense = string.format("%s (War-front raider tied to %s)", offer.offense, warCtx.attackerName)
    end
    self.offers[#self.offers + 1] = offer
    return offer
end

--- Take an offer on: the target is built where it lurks.
---@param offer BountyContract
---@param game Meridian
---@return boolean, string|nil reason
function BountyBoard:accept(offer, game)
    if #self.contracts >= cfg().maxContracts then return false, "you have as many contracts as you can work" end
    for i, o in ipairs(self.offers) do
        if o == offer then
            local here = game and game.currentSystemId
            offer.systemId = offer.systemId or here
            offer.homeId = here
            offer.systemName = systemName(game, offer.systemId)
            local c = cfg()
            offer.expiresAt = (game.simTime or 0) + c.time.base + c.time.perTier * offer.tier
            offer.wanderTimer = c.wander.interval
            offer.hull = 1
            -- In this system: built now; elsewhere, when the player gets there
            if offer.systemId == here then
                local record = game:spawnBountyTarget(offer)
                if not record then return false, "the target could not be found" end
                offer.record = record
            end
            table.remove(self.offers, i)
            self.contracts[#self.contracts + 1] = offer
            self.refillAt = (game and game.simTime or 0) + c.refillDelay
            return true
        end
    end
    return false, "the offer is gone"
end

--- Arriving in a system: the targets of the contracts here are built,
--- where they were (or near the gate they came through), as hurt as they
--- were.
---@param game Meridian
function BountyBoard:enterSystem(game)
    local here = game.currentSystemId
    for _, c in ipairs(self.contracts) do
        if c.systemId == here and not c.record and not c.revenge then
            local spot = c.spot
            if not spot and c.arrivedFrom and game.gateWatch then
                -- Through the gate it fled by: waiting a little way out
                local JumpGateSystem = require("Modules.Navigation.Systems.JumpGateSystem")
                local gate = JumpGateSystem:gateTo(game.gateWatch, c.arrivedFrom)
                if gate then spot = game.npcs:near(gate.position, gate.radius * 6) end
            end
            c.spot = spot or game.npcs:startingSpot("pirate")
            if c.spot then
                c.record = game:spawnBountyTarget(c)
                if c.record and (c.hull or 1) < 1 then
                    local CoreComponents = require("Modules.Core.Components")
                    local health = c.record.entity:get(CoreComponents.Health)
                    if health then health:setCurrentHealth(health:getMaxHealth() * math.max(0.05, c.hull)) end
                end
            end
        end
    end
end

--- Leaving a system: each target here is remembered where it is and how
--- hurt (its ship goes with the scene). A revenge hunt ends.
---@param _game Meridian
function BountyBoard:leaveSystem(_game)
    local CoreComponents = require("Modules.Core.Components")
    for i = #self.contracts, 1, -1 do
        local c = self.contracts[i]
        local r = c.record
        if c.revenge then
            table.remove(self.contracts, i)
        elseif r and not r.dead and not r.removed and r.entity:isValid() then
            local p = r.body and r.body:getPos()
            if p then c.spot = { x = p.x, y = p.y, z = p.z } end
            local health = r.entity:get(CoreComponents.Health)
            if health and health:getMaxHealth() > 0 then c.hull = health:getCurrentHealth() / health:getMaxHealth() end
        end
        c.record = nil
    end
end

--- Each simulation step: contracts run out of time; targets the player is
--- not near may move on to a neighbouring system in range. Returns what to
--- tell the player: { text, color } each.
---@param game Meridian
---@param dt number
---@return BountyMessage[]
function BountyBoard:update(game, dt)
    ---@type BountyMessage[]
    local out = {}
    local now = game.simTime or 0
    local c = cfg()
    for i = #self.contracts, 1, -1 do
        local k = self.contracts[i]
        if not k.revenge and k.expiresAt then
            local left = k.expiresAt - now
            if left <= 0 then
                table.remove(self.contracts, i)
                out[#out + 1] = { text = string.format("Contract on '%s' lapsed: the trail went cold.", k.callsign),
                    color = { 0.75, 0.75, 0.75 } }
            else
                if left <= (c.warnAt or 90) and not k.warned then
                    k.warned = true
                    out[#out + 1] = { text = string.format("Contract on '%s': %s left.", k.callsign,
                        Copy.plural(math.floor(left), "second")), color = { 1.0, 0.75, 0.35 } }
                end
                -- Not in the player's system: it may move on
                if k.systemId ~= game.currentSystemId and game.galaxy then
                    k.wanderTimer = (k.wanderTimer or c.wander.interval) - dt
                    if k.wanderTimer <= 0 then
                        k.wanderTimer = c.wander.interval
                        if random():getUniform() < c.wander.chance then
                            ---@type integer[]
                            local options = {}
                            for _, n in ipairs(BountyBoard.neighbours(game.galaxy, k.systemId)) do
                                local j = BountyBoard.jumpsBetween(game.galaxy, k.homeId or n, n)
                                if j and j <= c.range then options[#options + 1] = n end
                            end
                            if #options > 0 then
                                k.arrivedFrom = k.systemId
                                k.systemId = options[random():getInt(1, #options)]
                                k.systemName = systemName(game, k.systemId)
                                k.spot = nil
                                if k.systemId == game.currentSystemId and game.npcs then
                                    self:enterSystem(game)
                                end
                                out[#out + 1] = { text = string.format("Word is '%s' has moved on to %s.", k.callsign,
                                    k.systemName), color = { 1.0, 0.82, 0.4 }, quiet = true }
                            end
                        end
                    end
                end
            end
        end
    end
    return out
end

--- Give a contract up (its target flies on, and goes with the system).
---@param contract BountyContract
function BountyBoard:abandon(contract)
    for i, c in ipairs(self.contracts) do
        if c == contract then
            table.remove(self.contracts, i)
            return
        end
    end
end

--- The contract on a ship, or nil.
---@param record NpcRecord|nil
---@return BountyContract|nil
function BountyBoard:contractOn(record)
    if not record then return nil end
    for _, c in ipairs(self.contracts) do
        if c.record == record then return c end
    end
    return nil
end

--- Track a ship as a contract without the board (a revenge leader): its
--- kill earns a voucher like any.
---@param record NpcRecord
---@param tierIndex integer
---@param callsign string
---@param nemesis BountyNemesis|nil
---@return BountyContract contract
function BountyBoard:track(record, tierIndex, callsign, nemesis)
    local t = BountyBoard.tier(tierIndex)
    ---@type BountyContract
    local contract = {
        tier = tierIndex, tierName = t.name, callsign = callsign, kind = nemesis and "Nemesis" or "Hunter",
        reward = t.credits, record = record, nemesis = nemesis, revenge = true,
    }
    self.contracts[#self.contracts + 1] = contract
    return contract
end

------------------------------------------------------------------------------
-- The kill, the voucher, the cash-in

--- A contracted ship was killed by the player or their ships: a voucher.
---@param record NpcRecord
---@return BountyContract|nil contract, BountyVoucher|nil voucher
function BountyBoard:claim(record)
    local contract = self:contractOn(record)
    if not contract then return nil end
    self:abandon(contract)
    local t = BountyBoard.tier(contract.tier)
    ---@type BountyVoucher
    local voucher = {
        callsign = contract.callsign,
        tier = contract.tier,
        credits = math.max(1, math.floor((contract.reward or t.credits) + 0.5)),
        standing = t.standing,
        commendations = t.commendations,
    }
    self.vouchers[#self.vouchers + 1] = voucher
    self.kills = self.kills + 1
    -- A nemesis killed is done with
    self.nemeses[contract.callsign] = nil
    require("Modules.Progression.Academy"):note("bounty")
    return contract, voucher
end

--- The vouchers in hand: how many, and what they come to.
---@return integer count, integer credits, integer commendations
function BountyBoard:voucherTotal()
    local credits, comm = 0, 0
    for _, v in ipairs(self.vouchers) do
        credits = credits + v.credits
        comm = comm + v.commendations
    end
    return #self.vouchers, credits, comm
end

--- Docked at a station that pays: every voucher cashed. Returns what was
--- paid, or nil with none to cash.
---@param game Meridian|nil optional game reference for ProfessionTracks rank-up alerts
---@return BountyPaid|nil
function BountyBoard:cash(game)
    if #self.vouchers == 0 then return nil end
    ---@type BountyPaid
    local paid = { count = #self.vouchers, credits = 0, standing = 0, commendations = 0, xp = 0 }
    local tiers = 0
    local totalXp = 0
    for _, v in ipairs(self.vouchers) do
        local tierIdx = v.tier or 1
        tiers = tiers + tierIdx
        totalXp = totalXp + BountyBoard.xpForTier(tierIdx)
        paid.credits = paid.credits + v.credits
        paid.standing = paid.standing + v.standing
        paid.commendations = paid.commendations + v.commendations
        PlayerWallet:add(v.credits, string.format("Bounty voucher: '%s'", v.callsign))
    end
    paid.xp = totalXp
    local issuer = Factions.here(Config.game.economy.bountyIssuer or Factions.Security)
    Reputation:modify(issuer, paid.standing)
    require("Modules.NPC.FactionRanks"):bountiesCashed(issuer, tiers)
    require("Modules.NPC.Influence").bounties(tiers)
    require("Modules.NPC.Renown"):vouchers(tiers)
    if totalXp > 0 then
        local okProf, ProfessionTracks = pcall(require, "Modules.Progression.ProfessionTracks")
        if okProf and ProfessionTracks and ProfessionTracks.addXp then
            ProfessionTracks:addXp("vanguard", totalXp, game)
        end
    end
    self.commendations = self.commendations + paid.commendations
    self.vouchers = {}
    require("Modules.Progression.Academy"):note("voucher")
    return paid
end

--- The ship is lost: the vouchers aboard with it. Returns how many.
---@return integer
function BountyBoard:loseVouchers()
    local n = #self.vouchers
    self.vouchers = {}
    return n
end

------------------------------------------------------------------------------
-- Prizes

--- The Mk II fittings, by kind, for prizes and requisitions.
---@return FittingDefinition[] fittings
function BountyBoard.prizePool()
    local Fittings = require("Shared.Registries.Fittings")
    ---@type FittingDefinition[]
    local pool = {}
    for _, f in ipairs(Fittings:getAll()) do
        if f.prize then pool[#pool + 1] = f end
    end
    table.sort(pool, function(a, b) return a.id < b.id end)
    return pool
end

--- What a target of a tier leaves in its wreck: Mk II fittings.
---@param tierIndex integer
---@param roll RNG|nil
---@return ItemStack[]
function BountyBoard.rollPrizes(tierIndex, roll)
    roll = roll or random()
    local t = BountyBoard.tier(tierIndex)
    ---@type FittingDefinition[]
    local weapons = {}
    ---@type FittingDefinition[]
    local modules = {}
    for _, f in ipairs(BountyBoard.prizePool()) do
        if f.slot == "weapon" and not f.tool then weapons[#weapons + 1] = f else modules[#modules + 1] = f end
    end
    local out = {} ---@type ItemStack[]
    local chance = t.prize or 0
    while chance > 0 do
        if roll:getUniform() < math.min(1, chance) then
            local fromWeapons = #weapons > 0 and (roll:getUniform() < (t.weaponShare or 0.3) or #modules == 0)
            local list = fromWeapons and weapons or modules
            if #list > 0 then
                local f = list[roll:getInt(1, #list)]
                out[#out + 1] = { id = f.itemId, units = 1 }
            end
        end
        chance = chance - 1
    end
    return out
end

--- What a Mk II costs in commendations at the requisitions.
---@param f FittingDefinition
---@return integer
function BountyBoard.requisitionPrice(f)
    local p = cfg().requisitionPrice
    if f.tool then return p.tool end
    if f.slot ~= "weapon" then return p.module end
    local size = tostring(f.sizeClass or "m"):lower()
    if size == "c" then return p.weaponC end
    if size == "l" then return p.weaponL end
    return p.weaponM
end

--- Buy a Mk II with commendations, into a hangar.
---@param f FittingDefinition
---@param hangar StockComponent|nil
---@return boolean, string|nil reason
function BountyBoard:requisition(f, hangar)
    local price = BountyBoard.requisitionPrice(f)
    if self.commendations < price then return false, "not enough commendations" end
    if not hangar then return false, "no storage here" end
    if hangar:add(f.itemId, 1) < 1 then return false, "no room in storage" end
    self.commendations = self.commendations - price
    return true
end

------------------------------------------------------------------------------
-- Escapes and nemeses

--- A target that got away (or killed the player): it remembers, and comes
--- back a tier up.
---@param contract BountyContract
---@param how string "escaped" or "won"
---@return BountyNemesis nemesis
function BountyBoard:promote(contract, how)
    local n = self.nemeses[contract.callsign] or { callsign = contract.callsign, tier = contract.tier,
        escapes = 0, wins = 0 }
    n.tier = math.min(#cfg().tiers, math.max(n.tier, contract.tier) + 1)
    if how == "won" then n.wins = n.wins + 1 else n.escapes = n.escapes + 1 end
    n.posted = nil
    self.nemeses[contract.callsign] = n
    return n
end

--- The highest-tier nemesis, or nil.
---@return BountyNemesis|nil
function BountyBoard:topNemesis()
    ---@type BountyNemesis|nil
    local best
    for _, n in pairs(self.nemeses) do
        if not best or n.tier > best.tier then best = n end
    end
    return best
end

--- Contracts whose ship is gone from this system: killed by someone else
--- (void); out through a gate (followed to the next system if in range,
--- else it got away: a nemesis).
---@param game Meridian
---@return string[] void
---@return BountyNemesis[] escaped nemeses
---@return BountyContract[] followed contracts
function BountyBoard:voidGone(game)
    ---@type string[]
    local void = {}
    ---@type BountyNemesis[]
    local escaped = {}
    ---@type BountyContract[]
    local followed = {}
    local c = cfg()
    local CoreComponents = require("Modules.Core.Components")
    for i = #self.contracts, 1, -1 do
        local k = self.contracts[i]
        local r = k.record
        if r and r.dead then
            -- Killed, and not by the player (their kill is claimed first)
            table.remove(self.contracts, i)
            void[#void + 1] = k.callsign
        elseif r and r.removed then
            -- Out through a gate: on to the next system if it is in range,
            -- hurt as it was, the contract a little longer for the chase
            local dest = r.leftVia and r.leftVia.destination and r.leftVia.destination.id
            local jumps = dest and game and BountyBoard.jumpsBetween(game.galaxy, k.homeId or dest, dest)
            if dest and jumps and jumps <= c.range and not k.revenge then
                k.arrivedFrom = game.currentSystemId
                k.systemId = dest
                k.systemName = systemName(game, dest)
                k.spot = nil
                k.expiresAt = (k.expiresAt or 0) + (c.chaseBonus or 0)
                local health = r.entity:isValid() and r.entity:get(CoreComponents.Health)
                if health and health:getMaxHealth() > 0 then k.hull = health:getCurrentHealth() / health:getMaxHealth() end
                k.record = nil
                followed[#followed + 1] = k
            else
                -- Beyond reach: it got away
                table.remove(self.contracts, i)
                escaped[#escaped + 1] = self:promote(k, "escaped")
            end
        end
    end
    return void, escaped, followed
end

------------------------------------------------------------------------------
-- Saving

---@return BountyBoardSave
function BountyBoard:snapshot()
    ---@type BountyNemesis[]
    local nemeses = {}
    for name, n in pairs(self.nemeses) do
        nemeses[#nemeses + 1] = { callsign = name, tier = n.tier, escapes = n.escapes, wins = n.wins }
    end
    ---@type BountyContractSave[]
    local contracts = {}
    for _, k in ipairs(self.contracts) do
        if not k.revenge then
            contracts[#contracts + 1] = {
                callsign = k.callsign, tier = k.tier, kind = k.kind, reward = k.reward,
                systemId = k.systemId, systemName = k.systemName, homeId = k.homeId,
                arrivedFrom = k.arrivedFrom, expiresAt = k.expiresAt, hull = k.hull,
                spot = k.spot and { x = k.spot.x, y = k.spot.y, z = k.spot.z } or nil,
                nemesis = k.nemesis and k.nemesis.callsign or nil,
            }
        end
    end
    ---@type BountyVoucher[]
    local vouchers = {}
    for _, v in ipairs(self.vouchers) do
        vouchers[#vouchers + 1] = { callsign = v.callsign, tier = v.tier, credits = v.credits,
            standing = v.standing, commendations = v.commendations }
    end
    return {
        vouchers = vouchers,
        commendations = self.commendations,
        kills = self.kills,
        nemeses = nemeses,
        contracts = contracts,
    }
end

---@param state BountyBoardSave
function BountyBoard:restore(state)
    self:reset()
    self.commendations = state.commendations
    self.kills = state.kills
    for _, v in ipairs(state.vouchers) do
        self.vouchers[#self.vouchers + 1] = {
            callsign = v.callsign, tier = v.tier, credits = v.credits,
            standing = v.standing, commendations = v.commendations,
        }
    end
    for _, n in ipairs(state.nemeses) do
        self.nemeses[n.callsign] = { callsign = n.callsign, tier = n.tier, escapes = n.escapes, wins = n.wins }
    end
    -- The contracts under way (built when the player is in their system)
    for _, k in ipairs(state.contracts) do
        local tier = k.tier
        self.contracts[#self.contracts + 1] = {
            callsign = k.callsign, tier = tier, tierName = BountyBoard.tier(tier).name, kind = k.kind,
            reward = k.reward,
            systemId = k.systemId, systemName = k.systemName, homeId = k.homeId,
            arrivedFrom = k.arrivedFrom, expiresAt = k.expiresAt, hull = k.hull,
            spot = k.spot and { x = k.spot.x, y = k.spot.y, z = k.spot.z } or nil,
            nemesis = k.nemesis and self.nemeses[k.nemesis] or nil,
            wanderTimer = cfg().wander.interval,
        }
    end
end

return BountyBoard
