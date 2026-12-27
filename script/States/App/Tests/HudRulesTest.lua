--[[
HudRulesTest: checks the rules that switch the HUD's modes, without drawing.

- The language (HudRules): rules that read, and the errors and warnings of
  those that don't (with "Did you mean"), units, conditions that use
  themselves; answers for states built by hand (since, no value, states,
  conditions, precedence); running a list of rules (order, otherwise, hold);
  the state built from HUD feeds; rules as rows of choices and in words.
- Presets and checking a profile: Limited's conditions and rules, Off and
  Full without rules; conditions and rules checked, a missing list as the
  preset has it, the reserved mode id.
- The rules at work (HudModeRules) on the profile in use: switching (their
  mode kept out of hud.toml, at a later save and after a restore too), the mode
  event, picks by hand holding until the situation changes or until Auto,
  back, off, edited rules, a picked mode deleted; the quick switcher's Auto
  slot; Settings' rule dialog (rows or text only, OK, Delete, a renamed
  condition). These use a scratch file next to user.ini (`hud_test.toml`),
  removed again.

Logs "HudRulesTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local UniverseScaleConfig = require('Config.Gen.UniverseScaleConfig')
local HudModeRules = require('UI.HmGui.Components.Hud.HudModeRules')
local HudModeSwitcher = require('UI.HmGui.Components.Hud.HudModeSwitcher')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local HudRuleRows = require('UI.HmGui.Components.Hud.HudRuleRows')
local HudRules = require('UI.HmGui.Components.Hud.HudRules')
local HudRuleDialog = require('UI.HmGui.Views.MainMenu.HudRuleDialog')

---@class HudRulesTest: Application
local HudRulesTest = Subclass("HudRulesTest", Application)

local G = UniverseScaleConfig.globalScale

local CONDITIONS = {
    { name = "hurt", label = "hurt", expr = "ship.hull < 50%" },
    { name = "busy", label = "busy", expr = "hurt or drive.state == active" },
}
local CYCLE = { { name = "a", label = "a", expr = "b" }, { name = "b", label = "b", expr = "a" } }

local function same(a, b) return table.concat(a, ",") == table.concat(b, ",") end

local function names(list, field)
    local out = {}
    for i, item in ipairs(list or {}) do out[i] = item[field] end
    return out
end

local function state(values, time, events)
    return { values = values, time = time or 100, events = events or {} }
end

local function contact(kind, standing, tier, known, distance, ghost)
    return { object = { kind = kind, standing = standing }, reading = { tier = tier }, known = known,
        distance = distance, ghost = ghost == true }
end

--- HUD feeds as HudFeeds holds them: flying at 50 m/s in open space, nothing happening.
local function feeds()
    local f = {
        time = 100, events = {},
        flight = { speed = 50 * G, maxSpeed = 100 * G },
        ship = { hull = 1, shield = 0.5 },
        navigation = { driveState = "idle", driveCharge = 0, zoneType = Enums.GravityWellZone.OpenSpace,
            autopilot = false, autopilotEta = 0, dockState = "none" },
        view = { cameraName = "Chase" },
    }
    function f:note(name) self.events[name] = self.time end
    return f
end

function HudRulesTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end
    local function errorOf(text, conditions, self)
        return HudRules.compile(text, conditions, self).errors[1] or ""
    end
    local function says(text, part, conditions, self)
        local e = errorOf(text, conditions, self)
        check(e:find(part, 1, true) ~= nil, text .. ": " .. part .. " (said: " .. e .. ")")
    end

    -- the language: rules that read
    for _, text in ipairs({ "ship.hull < 50%", "since(hit) < 8s", "drive.state in [charging, active, decelerating]",
        "target.kind == station and target.distance < 10km", "not (scanning or autopilot.on)", 'camera == "chase"',
        "contacts.hostile >= 1", "speed > 1.5km/s", "true", "autopilot.eta <= 30s or since(zone) < 500ms",
        "hurt and not busy", "zone != open_space" }) do
        local k = HudRules.compile(text, CONDITIONS)
        check(k.ok and #k.warnings == 0, text .. " reads (" .. tostring(k.errors[1]) .. ")")
    end
    -- and their errors
    says("", "Write a rule")
    says("ship.hul < 50%", "Did you mean ship.hull?")
    says("since(hti) < 8s", "Did you mean since(hit)?")
    says("drive.state == chraging", "Did you mean charging?")
    says("drive.state < active", "can only be == or !=")
    says("ship.hull", "A number on its own isn't yes or no")
    says("camera", "camera needs a value")
    says("ship.hull < 50km", "ship.hull is in %, not km")
    says("ship.hull < 50", "did you mean 50%?")
    says("contacts.heard > 2s", "is a count")
    says("speed < 10s", "speed is in m/s, not s")
    says("(ship.hull < 50%", 'Expected ")"')
    says("ship.hull <", "The rule stops too early")
    says("ship.hull < 50% 3", "something left over")
    says("ship.hull $ 3", "I can't read")
    says("10x > 3", "I can't read")
    says("foo(hit) < 2s", "There's no foo()")
    says("since() < 2s", "since() needs one event")
    says("zone in [planet, ocean]", '"ocean" isn\'t a value of zone')
    says("speed in [chase]", "works on states")
    says("scanning == 3", "compares a number")
    says("scanning < true", "Only numbers can be compared")
    says("ship.hull < 50% or nope", '"nope" isn\'t something rules can read')
    says("hurt", "hurt uses itself", CONDITIONS, "hurt")
    says("b", "b leads back to a", CYCLE, "a")
    local later = HudRules.compile("since(lock) < 8s or since(scanned) < 8s")
    check(later.ok and #later.warnings == 2 and later.warnings[1]:find("nothing in the game sends it yet", 1, true),
        "what isn't in the game yet: warnings, not errors (" .. table.concat(later.warnings, "; ") .. ")")
    local loop = HudRules.compile("since(mode) < 2s")
    check(loop.ok and #loop.warnings == 1 and loop.warnings[1]:find("since(mode)", 1, true),
        "since(mode), which the rules' own switches set: a warning, not an error")
    check(HudRules.nameTaken("and") and HudRules.nameTaken("speed") and HudRules.nameTaken("station")
        and HudRules.nameTaken("hit") and not HudRules.nameTaken("under_fire"), "names a condition can't have")

    -- answers
    local st = state({ ["ship.hull"] = 0.4, ["drive.state"] = "active", camera = "chase", scanning = false },
        100, { hit = 95 })
    local function test(text, conditions) return HudRules.test(text, st, conditions) end
    check(test("ship.hull < 50%") and test("ship.hull >= 0.4") and not test("ship.hull > 40%"), "numbers")
    check(test("since(hit) < 8s") and not test("since(hit) < 4s") and test("since(zone) > 1000s"), "since; never")
    check(test("drive.state in [charging, active]") and test("drive.state != idle") and test('camera == "chase"'),
        "states")
    check(not test("target.distance < 10km") and not test("target.distance > 10km")
        and not test("target.distance != 5m"), "no value: every comparison false")
    check(test("not scanning") and test("not locked_on") and not test("locked_on"), "no and no value as a no")
    check(test("hurt and busy", CONDITIONS) and not test("not hurt", CONDITIONS), "conditions, inside conditions")
    check(not test("not scanning and ship.hull > 90%")
        and not test("scanning or ship.hull < 50% and drive.state == idle")
        and test("(scanning or ship.hull < 50%) and drive.state == active"), "not, and, or, brackets")
    check(not test("ship.hul < 50%") and not test("a", CYCLE), "a rule that doesn't read never holds")

    -- running rules
    local rules = { { when = "since(hit) < 8s", mode = "combat", hold = 0 },
        { when = "drive.state == active", mode = "travel", hold = 0 } }
    local mode, at = HudRules.pick(rules, "roaming", st, nil, {})
    check(mode == "combat" and at == 1, "the first rule that holds")
    mode, at = HudRules.pick(rules, "roaming", state({ ["drive.state"] = "idle" }), nil, {})
    check(mode == "roaming" and at == nil, "none: otherwise")
    local held, memory = { { when = "scanning", mode = "scanning", hold = 5 } }, {}
    check(HudRules.pick(held, "roaming", state({ scanning = true }, 100), nil, memory) == "scanning"
        and HudRules.pick(held, "roaming", state({ scanning = false }, 103), nil, memory) == "scanning"
        and HudRules.pick(held, "roaming", state({ scanning = false }, 106), nil, memory) == "roaming",
        "a hold: the rule's mode a while after it stops holding")

    -- the state from the feeds
    local f = feeds()
    local s = HudRules.state(f)
    local v = s.values
    check(math.abs(v.speed - 50) < 1e-6 and v.camera == "chase" and v.zone == "open_space"
        and v["drive.state"] == "idle" and v["autopilot.on"] == false and v["autopilot.eta"] == nil
        and v["ship.hull"] == 1 and s.time == 100 and s.events == f.events and v["dock.state"] == "none",
        "flying: speed in m/s, camera, zone, not docking")
    check(v["target.exists"] == false and v["target.kind"] == "none" and v["contacts.heard"] == 0
        and v.scanning == false and v.heard_within == nil, "no sensor: no target, nothing heard")
    local station = contact("station", "neutral", 3, 3, 8000)
    f.sensor = { scanning = true, heardWithin = 5000, target = { contact = station }, objects = { station,
        contact("ship", "hostile", 1, 2, 3000), contact("ship", "hostile", 0, 2, 900, true),
        contact("asteroid", nil, 2, 2, 100), contact("star", nil, 1, 1, 1e9) } }
    f.navigation.zoneType, f.view.cameraName = Enums.GravityWellZone.Planet, "FirstPerson"
    f.navigation.autopilot, f.navigation.autopilotEta, f.navigation.dockState = true, 42, "leaving"
    v = HudRules.state(f, s).values
    check(v["target.exists"] and v["target.kind"] == "station" and v["target.standing"] == "neutral"
        and v["target.tier"] == 3 and v["target.distance"] == 8000, "the target, classed")
    check(v["contacts.heard"] == 2 and v["contacts.hostile"] == 1 and v["contacts.nearest_hostile"] == 3000
        and v.scanning and v.heard_within == 5000, "contacts: heard, hostile (not ghosts, nor a rock or a star)")
    check(v.zone == "planet" and v.camera == "first_person" and v["autopilot.eta"] == 42
        and v["dock.state"] == "leaving", "zone, camera, autopilot, docking")
    f.sensor.target = { contact = contact("ship", "hostile", 1, 1, 2000) }
    v = HudRules.state(f, s).values
    check(v["target.kind"] == "unknown" and v["target.standing"] == "unknown", "a target only heard: unknown")
    f.sensor.target, f.sensor.targeted = nil, true
    v = HudRules.state(f, s).values
    check(v["target.exists"] and v["target.tier"] == 0 and v["target.kind"] == "unknown"
        and v["target.distance"] == nil, "a target not heard at all: there, unknown, no distance")
    check(v["weapons.capacitor"] == nil, "no capacitor: no charge")
    check(v.locked_on == false, "no missile homing on you: not locked on")
    f.missiles = { count = 1, impact = 6 }
    check(HudRules.state(f, s).values.locked_on == true, "a missile homing on you: locked on")
    f.missiles = nil
    f.weapons = { charge = 0.2 }
    v = HudRules.state(f, s).values
    local low = HudRules.compile("weapons.capacitor < 25%")
    check(v["weapons.capacitor"] == 0.2 and low.ok and #low.warnings == 0
        and HudRules.test("weapons.capacitor < 25%", HudRules.state(f)), "the capacitor's charge, read as a share")

    -- rules as rows, and in words
    local rows = HudRuleRows.fromText("under_fire and ship.hull < 0.5 and drive.state != idle and since(hit) < 8000ms"
        .. " and not autopilot.on and target.distance >= 1500m", HudProfile.fromPreset("limited").conditions)
    check(rows and rows.join == "and" and #rows.rows == 6 and rows.rows[1].s == "c:under_fire"
        and rows.rows[2].val == "50%" and rows.rows[3].op == "not" and rows.rows[3].val == "idle"
        and rows.rows[4].s == "e:hit" and rows.rows[4].val == "8s" and rows.rows[5].op == "not"
        and rows.rows[6].val == "1.5km", "a chain as rows, values in their units")
    check(rows and HudRuleRows.toText(rows.rows, rows.join) == "under_fire and ship.hull < 50% and drive.state != idle"
        .. " and since(hit) < 8s and not autopilot.on and target.distance >= 1.5km", "rows as a rule")
    check(HudRuleRows.fromText("a or b and c", CYCLE) == nil and HudRuleRows.fromText("(scanning)") ~= nil
        and HudRuleRows.fromText("ship.hull < drive.charge") == nil and HudRuleRows.fromText("ship.hull <") == nil,
        "mixed and/or, or a test that isn't simple: no rows")
    local pieces = HudRuleRows.phrase("under_fire or since(zone) > 5s", HudProfile.fromPreset("limited").conditions)
    local said = {}
    for i, piece in ipairs(pieces) do said[i] = piece.text end
    check(table.concat(said) == "under fire or no zone for 5s" and pieces[1].strong and not pieces[2].strong,
        "a rule in words: " .. table.concat(said))
    check(HudRuleRows.phrase("(a or b) and c", CYCLE)[1].code, "a rule the rows can't show: its text")
    check(HudRuleRows.formatNumber(0.125, "%") == "12.5%" and HudRuleRows.formatNumber(2500, "m/s") == "2.5km/s"
        and HudRuleRows.formatNumber(0.25, "s") == "250ms" and HudRuleRows.formatNumber(3, "") == "3"
        and HudRuleRows.formatNumber(12.345, "m/s") == "12.345m/s", "numbers in their units, as precise as typed")
    check(HudRuleRows.uses("under_fire or x", "under_fire") and not HudRuleRows.uses("target.kind == station", "kind")
        and not HudRuleRows.uses('camera == "busy"', "busy"), "uses: whole names, not a path's part or a quote")
    check(HudRuleRows.rename('busy and not busy_x or "busy" == ship.busy', "busy", "b2")
        == 'b2 and not busy_x or "busy" == ship.busy', "rename: whole names only, not in quotes")

    -- presets
    local limited = HudProfile.fromPreset("limited")
    check(same(names(limited.conditions, "name"), { "under_fire", "travelling", "docking" })
        and same(names(limited.rules, "mode"), { "docking", "combat", "travel" })
        and same(names(limited.rules, "when"), { "docking", "under_fire", "travelling" }),
        "Limited's rules, docking first")
    check(limited.otherwise == "roaming" and limited.auto == true and limited.pickHolds == "situation",
        "Limited: otherwise Roaming, the rules on, a pick holds until the situation changes")
    for _, c in ipairs(limited.conditions) do
        check(HudRules.compile(c.expr, limited.conditions, c.name).ok, "Limited's " .. c.name .. " reads")
    end
    for _, r in ipairs(limited.rules) do check(HudRules.compile(r.when, limited.conditions).ok, r.when .. " reads") end
    s.values["target.kind"], s.values["target.distance"], s.values["dock.state"] = "station", 8000, "none"
    check(not HudRules.test("docking", s, limited.conditions), "docking: not for a station near")
    local docking = true
    for _, phase in ipairs({ "approaching", "entering", "docked", "leaving" }) do
        s.values["dock.state"] = phase
        docking = docking and HudRules.test("docking", s, limited.conditions)
    end
    s.values["target.kind"] = "none"
    check(docking and HudRules.test("docking", s, limited.conditions),
        "docking: while the docking flies the ship, from the approach until it's clear, target or not")
    for _, id in ipairs({ "off", "full" }) do
        local p = HudProfile.fromPreset(id)
        check(#p.rules == 0 and p.otherwise == id and #p.conditions == 3, HudProfile.presetName(id) .. ": no rules")
    end

    -- checking a profile
    local data = HudProfile.fromPreset("limited")
    data.conditions = { { name = "hurt", label = "hurt", expr = "ship.hull < 50%" },
        { name = "Bad Name", expr = "true" }, { name = "speed", expr = "true" }, { name = "station", expr = "true" },
        { name = "hurt", expr = "true" }, { name = "noexpr" }, { name = "broken", expr = "ship.hul < 1" } }
    data.rules = { { when = "hurt", mode = "combat", hold = 99 }, { when = "true", mode = "nope" }, { mode = "travel" },
        { when = "ship.hul < 1", mode = "travel" } }
    data.otherwise, data.auto, data.pickHolds = "nope", false, "auto"
    data.modes.auto = { name = "Auto", items = {} }
    local checked = HudProfile.decode(HudProfile.encode(data)) or {}
    check(same(names(checked.conditions, "name"), { "hurt", "broken" }),
        "conditions: bad, taken and repeated names and no rule left out; one that doesn't read kept")
    check(same(names(checked.rules, "when"), { "hurt", "ship.hul < 1" }) and checked.rules[1].hold == 60,
        "rules: unknown modes and no rule left out, a hold kept in range, one that doesn't read kept")
    check(checked.otherwise == "roaming" and checked.auto == false and checked.pickHolds == "auto",
        "an unknown otherwise: the preset's; the switch and how a pick holds kept")
    check(checked.modes and checked.modes.auto == nil, "a mode called auto is left out")
    data = HudProfile.fromPreset("limited")
    data.conditions, data.rules, data.pickHolds, data.modes.docking = nil, nil, "nope", nil
    checked = HudProfile.decode(HudProfile.encode(data)) or {}
    check(#checked.conditions == 3 and same(names(checked.rules, "mode"), { "combat", "travel" })
        and checked.pickHolds == "situation", "no lists: the preset's, without rules for missing modes")
    data.rules = {}
    checked = HudProfile.decode(HudProfile.encode(data)) or {}
    check(checked.rules and #checked.rules == 0, "no rules is kept")
    local e9 = "\195\169" -- a two-byte character
    data.rules, data.conditions = {}, {}
    for i = 1, 9 do
        data.rules[i] = { when = "scanning", mode = "combat" }
        data.conditions[i] = { name = "c" .. i, label = "a" .. string.rep(e9, 30), expr = "scanning" }
    end
    checked = HudProfile.decode(HudProfile.encode(data)) or {}
    check(#checked.rules == HudProfile.MAX_RULES and #checked.conditions == HudProfile.MAX_CONDITIONS,
        "no more rules and conditions than Settings has room for")
    check(checked.conditions[1] and checked.conditions[1].label == "a" .. string.rep(e9, 19),
        "a long label cut at a whole character")

    -- the rules at work, on the profile in use (a scratch file)
    local scratch = Config.paths.files .. "hud_test.toml"
    local realPath, realPreset = HudProfile.path, GameState.ui.hudPreset
    HudProfile.path = function() return scratch end
    local function readMode()
        local profile = HudProfile.read(scratch)
        return profile and profile.mode
    end
    os.remove(scratch)
    GameState.ui.hudPreset = "limited"
    HudProfile.reload()
    HudProfile.save()
    local runner = HudModeRules.new()
    f = feeds()
    check(runner:on() and runner:inControl(), "Limited: the rules are on")
    check(not runner:update(f) and HudProfile.modeInUse() == "roaming" and runner:rulesPick() == "roaming",
        "nothing happening: Roaming")
    f:note("hit")
    check(runner:update(f) and HudProfile.modeInUse() == "combat" and runner.rule == 2, "a hit: Combat")
    check(readMode() == "roaming" and f.events.mode == f.time,
        "the rules' switch: hud.toml not written, the mode event")
    local function savedWith(id)
        local saved = HudProfile.read(scratch)
        return saved ~= nil and saved.mode == id and not saved.modes.scanning.switcher
    end
    HudProfile.setOnSwitcher("scanning", false) -- a change, so the save writes
    HudProfile.save()
    check(savedWith("roaming") and HudProfile.modeInUse() == "combat",
        "the rules' switch: nor at the next save, which writes the profile")
    os.remove(scratch) -- so only this save can write it
    HudProfile.restore(HudProfile.snapshot())
    HudProfile.save()
    check(savedWith("roaming") and HudProfile.modeInUse() == "combat",
        "a restore: the rules' mode stays in use and out of hud.toml")
    f.time = f.time + 9
    check(runner:update(f) and HudProfile.modeInUse() == "roaming", "eight seconds on: Roaming again")
    f.navigation.dockState = "approaching"
    f:note("hit")
    check(runner:update(f) and HudProfile.modeInUse() == "docking", "docking: Docking, under fire too")
    f.navigation.dockState, f.time = "leaving", f.time + 9
    check(not runner:update(f) and HudProfile.modeInUse() == "docking", "undocking: still Docking")
    f.navigation.dockState = "none"
    check(runner:update(f) and HudProfile.modeInUse() == "roaming", "the controls back: Roaming")
    check(runner:pick("scanning") and HudProfile.modeInUse() == "scanning" and not runner:inControl()
        and runner:picked() == "scanning", "picked by hand")
    f.time = f.time + 1
    check(not runner:update(f) and HudProfile.modeInUse() == "scanning", "the pick holds while the situation does")
    f.navigation.driveState = "charging"
    check(runner:update(f) and HudProfile.modeInUse() == "travel" and runner:inControl(),
        "the situation changes: the rules pick again")
    HudProfile.setPickHolds("auto")
    runner:pick("scanning")
    f.navigation.driveState = "idle"
    check(not runner:update(f) and HudProfile.modeInUse() == "scanning", "holding until Auto: the situation changed")
    check(runner:resume() and HudProfile.modeInUse() == "roaming" and runner:inControl(), "Auto: the rules' mode")
    HudProfile.setPickHolds("situation")
    runner:pick("docking")
    check(runner:back() and HudProfile.modeInUse() == "roaming" and runner:picked() == "roaming",
        "a tap: the mode before, by hand")
    HudProfile.setAuto(false)
    f:note("hit")
    check(not runner:on() and not runner:update(f) and HudProfile.modeInUse() == "roaming" and runner:picked() == nil,
        "the rules off: no switching")
    check(runner:pick("combat") and readMode() == "combat", "the rules off: a pick is written to hud.toml")
    HudProfile.setAuto(true)
    runner:pick("scanning")
    HudProfile.setRules({ { when = "scanning", mode = "scanning" } })
    check(runner:update(f) and HudProfile.modeInUse() == "roaming" and runner:picked() == nil,
        "edited rules: the pick and the memory forgotten")
    local early = HudModeRules.new()
    early:pick("travel")
    check(not early:update(f) and HudProfile.modeInUse() == "travel", "a pick before the first update holds")
    HudProfile.setRules({ { when = "drive.state == charging", mode = "travel" } })
    HudProfile.setPickHolds("auto")
    runner:update(f)
    HudProfile.addMode("Mining", "mining", "hidden", true)
    runner:pick("mining")
    check(HudProfile.removeMode("mining") and not runner:update(f) and runner:picked() == nil,
        "a picked mode deleted: the pick dropped")
    f.navigation.driveState = "charging"
    check(runner:update(f) and HudProfile.modeInUse() == "travel", "a picked mode deleted: the rules switch again")
    f.navigation.driveState = "idle"
    HudProfile.setPickHolds("situation")

    -- the quick switcher's Auto
    check(pcall(function() return Tex2D.Load("mode-icon/auto"), Tex2D.Load("mode-icon/auto-glow") end),
        "Auto's icon and its glow load")
    HudProfile.reset()
    f.time = f.time + 10 -- the last hit long ago
    runner = HudModeRules.new()
    runner:update(f)
    local sw = HudModeSwitcher.new { scale = function() return 1 end, rules = runner }
    local function hold()
        for _ = 1, math.ceil((HudModeSwitcher.HOLD + 0.1) * 60) do sw:update(1 / 60, true, 0, 0) end
    end
    local function frame(down, number) sw:update(1 / 60, down, 0, 0, number) end
    hold()
    check(sw.open and sw.slots[1] == HudModeSwitcher.AUTO and #sw.slots == 6, "the wheel: Auto first")
    frame(true, 4)
    frame(false)
    check(HudProfile.modeInUse() == "scanning" and runner:picked() == "scanning" and sw.named == "scanning",
        "a mode on the wheel: picked by hand")
    hold()
    frame(true, 1)
    frame(false)
    check(runner:inControl() and HudProfile.modeInUse() == "roaming" and sw.named == HudModeSwitcher.AUTO,
        "Auto: the rules pick again")
    frame(true)
    frame(false)
    check(HudProfile.modeInUse() == "scanning" and runner:picked() == "scanning", "a tap: the mode before, by hand")
    HudProfile.setAuto(false)
    hold()
    check(sw.open and sw.slots[1] == "roaming" and #sw.slots == 5, "the rules off: no Auto")
    sw:cancel()

    -- Settings' rule dialog
    HudProfile.reset()
    HudRuleDialog.editRule(nil)
    check(HudRuleDialog.isOpen() and HudRuleDialog.rowCount() == 1, "a new rule: one row")
    HudRuleDialog.setText("ship.hull < 50% and drive.state == idle")
    check(HudRuleDialog.rowCount() == 2, "a chain of two tests: two rows")
    HudRuleDialog.setText("(ship.hull < 50% or scanning) and autopilot.on")
    check(HudRuleDialog.rowCount() == nil, "brackets: text only")
    HudRuleDialog.setText("since(hit) < 8s or since(fire) < 8s or locked_on or since(lock) < 8s or scanning")
    check(HudRuleDialog.rowCount() == nil, "five tests: text only (the dialog has rows for four)")
    HudRuleDialog.setText(string.rep("scanning or ", 40) .. "scanning")
    check(not HudRuleDialog.ok() and HudRuleDialog.isOpen(), "OK refuses a rule over 400 characters")
    HudRuleDialog.setText("ship.hul < 50%")
    check(not HudRuleDialog.ok() and HudRuleDialog.isOpen(), "OK refuses a rule that doesn't read")
    HudRuleDialog.setText("scanning")
    check(HudRuleDialog.ok() and not HudRuleDialog.isOpen() and #HudProfile.rules() == 4
        and HudProfile.rules()[4].when == "scanning", "OK adds the new rule at the bottom")
    HudRuleDialog.editRule(4)
    check(HudRuleDialog.delete() and #HudProfile.rules() == 3, "Delete takes the rule out")
    HudRuleDialog.editCondition(1)
    HudRuleDialog.setName("Hit Recently")
    check(not HudRuleDialog.ok(), "OK refuses a name rules can't use")
    HudRuleDialog.setName("travelling")
    check(not HudRuleDialog.ok(), "OK refuses another condition's name")
    HudRuleDialog.setName("hit_recently")
    check(HudRuleDialog.ok() and HudProfile.conditions()[1].name == "hit_recently"
        and HudProfile.rules()[2].when == "hit_recently", "a renamed condition: the rules that use it follow")
    HudRuleDialog.editCondition(2)
    check(not HudRuleDialog.delete() and HudRuleDialog.isOpen(), "a condition a rule uses can't be deleted")
    HudRuleDialog.close()
    HudRuleDialog.editCondition(nil)
    check(HudRuleDialog.ok() and #HudProfile.conditions() == 4 and HudProfile.conditions()[4].name == "new_condition"
        and HudProfile.conditions()[4].expr == "ship.hull < 50%", "a new condition: a free name, a rule to start")
    HudRuleDialog.editCondition(4)
    check(HudRuleDialog.delete() and #HudProfile.conditions() == 3, "an unused condition can be deleted")

    os.remove(scratch)
    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()

    Log.Info('HudRulesTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudRulesTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudRulesTest
