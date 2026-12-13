local FactionNames = require("Modules.NPC.FactionNames")

--- The galaxy's powers and who holds which system (Config.game.polities).
---
--- Realms are lawful: each holds a constellation of systems round its
--- capital, its navy the system's security. Pirate clans hold the fringes,
--- the systems the realms could not reach, and raid the realms' borders.
--- The merchants' guild trades everywhere and holds nothing.
---
--- Each system has an owner and a control (0..1): how firm the owner's hold
--- is. The system's hostility level follows from them (a realm's core is
--- Secure, its edge Guarded or Contested; a clan's system Lawless or
--- Contested). Every `tick` seconds the borders are fought over: realms
--- firm up their hold, clans raid the realm systems next to theirs and
--- realms press the clan systems next to theirs; a system whose control
--- falls below `flipBelow` goes to the strongest neighbour of the other
--- side. The player's kills shift the control of the system they are in,
--- and that system is only decided once they leave it (its NPCs were
--- populated for its level on arrival).
---
--- Each realm and clan is a faction of its own (Factions.lua), its id the
--- ships' team and the key of the player's standing with it. `present`
--- says which realm or clan of a kind is in a system, so which one a ship
--- spawned there belongs to.
---@class Polities
local Polities = {
    ---@type Polity[]
    list = {},
    ---@type table<string, Polity>
    byId = {},
    ---@type table<integer, SystemHold> by system id
    hold = {},
    ---@type {name: string, short: string, color: number[]}|nil the merchants' guild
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
    ---@type table|nil a save's holds, put back when the galaxy is generated
    pending = nil,
    ---@type integer|nil the start's own level for the home system (the Sandbox's Peaceful)
    homeLevel = nil,
    ---@type fun(text: string, color: number[])|nil
    announce = nil,
}

---@class Polity
---@field id string "p1", "p2", ...: the key the player's standing is kept under
---@field kind string Factions.Security (a realm) or Factions.Pirate (a clan)
---@field name string
---@field short string for ship labels
---@field trooper string|nil a realm's word for its navy's ships
---@field color number[]
---@field capital integer|nil a realm's capital system (never taken)
---@field line string|nil its gear line (Config.game.factionGear.lines; Modules/NPC/FactionRanks.lua)
---@field isPlayer boolean|nil true for the player's own founded faction

---@class SystemHold
---@field owner string polity id
---@field control number 0..1
---@field since integer|nil the round it changed hands (no strikes on it for `grace` rounds)

local SECURITY, PIRATE = "security", "pirate"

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
    self.pending, self.homeLevel = nil, nil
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

local PLAYER_POLITY_ID = "player_polity"

---@param kind string
---@param fields {name: string, short: string, color: number[], trooper: string|nil, capital: integer|nil, id?: string, isPlayer?: boolean}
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
        isPlayer = fields.isPlayer,
    }
    self.list[#self.list + 1] = polity
    self.byId[polity.id] = polity
    return polity
end

--- Register or update the player's own faction as a first-class Polity.
---@param name string
---@param short string
---@param color number[] { r, g, b }
---@param capital integer|nil
---@return Polity
function Polities:registerPlayerPolity(name, short, color, capital)
    local existing = self.byId[PLAYER_POLITY_ID]
    if existing then
        existing.name = name
        existing.short = short
        existing.color = color
        if capital then existing.capital = capital end
        self.cache = {}
        return existing
    end
    local p = self:add(SECURITY, {
        id = PLAYER_POLITY_ID,
        name = name,
        short = short,
        trooper = short .. " Patrol",
        color = color,
        capital = capital,
        isPlayer = true,
    })
    self.cache = {}
    return p
end

--- Transfer a star system directly to the player's polity.
---@param systemId integer
---@param control number|nil
---@return boolean ok
function Polities:claimForPlayer(systemId, control)
    local player = self.byId[PLAYER_POLITY_ID]
    local h = self.hold[systemId]
    if not player or not h then return false end
    local prev = self.byId[h.owner]
    h.owner = PLAYER_POLITY_ID
    h.control = clamp01(control or 0.70)
    h.since = self.rounds
    self.cache = {}
    self:applyHostility(false)
    local sysName = self.galaxy and self.galaxy.systems[systemId] and self.galaxy.systems[systemId].name
        or ("system " .. tostring(systemId))
    local fromTxt = prev and prev.id ~= PLAYER_POLITY_ID and (" from " .. prev.name) or ""
    self:say(string.format("%s has claimed sovereignty over %s%s!", player.name, sysName, fromTxt), player.color)
    return true
end

--- Boost control in a system (e.g. player fortification).
---@param systemId integer
---@param delta number
function Polities:fortify(systemId, delta)
    local h = self.hold[systemId]
    if not h then return end
    h.control = clamp01(h.control + delta)
    self:applyHostility(false)
end

--- All system IDs held by `polityId`, sorted.
---@param polityId string
---@return integer[]
function Polities:systemsHeldBy(polityId)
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
---@param seed integer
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
    local n = #galaxy.systems

    local function count(rule)
        return math.max(rule.min, math.min(rule.max, math.floor(n / rule.perSystems + 0.5)))
    end

    -- The guild
    local guildName, guildShort = FactionNames.guild(rng, used)
    self.guild = { name = guildName, short = guildShort, color = { 0.85, 0.85, 0.7 } }

    -- Realms and their capitals
    local realms = {}
    local fromCapitals = {}
    for i = 1, count(c.realms) do
        local capital = 1
        if i > 1 then
            local best, bestScore = nil, -1
            for _, system in ipairs(galaxy.systems) do
                local d = math.huge
                for _, dist in ipairs(fromCapitals) do d = math.min(d, dist[system.id] or math.huge) end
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
        self.hold[capital] = { owner = realms[i].id, control = c.control.capital }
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
            for id, h in pairs(self.hold) do
                if h.owner == realm.id then
                    for _, nb in ipairs(self.adjacent[id]) do
                        local d = fromCapitals[i][nb] or math.huge
                        if not self.hold[nb] and d < bestD then best, bestD = nb, d end
                    end
                end
            end
            if best then
                local control = math.max(c.realmTarget.min, 1 - c.realmTarget.perJump * bestD)
                    + (rng:getUniform() * 2 - 1) * c.control.jitter
                self.hold[best] = { owner = realm.id, control = clamp01(control) }
                held = held + 1
                grew = true
            end
        end
    end

    -- The clans: seats far from every capital, then what is left, nearest seat first
    local unheld = {}
    for _, system in ipairs(galaxy.systems) do
        if not self.hold[system.id] then unheld[#unheld + 1] = system.id end
    end
    local clans, seats = {}, {}
    for i = 1, math.min(count(c.clans), #unheld) do
        local best, bestScore = nil, -1
        for _, id in ipairs(unheld) do
            if not self.hold[id] then
                local d = math.huge
                for _, dist in ipairs(fromCapitals) do d = math.min(d, dist[id] or math.huge) end
                for _, dist in ipairs(seats) do d = math.min(d, (dist[id] or math.huge) * 2) end
                local score = d + rng:getUniform() * 0.5
                if score > bestScore then best, bestScore = id, score end
            end
        end
        if not best then break end
        local name, short, color = FactionNames.clan(rng, used, i)
        clans[i] = self:add(PIRATE, { name = name, short = short, color = color })
        seats[i] = self:jumpsFrom(best)
        self.hold[best] = { owner = clans[i].id, control = c.control.clan[2] }
    end
    for _, id in ipairs(unheld) do
        if not self.hold[id] then
            local bestClan, bestD = clans[1], math.huge
            for i, clan in ipairs(clans) do
                local d = seats[i][id] or math.huge
                if d < bestD then bestClan, bestD = clan, d end
            end
            if bestClan then
                self.hold[id] = { owner = bestClan.id,
                    control = c.control.clan[1] + rng:getUniform() * (c.control.clan[2] - c.control.clan[1]) }
            else
                self.hold[id] = { owner = realms[1].id, control = c.levels.guardedFrom }
            end
        end
    end

    -- A border with the clans is less firmly held
    for id, h in pairs(self.hold) do
        local owner = self.byId[h.owner]
        if owner.kind == SECURITY and owner.capital ~= id then
            for _, nb in ipairs(self.adjacent[id]) do
                if self.byId[self.hold[nb].owner].kind == PIRATE then
                    h.control = clamp01(h.control - c.control.borderPenalty)
                end
            end
        end
    end

    self:assignLines(seed)

    -- A save's holds over the generated ones
    if pending then
        if pending.playerPolity then
            local pp = pending.playerPolity
            self:registerPlayerPolity(pp.name, pp.short, pp.color, pp.capital)
        end
        self.clock = pending.clock
        self.rounds = pending.rounds
        for _, s in ipairs(pending.systems) do
            assert(self.hold[s.id] and self.byId[s.owner],
                string.format("the save's hold of system %s by %s does not fit this galaxy", tostring(s.id), tostring(s.owner)))
            self.hold[s.id] = { owner = s.owner, control = s.control, since = s.since }
        end
    end
    self:applyHostility()
end

--- Each realm and clan its own gear line, from the seed (a stream of its
--- own, so the rest of the galaxy comes out as it did before).
---@param seed integer
function Polities:assignLines(seed)
    local lines = Config.game.factionGear.lines
    local rng = RNG.Create(seed + 7919)
    for _, kind in ipairs({ SECURITY, PIRATE }) do
        local pool = {}
        for i, line in ipairs(lines[kind] or {}) do pool[i] = line end
        for i = #pool, 2, -1 do
            local j = rng:getInt(1, i)
            pool[i], pool[j] = pool[j], pool[i]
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

---@param systemId integer
---@return Polity|nil
function Polities:ownerOf(systemId)
    local h = self.hold[systemId]
    return h and self.byId[h.owner] or nil
end

---@param systemId integer
---@return number
function Polities:controlOf(systemId)
    local h = self.hold[systemId]
    return h and h.control or 0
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
        if p.kind == kind and (d < bestD or (d == bestD and best and h.control > self.hold[best].control)) then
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

--- The hostility level (Config.game.hostility.levels) a system's hold makes.
---@param systemId integer
---@return integer
function Polities:hostilityOf(systemId)
    local c = cfg().levels
    local h = self.hold[systemId]
    local owner = h and self.byId[h.owner]
    if not owner then return Config.game.hostility.homeLevel end
    if owner.kind == PIRATE then
        return h.control >= c.lawlessFrom and 4 or 3
    end
    if h.control >= c.secureFrom then
        if systemId == 1 and self.homeLevel then return self.homeLevel end
        return 1
    end
    return h.control >= c.guardedFrom and 2 or 3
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

---@param text string
---@param color number[]
function Polities:say(text, color)
    if self.announce then self.announce(text, color) end
    Log.Info("Polities: %s", text)
end

--- A system changes hands.
---@param systemId integer
---@param to Polity
function Polities:transfer(systemId, to)
    local h = self.hold[systemId]
    local from = self.byId[h.owner]
    h.owner, h.control, h.since = to.id, cfg().flipTo, self.rounds
    self.cache = {}
    local name = self.galaxy and self.galaxy.systems[systemId].name or ("system " .. systemId)
    if to.kind == PIRATE then
        self:say(string.format("%s has fallen to %s (it was held by %s).", name, to.name, from.name), to.color)
    else
        self:say(string.format("%s has driven %s out of %s.", to.name, from.name, name), to.color)
    end
end

--- The strongest neighbour of `kind` round a system, or nil.
---@param systemId integer
---@param kind string
---@return Polity|nil, number pressure
function Polities:pressureOn(systemId, kind)
    local by, best, bestP, total = {}, nil, 0, 0
    for _, nb in ipairs(self.adjacent[systemId] or {}) do
        local h = self.hold[nb]
        local p = h and self.byId[h.owner]
        if p and p.kind == kind then
            by[p.id] = (by[p.id] or 0) + h.control
            total = total + h.control
            if by[p.id] > bestP then best, bestP = p, by[p.id] end
        end
    end
    return best, total
end

--- Whether a system falls: control below `flipBelow`, and someone of the
--- other side next door to take it. A capital never falls.
---@param systemId integer
---@return boolean
function Polities:settle(systemId)
    local h = self.hold[systemId]
    if not h or h.control >= cfg().flipBelow then return false end
    local owner = self.byId[h.owner]
    if owner.capital == systemId then return false end
    if h.since and self.rounds - h.since < cfg().grace then return false end
    local other = owner.kind == SECURITY and PIRATE or SECURITY
    local taker = self:pressureOn(systemId, other)
    if not taker then return false end
    self:transfer(systemId, taker)
    return true
end

--- How firmly a realm can hold a system: less the farther from its capital.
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
    return math.max(c.realmTarget.min, 1 - c.realmTarget.perJump * (dist[systemId] or 4))
end

--- One round of the border war, every system but the one being played:
--- each side's hold drifts toward what it can keep, less the pressure from
--- the other side next door; then each clan may raid one realm system next
--- to its own, and each realm may purge one clan system next to its own
--- (mostly the weakest there, so a campaign follows through).
---@param rng RNG
function Polities:tick(rng)
    local c = cfg()
    self.rounds = self.rounds + 1
    local delta = {}
    local ids = {}
    for id in pairs(self.hold) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local h = self.hold[id]
        if id ~= self.currentId then
            local owner = self.byId[h.owner]
            local d
            if owner.kind == SECURITY then
                local _, raids = self:pressureOn(id, PIRATE)
                local _, friends = self:pressureOn(id, SECURITY)
                d = c.regen * (self:realmTarget(owner, id) - h.control) - c.raid * raids + c.support * friends
            else
                local _, patrols = self:pressureOn(id, SECURITY)
                d = c.regen * (c.clanTarget - h.control) - c.patrol * patrols
            end
            delta[id] = d + (rng:getUniform() * 2 - 1) * c.noise
        end
    end

    -- Campaigns: a strike on one system across the border
    for _, polity in ipairs(self.list) do
        local strike = polity.kind == PIRATE and c.raids or c.purges
        if rng:getUniform() < strike.chance then
            local targets = {}
            for _, id in ipairs(ids) do
                local h = self.hold[id]
                if h.owner == polity.id then
                    for _, nb in ipairs(self.adjacent[id]) do
                        local nh = self.hold[nb]
                        local nOwner = self.byId[nh.owner]
                        local settled = not nh.since or self.rounds - nh.since >= c.grace
                        local rival = (nOwner.kind ~= polity.kind)
                            or (nOwner.isPlayer and not polity.isPlayer)
                            or (polity.isPlayer and not nOwner.isPlayer)
                        if nb ~= self.currentId and settled and rival then
                            targets[#targets + 1] = { id = nb, from = h.control }
                        end
                    end
                end
            end
            if #targets > 0 then
                -- Mostly the weakest across the border (a campaign follows
                -- through), now and then anywhere along it
                local t = targets[rng:getInt(1, #targets)]
                if rng:getUniform() < strike.focus then
                    for _, other in ipairs(targets) do
                        if self.hold[other.id].control < self.hold[t.id].control then t = other end
                    end
                end
                local hit = (strike.hit[1] + rng:getUniform() * (strike.hit[2] - strike.hit[1])) * (0.5 + 0.5 * t.from)
                delta[t.id] = (delta[t.id] or 0) - hit
                local sysName = self.galaxy and self.galaxy.systems[t.id].name or tostring(t.id)
                local targetOwner = self.byId[self.hold[t.id].owner]
                if targetOwner and targetOwner.isPlayer then
                    self:say(string.format("BORDER RAID: %s strikes your system %s (-%d%% control)!",
                        polity.name, sysName, math.floor(hit * 100 + 0.5)), { 1.0, 0.38, 0.30 })
                else
                    Log.Info("Polities: %s strikes %s (-%.2f)", polity.name, sysName, hit)
                end
            end
        end
    end

    for id, d in pairs(delta) do
        local h = self.hold[id]
        local floor = self.byId[h.owner].capital == id and c.capitalFloor or 0
        h.control = math.max(floor, clamp01(h.control + d))
    end
    for _, id in ipairs(ids) do
        if delta[id] then self:settle(id) end
    end
    self:keepClansAlive(rng)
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
        if owner.kind == PIRATE then
            clanHeld = clanHeld + 1
        elseif owner.capital ~= id and id ~= self.currentId and h.control < weakestControl then
            weakest, weakestControl = id, h.control
        end
    end
    if clanHeld >= c.minClanSystems or not weakest then return end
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
---@param seed integer
function Polities:update(dt, seed)
    if not self.galaxy then return end
    self.clock = self.clock + dt
    local every = cfg().tick
    if self.clock >= every then
        self.clock = self.clock - every
        self:tick(RNG.Create(seed + (self.rounds + 1) * 7919))
    end
end

--- The player's doings in a system move its control: positive toward its
--- realm, negative toward the clans.
---@param systemId integer
---@param lawward number
function Polities:shift(systemId, lawward)
    local h = self.hold[systemId]
    if not h then return end
    local sign = self.byId[h.owner].kind == SECURITY and 1 or -1
    h.control = clamp01(h.control + sign * lawward)
end

--- The player destroyed a ship of `faction` in the system being played.
---@param faction string
function Polities:onPlayerKill(faction)
    local c = cfg()
    local polity = self.byId[faction]
    local kind = polity and polity.kind or faction
    if kind == PIRATE then
        self:shift(self.currentId, c.killShift)
    elseif kind == SECURITY then
        self:shift(self.currentId, -c.securityKillShift)
    end
end

--- A pirate hideout found out in the system being played.
function Polities:onHideoutRevealed()
    self:shift(self.currentId, cfg().hideoutShift)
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
    local n = 0
    for _, h in pairs(self.hold) do
        if h.owner == polityId then n = n + 1 end
    end
    return n
end

--- A line about who holds a system, e.g. "Held by the Thalarion Concord (72%)".
---@param systemId integer
---@return string|nil text, number[]|nil color
function Polities:describe(systemId)
    local owner = self:ownerOf(systemId)
    if not owner then return nil, nil end
    local pct = math.floor(self:controlOf(systemId) * 100 + 0.5)
    local what = owner.kind == PIRATE and "Pirate-held" or (owner.capital == systemId and "Capital" or "Held")
    return string.format("%s: %s (%d%% control)", what, owner.name, pct), owner.color
end

------------------------------------------------------------------------------
-- Saving: who holds what (the names come back from the seed)

---@return table
function Polities:snapshot()
    local systems = {}
    for id, h in pairs(self.hold) do
        systems[#systems + 1] = { id = id, owner = h.owner, control = h.control, since = h.since }
    end
    table.sort(systems, function(a, b) return a.id < b.id end)
    local pp = self.byId[PLAYER_POLITY_ID]
    local playerPolity = pp and {
        name = pp.name,
        short = pp.short,
        color = pp.color,
        capital = pp.capital,
    } or nil
    return { clock = self.clock, rounds = self.rounds, systems = systems, playerPolity = playerPolity }
end

--- Kept until the galaxy is generated (`generate` puts it back).
---@param state table
function Polities:restore(state)
    self.pending = state
end

return Polities
