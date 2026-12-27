--[[
Sensor model test: checks Modules/Sensors/SensorModel against the numbers it
is tuned to and against reference readings of a fixed scene.

- The hull table: for a 20 m ship drawing 50 MW in open space, the distances
  at which each hull hears it (L1), classes it (L2), sees who it is (L3), reads
  it with a scan (L3, L4) and finds it with a pulse, and how far the hull's
  pulse and its own power draw are heard. The frigate gives the 1.0 spec's
  sensor table (L1 50 km, L2 10 km, L3 2 km, L4 200 m).
- Scans by size: each hull's scan reads a 150 m ship at 7.5 times the 20 m
  ship's distances and an 8 m one at 0.4 times.
- The reference scene (a star, a planet, a station, a freighter, a fighter
  parked next to an asteroid, a second asteroid and a cold wreck): every
  object's tier, its reason and its SNR, for each hull in each surrounding,
  for both resolution rules, without merging, and with the fighter hot from
  firing or cloaked; and every object's scan and pulse echo per hull.
- Natural bodies (BodySpectra): the least of the stars is heard 100 AU away by
  a hull without a sensor array; the light a planet reflects falls with the
  square of its distance from the star, its own heat is what a sensor deaf to
  heat misses, and its magnetic field is heard at the low end of the axis;
  their humps are where their temperatures put them.
- What hides an object: a body in the way only if it covers it, a star's glare
  only what lies wholly in it.
- The background noise of space: what is fainter, no sensitivity hears.
- The tuning panel's strip (SensorTuning.strip): in the stretch an object is
  heard by, what it shows over the noise it shows is the SNR of the reading.
- Behaviour over time: a pulse makes the wreck in a nebula a contact, a scan
  reads its next tier after the scan time and heats the sensor, a ship heats
  up while it fires.

Run it from the repository root:

    cargo run -p ltr -- SensorModelTest

Exit code 0 and "SensorModelTest: passed" = passed. A failure stops the game
with its error and traceback and exit code 1 (`Core.Call`).
]]

local Application = require('States.Application')
local BodySpectra = require('Modules.Sensors.BodySpectra')
local PlaceholderSpectra = require('Modules.Sensors.PlaceholderSpectra')
local SensorModel = require('Modules.Sensors.SensorModel')
local SensorText = require('Modules.Sensors.SensorText')
local SensorTuning = require('Modules.Sensors.SensorTuning')
local Spectrum = require('Modules.Sensors.Spectrum')
local BareHull = require('Shared.Definitions.BareHullDefs')

---@class SensorModelTest: Application
local SensorModelTest = Subclass("SensorModelTest", Application)

local DEG = math.pi / 180

-- Reference distances: hears it, class, sees who, scan L3, scan L4, pulse
-- finds it, pulse heard, you're heard.
local HULL_TABLE = {
    fighter = { "35 km", "2.3 km", "458 m", "632 m", "63 m", "28 km", "100 km", "22 km" },
    frigate = { "50 km", "10 km", "2.0 km", "2.0 km", "200 m", "50 km", "224 km", "50 km" },
    capital = { "100 km", "57 km", "6.3 km", "8.9 km", "894 m", "106 km", "500 km", "158 km" },
}

-- The reference scene, top down: distance (m) and bearing (degrees) from the
-- sensor, in its plane.
local function referenceScene()
    local function at(dist, bearing)
        return { x = dist * math.sin(bearing * DEG), y = 0, z = dist * math.cos(bearing * DEG) }
    end
    return {
        { kind = "star", label = "Star", pos = at(6e7, 38), radius = 1e6,
            spectrum = PlaceholderSpectra.row(1e7, 1e10, 3e10) },
        { kind = "planet", label = "Planet", pos = at(1.5e5, 3), radius = 5e4,
            spectrum = PlaceholderSpectra.row(0, 50, 7.5e4) },
        { kind = "station", label = "Station", pos = at(1.2e4, 150), radius = 316, mw = 500 },
        { kind = "ship", label = "Freighter", pos = at(4e3, -28), radius = 20, mw = 50, activity = "idle", hot = 0 },
        { kind = "ship", label = "Fighter", pos = at(1.06e4, 73.5), radius = 8, mw = 8, activity = "idle", hot = 0 },
        { kind = "asteroid", label = "Asteroid", pos = at(6e3, 64), radius = 500 },
        { kind = "asteroid", label = "Asteroid", pos = at(1.1e4, 71), radius = 500 },
        { kind = "wreck", label = "Wreck", pos = at(400, 4), radius = 30 },
    }
end

-- Reference readings of the scene, object by object: tier (x merged
-- signals), reason, passive SNR.
local SCENE_READINGS = {
    {
        "fighter", "open", nil,
        "Star=2 (at 10¹⁵, 1.9 cells, snr 2.08e+3); Planet=3 (seen, 38 cells, snr 833); Station=2 (at 10⁹, 3.0 cells, snr 86.8); Freighter=1 (at 10⁹, unresolved, snr 78.1); Fighter=0 (lost in the background, snr 0.0273); Asteroid=3 (seen, 9.5 cells, snr 17.4); Asteroid=3 (seen, 5.2 cells, snr 5.17); Wreck=3 (seen, 8.6 cells, snr 61.0)",
    },
    {
        "fighter", "nebula", nil,
        "Star=0 (too faint, snr 3.38e-10); Planet=0 (too faint, snr 0.00); Station=2 (at 10⁹, 3.0 cells, snr 1.04); Freighter=1 (at 10⁹, unresolved, snr 7.71); Fighter=0 (lost in the background, snr 0.0138); Asteroid=0 (too faint, snr 0.00); Asteroid=0 (too faint, snr 0.00); Wreck=0 (too faint, snr 0.00)",
    },
    {
        "fighter", "debris", nil,
        "Star=0 (lost in the background, snr 0.00000101); Planet=0 (lost in the background, snr 0.0648); Station=2 (at 10⁹, 3.0 cells, snr 1.04); Freighter=1 (at 10⁹, unresolved, snr 7.71); Fighter=0 (lost in the background, snr 0.0138); Asteroid=0 (lost in the background, snr 0.805); Asteroid=0 (lost in the background, snr 0.0737); Wreck=3 (seen, 8.6 cells, snr 56.5)",
    },
    {
        "fighter", "radiation", nil,
        "Star=0 (lost in the background, snr 3.04e-7); Planet=0 (lost in the background, snr 0.0195); Station=0 (lost in the background, snr 0.315); Freighter=1 (at 10⁹, unresolved, snr 2.48); Fighter=0 (lost in the background, snr 0.00638); Asteroid=0 (lost in the background, snr 0.250); Asteroid=0 (lost in the background, snr 0.0223); Wreck=1 (radiation: only fuzzy, snr 48.3)",
    },
    {
        "frigate", "open", nil,
        "Star=3 (seen, 8.3 cells, snr 4.17e+3); Planet=3 (seen, 166 cells, snr 1.67e+3); Station=3 (seen, 13 cells, snr 174); Freighter=2 (at 10⁹, 2.5 cells, snr 156); Fighter=0 (lost in the background, snr 0.810); Asteroid=3 (seen, 42 cells, snr 34.7); Asteroid=3 (seen, 23 cells, snr 10.3); Wreck=3 (seen, 37 cells, snr 140)",
    },
    {
        "frigate", "nebula", nil,
        "Star=0 (lost in the background, snr 0.0000128); Planet=0 (lost in the background, snr 0.00163); Station=2 (at 10⁹, 13 cells, snr 32.4); Freighter=2 (at 10⁹, 2.5 cells, snr 105); Fighter=0 (lost in the background, snr 0.457); Asteroid=0 (too faint, snr 0.00); Asteroid=0 (too faint, snr 0.00); Wreck=0 (too faint, snr 0.00)",
    },
    {
        "frigate", "debris", nil,
        "Star=0 (lost in the background, snr 0.0000383); Planet=3 (seen, 166 cells, snr 2.45); Station=3 (seen, 13 cells, snr 32.4); Freighter=2 (at 10⁹, 2.5 cells, snr 105); Fighter=0 (lost in the background, snr 0.457); Asteroid=3 (seen, 42 cells, snr 16.6); Asteroid=3 (seen, 23 cells, snr 2.22); Wreck=3 (seen, 37 cells, snr 139)",
    },
    {
        "frigate", "radiation", nil,
        "Star=0 (lost in the background, snr 0.0000115); Planet=0 (lost in the background, snr 0.735); Station=1 (radiation: only fuzzy, snr 11.2); Freighter=1 (radiation: only fuzzy, snr 59.8); Fighter=0 (lost in the background, snr 0.227); Asteroid=1 (radiation: only fuzzy, snr 7.51); Asteroid=0 (lost in the background, snr 0.783); Wreck=1 (radiation: only fuzzy, snr 137)",
    },
    {
        "capital", "open", nil,
        "Star=3 (seen, 48 cells, snr 1.67e+4); Planet=3 (seen, 955 cells, snr 6.67e+3); Station=3 (seen, 75 cells, snr 694); Freighter=3 (seen, 14 cells, snr 625); Fighter=2 (at 10⁹, 2.2 cells, snr 12.9); Asteroid=3 (seen, 239 cells, snr 139); Asteroid=3 (seen, 130 cells, snr 41.3); Wreck=3 (seen, 215 cells, snr 562)",
    },
    {
        "capital", "nebula", nil,
        "Star=0 (lost in the background, snr 0.00169); Planet=0 (lost in the background, snr 0.206); Station=2 (at 10⁹, 75 cells, snr 614); Freighter=2 (at 10⁹, 14 cells, snr 616); Fighter=2 (at 10⁹, 2.2 cells, snr 11.8); Asteroid=0 (too faint, snr 0.00); Asteroid=0 (too faint, snr 0.00); Wreck=0 (too faint, snr 0.00)",
    },
    {
        "capital", "debris", nil,
        "Star=0 (lost in the background, snr 0.00507); Planet=3 (seen, 955 cells, snr 309); Station=3 (seen, 75 cells, snr 614); Freighter=3 (seen, 14 cells, snr 616); Fighter=2 (at 10⁹, 2.2 cells, snr 11.8); Asteroid=3 (seen, 239 cells, snr 134); Asteroid=3 (seen, 130 cells, snr 37.2); Wreck=3 (seen, 215 cells, snr 562)",
    },
    {
        "capital", "radiation", nil,
        "Star=0 (lost in the background, snr 0.00152); Planet=1 (radiation: only fuzzy, snr 95.9); Station=1 (radiation: only fuzzy, snr 483); Freighter=1 (radiation: only fuzzy, snr 596); Fighter=1 (radiation: only fuzzy, snr 9.85); Asteroid=1 (radiation: only fuzzy, snr 125); Asteroid=1 (radiation: only fuzzy, snr 30.2); Wreck=1 (radiation: only fuzzy, snr 562)",
    },
    {
        "frigate", "open", { resolutionRule = "dim" },
        "Star=3 (seen, 8.3 cells, snr 4.17e+3); Planet=3 (seen, 166 cells, snr 1.67e+3); Station=3 (seen, 13 cells, snr 174); Freighter=2 (at 10⁹, 2.5 cells, snr 156); Fighter=1 (at 10⁹, unresolved, snr 1.34); Asteroid=3 (seen, 42 cells, snr 34.7); Asteroid=3 (seen, 23 cells, snr 10.3); Wreck=3 (seen, 37 cells, snr 141)",
    },
    {
        "fighter", "open", { resolutionRule = "dim" },
        "Star=2 (at 10¹⁵, 1.9 cells, snr 2.08e+3); Planet=3 (seen, 38 cells, snr 833); Station=2 (at 10⁹, 3.0 cells, snr 86.8); Freighter=1 (at 10⁹, unresolved, snr 44.8); Fighter=0 (too faint, snr 0.154); Asteroid=3 (seen, 9.5 cells, snr 17.4); Asteroid=3 (seen, 5.2 cells, snr 5.17); Wreck=3 (seen, 8.6 cells, snr 70.3)",
    },
    {
        "frigate", "open", { merge = false },
        "Star=3 (seen, 8.3 cells, snr 4.17e+3); Planet=3 (seen, 166 cells, snr 1.67e+3); Station=3 (seen, 13 cells, snr 174); Freighter=2 (at 10⁹, 2.5 cells, snr 156); Fighter=0 (lost in the background, snr 0.810); Asteroid=3 (seen, 42 cells, snr 34.7); Asteroid=3 (seen, 23 cells, snr 10.3); Wreck=3 (seen, 37 cells, snr 140)",
    },
    {
        "capital", "open", { fighter = { activity = "cloak", hot = 1 } },
        "Star=3 (seen, 48 cells, snr 1.67e+4); Planet=3 (seen, 955 cells, snr 6.67e+3); Station=3 (seen, 75 cells, snr 694); Freighter=3 (seen, 14 cells, snr 625); Fighter=2 (at 10¹³, 2.2 cells, snr 25.8); Asteroid=3 (seen, 239 cells, snr 139); Asteroid=3 (seen, 130 cells, snr 41.3); Wreck=3 (seen, 215 cells, snr 562)",
    },
    {
        "frigate", "open", { fighter = { activity = "firing", hot = 1 } },
        "Star=3 (seen, 8.3 cells, snr 4.17e+3); Planet=3 (seen, 166 cells, snr 1.67e+3); Station=3 (seen, 13 cells, snr 174); Freighter=2 (at 10⁹, 2.5 cells, snr 156); Fighter=1 (at 10¹³, unresolved, snr 1.62); Asteroid=3 (seen, 42 cells, snr 34.7); Asteroid=3 (seen, 23 cells, snr 10.3); Wreck=3 (seen, 37 cells, snr 140)",
    },
}

-- Reference scan level (echo SNR) and pulse echo SNR per object, in open space,
-- in the scene's order.
local ECHOES = {
    fighter = {
        "Star scan=0 (0.00) pulse=0.00", "Planet scan=3 (6.67e+4) pulse=4.63e+3", "Station scan=0 (832) pulse=9.03e+3",
        "Freighter scan=0 (8.21) pulse=2.44e+3", "Fighter scan=0 (0.0000654) pulse=0.122",
        "Asteroid scan=3 (1.39e+3) pulse=6.03e+4", "Asteroid scan=0 (413) pulse=5.34e+3",
        "Wreck scan=3 (4.88e+3) pulse=4.77e+7",
    },
    frigate = {
        "Star scan=0 (0.00) pulse=0.00", "Planet scan=4 (6.67e+5) pulse=4.63e+4",
        "Station scan=3 (8.32e+3) pulse=9.03e+4", "Freighter scan=0 (250) pulse=2.44e+4",
        "Fighter scan=0 (0.183) pulse=18.0", "Asteroid scan=3 (1.39e+4) pulse=6.03e+5",
        "Asteroid scan=3 (4.13e+3) pulse=5.34e+4", "Wreck scan=3 (5.58e+4) pulse=5.45e+8",
    },
    capital = {
        "Star scan=0 (0.00) pulse=0.00", "Planet scan=4 (1.33e+7) pulse=9.26e+5",
        "Station scan=4 (1.66e+5) pulse=1.81e+6", "Freighter scan=3 (5.00e+3) pulse=4.88e+5",
        "Fighter scan=0 (103) pulse=1.44e+3", "Asteroid scan=4 (2.78e+5) pulse=1.21e+7",
        "Asteroid scan=3 (8.26e+4) pulse=1.07e+6", "Wreck scan=4 (1.12e+6) pulse=1.10e+10",
    },
}

local failures = {}

local function check(ok, fmt, ...)
    if not ok then failures[#failures + 1] = string.format(fmt, ...) end
end

-- Reference values have three significant figures; "0.00" is exactly zero.
local function close(actual, reference)
    if reference == 0 then return math.abs(actual) < 1e-12 end
    return math.abs(actual - reference) <= 0.006 * math.abs(reference)
end

local function split(line)
    local parts = {}
    for part in (line .. "; "):gmatch("(.-); ") do parts[#parts + 1] = part end
    return parts
end

local function newState(hull, surroundings)
    local state = SensorModel.newState(SensorModel.copyDials(SensorModel.hulls[hull]))
    state.objects = referenceScene()
    state.surroundings = surroundings or "open"
    return state
end

-- A ship drawing 50 MW, idle, 10 km ahead; the hull table's is 20 m.
local function referenceShip(radius)
    return { kind = "ship", label = "Reference", pos = { x = 0, y = 0, z = 1e4 }, radius = radius, mw = 50,
        activity = "idle", hot = 0 }
end

local function checkHullTable()
    for _, hull in ipairs(SensorModel.hullOrder) do
        local dials = SensorModel.hulls[hull]
        local state = SensorModel.newState(dials)
        local g = SensorModel.ranges(state, referenceShip(20))
        local row = { g.detect, g.classify, g.identify, g.scan3, g.scan4, g.pulse,
            SensorModel.heardWithin(dials.power), SensorModel.heardWithin(dials.ownMw) }
        for i, d in ipairs(row) do
            local got, want = SensorText.distance(d), HULL_TABLE[hull][i]
            check(got == want, "hull table, %s column %d: %s, expected %s", hull, i, got, want)
        end
    end
end

local function checkScanBySize()
    for _, hull in ipairs(SensorModel.hullOrder) do
        local state = SensorModel.newState(SensorModel.hulls[hull])
        local reference = SensorModel.ranges(state, referenceShip(20))
        for _, size in ipairs({ { radius = 150, times = 7.5 }, { radius = 8, times = 0.4 } }) do
            local g = SensorModel.ranges(state, referenceShip(size.radius))
            for _, key in ipairs({ "scan3", "scan4" }) do
                local times = g[key] / reference[key]
                check(close(times, size.times),
                    "scan by size, %s: the %d m ship's %s at %.3g times the 20 m one's, expected %g",
                    hull, size.radius, key, times, size.times)
            end
        end
    end
end

local function checkScene()
    for _, case in ipairs(SCENE_READINGS) do
        local hull, surroundings, options, line = case[1], case[2], case[3] or {}, case[4]
        local state = newState(hull, surroundings)
        if options.resolutionRule then state.resolutionRule = options.resolutionRule end
        if options.merge ~= nil then state.merge = options.merge end
        if options.fighter then
            for key, value in pairs(options.fighter) do state.objects[5][key] = value end
        end
        local results = SensorModel.evaluate(state)
        local name = string.format("%s in %s%s", hull, surroundings,
            options.resolutionRule and (", " .. options.resolutionRule) or
            (options.merge == false and ", no merging") or
            (options.fighter and (", fighter " .. options.fighter.activity) or ""))
        for i, entry in ipairs(split(line)) do
            local label, tier, count, why, snr = entry:match("^(%a+)=(%d)x?(%d*) %((.*), snr ([^%)]+)%)$")
            local o = state.objects[i]
            local r = results[o]
            check(o.label == label, "%s: object %d is %s, expected %s", name, i, o.label, tostring(label))
            check(r.tier == tonumber(tier), "%s, %s: L%d, expected L%s", name, label, r.tier, tier)
            check(r.count == (tonumber(count) or 1), "%s, %s: %d signals, expected %s", name, label, r.count, count)
            check(r.why == why, "%s, %s: '%s', expected '%s'", name, label, r.why, why)
            check(close(r.passive.snr, tonumber(snr)), "%s, %s: SNR %g, expected %s", name, label, r.passive.snr, snr)
        end
    end
end

local function checkEchoes()
    for _, hull in ipairs(SensorModel.hullOrder) do
        local state = newState(hull)
        for i, entry in ipairs(ECHOES[hull]) do
            local label, level, scanSnr, pulseSnr = entry:match("^(%a+) scan=(%d) %(([^%)]+)%) pulse=(.+)$")
            local o = state.objects[i]
            local p = SensorModel.passive(state, o)
            local scan = SensorModel.scanEcho(state, p)
            local pulse = SensorModel.pulseEcho(state, o, p)
            check(scan.level == tonumber(level), "%s, %s: scan reads %d, expected %s", hull, label, scan.level, level)
            check(close(scan.snr, tonumber(scanSnr)), "%s, %s: scan SNR %g, expected %s", hull, label, scan.snr, scanSnr)
            check(close(pulse.snr, tonumber(pulseSnr)), "%s, %s: pulse SNR %g, expected %s", hull, label, pulse.snr, pulseSnr)
        end
    end
end

-- The reading of one thing alone, `distance` metres ahead.
local function readingOf(object, distance, dials)
    object.pos = { x = 0, y = 0, z = distance }
    local state = SensorModel.newState(dials)
    state.objects = { object }
    return SensorModel.evaluate(state)[object]
end

-- A frigate's dials with some changed.
local function frigateWith(changes)
    local dials = SensorModel.copyDials(SensorModel.hulls.frigate)
    for key, value in pairs(changes) do dials[key] = value end
    return dials
end

local AU = 1.496e11

local function checkStars()
    local eye = BareHull.sensor
    local bare = frigateWith({ sensitivity = eye.sensitivity, resolution = eye.resolution,
        response = SensorModel.responses.gapped })
    for name, star in pairs({
        ["the faintest brown dwarf"] = { 1.4e-6, 700, 13, 14 }, ["a red dwarf"] = { 0.01, 3000, 14, 14.7 },
        ["the Sun"] = { 1, 5772, 14.5, 14.9 }, ["a pulsar"] = { 1e-3, 1e6, 16.7, 17.2 },
    }) do
        local spectrum = BodySpectra.star(star[1], star[2])
        local r = readingOf({ kind = "star", label = "Star", radius = 7e7, spectrum = spectrum }, 100 * AU, bare)
        check(r.tier >= 1, "%s isn't heard 100 AU away without a sensor array: SNR %g", name, r.passive.snr)
        r = readingOf({ kind = "star", label = "Star", radius = 7e7, spectrum = spectrum }, AU,
            SensorModel.hulls.frigate)
        check(r.passive.at > star[3] and r.passive.at < star[4], "%s is loudest at 10^%.2f", name, r.passive.at)
    end
    local dim, bright = BodySpectra.star(1, 5772), BodySpectra.star(16, 5772)
    local bin = Spectrum.binOf(14.7)
    check(bright[bin] > 1.9 * dim[bin], "a star 16 times as luminous is %g times as strong", bright[bin] / dim[bin])
end

-- A planet of Earth's size in the light of a Sun `flux` solar constants strong.
local function planetIn(flux, changes)
    local facts = { radius = 6.4e6, albedo = 0.3, kelvin = 255 * flux ^ 0.25, magnetic = false,
        lights = { { flux = flux, kelvin = 5772 } } }
    for key, value in pairs(changes or {}) do facts[key] = value end
    return { kind = "planet", label = "Planet", radius = facts.radius, spectrum = BodySpectra.body(facts) }
end

local function checkPlanets()
    local far = 3e8 -- metres from the sensor
    local frigate = SensorModel.hulls.frigate
    local near, out = readingOf(planetIn(1), far, frigate), readingOf(planetIn(0.25), far, frigate)
    check(near.tier >= 1 and near.passive.at > 13 and near.passive.at < 13.6,
        "a planet at 1 AU: L%d, loudest at 10^%.2f", near.tier, near.passive.at)
    check(close(near.passive.lightSnr / out.passive.lightSnr, 4),
        "a planet twice as far from its star reflects %g times less", near.passive.lightSnr / out.passive.lightSnr)
    check(readingOf(planetIn(1), 0.2 * AU, frigate).tier == 0, "a planet is heard 0.2 AU away")

    -- A dark planet is all heat, which the gapped response misses
    local dark = { albedo = 0, kelvin = 100, lights = {} }
    check(readingOf(planetIn(1, dark), 1e8, frigate).tier >= 1, "a dark planet isn't heard by its heat")
    check(readingOf(planetIn(1, dark), 1e8, frigateWith({ response = SensorModel.responses.gapped })).tier == 0,
        "a dark planet is heard by a sensor deaf to heat")

    -- Its magnetic field, by a sensor that hears the low end alone
    local low = frigateWith({ response = { name = "low end", gains = Spectrum.band(0, 8, 1, 0) } })
    local with, without = readingOf(planetIn(1, { magnetic = true }), far, low), readingOf(planetIn(1), far, low)
    check(with.tier >= 1, "a planet's magnetic field isn't heard at the low end: SNR %g", with.passive.snr)
    check(without.tier == 0 and without.passive.snr < 1e-6, "a planet without one is heard there: SNR %g",
        without.passive.snr)
end

-- The reading of an object `distance` metres ahead, with `other` in the sky too.
local function readingWith(object, distance, other, dials)
    object.pos = { x = 0, y = 0, z = distance }
    local state = SensorModel.newState(dials)
    state.merge = false
    state.objects = { object, other }
    return SensorModel.evaluate(state)[object]
end

local function shipOf(radius)
    return { kind = "ship", label = "Ship", radius = radius, mw = 100, activity = "idle", hot = 0 }
end

local function starAt(angle)
    return { kind = "star", label = "Star", radius = 7e8, spectrum = BodySpectra.star(1, 5772),
        pos = { x = AU * math.sin(angle * DEG), y = 0, z = AU * math.cos(angle * DEG) } }
end

local function checkHiding()
    local frigate = SensorModel.hulls.frigate
    -- In front of the object: a rock before a ship, a moon before its planet, a planet before the star
    local function hidden(object, distance, kind, radius, nearer)
        local body = { kind = kind, label = "Body", radius = radius, spectrum = Spectrum.new(),
            pos = { x = 0, y = 0, z = nearer } }
        local e = readingWith(object, distance, body, frigate).passive.surroundings
        return e.by ~= "" and e.pings == 0
    end
    check(hidden(shipOf(20), 1e4, "asteroid", 50, 9e3), "a rock doesn't hide a small ship behind it")
    check(not hidden(shipOf(2000), 1e4, "asteroid", 50, 5e3), "a 50 m rock hides a ship 4 km long")
    check(hidden(shipOf(2000), 1e4, "asteroid", 1500, 5e3), "a rock that covers a ship 4 km long doesn't hide it")
    check(hidden(shipOf(2000), 1e8, "planet", 6.4e6, 5e7), "a planet doesn't hide a ship 4 km long")
    check(not hidden(planetIn(1), 1e9, "planet", 1.7e6, 9e8), "a moon that crosses its planet hides it")
    check(not hidden(starAt(0), AU, "planet", 6.4e6, 0.3 * AU), "a planet that crosses the star hides it")

    -- In the star's glare, 5 degrees from it: what fills more of the sky than the glare isn't lost in it
    local glare = readingWith(shipOf(20), 2500, starAt(5), frigate)
    check(glare.tier < 3 and glare.passive.surroundings.by ~= "", "a small ship isn't lost in the star's glare")
    local big = readingWith(shipOf(2000), 2500, starAt(5), frigate)
    check(big.tier == 3, "a ship 4 km long, 500 m off, is L%d (%s) in front of the star, expected L3", big.tier,
        big.why)
    big = readingWith(shipOf(2000), 1e5, starAt(5), frigate)
    check(big.passive.surroundings.by ~= "", "a ship 4 km long isn't lost in the star's glare from 100 km")
end

local function checkFloor()
    local floor = SensorModel.constants.floor
    -- No hull hears it, so each hears a ship from exactly as far as its own noise allows
    for name, dials in pairs(SensorModel.hulls) do
        local loudest = dials.sensitivity * PlaceholderSpectra.powerStrength(50)
        local edge = SensorModel.constants.reference * math.sqrt(loudest / SensorModel.constants.noise)
        for _, case in ipairs({ { 1 - 1e-9, 1 }, { 1 + 1e-9, 0 } }) do
            local r = readingOf({ kind = "ship", label = "Edge", radius = 20, mw = 50 }, edge * case[1], dials)
            check(r.tier == case[2], "a %s at the edge of hearing a ship, %g km: L%d, expected L%d", name, edge / 1e3,
                r.tier, case[2])
        end
    end
    for _, case in ipairs({ { 0.5 * floor, 0 }, { 2 * floor, 1 } }) do
        local row = PlaceholderSpectra.row(case[1], 0, 0)
        local r = readingOf({ kind = "ship", label = "Whisper", radius = 1, spectrum = row }, 1e4,
            frigateWith({ sensitivity = 1e9 }))
        check(r.tier == case[2], "a signal %g times the background: L%d for the most sensitive ear, expected L%d",
            case[1] / floor, r.tier, case[2])
    end
end

local function checkStrip()
    for _, response in pairs(SensorModel.responses) do
        local dials = frigateWith({ response = response, sensitivity = 3 })
        local p = readingOf(planetIn(1, { magnetic = true }), 1e8, dials).passive
        local strip = SensorTuning.strip(dials, p)
        local heard, noise = 0, 0
        for i = p.first, p.first + Spectrum.WINDOW - 1 do
            heard, noise = heard + strip.heard[i], noise + strip.noise[i]
        end
        check(close(heard / noise, p.snr), "%s: the strip shows SNR %g, the reading is %g", response.name,
            heard / noise, p.snr)
    end
end

local function checkOverTime()
    -- In a nebula the frigate can't hear the cold wreck; a pulse finds it
    local state = newState("frigate", "nebula")
    local wreck = state.objects[8]
    check(SensorModel.evaluate(state)[wreck].tier == 0, "nebula: the wreck shows before a pulse")
    SensorModel.firePulse(state)
    local r = SensorModel.evaluate(state)[wreck]
    check(r.tier == 2 and r.why == "pulse echo, 37 cells", "nebula: after a pulse the wreck is L%d '%s', expected L2 'pulse echo, 37 cells'", r.tier, r.why)
    check(state.pulseHeardBy == 3, "nebula: %d ships and stations heard the pulse, expected 3", state.pulseHeardBy)
    -- The echo fades after its time
    local steps = math.ceil(SensorModel.constants.pulseEchoTime / 0.5) + 1
    for _ = 1, steps do SensorModel.step(state, SensorModel.evaluate(state), 0.5) end
    check(SensorModel.evaluate(state)[wreck].tier == 0, "nebula: the pulse echo didn't fade")

    -- The capital ship's scan reads the wreck's L4 after one scan time, and heats it up
    state = newState("capital")
    wreck = state.objects[8]
    state.target, state.scanning = wreck, true
    local dt, t = 0.1, 0
    while (state.reads[wreck] or 0) < 4 and t < 10 do
        local results = SensorModel.evaluate(state)
        SensorModel.step(state, results, dt)
        SensorModel.stepScan(state, results, dt)
        t = t + dt
    end
    check(state.reads[wreck] == 4, "scan: read L%d, expected L4", state.reads[wreck] or 0)
    check(math.abs(t - state.dials.scanTime) < 2 * dt, "scan: took %.1f s, expected %.1f s", t, state.dials.scanTime)
    r = SensorModel.evaluate(state)[wreck]
    check(r.tier == 4 and r.why == "full scan read", "scan: the wreck shows L%d '%s'", r.tier, r.why)
    check(close(state.heat, SensorModel.constants.heatUp * t), "scan: heat %.3f after %.1f s", state.heat, t)

    -- A scan that is let go, or whose target is out of view, falls back as fast as it came
    state = newState("capital")
    wreck = state.objects[8]
    state.target, state.scanning = wreck, true
    local results = SensorModel.evaluate(state)
    local function scan(seconds)
        SensorModel.stepScan(state, results, seconds)
        return state.progress[wreck] or 0
    end
    local part = 1 / state.dials.scanTime
    check(close(scan(1), part) and close(scan(1), 2 * part), "scan: %.2f after 2 s", state.progress[wreck] or 0)
    state.inView = false
    check(close(scan(1), part), "scan: %.2f after 1 s out of view, expected %.2f", state.progress[wreck] or 0, part)
    state.inView, state.scanning = true, false
    check(scan(2) == 0 and not state.reads[wreck], "scan: let go, it doesn't fall back to nothing")

    -- What was read before is known again, and stays so while the sensor hears less
    SensorModel.remember(state, wreck, 4)
    check(SensorModel.evaluate(state)[wreck].tier == 4, "remember: the wreck isn't read in full")

    -- A stronger scan reaches further, by the root of its gain
    local dials = SensorModel.copyDials(SensorModel.hulls.frigate)
    dials.scanGain = 9
    state = newState("frigate")
    local plain, strong = SensorModel.ranges(state, wreck), SensorModel.ranges(state, wreck, dials)
    check(math.abs(strong.scan4 / plain.scan4 - 3) < 0.05, "scan gain 9: L4 from %.0f m, %.0f m without", strong.scan4,
        plain.scan4)

    -- A ship firing heats up, and cools down after
    local fighter = { kind = "ship", label = "Fighter", pos = { x = 0, y = 0, z = 1e4 }, radius = 8, mw = 8, activity = "firing", hot = 0 }
    for _ = 1, 12 do SensorModel.stepObjectHeat(fighter, 0.5) end
    check(fighter.hot == 1, "heat: a firing ship at %.2f after 6 s, expected 1", fighter.hot)
    fighter.activity = "idle"
    SensorModel.stepObjectHeat(fighter, 2)
    check(close(fighter.hot, 0.8), "heat: an idle ship at %.2f after cooling 2 s, expected 0.8", fighter.hot)
end

function SensorModelTest:onInit()
    checkHullTable()
    checkScanBySize()
    checkScene()
    checkEchoes()
    checkStars()
    checkPlanets()
    checkHiding()
    checkFloor()
    checkStrip()
    checkOverTime()
    if #failures > 0 then
        error("SensorModelTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    Log.Info('SensorModelTest: passed')
    self:quit()
end

return SensorModelTest
