--[[----------------------------------------------------------------------------
  polity-sim: run the galaxy's border war without the game.

  Loads the real `Config.game` and Modules/NPC/Polities.lua, generates
  galaxies from the real GalaxyGenerator, and runs the border war (a round
  every `Config.game.polities.tick` seconds) for a while: how often systems
  change hands, and how much the realms, clans and guild hold. With
  --player, a scripted peaceful player works one border system (contracts
  and trade there each hour) and the run reports when a claim opens.

  Usage (from the repository root):

      luajit tools/polity-sim.lua
      luajit tools/polity-sim.lua --hours 24 --galaxies 20
      luajit tools/polity-sim.lua --player --contracts 6 --trade 150000
      luajit tools/polity-sim.lua --set polities.raid=0.1

  Options:
      --hours N        game hours each galaxy runs (default 12)
      --galaxies N     galaxies (seeds 1..N, default 10)
      --player         a peaceful player in a realm border system
      --contracts N    the player's contracts per hour there (default 5)
      --trade CR       the player's trade volume per hour there (default 100000)
      --core           the player works a system next to a realm capital instead
      --set path=v     override Config.game.<path>
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]polity%-sim%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true })

-- Names and placement: plain stand-ins (only the link graph matters here)
local nameCount = 0
package.loaded["Core.ECS.Words"] = { getCoolName = function()
    nameCount = nameCount + 1
    return "System " .. nameCount
end }
package.loaded["Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator"] = {
    ---@param rng HeadlessRNG
    ---@param _ integer|nil
    ---@param radius number
    ---@return { x: number, y: number, z: number }
    universePosition = function(rng, _, radius)
        local d = rng:getDir3()
        local r = radius * rng:getUniform() ^ (1 / 3)
        return { x = d.x * r, y = d.y * r, z = d.z * r }
    end,
}
package.loaded["Shared.Audio.Sfx"] = setmetatable({}, { __index = function() return function() end end })

-- Options
---@type { hours: number, galaxies: integer, contracts: number, trade: number, set: string[], player?: boolean, core?: boolean, [string]: number|boolean|string|string[]|nil }
local args = { hours = 12, galaxies = 10, contracts = 5, trade = 100000, set = {} }
do
    local i = 1
    while i <= #arg do
        local a = arg[i]
        local key = a:match("^%-%-(.+)$")
        if key == "player" or key == "core" then
            args[key] = true
        elseif key == "set" then
            i = i + 1
            args.set[#args.set + 1] = arg[i]
        elseif key then
            i = i + 1
            args[key] = tonumber(arg[i]) or arg[i]
        end
        i = i + 1
    end
end
for _, kv in ipairs(args.set --[[@as string[] ]]) do
    local path, value = kv:match("^([^=]+)=(.+)$")
    ---@type table<string, table<string, number|string>|number|string>
    local t = Config.game --[[@as table<string, table<string, number|string>|number|string>]]
    ---@type string[]
    local parts = {}
    for part in (path:gmatch("[^%.]+") --[[@as fun(): string?]]) do
        parts[#parts + 1] = part
    end
    for k = 1, #parts - 1 do
        t = t[parts[k]] --[[@as table<string, table<string, number|string>|number|string>]]
    end
    local last = parts[#parts]
    t[last] = tonumber(value) or value
end

local Polities = require("Modules.NPC.Polities")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---@class (exact) PolityDoctrineBucketEntry
---@field title string
---@field systems integer
---@field count integer
---@field locked integer

local tick = Config.game.polities.tick
local totals = {
    flips = 0,
    flipsRR = 0,
    flipsCC = 0,
    flipsRC = 0,
    hours = 0,
    realm = 0,
    clan = 0,
    guild = 0,
    samples = 0,
    activeTruces = 0,
    trucesSigned = 0,
    ---@type number[]
    claimAt = {},
    never = 0,
    systems = 0,
    zeroFlip = 0,
    sixPlusFlip = 0,
    maxFlips = 0,
    totalClans = 0,
    zeroClans = 0,
    keepClansAlive = 0,
    ---@type table<string, PolityDoctrineBucketEntry>
    doctrineRealm = {},
    ---@type table<string, PolityDoctrineBucketEntry>
    doctrineClan = {},
}

local origTransfer = Polities.transfer
local origKeepClansAlive = Polities.keepClansAlive
local inKeepClansAlive = false
---@type table<integer, integer>|nil
local curSysFlips = nil
local curGalaxyFlips = 0

---@param self Polities
---@param systemId integer
---@param to Polity
Polities.transfer = function(self, systemId, to)
    local h = self.hold[systemId]
    local from = h and self.byId[h.owner] or nil
    if curSysFlips then
        curSysFlips[systemId] = (curSysFlips[systemId] or 0) + 1
    end
    curGalaxyFlips = curGalaxyFlips + 1
    if from and to then
        if from.kind == "security" and to.kind == "security" then
            totals.flipsRR = totals.flipsRR + 1
        elseif from.kind == "pirate" and to.kind == "pirate" then
            totals.flipsCC = totals.flipsCC + 1
        else
            totals.flipsRC = totals.flipsRC + 1
        end
    end
    if inKeepClansAlive then
        totals.keepClansAlive = totals.keepClansAlive + 1
    end
    origTransfer(self, systemId, to)
end

---@param rng RNG
Polities.keepClansAlive = function(self, rng)
    inKeepClansAlive = true
    local ok, err = pcall(origKeepClansAlive, self, rng)
    inKeepClansAlive = false
    if not ok then error(err) end
end

for seed = 1, args.galaxies do
    local galaxy = GalaxyGenerator:generate(seed * 7777, { position = Position(0, 0, 0), name = "Home" },
        ScaleConfig.universe, Config.game.galaxy)
    curGalaxyFlips = 0
    curSysFlips = {}
    ---@param text string
    Polities.announce = function(text)
        if type(text) == "string" and (text:lower():find("truce") or text:lower():find("ceasefire") or text:lower():find("armistice")) then
            totals.trucesSigned = totals.trucesSigned + 1
        end
    end
    Polities.pending = nil
    Polities:generate(galaxy, seed, nil, 1)
    -- The player sits outside the galaxy (system 0) so every system runs
    Polities.currentId = 0

    -- The player's system: a realm system on a clan border (or next to a capital)
    ---@type integer|nil
    local target
    if args.player then
        ---@type integer[]
        local ids = {}
        for id in pairs(Polities.hold) do ids[#ids + 1] = id end
        table.sort(ids)
        ---@type integer|nil
        local fallback
        for _, id in ipairs(ids) do
            local owner = Polities:ownerOf(id)
            if owner and owner.kind == "security" and owner.capital ~= id then
                local nearCap, nearClan = false, false
                for _, nb in ipairs(Polities.adjacent[id]) do
                    local o = Polities:ownerOf(nb)
                    if o and o.capital == nb then nearCap = true end
                    if o and o.kind == "pirate" then nearClan = true end
                end
                if args.core then
                    if nearCap and not nearClan then target = id break end
                    if nearCap and not fallback then fallback = id end
                else
                    if nearClan and not nearCap then target = id break end
                    if nearClan and not fallback then fallback = id end
                end
            end
        end
        target = target or fallback
    end
    ---@type integer|nil
    local claimAt
    ---@param id integer
    Polities.onPlayerLead = function(id) if id == target and not claimAt then claimAt = Polities.rounds end end

    local rounds = math.floor(args.hours * 3600 / tick)
    local perRound = tick / 3600
    for _ = 1, rounds do
        if target then
            local g = Config.game.influence.gains
            Polities:gain(target, g.contract * args.contracts * perRound, "contracts")
            Polities:gain(target, g.tradePer10k * (args.trade / 10000) * perRound, "trade")
        end
        Polities:tick(RNG.Create(seed * 1000 + Polities.rounds))
        local r, c, g = 0, 0, 0
        local n = 0
        for _, h in pairs(Polities.hold) do
            n = n + 1
            local owner = Polities.byId[h.owner]
            if owner.kind == "security" then r = r + 1 else c = c + 1 end
            g = g + (h.shares[Polities.GUILD] or 0)
        end
        totals.realm = totals.realm + r / n
        totals.clan = totals.clan + c / n
        totals.guild = totals.guild + g / n
        local trucesNow = 0
        for _, rel in pairs(Polities.diplomacy) do
            if rel.stance == "truce" and rel.truceUntil and rel.truceUntil > Polities.rounds then
                trucesNow = trucesNow + 1
            end
        end
        totals.activeTruces = totals.activeTruces + trucesNow
        totals.samples = totals.samples + 1
    end
    local flips = curGalaxyFlips
    totals.flips = totals.flips + flips
    totals.hours = totals.hours + args.hours

    for _, sys in ipairs(galaxy.systems) do
        local f = curSysFlips[sys.id] or 0
        totals.systems = totals.systems + 1
        if f == 0 then totals.zeroFlip = totals.zeroFlip + 1 end
        if f >= 6 then totals.sixPlusFlip = totals.sixPlusFlip + 1 end
        if f > totals.maxFlips then totals.maxFlips = f end
    end

    for _, p in ipairs(Polities.list) do
        local held = Polities:heldBy(p.id)
        if p.kind == "pirate" then
            totals.totalClans = totals.totalClans + 1
            if held == 0 then totals.zeroClans = totals.zeroClans + 1 end
        end
        if p.lore and p.lore.id then
            local bucket = p.kind == "security" and totals.doctrineRealm or totals.doctrineClan
            local rec = bucket[p.lore.id]
            if not rec then
                rec = { title = p.lore.title, systems = 0, count = 0, locked = 0 }
                bucket[p.lore.id] = rec
            end
            rec.systems = rec.systems + held
            rec.count = rec.count + 1
            if held <= 1 then rec.locked = rec.locked + 1 end
        end
    end

    if target then
        if claimAt then
            totals.claimAt[#totals.claimAt + 1] = claimAt * tick / 3600
        else
            totals.never = totals.never + 1
        end
        print(string.format("seed %2d: %2d systems, %3d flips, target %s share %.2f owner %.2f%s", seed,
            #galaxy.systems, flips, tostring(target), Polities:shareOf(target, Polities.PLAYER),
            Polities:controlOf(target), claimAt and string.format(", claim open at %.1fh", claimAt * tick / 3600) or ""))
    else
        print(string.format("seed %2d: %2d systems, %3d flips", seed, #galaxy.systems, flips))
    end
end

print(string.format("\nflips per hour: %.2f   realm-held %.0f%%  clan-held %.0f%%  guild share %.1f%%",
    totals.flips / totals.hours, 100 * totals.realm / totals.samples, 100 * totals.clan / totals.samples,
    100 * totals.guild / totals.samples))
print(string.format("border flips: realm-realm %d, clan-clan %d, realm-clan %d (total %d)",
    totals.flipsRR, totals.flipsCC, totals.flipsRC, totals.flips))
print(string.format("diplomacy: avg active truces %.2f/galaxy, truces signed %d (%.2f/galaxy)",
    totals.activeTruces / math.max(1, totals.samples),
    totals.trucesSigned, totals.trucesSigned / math.max(1, args.galaxies --[[@as integer]])))
print(string.format("system churn: %d systems, zero-flip %.1f%% (%d), 6+ flips %.1f%% (%d), max flips %d",
    totals.systems,
    totals.systems > 0 and (100 * totals.zeroFlip / totals.systems) or 0, totals.zeroFlip,
    totals.systems > 0 and (100 * totals.sixPlusFlip / totals.systems) or 0, totals.sixPlusFlip,
    totals.maxFlips))
print(string.format("clan health: %d/%d zero-system clans (%.1f%%), keepClansAlive triggers: %d (%.2f/galaxy)",
    totals.zeroClans, totals.totalClans,
    totals.totalClans > 0 and (100 * totals.zeroClans / totals.totalClans) or 0,
    totals.keepClansAlive, totals.keepClansAlive / math.max(1, args.galaxies --[[@as integer]])))

---@param label string
---@param bucket table<string, PolityDoctrineBucketEntry>
local function printDoctrines(label, bucket)
    ---@type { id: string, title: string, avg: number, lockPct: number, count: integer }[]
    local rows = {}
    for id, rec in pairs(bucket) do
        rows[#rows + 1] = {
            id = id,
            title = rec.title,
            avg = rec.systems / rec.count,
            lockPct = 100 * (rec.locked or 0) / rec.count,
            count = rec.count,
        }
    end
    ---@param a { id: string, title: string, avg: number, lockPct: number, count: integer }
    ---@param b { id: string, title: string, avg: number, lockPct: number, count: integer }
    ---@return boolean
    table.sort(rows, function(a, b) return a.avg > b.avg or (a.avg == b.avg and a.id < b.id) end)
    if #rows == 0 then return end
    ---@type string[]
    local parts = {}
    for _, r in ipairs(rows) do
        parts[#parts + 1] = string.format("%s %.2f (lock %.1f%%, n=%d)", r.title, r.avg, r.lockPct, r.count)
    end
    print(label .. ": " .. table.concat(parts, " | "))
end
printDoctrines("realm doctrines (avg sys)", totals.doctrineRealm)
printDoctrines("clan doctrines  (avg sys)", totals.doctrineClan)

if args.player then
    table.sort(totals.claimAt)
    local n = #totals.claimAt
    print(string.format("claims opened: %d of %d (median %.1fh, %.1f-%.1fh)", n, n + totals.never,
        n > 0 and totals.claimAt[math.ceil(n / 2)] or 0, n > 0 and totals.claimAt[1] or 0,
        n > 0 and totals.claimAt[n] or 0))
end
