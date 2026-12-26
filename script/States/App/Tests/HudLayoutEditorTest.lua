--[[
HudLayoutEditorTest: checks the HUD layout editor (Settings > HUD > Edit HUD)
without drawing: where the elements' boxes are, and what the editor does to
the HUD profile.

- Boxes and places: an element's box round its home, grown by its size (a
  line of text by its text size); a window point measured back from each
  anchor; `HudProfile.setPlace` and `setOpacity` kept in range, in one mode.
- Offsets, as CSS places a box: the gaps to the anchored edges, or the point
  off a centre line; the same on other screens; set by typing, past an edge.
- Picking: the element under a point, the picked one first, its corners.
- Moving: a drag moves the place by the mouse's move; it snaps to another
  element's edge, to the centre line and to the margin, and says so; Shift
  (no snap) doesn't. Arrow keys move a pixel; held, one step back.
- Sizing: a corner sizes in steps, within the limits, keeping the gaps to the
  anchored edges (round the point on a centre line); a line of text gets a
  text size.
- Turning: an angle kept whole and in range (a slider's end stays put, `[`
  `]` wrap round); the frame's corners, the hit and the rotate handle where a
  turned element shows, the handle kept on the window; the handle rotates it
  and a tilt drag tilts it (both in steps with snap), `[` `]` rotate it, a
  turned element's corner still sizes it; Undo, Reset place.
- Every mode: a linked element moves in every mode, an unlinked one in its
  own; linking copies its place to the rest. A new anchor keeps the element
  where it is on a wide screen. Reset place.
- Undo and Redo, one step per drag; Cancel puts the profile back; the editor
  opens, picks, drags, and closes with Done or Cancel; Escape lets go of the
  pick, then closes it, and in game Settings' Back leaves Escape to it while
  it's open; hud.toml keeps a place and leaves out a turn of 0; Cancel with
  nothing changed leaves the profile and hud.toml alone; the inspector fits
  the most options a mod's element can have.

These use a scratch file next to user.ini (`hud_test.toml`), removed again.

Logs "HudLayoutEditorTest: N checks passed, M failed"; a failure ends with an
error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
local HudLayout = require('UI.HmGui.Components.Hud.HudLayout')
local HudLayoutSnap = require('UI.HmGui.Components.Hud.HudLayoutSnap')
local HudOptions = require('UI.HmGui.Components.Hud.HudOptions')
local HudProfile = require('UI.HmGui.Components.Hud.HudProfile')
local HudTurn = require('UI.HmGui.Components.Hud.HudTurn')
local HudLayoutEditor = require('UI.HmGui.Views.MainMenu.HudLayoutEditor')
local HudLayoutPanels = require('UI.HmGui.Views.MainMenu.HudLayoutPanels')
local MenuStyle = require('UI.HmGui.Styles.MenuStyle')
local SettingsView = require('UI.HmGui.Views.MainMenu.Settings')

---@class HudLayoutEditorTest: Application
local HudLayoutEditorTest = Subclass("HudLayoutEditorTest", Application)

local function near(a, b) return math.abs(a - b) < 1e-6 end

local function screen1080() return 1, 1920, 1080 end
local function screenWide() return 1, 2520, 1080 end

---The first size from three quarters down to two fifths at which element `id`, moved so its bottom is at
---`bottom`, has its top and middle out of a snap's reach of every other element's top, middle and
---bottom; set on the layout (one step to undo). Nil, and its size as it was, when none is.
---@param layout table A HudLayout
---@param id string
---@param bottom number
---@return number|nil
local function clearSize(layout, id, bottom)
    local edges = {}
    for _, other in ipairs(layout.ids) do
        if other ~= id then
            local _, top, _, low = layout:box(other)
            table.insert(edges, top)
            table.insert(edges, (top + low) / 2)
            table.insert(edges, low)
        end
    end
    local function clear(y)
        for _, e in ipairs(edges) do
            if math.abs(e - y) <= HudLayoutSnap.SNAP then return false end
        end
        return true
    end
    for k = 75, 40, -5 do
        layout:setSize(id, "size", k / 100)
        local _, top, _, low = layout:box(id)
        top = top + bottom - low
        if clear(top) and clear((top + bottom) / 2) then return k / 100 end
        layout:undo()
    end
    return nil
end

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
    local radar, zone = HudElement.declaration("radar"), HudElement.declaration("zone-line")
    local home = HudElement.defaultPlace(radar)
    local l, t, r, b = HudElement.boxOf(radar, home, 1, 1920, 1080)
    check(l == 960 + radar.box[1] and t == 978 + radar.box[2] and r == 960 + radar.box[3] and b == 978 + radar.box[4],
        "a box at the default place: home plus the declaration's box")
    local big = { anchor = "bc", x = 960, y = 978, size = 2, text = 1 }
    local l2, _, _, b2 = HudElement.boxOf(radar, big, 1, 1920, 1080)
    check(near(l2 - 960, 2 * (l - 960)) and near(b2 - 978, 2 * (b - 978)), "size 2: the box twice as far from home")
    check(radar.sizedBy == "size" and zone.sizedBy == "text", "the radar sized by its size, the zone line by its text")
    local zoneHome = HudElement.defaultPlace(zone)
    local zl = HudElement.boxOf(zone, { anchor = "tl", x = 40, y = 30, size = 2, text = 1 }, 1, 1920, 1080)
    check(zl == HudElement.boxOf(zone, zoneHome, 1, 1920, 1080), "a line of text doesn't grow with its size")
    local zr = select(3, HudElement.boxOf(zone, { anchor = "tl", x = 40, y = 30, size = 1, text = 1.5 }, 1, 1920, 1080))
    check(zr > select(3, HudElement.boxOf(zone, zoneHome, 1, 1920, 1080)), "but with its text size")
    check(HudElement.boxOf(HudElement.declaration("edge-glow"), nil, 1, 1920, 1080) == nil,
        "a world element has no box")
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

    -- offsets
    local layout = HudLayout.new("combat", screen1080)
    local function offsetsOf(lay, id)
        local across, down = lay:offsets(id)
        return across.side, across.value, down.side, down.value
    end
    local function offsetsAre(lay, id, aSide, aValue, dSide, dValue)
        local as, av, ds, dv = offsetsOf(lay, id)
        return as == aSide and near(av, aValue) and ds == dSide and near(dv, dValue)
    end
    check(offsetsAre(layout, "target-panel", "right", 60, "bottom", 35), "the target panel: right 60, bottom 35")
    check(offsetsAre(layout, "ship-panel", "left", 62, "bottom", 35), "your ship: left 62, bottom 35")
    check(offsetsAre(layout, "radar", "centre", 0, "bottom", 30), "the radar: centre 0, bottom 30")
    check(offsetsAre(layout, "speed-tape", "centre", 0, "middle", 0), "the speed tape: round the reticle")
    check(offsetsAre(layout, "zone-line", "left", 34, "top", 28), "the zone line: left 34, top 28")
    local big4k = HudLayout.new("combat", function() return 2, 3840, 2160 end)
    local wide21 = HudLayout.new("combat", screenWide)
    check(offsetsAre(big4k, "target-panel", "right", 60, "bottom", 35)
        and offsetsAre(wide21, "target-panel", "right", 60, "bottom", 35)
        and offsetsAre(wide21, "radar", "centre", 0, "bottom", 30), "the same offsets at 4K and on a wide screen")
    check(HudLayout.offsetText(layout:offsets("target-panel")) == "right 60  ·  bottom 35", "offsets in words")
    layout:setOffset("target-panel", "across", 100)
    r = select(3, layout:box("target-panel"))
    check(near(r, 1920 - 100) and offsetsAre(layout, "target-panel", "right", 100, "bottom", 35),
        "typing a gap: the element's edge that far from the screen's")
    layout:setOffset("target-panel", "down", -20)
    b = select(4, layout:box("target-panel"))
    check(near(b, 1080 + 20), "a negative gap: past the edge")
    layout:setOffset("radar", "across", 50)
    check(layout:place("radar").x == 1010 and offsetsAre(layout, "radar", "centre", 50, "bottom", 30),
        "an offset from the centre line moves its point")
    layout:setSize("target-panel", "size", 1.5)
    r, b = select(3, layout:box("target-panel"))
    check(near(r, 1820) and near(b, 1100) and near(layout:place("target-panel").size, 1.5),
        "a size keeps the gaps to the anchored edges")
    local rx = layout:point("radar")
    layout:setSize("radar", "size", 1.5)
    check(near(layout:point("radar"), rx) and offsetsAre(layout, "radar", "centre", 50, "bottom", 30),
        "and round the point on a centre line")
    layout:cancel()

    -- picking
    layout = HudLayout.new("combat", screen1080)
    local placed, seen = {}, {}
    for _, id in ipairs(HudProfile.ELEMENTS) do
        local def = HudElement.declaration(id)
        if def and def.anchor ~= "world" then
            check(not seen[id], id .. " is in the profile once")
            placed[#placed + 1], seen[id] = id, true
        end
    end
    check(table.concat(layout.ids, ", ") == table.concat(placed, ", ") and layout.ids[1] == "speed-tape"
        and layout.ids[#layout.ids] == "target-panel",
        "the elements with a place, in the profile's order: " .. table.concat(layout.ids, ", "))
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
    check(shown.readout == "centre 100  ·  bottom 80", "the readout: the offsets")
    check(HudLayout.formatNumber(952.5) == "952.5" and HudLayout.formatNumber(-3) == "-3"
        and HudLayout.formatNumber(1.25) == "1.25", "a point's numbers: whole, or to two decimals")
    layout:dragTo(drag, (l + r) / 2 + 120, (t + b) / 2 - 60, false)
    check(#layout.undoList == 1, "one drag, one step back")
    check(layout:undo() and layout:place("radar").x == before.x, "Undo puts the place back")
    check(layout:redo() and layout:place("radar").x == before.x + 120, "Redo does it again")
    check(not layout:canRedo() and layout:canUndo(), "nothing left to redo")
    layout:undo()

    -- the target panel, its bottom brought up to the ship panel's, at a size where its top and middle
    -- stay clear of every other element's edges: only the ship panel's bottom is in reach
    local sb = select(4, layout:box("ship-panel"))
    local size = clearSize(layout, "target-panel", sb - 5)
    check(size ~= nil, "a size where only the ship panel's bottom is in reach")
    l, t = layout:box("target-panel")
    b = select(4, layout:box("target-panel"))
    drag = layout:beginDrag("target-panel", l, t)
    shown = layout:dragTo(drag, l - 300, t + (sb - b) - 5, true)
    local _, _, _, nb = layout:box("target-panel")
    check(near(nb, sb), "snapped to the ship panel's bottom")
    check(shown.readout:find("lined up with Your ship", 1, true) ~= nil,
        "the readout says what it lines up with: " .. shown.readout)
    check(#shown.guides >= 1 and shown.guides[#shown.guides].axis == "y", "a guide along the bottom")
    shown = layout:dragTo(drag, l - 300, t + (sb - b) - 5, false)
    _, _, _, nb = layout:box("target-panel")
    check(near(nb, sb - 5) and #shown.guides == 0, "no snap: where the mouse puts it")
    layout:undo() -- the drag
    if size then layout:undo() end -- the size

    l, t, r, b = layout:box("radar")
    local cx = (l + r) / 2
    drag = layout:beginDrag("radar", cx, (t + b) / 2)
    shown = layout:dragTo(drag, 960 + 4, (t + b) / 2, true)
    local ml, _, mr = layout:box("radar")
    check(near((ml + mr) / 2, 960) and shown.readout:find("on the centre", 1, true) ~= nil,
        "a move near the middle snaps to the centre line")
    shown = layout:dragTo(drag, HudLayoutSnap.MARGIN + 3 + (cx - l), (t + b) / 2 - 300, true)
    ml = layout:box("radar")
    check(near(ml, HudLayoutSnap.MARGIN) and shown.readout:find("on the margin", 1, true) ~= nil,
        "and to the margin")
    layout:undo()

    before = layout:place("zone-line")
    layout:nudge("zone-line", 1, 0)
    layout:nudge("zone-line", 0, 10)
    layout:nudge("zone-line", 0, 10, true)
    check(layout:place("zone-line").x == before.x + 1 and layout:place("zone-line").y == before.y + 20,
        "the arrow keys move a pixel, or ten")
    check(layout:undo() and layout:place("zone-line").x == before.x + 1 and layout:place("zone-line").y == before.y,
        "a press and its repeats: one step back")
    check(layout:undo() and layout:place("zone-line").x == before.x and layout:place("zone-line").y == before.y,
        "each press: its own step")

    -- sizing
    local hx, hy = layout:fixedPoint("radar")
    local corner = layout:corners("radar").br
    drag = layout:beginDrag("radar", corner[1], corner[2], "br")
    shown = layout:dragTo(drag, hx + (corner[1] - hx) * 1.31, hy + (corner[2] - hy) * 1.31, true)
    check(near(layout:place("radar").size, 1.3) and shown.readout == "size 130 %", "a corner sizes in steps of 5 %")
    local nbr = layout:corners("radar").br
    check(offsetsAre(layout, "radar", "centre", 0, "bottom", 30) and near(nbr[1], hx + (corner[1] - hx) * 1.3),
        "keeping its gaps, the corner with the mouse")
    layout:dragTo(drag, hx + (corner[1] - hx) * 1.31, hy + (corner[2] - hy) * 1.31, false)
    check(near(layout:place("radar").size, 1.31), "Shift: in steps of 1 %")
    layout:dragTo(drag, hx + (corner[1] - hx) * 5, hy + (corner[2] - hy) * 5, true)
    check(layout:place("radar").size == HudLayout.MAX_SIZE, "at most MAX_SIZE")
    layout:dragTo(drag, hx, hy, true)
    check(layout:place("radar").size == HudLayout.MIN_SIZE, "at least MIN_SIZE")
    layout:undo()
    corner = layout:corners("camera-label").br
    drag = layout:beginDrag("camera-label", corner[1], corner[2], "br")
    hx, hy = layout:fixedPoint("camera-label")
    shown = layout:dragTo(drag, hx + (corner[1] - hx) * 1.5, hy + (corner[2] - hy) * 1.5, true)
    check(near(layout:place("camera-label").text, 1.5) and layout:place("camera-label").size == 1
        and shown.readout == "text 150 %", "a line of text: its corner sets the text size")
    layout:undo()

    -- turning
    layout:setTurn("radar", "rotate", 30.4)
    layout:setTurn("radar", "tiltBack", 99)
    place = layout:place("radar")
    check(place.rotate == 30 and place.tiltBack == 60, "an angle: whole degrees, within the limits")
    layout:setTurn("radar", "rotate", -180)
    check(layout:place("radar").rotate == -180, "a rotation set to -180 stays there, as the slider's left end")
    layout:setTurn("radar", "rotate", 175)
    layout:rotateBy("radar", 10)
    check(layout:place("radar").rotate == -175, "[ and ] wrap a rotation round past 180")
    check(not HudLayout.samePlace(layout:place("radar"), HudElement.defaultPlace(radar)), "a turn is part of a place")
    check(HudProfile.item("radar", "travel").rotate == -175, "linked: a turn goes to every mode")
    for _ = 1, 5 do layout:undo() end
    check(HudTurn.upright(layout:place("radar")), "each angle set: a step back")

    l, t, r, b = layout:box("radar")
    cx = (l + r) / 2
    local cy = (t + b) / 2
    local hx0, hy0 = layout:rotateHandle("radar")
    check(near(hx0, cx) and near(hy0, t - HudLayout.ROTATE_REACH), "the rotate handle above the frame")
    check(layout:corner("radar", hx0 + 2, hy0 - 3) == "rotate", "and in reach")
    local steps = #layout.undoList
    drag = layout:beginDrag("radar", hx0, hy0, "rotate")
    shown = layout:dragTo(drag, cx + (cy - hy0) + 3, cy + 2, true)
    check(layout:place("radar").rotate == 90 and shown.readout == "rotate 90°",
        "the handle rotates it round its middle, in steps with snap")
    layout:dragTo(drag, cx + (cy - hy0), cy + 20, false)
    check(layout:place("radar").rotate ~= 90 and layout:place("radar").rotate % 1 == 0,
        "without snap, in whole degrees")
    layout:dragTo(drag, cx + (cy - hy0), cy, true)
    local c = layout:corners("radar")
    check(near(c.tl[1], cx + (b - t) / 2) and near(c.tl[2], cy - (r - l) / 2), "the corners turn with it")
    check(layout:hit(cx, cy) == "radar" and layout:hit(0.9 * c.tl[1] + 0.1 * cx, 0.9 * c.tl[2] + 0.1 * cy) == "radar",
        "the mouse finds it where it shows")
    hx, hy = layout:rotateHandle("radar")
    check(near(hx, cx + (cy - t) + HudLayout.ROTATE_REACH) and near(hy, cy), "the handle turns with it")
    local bl_, bt, br_, bb = layout:bounds("radar")
    check(near(bl_, cx - (b - t) / 2) and near(bt, cy - (r - l) / 2) and near(br_, cx + (b - t) / 2)
        and near(bb, cy + (r - l) / 2), "the box round it as it shows")
    check(#layout.undoList == steps + 1 and layout:undo() and HudTurn.upright(layout:place("radar")),
        "a rotation: one step back")

    layout:setTurn("radar", "rotate", 45)
    l, t = layout:box("radar")
    check(layout:hit(l + 1, t + 1) ~= "radar", "not where its upright box's corner was")
    local fx, fy = layout:fixedPoint("radar")
    corner = layout:corners("radar").br
    local ux, uy = HudTurn.unproject(layout:turn("radar"), corner[1], corner[2])
    local tx, ty = HudTurn.project(layout:turn("radar"), fx + (ux - fx) * 1.31, fy + (uy - fy) * 1.31)
    drag = layout:beginDrag("radar", corner[1], corner[2], "br")
    layout:dragTo(drag, tx, ty, true)
    check(near(layout:place("radar").size, 1.3) and layout:place("radar").rotate == 45,
        "a turned element's corner sizes it as it shows")
    layout:undo()
    layout:undo()

    drag = layout:beginDrag("radar", cx, cy, "tilt")
    shown = layout:dragTo(drag, cx, cy - 40, false)
    place = layout:place("radar")
    check(place.tiltBack == 10 and place.turnIn == 0 and shown.readout == "tilt back 10°  ·  turn in 0°",
        "a tilt drag up tips its top away")
    layout:dragTo(drag, cx + 7, cy - 22, true)
    place = layout:place("radar")
    check(place.tiltBack == HudLayout.ROTATE_STEP and place.turnIn == 0, "with snap, a tilt goes in steps too")
    layout:dragTo(drag, cx + 400, cy - 400, false)
    place = layout:place("radar")
    check(place.tiltBack == 60 and place.turnIn == 60, "and right turns it in, within the limits")
    check(layout:undo() and HudTurn.upright(layout:place("radar")), "a tilt drag: one step back")

    layout:rotateBy("radar", HudLayout.ROTATE_STEP)
    layout:rotateBy("radar", HudLayout.ROTATE_STEP, true)
    check(layout:place("radar").rotate == 2 * HudLayout.ROTATE_STEP, "[ and ] rotate it a step")
    check(layout:undo() and HudTurn.upright(layout:place("radar")), "a press and its repeats: one step back")

    layout:setPoint("radar", nil, layout:place("radar").y + 20)
    layout:setTurn("radar", "rotate", 180)
    l, t, r, b = layout:box("radar")
    hx, hy = layout:rotateHandle("radar")
    check(b + HudLayout.ROTATE_REACH > 1080 and near(hx, (l + r) / 2) and near(hy, t - HudLayout.ROTATE_REACH),
        "turned over at the window's bottom, the handle goes where it's on the window")
    layout:undo()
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
    wide:setTurn("target-panel", "turnIn", -20)
    wide:resetPlace("target-panel")
    local panelHome = HudElement.defaultPlace(HudElement.declaration("target-panel"))
    check(HudLayout.samePlace(wide:place("target-panel"), panelHome),
        "Reset place: back at the default place, upright")
    wide:setShow("zone-line", "always")
    wide:setOpacity("zone-line", 0.456)
    check(HudProfile.show("zone-line", "combat") == "always"
        and near(HudProfile.item("zone-line", "combat").opacity, 0.46),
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
    l, t, r, b = editing:box("radar")
    HudLayoutEditor.press((l + r) / 2, (t + b) / 2, true)
    HudLayoutEditor.moveTo((l + r) / 2, (t + b) / 2 - 40, false)
    check(editing:place("radar").tiltBack == math.floor(10 / s + 0.5), "Alt and a drag tilt it")
    HudLayoutEditor.release()
    local ex, ey = editing:rotateHandle("radar")
    HudLayoutEditor.press(ex, ey)
    HudLayoutEditor.moveTo(ex + 300, ey + 300)
    check(HudLayoutEditor.selected() == "radar" and editing:place("radar").rotate ~= 0,
        "the picked element's handle rotates it")
    HudLayoutEditor.release()
    HudLayoutEditor.press(1, 540)
    HudLayoutEditor.release()
    check(HudLayoutEditor.selected() == nil, "a press on nothing lets go of the pick")
    HudLayoutEditor.togglePanels()
    check(not HudLayoutEditor.panelsShown(), "Tab hides the panels")
    HudLayoutEditor.cancel()
    check(not HudLayoutEditor.isOpen() and HudProfile.item("radar", "combat").x == 960,
        "Cancel closes and puts it back")
    HudLayoutEditor.open("combat")
    check(HudLayoutEditor.panelsShown() and HudLayoutEditor.selected() == nil,
        "it opens with the panels, nothing picked")

    local typed = HudLayoutPanels.typedValue
    check(typed("size", "150") == 1.5 and typed("size", " 150 % ") == 1.5 and typed("opacity", "40,5") == 0.405,
        "a size or opacity is typed in percent: its % optional, a decimal comma read as a point")
    check(typed("size", "900") == HudLayout.MAX_SIZE and typed("text", "1") == HudLayout.MIN_SIZE
        and typed("opacity", "-5") == HudLayout.MIN_OPACITY, "one past the slider's ends snaps to them")
    check(typed("rotate", "-200°") == -180 and typed("tiltBack", "12") == 12 and typed("turnIn", "90") == 60,
        "an angle is typed in degrees, snapped to its slider's ends")
    check(typed("rotate", "") == nil and typed("size", "big") == nil, "what isn't a number sets nothing")
    local typedFor = HudLayoutEditor.layout():lists("target-panel") and "target-panel" or "speed-tape"
    HudLayoutEditor.select("radar")
    HudLayoutEditor.setValue("rotate", typed("rotate", "-200"), typedFor)
    check(HudLayoutEditor.layout():place(typedFor).rotate == -180
        and (HudLayoutEditor.layout():place("radar").rotate or 0) == 0,
        "a value typed for one element goes to it, though another is picked by then")
    HudLayoutEditor.layout():undo()
    check((HudLayoutEditor.layout():place(typedFor).rotate or 0) == 0, "and it's one step for Undo")
    HudLayoutEditor.select(nil)
    HudLayoutEditor.layout():setPoint("radar", 1000, 950)
    HudLayoutEditor.layout():setTurn("radar", "rotate", -30)
    HudLayoutEditor.layout():setTurn("radar", "tiltBack", 12)
    HudLayoutEditor.close()
    check(not HudLayoutEditor.isOpen() and HudProfile.item("radar", "combat").x == 1000, "Done keeps the changes")

    -- Escape in game, as a frame runs it: Settings' Back (the game's input), then the editor's keys
    local left = false
    SettingsView:openFrom({ setView = function() end }, function() left = true end)
    HudLayoutEditor.open("combat")
    HudLayoutEditor.select("radar")
    SettingsView:back()
    HudLayoutEditor.escape()
    check(not left and HudLayoutEditor.isOpen() and HudLayoutEditor.selected() == nil,
        "Escape lets go of the pick, and Settings stays")
    SettingsView:back()
    HudLayoutEditor.escape()
    check(not left and not HudLayoutEditor.isOpen() and HudProfile.item("radar", "combat").x == 1000,
        "with nothing picked, Escape closes the editor as Done, and Settings stays")
    SettingsView:back()
    check(left, "with the editor closed, Escape goes back from Settings")
    SettingsView:clearOpenedFrom()

    HudProfile.save()
    HudProfile.reload()
    item = HudProfile.item("radar", "combat")
    check(item.x == 1000 and item.y == 950, "hud.toml keeps a place")
    check(item.rotate == -30 and item.tiltBack == 12 and item.turnIn == nil, "and its turn")
    local text = File.Read(scratch) or ""
    check(text:find("rotate = -30", 1, true) and not text:find("turnIn", 1, true), "a turn of 0 isn't written")
    check(HudLayoutPanels.inspectorBottom(HudOptions.MAX, true) <= MenuStyle.DESIGN_HEIGHT,
        "the inspector fits the most options a mod's element can have, under its mod's line")

    local handText = "# my HUD\n" .. File.Read(scratch)
    assert(File.WriteCstr(scratch, handText))
    HudProfile.reload()
    local profile, rules = HudProfile.current(), HudProfile.rules()
    HudLayoutEditor.open("combat")
    HudLayoutEditor.cancel()
    HudProfile.save()
    check(HudProfile.current() == profile and HudProfile.rules() == rules and File.Read(scratch) == handText,
        "Cancel with nothing changed leaves the profile alone, and a hand-edited hud.toml unwritten")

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
