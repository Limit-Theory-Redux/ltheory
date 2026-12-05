--[[
HudLayoutEditorTest: checks the HUD layout editor (Settings > HUD > Edit HUD)
without drawing: where the elements' boxes are, and what the editor does to
the HUD profile.

- Boxes and places: an element's box round its home, grown by its size (a
  line of text by its text size); a window point measured back from each
  anchor; `HudProfile.setPlace` and `setOpacity` kept in range, in one mode.
- Picking: the element under a point, the picked one first, its corners.
- Moving: a drag moves the place by the mouse's move; it snaps to another
  element's edge, to the centre line and to the margin, and says so; Shift
  (no snap) doesn't. Arrow keys move a pixel; held, one step back.
- Sizing: a corner sizes round the home, in steps, within the limits; a line
  of text gets a text size.
- Every mode: a linked element moves in every mode, an unlinked one in its
  own; linking copies its place to the rest. A new anchor keeps the element
  where it is on a wide screen. Reset place.
- Undo and Redo, one step per drag; Cancel puts the profile back; the editor
  opens, picks, drags, and closes with Done or Cancel; hud.toml keeps a place.

These use a scratch file next to user.ini (`hud_test.toml`), removed again.

Logs "HudLayoutEditorTest: N checks passed, M failed"; a failure ends with an
error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local HudLayout = require('UI.HmGui.Components.Hud.HudLayout')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local HudLayoutEditor = require('UI.HmGui.Views.MainMenu.HudLayoutEditor')

---@class HudLayoutEditorTest: Application
local HudLayoutEditorTest = Subclass("HudLayoutEditorTest", Application)

local function near(a, b) return math.abs(a - b) < 1e-6 end

local function screen1080() return 1, 1920, 1080 end
local function screenWide() return 1, 2520, 1080 end

function HudLayoutEditorTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end

    local scratch = Config.paths.files .. "hud_test.toml"
    local realPath, realPreset = HudProfile.path, GameState.ui.hudPreset
    HudProfile.path = function() return scratch end
    os.remove(scratch)
    GameState.ui.hudPreset = "limited"
    HudProfile.reset()

    -- boxes and places
    local radar, zone = HudElement.get("radar"), HudElement.get("zone-line")
    local home = HudElement.defaultPlace(radar)
    local l, t, r, b = HudElement.boxOf(radar, home, 1, 1920, 1080)
    check(l == 960 + radar.box[1] and t == 978 + radar.box[2] and r == 960 + radar.box[3] and b == 978 + radar.box[4],
        "a box at the default place: home plus the manifest's box")
    local big = { anchor = "bc", x = 960, y = 978, size = 2, text = 1 }
    local l2, t2, r2, b2 = HudElement.boxOf(radar, big, 1, 1920, 1080)
    check(near(l2 - 960, 2 * (l - 960)) and near(b2 - 978, 2 * (b - 978)), "size 2: the box twice as far from home")
    check(radar.sizedBy == "size" and zone.sizedBy == "text", "the radar sized by its size, the zone line by its text")
    local zoneHome = HudElement.defaultPlace(zone)
    local zl = HudElement.boxOf(zone, { anchor = "tl", x = 40, y = 30, size = 2, text = 1 }, 1, 1920, 1080)
    check(zl == HudElement.boxOf(zone, zoneHome, 1, 1920, 1080), "a line of text doesn't grow with its size")
    local zr = select(3, HudElement.boxOf(zone, { anchor = "tl", x = 40, y = 30, size = 1, text = 1.5 }, 1, 1920, 1080))
    check(zr > select(3, HudElement.boxOf(zone, zoneHome, 1, 1920, 1080)), "but with its text size")
    check(HudElement.boxOf(HudElement.get("edge-glow"), nil, 1, 1920, 1080) == nil, "a world element has no box")
    for anchor in pairs(HudElement.ANCHORS) do
        local x, y = HudElement.resolve({ anchor = anchor, x = 300, y = 200, size = 1, text = 1 }, 1.25, 2400, 1080)
        local ux, uy = HudElement.unresolve(anchor, x, y, 1.25, 2400, 1080)
        check(near(ux, 300) and near(uy, 200), "unresolve turns resolve round: " .. anchor)
    end

    HudProfile.setPlace("radar", { x = 5000, y = 900, size = 9, anchor = "nowhere" }, "travel")
    local item = HudProfile.item("radar", "travel")
    check(item.x == 3840 and item.y == 900 and item.size == 4 and item.anchor == "bc",
        "setPlace keeps a place in range and an unknown anchor out")
    check(HudProfile.item("radar", "combat").x == 960, "setPlace changes one mode")
    check(HudProfile.current().changed, "setPlace marks the profile changed")
    HudProfile.setPlace("edge-glow", { x = 10 }, "travel")
    check(HudProfile.item("edge-glow", "travel").x == nil, "an element without a place stays without one")
    HudProfile.setOpacity("radar", 1.5, "travel")
    check(HudProfile.item("radar", "travel").opacity == 1, "opacity at most 1")
    HudProfile.setOpacity("radar", 0.4, "travel")
    check(HudProfile.item("radar", "travel").opacity == 0.4, "setOpacity")
    HudProfile.reset()

    -- picking
    local layout = HudLayout.new("combat", screen1080)
    check(#layout.ids == 7 and layout.ids[1] == "speed-tape" and layout.ids[7] == "target-panel",
        "the elements with a place, in the profile's order")
    for _, id in ipairs(layout.ids) do check(layout.linked[id], id .. " starts linked: the same in every mode") end
    l, t, r, b = layout:box("radar")
    check(layout:hit((l + r) / 2, (t + b) / 2) == "radar", "the element under a point")
    check(layout:hit(1900, 540) == nil, "nothing under an empty point")
    check(layout:corner("radar", l + 3, b - 4) == "bl" and layout:corner("radar", (l + r) / 2, t) == nil,
        "a corner within reach")

    -- moving
    local before = layout:place("radar")
    local drag = layout:beginDrag("radar", (l + r) / 2, (t + b) / 2)
    local shown = layout:dragTo(drag, (l + r) / 2 + 100.4, (t + b) / 2 - 50, false)
    local place = layout:place("radar")
    check(place.x == before.x + 100 and place.y == before.y - 50 and #shown.guides == 0,
        "a drag without snap moves by the mouse's move, to whole pixels")
    check(shown.readout == string.format("%d, %d", place.x, place.y), "the readout: the point")
    check(HudLayout.formatNumber(952.5) == "952.5" and HudLayout.formatNumber(-3) == "-3"
        and HudLayout.formatNumber(1.25) == "1.25", "a point's numbers: whole, or to two decimals")
    layout:dragTo(drag, (l + r) / 2 + 120, (t + b) / 2 - 60, false)
    check(#layout.undoList == 1, "one drag, one step back")
    check(layout:undo() and layout:place("radar").x == before.x, "Undo puts the place back")
    check(layout:redo() and layout:place("radar").x == before.x + 120, "Redo does it again")
    check(not layout:canRedo() and layout:canUndo(), "nothing left to redo")
    layout:undo()

    local sl, st, sr, sb = layout:box("ship-panel")
    l, t, r, b = layout:box("target-panel")
    drag = layout:beginDrag("target-panel", l, t)
    shown = layout:dragTo(drag, l - 300, t + (sb - b) - 5, true)
    local _, _, _, nb = layout:box("target-panel")
    check(near(nb, sb), "snapped to the ship panel's bottom")
    check(shown.readout:find("lined up with Your ship", 1, true) ~= nil, "the readout says what it lines up with")
    check(#shown.guides >= 1 and shown.guides[#shown.guides].axis == "y", "a guide along the bottom")
    shown = layout:dragTo(drag, l - 300, t + (sb - b) - 5, false)
    _, _, _, nb = layout:box("target-panel")
    check(near(nb, sb - 5) and #shown.guides == 0, "no snap: where the mouse puts it")
    layout:undo()

    l, t, r, b = layout:box("radar")
    local cx = (l + r) / 2
    drag = layout:beginDrag("radar", cx, (t + b) / 2)
    shown = layout:dragTo(drag, 960 + 4, (t + b) / 2, true)
    local ml, _, mr = layout:box("radar")
    check(near((ml + mr) / 2, 960) and shown.readout:find("on the centre", 1, true) ~= nil,
        "a move near the middle snaps to the centre line")
    shown = layout:dragTo(drag, HudLayout.MARGIN + 3 + (cx - l), (t + b) / 2 - 300, true)
    ml = layout:box("radar")
    check(near(ml, HudLayout.MARGIN) and shown.readout:find("on the margin", 1, true) ~= nil, "and to the margin")
    layout:undo()

    before = layout:place("zone-line")
    layout:nudge("zone-line", 1, 0)
    layout:nudge("zone-line", 0, 10)
    check(layout:place("zone-line").x == before.x + 1 and layout:place("zone-line").y == before.y + 10,
        "the arrow keys move a pixel, or ten")
    check(layout:undo() and layout:place("zone-line").x == before.x and layout:place("zone-line").y == before.y,
        "nudges one after another: one step back")

    -- sizing
    local hx, hy = layout:point("radar")
    local corner = layout:corners("radar").br
    drag = layout:beginDrag("radar", corner[1], corner[2], "br")
    shown = layout:dragTo(drag, hx + (corner[1] - hx) * 1.31, hy + (corner[2] - hy) * 1.31, true)
    check(near(layout:place("radar").size, 1.3) and shown.readout == "size 130 %", "a corner sizes in steps of 5 %")
    local nhx, nhy = layout:point("radar")
    check(near(nhx, hx) and near(nhy, hy), "round its home")
    layout:dragTo(drag, hx + (corner[1] - hx) * 1.31, hy + (corner[2] - hy) * 1.31, false)
    check(near(layout:place("radar").size, 1.31), "Shift: in steps of 1 %")
    layout:dragTo(drag, hx + (corner[1] - hx) * 5, hy + (corner[2] - hy) * 5, true)
    check(layout:place("radar").size == HudLayout.MAX_SIZE, "at most MAX_SIZE")
    layout:dragTo(drag, hx, hy, true)
    check(layout:place("radar").size == HudLayout.MIN_SIZE, "at least MIN_SIZE")
    layout:undo()
    corner = layout:corners("camera-label").br
    drag = layout:beginDrag("camera-label", corner[1], corner[2], "br")
    hx, hy = layout:point("camera-label")
    shown = layout:dragTo(drag, hx + (corner[1] - hx) * 1.5, hy + (corner[2] - hy) * 1.5, true)
    check(near(layout:place("camera-label").text, 1.5) and layout:place("camera-label").size == 1
        and shown.readout == "text 150 %", "a line of text: its corner sets the text size")
    layout:undo()

    -- every mode
    layout:setPoint("radar", 900, nil)
    check(HudProfile.item("radar", "travel").x == 900 and HudProfile.item("radar", "roaming").x == 900,
        "linked: a new place goes to every mode")
    layout:setLinked("radar", false)
    layout:setPoint("radar", 800, nil)
    check(HudProfile.item("radar", "combat").x == 800 and HudProfile.item("radar", "travel").x == 900,
        "unlinked: only this mode")
    check(not HudLayout.sameEverywhere("radar") and not HudLayout.new("combat", screen1080).linked.radar,
        "an element placed differently starts unlinked")
    layout:setLinked("radar", true)
    check(HudProfile.item("radar", "travel").x == 800 and HudLayout.sameEverywhere("radar"),
        "linking gives every mode this one's place")

    local wide = HudLayout.new("combat", screenWide)
    local px, py = wide:point("target-panel")
    wide:setAnchor("target-panel", "tl")
    local p = wide:place("target-panel")
    local qx, qy = wide:point("target-panel")
    check(p.anchor == "tl" and math.abs(qx - px) <= 0.5 and math.abs(qy - py) <= 0.5,
        "a new anchor keeps it where it is on a wide screen")
    wide:resetPlace("target-panel")
    check(HudLayout.samePlace(wide:place("target-panel"), HudElement.defaultPlace(HudElement.get("target-panel"))),
        "Reset place: back at the default place")
    wide:setShow("zone-line", "always")
    wide:setOpacity("zone-line", 0.456)
    check(HudProfile.show("zone-line", "combat") == "always" and near(HudProfile.item("zone-line", "combat").opacity, 0.46),
        "shows and opacity, in the mode (opacity to whole percents)")

    layout:cancel()
    check(HudProfile.item("radar", "combat").x == 960 and HudProfile.show("zone-line", "combat") == "hidden",
        "Cancel: the profile as it was when the editor opened")

    -- the editor
    check(not HudLayoutEditor.open("nowhere") and not HudLayoutEditor.isOpen(), "no editor on a mode that isn't")
    check(HudLayoutEditor.open("combat") and HudLayoutEditor.isOpen(), "it opens on a mode")
    local editing = HudLayoutEditor.layout()
    l, t, r, b = editing:box("radar")
    HudLayoutEditor.press((l + r) / 2, (t + b) / 2)
    check(HudLayoutEditor.selected() == "radar", "a press picks the element under it")
    HudLayoutEditor.moveTo((l + r) / 2 + 1, (t + b) / 2)
    check(HudLayoutEditor.dragShown() == nil, "a press that hardly moves isn't a drag yet")
    HudLayoutEditor.moveTo((l + r) / 2 - 200, (t + b) / 2 - 150, false)
    local s = select(1, editing.screen())
    check(HudLayoutEditor.dragShown() ~= nil
        and math.abs(editing:place("radar").x - (960 - 200 / s)) <= 0.5, "then it drags")
    HudLayoutEditor.release()
    check(HudLayoutEditor.dragShown() == nil, "letting go ends the drag")
    HudLayoutEditor.press(1, 540)
    HudLayoutEditor.release()
    check(HudLayoutEditor.selected() == nil, "a press on nothing lets go of the pick")
    HudLayoutEditor.togglePanels()
    check(not HudLayoutEditor.panelsShown(), "Tab hides the panels")
    HudLayoutEditor.cancel()
    check(not HudLayoutEditor.isOpen() and HudProfile.item("radar", "combat").x == 960, "Cancel closes and puts it back")
    HudLayoutEditor.open("combat")
    check(HudLayoutEditor.panelsShown() and HudLayoutEditor.selected() == nil, "it opens with the panels, nothing picked")
    HudLayoutEditor.layout():setPoint("radar", 1000, 950)
    HudLayoutEditor.done()
    check(not HudLayoutEditor.isOpen() and HudProfile.item("radar", "combat").x == 1000, "Done keeps the changes")

    HudProfile.save()
    HudProfile.reload()
    item = HudProfile.item("radar", "combat")
    check(item.x == 1000 and item.y == 950, "hud.toml keeps a place")

    os.remove(scratch)
    HudProfile.path, GameState.ui.hudPreset = realPath, realPreset
    HudProfile.reload()

    Log.Info('HudLayoutEditorTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudLayoutEditorTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudLayoutEditorTest
