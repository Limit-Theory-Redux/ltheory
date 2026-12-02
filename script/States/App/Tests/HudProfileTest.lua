--[[
HudProfileTest: checks the HUD profile (hud.json) and the JSON it's written in,
without drawing.

- JSON: values read back as they were written, a file written from what was read
  is the same text, and a mistake is named with its line.
- Presets: each makes a valid profile that survives writing and reading
  unchanged; Limited holds the flight elements at their default places, Off none.
- Checking a profile: unknown elements are left out, numbers kept in range, and
  the wrong format, version or no modes refused.
- The profile in use: the Settings pick wins over hud.json, a missing file gets
  written, a broken one is replaced by Limited with its text kept in a backup.
  These use a scratch file next to user.ini (`hud_test.json`), removed again.

Logs "HudProfileTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Json = require('Shared.Json')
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

    -- JSON
    local value = { name = "Cockpit \"A\"\n", list = { 1, 2.5, -3, 0.1, true, false }, nested = { deep = { "x" } },
        empty = {}, unicode = "é ✓" }
    local text = Json.encode(value)
    local back, problem = Json.decode(text)
    check(back and not problem, "JSON reads back: " .. tostring(problem))
    check(back and Json.encode(back) == text, "JSON writes back the same text")
    check(back and back.name == value.name and back.list[4] == 0.1 and back.unicode == value.unicode, "JSON values")
    local objects = '{\n  "a": {},\n  "b": []\n}\n'
    local decoded = Json.decode(objects)
    check(decoded and Json.encode(decoded) == objects, "an empty object stays an object, an empty array an array")
    local _, broken = Json.decode('{\n  "a": 1,\n}')
    check(broken and broken:find("line 3"), "a mistake is named with its line: " .. tostring(broken))
    check(Json.decode("[1, 2") == nil and Json.decode("") == nil and Json.decode("{} x") == nil, "broken JSON refused")
    check(Json.decode('"\\u00e9"') == "é", "\\u escapes")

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
    local checked = HudProfile.validate(Json.decode(Json.encode(data)))
    local cm = checked and checked.modes[checked.mode]
    check(cm and #cm.items == #FLIGHT, "an unknown element is left out")
    check(cm and cm.items[1].size == 4, "size kept in range")
    check(cm and cm.items[2].anchor == "bl", "an unknown anchor falls back to the element's own")
    check(HudProfile.validate({ format = "other", version = 1, modes = {} }) == nil, "another format refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", version = 99, modes = {} }) == nil,
        "another version refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", version = 1 }) == nil, "no modes refused")

    -- the profile in use, on a scratch file
    local scratch = Config.paths.files .. "hud_test.json"
    local backup = Config.paths.files .. "hud_test_backup.json"
    local realPath, realPreset = HudProfile.path, GameState.ui.hudPreset
    HudProfile.path = function() return scratch end
    local function readText(path)
        local f = io.open(path, "r")
        if not f then return nil end
        local t = f:read("*a")
        f:close()
        return t
    end
    local function writeText(path, t)
        local f = assert(io.open(path, "w"))
        f:write(t)
        f:close()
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
    check(zone and zone.x == 400, "hud.json is used while it came from the picked preset")
    GameState.ui.hudPreset = "full"
    HudProfile.reload()
    zone = HudProfile.item("zone-line")
    check(HudProfile.current().preset == "full" and zone and zone.x == 40, "a different pick wins over hud.json")

    writeText(scratch, '{ "format": "ltr-hud-profile", ')
    HudProfile.reload()
    check(HudProfile.current().preset == "limited" and GameState.ui.hudPreset == "limited", "broken: Limited")
    HudProfile.save()
    check(readText(backup) == '{ "format": "ltr-hud-profile", ', "broken: its text kept in the backup")
    check(readText(scratch) == HudProfile.encode(HudProfile.fromPreset("limited")), "broken: replaced by Limited")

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
