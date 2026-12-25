--[[
HudModesTest: checks the HUD's modes and the quick switcher, without drawing.

- Presets: Limited's five modes in order, with their names, icons and what
  each shows; Off and Full one mode each; every mode on the switcher, the first
  in use; every mode icon's textures load.
- Checking a profile: a mode's unknown icon and missing name are as its preset
  has them (else the default icon and its id), `switcher = false` is kept, a
  mode added by hand is kept, after the listed ones, with every element; a mode
  without items is left out; the mode in use falls back to the first.
- The profile in use: putting a mode in use writes hud.toml, which keeps it;
  going back toggles between the last two; the switcher's modes; what a mode
  shows is set per mode; a reset and a new preset start over. These use a
  scratch file next to user.ini (`hud_test.toml`), removed again.
- The switcher, driven frame by frame on a test profile: a tap goes back, a
  hold opens the wheel, letting go toward a mode picks it, a number picks, the
  middle keeps the mode, fewer than two modes shows the name; which slot a
  pointer is toward.

Logs "HudModesTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudModeIcons = require('UI.HmGui.Components.Hud.HudModeIcons')
local HudModeSwitcher = require('UI.HmGui.Components.Hud.HudModeSwitcher')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local GeneralActions = require('Input.ActionBindings.GeneralActions')

---@class HudModesTest: Application
local HudModesTest = Subclass("HudModesTest", Application)

local LIMITED_MODES = { "roaming", "travel", "scanning", "combat", "docking" }
local LIMITED_NAMES = { "Roaming", "Travel", "Scanning", "Combat", "Docking" }
-- What Limited shows, per element: a letter per mode in LIMITED_MODES' order
local LIMITED = {
    ["speed-tape"] = "papah", ["ship-panel"] = "phhap", ["travel-drive"] = "pahhh", ["travel-info"] = "pahhh",
    ["zone-line"] = "pahhp",
    ["camera-label"] = "aaaaa", radar = "phaap", ["target-panel"] = "phaaa", ["edge-glow"] = "aaaaa",
    ["places-in-view"] = "aaahh",
    ["contacts-in-view"] = "ahaah", ["target-brackets"] = "ahaaa", ["edge-markers"] = "hhaah",
    ["heat-warning"] = "ppppp", ["aim-reticle"] = "aaaaa", capacitor = "phaah", ["missile-warning"] = "aaaaa",
    ["action-line"] = "aaaaa", ["fleet-strip"] = "pppap", ["comms-log"] = "aaaaa", ["weapon-groups"] = "phaah",
}
local LETTERS = { a = "always", p = "popup", h = "hidden" }

local function itemOf(mode, id)
    for _, item in ipairs(mode.items) do
        if item.element == id then return item end
    end
    return nil
end

local function same(a, b) return table.concat(a, ",") == table.concat(b, ",") end

--- A HUD profile for the switcher: modes `ids`, all on the switcher, the first in use.
local function testProfile(ids)
    local p = { modes = {}, inUse = ids[1], prev = nil }
    for _, id in ipairs(ids) do p.modes[id] = { name = id, icon = "star", switcher = true } end
    function p.switcherModes()
        local on = {}
        for _, id in ipairs(ids) do
            if p.modes[id].switcher then on[#on + 1] = id end
        end
        return on
    end
    function p.modeInUse() return p.inUse end
    function p.mode(id) return p.modes[id or p.inUse] end
    function p.setMode(id)
        if not p.modes[id] or id == p.inUse then return false end
        p.prev, p.inUse = p.inUse, id
        return true
    end
    function p.back() return p.prev ~= nil and p.setMode(p.prev) end
    return p
end

function HudModesTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end

    -- presets
    local limited = HudProfile.fromPreset("limited")
    check(same(limited.order, LIMITED_MODES) and limited.mode == "roaming", "Limited: five modes, Roaming in use")
    for m, id in ipairs(LIMITED_MODES) do
        local mode = limited.modes[id]
        check(mode and mode.name == LIMITED_NAMES[m] and mode.icon == id and mode.switcher == true,
            "Limited: " .. id .. "'s name, icon, on the switcher")
        for element, letters in pairs(LIMITED) do
            local item = mode and itemOf(mode, element)
            local show = LETTERS[letters:sub(m, m)]
            check(item and item.show == show, "Limited: " .. element .. " in " .. id .. " shows " .. show)
        end
    end
    for _, id in ipairs({ "off", "full" }) do
        local profile = HudProfile.fromPreset(id)
        check(same(profile.order, { id }) and profile.mode == id and profile.modes[id].icon == id,
            HudProfile.presetName(id) .. ": one mode")
    end
    for _, name in ipairs(HudModeIcons.NAMES) do
        local ok = pcall(function()
            return Tex2D.Load("mode-icon/" .. name), Tex2D.Load("mode-icon/" .. name .. "-glow")
        end)
        check(ok, "mode icon " .. name .. " and its glow load")
    end
    check(HudModeIcons.has("combat") and not HudModeIcons.has("nope"), "known icons")
    check(GeneralActions.HudModes ~= nil, "the HUD modes key is a binding")

    -- checking a profile
    local data = HudProfile.fromPreset("limited")
    data.modes.travel.icon = "nope"
    data.modes.scanning.name = nil
    data.modes.combat.switcher = false
    data.modes.mining = { name = "Mining", icon = "mining", items = { { element = "radar", show = "always" } } }
    data.modes.custom = { icon = "zzz", items = {} }
    data.modes.broken = { name = "No items" }
    data.order = { "travel", "roaming", "travel", "nope" }
    data.mode = "combat"
    local checked = HudProfile.decode(HudProfile.encode(data))
    local cm = checked and checked.modes or {}
    check(cm.travel and cm.travel.icon == "travel", "an unknown icon: as the preset has it")
    check(cm.scanning and cm.scanning.name == "Scanning", "no name: as the preset has it")
    check(cm.combat and cm.combat.switcher == false and cm.docking.switcher == true, "off the switcher is kept")
    check(cm.mining and cm.mining.icon == "mining" and #cm.mining.items == #HudProfile.ELEMENTS
        and itemOf(cm.mining, "radar").show == "always", "a mode added by hand is kept, with every element")
    check(cm.mining and itemOf(cm.mining, "edge-markers").show == "hidden",
        "a hand-added mode's missing elements: as the preset's first mode")
    check(cm.custom and cm.custom.name == "custom" and cm.custom.icon == HudModeIcons.DEFAULT,
        "a mode the preset doesn't have: its id and the default icon")
    check(checked and cm.broken == nil, "a mode without items is left out")
    local order = checked and checked.order or {}
    check(same(order, { "travel", "roaming", "combat", "custom", "docking", "mining", "scanning" }),
        "the listed modes in order, once each; the rest after, by id: " .. table.concat(order, ","))
    check(checked and checked.mode == "combat", "the mode in use is kept")
    data.mode = "nope"
    checked = HudProfile.decode(HudProfile.encode(data))
    check(checked and checked.mode == "travel", "an unknown mode in use: the first")
    check(HudProfile.validate({ format = "ltr-hud-profile", version = 1, modes = { a = { name = "A" } } }) == nil,
        "no usable mode refused")

    -- the profile in use, on a scratch file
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
    check(HudProfile.modeInUse() == "roaming" and same(HudProfile.modeIds(), LIMITED_MODES), "Limited: Roaming in use")
    check(same(HudProfile.switcherModes(), LIMITED_MODES) and HudProfile.previousMode() == nil, "all on the switcher")
    check(HudProfile.setMode("combat") and HudProfile.modeInUse() == "combat", "a mode put in use")
    check(readMode() == "combat", "putting a mode in use writes hud.toml")
    check(HudProfile.previousMode() == "roaming", "the mode before is known")
    check(not HudProfile.setMode("combat") and not HudProfile.setMode("nope"), "the mode in use or none: no change")
    HudProfile.reload()
    check(HudProfile.modeInUse() == "combat" and HudProfile.previousMode() == nil, "hud.toml keeps the mode in use")
    check(not HudProfile.back(), "nothing to go back to after reading hud.toml")
    HudProfile.setMode("travel")
    check(HudProfile.back() and HudProfile.modeInUse() == "combat" and readMode() == "combat", "back")
    check(HudProfile.back() and HudProfile.modeInUse() == "travel", "back again: the other one")
    local before = HudProfile.snapshot()
    HudProfile.setMode("combat")
    HudProfile.restore(before)
    check(HudProfile.modeInUse() == "travel" and HudProfile.previousMode() == nil,
        "a restore forgets a previous mode that's in use again")

    check(HudProfile.show("edge-markers", "roaming") == "hidden"
        and HudProfile.show("edge-markers", "combat") == "always", "shows per mode")
    check(HudProfile.show("travel-info") == "always" and HudProfile.show("radar") == "hidden", "the mode in use's")
    check(HudProfile.show("radar", "nope") == "hidden", "an unknown mode shows nothing")
    HudProfile.setShow("radar", "hidden", "combat")
    check(HudProfile.show("radar", "combat") == "hidden" and HudProfile.show("radar", "scanning") == "always"
        and HudProfile.current().changed, "a show set in one mode")
    HudProfile.setOnSwitcher("docking", false)
    HudProfile.setOnSwitcher("nope", true)
    check(same(HudProfile.switcherModes(), { "roaming", "travel", "scanning", "combat" }), "taken off the switcher")
    HudProfile.save()
    HudProfile.reload()
    check(not HudProfile.mode("docking").switcher and HudProfile.show("radar", "combat") == "hidden",
        "the switcher and shows are saved")
    HudProfile.reset()
    check(HudProfile.mode("docking").switcher and HudProfile.modeInUse() == "roaming"
        and not HudProfile.current().changed, "a reset starts over")
    HudProfile.setMode("scanning")
    GameState.ui.hudPreset = "full"
    check(same(HudProfile.modeIds(), { "full" }) and HudProfile.modeInUse() == "full"
        and HudProfile.previousMode() == nil, "a new preset: its modes, nothing to go back to")

    os.remove(scratch)
    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()

    -- the switcher, frame by frame
    local HOLD = HudModeSwitcher.HOLD
    local p = testProfile({ "a", "b", "c", "d", "e" })
    local sw = HudModeSwitcher.new { scale = function() return 1 end, profile = p }
    local function frame(down, dx, dy, number) sw:update(1 / 60, down, dx or 0, dy or 0, number) end
    local function hold(seconds) for _ = 1, math.ceil(seconds * 60) do frame(true) end end
    local function tap() frame(true); frame(true); frame(false) end

    tap()
    check(p.inUse == "a" and not sw.open and sw.named == nil, "a tap with no mode before: nothing")
    frame(true, 0, 0, 3)
    check(not sw.open and p.inUse == "a", "a number before the wheel opens: nothing")
    hold(HOLD + 0.05)
    check(sw.open and #sw.slots == 5 and sw.hover == nil, "a hold opens the wheel, the pointer in the middle")
    local a = math.rad(72) -- toward slot 2
    frame(true, math.sin(a) * 200, -math.cos(a) * 200)
    check(sw.hover == 2, "the pointer toward a mode")
    frame(false)
    check(p.inUse == "b" and not sw.open and sw.named == "b" and sw:nameAlpha() == 1, "letting go picks it")
    tap()
    check(p.inUse == "a" and sw.named == "a", "a tap goes back")
    tap()
    check(p.inUse == "b", "a tap again: the other one")
    hold(HOLD + 0.1)
    frame(true, 0, 0, 4)
    check(p.inUse == "d" and not sw.open, "a number picks")
    frame(false)
    check(p.inUse == "d", "letting go after a number: nothing more")
    hold(HOLD + 0.1)
    frame(true, 30, 0)
    check(sw.open and sw.hover == nil, "near the middle: no mode")
    frame(false)
    check(p.inUse == "d" and not sw.open, "letting go in the middle keeps the mode")
    hold(HOLD + 0.1)
    frame(true, 5000, 0)
    check(sw.px == HudModeSwitcher.OUTER and sw.hover == 2, "the pointer stays on the wheel")
    sw:cancel()
    frame(false)
    check(p.inUse == "d" and not sw.open, "cancelled: nothing")
    sw:update(HudModeSwitcher.NAME_TIME + HudModeSwitcher.NAME_FADE + 0.1, false, 0, 0, nil)
    check(sw:nameAlpha() == 0, "the name fades")

    local q = testProfile({ "x", "y" })
    q.modes.y.switcher = false
    q.setMode("y")
    q.setMode("x")
    local one = HudModeSwitcher.new { scale = function() return 1 end, profile = q }
    for _ = 1, math.ceil((HOLD + 0.1) * 60) do one:update(1 / 60, true, 0, 0, nil) end
    check(not one.open and one.named == "x", "fewer than two modes: the name, no wheel")
    one:update(1 / 60, false, 0, 0, nil)
    check(q.inUse == "x", "letting go after the name: no going back")

    local slotAt = HudModeSwitcher.slotAt
    check(slotAt(0, -100, 4) == 1 and slotAt(100, 0, 4) == 2 and slotAt(0, 100, 4) == 3 and slotAt(-100, 0, 4) == 4,
        "four slots clockwise from the top")
    check(slotAt(-20, -100, 5) == 1 and slotAt(100, 0, 3) == 2 and slotAt(-100, 0, 3) == 3, "slots' edges")
    check(slotAt(10, 10, 4) == nil and slotAt(0, -100, 0) == nil and slotAt(0, -100, 1) == 1, "the middle; one slot")

    Log.Info('HudModesTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudModesTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudModesTest
