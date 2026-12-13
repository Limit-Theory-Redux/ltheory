--[[
HudCustomModesTest: checks the HUD modes a player adds, renames and deletes,
without drawing.

- Adding a mode: its id made from its name (unique, never "auto", "hidden" or
  "always"), its name checked (empty, too long, another mode's whatever the
  case; a file's long name cut at a whole character), its icon, what
  it starts from (a copy of a mode, every element hidden or always), the
  quick switcher's room, and at most MAX_MODES modes.
- Editing: a new name and icon keep the id, so the rules that show the mode
  keep working; another mode's name is refused.
- Deleting: refused while a rule shows the mode, while the rules are on and
  Otherwise does, and for the only mode; Otherwise and the mode in use move
  to another mode.
- Kept in hud.toml: a player's mode is written and read back; a file with
  too many modes, or too many on the quick switcher, is cut to the limits.
- The quick switcher's wheel shows a player's mode; Settings' mode dialog
  (new, edit, a name's problem, delete refused and done) and the mode the
  elements' table shows.

These use a scratch file next to user.ini (`hud_test.toml`), removed again.

Logs "HudCustomModesTest: N checks passed, M failed"; a failure ends with an
error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudModeIcons = require('UI.HmGui.Components.Hud.HudModeIcons')
local HudModeSwitcher = require('UI.HmGui.Components.Hud.HudModeSwitcher')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local HudModeDialog = require('UI.HmGui.Views.MainMenu.HudModeDialog')
local SettingsHud = require('UI.HmGui.Views.MainMenu.SettingsHud')

---@class HudCustomModesTest: Application
local HudCustomModesTest = Subclass("HudCustomModesTest", Application)

local function contains(list, value)
    for _, v in ipairs(list) do
        if v == value then return true end
    end
    return false
end

--- Whether every element of mode `id` shows as `show`.
local function allShow(id, show)
    for _, item in ipairs(HudProfile.mode(id).items) do
        if item.show ~= show then return false end
    end
    return true
end

function HudCustomModesTest:onInit()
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

    -- adding a mode
    local id, problem = HudProfile.addMode("Mining", "mining", "scanning", true)
    local mining = HudProfile.mode("mining")
    check(id == "mining" and problem == nil and mining and mining.name == "Mining" and mining.icon == "mining"
        and mining.switcher, "a new mode: its id from its name, its icon, on the switcher")
    local order = HudProfile.modeIds()
    check(order[#order] == "mining" and #order == 6 and HudProfile.current().changed, "a new mode comes last")
    check(HudProfile.show("radar", "mining") == HudProfile.show("radar", "scanning")
        and HudProfile.show("speed-tape", "mining") == HudProfile.show("speed-tape", "scanning"),
        "a new mode starts as the mode it copies")
    HudProfile.setShow("radar", "hidden", "mining")
    check(HudProfile.show("radar", "scanning") == "always", "the copy is its own: changing it leaves the mode copied")
    local _, taken = HudProfile.addMode("  mining ", "star", "roaming", false)
    check(taken and taken:find("Another mode is called Mining"), "another mode's name, whatever the case and spaces")
    local _, empty = HudProfile.addMode("   ", "star", "roaming", false)
    check(empty == "Give the mode a name.", "a name is needed")
    local _, long = HudProfile.addMode(string.rep("x", HudProfile.NAME_LENGTH + 1), "star", "roaming", false)
    check(long == "The name is too long.", "a name that's too long")
    check(HudProfile.addMode("Mining!", "nope", "hidden", false) == "mining_2"
        and HudProfile.mode("mining_2").icon == HudModeIcons.DEFAULT, "an id taken: a number added; an unknown icon")
    check(allShow("mining_2", "hidden"), "Nothing shown: every element hidden")
    check(HudProfile.addMode("Auto", "star", "always", false) == "auto_2" and allShow("auto_2", "always"),
        "never the id auto; Everything shown: every element always")
    check(HudProfile.addMode("???", "star", "hidden", false) == "mode", "a name without letters: the id mode")
    check(HudProfile.addMode("Hidden", "star", "always", false) == "hidden_2", "never the ids hidden or always")
    local data, e9 = HudProfile.fromPreset("limited"), "\195\169"
    data.modes.always = { name = "Always", items = {} }
    data.modes.roaming.name = "a" .. string.rep(e9, 30)
    local checked = HudProfile.validate(data)
    check(checked and not checked.modes.always, "a file's mode with a reserved id is left out")
    check(checked and checked.modes.roaming.name == "a" .. string.rep(e9, 19),
        "a file's long mode name cut at a whole character")

    -- the limits
    check(#HudProfile.switcherModes() == 6, "six modes on the switcher")
    HudProfile.addMode("Seven", "star", "hidden", true)
    HudProfile.addMode("Eight", "star", "hidden", true)
    local nine = HudProfile.addMode("Nine", "star", "hidden", true)
    check(#HudProfile.switcherModes() == HudProfile.MAX_SWITCHER and not HudProfile.mode(nine).switcher,
        "the switcher full: a new mode stays off it")
    HudProfile.setOnSwitcher(nine, true)
    check(not HudProfile.canBeOnSwitcher(nine) and not HudProfile.mode(nine).switcher
        and HudProfile.canBeOnSwitcher("mining"), "a ninth mode can't go on the switcher")
    while HudProfile.canAddMode() do HudProfile.addMode("Extra " .. #HudProfile.modeIds(), "star", "hidden", false) end
    local more, full = HudProfile.addMode("One more", "star", "hidden", false)
    check(#HudProfile.modeIds() == HudProfile.MAX_MODES and more == nil and full:find("at most"),
        "at most MAX_MODES modes")

    -- editing
    HudProfile.reset()
    HudProfile.addMode("Mining", "mining", "scanning", true)
    local rules = {}
    for i, r in ipairs(HudProfile.rules()) do rules[i] = r end
    rules[#rules + 1] = { when = "scanning", mode = "mining", hold = 0 }
    HudProfile.setRules(rules)
    check(HudProfile.editMode("mining", "Asteroids", "trade") and HudProfile.mode("mining").name == "Asteroids"
        and HudProfile.mode("mining").icon == "trade" and HudProfile.rules()[#rules].mode == "mining",
        "renamed: the id stays, and the rule that shows it with it")
    check(HudProfile.editMode("mining", "ASTEROIDS", "nope") and HudProfile.mode("mining").icon == "trade",
        "its own name in other letters; an unknown icon keeps its own")
    check(not HudProfile.editMode("mining", "combat", "trade") and HudProfile.mode("mining").name == "ASTEROIDS",
        "another mode's name is refused")

    -- deleting
    local why = HudProfile.whyKeepMode("mining")
    check(why and why:find("Rule " .. #rules) and not HudProfile.removeMode("mining"), "a rule shows it: kept")
    table.remove(rules)
    HudProfile.setRules(rules)
    HudProfile.setMode("mining", true)
    check(HudProfile.removeMode("mining") and HudProfile.mode("mining") == nil
        and not contains(HudProfile.modeIds(), "mining") and HudProfile.modeInUse() == HudProfile.otherwise(),
        "deleted: the mode in use goes to Otherwise's")
    HudProfile.addMode("Quiet", "off", "hidden", false)
    HudProfile.setOtherwise("quiet")
    check(HudProfile.whyKeepMode("quiet"):find("Otherwise") and not HudProfile.removeMode("quiet"),
        "Otherwise shows it while the rules are on: kept")
    HudProfile.setAuto(false)
    check(HudProfile.removeMode("quiet") and HudProfile.otherwise() == HudProfile.modeIds()[1],
        "the rules off: deleted, Otherwise goes to the first mode")
    check(HudProfile.whyKeepMode("nope") ~= nil and not HudProfile.removeMode("nope"), "no such mode")
    GameState.ui.hudPreset = "off"
    check(HudProfile.whyKeepMode(HudProfile.modeIds()[1]) == "It's the only mode.", "the only mode is kept")
    GameState.ui.hudPreset = "limited"

    -- kept in hud.toml
    HudProfile.reset()
    HudProfile.addMode("Mining", "mining", "hidden", true)
    HudProfile.setShow("radar", "always", "mining")
    HudProfile.save()
    local read = HudProfile.read(scratch)
    local back = read and read.modes.mining
    check(back and back.name == "Mining" and back.icon == "mining" and back.switcher
        and read.order[#read.order] == "mining", "a player's mode is written and read back")
    HudProfile.reload()
    check(HudProfile.show("radar", "mining") == "always" and HudProfile.show("zone-line", "mining") == "hidden",
        "and what it shows")
    local big = HudProfile.fromPreset("limited")
    for i = 1, 15 do
        big.modes["extra" .. i] = {
            name = "Extra " .. i, icon = "star", switcher = true, items = big.modes.roaming.items,
        }
        big.order[#big.order + 1] = "extra" .. i
    end
    local cut = HudProfile.decode(HudProfile.encode(big))
    local on = 0
    for _, m in pairs(cut and cut.modes or {}) do on = on + (m.switcher and 1 or 0) end
    check(cut and #cut.order == HudProfile.MAX_MODES and cut.modes.extra12 == nil and on == HudProfile.MAX_SWITCHER
        and not cut.modes.extra4.switcher, "a file with too many modes, or on the switcher, is cut to the limits")

    -- the quick switcher's wheel
    HudProfile.setAuto(false)
    local sw = HudModeSwitcher.new { scale = function() return 1 end }
    for _ = 1, math.ceil((HudModeSwitcher.HOLD + 0.1) * 60) do sw:update(1 / 60, true, 0, 0) end
    check(sw.open and sw.slots[#sw.slots] == "mining" and #sw.slots == 6, "the wheel shows a player's mode")
    sw:update(1 / 60, true, 0, 0, 6)
    sw:update(1 / 60, false, 0, 0)
    check(HudProfile.modeInUse() == "mining", "and its number picks it")
    sw:cancel()

    -- Settings' mode dialog
    HudProfile.reset()
    local created
    HudModeDialog.newMode("combat", function(newId)
        created = newId
        SettingsHud.showMode(newId)
    end)
    check(HudModeDialog.isOpen() and HudModeDialog.problem() == nil, "a new mode: a free name to start")
    HudModeDialog.setName("Combat")
    check(not HudModeDialog.ok() and HudModeDialog.problem():find("Combat"), "Create refuses another mode's name")
    HudModeDialog.setName("Salvage")
    HudModeDialog.setIcon("flag")
    HudModeDialog.setFrom("always")
    check(HudModeDialog.ok() and created == "salvage" and HudProfile.mode("salvage").icon == "flag"
        and allShow("salvage", "always") and not HudModeDialog.isOpen(), "Create adds the mode and names it")
    check(SettingsHud.shownMode() == "salvage", "the table shows the new mode")
    HudModeDialog.newMode("salvage")
    check(HudModeDialog.ok() and HudProfile.mode("new_mode").name == "New mode", "a new mode with the free name")
    HudModeDialog.editMode("salvage")
    HudModeDialog.setName("Wrecks")
    HudModeDialog.setSwitcher(false)
    local salvage = HudModeDialog.ok() and HudProfile.mode("salvage")
    check(salvage and salvage.name == "Wrecks" and not salvage.switcher, "OK keeps a new name and the switcher")
    HudModeDialog.editMode("combat")
    check(not HudModeDialog.delete() and HudModeDialog.isOpen(), "a mode a rule shows can't be deleted")
    HudModeDialog.close()
    HudModeDialog.editMode("salvage")
    check(HudModeDialog.delete() and HudProfile.mode("salvage") == nil and not HudModeDialog.isOpen(),
        "Delete takes the mode out")
    check(SettingsHud.shownMode() == HudProfile.modeInUse(), "the table shows the mode in use once its mode is gone")

    os.remove(scratch)
    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()

    Log.Info('HudCustomModesTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudCustomModesTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudCustomModesTest
