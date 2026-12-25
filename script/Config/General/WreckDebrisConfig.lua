local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

-- What a wreck's pieces (the hull's pieces, `DebrisFieldSystem`, and a blast's shrapnel, `DebrisSystem`)
-- do to the player's ship (`DebrisContactSystem`): they hit it, at any speed, and the nearest hull
-- pieces are bodies it pushes aside.
Config.game.wreckDebris = {
    -- Hits, by the closing speed (m/s) of piece and ship: below `minSpeed` a push only; above, the
    -- damage is the piece's kinetic energy (MJ, its bounding sphere at `density` kg/m^3: a hull's
    -- pieces are mostly hollow) x `damagePerMJ`, at most `maxDamage` (a scrape: wreckage is not a
    -- weapon), to the shield first, then the hull, with sparks. One piece hits once per `cooldown`
    -- seconds. The ship is a sphere of `shipShare` of its bounding radius (a hull is long).
    impact = {
        minSpeed = 20, density = 60, damagePerMJ = 0.0004, maxDamage = 12, shipShare = 0.6, cooldown = 1.5,
        spark = { of = "metal", color = { 1.6, 1.1, 0.7 }, intensity = 3.0, radius = metres(30), duration = 0.3 },
    },
    -- Shrapnel: its shards hit as hull pieces do, at most `maxDamage`, and are gone (in sparks).
    shrapnel = { maxDamage = 2 },
    -- Bodies: the `bodies` hull pieces nearest the ship within `reach` (beyond its own radius) are
    -- in physics, so it pushes them aside; a piece's mass is `massShare` of the ship's at the ship's
    -- size (by volume below and above it), it turns and slows by `drag` and bounces by
    -- `restitution`. Back past `reach` x `letGo`, a piece drifts on from where it was pushed to.
    -- A wreck's largest piece is its body (presence keeps it) and is never pushed.
    bodies = 8, reach = metres(150), letGo = 1.5,
    massShare = 0.3, drag = { 0.0, 0.05 }, restitution = 0.4,
}
