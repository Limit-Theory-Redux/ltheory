-- How the rocks of a dense field are drawn and made entities (`DenseFields`, `AsteroidFieldSystem`). What a
-- field is made of and where one is comes from the rules (`Config/Gen/Rulesets/Shared/DensePlaces`).
-- Lengths in game units (10 km). Design: doc/script/dense-places.md
--
-- - `profile`: what its rocks look like (`Config.gen.asteroidProfiles`) when its spec names none;
-- - `cell`: the least size of the boxes its rocks are culled in;
-- - `reach`: how far off it is drawn (each rock is left out sooner, once it is less than a quarter of a
--   pixel on screen), when its spec has none of its own;
-- - `looseReach`: the same of the loose rocks round an ore field or a den;
-- - `spawnInterval`: the seconds between two looks for rocks to make entities, while a ship is among more
--   rocks than one look makes.
Config.gen.denseFields = {
    profile       = "Rubble",
    cell          = 1.0,
    reach         = 400,
    looseReach    = 60,
    spawnInterval = 0.35,
}
