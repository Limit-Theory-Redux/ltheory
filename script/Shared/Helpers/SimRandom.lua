-- The simulation's random generators, one per name. Until a game starts they are seeded from the
-- clock; a game's start seeds them all from the game's seed (`seedFrom`), so the seed fixes the
-- choices the systems make while the game runs (captains' tactics, traders' jobs, market prices,
-- spawned ships' names) as well as the world it generates. Each generator gets its own stream, made
-- from the game's seed and its name, so a system that draws more or less leaves the others' draws
-- as they were.
--
-- A system takes its generator once (`get`) and keeps it: seeding a game reseeds every generator in
-- place, so a reference held from before the start stays good.
local SimRandom = {}

---@type table<string, RNG>
local generators = {}
---@type integer|nil
local gameSeed = nil

---The seed of the generator `name` in the game of `seed`. The game's seed is taken as text, the same
---whether it is a Lua number or a 64-bit integer (`RNG:get64`).
---@param seed integer
---@param name string
---@return integer
local function seedOf(seed, name)
    local text = tostring(seed):gsub("U?LL$", "")
    return Hash.FNVStr64(text .. "/" .. name)
end

---The generator named `name`: made on first use, from the running game's seed when there is one.
---@param name string Unique to the generator, e.g. its system's name
---@return RNG
function SimRandom.get(name)
    local rng = generators[name]
    if not rng then
        rng = gameSeed and RNG.Create(seedOf(gameSeed, name)) or RNG.FromTime()
        generators[name] = rng
    end
    return rng
end

---Seeds every generator from a game's seed, the ones made later too.
---@param seed integer
function SimRandom.seedFrom(seed)
    gameSeed = seed
    for name, rng in pairs(generators) do rng:reseed(seedOf(seed, name)) end
end

return SimRandom
