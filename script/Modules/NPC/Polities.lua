local FactionNames = require("Modules.NPC.FactionNames")
local PolityDoctrines = require("Modules.NPC.PolityDoctrines")
local Copy = require("Shared.Copy")
local Loaded = require("Shared.Helpers.Loaded")

--- The galaxy's powers and who holds which system (Config.game.polities).
---
--- Realms are lawful: each holds a constellation of systems round its
--- capital, its navy the system's security. Pirate clans hold the fringes,
--- the systems the realms could not reach, and raid the realms' borders.
--- The merchants' guild trades everywhere and holds nothing.
---
--- Each system is a contest: every faction with a say there holds a share
--- of it, the shares summing to 1 (realms, clans, the guild and the
--- player). The owner is the polity with the largest share, kept until a
--- rival's share passes it by `flipMargin` for `flipRounds` rounds; the
--- guild never owns, and the player takes a system by claiming it once
--- their share leads (PlayerFaction). The system's hostility level follows
--- from the owner's share and its margin over the strongest rival (a
--- realm's core is Secure, a close race Contested). Every share move goes
--- through `influence` or `move`, so the shares keep summing to 1.
---
--- Every `tick` seconds the borders are fought over: realms and clans pull
--- toward the hold they can keep, the strongest neighbour of the other side
--- presses each border system, and each clan may raid (each realm purge) a
--- system across the border, taking share from its owner. The player's
--- doings move shares directly (`gain`: kills, contracts, trade...), with a
--- quarter spilling into the systems next door; the player's share fades
--- in systems where they did nothing that round. The system being played
--- sits out the rounds, and is decided once the player leaves it.
---
--- Each realm and clan is a faction of its own (Factions.lua), its id the
--- ships' team and the key of the player's standing with it. `present`
--- says which realm or clan of a kind is in a system, so which one a ship
--- spawned there belongs to.
---@class (exact) Polities
---@field list Polity[]
---@field byId table<string, Polity>
---@field hold table<integer, SystemHold>
---@field guild { name: string, short: string, color: number[], lore?: PolityLore }|nil
---@field galaxy Galaxy|nil
---@field adjacent table<integer, integer[]>
---@field currentId integer
---@field clock number
---@field rounds integer
---@field cache table<string, Polity|false>
---@field capitalDist table<string, table<integer, integer>>
---@field pending PolitiesSave|nil
---@field homeLevel integer|nil
---@field announce fun(text: string, color: number[], systemId: integer|nil, urgent: boolean|string|nil)|nil
---@field seeds table<integer, { owner: string, control: number }>|nil
---@field activeRound table<integer, integer>
---@field ledger table<integer, table<string, number>>
---@field onPlayerLead fun(systemId: integer)|nil
---@field onHostilityChange (fun())|nil
---@field taken table<string, number>
---@field diplomacy table<string, DiplomacyRelation>
---@field warExhaustion table<string, number>
---@field shareVersion integer
---@field sharesCacheVersion integer
---@field sharesCache table<integer, { id: string, share: number }[]>
---@field sharesLineCache table<integer, table<integer, string>>
---@field heldCountVersion integer
---@field heldCountCache table<string, integer>
---@field STANCES { WAR: DiplomacyStance, RIVALRY: DiplomacyStance, TRUCE: DiplomacyStance, PACT: DiplomacyStance, ALLIANCE: DiplomacyStance }
---@field GUILD string
---@field PLAYER string
---@field pairKey fun(a: string, b: string): string
local Polities = {
    ---@type Polity[]
    list = {},
    ---@type table<string, Polity>
    byId = {},
    ---@type table<integer, SystemHold> by system id
    hold = {},
    ---@type {name: string, short: string, color: number[], lore?: PolityLore}|nil the merchants' guild
    guild = nil,
    ---@type Galaxy|nil
    galaxy = nil,
    ---@type table<integer, integer[]> neighbours by system id
    adjacent = {},
    currentId = 1,
    clock = 0,
    rounds = 0,
    ---@type table<string, Polity|false> `present`'s answers, until a system changes hands
    cache = {},
    ---@type table<string, table<integer, integer>> jumps from each realm's capital
    capitalDist = {},
    ---@type PolitiesSave|nil a save's holds, put back when the galaxy is generated
    pending = nil,
    ---@type integer|nil the start's own level for the home system (the Sandbox's Peaceful)
    homeLevel = nil,
    ---@type fun(text: string, color: number[], systemId: integer|nil, urgent: boolean|string|nil)|nil
    announce = nil,
    ---@type table<integer, {owner: string, control: number}>|nil generation's holds, before shares
    seeds = nil,
    ---@type table<integer, integer> the round the player last did something in each system
    activeRound = {},
    ---@type table<integer, table<string, number>> recent share moves for the player, by system and why
    ledger = {},
    ---@type fun(systemId: integer)|nil told when the player's share first leads a system
    onPlayerLead = nil,
    ---@type fun()|nil told when diplomacy stances or current-system ownership change
    onHostilityChange = nil,
    ---@type table<string, number> share the player took from each polity lately (fading each round)
    taken = {},
    ---@type table<string, DiplomacyRelation> pairwise bilateral diplomacy keyed by canonical "a|b"
    diplomacy = {},
    ---@type table<string, number> per-polity war exhaustion (0..1)
    warExhaustion = {},
    ---@type integer monotonic version bumped whenever system shares or polity ownership/names change
    shareVersion = 0,
    ---@type integer shareVersion that sharesCache and sharesLineCache were built for
    sharesCacheVersion = -1,
    ---@type table<integer, { id: string, share: number }[]> cached sorted sharesOf(systemId) lists (read-only)
    sharesCache = {},
    ---@type table<integer, table<integer, string>> cached sharesLine(systemId, n) strings
    sharesLineCache = {},
    ---@type integer shareVersion that heldCountCache was built for
    heldCountVersion = -1,
    ---@type table<string, integer> cached per-polity held system counts
    heldCountCache = {},
}

--- Valid bilateral diplomacy stances between polities.
Polities.STANCES = {
    WAR = "war",
    RIVALRY = "rivalry",
    TRUCE = "truce",
    PACT = "pact",
    ALLIANCE = "alliance",
}

--- The guild's key in a system's shares.
Polities.GUILD = "guild"
--- The player's key in a system's shares (their polity's id once founded).
Polities.PLAYER = "player_polity"
local GUILD, PLAYER_POLITY_ID = Polities.GUILD, Polities.PLAYER
local SHELTER_PLAYER_GUILD = { [PLAYER_POLITY_ID] = true, [GUILD] = true }

---@class (exact) Polity
---@field id string "p1", "p2", ...: the key the player's standing is kept under
---@field kind string Factions.Security (a realm) or Factions.Pirate (a clan)
---@field name string
---@field short string for ship labels
---@field trooper string|nil a realm's word for its navy's ships
---@field color number[]
---@field capital integer|nil a realm's capital system (never taken)
---@field seat integer|nil a pirate clan's seat system (defensive floor like a capital)
---@field line string|nil its gear line (Config.game.factionGear.lines; Modules/NPC/FactionRanks.lua)
---@field lore PolityLore|nil seed-derived doctrine archetype, motto, ethos, origin and voiced news
---@field isPlayer boolean|nil true for the player's own founded faction

---@alias DiplomacyStance "war"|"rivalry"|"truce"|"pact"|"alliance"

---@class (exact) DiplomacyRelation
---@field stance DiplomacyStance
---@field truceUntil integer|nil round when an active truce expires
---@field since integer|nil round when the current stance began

--- What a game saves of the polities: who holds what (the names come back
--- from the seed), diplomacy state, and the player's own polity if founded.
---@class (exact) PolitiesSave
---@field clock number
---@field rounds integer
---@field systems PolitiesHoldSave[]
---@field playerPolity { name: string, short: string, color: number[], capital: integer|nil, kind: string }|nil
---@field diplomacy table<string, DiplomacyRelation>|nil
---@field warExhaustion table<string, number>|nil

---@class (exact) PolitiesHoldSave: SystemHold
---@field id integer the system

---@class (exact) SystemHold
---@field owner string polity id
---@field shares table<string, number> polity id (or "guild", "player_polity") -> share, summing to 1
---@field since integer|nil the round it changed hands (no strikes on it for `grace` rounds)
---@field leader string|nil the rival whose share passes the owner's
---@field lead integer|nil rounds in a row `leader` has led
---@field playerLead integer|nil rounds in a row the player's share has been the largest
---@field lastRaidRound integer|nil the round a campaign strike last hit this system
---@field lastRaidAttacker string|nil polity id of the last campaign strike attacker
---@field prevOwner string|nil polity id that held this system before the last transfer

local SECURITY, PIRATE = "security", "pirate"

---@type { id: string, share: number }[]
local EMPTY_SHARES = {}

---@param a { id: string, share: number }
---@param b { id: string, share: number }
---@return boolean
local function compareShares(a, b)
    return a.share > b.share or (a.share == b.share and a.id < b.id)
end

local function cfg()
    return Config.game.polities
end

---@param v number
---@return number
local function clamp01(v)
    return math.max(0, math.min(1, v))
end

--- Forget everything (a new game). A save's holds set later stay.
function Polities:reset()
    self.list, self.byId, self.hold, self.adjacent = {}, {}, {}, {}
    self.guild, self.galaxy = nil, nil
    self.currentId, self.clock, self.rounds, self.cache, self.capitalDist = 1, 0, 0, {}, {}
    self.pending, self.homeLevel, self.seeds = nil, nil, nil
    self.activeRound, self.ledger, self.taken = {}, {}, {}
    self.diplomacy, self.warExhaustion = {}, {}
    self.shareVersion = self.shareVersion + 1
    self.sharesCacheVersion = self.shareVersion
    self.sharesCache = {}
    self.sharesLineCache = {}
    self.heldCountVersion = self.shareVersion
    self.heldCountCache = {}
end

--- Jumps from `from` to every system.
---@param from integer
---@return table<integer, integer>
function Polities:jumpsFrom(from)
    local dist, queue, head = { [from] = 0 }, { from }, 1
    while head <= #queue do
        local id = queue[head]
        head = head + 1
        for _, n in ipairs(self.adjacent[id] or {}) do
            if not dist[n] then
                dist[n] = dist[id] + 1
                queue[#queue + 1] = n
            end
        end
    end
    return dist
end

---@param galaxy Galaxy
function Polities:buildAdjacency(galaxy)
    self.adjacent = {}
    for _, system in ipairs(galaxy.systems) do self.adjacent[system.id] = {} end
    for _, link in ipairs(galaxy.links) do
        table.insert(self.adjacent[link.a], link.b)
        table.insert(self.adjacent[link.b], link.a)
    end
end

---@param kind string
---@param fields {name: string, short: string, color: number[], trooper: string|nil, capital: integer|nil, seat?: integer|nil, id?: string, isPlayer?: boolean}
---@return Polity
function Polities:add(kind, fields)
    ---@type Polity
    local polity = {
        id = fields.id or ("p" .. (#self.list + 1)),
        kind = kind,
        name = fields.name,
        short = fields.short,
        trooper = fields.trooper,
        color = fields.color,
        capital = fields.capital,
        seat = fields.seat,
        isPlayer = fields.isPlayer,
    }
    self.list[#self.list + 1] = polity
    self.byId[polity.id] = polity
    self.shareVersion = self.shareVersion + 1
    return polity
end

--- Register or update the player's own faction as a first-class Polity.
---@param name string
---@param short string
---@param color number[] { r, g, b }
---@param capital integer|nil
---@param kind string|nil Factions.Security (a realm, the default) or Factions.Pirate (a clan: the Black Flag)
---@return Polity
function Polities:registerPlayerPolity(name, short, color, capital, kind)
    kind = kind or SECURITY
    local existing = self.byId[PLAYER_POLITY_ID]
    if existing then
        existing.name = name
        existing.short = short
        existing.color = color
        existing.kind = kind
        existing.trooper = short .. (kind == PIRATE and " Raider" or " Patrol")
        if capital then existing.capital = capital end
        self.cache = {}
        self.shareVersion = self.shareVersion + 1
        self:ensurePlayerDiplomacy()
        return existing
    end
    local p = self:add(kind, {
        id = PLAYER_POLITY_ID,
        name = name,
        short = short,
        trooper = short .. (kind == PIRATE and " Raider" or " Patrol"),
        color = color,
        capital = capital,
        isPlayer = true,
    })
    self.cache = {}
    self.shareVersion = self.shareVersion + 1
    self:ensurePlayerDiplomacy()
    return p
end

--- A system goes to the player's polity (a claim, a siege won).
---@param systemId integer
---@param share number|nil the player's share at least (default `flipTo`)
---@return boolean ok
function Polities:claimForPlayer(systemId, share)
    local player = self.byId[PLAYER_POLITY_ID]
    local h = self.hold[systemId]
    if not player or not h then return false end
    local prev = self.byId[h.owner]
    if prev and prev.capital == systemId then return false end
    if prev and not prev.isPlayer then self.taken[prev.id] = (self.taken[prev.id] or 0) + (h.shares[prev.id] or 0) end
    local want = share or cfg().flipTo
    local have = h.shares[PLAYER_POLITY_ID] or 0
    if have < want then self:influence(systemId, PLAYER_POLITY_ID, want - have) end
    h.prevOwner = prev and prev.id or nil
    h.owner = PLAYER_POLITY_ID
    h.since, h.leader, h.lead, h.playerLead = self.rounds, nil, nil, nil
    self.cache = {}
    self.shareVersion = self.shareVersion + 1
    self:applyHostility(false)
    local sysName = self.galaxy and self.galaxy.systems[systemId] and self.galaxy.systems[systemId].name
        or ("system " .. tostring(systemId))
    local marketEvents = package.loaded["Modules.Economy.Managers.MarketEvents"]
    if marketEvents and marketEvents.triggerPolityWar then
        marketEvents:triggerPolityWar(systemId, "capture", {
            systemName = sysName,
            ownerName = player.name,
            prevOwnerName = prev and prev.name or nil,
        })
    end
    local fromTxt = prev and prev.id ~= PLAYER_POLITY_ID and (" from " .. prev.name) or ""
    self:say(string.format("%s now holds %s%s.", player.name, sysName, fromTxt), player.color, systemId, true)
    if self.onHostilityChange then self.onHostilityChange() end
    return true
end

--- Firm up the owner's hold of a system (the player's fortification).
---@param systemId integer
---@param delta number
function Polities:fortify(systemId, delta)
    local h = self.hold[systemId]
    if not h then return end
    self:influence(systemId, h.owner, delta)
    self:applyHostility(true)
end

--- All system IDs held by `polityId`, sorted.
---@param polityId string
---@return integer[]
function Polities:systemsHeldBy(polityId)
    ---@type integer[]
    local out = {}
    for id, h in pairs(self.hold) do
        if h.owner == polityId then out[#out + 1] = id end
    end
    table.sort(out)
    return out
end

--- The realms, the clans and who holds what, from the galaxy's seed.
--- Realm 1's capital is the first system. The other capitals are spread
--- out (the system farthest in jumps from those already chosen, never a
--- dead end), the realms then grow from them in turn until they hold
--- `lawfulShare` of the galaxy, and the clans take what is left, from the
--- far ends inward.
---@param galaxy Galaxy
---@param seed GameSeed
---@param homeLevel integer|nil
---@param currentId integer|nil the system being played
function Polities:generate(galaxy, seed, homeLevel, currentId)
    local pending = self.pending
    local announce = self.announce
    self:reset()
    self.galaxy, self.homeLevel, self.announce = galaxy, homeLevel, announce
    self.currentId = currentId or 1
    self:buildAdjacency(galaxy)
    local c = cfg()
    local rng = RNG.Create(seed)
    local used = {}
    ---@type table<integer, {owner: string, control: number}>
    local seeds = {}
    local n = #galaxy.systems

    ---@param rule { min: integer, max: integer, perSystems: number }
    ---@return integer
    local function count(rule)
        return math.max(rule.min, math.min(rule.max, math.floor(n / rule.perSystems + 0.5)))
    end

    -- The guild
    local guildName, guildShort = FactionNames.guild(rng, used)
    self.guild = { name = guildName, short = guildShort, color = { 0.85, 0.85, 0.7 } }

    -- Realms and their capitals
    ---@type Polity[]
    local realms = {}
    ---@type table<integer, integer>[]
    local fromCapitals = {}
    for i = 1, count(c.realms) do
        local capital = 1
        if i > 1 then
            local best, bestScore = nil, -1
            for _, system in ipairs(galaxy.systems) do
                local d = math.huge
                for _, dist in ipairs(fromCapitals) do
                    local v = dist[system.id]
                    if v and v < d then d = v end
                end
                local score = d + rng:getUniform() * 0.5
                if d > 0 and #self.adjacent[system.id] >= 2 and score > bestScore then
                    best, bestScore = system.id, score
                end
            end
            if not best then break end
            capital = best
        end
        local name, short, trooper, color = FactionNames.realm(rng, used, i)
        realms[i] = self:add(SECURITY, { name = name, short = short, trooper = trooper, color = color, capital = capital })
        fromCapitals[i] = self:jumpsFrom(capital)
        seeds[capital] = { owner = realms[i].id, control = c.control.capital }
    end

    -- The realms grow in turn, a neighbour at a time, nearest their capital first
    local budget = math.floor(n * c.lawfulShare + 0.5)
    local held = #realms
    local grew = true
    while held < budget and grew do
        grew = false
        for i, realm in ipairs(realms) do
            if held >= budget then break end
            local best, bestD = nil, math.huge
            for id, h in pairs(seeds) do
                if h.owner == realm.id then
                    for _, nb in ipairs(self.adjacent[id]) do
                        local d = fromCapitals[i][nb] or math.huge
                        if not seeds[nb] and d < bestD then best, bestD = nb, d end
                    end
                end
            end
            if best then
                local control = math.max(c.realmTarget.min, 1 - c.realmTarget.perJump * bestD)
                    + (rng:getUniform() * 2 - 1) * c.control.jitter
                seeds[best] = { owner = realm.id, control = clamp01(control) }
                held = held + 1
                grew = true
            end
        end
    end

    -- The clans: seats far from every capital, then what is left, nearest seat first
    ---@type integer[]
    local unheld = {}
    for _, system in ipairs(galaxy.systems) do
        if not seeds[system.id] then unheld[#unheld + 1] = system.id end
    end
    ---@type Polity[]
    local clans = {}
    ---@type table<integer, integer>[]
    local seats = {}
    for i = 1, math.min(count(c.clans), #unheld) do
        local best, bestScore = nil, -1
        for _, id in ipairs(unheld) do
            if not seeds[id] then
                local d = math.huge
                for _, dist in ipairs(fromCapitals) do
                    local v = dist[id]
                    if v and v < d then d = v end
                end
                for _, dist in ipairs(seats) do
                    local v = dist[id]
                    if v and v * 2 < d then d = v * 2 end
                end
                local score = d + rng:getUniform() * 0.5
                if score > bestScore then best, bestScore = id, score end
            end
        end
        if not best then break end
        local name, short, color = FactionNames.clan(rng, used, i)
        clans[i] = self:add(PIRATE, { name = name, short = short, color = color, seat = best })
        seats[i] = self:jumpsFrom(best)
        seeds[best] = { owner = clans[i].id, control = c.control.clan[2] }
    end
    for _, id in ipairs(unheld) do
        if not seeds[id] then
            local bestClan, bestD = clans[1], math.huge
            for i, clan in ipairs(clans) do
                local d = seats[i][id] or math.huge
                if d < bestD then bestClan, bestD = clan, d end
            end
            if bestClan then
                seeds[id] = { owner = bestClan.id,
                    control = c.control.clan[1] + rng:getUniform() * (c.control.clan[2] - c.control.clan[1]) }
            else
                seeds[id] = { owner = realms[1].id, control = c.levels.guardedFrom }
            end
        end
    end

    -- A border with the clans is less firmly held
    for id, h in pairs(seeds) do
        local owner = self.byId[h.owner]
        if owner.kind == SECURITY and owner.capital ~= id then
            for _, nb in ipairs(self.adjacent[id]) do
                if self.byId[seeds[nb].owner].kind == PIRATE then
                    h.control = clamp01(h.control - c.control.borderPenalty)
                end
            end
        end
    end
    self.seeds = seeds

    self:assignLines(seed)
    self:seedShares()
    self:assignLore(seed)
    self:seedDiplomacy(seed)

    -- A save's holds over the generated ones
    if pending then self:restoreHolds(pending) end
    self:applyHostility()
end

--- Put a save's holds (`snapshot`) over the generated ones. Part of the save
--- layout: `tools/ci/save_schema.py` fingerprints it with `snapshot`.
---@param saved PolitiesSave
function Polities:restoreHolds(saved)
    local pp = saved.playerPolity
    if pp then
        self:registerPlayerPolity(pp.name, pp.short, pp.color, pp.capital, pp.kind)
    end
    self.clock = saved.clock
    self.rounds = saved.rounds
    for _, s in ipairs(saved.systems) do
        assert(self.hold[s.id] and self.byId[s.owner],
            string.format("the save's hold of system %s by %s does not fit this galaxy", tostring(s.id), tostring(s.owner)))
        assert(type(s.shares) == "table",
            string.format("the save's hold of system %s has no shares (a save of an older layout)", tostring(s.id)))
        self.hold[s.id] = {
            owner = s.owner,
            shares = s.shares,
            since = s.since,
            lead = s.lead,
            leader = s.leader,
            playerLead = s.playerLead,
            lastRaidRound = s.lastRaidRound,
            lastRaidAttacker = s.lastRaidAttacker,
            prevOwner = s.prevOwner,
        }
    end
    self.shareVersion = self.shareVersion + 1
    if type(saved.diplomacy) == "table" then
        self.diplomacy = {}
        for k, rel in pairs(saved.diplomacy) do
            if type(k) == "string" and type(rel) == "table" and type(rel.stance) == "string" then
                local truceNum = tonumber(rel.truceUntil)
                local sinceNum = tonumber(rel.since)
                self.diplomacy[k] = {
                    stance = rel.stance,
                    truceUntil = truceNum and math.floor(truceNum) or nil,
                    since = sinceNum and math.floor(sinceNum) or nil,
                }
            end
        end
    end
    if type(saved.warExhaustion) == "table" then
        self.warExhaustion = {}
        for id, ex in pairs(saved.warExhaustion) do
            if type(id) == "string" and type(ex) == "number" then
                self.warExhaustion[id] = clamp01(ex)
            end
        end
    end
    if self.byId[PLAYER_POLITY_ID] then
        self:ensurePlayerDiplomacy()
    end
end

--- Each realm and clan its own gear line, from the seed (a stream of its
--- own, so the rest of the galaxy comes out as it did before).
---@param seed GameSeed
function Polities:assignLines(seed)
    local lines = Config.game.factionGear.lines
    local rng = RNG.Create(seed + 7919)
    for _, kind in ipairs({ SECURITY, PIRATE }) do
        ---@type string[]
        local pool = {}
        for i, line in ipairs(lines[kind] or {}) do pool[i] = line end
        for i = #pool, 2, -1 do
            local j = rng:getInt(1, i)
            local tmp = pool[i]
            pool[i] = pool[j]
            pool[j] = tmp
        end
        local n = 0
        for _, polity in ipairs(self.list) do
            if polity.kind == kind and #pool > 0 then
                n = n + 1
                polity.line = pool[(n - 1) % #pool + 1]
            end
        end
    end
end

--- Each realm, clan and guild its own lore archetype, motto and origin bio,
--- from a dedicated RNG stream offset from the galaxy seed (preserving
--- topology, names, gear lines and border-war rolls).
---@param seed GameSeed
function Polities:assignLore(seed)
    local doctrines = PolityDoctrines.all()
    local rng = RNG.Create(seed + 15823)

    ---@param src PolityArchetype[]
    ---@return PolityArchetype[]
    local function shuffled(src)
        ---@type PolityArchetype[]
        local pool = {}
        for i, arch in ipairs(src) do pool[i] = arch end
        for i = #pool, 2, -1 do
            local j = rng:getInt(1, i)
            local tmp = pool[i]
            pool[i] = pool[j]
            pool[j] = tmp
        end
        return pool
    end

    ---@param polity Polity
    ---@return string
    local function seatName(polity)
        if not self.galaxy then
            return polity.kind == PIRATE and "the outer rim" or "its capital"
        end
        if polity.capital and self.galaxy.systems[polity.capital] then
            return self.galaxy.systems[polity.capital].name
        end
        local bestName, bestShare = nil, -1
        for _, system in ipairs(self.galaxy.systems) do
            local h = self.hold[system.id]
            if h and h.owner == polity.id then
                local share = h.shares[polity.id] or 0
                if share > bestShare then
                    bestName, bestShare = system.name, share
                end
            end
        end
        return bestName or "the outer rim"
    end

    local pools = {
        [SECURITY] = shuffled(doctrines.realms),
        [PIRATE] = shuffled(doctrines.clans),
    }
    for _, kind in ipairs({ SECURITY, PIRATE }) do
        local pool = pools[kind]
        local n = 0
        for _, polity in ipairs(self.list) do
            if polity.kind == kind and not polity.isPlayer and #pool > 0 then
                n = n + 1
                local arch = pool[(n - 1) % #pool + 1]
                polity.lore = PolityDoctrines.buildLore(arch, rng, {
                    name = polity.name,
                    polity = polity.name,
                    short = polity.short,
                    capital = seatName(polity),
                    trooper = polity.trooper or (kind == PIRATE and "Raider" or "Patrol"),
                })
            end
        end
    end

    if self.guild then
        local gPool = shuffled(doctrines.guilds)
        if #gPool > 0 then
            self.guild.lore = PolityDoctrines.buildLore(gPool[1], rng, {
                name = self.guild.name,
                polity = self.guild.name,
                short = self.guild.short,
                capital = "the core trade lanes",
                trooper = "Factor",
            })
        end
    end
end

--- Read-only lore record for a polity id or the merchants' guild, or nil.
---@param factionId string|nil
---@return PolityLore|nil
function Polities:loreOf(factionId)
    if not factionId then return nil end
    local polity = self.byId[factionId]
    if polity then return polity.lore end
    if factionId == "trader" or factionId == GUILD then
        return self.guild and self.guild.lore or nil
    end
    return nil
end

---@param factionId string|nil
---@return string|nil
function Polities:archetypeOf(factionId)
    local lore = self:loreOf(factionId)
    return lore and lore.title or nil
end

---@param factionId string|nil
---@return string|nil
function Polities:mottoOf(factionId)
    local lore = self:loreOf(factionId)
    return lore and lore.motto or nil
end

---@param factionId string|nil
---@return string|nil
function Polities:ethosOf(factionId)
    local lore = self:loreOf(factionId)
    return lore and lore.ethos or nil
end

---@param factionId string|nil
---@return string|nil
function Polities:originOf(factionId)
    local lore = self:loreOf(factionId)
    return lore and lore.origin or nil
end

--- Bounded doctrine modifiers for a polity, faction id, or the merchants' guild.
---@param polityOrId Polity|string|nil
---@return PolityModifiers
function Polities:modifiersOf(polityOrId)
    ---@type PolityLore|nil
    local lore = nil
    if type(polityOrId) == "table" then
        lore = polityOrId.lore
    elseif type(polityOrId) == "string" then
        lore = self:loreOf(polityOrId)
    end
    return (lore and lore.modifiers) or PolityDoctrines.defaultModifiers()
end

------------------------------------------------------------------------------
-- Bilateral Diplomacy

--- Canonical unordered key for a pair of polity IDs.
---@param a string
---@param b string
---@return string
function Polities.pairKey(a, b)
    return a < b and (a .. "|" .. b) or (b .. "|" .. a)
end

--- Doctrine-derived aggression score (~0.85..1.28) for diplomacy seeding and escalation.
---@param polity Polity|nil
---@return number
function Polities:aggressiveness(polity)
    local mod = self:modifiersOf(polity)
    return (mod.strikeChanceMult + mod.strikeHitMult) * 0.5
end

--- Raw diplomacy relation record for a pair of polities, or nil.
---@param a string
---@param b string
---@return DiplomacyRelation|nil
function Polities:relation(a, b)
    if not a or not b or a == b then return nil end
    return self.diplomacy[self.pairKey(a, b)]
end

--- Current bilateral stance between polities `a` and `b`.
---@param a string
---@param b string
---@return DiplomacyStance
function Polities:stance(a, b)
    if not a or not b then return "rivalry" end
    if a == b then return "alliance" end
    local rel = self.diplomacy[self.pairKey(a, b)]
    if rel then
        if rel.stance == "truce" and rel.truceUntil and self.rounds >= rel.truceUntil then
            return "rivalry"
        end
        return rel.stance
    end
    local pa, pb = self.byId[a], self.byId[b]
    if pa and pb then
        if pa.kind ~= pb.kind then return "war" end
        if pa.kind == PIRATE then return "rivalry" end
        return "pact"
    end
    return "rivalry"
end

--- Set the bilateral stance between two polities.
---@param a string
---@param b string
---@param stance DiplomacyStance
---@param truceUntil integer|nil
function Polities:setStance(a, b, stance, truceUntil)
    if not a or not b or a == b then return end
    self.diplomacy[self.pairKey(a, b)] = {
        stance = stance,
        truceUntil = stance == "truce" and truceUntil or nil,
        since = self.rounds,
    }
    if self.onHostilityChange then self.onHostilityChange() end
end

--- Rounds remaining on an active truce between `a` and `b` (0 if none).
---@param a string
---@param b string
---@return integer
function Polities:truceRemaining(a, b)
    local rel = self:relation(a, b)
    if rel and rel.stance == "truce" and rel.truceUntil and rel.truceUntil > self.rounds then
        return rel.truceUntil - self.rounds
    end
    return 0
end

--- Whether polities `a` and `b` are actively at war.
---@param a string
---@param b string
---@return boolean
function Polities:isAtWar(a, b)
    return a ~= b and self:stance(a, b) == "war"
end

--- Whether polities `a` and `b` have an active timed truce.
---@param a string
---@param b string
---@return boolean
function Polities:isTruce(a, b)
    return self:truceRemaining(a, b) > 0
end

--- Whether polities `a` and `b` have a friendly border-support stance (`pact` or `alliance`).
---@param a string
---@param b string
---@return boolean
function Polities:isFriendlyStance(a, b)
    local st = self:stance(a, b)
    return st == "pact" or st == "alliance"
end

--- Current war exhaustion (0..1) for `polityId`.
---@param polityId string
---@return number
function Polities:exhaustionOf(polityId)
    return self.warExhaustion[polityId] or 0
end

--- Adjust war exhaustion (clamped to 0..1) for `polityId`.
---@param polityId string
---@param delta number
function Polities:addExhaustion(polityId, delta)
    if not polityId or delta == 0 then return end
    self.warExhaustion[polityId] = clamp01((self.warExhaustion[polityId] or 0) + delta)
end

---@class (exact) HostilityEscalationOptions
---@field action string|nil "raid"|"invade"|"siege"|"war"
---@field systemId integer|nil
---@field game Meridian|nil
---@field standingDelta number|nil
---@field exhaustion number|nil
---@field attackerExhaustion number|nil

---@class (exact) HostilityEscalationResult
---@field escalated boolean
---@field brokeTreaty DiplomacyStance|nil
---@field prevStance DiplomacyStance
---@field alliesAlerted string[]

--- Shared diplomatic escalation gate for hostile fleet orders and military sieges.
--- Enforces truce, pact, and alliance breakage, transitions stance to `"war"`,
--- deducts `Reputation`, alerts allied NPC polities, and records war exhaustion.
---@param attackerId string
---@param targetId string|nil
---@param opts HostilityEscalationOptions|nil
---@return HostilityEscalationResult
function Polities:escalateHostility(attackerId, targetId, opts)
    ---@type string[]
    local alliesAlerted = {}
    if not attackerId or not targetId or attackerId == targetId then
        return {
            escalated = false,
            brokeTreaty = nil,
            prevStance = "rivalry",
            alliesAlerted = alliesAlerted,
        }
    end
    local target = self.byId[targetId]
    if not target or target.isPlayer then
        return {
            escalated = false,
            brokeTreaty = nil,
            prevStance = "rivalry",
            alliesAlerted = alliesAlerted,
        }
    end

    local prevStance = self:stance(attackerId, targetId)
    local isPlayerAttacker = attackerId == self.PLAYER
    local escalated = false
    ---@type DiplomacyStance|nil
    local brokeTreaty = nil

    if prevStance ~= "war" then
        escalated = true
        if prevStance == "truce" or prevStance == "pact" or prevStance == "alliance" then
            brokeTreaty = prevStance
        end
        self:setStance(attackerId, targetId, "war")

        if isPlayerAttacker then
            local Reputation = require("Modules.NPC.Reputation")
            Reputation:applyWar(targetId)
            if brokeTreaty then
                local treatyPenalty = (brokeTreaty == "alliance") and 0.30 or 0.20
                Reputation:modify(targetId, -treatyPenalty)
            end

            -- Alert allied polities when attacking a polity or breaking a treaty
            for _, other in ipairs(self.list) do
                if not other.isPlayer and other.id ~= targetId then
                    local bond = self:stance(other.id, targetId)
                    if bond == "alliance" or (brokeTreaty ~= nil and bond == "pact") then
                        local allyPenalty = (bond == "alliance") and 0.14 or 0.08
                        Reputation:modify(other.id, -allyPenalty)
                        alliesAlerted[#alliesAlerted + 1] = other.id
                    end
                end
            end

            local attacker = self.byId[attackerId]
            local atkName = (attacker and attacker.name) or "Your forces"
            local actionLabel = (opts and opts.action) or "aggression"
            local msg
            if brokeTreaty then
                msg = string.format("%s broke their %s with %s (%s): war declared!",
                    atkName, brokeTreaty, target.name, actionLabel)
            else
                msg = string.format("%s provoked war with %s (%s)!",
                    atkName, target.name, actionLabel)
            end
            self:say(msg, { 1.0, 0.38, 0.30 }, nil, true)
            if opts and opts.game and opts.game.notify then
                opts.game:notify(msg, { 1.0, 0.42, 0.28 })
            end
            if #alliesAlerted > 0 then
                local allyMsg = string.format("%d allied polit%s condemned hostilities against %s.",
                    #alliesAlerted, #alliesAlerted == 1 and "y" or "ies", target.name)
                self:say(allyMsg, { 1.0, 0.62, 0.32 }, nil, false)
            end
        end
    end

    if isPlayerAttacker and opts and opts.standingDelta and opts.standingDelta ~= 0 then
        local Reputation = require("Modules.NPC.Reputation")
        Reputation:modify(targetId, opts.standingDelta)
    end

    local targetEx = (opts and opts.exhaustion) or (escalated and 0.04 or 0)
    if targetEx and targetEx ~= 0 then
        self:addExhaustion(targetId, targetEx)
    end
    local attackerEx = (opts and opts.attackerExhaustion) or (escalated and (targetEx * 0.5) or 0)
    if attackerEx and attackerEx ~= 0 then
        self:addExhaustion(attackerId, attackerEx)
    end

    return {
        escalated = escalated,
        brokeTreaty = brokeTreaty,
        prevStance = prevStance,
        alliesAlerted = alliesAlerted,
    }
end

--- Seed deterministic initial pairwise stances from polity kinds and doctrine ethos
--- using a dedicated RNG stream offset from the galaxy seed.
---@param seed GameSeed
function Polities:seedDiplomacy(seed)
    local rng = RNG.Create(seed + 23747)
    self.diplomacy = {}
    self.warExhaustion = {}
    for i = 1, #self.list do
        local a = self.list[i]
        if not a.isPlayer then
            for j = i + 1, #self.list do
                local b = self.list[j]
                if not b.isPlayer then
                    local agg = (self:aggressiveness(a) + self:aggressiveness(b)) * 0.5
                    ---@type DiplomacyStance
                    local st
                    if a.kind ~= b.kind then
                        st = "war"
                    elseif a.kind == PIRATE then
                        local warProb = clamp01(0.55 + (agg - 1.0) * 1.2)
                        st = rng:getUniform() < warProb and "war" or "rivalry"
                    else
                        local rivalProb = clamp01(0.45 + (agg - 1.0) * 1.4)
                        st = rng:getUniform() < rivalProb and "rivalry" or "pact"
                    end
                    self.diplomacy[self.pairKey(a.id, b.id)] = { stance = st, since = 0 }
                end
            end
        end
    end
end

--- Ensure every NPC polity has a bilateral stance entry with the player's polity
--- without overwriting any existing or restored player treaties.
function Polities:ensurePlayerDiplomacy()
    local player = self.byId[PLAYER_POLITY_ID]
    if not player then return end
    for _, p in ipairs(self.list) do
        if p.id ~= PLAYER_POLITY_ID then
            local key = self.pairKey(PLAYER_POLITY_ID, p.id)
            if not self.diplomacy[key] then
                ---@type DiplomacyStance
                local st
                if player.kind == PIRATE then
                    st = p.kind == SECURITY and "war" or "rivalry"
                else
                    st = p.kind == PIRATE and "war" or "pact"
                end
                self.diplomacy[key] = { stance = st, since = self.rounds }
            end
        end
    end
end

--- Territorial defense and recovery scaling from local Merchants' Guild share
--- and the owner's `guildProtection` doctrine modifier.
---@param systemId integer
---@param ownerMod PolityModifiers
---@return number lossMult, number regenBoost
function Polities:guildDefense(systemId, ownerMod)
    local h = self.hold[systemId]
    local g = h and h.shares[GUILD] or 0
    local target = math.max(0.05, Config.game.influence.guildTarget)
    local gScale = math.min(1.5, g / target)
    local bonus = math.max(0, (ownerMod.guildProtection or 1.0) - 1.0)
    local dc = cfg().diplomacy
    local lossMult = math.max(0.78, 1.0 - bonus * dc.guildDefenseScale * gScale)
    local regenBoost = math.min(1.22, 1.0 + bonus * dc.guildRegenScale * gScale)
    return lossMult, regenBoost
end

--- Advance war exhaustion decay, truce expirations, AI ceasefires, and rivalry escalations.
---@param rng RNG
function Polities:updateDiplomacy(rng)
    local dc = cfg().diplomacy
    ---@type table<string, boolean>
    local borderPairs = {}
    ---@type table<string, boolean>
    local activeWarPolities = {}
    for id, h in pairs(self.hold) do
        local oa = h.owner
        for _, nb in ipairs(self.adjacent[id] or {}) do
            local nh = self.hold[nb]
            if nh and nh.owner ~= oa then
                local key = self.pairKey(oa, nh.owner)
                borderPairs[key] = true
                if self:isAtWar(oa, nh.owner) then
                    activeWarPolities[oa] = true
                    activeWarPolities[nh.owner] = true
                end
            end
        end
    end

    for _, p in ipairs(self.list) do
        local decay = activeWarPolities[p.id] and dc.exhaustionDecayWar or dc.exhaustionDecayPeace
        local cur = self.warExhaustion[p.id] or 0
        if cur > 0 then
            self.warExhaustion[p.id] = math.max(0, cur - decay)
        end
    end

    ---@type string[]
    local keys = {}
    for k in pairs(self.diplomacy) do keys[#keys + 1] = k end
    table.sort(keys)

    local stanceChanged = false
    for _, key in ipairs(keys) do
        local rawA, rawB = key:match("^([^|]+)|(.+)$")
        local aId = type(rawA) == "string" and rawA or nil
        local bId = type(rawB) == "string" and rawB or nil
        local pa, pb = aId and self.byId[aId] or nil, bId and self.byId[bId] or nil
        local rel = self.diplomacy[key]
        if aId and bId and pa and pb and rel then
            local prevStance = rel.stance
            if rel.stance == "truce" then
                if rel.truceUntil and self.rounds >= rel.truceUntil then
                    rel.stance = "rivalry"
                    rel.truceUntil = nil
                    rel.since = self.rounds
                    if pa.isPlayer or pb.isPlayer then
                        local other = pa.isPlayer and pb or pa
                        self:say(string.format("Your timed truce with %s has expired.", other.name), other.color, nil)
                    end
                end
            elseif not pa.isPlayer and not pb.isPlayer then
                local bordering = borderPairs[key] == true
                local exA, exB = self:exhaustionOf(aId), self:exhaustionOf(bId)
                if rel.stance == "war" then
                    if bordering and (exA >= dc.truceThreshold or exB >= dc.truceThreshold) then
                        local both = exA >= dc.truceThreshold and exB >= dc.truceThreshold
                        local prob = both and math.min(0.85, dc.truceChance * 1.8) or dc.truceChance
                        if rng:getUniform() < prob then
                            local dur = rng:getInt(dc.truceRounds[1], dc.truceRounds[2])
                            rel.stance = "truce"
                            rel.truceUntil = self.rounds + dur
                            rel.since = self.rounds
                            self:addExhaustion(aId, -dc.truceRelief)
                            self:addExhaustion(bId, -dc.truceRelief)
                            local idx = self.rounds + #key
                            local truceLine = PolityDoctrines.dispatch(pa.lore, "truce", idx, {
                                polity = pa.name,
                                name = pa.name,
                                short = pa.short,
                                trooper = pa.trooper or (pa.kind == PIRATE and "Raider" or "Patrol"),
                                rival = pb.name,
                            }) or string.format("%s and %s signed a timed truce.", pa.name, pb.name)
                            self:say(truceLine, pa.color, nil)
                        end
                    end
                elseif rel.stance == "rivalry" then
                    if bordering and exA < dc.truceThreshold * 0.8 and exB < dc.truceThreshold * 0.8 then
                        local agg = (self:aggressiveness(pa) + self:aggressiveness(pb)) * 0.5
                        local baseEsc = (pa.kind ~= pb.kind) and dc.escalateOpposite
                            or (pa.kind == PIRATE and dc.escalateClan or dc.escalateRealm)
                        if rng:getUniform() < clamp01(baseEsc * agg) then
                            rel.stance = "war"
                            rel.since = self.rounds
                            self:say(
                                string.format("Border tensions erupted into open war between %s and %s.", pa.name, pb.name),
                                pa.color,
                                nil
                            )
                        elseif pa.kind == SECURITY and pb.kind == SECURITY and rng:getUniform() < dc.deescalateRealm then
                            rel.stance = "pact"
                            rel.since = self.rounds
                        end
                    end
                elseif rel.stance == "pact" then
                    if bordering and pa.kind == SECURITY and pb.kind == SECURITY then
                        local agg = (self:aggressiveness(pa) + self:aggressiveness(pb)) * 0.5
                        if rng:getUniform() < clamp01(dc.coolPact * agg) then
                            rel.stance = "rivalry"
                            rel.since = self.rounds
                        end
                    end
                end
            end
            if rel.stance ~= prevStance then
                stanceChanged = true
            end
        end
    end
    if stanceChanged and self.onHostilityChange then
        self.onHostilityChange()
    end
end

---@param systemId integer
---@return Polity|nil
function Polities:ownerOf(systemId)
    local h = self.hold[systemId]
    return h and self.byId[h.owner] or nil
end

------------------------------------------------------------------------------
-- Shares

---@param systemId integer
---@param id string polity id, GUILD or PLAYER
---@return number
function Polities:shareOf(systemId, id)
    local h = self.hold[systemId]
    return h and h.shares[id] or 0
end

--- The owner's share of a system.
---@param systemId integer
---@return number
function Polities:controlOf(systemId)
    local h = self.hold[systemId]
    return h and h.shares[h.owner] or 0
end

--- The strongest share in a system other than `except`'s: a polity's
--- (realm, clan or the founded player), not the guild's.
---@param systemId integer
---@param except string|nil
---@return string|nil id, number share
function Polities:rival(systemId, except)
    local h = self.hold[systemId]
    if not h then return nil, 0 end
    local best, bestShare = nil, 0
    for id, s in pairs(h.shares) do
        if id ~= except and self.byId[id] and (s > bestShare or (s == bestShare and best and id < best)) then
            best, bestShare = id, s
        end
    end
    return best, bestShare
end

--- The shares of a system, largest first: { id, share } each.
--- Callers must treat the returned list as read-only.
---@param systemId integer
---@return {id: string, share: number}[]
function Polities:sharesOf(systemId)
    if self.sharesCacheVersion ~= self.shareVersion then
        self.sharesCache = {}
        self.sharesLineCache = {}
        self.sharesCacheVersion = self.shareVersion
    end
    local cached = self.sharesCache[systemId]
    if cached then return cached end
    local h = self.hold[systemId]
    if not h then
        self.sharesCache[systemId] = EMPTY_SHARES
        return EMPTY_SHARES
    end
    ---@type { id: string, share: number }[]
    local out = {}
    for id, s in pairs(h.shares) do
        if s > 0.0005 then out[#out + 1] = { id = id, share = s } end
    end
    if #out == 0 then
        self.sharesCache[systemId] = EMPTY_SHARES
        return EMPTY_SHARES
    end
    if #out > 1 then
        table.sort(out, compareShares)
    end
    self.sharesCache[systemId] = out
    return out
end

--- A shareholder's name and colour (a polity, the guild, the player's
--- goodwill); with `short`, the short name ("You" for the player).
---@param id string
---@param short boolean|nil
---@return string name, number[] color
function Polities:holderName(id, short)
    local p = self.byId[id]
    if id == PLAYER_POLITY_ID and short then return "You", p and p.color or { 1.0, 0.8, 0.22 } end
    if p then return short and p.short or p.name, p.color end
    if id == GUILD then
        local g = self.guild
        return g and (short and g.short or g.name) or "Guild", g and g.color or { 0.85, 0.85, 0.7 }
    end
    if id == PLAYER_POLITY_ID then return "Your goodwill", { 1.0, 0.8, 0.22 } end
    return id, { 0.7, 0.7, 0.7 }
end

--- "You 34%  ·  Elalan 41%  ·  Vorarion 12%": the top `n` shares, short names.
---@param systemId integer
---@param n integer|nil default 3
---@return string
function Polities:sharesLine(systemId, n)
    local limit = n or 3
    if self.sharesCacheVersion ~= self.shareVersion then
        self.sharesCache = {}
        self.sharesLineCache = {}
        self.sharesCacheVersion = self.shareVersion
    end
    local byN = self.sharesLineCache[systemId]
    if byN then
        local cached = byN[limit]
        if cached ~= nil then return cached end
    end
    local list = self:sharesOf(systemId)
    local line = ""
    if #list > 0 then
        ---@type string[]
        local parts = {}
        for i, sh in ipairs(list) do
            if i > limit then break end
            parts[#parts + 1] = string.format("%s %d%%", (self:holderName(sh.id, true)), math.floor(sh.share * 100 + 0.5))
        end
        line = table.concat(parts, "  ·  ")
    end
    if not byN then
        byN = {}
        self.sharesLineCache[systemId] = byN
    end
    byN[limit] = line
    return line
end

--- Give `amount` of share to `id` in a system, taken from every other
--- holder in proportion to what each holds (a negative amount gives it back
--- the same way). A `shelter`ed holder (single key or `{ [key] = true }` set)
--- is left out of it. Returns what actually moved.
---@param systemId integer
---@param id string
---@param amount number
---@param shelter string|table<string, boolean>|nil
---@return number
function Polities:influence(systemId, id, amount, shelter)
    local h = self.hold[systemId]
    if not h or amount == 0 then return 0 end
    local mine = h.shares[id] or 0
    local shelteredSet = type(shelter) == "table" and shelter or nil
    local shelteredSum = 0
    if shelteredSet then
        for k, s in pairs(h.shares) do
            if k ~= id and shelteredSet[k] then shelteredSum = shelteredSum + s end
        end
    elseif shelter and shelter ~= id then
        shelteredSum = h.shares[shelter] or 0
    end
    local others = 1 - mine - shelteredSum
    if amount > 0 then
        if others < amount then amount = others end
        if amount <= 0 or others <= 0 then return 0 end
        local keep = 1 - amount / others
        for k, s in pairs(h.shares) do
            if k ~= id and k ~= shelter and not (shelteredSet and shelteredSet[k]) then
                h.shares[k] = s * keep
            end
        end
    else
        if -mine > amount then amount = -mine end
        if amount >= 0 then return 0 end
        if others <= 1e-9 then
            local guildSheltered = shelter == GUILD or (shelteredSet ~= nil and shelteredSet[GUILD] == true)
            if guildSheltered then return 0 end
            -- Nobody else to give it to: the guild (the locals) take it
            h.shares[GUILD] = (h.shares[GUILD] or 0) - amount
        else
            local grow = 1 - amount / others
            for k, s in pairs(h.shares) do
                if k ~= id and k ~= shelter and not (shelteredSet and shelteredSet[k]) then
                    h.shares[k] = s * grow
                end
            end
        end
    end
    h.shares[id] = mine + amount
    self.shareVersion = self.shareVersion + 1
    return amount
end

--- Move up to `amount` of share from one holder to another directly.
---@param systemId integer
---@param from string
---@param to string
---@param amount number
---@return number moved
function Polities:move(systemId, from, to, amount)
    local h = self.hold[systemId]
    if not h or from == to or amount <= 0 then return 0 end
    local fromShare = h.shares[from] or 0
    if fromShare < amount then amount = fromShare end
    if amount <= 0 then return 0 end
    h.shares[from] = h.shares[from] - amount
    h.shares[to] = (h.shares[to] or 0) + amount
    self.shareVersion = self.shareVersion + 1
    return amount
end

--- How hard a system is to sway: 1 on the fringe, less toward a realm's
--- capital (Config.game.influence.resist). Frontier systems bordering a clan
--- are easier to sway than core capital neighbors.
---@param systemId integer
---@return number
function Polities:resist(systemId)
    local r = Config.game.influence.resist
    local owner = self:ownerOf(systemId)
    if not owner then return 1 end
    if owner.kind == PIRATE then return r.clan end
    if not owner.capital or owner.isPlayer then return 1 end
    local dist = self.capitalDist[owner.id]
    if not dist then
        dist = self:jumpsFrom(owner.capital)
        self.capitalDist[owner.id] = dist
    end
    local jumps = dist[systemId] or r.fringe
    local base = math.max(r.min, 1 - r.perJump * math.max(0, r.fringe - jumps))
    if jumps >= 2 then
        for _, nb in ipairs(self.adjacent[systemId] or {}) do
            local nbOwner = self:ownerOf(nb)
            if nbOwner and nbOwner.kind == PIRATE then
                return math.max(base, r.clan)
            end
        end
    end
    return base
end

--- The player's doings: `amount` of share to the player in a system (times
--- how hard it is to sway), and `spill` of it to each system next door.
--- `why` is kept for the system's ledger ("contracts", "trade"...).
---@param systemId integer
---@param amount number
---@param why string
---@return number gained here
function Polities:gain(systemId, amount, why)
    if not self.hold[systemId] or amount <= 0 then return 0 end
    local ic = Config.game.influence
    ---@param id integer
    ---@param a number
    ---@return number
    local function one(id, a)
        a = a * self:resist(id)
        local h = self.hold[id]
        ---@type table<string, number>
        local before = {}
        for k, s in pairs(h.shares) do if self.byId[k] and k ~= PLAYER_POLITY_ID then before[k] = s end end
        local moved = self:influence(id, PLAYER_POLITY_ID, a)
        for k, s in pairs(before) do
            local lost = s - (h.shares[k] or 0)
            if lost > 0 then self.taken[k] = (self.taken[k] or 0) + lost end
        end
        self.activeRound[id] = self.rounds
        local l = self.ledger[id] or {}
        l[why] = (l[why] or 0) + moved
        self.ledger[id] = l
        return moved
    end
    local here = one(systemId, amount)
    for _, nb in ipairs(self.adjacent[systemId] or {}) do
        if self.hold[nb] then one(nb, amount * ic.spill) end
    end
    return here
end

--- Turn generation's holds ({owner, control}) into shares: the owner its
--- control; of the rest, `guildCut` to the guild and the remainder to the
--- strongest neighbour of the other side (the guild, if none).
function Polities:seedShares()
    local c = cfg()
    local seeds = assert(self.seeds, "seedShares runs after generation")
    for id, sh in pairs(seeds) do
        local owner = self.byId[sh.owner]
        local rest = 1 - sh.control
        local shares = { [sh.owner] = sh.control }
        local other = owner.kind == SECURITY and PIRATE or SECURITY
        local best, bestControl = nil, 0
        for _, nb in ipairs(self.adjacent[id] or {}) do
            local ns = seeds[nb]
            if ns and self.byId[ns.owner].kind == other and ns.control > bestControl then
                best, bestControl = ns.owner, ns.control
            end
        end
        local toGuild = best and rest * c.guildCut or rest
        shares[GUILD] = toGuild
        if best then shares[best] = rest - toGuild end
        self.hold[id] = { owner = sh.owner, shares = shares }
    end
    self.seeds = nil
    self.shareVersion = self.shareVersion + 1
end

--- The realm or clan nearest `systemId` (in jumps) of a kind: the owner if
--- it is of that kind; otherwise the neighbour that patrols or raids it.
---@param kind string
---@param systemId integer
---@return Polity|nil
function Polities:nearestOf(kind, systemId)
    local owner = self:ownerOf(systemId)
    if owner and owner.kind == kind then return owner end
    local dist = self:jumpsFrom(systemId)
    local best, bestD = nil, math.huge
    for id, h in pairs(self.hold) do
        local p = self.byId[h.owner]
        local d = dist[id] or math.huge
        if p.kind == kind and (d < bestD or (d == bestD and best and self:controlOf(id) > self:controlOf(best))) then
            best, bestD = id, d
        end
    end
    return best and self.byId[self.hold[best].owner] or nil
end

--- The realm (kind Factions.Security) or clan (Factions.Pirate) in a
--- system, the current one if none given: its owner if of that kind, else
--- the nearest, the one that patrols or raids it. Nil for any other kind,
--- or before there is a galaxy.
---@param kind string
---@param systemId integer|nil
---@return Polity|nil
function Polities:present(kind, systemId)
    if kind ~= SECURITY and kind ~= PIRATE then return nil end
    if not next(self.hold) then return nil end
    local key = kind .. (systemId or self.currentId)
    local hit = self.cache[key]
    if hit == nil then
        hit = self:nearestOf(kind, systemId or self.currentId) or false
        self.cache[key] = hit
    end
    return hit or nil
end

--- The hostility level (Config.game.hostility.levels) a system's hold
--- makes: from the owner's share and its margin over the strongest rival.
---@param systemId integer
---@return integer
function Polities:hostilityOf(systemId)
    local c = cfg().levels
    local h = self.hold[systemId]
    local owner = h and self.byId[h.owner]
    if not owner then return Config.game.hostility.homeLevel end
    local share = h.shares[owner.id] or 0
    local _, rivalShare = self:rival(systemId, owner.id)
    local firm = share - rivalShare >= c.margin
    if owner.kind == PIRATE then
        if firm and c.interdictedFrom and share >= c.interdictedFrom then return 5 end
        return (share >= c.lawlessFrom and firm) and 4 or 3
    end
    if share >= c.secureFrom and firm and not owner.isPlayer then
        if systemId == 1 and self.homeLevel then return self.homeLevel end
        return 1
    end
    return (share >= c.guardedFrom and firm) and 2 or 3
end

--- Each system's hostility from its hold; the system being played keeps
--- the level it was populated for until it is left.
---@param keepCurrent boolean|nil
function Polities:applyHostility(keepCurrent)
    if not self.galaxy then return end
    for _, system in ipairs(self.galaxy.systems) do
        if not (keepCurrent and system.id == self.currentId) then
            system.hostility = self:hostilityOf(system.id)
        end
    end
end

--- Tell the player: news of the border war (to the log), or `urgent`, a
--- blow to their own faction (a banner too).
---@param text string
---@param color number[]
---@param systemId integer|nil where it happened
---@param urgent boolean|string|nil true: to the log as urgent; "alert": a banner
function Polities:say(text, color, systemId, urgent)
    if self.announce then self.announce(text, color, systemId, urgent) end
    Log.Info("Polities: %s", text)
end

--- Return recent border-raid metadata for `systemId` if hit within `maxRounds`
--- (default 6) of `self.rounds`, or nil.
---@param systemId integer
---@param maxRounds integer|nil
---@return { round: integer, attacker: string|nil, attackerName: string|nil, age: integer }|nil
function Polities:recentRaid(systemId, maxRounds)
    local h = self.hold[systemId]
    if not h or not h.lastRaidRound then return nil end
    local age = self.rounds - h.lastRaidRound
    if age < 0 or age > (maxRounds or 6) then return nil end
    local att = h.lastRaidAttacker and self.byId[h.lastRaidAttacker] or nil
    return {
        round = h.lastRaidRound,
        attacker = h.lastRaidAttacker,
        attackerName = att and att.name or nil,
        age = age,
    }
end

--- Return recent territory-capture metadata for `systemId` if transferred within
--- `maxRounds` (default 8) of `self.rounds`, or nil.
---@param systemId integer
---@param maxRounds integer|nil
---@return { round: integer, prevOwner: string|nil, prevOwnerName: string|nil, owner: string, age: integer }|nil
function Polities:recentCapture(systemId, maxRounds)
    local h = self.hold[systemId]
    if not h or not h.since then return nil end
    local age = self.rounds - h.since
    if age < 0 or age > (maxRounds or 8) then return nil end
    local prev = h.prevOwner and self.byId[h.prevOwner] or nil
    return {
        round = h.since,
        prevOwner = h.prevOwner,
        prevOwnerName = prev and prev.name or nil,
        owner = h.owner,
        age = age,
    }
end

--- Summarize the current border-war state of `systemId` for comms and UI.
---@param systemId integer
---@return "raided"|"captured"|"contested"|"peaceful" tag, string summary
function Polities:warStatus(systemId)
    local raid = self:recentRaid(systemId)
    if raid then
        local by = raid.attackerName and (" by " .. raid.attackerName) or ""
        return "raided", "under border raid" .. by
    end
    local cap = self:recentCapture(systemId)
    if cap then
        local from = cap.prevOwnerName and (" from " .. cap.prevOwnerName) or ""
        return "captured", "recently captured" .. from
    end
    local h = self.hold[systemId]
    if h then
        if h.leader ~= nil or self:hostilityOf(systemId) == 3 then
            return "contested", "a contested border front"
        end
        local hostile = self:pressureOn(systemId, "hostile")
        if hostile ~= nil then
            return "contested", "under active frontier watch"
        end
    end
    return "peaceful", "stable"
end

---@class (exact) PolityWarContext
---@field tag "raided"|"captured"|"contested"|"peaceful"
---@field summary string
---@field atWar boolean
---@field attackerName string|nil
---@field prevOwnerName string|nil

--- Query combined border-war state for `systemId` (war status, recent raid with
--- truce filtering, recent capture, and active polity/neighbor wars).
---@param systemId integer|nil
---@return PolityWarContext
function Polities:getWarContext(systemId)
    ---@type PolityWarContext
    local ctx = {
        tag = "peaceful",
        summary = "stable",
        atWar = false,
    }
    if not systemId then return ctx end
    local owner = self:ownerOf(systemId)
    local tag, summary = self:warStatus(systemId)
    if tag == "raided" or tag == "captured" or tag == "contested" or tag == "peaceful" then
        ctx.tag = tag
    end
    if type(summary) == "string" and #summary > 0 then
        ctx.summary = summary
    end
    local raid = self:recentRaid(systemId)
    if raid then
        local truced = owner and owner.id and raid.attacker and self:isTruce(owner.id, raid.attacker)
        if not truced then
            ctx.attackerName = raid.attackerName
        end
    end
    local cap = self:recentCapture(systemId)
    if cap then
        ctx.prevOwnerName = cap.prevOwnerName
    end
    if owner and owner.id and type(self.list) == "table" then
        for _, other in ipairs(self.list) do
            if other and other.id and other.id ~= owner.id
                and other.kind == owner.kind
                and self:isAtWar(owner.id, other.id)
            then
                ctx.atWar = true
                break
            end
        end
        if not ctx.atWar and self.galaxy and self.galaxy.systems and self.galaxy.links then
            local sys = self.galaxy.systems[systemId]
            for _, linkId in ipairs(sys and sys.links or {}) do
                local link = self.galaxy.links[linkId]
                local nbId = link and (link.a == systemId and link.b or (link.b == systemId and link.a or nil)) or nil
                local nbOwner = nbId and self:ownerOf(nbId) or nil
                if nbOwner and nbOwner.id and nbOwner.id ~= owner.id and self:isAtWar(owner.id, nbOwner.id) then
                    ctx.atWar = true
                    break
                end
            end
        end
    end
    return ctx
end

--- A system changes hands: the new owner holds at least `flipTo` of it.
---@param systemId integer
---@param to Polity
function Polities:transfer(systemId, to)
    local h = self.hold[systemId]
    local from = self.byId[h.owner]
    local have = h.shares[to.id] or 0
    if have < cfg().flipTo then self:influence(systemId, to.id, cfg().flipTo - have, SHELTER_PLAYER_GUILD) end
    h.prevOwner = from and from.id or nil
    h.owner, h.since, h.leader, h.lead = to.id, self.rounds, nil, nil
    self.cache = {}
    self.shareVersion = self.shareVersion + 1
    local name = self.galaxy and self.galaxy.systems[systemId].name or ("system " .. systemId)
    local marketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
    if marketEvents and marketEvents.triggerPolityWar then
        marketEvents:triggerPolityWar(systemId, "capture", {
            systemName = name,
            ownerName = to.name,
            prevOwnerName = from and from.name or nil,
        })
    end
    local idx = systemId + self.rounds
    local captureLine = PolityDoctrines.dispatch(to.lore, "capture", idx, {
        polity = to.name,
        name = to.name,
        short = to.short,
        trooper = to.trooper or (to.kind == PIRATE and "Raider" or "Patrol"),
        system = name,
        rival = from and from.name or "the previous garrison",
    })
    if not captureLine then
        if to.kind == PIRATE then
            captureLine = string.format("%s has fallen to %s (it was held by %s).",
                name, to.name, from and from.name or "the previous garrison")
        else
            captureLine = string.format("%s has driven %s out of %s.",
                to.name, from and from.name or "the previous garrison", name)
        end
    end
    local lossLine = from and from.lore and PolityDoctrines.dispatch(from.lore, "loss", idx, {
        polity = from.name,
        name = from.name,
        short = from.short,
        trooper = from.trooper or (from.kind == PIRATE and "Raider" or "Patrol"),
        system = name,
        rival = to.name,
    }) or nil
    local headline = lossLine and (captureLine .. " " .. lossLine) or captureLine
    if from and from.kind == SECURITY and to.kind == PIRATE and self.guild and self.guild.lore then
        local guildLoss = PolityDoctrines.dispatch(self.guild.lore, "loss", idx, {
            polity = self.guild.name,
            name = self.guild.name,
            short = self.guild.short,
            trooper = "Factor",
            system = name,
            rival = to.name,
        })
        if guildLoss then
            headline = headline .. " " .. guildLoss
        end
    end
    if from and from.id ~= to.id then
        local dc = cfg().diplomacy
        self:addExhaustion(to.id, dc.exhaustionTransferWinner)
        self:addExhaustion(from.id, dc.exhaustionTransferLoser)
    end
    self:say(headline, to.color, systemId)
    if systemId == self.currentId and self.onHostilityChange then
        self.onHostilityChange()
    end
end

--- How much of an attacker's weight its gate lets through (Gatefire).
---@param from integer
---@param to integer
---@return number 0..1
local function throughGate(from, to)
    local Gatefire = Loaded.get("Modules.Navigation.Managers.Gatefire")
    return Gatefire and Gatefire.warWeight(from, to) or 1
end

--- The strongest neighbour matching `filter` round a system, and the total
--- pressure of matching neighbours (sum of their owners' shares).
--- `filter` may be `"hostile"` (neighbours at war with the owner), `"friendly"`
--- (own neighbouring systems or neighbours in `pact`/`alliance`), or a polity
--- kind (`"security"` / `"pirate"`) for legacy callers.
---@param systemId integer
---@param filter string
---@return Polity|nil, number pressure
function Polities:pressureOn(systemId, filter)
    local sh = self.hold[systemId]
    local owner = sh and self.byId[sh.owner] or nil
    ---@type table<string, number>
    local by = {}
    ---@type Polity|nil
    local best = nil
    local bestP, total = 0, 0
    local dc = cfg().diplomacy
    for _, nb in ipairs(self.adjacent[systemId] or {}) do
        local h = self.hold[nb]
        local p = h and self.byId[h.owner]
        if p and not p.isPlayer then
            local match = false
            local weight = 1.0
            if filter == "hostile" then
                match = owner ~= nil and self:isAtWar(owner.id, p.id)
            elseif filter == "friendly" then
                if owner and self:isFriendlyStance(owner.id, p.id) then
                    match = true
                    if p.id ~= owner.id and self:stance(owner.id, p.id) == "alliance" then
                        weight = dc.allianceSupportMult
                    end
                end
            else
                match = p.kind == filter
            end
            if match then
                -- (what can't get through the gate doesn't press the border)
                if filter == "hostile" then weight = weight * throughGate(nb, systemId) end
                local s = (h.shares[h.owner] or 0) * weight
                by[p.id] = (by[p.id] or 0) + s
                total = total + s
                if by[p.id] > bestP or (by[p.id] == bestP and best and p.id < best.id) then
                    best, bestP = p, by[p.id]
                end
            end
        end
    end
    return best, total
end

--- Whether a system falls: a rival's share (never the player's; they
--- claim) past the owner's by `flipMargin` for `flipRounds` rounds in a
--- row. A capital never falls, nor a system taken `grace` rounds ago.
---@param systemId integer
---@return boolean
function Polities:settle(systemId)
    local c = cfg()
    local h = self.hold[systemId]
    if not h then return false end
    local owner = self.byId[h.owner]
    local rivalId, rivalShare = self:rival(systemId, h.owner)
    if rivalId == PLAYER_POLITY_ID then
        -- The player leads by the share of the next rival instead
        local nextId, nextShare = nil, 0
        for id, s in pairs(h.shares) do
            if id ~= h.owner and id ~= PLAYER_POLITY_ID and self.byId[id] and s > nextShare then nextId, nextShare = id, s end
        end
        rivalId, rivalShare = nextId, nextShare
    end
    local ahead = rivalId and rivalShare > (h.shares[h.owner] or 0) + c.flipMargin
    if not ahead or owner.capital == systemId or (h.since and self.rounds - h.since < c.grace) then
        h.leader, h.lead = nil, nil
        return false
    end
    if h.leader == rivalId then h.lead = (h.lead or 0) + 1 else h.leader, h.lead = rivalId, 1 end
    if h.lead < c.flipRounds then return false end
    self:transfer(systemId, self.byId[rivalId])
    return true
end

--- Whether the player's share leads a system (the guild's too, by
--- `flipMargin`), and for how many rounds: a claim opens at `claimRounds`.
---@param systemId integer
---@return boolean leads, integer rounds
function Polities:playerLeads(systemId)
    local h = self.hold[systemId]
    if not h or h.owner == PLAYER_POLITY_ID then return false, 0 end
    local mine = h.shares[PLAYER_POLITY_ID] or 0
    for id, s in pairs(h.shares) do
        if id ~= PLAYER_POLITY_ID and s + cfg().flipMargin > mine then return false, 0 end
    end
    return true, h.playerLead or 0
end

--- How firmly a realm can hold a system: less the farther from its capital,
--- shifted by its doctrine's `targetDelta`.
---@param owner Polity
---@param systemId integer
---@return number
function Polities:realmTarget(owner, systemId)
    local c = cfg()
    if owner.capital == systemId then return 1 end
    local dist = self.capitalDist[owner.id]
    if not dist then
        dist = owner.capital and self:jumpsFrom(owner.capital) or {}
        self.capitalDist[owner.id] = dist
    end
    local base = math.max(c.realmTarget.min, 1 - c.realmTarget.perJump * (dist[systemId] or 4))
    local mod = self:modifiersOf(owner)
    return math.max(0.35, math.min(0.98, base + mod.targetDelta))
end

--- Diminishing pressure factor on recently captured systems so newly flipped
--- borders consolidate instead of immediately ping-ponging back.
---@param h SystemHold
---@param grace integer
---@return number
function Polities:consolidationFactor(h, grace)
    if not h.since or grace <= 0 then return 1 end
    local window = grace * 1.5
    local age = self.rounds - h.since
    if age < 0 then return 0.15 end
    if age >= window then return 1 end
    return 0.15 + 0.85 * (age / window)
end

--- One round of the border war, every system but the one being played:
--- each owner's share drifts toward what it can keep, and the strongest
--- neighbour of the other side takes share by its pressure; then each clan
--- may raid one realm system next to its own and each realm may purge one
--- clan system next to its own (mostly the weakest there, so a campaign
--- follows through), taking share from the owner. The player's share fades
--- where they did nothing this round. Then who leads is settled.
---@param rng RNG
function Polities:tick(rng)
    local c = cfg()
    local ic = Config.game.influence
    local gMod = self:modifiersOf(GUILD)
    local guildTarget = clamp01(ic.guildTarget + gMod.targetDelta)
    self.rounds = self.rounds + 1
    ---@type integer[]
    local ids = {}
    for id in pairs(self.hold) do ids[#ids + 1] = id end
    table.sort(ids)
    ---@type table<integer, boolean>
    local played = {}
    local dc = cfg().diplomacy
    ---@type table<string, number>
    local borderEx = {}
    for _, id in ipairs(ids) do
        local h = self.hold[id]
        local owner = self.byId[h.owner]
        if id ~= self.currentId then
            played[id] = true
            local share = h.shares[owner.id] or 0
            local ownerMod = self:modifiersOf(owner)
            local pressScale = self:consolidationFactor(h, c.grace)
            local guildLossMult, guildRegenBoost = self:guildDefense(id, ownerMod)
            if owner.isPlayer then
                -- The player's hold pulls toward nothing: it is what they do.
                -- Neighbours actively at war with the player press the border.
                local attacker, pressure = self:pressureOn(id, "hostile")
                if attacker then
                    local attackerMod = self:modifiersOf(attacker)
                    local rate = attacker.kind == PIRATE
                        and (c.raid * attackerMod.raidMult)
                        or (c.patrol * attackerMod.patrolMult)
                    -- (less under a Bastion Doctrine, and where a scanner array watches)
                    local moved = self:move(id, owner.id, attacker.id, rate * pressure * pressScale * guildLossMult
                        * require("Modules.NPC.SovereignResearch"):borderLoss(id))
                    if moved > 0 then
                        borderEx[owner.id] = math.min(dc.exhaustionBorderCap, (borderEx[owner.id] or 0) + dc.exhaustionBorder)
                        borderEx[attacker.id] = math.min(dc.exhaustionBorderCap, (borderEx[attacker.id] or 0) + dc.exhaustionBorder)
                    end
                end
            elseif owner.kind == SECURITY then
                local regenDelta = c.regen * ownerMod.regenMult * (self:realmTarget(owner, id) - share)
                if regenDelta > 0 then regenDelta = regenDelta * guildRegenBoost end
                self:influence(id, owner.id, regenDelta, SHELTER_PLAYER_GUILD)
                local attacker, pressure = self:pressureOn(id, "hostile")
                if attacker then
                    local attackerMod = self:modifiersOf(attacker)
                    local capDist = owner.capital and self.capitalDist[owner.id]
                    local coreShield = (capDist and capDist[id] == 1) and 0.65 or 1.0
                    local defMult = ownerMod.defenseMult or 1.0
                    local rate = (attacker.kind == PIRATE
                        and (c.raid * attackerMod.raidMult)
                        or (c.patrol * attackerMod.patrolMult)) / defMult
                    local moved = self:move(id, owner.id, attacker.id,
                        rate * pressure * pressScale * coreShield * guildLossMult)
                    if moved > 0 then
                        borderEx[owner.id] = math.min(dc.exhaustionBorderCap, (borderEx[owner.id] or 0) + dc.exhaustionBorder)
                        borderEx[attacker.id] = math.min(dc.exhaustionBorderCap, (borderEx[attacker.id] or 0) + dc.exhaustionBorder)
                    end
                end
                local _, friends = self:pressureOn(id, "friendly")
                if friends > 0 then
                    self:influence(id, owner.id, c.support * ownerMod.supportMult * friends, SHELTER_PLAYER_GUILD)
                end
            else
                local clanTarget = math.max(0.45, math.min(0.95, c.clanTarget + ownerMod.targetDelta))
                local regenDelta = c.regen * ownerMod.regenMult * (clanTarget - share)
                if regenDelta > 0 then regenDelta = regenDelta * guildRegenBoost end
                self:influence(id, owner.id, regenDelta, SHELTER_PLAYER_GUILD)
                local attacker, pressure = self:pressureOn(id, "hostile")
                if attacker then
                    local attackerMod = self:modifiersOf(attacker)
                    local seatShield = 1.0
                    if owner.seat then
                        local sDist = self.capitalDist[owner.id]
                        if not sDist then
                            sDist = self:jumpsFrom(owner.seat)
                            self.capitalDist[owner.id] = sDist
                        end
                        if sDist[id] == 1 then seatShield = 0.75 end
                    end
                    local defMult = ownerMod.defenseMult or 1.0
                    local rate = (attacker.kind == PIRATE
                        and (c.raid * attackerMod.raidMult)
                        or (c.patrol * attackerMod.patrolMult)) / defMult
                    local moved = self:move(id, owner.id, attacker.id,
                        rate * pressure * pressScale * seatShield * guildLossMult)
                    if moved > 0 then
                        borderEx[owner.id] = math.min(dc.exhaustionBorderCap, (borderEx[owner.id] or 0) + dc.exhaustionBorder)
                        borderEx[attacker.id] = math.min(dc.exhaustionBorderCap, (borderEx[attacker.id] or 0) + dc.exhaustionBorder)
                    end
                end
                local _, friends = self:pressureOn(id, "friendly")
                if friends > 0 then
                    self:influence(id, owner.id, c.support * ownerMod.supportMult * friends, SHELTER_PLAYER_GUILD)
                end
            end
            self:influence(id, owner.id, (rng:getUniform() * 2 - 1) * c.noise, SHELTER_PLAYER_GUILD)
            -- The guild's share drifts toward its doctrine-adjusted target
            local g = h.shares[GUILD] or 0
            local guildRate = ic.guildRegen * gMod.regenMult * gMod.guildProtection
                * (0.5 + 0.5 * ownerMod.guildProtection)
            self:influence(id, GUILD, guildRate * (guildTarget - g), PLAYER_POLITY_ID)
        end
        -- The player's share fades where they did nothing this round
        local mine = h.shares[PLAYER_POLITY_ID] or 0
        if mine > 0 and h.owner ~= PLAYER_POLITY_ID and (self.activeRound[id] or -1) < self.rounds - 1 then
            self:influence(id, PLAYER_POLITY_ID, -mine * ic.decay)
        end
        local l = self.ledger[id]
        if l then
            for k, v in pairs(l) do
                l[k] = v * ic.ledgerKeep
                if math.abs(l[k]) < 1e-4 then l[k] = nil end
            end
        end
    end

    for pid, ex in pairs(borderEx) do
        self:addExhaustion(pid, ex)
    end

    for k, v in pairs(self.taken) do
        self.taken[k] = v * ic.takenKeep
        if self.taken[k] < 1e-4 then self.taken[k] = nil end
    end

    -- Campaigns: a strike on one system across the border against an active war enemy
    ---@type { text: string, color: number[], systemId: integer, hit: number }[]
    local npcRaidCandidates = {}
    for _, polity in ipairs(self.list) do
        local strike = polity.kind == PIRATE and c.raids or c.purges
        local pMod = self:modifiersOf(polity)
        local chance = clamp01(strike.chance * pMod.strikeChanceMult)
        if not polity.isPlayer and rng:getUniform() < chance then
            ---@type { id: integer, from: number }[]
            local targets = {}
            for _, id in ipairs(ids) do
                local h = self.hold[id]
                if h.owner == polity.id then
                    for _, nb in ipairs(self.adjacent[id]) do
                        local nh = self.hold[nb]
                        local nOwner = self.byId[nh.owner]
                        local settled = not nh.since or self.rounds - nh.since >= c.grace
                        local rival = nOwner ~= nil and self:isAtWar(polity.id, nOwner.id)
                        local protected = nOwner ~= nil and (nOwner.capital == nb or nOwner.seat == nb)
                        if nb ~= self.currentId and settled and rival and not protected
                            and throughGate(id, nb) > 0 then
                            targets[#targets + 1] = { id = nb, from = h.shares[h.owner] or 0 }
                        end
                    end
                end
            end
            if #targets > 0 then
                -- Mostly the weakest across the border (a campaign follows
                -- through), now and then anywhere along it
                local t = targets[rng:getInt(1, #targets)]
                local focus = clamp01(strike.focus * pMod.strikeFocusMult)
                if rng:getUniform() < focus then
                    for _, other in ipairs(targets) do
                        if self:controlOf(other.id) < self:controlOf(t.id) then t = other end
                    end
                end
                local targetOwner = self.byId[self.hold[t.id].owner]
                local targetMod = self:modifiersOf(targetOwner)
                local targetGuildLoss = self:guildDefense(t.id, targetMod)
                local targetCapDist = targetOwner.kind == SECURITY and targetOwner.capital
                    and self.capitalDist[targetOwner.id]
                local targetSeatDist = targetOwner.kind == PIRATE and targetOwner.seat
                    and self.capitalDist[targetOwner.id]
                local targetCoreShield = (targetCapDist and targetCapDist[t.id] == 1) and 0.65
                    or ((targetSeatDist and targetSeatDist[t.id] == 1) and 0.75 or 1.0)
                local hit = (strike.hit[1] + rng:getUniform() * (strike.hit[2] - strike.hit[1]))
                    * (0.5 + 0.5 * t.from) * pMod.strikeHitMult
                    * self:consolidationFactor(self.hold[t.id], c.grace) * targetCoreShield * targetGuildLoss
                local Research = require("Modules.NPC.SovereignResearch")
                local watched = targetOwner.isPlayer and Research:hasArray(t.id)
                if targetOwner.isPlayer then hit = hit * Research:borderLoss(t.id) end
                hit = self:move(t.id, targetOwner.id, polity.id, hit)
                local sysName = self.galaxy and self.galaxy.systems[t.id].name or tostring(t.id)
                if hit > 0 then
                    local th = self.hold[t.id]
                    th.lastRaidRound = self.rounds
                    th.lastRaidAttacker = polity.id
                    self:addExhaustion(polity.id, dc.exhaustionStrikeAttacker)
                    self:addExhaustion(targetOwner.id, dc.exhaustionStrikeDefender)
                    local marketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
                    if marketEvents and marketEvents.triggerPolityWar then
                        marketEvents:triggerPolityWar(t.id, "raid", {
                            systemName = sysName,
                            attackerName = polity.name,
                            ownerName = targetOwner and targetOwner.name or nil,
                        })
                    end
                end
                -- The fighting may leave wreckage there to find
                local salvageSites = package.loaded["Modules.Exploration.Managers.SalvageSites"]
                if salvageSites and salvageSites.recordBattle then
                    salvageSites:recordBattle(t.id, rng)
                end
                local raidLine = PolityDoctrines.dispatch(polity.lore, "raid", t.id + self.rounds, {
                    polity = polity.name,
                    name = polity.name,
                    short = polity.short,
                    trooper = polity.trooper or (polity.kind == PIRATE and "Raider" or "Patrol"),
                    system = sysName,
                    rival = targetOwner and targetOwner.name or "local forces",
                })
                local lossPts = math.floor(hit * 100 + 0.5)
                if watched then
                    -- The array saw them coming: a banner, and half the loss
                    local msg = raidLine
                        and string.format("Scanner array at %s blunted a strike: %s Your hold fell by only %s.",
                            sysName, raidLine, Copy.plural(lossPts, "point"))
                        or string.format("Your scanner array at %s caught %s's raid: your hold there fell by "
                            .. "only %s.", sysName, polity.name, Copy.plural(lossPts, "point"))
                    self:say(msg, { 1.0, 0.6, 0.3 }, t.id, "alert")
                elseif targetOwner.isPlayer then
                    local msg = raidLine
                        and string.format("%s Your hold there fell by %s.", raidLine, Copy.plural(lossPts, "point"))
                        or string.format("%s raided %s: your hold there fell by %s.",
                            polity.name, sysName, Copy.plural(lossPts, "point"))
                    self:say(msg, { 1.0, 0.38, 0.30 }, t.id, true)
                else
                    local msg = raidLine or string.format("%s raided %s.", polity.name, sysName)
                    if hit > 0 then
                        npcRaidCandidates[#npcRaidCandidates + 1] = {
                            text = msg,
                            color = polity.color,
                            systemId = t.id,
                            hit = hit,
                        }
                    else
                        Log.Info("Polities: %s (-%.2f)", msg, hit)
                    end
                end
            end
        end
    end

    -- Surface at most one NPC-vs-NPC border raid per round into MarketNews
    -- (rotating deterministically by round so realms and clans share coverage
    -- without disturbing the border-war RNG stream or flooding the news buffer).
    if #npcRaidCandidates > 0 then
        local pickedIdx = ((math.max(1, self.rounds) - 1) % #npcRaidCandidates) + 1
        for i, cand in ipairs(npcRaidCandidates) do
            if i == pickedIdx then
                self:say(cand.text, cand.color, cand.systemId, nil)
            else
                Log.Info("Polities: %s (-%.2f)", cand.text, cand.hit)
            end
        end
    end

    -- A realm capital or pirate clan seat keeps its defensive floor
    for _, polity in ipairs(self.list) do
        local stronghold = polity.capital or polity.seat
        local h = stronghold and self.hold[stronghold]
        if stronghold and h and h.owner == polity.id and (h.shares[polity.id] or 0) < c.capitalFloor then
            self:influence(stronghold, polity.id, c.capitalFloor - (h.shares[polity.id] or 0), SHELTER_PLAYER_GUILD)
        end
    end
    for _, id in ipairs(ids) do
        if played[id] then self:settle(id) end
        local leads = self:playerLeads(id)
        local h = self.hold[id]
        local was = h.playerLead or 0
        h.playerLead = leads and was + 1 or nil
        if leads and was + 1 == Config.game.influence.claimRounds and self.onPlayerLead then
            self.onPlayerLead(id)
        end
    end
    self:keepClansAlive(rng)
    self:updateDiplomacy(rng)
    self:applyHostility(true)
end

--- Pirates never die out: with fewer than `minClanSystems` clan systems, a
--- clan rises again in the weakest realm system that is not a capital.
---@param rng RNG
function Polities:keepClansAlive(rng)
    local c = cfg()
    local clanHeld, weakest, weakestControl = 0, nil, math.huge
    for id, h in pairs(self.hold) do
        local owner = self.byId[h.owner]
        local share = h.shares[h.owner] or 0
        if owner.kind == PIRATE then
            clanHeld = clanHeld + 1
        elseif owner.capital ~= id and id ~= self.currentId and not owner.isPlayer and share < weakestControl then
            weakest, weakestControl = id, share
        end
    end
    if clanHeld >= c.minClanSystems or not weakest then return end
    ---@type Polity[]
    local clans = {}
    for _, p in ipairs(self.list) do
        if p.kind == PIRATE then clans[#clans + 1] = p end
    end
    if #clans == 0 then return end
    local clan = clans[rng:getInt(1, #clans)]
    self:transfer(weakest, clan)
end

--- Each step: a round of the border war every `tick` seconds.
---@param dt number
---@param seed GameSeed
function Polities:update(dt, seed)
    if not self.galaxy then return end
    self.clock = self.clock + dt
    local every = cfg().tick
    if self.clock >= every then
        self.clock = self.clock - every
        self:tick(RNG.Create(seed + (self.rounds + 1) * 7919))
    end
end

--- The player's doings in a system move its shares: positive toward its
--- realm (the owner, or the realm that patrols it), negative toward the
--- clans.
---@param systemId integer
---@param lawward number
function Polities:shift(systemId, lawward)
    local h = self.hold[systemId]
    if not h or lawward == 0 then return end
    local owner = self.byId[h.owner]
    local want = lawward > 0 and SECURITY or PIRATE
    if owner.kind == want and not owner.isPlayer then
        self:influence(systemId, owner.id, math.abs(lawward))
    else
        local to = self:nearestOf(want, systemId)
        if to and to.id ~= owner.id then self:move(systemId, owner.id, to.id, math.abs(lawward)) end
    end
end

--- The player destroyed a ship of `faction` in the system being played.
--- A player who lives by piracy (Influence.terrorizes) takes the share
--- for themselves: the system fears them. Anyone else's kills firm up the
--- side they fight for.
---@param faction string
function Polities:onPlayerKill(faction)
    local c = cfg()
    local polity = self.byId[faction]
    local kind = polity and polity.kind or faction
    local Influence = require("Modules.NPC.Influence")
    if faction ~= PLAYER_POLITY_ID and Influence.terrorizes() then
        Influence.terror(kind)
        return
    end
    if kind == PIRATE then
        self:shift(self.currentId, c.killShift)
    elseif kind == SECURITY then
        self:shift(self.currentId, -c.securityKillShift)
    end
end

--- A pirate hideout found out in the system being played.
function Polities:onHideoutRevealed()
    self:shift(self.currentId, cfg().hideoutShift)
    self:gain(self.currentId, Config.game.influence.gains.hideout, "intel")
end

--- The player arrives in a system (or leaves the last one): the one left
--- is decided now, with what the player did there.
---@param systemId integer
function Polities:enter(systemId)
    local left = self.currentId
    self.currentId = systemId
    if left ~= systemId and self.hold[left] then
        self:settle(left)
        if self.galaxy then self.galaxy.systems[left].hostility = self:hostilityOf(left) end
    end
end

---@param polityId string
---@return integer systems held
function Polities:heldBy(polityId)
    if self.heldCountVersion ~= self.shareVersion then
        ---@type table<string, integer>
        local counts = {}
        for _, h in pairs(self.hold) do
            local owner = h.owner
            if owner then
                counts[owner] = (counts[owner] or 0) + 1
            end
        end
        self.heldCountCache = counts
        self.heldCountVersion = self.shareVersion
    end
    return self.heldCountCache[polityId] or 0
end

--- A line about who holds a system, e.g. "Held: the Thalarion Concord (72%)".
---@param systemId integer
---@return string|nil text, number[]|nil color
function Polities:describe(systemId)
    local owner = self:ownerOf(systemId)
    if not owner then return nil, nil end
    local pct = math.floor(self:controlOf(systemId) * 100 + 0.5)
    local what = owner.kind == PIRATE and "Pirate-held" or (owner.capital == systemId and "Capital" or "Held")
    return string.format("%s: %s (%d%% share)", what, owner.name, pct), owner.color
end

------------------------------------------------------------------------------
-- Saving: who holds what (the names come back from the seed)

---@return PolitiesSave
function Polities:snapshot()
    ---@type PolitiesHoldSave[]
    local systems = {}
    for id, h in pairs(self.hold) do
        ---@type table<string, number>
        local shares = {}
        for k, s in pairs(h.shares) do shares[k] = s end
        systems[#systems + 1] = {
            id = id,
            owner = h.owner,
            shares = shares,
            since = h.since,
            leader = h.leader,
            lead = h.lead,
            playerLead = h.playerLead,
            lastRaidRound = h.lastRaidRound,
            lastRaidAttacker = h.lastRaidAttacker,
            prevOwner = h.prevOwner,
        }
    end
    table.sort(systems, function(a, b) return a.id < b.id end)
    local pp = self.byId[PLAYER_POLITY_ID]
    local playerPolity = pp and {
        name = pp.name,
        short = pp.short,
        color = pp.color,
        capital = pp.capital,
        kind = pp.kind,
    } or nil
    ---@type table<string, DiplomacyRelation>
    local diplomacy = {}
    for k, rel in pairs(self.diplomacy) do
        diplomacy[k] = { stance = rel.stance, truceUntil = rel.truceUntil, since = rel.since }
    end
    ---@type table<string, number>
    local warExhaustion = {}
    for id, ex in pairs(self.warExhaustion) do
        warExhaustion[id] = ex
    end
    return {
        clock = self.clock,
        rounds = self.rounds,
        systems = systems,
        playerPolity = playerPolity,
        diplomacy = diplomacy,
        warExhaustion = warExhaustion,
    }
end

--- Kept until the galaxy is generated (`generate` puts it back).
---@param state PolitiesSave
function Polities:restore(state)
    self.pending = state
    self.shareVersion = self.shareVersion + 1
end

return Polities
