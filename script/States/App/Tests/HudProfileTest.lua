--[[
HudProfileTest: checks the HUD profile (hud.toml), without drawing. TomlTest
checks the TOML it's written in.

- Presets: each makes a valid profile that survives writing and reading
  unchanged; Limited holds the flight elements at their default places, Off none.
- Checking a profile: unknown elements are left out, numbers kept in range, and
  the wrong format, a newer or no version, or no modes refused.
- The profile in use: hud.toml wins over user.ini's pick when it's read, a
  later pick starts over, a missing file gets written, a broken one is
  replaced by the picked preset with its text kept in a backup, and one that
  isn't text or that a newer game made is never replaced.
  These use a scratch file next to user.ini (`hud_test.toml`), removed again.

Logs "HudProfileTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')

---@class HudProfileTest: Application
local HudProfileTest = Subclass("HudProfileTest", Application)

local FLIGHT = { "speed-tape", "ship-panel", "travel-info", "zone-line", "camera-label" }

function HudProfileTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end

    -- presets
    for _, id in ipairs(HudProfile.PRESET_IDS) do
        local profile = HudProfile.fromPreset(id)
        local written = HudProfile.encode(profile)
        local read, why = HudProfile.decode(written)
        check(read ~= nil, id .. " preset reads back: " .. tostring(why))
        check(read and HudProfile.encode(read) == written, id .. " preset survives writing and reading unchanged")
        check(read and read.preset == id, id .. " preset keeps its id")
    end
    local limited = HudProfile.fromPreset("limited")
    local items = limited.modes[limited.mode].items
    check(#items == #FLIGHT, "Limited holds the flight elements")
    for i, id in ipairs(FLIGHT) do
        local place = HudElement.defaultPlace(HudElement.get(id))
        local item = items[i]
        check(item and item.element == id and item.anchor == place.anchor and item.x == place.x and item.y == place.y,
            "Limited: " .. id .. " at its default place")
    end
    local off = HudProfile.fromPreset("off")
    check(#off.modes[off.mode].items == 0, "Off holds no elements")
    check(HudProfile.fromPreset("nonsense").preset == "limited", "an unknown preset means Limited")

    -- checking a profile
    local data = HudProfile.fromPreset("limited")
    local mode = data.modes[data.mode]
    mode.items[#mode.items + 1] = { element = "no-such-element", anchor = "tl", x = 0, y = 0 }
    mode.items[1].size = 99
    mode.items[2].anchor = "nowhere"
    local checked = HudProfile.decode(HudProfile.encode(data))
    local cm = checked and checked.modes[checked.mode]
    check(cm and #cm.items == #FLIGHT, "an unknown element is left out")
    check(cm and cm.items[1].size == 4, "size kept in range")
    check(cm and cm.items[2].anchor == "bl", "an unknown anchor falls back to the element's own")
    check(HudProfile.validate({ format = "other", version = 1, modes = {} }) == nil, "another format refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", version = 99, modes = {} }) == nil,
        "a newer version refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", modes = {} }) == nil, "no version refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", version = 1 }) == nil, "no modes refused")

    -- the profile in use, on a scratch file
    local scratch = Config.paths.files .. "hud_test.toml"
    local backup = Config.paths.files .. "hud_test_backup.toml"
    local realPath, realPreset = HudProfile.path, GameState.ui.hudPreset
    HudProfile.path = function() return scratch end
    local function readText(path)
        return File.Exists(path) and File.Read(path) or nil
    end
    local function writeText(path, t)
        assert(File.WriteCstr(path, t))
    end
    os.remove(scratch)
    os.remove(backup)

    GameState.ui.hudPreset = "full"
    HudProfile.reload()
    check(HudProfile.current().preset == "full", "no file: the picked preset")
    HudProfile.save()
    check(readText(scratch) == HudProfile.encode(HudProfile.current()), "no file: saving writes it")

    GameState.ui.hudPreset = "off"
    check(HudProfile.current().preset == "off" and HudProfile.item("speed-tape") == nil, "a new pick starts over")
    HudProfile.save()
    HudProfile.reload()
    check(HudProfile.current().preset == "off", "the new pick was saved")

    local moved = HudProfile.fromPreset("limited")
    moved.modes[moved.mode].items[4].x = 400 -- the zone line
    writeText(scratch, HudProfile.encode(moved))
    GameState.ui.hudPreset = "limited"
    HudProfile.reload()
    local zone = HudProfile.item("zone-line")
    check(zone and zone.x == 400, "hud.toml is used while it came from the picked preset")
    GameState.ui.hudPreset = "full"
    HudProfile.reload()
    zone = HudProfile.item("zone-line")
    check(HudProfile.current().preset == "limited" and GameState.ui.hudPreset == "limited" and zone
        and zone.x == 400, "read at start, hud.toml wins over user.ini's pick")
    GameState.ui.hudPreset = "full"
    zone = HudProfile.item("zone-line")
    check(HudProfile.current().preset == "full" and zone and zone.x == 40, "a pick after that starts over")

    local brokenText = 'format = "ltr-hud-profile\nversion = 1\n'
    writeText(scratch, brokenText)
    HudProfile.reload()
    check(HudProfile.current().preset == "full" and GameState.ui.hudPreset == "full", "broken: the pick stays")
    HudProfile.save()
    check(readText(backup) == brokenText, "broken: its text kept in the backup")
    check(readText(scratch) == HudProfile.encode(HudProfile.fromPreset("full")), "broken: replaced by the pick")

    local notText = "\255\254 not UTF-8"
    local out = assert(io.open(scratch, "wb"))
    out:write(notText)
    out:close()
    HudProfile.reload()
    check(HudProfile.current().preset == "full", "not text: the picked preset")
    HudProfile.save()
    local file = assert(io.open(scratch, "rb"))
    check(file:read("*a") == notText, "not text: never replaced")
    file:close()

    local newerText = 'format = "ltr-hud-profile"\nversion = 99\n'
    writeText(scratch, newerText)
    os.remove(backup)
    HudProfile.reload()
    check(HudProfile.current().preset == "full", "newer: the picked preset")
    HudProfile.save()
    check(readText(scratch) == newerText and readText(backup) == nil, "newer: never replaced, no backup")

    os.remove(scratch)
    os.remove(backup)
    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()

    Log.Info('HudProfileTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudProfileTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudProfileTest
