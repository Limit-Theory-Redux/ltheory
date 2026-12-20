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

local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]polity%-sim%.lua$")
    return dir or "."
end)()
package.path = table.concat({ repoRoot .. "/script/?.lua", repoRoot .. "/script/?/__init__.lua", package.path }, ";")
dofile(repoRoot .. "/script/Core/Structures/Class.lua")
require("Shared.Data.Toml").addSearchPath(repoRoot .. "/res/data/")

Log = {
    Warn = function(fmt, ...) io.stderr:write("WARN  " .. string.format(fmt, ...) .. "\n") end,
    Error = function(fmt, ...) io.stderr:write("ERROR " .. string.format(fmt, ...) .. "\n") end,
    Info = function() end,
    Debug = function() end,
}
Math = { Round = function(x) return math.floor(x + 0.5) end }
function SetLengthMetamethod(_) end
function Color(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function Vec3f(x, y, z) return { x = x, y = y, z = z } end
function Vec3d(x, y, z) return { x = x, y = y, z = z } end
Position = { New = function(x, y, z) return { x = x, y = y, z = z } end }
Enums = setmetatable({}, { __index = function(t, k)
    local v = setmetatable({}, { __index = function() return 1 end })
    t[k] = v
    return v
end })

--- A deterministic RNG with the engine's interface.
---@param seed integer
local function RNGCreate(seed)
    local state = (seed or 1) * 2654435761 % 0x7FFFFFFF
    if state == 0 then state = 1 end
    local rng = {}
    local function nextValue()
        state = (state * 48271) % 0x7FFFFFFF
        return state
    end
    function rng:getUniform() return nextValue() / 0x7FFFFFFF end
    function rng:getUniformRange(lo, hi) return lo + (hi - lo) * self:getUniform() end
    function rng:getInt(lo, hi) return lo + math.floor(self:getUniform() * (hi - lo + 1 - 1e-12)) end
    function rng:getGaussian() return (self:getUniform() + self:getUniform() + self:getUniform() - 1.5) * 2 end
    function rng:getDir3()
        local x, y, z = self:getGaussian(), self:getGaussian(), self:getGaussian()
        local l = math.sqrt(x * x + y * y + z * z)
        return { x = x / l, y = y / l, z = z / l }
    end
    function rng:get31() return nextValue() end
    function rng:get64() return nextValue() end
    return rng
end
RNG = { Create = RNGCreate, FromTime = function() return RNGCreate(os.time()) end }

Config = { gen = {}, game = {} }
require("Config.General.GameConfig")

-- Names and placement: plain stand-ins (only the link graph matters here)
local nameCount = 0
package.loaded["Core.ECS.Words"] = { getCoolName = function()
    nameCount = nameCount + 1
    return "System " .. nameCount
end }
package.loaded["Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator"] = {
    universePosition = function(rng, _, radius)
        local d = rng:getDir3()
        local r = radius * rng:getUniform() ^ (1 / 3)
        return { x = d.x * r, y = d.y * r, z = d.z * r }
    end,
}
package.loaded["Shared.Audio.Sfx"] = setmetatable({}, { __index = function() return function() end end })

-- Options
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
for _, kv in ipairs(args.set) do
    local path, value = kv:match("^([^=]+)=(.+)$")
    local t, last = Config.game, nil
    local parts = {}
    for part in path:gmatch("[^%.]+") do parts[#parts + 1] = part end
    for k = 1, #parts - 1 do t = t[parts[k]] end
    last = parts[#parts]
    t[last] = tonumber(value) or value
end

local Polities = require("Modules.NPC.Polities")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

local tick = Config.game.polities.tick
local totals = { flips = 0, hours = 0, realm = 0, clan = 0, guild = 0, samples = 0, claimAt = {}, never = 0 }

for seed = 1, args.galaxies do
    local galaxy = GalaxyGenerator:generate(seed * 7777, { position = { x = 0, y = 0, z = 0 }, name = "Home" },
        ScaleConfig.universe, Config.game.galaxy)
    local flips = 0
    Polities.announce = function() flips = flips + 1 end
    Polities.pending = nil
    Polities:generate(galaxy, seed, nil, 1)
    -- The player sits outside the galaxy (system 0) so every system runs
    Polities.currentId = 0

    -- The player's system: a realm system on a clan border (or next to a capital)
    local target
    if args.player then
        local ids = {}
        for id in pairs(Polities.hold) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            local owner = Polities:ownerOf(id)
            if owner and owner.kind == "security" and owner.capital ~= id then
                local edge = false
                for _, nb in ipairs(Polities.adjacent[id]) do
                    local o = Polities:ownerOf(nb)
                    if args.core then
                        if o and o.capital == nb then edge = true end
                    elseif o and o.kind == "pirate" then
                        edge = true
                    end
                end
                if edge then target = id break end
            end
        end
    end
    local claimAt
    Polities.onPlayerLead = function(id) if id == target and not claimAt then claimAt = Polities.rounds end end

    local rounds = math.floor(args.hours * 3600 / tick)
    local perRound = tick / 3600
    for _ = 1, rounds do
        if target then
            local g = Config.game.influence.gains
            Polities:gain(target, g.contract * args.contracts * perRound, "contracts")
            Polities:gain(target, g.tradePer10k * (args.trade / 10000) * perRound, "trade")
        end
        Polities:tick(RNGCreate(seed * 1000 + Polities.rounds))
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
        totals.samples = totals.samples + 1
    end
    totals.flips = totals.flips + flips
    totals.hours = totals.hours + args.hours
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

print(string.format("\nflips per hour: %.2f   realm-held %.0f%%  clan-held %.0f%%  guild share %.0f%%",
    totals.flips / totals.hours, 100 * totals.realm / totals.samples, 100 * totals.clan / totals.samples,
    100 * totals.guild / totals.samples))
if args.player then
    table.sort(totals.claimAt)
    local n = #totals.claimAt
    print(string.format("claims opened: %d of %d (median %.1fh, %.1f-%.1fh)", n, n + totals.never,
        n > 0 and totals.claimAt[math.ceil(n / 2)] or 0, n > 0 and totals.claimAt[1] or 0,
        n > 0 and totals.claimAt[n] or 0))
end
