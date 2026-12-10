--[[
HudModsTest: checks mods' HUD elements (HudMods) without drawing them, from a
scratch mods folder next to user.ini (`hud_mods_test/`, with its switches in
`hud_mods_test.toml` and its HUD profile in `hud_mods_test_hud.toml`), removed
again. The folder holds the example mod (res/mods/example) and mods that
break on purpose.

- Finding: every element is listed, off; a broken manifest, a folder name that
  isn't one, a newer feeds version say why.
- Turning on: code that doesn't load (a syntax error, a global the fence
  hasn't, an option key that's taken) says why, file and line, and stays off;
  the example's elements are defined with their options, and mods.toml keeps
  which are on.
- The fence: an element sees only the feeds it reads and the clocks of the
  events it has news of, can't change them, and the first error it raises
  turns it off.
- The profile: adding, removing and replacing a mod's element in a mode (and
  the hidden built-in back), its options (in range, read back, kept in
  hud.toml, set on its elements), its items kept while it's off; the in-flight
  host follows what's on.
- Edit HUD: Add lists an element in the mode and picks it, Remove takes a
  mod's out (not a built-in), Replace puts one in another's place; the Add
  list says what the mode lists and what failed; each is one step to undo, a
  slider's drag of an option too; Reset options; Cancel puts it all back.
- mods.toml: one that isn't TOML is left as it is, and kept as a backup when a
  mod is switched.

Logs "HudModsTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local HudModHost = require('UI.HmGui.Components.Hud.HudModHost')
local HudMods = require('UI.HmGui.Components.Hud.HudMods')
local HudOptions = require('UI.HmGui.Components.Hud.HudOptions')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local HudProfileItems = require('UI.HmGui.Components.Hud.HudProfileItems')
local HudElementPicker = require('UI.HmGui.Views.MainMenu.HudElementPicker')
local HudLayoutEditor = require('UI.HmGui.Views.MainMenu.HudLayoutEditor')

---@class HudModsTest: Application
local HudModsTest = Subclass("HudModsTest", Application)

local EXAMPLE = HudMods.EXAMPLE
local EXAMPLE_FILES = {
    "mod.toml", "hud/elements/bar-speedometer/element.toml", "hud/elements/bar-speedometer/element.lua",
    "hud/elements/shield-ring/element.toml", "hud/elements/shield-ring/element.lua",
}
local MANIFEST = 'name = "%s"\nkind = "speed"\nreads = ["flight"]\nanchor = "tl"\nhome = [100, 100]\n'
    .. 'box = [-20, -20, 20, 20]\n'

-- Mods that break on purpose: element folder, element.toml, element.lua
local BROKEN = {
    { "bad-box", 'name = "Bad box"\nkind = "speed"\nanchor = "mc"\nhome = [960, 540]\nbox = [10, -10, -10, 10]\n' },
    { "far-home", 'name = "Far home"\nkind = "speed"\nanchor = "tl"\nhome = [100, 3000]\nbox = [-20, -20, 20, 20]\n' },
    { "too-new", MANIFEST:format("Too new") .. "feeds = 99\n" },
    { "Bad_Name", MANIFEST:format("Bad name") },
    { "syntax", MANIFEST:format("Syntax"), "return {\n    new = function()\n        local e = {\n    end,\n}\n" },
    { "escape", MANIFEST:format("Escape"), 'local f = io.open("x.txt", "w")\nreturn { new = function() end }\n' },
    { "taken", MANIFEST:format("Taken") .. '[[options]]\nkey = "show"\ntype = "boolean"\ndefault = true\n',
        "return { new = function() return { draw = function() end } end }\n" },
    { "nosy", MANIFEST:format("Nosy"), "return { new = function() return {\n"
        .. "    update = function(self, feeds) error('ship ' .. tostring(feeds.ship)) end,\n"
        .. "    draw = function() end } end }\n" },
    { "clock", MANIFEST:format("Clock") .. 'news = ["speed"]\n', "return { new = function() return {\n"
        .. "    update = function(self, feeds)\n"
        .. "        error(string.format('since %s %s', feeds:since('speed'), feeds:since('hit'))) end,\n"
        .. "    draw = function() end } end }\n" },
    { "writer", MANIFEST:format("Writer"), "return { new = function() return {\n"
        .. "    update = function(self, feeds) feeds.flight.speed = 0 end,\n"
        .. "    draw = function() end } end }\n" },
}

function HudModsTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end

    -- the scratch mods folder
    local root = Config.paths.files .. "hud_mods_test/"
    local switches = Config.paths.files .. "hud_mods_test.toml"
    local written, folders = {}, {}
    local function write(path, text)
        local folder = ""
        for part in (path:match("^(.*)/[^/]*$") or ""):gmatch("[^/]+") do
            folder = folder .. part .. "/"
            if not folders[folder] then
                Directory.Create(root .. folder:sub(1, -2))
                folders[folder], folders[#folders + 1] = true, folder
            end
        end
        File.WriteCstr(root .. path, text)
        written[#written + 1] = root .. path
    end
    Directory.Create(root:sub(1, -2))
    os.remove(switches)
    for _, file in ipairs(EXAMPLE_FILES) do write("example/" .. file, File.Read(EXAMPLE .. file)) end
    for _, b in ipairs(BROKEN) do
        write("broken/hud/elements/" .. b[1] .. "/element.toml", b[2])
        if b[3] then write("broken/hud/elements/" .. b[1] .. "/element.lua", b[3]) end
    end
    HudMods.load { root = root, switches = switches }

    -- finding
    local bar, ring = HudMods.entry("example.bar-speedometer"), HudMods.entry("example.shield-ring")
    check(bar and ring and not bar.on and not ring.on and not bar.problem, "the example's elements are listed, off")
    check(bar and bar.name == "Bar speedometer" and bar.kind == "speed" and bar.mod.name == "Example"
        and bar.mod.version == "1.0", "an element's name, kind and mod")
    check(#HudMods.list() == 2 + #BROKEN, "every element is listed")
    check(HudElement.declaration("example.bar-speedometer") == nil, "an element that's off isn't defined")
    local function problem(id) return (HudMods.entry(id) or {}).problem or "" end
    check(problem("broken.bad-box"):find("element.toml: no box", 1, true) ~= nil,
        "a broken box: " .. problem("broken.bad-box"))
    check(problem("broken.far-home"):find("element.toml: no home", 1, true) ~= nil,
        "a home is checked against each axis' limits: " .. problem("broken.far-home"))
    check(problem("broken.too-new"):find("feeds version 99", 1, true) ~= nil, "a newer feeds version")
    check(problem("broken.Bad_Name"):find("folder names", 1, true) ~= nil, "a folder name that isn't one")
    check(HudMods.isModId("example.shield-ring") and not HudMods.isModId("radar"), "a mod's id has a dot")

    -- turning on
    local function turnOn(id)
        local before = HudMods.generation()
        local ok, why = HudMods.setOn(id, true)
        return ok, why or "", HudMods.generation() ~= before
    end
    local ok, why = turnOn("broken.syntax")
    check(not ok and why:find("element.lua:%d+:") and HudElement.declaration("broken.syntax") == nil,
        "a syntax error says file and line, and stays off: " .. why)
    ok, why = turnOn("broken.escape")
    check(not ok and why:find("io") ~= nil, "the fence has no io: " .. why)
    ok, why = turnOn("broken.taken")
    check(not ok and why:find("taken") ~= nil, "an option can't take a field every element has: " .. why)
    ok = turnOn("broken.bad-box")
    check(not ok, "an element with a broken manifest can't be turned on")
    local moved
    ok, why, moved = turnOn("example.bar-speedometer")
    local def = HudElement.declaration("example.bar-speedometer")
    check(ok and moved and def and HudMods.entry("example.bar-speedometer").on, "the example turns on: " .. why)
    check(def and #def.options == 4 and def.options[3].type == "color" and def.kind == "speed"
        and HudElement.field(def, "width").max == 32, "its options are declared")
    check((File.Read(switches) or ""):find('"example.bar-speedometer"', 1, true) ~= nil, "mods.toml keeps it on")
    turnOn("example.shield-ring")

    -- the fence
    local feeds = {
        flight = { speed = 50, maxSpeed = 100 }, ship = { shield = 0.5, hull = 1 }, time = 0,
        since = function() return math.huge end,
    }
    turnOn("broken.nosy")
    turnOn("broken.writer")
    local nosy, writer = HudElement.create("broken.nosy"), HudElement.create("broken.writer")
    nosy:update(feeds, 0.1)
    writer:update(feeds, 0.1)
    check(problem("broken.nosy"):find("ship nil", 1, true) and not HudMods.entry("broken.nosy").on
        and HudElement.declaration("broken.nosy") == nil, "an element sees only the feeds it reads, and an error "
        .. "turns it off: " .. problem("broken.nosy"))
    check(problem("broken.writer"):find("read-only", 1, true) and feeds.flight.speed == 50,
        "an element can't change the feeds: " .. problem("broken.writer"))
    turnOn("broken.clock")
    HudElement.create("broken.clock"):update({ time = 5, since = function() return 2 end }, 0.1)
    check(problem("broken.clock"):find("since 2 inf", 1, true) ~= nil,
        "an element gets the clocks of its news events alone: " .. problem("broken.clock"))
    nosy:update(feeds, 0.1)
    check(problem("broken.nosy"):find("ship nil", 1, true) ~= nil, "a failed element does nothing more")

    -- the profile
    local scratch = Config.paths.files .. "hud_mods_test_hud.toml"
    local realPath, realPreset = HudProfile.path, GameState.ui.hudPreset
    HudProfile.path = function() return scratch end
    os.remove(scratch)
    GameState.ui.hudPreset = "limited"
    HudProfile.reload()

    local id = "example.bar-speedometer"
    check(HudProfile.item(id, "roaming") == nil and HudProfileItems.canAdd(id, "roaming"),
        "a mode lists no mod at first")
    check(HudProfileItems.add(id, "roaming") and HudProfile.item(id, "roaming").show == "always"
        and HudProfile.item(id, "roaming").x == 700 and not HudProfileItems.canAdd(id, "roaming"),
        "added to a mode at its default place, shown always")
    check(HudProfile.item(id, "combat") == nil, "other modes don't change")
    check(HudProfileItems.canRemove(id, "roaming") and not HudProfileItems.canRemove("radar", "roaming"),
        "a mod's element can be removed, a built-in can't")
    check(HudProfileItems.setOption(id, "color", Color(1, 0, 0, 1), "roaming")
        and HudProfile.item(id, "roaming").color == "#ff0000", "a colour option is kept as #rrggbb")
    check(HudProfileItems.setOption(id, "width", 99, "roaming") and HudProfile.item(id, "roaming").width == 32,
        "a number option is kept in range")
    check(not HudProfileItems.setOption(id, "ticks", "yes", "roaming") and HudProfileItems.option(id, "ticks",
        "roaming") == true, "an option refuses a value of another type and keeps its default")
    check(HudProfileItems.setOption(id, "ticks", false, "roaming") and HudProfileItems.option(id, "ticks",
        "roaming") == false and HudProfileItems.setOption(id, "ticks", true, "roaming")
        and HudProfileItems.option(id, "ticks", "roaming") == true, "a boolean option turns off and on again")
    local element = HudElement.create(id)
    HudProfile.keep({ element }, "roaming")
    check(element.state.color().r == 1 and element.state.color().g == 0 and element.state.width() == 32,
        "an element's state gets its options")
    local snapshot = HudProfile.snapshot()
    check(snapshot:find('color = "#ff0000"', 1, true) and snapshot:find("width = 32", 1, true),
        "hud.toml keeps the options in the item")
    HudProfileItems.resetOptions(id, "roaming")
    check(HudProfile.item(id, "roaming").color == nil and HudProfileItems.option(id, "width", "roaming") == 18,
        "Reset options")
    HudProfile.restore(snapshot)
    check(HudProfile.item(id, "roaming").color == "#ff0000", "a snapshot puts the options back")

    -- replace: where the old one drew, at its size and turn, shown as it was
    HudProfileItems.remove(id, "roaming")
    check(HudProfile.item(id, "roaming") == nil, "removed from the mode")
    local list = HudProfileItems.replacements("speed-tape", "roaming")
    check(#list == 1 and list[1] == id, "the speed tape's replacements: elements of its kind")
    HudProfile.setPlace("speed-tape", { size = 1.5, rotate = 30, tiltBack = 10 }, "roaming")
    local tape = HudProfile.item("speed-tape", "roaming")
    local show = tape.show
    local function middle(elementId)
        local l, t, r, b = HudElement.boxOf(HudElement.declaration(elementId),
            HudProfile.placeOf(HudProfile.item(elementId, "roaming")), 1, 1920, 1080)
        return (l + r) / 2, (t + b) / 2
    end
    local tx, ty = middle("speed-tape")
    check(HudProfileItems.replace("speed-tape", id, "roaming"), "replaced")
    local new = HudProfile.item(id, "roaming")
    local nx, ny = middle(id)
    check(new and new.show == show and new.size == 1.5 and new.rotate == 30 and new.tiltBack == 10
        and tape.show == "hidden"
        and math.abs(nx - tx) < 0.5 and math.abs(ny - ty) < 0.5,
        string.format("the new one draws where the old one did (%.1f, %.1f vs %.1f, %.1f)", nx, ny, tx, ty))
    local offered = false
    for _, other in ipairs(HudProfileItems.replacements(id, "roaming")) do
        offered = offered or other == "speed-tape"
    end
    check(offered and HudProfileItems.replace(id, "speed-tape", "roaming") and HudProfile.item(id, "roaming") == nil
        and tape.show == show and HudProfile.item("speed-tape", "roaming") == tape,
        "the hidden tape can replace what replaced it, and shows again")
    HudProfileItems.replace("speed-tape", id, "roaming")

    -- the host in flight, and an element turned off
    local host = HudModHost.new { scale = function() return 1 end, visible = function() return true end }
    host:update(feeds, 0.1, 5, 0.1)
    check(#host:elements() == 2, "the host has an element of each that's on")
    HudMods.setOn(id, false)
    check(HudElement.declaration(id) == nil and #host:elements() == 1, "turned off: undefined, the host follows")
    check(HudProfile.item(id, "roaming") and HudProfile.item(id, "roaming").size == 1.5
        and HudProfile.snapshot():find(id, 1, true), "the profile keeps its items while it's off")
    HudMods.setOn(id, true)
    check(HudProfile.item(id, "roaming").size == 1.5, "turned on again, it's where it was")

    -- Edit HUD: Add, Remove, Replace and options, each one step to undo
    local ringId = "example.shield-ring"
    HudMods.setOn(ringId, true)
    local tapeShow = HudProfile.show("speed-tape", "combat")
    check(HudLayoutEditor.open("combat"), "the editor opens")
    local layout = HudLayoutEditor.layout()
    check(not layout:lists(ringId) and HudLayoutEditor.add(ringId) and layout:lists(ringId)
        and HudLayoutEditor.selected() == ringId, "Add lists the element in the mode and picks it")
    local states = {}
    for _, e in ipairs(HudElementPicker.entries("combat")) do states[e.id] = e.state end
    check(states[ringId] == "in" and states.radar == "in" and states[id] == "ok"
        and states["broken.syntax"] == "failed", "the Add list says what the mode lists and what failed")
    layout:undo()
    check(not layout:lists(ringId) and HudProfile.item(ringId, "combat") == nil, "Undo takes the add back")
    layout:redo()
    check(layout:lists(ringId), "Redo adds it again")
    HudLayoutEditor.select(ringId)
    check(HudLayoutEditor.remove() and not layout:lists(ringId), "Remove takes a mod's element out of the mode")
    check(not HudLayoutEditor.remove("radar") and layout:lists("radar"), "a built-in can't be removed")
    HudLayoutEditor.select("speed-tape")
    HudLayoutEditor.openPicker("replace")
    check(HudLayoutEditor.picker() == "replace", "Replace opens its list")
    check(HudLayoutEditor.replace(id) and layout:lists(id) and HudLayoutEditor.selected() == id
        and HudLayoutEditor.picker() == nil and HudProfile.show("speed-tape", "combat") == "hidden",
        "Replace puts the mod's element in the tape's place, hides the tape and picks the new one")
    layout:setOption(id, "width", 24, "test:width")
    layout:setOption(id, "width", 26, "test:width")
    check(HudProfileItems.option(id, "width", "combat") == 26, "an option is set")
    layout:undo()
    check(HudProfileItems.option(id, "width", "combat") == 18, "one drag of a slider is one step to undo")
    layout:setOption(id, "color", "#ff0000")
    layout:resetOptions(id)
    check(HudProfile.item(id, "combat").color == nil, "Reset options")
    local tapeState
    for _, e in ipairs(HudElementPicker.entries("combat", "speed")) do
        if e.id == "speed-tape" then tapeState = e.state end
    end
    check(tapeState == "hidden" and HudLayoutEditor.replace("speed-tape") and not layout:lists(id)
        and HudProfile.show("speed-tape", "combat") ~= "hidden", "Replace's list brings the hidden tape back")
    HudLayoutEditor.cancel()
    check(HudProfile.item(id, "combat") == nil and HudProfile.item(ringId, "combat") == nil
        and HudProfile.show("speed-tape", "combat") == tapeShow and not HudLayoutEditor.isOpen(),
        "Cancel puts the profile back")

    -- HudOptions
    local hex = HudOptions.hex(HudOptions.color("#33d1ff80"))
    check(hex == "#33d1ff80" and HudOptions.hex(HudOptions.color("#33D1FF")) == "#33d1ff", "colours round-trip")
    local _, bad = HudOptions.declare({ { key = "w", type = "number", default = 1 } })
    check(bad and bad:find("min") ~= nil, "a number option needs a range")
    _, bad = HudOptions.declare({ { key = "c", type = "color", default = "red" } })
    check(bad and bad:find("colour") ~= nil, "a colour option's default is #rrggbb")
    _, bad = HudOptions.declare({ { key = "k", type = "choice", choices = { "a", { name = "B" } }, default = "a" } })
    check(bad and bad:find("choice 2", 1, true) ~= nil, "each choice is a value or { value, name }")
    _, bad = HudOptions.declare({ { key = "w", type = "number", min = 0, max = 10, default = 20 } })
    check(bad and bad:find("outside", 1, true) ~= nil, "a number option's default is in its range")

    -- a new mods folder: made, with a copy of the example that stays gone once deleted
    local fresh, freshSwitches = Config.paths.files .. "hud_mods_fresh/", Config.paths.files .. "hud_mods_fresh.toml"
    local function removeFolder(path)
        if not io.isdir(path) then return end
        local files, subfolders = io.listdirex(path)
        for _, name in ipairs(files) do os.remove(path .. name) end
        for _, name in ipairs(subfolders) do removeFolder(path .. name .. "/") end
        Directory.Remove(path:sub(1, -2))
    end
    removeFolder(fresh)
    HudMods.load { root = fresh, switches = freshSwitches }
    local copied = HudMods.entry("example.shield-ring")
    check(File.Exists(fresh .. "example/README.md") and #HudMods.list() == 2 and copied and not copied.on
        and not copied.problem, "a new mods folder gets the example mod, off")
    removeFolder(fresh .. "example/")
    HudMods.load { root = fresh, switches = freshSwitches }
    check(#HudMods.list() == 0 and not io.isdir(fresh .. "example/"), "a deleted example isn't copied again")
    removeFolder(fresh)
    os.remove(freshSwitches)

    -- a mods.toml that isn't TOML: left alone, kept as a backup once a mod is switched
    local junk, backup = "on = [\n", Config.paths.files .. "hud_mods_test_backup.toml"
    File.WriteCstr(switches, junk)
    HudMods.load { root = root, switches = switches }
    check(File.Read(switches) == junk and not HudMods.entry("example.shield-ring").on,
        "a mods.toml that isn't TOML turns every mod off and is left as it is")
    HudMods.setOn("example.shield-ring", true)
    check(File.Read(backup) == junk and (File.Read(switches) or ""):find('"example.shield-ring"', 1, true) ~= nil,
        "switching a mod keeps the broken mods.toml as a backup")
    os.remove(backup)

    -- clean up
    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()
    os.remove(scratch)
    os.remove(switches)
    for _, path in ipairs(written) do os.remove(path) end
    for i = #folders, 1, -1 do Directory.Remove(root .. folders[i]:sub(1, -2)) end
    Directory.Remove(root:sub(1, -2))

    Log.Info('HudModsTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudModsTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudModsTest
