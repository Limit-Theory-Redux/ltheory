--[[
HudShareTest: checks exporting and importing the HUD (HudShare and Settings >
HUD's dialogs), without drawing.

- Exporting: the file's name; all modes or some, with their elements' shows,
  places, sizes, text sizes and opacity; the switching or not (rules only for
  the modes that go, Otherwise only when its mode goes); saved in the HUD
  folder and listed from it.
- Reading: no text, not TOML, not a HUD; what the check leaves out kept as
  notes.
- Importing into the HUD: a mode replacing yours of the same name, added
  ("Combat 2" when its name is taken) or skipped; the switching added (a
  condition you have kept once, one with your name and another rule renamed,
  in the rules too), replacing yours or skipped; more modes than a HUD holds
  refused, and so are added rules or conditions past their limits; a file with
  two modes of one name (a note; only the first replaces yours).
- Replacing the whole HUD: its modes and name, the picked preset kept, your
  switching kept when the file has none, the mode in use kept when it can be.
- The Export and Import dialogs: names and picks, Save file, the files
  listed, pasted text and a dropped file, the choices, Import.

These use a scratch file next to user.ini (`hud_test.toml`) and files in the
HUD folder, removed again. The clipboard isn't touched.

Logs "HudShareTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local HudRuleRows = require('UI.HmGui.Components.Hud.HudRuleRows')
local HudShare = require('UI.HmGui.Components.Hud.HudShare')
local HudExportDialog = require('UI.HmGui.Views.MainMenu.HudExportDialog')
local HudImportDialog = require('UI.HmGui.Views.MainMenu.HudImportDialog')

---@class HudShareTest: Application
local HudShareTest = Subclass("HudShareTest", Application)

local function contains(list, value)
    for _, v in ipairs(list) do
        if v == value then return true end
    end
    return false
end

local function conditionNamed(name)
    for _, c in ipairs(HudProfile.conditions()) do
        if c.name == name then return c end
    end
    return nil
end

local function anyNote(notes, pattern)
    for _, note in ipairs(notes) do
        if note:find(pattern) then return true end
    end
    return false
end

function HudShareTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end

    local scratch = Config.paths.files .. "hud_test.toml"
    local realPath, realPreset = HudProfile.path, GameState.ui.hudPreset
    HudProfile.path = function() return scratch end
    os.remove(scratch)
    GameState.ui.hudPreset = "limited"
    HudProfile.reload()
    local made = {} -- files written in the HUD folder, removed at the end

    -- exporting
    check(HudShare.fileName("My HUD: v2/3") == "My HUD_ v2_3.toml" and HudShare.fileName("   ") == "HUD.toml",
        "an export's file name keeps letters, digits, spaces, - and _")
    HudProfile.setPlace("target-panel", { anchor = "br", x = 1678, y = 805, size = 1.3, text = 1.1 }, "combat")
    HudProfile.setOpacity("target-panel", 0.8, "combat")
    local all = HudShare.read(HudShare.exportText("Everything", HudProfile.modeIds(), true))
    local panel
    for _, item in ipairs(all and all.profile.modes.combat.items or {}) do
        if item.element == "target-panel" then panel = item end
    end
    check(all and all.name == "Everything" and #all.profile.order == 5 and all.switching
        and #all.profile.rules == 3 and #all.profile.conditions == 3, "an export of everything reads back whole")
    check(panel and panel.anchor == "br" and panel.x == 1678 and panel.y == 805 and panel.size == 1.3
        and panel.text == 1.1 and panel.opacity == 0.8, "each element keeps its place, size, text size and opacity")
    local oneText = HudShare.exportText("Combat only", { "combat" }, false)
    local one = HudShare.read(oneText)
    check(one and #one.profile.order == 1 and one.profile.order[1] == "combat" and not one.switching
        and not oneText:find("rules") and not oneText:find("conditions"), "some modes, without the switching")
    local two = HudShare.read(HudShare.exportText("Two", { "travel", "combat" }, true))
    check(two and #two.profile.rules == 2 and two.profile.order[1] == "travel" and two.switching,
        "rules go only for the modes that go, in the profile's order")
    check(not HudShare.exportText("Two", { "travel", "combat" }, true):find("otherwise"),
        "Otherwise goes only when its mode does")
    local path = HudShare.save("Share test", { "combat", "roaming" }, true)
    made[#made + 1] = path
    check(path == HudShare.folder() .. "Share test.toml" and File.Exists(path), "Save file writes to the HUD folder")
    local listed
    for _, file in ipairs(HudShare.files()) do
        if file.name == "Share test" then listed = file end
    end
    check(listed and listed.path == path and listed.import and #listed.import.profile.order == 2,
        "the HUD folder's files are listed, each read")

    -- reading
    local none, why = HudShare.read("   ")
    check(none == nil and why == "There's no text to read.", "no text")
    none, why = HudShare.read("modes = [")
    check(none == nil and why:find("^It isn't TOML"), "not TOML")
    none, why = HudShare.read('format = "something"\nversion = 1\n')
    check(none == nil and why:find("^It isn't a HUD this game can read"), "not a HUD")
    none, why = HudShare.read(string.rep(" ", HudShare.MAX_TEXT) .. oneText)
    check(none == nil and why:find("too long"), "text over MAX_TEXT isn't read")
    local odd = oneText:gsub('element = "speed%-tape"', 'element = "digital-speed"')
    local withNotes = HudShare.read(odd, "odd.toml", true)
    check(withNotes and anyNote(withNotes.notes, "no HUD element digital%-speed"),
        "what the check leaves out is kept as notes")
    local modded = HudShare.read((oneText:gsub('element = "speed%-tape"', 'element = "kestrel.digital-speed"')),
        "modded.toml", true)
    local keptItem
    for _, item in ipairs(modded and modded.profile.modes.combat.items or {}) do
        if item.element == "kestrel.digital-speed" then keptItem = item end
    end
    check(keptItem and not anyNote(modded.notes, "kestrel"), "a mod's element the game hasn't is kept, not left out")

    -- importing into the HUD: a changed Combat and a new Dogfight
    local before = HudProfile.snapshot()
    HudProfile.setPlace("target-panel", { size = 1.5 }, "combat")
    HudProfile.addMode("Dogfight", "star", "combat", true)
    HudProfile.setConditions({
        { name = "under_fire", label = "under fire", expr = "since(hit) < 3s" },
        { name = "travelling", label = "travelling", expr = "drive.state in [charging, active, decelerating]" },
    })
    HudProfile.setRules({ { when = "under_fire and not travelling", mode = "dogfight", hold = 2 } })
    local shared = HudShare.read(HudShare.exportText("Dogfight HUD", { "combat", "dogfight" }, true))
    HudProfile.restore(before)
    check(shared and #shared.profile.order == 2 and shared.switching, "the HUD to import reads")
    local choices = HudShare.choices(shared)
    check(choices.modes.combat == "replace" and choices.modes.dogfight == "add" and choices.switching == "add"
        and not choices.whole, "at first a mode replaces yours of its name, a new one is added, rules are added")
    check(HudShare.import(shared, choices), "importing into the HUD")
    check(HudProfile.item("target-panel", "combat").size == 1.5 and HudProfile.mode("dogfight")
        and HudProfile.mode("dogfight").name == "Dogfight" and #HudProfile.modeIds() == 6
        and HudProfile.current().changed, "Combat replaced, Dogfight added")
    check(conditionNamed("travelling") and conditionNamed("under_fire").expr:find("8s")
        and conditionNamed("under_fire_2") and conditionNamed("under_fire_2").expr == "since(hit) < 3s"
        and #HudProfile.conditions() == 4, "a condition you have is kept once; one with another rule is renamed")
    local last = HudProfile.rules()[#HudProfile.rules()]
    check(#HudProfile.rules() == 4 and last.when == "under_fire_2 and not travelling" and last.mode == "dogfight"
        and last.hold == 2, "the rules are added after yours, using the renamed condition")
    check(HudProfile.current().preset == "limited", "an import keeps the picked preset")

    HudProfile.restore(before)
    choices = HudShare.choices(shared)
    choices.modes.combat, choices.modes.dogfight, choices.switching = "add", "skip", "replace"
    check(HudShare.import(shared, choices), "importing with other choices")
    local combat2 = HudProfile.mode("combat_2")
    check(combat2 and combat2.name == "Combat 2" and HudProfile.item("target-panel", "combat").size == 1.3
        and HudProfile.item("target-panel", "combat_2").size == 1.5, "a mode added beside yours of its name")
    check(not HudProfile.mode("dogfight") and #HudProfile.rules() == 0 and #HudProfile.conditions() == 2,
        "a skipped mode stays out, and its rules with it; the switching replaced")

    HudProfile.restore(before)
    choices = HudShare.choices(shared)
    choices.switching = "skip"
    HudShare.import(shared, choices)
    check(#HudProfile.rules() == 3 and #HudProfile.conditions() == 3, "the switching skipped")

    HudProfile.restore(before)
    local extras = {}
    for i = 1, 11 do extras[i] = HudProfile.addMode("Extra " .. i, "star", "roaming", false) end
    local crowd = HudShare.read(HudShare.exportText("Crowd", HudProfile.modeIds(), false), "crowd", true)
    HudProfile.restore(before)
    local crowdChoices = HudShare.choices(crowd)
    check(crowd and #crowd.profile.order == 16 and #crowd.notes == 0 and HudShare.problem(crowd, crowdChoices) == nil,
        "16 modes fit, and an export without rules reads without notes")
    crowdChoices.modes.combat = "add"
    check(HudShare.problem(crowd, crowdChoices) == "A HUD has at most 16 modes: skip 1 more."
        and not HudShare.import(crowd, crowdChoices) and #HudProfile.modeIds() == 5, "more modes than a HUD holds")
    crowdChoices.modes[extras[1]] = "skip"
    check(HudShare.problem(crowd, crowdChoices) == nil, "skipping one makes room")

    -- an Add past the quick switcher's room: what doesn't fit comes off it
    local room = HudProfile.MAX_SWITCHER - #HudProfile.switcherModes()
    for _, id in ipairs(HudProfile.modeIds()) do HudProfile.setOnSwitcher(id, false) end
    local wheel = {}
    for i = 1, room + 1 do wheel[i] = HudProfile.addMode("Wheel " .. i, "star", "roaming", true) end
    local wheels = HudShare.read(HudShare.exportText("Wheels", wheel, false), "wheels", true)
    HudProfile.restore(before)
    local wheelChoices = HudShare.choices(wheels)
    check(HudShare.offSwitcher(wheels, wheelChoices) == 1, "an Add past the quick switcher's room: one won't be on it")
    check(HudShare.import(wheels, wheelChoices) and #HudProfile.switcherModes() == HudProfile.MAX_SWITCHER
        and not HudProfile.mode(wheel[room + 1]).switcher, "the switcher full, the last added mode off it")
    HudProfile.restore(before)

    -- a file with two modes of one name: the first replaces yours, the other is added
    local twinsText = HudShare.exportText("Twins", { "travel", "combat" }, true)
    local twins = HudShare.read((twinsText:gsub('name = "Combat"', 'name = "TRAVEL"')), "twins", true)
    local twinChoices = twins and HudShare.choices(twins)
    check(twins and anyNote(twins.notes, "mode combat: same name as mode travel")
        and twinChoices.modes.travel == "replace" and twinChoices.modes.combat == "add"
        and HudShare.yours(twins, "combat") == nil, "two modes of one name: a note, and only the first has yours")
    local twin = twins and HudShare.import(twins, twinChoices) and HudProfile.mode("travel_2")
    local twinRules = HudProfile.rules()
    check(twin and twin.name == "TRAVEL 2" and #HudProfile.modeIds() == 6 and #twinRules == 5
        and twinRules[4].mode == "travel_2" and twinRules[5].mode == "travel",
        "the other is added under a free name, and each one's rules show its own mode")
    HudProfile.restore(before)

    -- adding a switching past the limit on rules or conditions: refused, nothing left out
    local busyRules = {}
    for i = 1, HudProfile.MAX_RULES do busyRules[i] = { when = "under_fire", mode = "combat", hold = i } end
    HudProfile.setRules(busyRules)
    local busyText = HudShare.exportText("Busy", HudProfile.modeIds(), true)
    HudProfile.restore(before)
    local busy = HudShare.read(busyText, "busy", true)
    local busyChoices = HudShare.choices(busy)
    local tooManyRules = "A HUD has at most 7 rules: adding its switching makes 10. Replace yours or skip it."
    check(HudShare.problem(busy, busyChoices) == tooManyRules and not HudShare.import(busy, busyChoices)
        and #HudProfile.rules() == 3, "adding rules past the limit is refused, and yours stay")
    busyChoices.switching = "replace"
    check(HudShare.problem(busy, busyChoices) == nil and HudShare.import(busy, busyChoices)
        and #HudProfile.rules() == HudProfile.MAX_RULES, "replacing your rules with as many fits")
    HudProfile.restore(before)
    local many = {}
    for i = 1, HudProfile.MAX_CONDITIONS do
        many[i] = { name = "near_" .. i, label = "near " .. i, expr = "since(hit) < " .. i .. "s" }
    end
    HudProfile.setRules({})
    HudProfile.setConditions(many)
    local manyHud = HudShare.read(HudShare.exportText("Many", HudProfile.modeIds(), true), "many", true)
    HudProfile.restore(before)
    local manyChoices = HudShare.choices(manyHud)
    check(HudShare.problem(manyHud, manyChoices)
        == "A HUD has at most 8 conditions: adding its switching makes 11. Replace yours or skip it."
        and not HudShare.import(manyHud, manyChoices) and #HudProfile.conditions() == 3,
        "adding conditions past the limit is refused, and yours stay")

    -- replacing the whole HUD
    crowdChoices.whole = true
    HudProfile.setMode("combat", true)
    check(HudShare.import(crowd, crowdChoices) and #HudProfile.modeIds() == 16 and HudProfile.current().name == "Crowd"
        and HudProfile.current().preset == "limited", "the whole HUD replaced, with its name and the picked preset")
    check(#HudProfile.conditions() == 3 and #HudProfile.rules() == 3 and HudProfile.modeInUse() == "combat",
        "a file without switching keeps your switching; the mode in use stays when the file has it")
    HudProfile.restore(before)
    HudProfile.setMode("roaming", true)
    local oneChoices = HudShare.choices(one)
    oneChoices.whole = true
    check(HudShare.import(one, oneChoices) and HudProfile.modeInUse() == "combat" and #HudProfile.rules() == 1,
        "the mode in use goes when the file hasn't it; your rules stay for the modes it has")
    HudProfile.restore(before)
    HudProfile.setMode("combat", true)
    local wholeChoices = HudShare.choices(shared)
    wholeChoices.whole = true
    HudShare.import(shared, wholeChoices)
    check(#HudProfile.modeIds() == 2 and HudProfile.modeInUse() == "combat" and #HudProfile.rules() == 1
        and HudProfile.rules()[1].when == "under_fire and not travelling", "the whole HUD with its switching")
    HudProfile.restore(before)

    -- renaming a condition in a rule
    check(HudRuleRows.rename('under_fire and not under_fire_x or "under_fire" == ship.under_fire', "under_fire", "uf2")
        == 'uf2 and not under_fire_x or "under_fire" == ship.under_fire', "renaming a condition: whole names only")

    -- the Export dialog
    HudExportDialog.open()
    check(HudExportDialog.isOpen() and #HudExportDialog.picked() == 5 and HudExportDialog.problem() == nil,
        "Export opens with every mode picked")
    HudExportDialog.setName("  ")
    check(HudExportDialog.problem() == "Give the export a name." and HudExportDialog.save() == nil, "a name is needed")
    HudExportDialog.setName("Dialog test")
    for _, id in ipairs(HudProfile.modeIds()) do HudExportDialog.setPicked(id, false) end
    check(HudExportDialog.problem() == "Pick at least one mode.", "a mode is needed")
    HudExportDialog.setPicked("scanning", true)
    HudExportDialog.setSwitching(false)
    local saved = HudExportDialog.save()
    made[#made + 1] = saved
    local back = saved and HudShare.readFile(saved)
    check(back and #back.profile.order == 1 and back.profile.order[1] == "scanning" and not back.switching
        and HudExportDialog.text() == HudShare.exportText("Dialog test", { "scanning" }, false),
        "Save file writes what the dialog picked")
    HudExportDialog.close()

    -- the Import dialog
    HudImportDialog.open()
    local names = {}
    for i, entry in ipairs(HudImportDialog.entries()) do names[i] = entry.name end
    check(contains(names, "Share test") and contains(names, "Dialog test") and HudImportDialog.picked() ~= nil,
        "Import lists the HUD folder's files and picks one")
    HudImportDialog.useText("not a hud")
    local picked, problem = HudImportDialog.picked()
    check(HudImportDialog.entries()[1].name == "Pasted text" and picked == nil and problem:find("TOML")
        and HudImportDialog.problem() ~= nil, "pasted text that isn't a HUD")
    HudImportDialog.useText(busyText)
    check(HudImportDialog.problem() == tooManyRules and not HudImportDialog.import() and HudImportDialog.isOpen(),
        "a HUD whose rules don't fit beside yours: Import says why and does nothing")
    HudImportDialog.useText(HudShare.exportText("Pasted", { "combat" }, false))
    check(#HudImportDialog.entries() == #names + 1 and HudImportDialog.picked() ~= nil
        and HudImportDialog.choices().modes.combat == "replace", "pasted text replaces the earlier paste")
    HudImportDialog.useFile(saved)
    check(HudImportDialog.entries()[1].name == "Dropped: Dialog test.toml"
        and HudImportDialog.choices().modes.scanning == "replace", "a dropped file")
    HudImportDialog.setMode("scanning", "add")
    check(HudImportDialog.import() and not HudImportDialog.isOpen() and HudProfile.mode("scanning_2")
        and HudProfile.mode("scanning_2").name == "Scanning 2", "Import makes the changes and closes")
    HudProfile.restore(before)

    for _, file in ipairs(made) do os.remove(file) end
    os.remove(scratch)
    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()

    Log.Info('HudShareTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudShareTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudShareTest
