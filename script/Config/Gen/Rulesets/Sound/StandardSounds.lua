-- The computed sounds: recipes the engine makes them from (`SoundBank`), each in one to three characters.
--   machine: dry and hard; pistons, bolts, steel.
--   mass:    slow and deep; great weight in a great space.
--   energy:  dark current; humming, growling, crackling.
-- `sounds[name][character]` is a recipe. All of a recipe's fields: `engine/lib/phx/src/audio/synth/recipe.rs`.

local sounds = {}
for _, part in ipairs { "Engine", "Travel", "Work", "Combat", "Blast", "Signal" } do
    for name, versions in pairs(require("Config.Gen.Rulesets.Sound." .. part .. "Sounds")) do
        assert(not sounds[name], name)
        sounds[name] = versions
    end
end

return sounds
