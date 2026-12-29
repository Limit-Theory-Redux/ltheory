--[[
HudElementTest: checks HUD elements without drawing them.

- Places: each anchor holds its distance on a 16:9 and a 21:9 window, and a
  place's offset from its default place is the move in window pixels.
- Turns: a rotated or tilted place turns round the middle of its box, as
  HmGui draws it (clockwise, the top tipped away, the right side taken away);
  a point turned and turned back is where it was; an upright place has none.
- The built-in elements: each has a declaration (id, name, kind, the feeds it
  reads, an anchor with a home, or "world") and makes an element: a component
  with its id, declaration and fields (when it shows, its place, its size or
  text size, its turn, its opacity), `update`, which takes empty feeds, and
  `draw`. The capacitor has news while it isn't full or a cloak runs on it,
  the radar while a cloak runs.
- Elements follow the HUD profile's mode (HudProfile.keep): its items set their
  fields, an edit or another mode sets them again, a mode without an element
  hides it, and the view an element draws with reads them. These use a scratch
  file next to user.ini (`hud_element_test.toml`), removed again.
- The sensor elements leave the target's words and arrow to the reticle only while the mode shows it.
- A panel in your ship's panel's corner is kept off its box.
- A panel that shows with its news (PanelNews) comes, fades and goes by the
  popups' times, and stays while it is held.

Logs "HudElementTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local ComponentState = require('UI.HmGui.UICore.ComponentState')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local HudTurn = require('UI.HmGui.Components.Hud.HudTurn')
local PanelNews = require('Modules.UI.PanelNews')
require('UI.HmGui.Components.Hud.Elements.FlightElements')
require('UI.HmGui.Components.Hud.Elements.TextElements')
require('UI.HmGui.Components.Hud.Elements.SensorElements')
require('UI.HmGui.Components.Hud.Elements.AimElements')

---@class HudElementTest: Application
local HudElementTest = Subclass("HudElementTest", Application)

local BUILT_IN = {
    "speed-tape", "ship-panel", "travel-drive", "travel-info", "zone-line", "camera-label", "heat-warning",
    "aim-reticle", "action-line", "capacitor", "weapon-groups", "missile-warning", "fleet-strip", "comms-log", "radar",
    "target-panel", "edge-glow", "places-in-view", "contacts-in-view", "target-brackets", "edge-markers",
}

function HudElementTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end
    local function near(a, b) return math.abs(a - b) < 1e-9 end

    -- places on a 16:9 window at the reference size, and on a 21:9 one with the same height
    local function at(anchor, x, y, s, W, H)
        return HudElement.resolve({ anchor = anchor, x = x, y = y, size = 1, text = 1 }, s, W, H)
    end
    for _, case in ipairs({
        { "bc", 960, 978, 1, 1920, 1080, 960, 978 },
        { "br", 1720, 858, 1, 1920, 1080, 1720, 858 },
        { "tl", 40, 30, 1, 1920, 1080, 40, 30 },
        { "bc", 960, 978, 1, 2520, 1080, 1260, 978 },   -- 21:9: the bottom centre moves with the middle
        { "br", 1720, 858, 1, 2520, 1080, 2320, 858 },  -- and the bottom right with the corner
        { "tl", 40, 30, 1, 2520, 1080, 40, 30 },
        { "ret", 960, 540, 1, 2520, 1080, 1260, 540 },
        { "mr", 1880, 540, 2, 3840, 2160, 3760, 1080 }, -- 4K: twice the distance from the right edge
    }) do
        local x, y = at(case[1], case[2], case[3], case[4], case[5], case[6])
        check(near(x, case[7]) and near(y, case[8]),
            string.format("%s place %d, %d on %dx%d: got %.2f, %.2f, expected %d, %d",
                case[1], case[2], case[3], case[5], case[6], x, y, case[7], case[8]))
    end

    -- the move from the default place, in window pixels
    local radar = HudElement.declaration("radar")
    local home = HudElement.defaultPlace(radar)
    check(home and home.anchor == "bc" and home.x == 960 and home.y == 978, "radar's default place")
    local s = Window:height() / 1080
    local view = HudElement.view(radar, nil, s)
    check(view.dx == 0 and view.dy == 0 and view.size == 1 and view.textSize == 1, "default place: no move")
    view = HudElement.view(radar, { anchor = "bc", x = 1060, y = 928, size = 1.5, text = 0.8 }, s)
    check(near(view.dx, 100 * s) and near(view.dy, -50 * s), "moved 100 right and 50 up")
    check(view.size == 1.5 and view.textSize == 0.8, "size and text size reach the view")
    check(HudElement.defaultPlace(HudElement.declaration("edge-glow")) == nil, "a world element has no place")

    -- turns
    local function close(a, b) return a ~= nil and math.abs(a - b) < 1e-6 end
    check(view.turn == nil and HudTurn.upright(home), "an upright place has no turn")
    local turned = { anchor = "bc", x = 960, y = 978, size = 1, text = 1, rotate = 90 }
    view = HudElement.view(radar, turned, 1)
    local l, t, r, b = HudElement.boxOf(radar, turned, 1, view.W, view.H)
    check(view.turn and close(view.turn.x, (l + r) / 2) and close(view.turn.y, (t + b) / 2),
        "a turned place turns round the middle of its box")
    local turn = HudTurn.of({ rotate = 90 }, 100, 100, 1)
    local x, y = HudTurn.project(turn, 150, 100)
    check(close(x, 100) and close(y, 150), "rotate 90: a point right of the middle goes below it")
    turn = HudTurn.of({ tiltBack = 30 }, 100, 100, 1)
    local _, top = HudTurn.project(turn, 100, 50)
    local _, bottom = HudTurn.project(turn, 100, 150)
    check(top > 50 and bottom < 150 and 100 - top < bottom - 100, "tilt back: the top tips away, smaller")
    turn = HudTurn.of({ turnIn = 30 }, 100, 100, 1)
    local right = HudTurn.project(turn, 150, 100)
    local left = HudTurn.project(turn, 50, 100)
    check(right < 150 and right - 100 < 100 - left, "turn in: the right side goes away")
    turn = HudTurn.of({ rotate = 25, tiltBack = -20, turnIn = 35 }, 400, 300, 1.5)
    x, y = HudTurn.project(turn, 520, 210)
    local bx, by = HudTurn.unproject(turn, x, y)
    check(close(bx, 520) and close(by, 210), "a point turned and turned back is where it was")
    check(HudTurn.wrap(190) == -170 and HudTurn.wrap(-180) == 180 and HudTurn.wrap(30) == 30, "angles wrap round")

    -- the built-in elements
    local defined = {}
    for _, id in ipairs(HudElement.ids()) do defined[id] = true end
    for _, id in ipairs(BUILT_IN) do
        local def = HudElement.declaration(id)
        check(defined[id] and def ~= nil, id .. " is defined")
        if def then
            check(type(def.name) == "string" and type(def.kind) == "string" and #def.reads > 0, id .. " declaration")
            check(def.anchor == "world" or (HudElement.ANCHORS[def.anchor] ~= nil and #def.home == 2), id .. " place")
            local element = HudElement.create(id, {})
            check(ComponentState.id(element.state) == id and HudElement.declarationOf(element) == def
                and type(element.update) == "function" and type(element.draw) == "function"
                and type(element.render) == "function", id .. " element: a component with its id and declaration")
            local keys = {}
            for i, field in ipairs(ComponentState.fields(element.state)) do keys[i] = field.key end
            local expected = def.anchor == "world" and "show,opacity"
                or "show,anchor,x,y," .. (def.sizedBy == "text" and "text" or "size")
                .. ",rotate,tiltBack,turnIn,opacity"
            for _, option in ipairs(def.options) do expected = expected .. "," .. option.key end
            check(table.concat(keys, ",") == expected,
                id .. " declares " .. expected .. ", not " .. table.concat(keys, ","))
            local place, start = HudElement.placeOf(element), HudElement.defaultPlace(def)
            check(element.state.show() == "always" and element.state.opacity() == 1
                and (start == nil and place == nil or place.x == start.x and place.y == start.y and place.size == 1),
                id .. " starts at its default place, shown always")
            local ok, err = pcall(element.update, element, {}, 0.016)
            check(ok, id .. " takes empty feeds: " .. tostring(err))
        end
    end

    -- the capacitor has news while it recharges
    local capacitor = HudElement.create("capacitor", {})
    local function newsAt(weapons)
        capacitor:update({ weapons = weapons }, 0.016)
        return capacitor:hasNews()
    end
    check(not newsAt(nil) and newsAt({ charge = 0.5, firing = false }) and not newsAt({ charge = 1, firing = false })
        and not newsAt({ firing = false, groups = {}, picked = 1 }) and newsAt({ charge = 1, cloakLeft = 30 }),
        "the capacitor: news while it isn't full or a cloak runs, none when full or without a capacitor")

    -- the radar has news while a cloak runs, whose ring it draws
    local cloakRadar = HudElement.create("radar", {})
    local function radarNewsAt(sensor)
        cloakRadar:update({ sensor = sensor }, 0.016)
        return cloakRadar:hasNews()
    end
    check(radarNewsAt({ foundWithin = 500 }) and not radarNewsAt({}) and not radarNewsAt(nil),
        "the radar: news while a cloak runs")

    -- elements follow the profile's mode
    local scratch = Config.paths.files .. "hud_element_test.toml"
    local realPath, realPreset = HudProfile.path, GameState.ui.hudPreset
    HudProfile.path = function() return scratch end
    os.remove(scratch)
    GameState.ui.hudPreset = "limited"
    HudProfile.reload()

    local list = { HudElement.create("speed-tape"), HudElement.create("radar"), HudElement.create("edge-glow") }
    local tape, dish, glow = unpack(list)
    HudProfile.keep(list, "roaming")
    check(tape.state.show() == HudProfile.show("speed-tape", "roaming")
        and dish.state.show() == HudProfile.show("radar", "roaming")
        and glow.state.show() == HudProfile.show("edge-glow", "roaming"), "the mode's items set when each shows")

    HudProfile.setPlace("speed-tape", { x = 1000, size = 1.5 }, "roaming")
    HudProfile.setOpacity("radar", 0.5, "roaming")
    HudProfile.keep(list, "roaming")
    check(tape.state.x() == 1000 and tape.state.size() == 1.5 and dish.state.opacity() == 0.5,
        "an edit to the mode reaches its elements")
    tape.shown = 1
    local seen = HudElement.viewOf(tape, s)
    check(near(seen.dx, 40 * s) and seen.size == 1.5 and seen.alpha == 1,
        "the view an element draws with reads its fields")

    local combat = HudProfile.item("speed-tape", "combat")
    HudProfile.keep(list, "combat")
    check(tape.state.x() == combat.x and tape.state.size() == combat.size and dish.state.opacity() == 1,
        "another mode sets them again")
    HudProfile.keep(list, "no-such-mode")
    HudElement.presence(tape, tape.state.show(), {}, 5, 0)
    check(tape.state.show() == "hidden" and tape.state.opacity() == HudElement.LIMITS.opacity[1]
        and not tape.state.visible(),
        "a mode without an element hides it")

    HudProfile.keep(list, "roaming")
    local host = UICore.View { name = "HudElementTestView" }
    for _, element in ipairs(list) do host:addContent(element) end
    local kept = host:getOverrides()
    check(kept["speed-tape"] and kept["speed-tape"].x == 1000 and host:findComponent("radar") == dish,
        "a view finds its elements and their fields by element id")

    -- every change to the profile has keep set the elements again, even after
    -- their fields were reset another way (a view's applyOverrides)
    local added
    local changes = {
        { "setShow", function()
            local show = HudProfile.show("radar", "roaming") == "always" and "popup" or "always"
            HudProfile.setShow("radar", show, "roaming")
        end },
        { "setPlace", function()
            HudProfile.setPlace("speed-tape", { x = HudProfile.item("speed-tape", "roaming").x + 1 }, "roaming")
        end },
        { "setOpacity", function() HudProfile.setOpacity("radar", 0.4, "roaming") end },
        { "setOnSwitcher", function() HudProfile.setOnSwitcher("combat", not HudProfile.mode("combat").switcher) end },
        { "setAuto", function() HudProfile.setAuto(not HudProfile.auto()) end },
        { "setPickHolds", function()
            HudProfile.setPickHolds(HudProfile.pickHolds() == "auto" and "situation" or "auto")
        end },
        { "setOtherwise", function()
            HudProfile.setOtherwise(HudProfile.otherwise() == "combat" and "roaming" or "combat")
        end },
        { "setRules", function() HudProfile.setRules(HudProfile.rules()) end },
        { "setConditions", function() HudProfile.setConditions(HudProfile.conditions()) end },
        { "addMode", function() added = HudProfile.addMode("Keep test", nil, "roaming") end },
        { "editMode", function() HudProfile.editMode(added, "Keep test 2") end },
        { "removeMode", function() HudProfile.removeMode(added) end },
    }
    local covered = {}
    for _, change in ipairs(changes) do
        covered[change[1]] = true
        host:applyOverrides({})
        change[2]()
        HudProfile.keep(list, "roaming")
        check(tape.state.x() == HudProfile.item("speed-tape", "roaming").x
            and dish.state.opacity() == HudProfile.item("radar", "roaming").opacity,
            "HudProfile." .. change[1] .. " has keep set the elements again")
    end
    for name, value in pairs(HudProfile) do
        -- setMode switches the mode in use, which keep follows by its id
        local changer = name:match("^set") or name:match("^add") or name:match("^edit") or name:match("^remove")
        if type(value) == "function" and changer and name ~= "setMode" then
            check(covered[name], "HudProfile." .. name .. " has a case above, so keep is known to follow it")
        end
    end

    -- the target's words and arrow are the reticle's while it shows, else the sensor elements'
    local brackets, aimed = HudElement.create("target-brackets"), { aim = { target = { id = 7 } } }
    for _, show in ipairs({ "always", "hidden", "always" }) do
        HudProfile.setShow("aim-reticle", show)
        brackets:update(aimed, 0)
        check(brackets.ctx.framed == (show == "always" and 7 or nil),
            "with the reticle " .. show .. ": the target framed")
    end

    -- a panel in the ship panel's corner goes above it, at 720p as at 1440p; one clear of it stays
    local ship = HudElement.declaration("ship-panel")
    for _, size in ipairs({ { 1280, 720 }, { 2560, 1440 } }) do
        local W, H, k = size[1], size[2], size[2] / 1080
        local left, top, right, bottom = HudElement.boxOf(ship, HudElement.defaultPlace(ship), k, W, H)
        local x, w, h = 24 * k, 380 * k, 98 * k
        local y = H - h - 120 * k
        check(y < bottom and y + h > top and x < right and x + w > left, "the corner lies under the ship panel")
        check(HudElement.keptOff(x, y, w, h, 8, left, top, right, bottom) + h <= top, "it goes above the panel")
        check(HudElement.keptOff(right + 1, y, w, h, 8, left, top, right, bottom) == y, "one beside it stays")
        check(HudElement.keptOff(x, y, w, h, 8) == y, "with no panel it stays")
    end

    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()
    os.remove(scratch)

    -- a panel that shows with its news, by the popups' times
    local panel, stays = PanelNews(), GameState.ui.hudPopupTime
    panel:update("a", false, 100)
    check(panel:update("a", false, 101) == 1, "a panel shows once it says something")
    check(panel:update("a", false, 100 + stays + 0.5 * HudElement.FADE_OUT) < 1, "it fades once that is old")
    check(panel:update("a", false, 110 + stays) == 0, "and goes")
    panel:update("b", false, 120 + stays)
    check(panel:update("b", false, 121 + stays) == 1, "it comes back with other news")
    check(panel:update("b", true, 140 + stays) == 1, "and stays while it is held")
    check(panel:update("b", false, 150 + 2 * stays) == 0, "then goes again")

    Log.Info('HudElementTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudElementTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudElementTest
