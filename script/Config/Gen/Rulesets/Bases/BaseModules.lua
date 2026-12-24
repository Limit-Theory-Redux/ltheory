-- What the works and the ways in of asteroid bases are shaped by (`BaseModules`, `Hulls/Bases`;
-- doc/script/asteroid-bases.md), each rule drawn by `RuleEvaluator`. Lengths are in kit units (a base's `kitUnitM`
-- metres each), angles radians.

local Rule = Enums.Gen.Rule

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end

return {
    -- What moves on them (`Bodies/Movers`).
    movers = {
        sensor = weighted({ { "array", 3 }, { "bar", 2 }, { "hoop", 1 } }), sensorSize = range(0.75, 1.1),
        sensorRate = range(0.3, 0.8), dishSize = range(0.38, 0.58), dishRate = range(0.05, 0.12), jib = range(2.2, 3.2),
        craneRate = range(0.06, 0.12), craneSwing = range(0.6, 1.0),
    },
    -- A way in (`Hulls/Bases/Entrances`): how broad its lip is (in its section, `tr`) and its collar past that (in the
    -- way through's radius), the crown standing out of it (`crown` of them, `crownHigh` in the same), which way its
    -- opening is turned, longer along the cut.
    entrance = {
        lip = range(1.5, 2.2), broad = range(0.45, 0.8), crown = count(5, 9), crownHigh = range(0.35, 0.7),
        turn = weighted({ { 0, 1 }, { math.pi, 1 } }),
    },
    entrances = {
        blastDoor = { aspect = range(1.2, 1.45) },
        hangarSlot = { aspect = range(1.45, 1.85) },
        headframe = { aspect = range(1.25, 1.55), gantry = range(1.3, 1.9) },
    },
    -- A form's own, over everyone's.
    entranceOf = {
        ancient = { crown = count(4, 4), crownHigh = range(0.7, 1.1), broad = range(0.7, 1.0) },
        crystalline = { crown = count(6, 12), crownHigh = range(0.5, 1.1) },
        organic = { crown = count(7, 13), crownHigh = range(0.45, 0.85) },
    },
    -- The works in a base's cut (`Hulls/Bases/CutWorks`, `Crowns`), drawn anew for every lot: its `tiers`, how far each
    -- goes back (`back`), at which end more (`ends`, 0..2), how far its corners are cut (`chamfer`), its buttresses'
    -- spacing (`bay`), and how broad and tall what stands on it is (`bulk`, `tall`), `odd` its variant.
    works = {
        tiers = count(2, 3), back = range(0.5, 1.0), ends = range(0.3, 1.7), chamfer = range(0.4, 1.1),
        bay = range(1.6, 2.6), bulk = range(0, 1), tall = range(0, 1), odd = count(0, 1),
        -- What of a plant stands in the open (`Crowns`).
        plant = weighted({ { "furnace", 3 }, { "vessels", 2 }, { "hoppers", 3 } }),
    },
    worksOf = {
        ancient = { tiers = count(3, 4), back = range(0.45, 0.65), ends = range(1, 1) },
        organic = { tiers = count(2, 4), back = range(0.6, 1.0) },
    },
}
