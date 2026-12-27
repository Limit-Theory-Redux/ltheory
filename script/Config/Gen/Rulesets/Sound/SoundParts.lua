-- Short names for the parts recipes are written with. The fields are those of the engine's recipe
-- (`engine/lib/phx/src/audio/synth/recipe.rs`); frequencies are in Hz, times in seconds, strengths in dB.

local SoundParts = {}

-- Filters: what is kept below, above and around `hz`; `steep` doubles the slope.
function SoundParts.low(hz, q, steep) return { kind = "low", hz = hz, q = q, steep = steep } end

function SoundParts.high(hz, q, steep) return { kind = "high", hz = hz, q = q, steep = steep } end

function SoundParts.band(hz, q) return { kind = "band", hz = hz, q = q } end

function SoundParts.bell(hz, db, q) return { kind = "bell", hz = hz, db = db, q = q } end

---A filter whose frequency moves `octaves` up and down, `rate` times a second.
function SoundParts.moving(filter, rate, octaves, wave)
    filter.motion = { rate = rate, depth = octaves, wave = wave }
    return filter
end

---A movement of strength (`depth` 0 to 1) or of pitch (`depth` in semitones).
function SoundParts.sway(rate, depth, wave, phase)
    return { rate = rate, depth = depth, wave = wave, phase = phase }
end

function SoundParts.tube(db, bias) return { db = db, shape = "tube", bias = bias } end

function SoundParts.hard(db) return { db = db, shape = "hard" } end

function SoundParts.fold(db) return { db = db, shape = "fold" } end

---Takes weight from the bass and gives it to the middle, `db` between them: a deep sound that is still heard on
---speakers without bass.
function SoundParts.clear(db)
    return { { kind = "lowShelf", hz = 120, db = -db / 2 }, { kind = "bell", hz = 750, db = db / 2, q = 0.4 } }
end

---A stroke: up within `attack`, then 60 dB down within `decay`.
function SoundParts.fall(decay, attack, hold) return { decay = decay, attack = attack, hold = hold } end

---Up within `attack` and away within `release` at the layer's end.
function SoundParts.swell(attack, release) return { attack = attack, release = release } end

---Slow swells for a whole machine: load comes and goes, about every `seconds` and within them.
function SoundParts.breath(seconds, depth)
    return { SoundParts.sway(1 / seconds, depth, "random"), SoundParts.sway(2.7 / seconds, depth * 0.6, "random") }
end

---Fine detail above a dark sound: noise from `hz` up, in step with whatever `motions` move it.
function SoundParts.air(hz, gain, motions, more)
    local layer = { source = "noise", colour = "white", filters = { SoundParts.high(hz, 0.7, true) },
        motions = motions, width = 0.8, gain = gain }
    for key, value in pairs(more or {}) do
        layer[key] = value
    end
    return layer
end

---A copy of a recipe with some fields changed.
function SoundParts.like(recipe, changes)
    local copy = {}
    for key, value in pairs(recipe) do
        copy[key] = value
    end
    for key, value in pairs(changes) do
        copy[key] = value
    end
    return copy
end

return SoundParts
