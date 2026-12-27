-- The sounds the game plays, each made from the computed sounds of `StandardSounds`: one of them as it is, or
-- several blended to one. A list of `{ name, recipe | blend }`, as `SoundBank.cook` takes it. The game asks for a
-- sound by its name here.

local sounds = require("Config.Gen.Rulesets.Sound.StandardSounds")
local shots = require("Config.Gen.Rulesets.Sound.GunShots")

local list = {}

---@param name string
---@param character string
---@param sound string|nil Which of the computed sounds; the one of the same name when nil
local function one(name, character, sound)
    list[#list + 1] = { name = name, recipe = sounds[sound or name][character] }
end

---A blend's part: a computed sound, `gain` dB louder than the others.
---@param sound string
---@param character string
---@param gain number|nil
---@param more table|nil `at`, `pitch`, `take`
local function part(sound, character, gain, more)
    local made = { recipe = sounds[sound][character], gain = gain or 0 }
    for key, value in pairs(more or {}) do made[key] = value end
    return made
end

local function blend(name, parts, more)
    local made = { parts = parts }
    for key, value in pairs(more or {}) do made[key] = value end
    list[#list + 1] = { name = name, blend = made }
end

---A gun that fires too fast for a sound of every shot: some of its shots in a row, going round.
---@param shots integer
---@param every number Seconds between two shots
local function burst(name, shots, every, sound, character, detail, more)
    local takes, parts = sounds[sound][character].takes or 1, {}
    for i = 0, shots - 1 do
        parts[#parts + 1] = part(sound, character, (i * 5) % 3 * -0.7, {
            at = i * every, take = i % takes, pitch = 1 + ((i * 7) % 5 - 2) * 0.012,
        })
        if detail and i % 2 == 1 then
            parts[#parts + 1] = part(detail, "energy", -11, {
                at = i * every + 0.02, take = (i * 5) % 4, pitch = 1 + ((i * 3) % 7 - 3) * 0.03,
            })
        end
    end
    local made = { seconds = shots * every, looped = true, takes = 1 }
    for key, value in pairs(more or {}) do made[key] = value end
    blend(name, parts, made)
end

---A gun of `GunShots`: each of its versions is a take of the sound.
---@param name string
---@param versions table[]
local function gun(name, versions)
    local parts = {}
    for i, recipe in ipairs(versions) do parts[i] = { recipe = recipe, only = i - 1 } end
    blend(name, parts, { takes = #versions })
end

---Its burst, as `burst`: the versions in turn, so that neighbours differ.
---@param name string
---@param versions table[]
---@param count integer
---@param every number Seconds between two shots
---@param more table
local function volley(name, versions, count, every, more)
    local parts = {}
    for i = 0, count - 1 do
        parts[#parts + 1] = {
            recipe = versions[(i * 5) % #versions + 1], gain = (i * 5) % 3 * -0.6, at = i * every,
            pitch = 1 + ((i * 7) % 5 - 2) * 0.008,
        }
    end
    local made = { seconds = count * every, looped = true, takes = 1 }
    for key, value in pairs(more) do made[key] = value end
    blend(name, parts, made)
end

-- The ship. Weight from the heavy engine; current hums in it.
one("CabinHum", "mass")
one("EngineIdle", "mass")
one("EngineThrust", "mass")
one("EngineBoost", "mass")
one("EngineSpeed", "mass")
one("EngineTurn", "mass")
one("HullStress", "mass")

-- The travel drive.
one("TravelCharge", "mass")
blend("TravelLaunch", { part("TravelLaunch", "mass"), part("TravelLaunch", "energy", -9) })
one("TravelRun", "mass")
one("TravelDrop", "mass")

-- Work.
one("MiningBeam", "mass")
blend("RockSplit", { part("RockSplit", "mass"), part("RockSplit", "machine", -7) })
one("ScanPulse", "mass")
one("ScanEcho", "mass")
one("DockClamp", "mass")
one("Undock", "mass")

-- Guns: a row of small events, or the heavy shot with the bite of the electric one on it.
gun("Autocannon", shots.Autocannon)
volley("AutocannonBurst", shots.Autocannon, 12, 0.09, { loudness = -14, level = -1 })
one("Laser", "mass", "GunLaser")
burst("LaserBurst", 8, 0.12, "GunLaser", "mass", nil, { loudness = -15, level = -3 })
blend("Railgun", { part("GunRailgun", "mass"), part("GunRailgun", "energy", -7) })
one("Ion", "energy", "GunLaser")
one("Beam", "energy", "MiningBeam")
one("BeamContact", "mass")
one("Overheat", "mass", "GunOverheat")

-- Hits: what the eye sees, with weight under it.
blend("ShieldHit", { part("ShieldHit", "energy"), part("ShieldHit", "mass", -7) })
blend("ShieldBreak", { part("ShieldBreak", "mass"), part("ShieldBreak", "energy", -6) })
blend("HullHit", { part("HullHit", "energy"), part("HullHit", "machine", -9) })

-- Blasts.
one("BlastSmall", "mass")
one("BlastMedium", "mass")
one("BlastLarge", "mass")
one("BlastHuge", "mass")
-- A far battle: blasts and guns that run together.
blend("Battle", {
    part("BlastMedium", "mass", 0, { at = 0.4, take = 0, pitch = 0.72 }),
    part("GunAutocannon", "mass", -6, { at = 1.1, take = 0, pitch = 0.6 }),
    part("GunAutocannon", "mass", -7, { at = 1.32, take = 1, pitch = 0.58 }),
    part("GunAutocannon", "mass", -6, { at = 1.5, take = 2, pitch = 0.62 }),
    part("BlastSmall", "mass", -2, { at = 2.1, take = 0, pitch = 0.66 }),
    part("GunRailgun", "mass", -6, { at = 2.9, take = 0, pitch = 0.6 }),
    part("BlastSmall", "mass", -3, { at = 3.7, take = 1, pitch = 0.6 }),
    part("GunAutocannon", "mass", -8, { at = 4.4, take = 1, pitch = 0.55 }),
    part("GunAutocannon", "mass", -7, { at = 4.68, take = 0, pitch = 0.57 }),
    part("BlastMedium", "mass", -3, { at = 5.2, take = 1, pitch = 0.64 }),
    part("BlastSmall", "mass", -4, { at = 6.3, take = 0, pitch = 0.7 }),
}, { seconds = 7, looped = true, takes = 1, loudness = -20, level = -4 })

-- Signals.
one("Radio", "mass")
one("MissileWarning", "mass")
one("JobDone", "mass")
one("Money", "mass")

return list
