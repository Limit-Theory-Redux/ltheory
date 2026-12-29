--[[
HudProfileTest: checks the HUD profile (hud.toml), without drawing. TomlTest
checks the TOML it's written in.

- Presets: each makes a valid profile that survives writing and reading
  unchanged and lists every element at its default place; Limited's first
  mode, Roaming, shows them as its table says, Full always, Off never.
- Checking a profile: unknown elements and repeats are left out, numbers kept
  in range, a missing or unknown show and a missing element are as the preset
  has them, and the wrong format, a newer or no version, or no modes refused;
  a long name is cut at a whole character; a mode that isn't a table or has
  no list of items is left out, and items that aren't a list count as none,
  each with a warning.
- The profile in use: hud.toml wins over user.ini's pick when it's read, a
  later pick starts over, a missing file gets written, a valid one isn't
  rewritten, a broken one is replaced by the picked preset with its text kept
  in a backup, and one that isn't text or that a newer game made is never
  replaced; a changed show is kept and saved, a reset drops it, and a snapshot
  puts the profile back.
  These use a scratch file next to user.ini (`hud_test.toml`), removed again.

Logs "HudProfileTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')

---@class HudProfileTest: Application
local HudProfileTest = Subclass("HudProfileTest", Application)

local ELEMENTS = HudProfile.ELEMENTS
-- Limited's first mode, Roaming
local LIMITED = {
    ["speed-tape"] = "popup", ["ship-panel"] = "popup", ["travel-drive"] = "popup", ["travel-info"] = "popup",
    ["zone-line"] = "popup",
    ["camera-label"] = "always", ["aim-reticle"] = "always", ["action-line"] = "always",
    capacitor = "popup", ["heat-warning"] = "popup",
    ["missile-warning"] = "always", ["fleet-strip"] = "popup", ["weapon-groups"] = "popup",
    ["comms-log"] = "always",
    radar = "popup",
    ["target-panel"] = "popup",
    ["edge-glow"] = "always", ["places-in-view"] = "always",
    ["contacts-in-view"] = "always", ["target-brackets"] = "always",
    ["edge-markers"] = "hidden",
}

--- The item for element `id` in a profile's mode shown.
local function itemOf(profile, id)
    for _, item in ipairs(profile.modes[profile.mode].items) do
        if item.element == id then return item end
    end
    return nil
end

--- What `fn` returns, and the warnings it logs as one text.
local function withWarnings(fn)
    local realWarn, said = Log.Warn, {}
    Log.Warn = function(...) said[#said + 1] = string.format(...) end
    local ok, result = pcall(fn)
    Log.Warn = realWarn
    if not ok then error(result, 0) end
    return result, table.concat(said, "\n")
end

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
        check(read and read.preset == id and read.changed == false, id .. " preset keeps its id, unchanged")
        check(#profile.modes[profile.mode].items == #ELEMENTS, id .. " preset lists every element")
    end
    local limited, full, off = HudProfile.fromPreset("limited"), HudProfile.fromPreset("full"),
        HudProfile.fromPreset("off")
    for _, id in ipairs(ELEMENTS) do
        local def = HudElement.declaration(id)
        check(def ~= nil, id .. " is a HUD element")
        local place = def and HudElement.defaultPlace(def)
        local item = itemOf(limited, id)
        check(item and (place == nil and item.anchor == nil
                or place and item.anchor == place.anchor and item.x == place.x and item.y == place.y),
            "Limited: " .. id .. " at its default place")
        check(item and item.show == LIMITED[id], "Limited: " .. id .. " shows " .. LIMITED[id])
        check(itemOf(full, id).show == "always", "Full: " .. id .. " always shows")
        check(itemOf(off, id).show == "hidden", "Off: " .. id .. " is hidden")
    end
    check(HudProfile.fromPreset("nonsense").preset == "limited", "an unknown preset means Limited")

    -- checking a profile
    local data = HudProfile.fromPreset("limited")
    local mode = data.modes[data.mode]
    mode.items[#mode.items + 1] = { element = "no-such-element", anchor = "tl", x = 0, y = 0 }
    mode.items[#mode.items + 1] = { element = "zone-line", show = "always", anchor = "tl", x = 5, y = 5 }
    mode.items[1].size = 99
    mode.items[1].opacity = 0
    mode.items[2].anchor = "nowhere"
    mode.items[3].show = nil
    mode.items[4].show = "sometimes"
    table.remove(mode.items, 6) -- the radar
    data.changed = true
    local checked = HudProfile.decode(HudProfile.encode(data))
    local cm = checked and checked.modes[checked.mode]
    check(cm and #cm.items == #ELEMENTS, "an unknown element and a repeat are left out, a missing one added")
    check(checked and itemOf(checked, "zone-line").x == 40, "a repeated element keeps its first item")
    check(cm and cm.items[1].size == 4, "size kept in range")
    check(cm and cm.items[1].opacity == 0.1, "opacity kept from 0.1, so only the show hides an element")
    check(cm and cm.items[2].anchor == "bl", "an unknown anchor falls back to the element's own")
    check(checked and itemOf(checked, "travel-info").show == "popup", "no show: as the preset has it")
    check(checked and itemOf(checked, "zone-line").show == "popup", "an unknown show: as the preset has it")
    check(checked and itemOf(checked, "radar") and itemOf(checked, "radar").show == "popup",
        "a missing element joins as the preset has it")
    check(checked and checked.changed == true, "changed is kept")
    check(HudProfile.validate({ format = "other", version = 1, modes = {} }) == nil, "another format refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", version = 99, modes = {} }) == nil,
        "a newer version refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", modes = {} }) == nil, "no version refused")
    check(HudProfile.validate({ format = "ltr-hud-profile", version = 1 }) == nil, "no modes refused")
    -- An older file: a preset's former default becomes its default, once; other shows stay
    local older = HudProfile.fromPreset("limited")
    local function setShow(modeId, element, show)
        for _, item in ipairs(older.modes[modeId].items) do
            if item.element == element then item.show = show end
        end
    end
    local function showIn(profile, modeId, element)
        for _, item in ipairs(profile.modes[modeId].items) do
            if item.element == element then return item.show end
        end
    end
    setShow("roaming", "contacts-in-view", "popup")
    setShow("docking", "speed-tape", "always")
    setShow("combat", "contacts-in-view", "popup")
    setShow("travel", "radar", "hidden")
    setShow("travel", "capacitor", "hidden")
    local kept = HudProfile.decode(HudProfile.encode(older))
    check(showIn(kept, "roaming", "contacts-in-view") == "popup" and showIn(kept, "travel", "radar") == "hidden",
        "a file of this version keeps every show")
    older.version = 2
    local newer = HudProfile.decode(HudProfile.encode(older))
    check(showIn(newer, "travel", "radar") == "popup" and showIn(newer, "travel", "capacitor") == "popup"
        and showIn(newer, "roaming", "contacts-in-view") == "popup",
        "version 2: the defaults changed since become the defaults, those changed before stay")
    older.version = 1
    local moved = HudProfile.decode(HudProfile.encode(older))
    check(showIn(moved, "roaming", "contacts-in-view") == "always"
        and showIn(moved, "docking", "speed-tape") == "hidden" and showIn(moved, "travel", "radar") == "popup",
        "version 1: the former defaults become the defaults")
    check(showIn(moved, "combat", "contacts-in-view") == "popup", "version 1: a show the player picked stays")
    check(moved.version == HudProfile.fromPreset("limited").version, "and it is saved as this version")

    local named, e9 = HudProfile.fromPreset("limited"), "\195\169"
    named.name = "a" .. string.rep(e9, 40)
    local namedChecked = HudProfile.validate(named)
    check(namedChecked and namedChecked.name == "a" .. string.rep(e9, 29), "a long name cut at a whole character")
    local odd, said = withWarnings(function()
        return HudProfile.decode('format = "ltr-hud-profile"\nversion = 1\npreset = "limited"\n'
            .. '[modes]\ntravel = "fast"\n[modes.roaming]\nitems = { radar = { show = "always" } }\n'
            .. '[modes.combat]\nname = "Under fire"\n')
    end)
    check(odd and odd.modes.travel == nil and said:find("mode travel: not a table; left out", 1, true),
        "a mode that isn't a table: left out, with a warning")
    check(odd and odd.modes.combat == nil and said:find("mode combat: no list of items; left out", 1, true),
        "a mode without a list of items: left out, with a warning")
    check(odd and #odd.modes.roaming.items == #ELEMENTS and itemOf(odd, "radar").show == "popup"
        and said:find("mode roaming: items isn't a list", 1, true),
        "items that aren't a list: the elements as the preset has them, with a warning")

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
    check(HudProfile.current().preset == "off" and HudProfile.show("speed-tape") == "hidden", "a new pick starts over")
    HudProfile.save()
    HudProfile.reload()
    check(HudProfile.current().preset == "off", "the new pick was saved")

    local moved = HudProfile.fromPreset("limited")
    itemOf(moved, "zone-line").x = 400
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

    -- an older, hand-edited hud.toml (a comment, no shows, fewer elements):
    -- what it leaves out comes from its preset, and the file stays as it is
    -- until the profile changes
    local older = HudProfile.fromPreset("full")
    local olderMode = older.modes[older.mode]
    for i = #olderMode.items, 1, -1 do
        if i > 5 then table.remove(olderMode.items, i) else olderMode.items[i].show = nil end
    end
    local olderText = "# my HUD\n" .. HudProfile.encode(older)
    writeText(scratch, olderText)
    HudProfile.reload()
    check(HudProfile.show("radar") == "always" and HudProfile.show("speed-tape") == "always",
        "an older hud.toml: shows and elements as its preset has them")
    HudProfile.save()
    check(readText(scratch) == olderText, "a valid hud.toml isn't rewritten until the profile changes")

    -- a changed show: kept, saved, undone by a snapshot, dropped by a reset
    GameState.ui.hudPreset = "limited"
    HudProfile.save()
    local before = HudProfile.snapshot()
    HudProfile.setShow("speed-tape", "always")
    HudProfile.setShow("radar", "sometimes") -- not a show: ignored
    check(HudProfile.show("speed-tape") == "always" and HudProfile.current().changed, "a show changes the profile")
    check(HudProfile.show("radar") == "popup", "an unknown show is ignored")
    check(HudProfile.differsFrom(before), "a changed profile differs from its snapshot")
    HudProfile.save()
    HudProfile.reload()
    check(HudProfile.show("speed-tape") == "always" and HudProfile.current().changed, "a changed show is saved")
    HudProfile.restore(before)
    check(HudProfile.show("speed-tape") == "popup" and not HudProfile.differsFrom(before), "a snapshot puts it back")
    HudProfile.setShow("ship-panel", "hidden")
    HudProfile.reset()
    check(HudProfile.show("ship-panel") == "popup" and not HudProfile.current().changed, "a reset drops the changes")

    -- The free cursor needs something to point at
    HudProfile.useMode("travel")
    check(HudProfile.showing("contacts-in-view") == "hidden", "travelling, the contacts' marks are hidden")
    check(HudProfile.showing("contacts-in-view", true) == "always", "but show while the cursor is free")
    check(HudProfile.showing("radar", true) == HudProfile.show("radar"), "which changes nothing else")
    GameState.ui.hudPreset = "off"
    check(HudProfile.showing("contacts-in-view", true) == "hidden", "with the HUD off they stay hidden")
    GameState.ui.hudPreset = "limited"
    HudProfile.reset()
    check(HudProfile.item("ship-panel").opacity == 1, "opacity 1 by default")

    GameState.ui.hudPreset = "full"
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
