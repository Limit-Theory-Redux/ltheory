-- What the map's view looks at (doc/script/map.md, "Controls"): starts the Galaxy scenario with everything
-- known, opens the map and works it with the mouse and the keys through their real bindings (the test
-- answers the game's `Input` reads for them). Checks that the map opens centred on the player's ship;
-- that in 2D, 3D and the tactical camera a mark under the cursor, and a point of empty space, stay within
-- 4 px through ten steps of the wheel in and five out; that a click selects without moving the view and
-- the wheel then closes on the selection, wherever the cursor is; that the view goes along with a
-- selected ship that moves, until a pan lets it go; and that F with nothing selected centres the ship.
-- Also that the wheel during a flight leaves the flight its end, and zooming out after it keeps following;
-- that the view goes into an ore field and a search area without being pushed out; that a selection that
-- is gone is deselected and a search area moves as it narrows; and that another system pointed at in the
-- galaxy wins over a selected body. On Command the wheel stays with the cursor though a ship is selected, near the
-- player's ship too, and with the selection once F has centred it.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Map/MapFocusTest
--   LTHEORY_FOCUS_SHOTS   a folder: a screenshot of the map as it opens, and closed in on a selection

local Scenarios = require('Config.Scenarios')
local MapView = require('Modules.Map.MapView')
local Entity = require('Core.ECS.Entity')
local DiscoveryDefs = require('Shared.Definitions.DiscoveryDefs')
local DiscoveryRenderSystem = require('Modules.UI.Systems.DiscoveryRenderSystem')
local GameMenu = require('Modules.Map.GameMenu')
local Game = require('States.App.LTheoryRedux')

---@class MapFocusTest: LimitTheoryRedux
local MapFocusTest = Subclass("MapFocusTest", Game)

local SHOTS = os.getenv('LTHEORY_FOCUS_SHOTS')
-- Frames before the map opens, for the view to settle, and between two steps of the wheel.
local OPEN_FRAMES, SETTLE_FRAMES, WHEEL_FRAMES = 120, 120, 4
-- How far a held mark or point may stray, px.
local HELD_PX = 4
-- Frames any one step may take before it counts as failed.
local STEP_LIMIT = 1800

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.knowledge = "everything"
scenario.economyDensity = 1
MapFocusTest.autostartScenario = scenario
MapFocusTest.autostartSeed = 19

-- The test's keys and buttons, down for one frame; the wheel's steps this frame; the cursor.
local tapped, wheel = {}, 0
local cursor = { x = 640, y = 360 }
local RealInput = Input

local function forward(real)
    return setmetatable({}, { __index = function(_, k)
        local v = real[k]
        if type(v) == 'function' or type(v) == 'cdata' then
            return function(_, ...) return v(real, ...) end
        end
        return v
    end })
end

local FakeInput = forward(RealInput)
function FakeInput:getValue(button)
    if button == Button.MouseScrollY then return wheel end
    return tapped[button] and 1 or 0
end
function FakeInput:isDown(button) return tapped[button] or false end
function FakeInput:isPressed(button) return tapped[button] or false end
local FakeMouse = nil
function FakeInput:mouse()
    if not FakeMouse then
        FakeMouse = forward(RealInput:mouse())
        function FakeMouse:position() return cursor end
        function FakeMouse:delta() return { x = 0, y = 0 } end
    end
    return FakeMouse
end

local ctrlDown = false
local FakeKeyboard = nil
function FakeInput:keyboard()
    if not FakeKeyboard then
        local real = RealInput:keyboard()
        FakeKeyboard = forward(real)
        function FakeKeyboard:isDown(key)
            if key == KeyboardButton.ControlLeft then return ctrlDown end
            return real:isDown(key)
        end
    end
    return FakeKeyboard
end

---Runs `fn` with the test's `Input` (the engine's own calls need the real one).
local function withInput(fn, ...)
    Input = FakeInput
    local ok, err = pcall(fn, ...)
    Input = RealInput
    if not ok then error(err, 0) end
end

-- What is under the cursor is picked as the map prepares its frame.
local prepare = MapView.prepare
function MapView:prepare(dt) withInput(prepare, self, dt) end

function MapFocusTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function MapFocusTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("MapFocusTest: saved %s", path)
end

function MapFocusTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("MapFocusTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("MapFocusTest: FAILED: " .. what, ...)
    end
    return ok
end

function MapFocusTest:finish()
    Log.Info("MapFocusTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Where an entry is on the screen now.
local function at(map, e)
    return map.camera:project(map:toMap(map.posOf(e)))
end

local function apart(x1, y1, x2, y2)
    if not (x1 and x2) then return math.huge end
    return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
end

---Whether a pixel is well inside the screen and on no panel or button.
local function free(map, x, y)
    local w, h = map.camera.w, map.camera.h
    return x > w * 0.1 and x < w * 0.9 and y > h * 0.1 and y < h * 0.9 and not map:overControls(x, y)
end

---How far a pixel is from the nearest entry's mark but `but`.
local function clearance(map, x, y, but)
    local best = math.huge
    for _, e in ipairs(map.entries) do
        if e ~= but then best = math.min(best, apart(x, y, at(map, e))) end
    end
    return best
end

---The body, station or gate the test points at: on the screen, well off its middle, clear of other marks.
local function pickBody(map)
    local w, h = map.camera.w, map.camera.h
    local best, bestX, bestY, most = nil, nil, nil, 20
    for _, e in ipairs(map.entries) do
        if e.kind ~= "ship" and e.kind ~= "player" and e.kind ~= "star" then
            local x, y = at(map, e)
            if x and free(map, x, y) and apart(x, y, w / 2, h / 2) > h * 0.12 then
                local room = clearance(map, x, y, e)
                if room > most then best, bestX, bestY, most = e, x, y, room end
            end
        end
    end
    return best, bestX, bestY
end

---A pixel of empty space off the middle, clear of every mark.
local function pickEmpty(map)
    local w, h = map.camera.w, map.camera.h
    local bestX, bestY, most = nil, nil, 40
    for i = 2, 8 do
        for j = 2, 8 do
            local x, y = w * i / 10 + 3, h * j / 10 + 5
            if free(map, x, y) and apart(x, y, w / 2, h / 2) > h * 0.15 then
                local room = clearance(map, x, y)
                if room > most then bestX, bestY, most = x, y, room end
            end
        end
    end
    return bestX, bestY
end

---Frames the system off its middle, from a distance it all shows at, with nothing selected.
local function frame(map)
    map:select(nil)
    local x, y, z = map:systemCenter()
    map.camera:set(x, y, z, map.sysRadius * 2)
end

-- The steps: each is called once a frame with the frames since it began; true when done.
local steps = {}

local function add(step) steps[#steps + 1] = step end

---Waits for the view to settle, a flight (timed in seconds) to its end.
local function settle()
    local since = 0
    add(function(self, n)
        if self:map().camera:flying() then since = n end
        return n - since >= SETTLE_FRAMES
    end)
end

---Ten steps of the wheel in, five out, and time to settle, with how far `where(map)` strays from the
---cursor checked over all of it.
local function wheelHolds(what, where)
    add(function(self, n)
        local map = self:map()
        if n == 1 then self.strayed, self.distBefore, self.closest = 0, map.camera.dist, math.huge end
        local k = n / WHEEL_FRAMES
        if k == math.floor(k) then
            if k <= 10 then wheel = 1 elseif k > 25 and k <= 30 then wheel = -1 end
        end
        local x, y = where(self, map)
        self.strayed = math.max(self.strayed, apart(x, y, cursor.x, cursor.y))
        self.closest = math.min(self.closest, map.camera.dist)
        if n < 30 * WHEEL_FRAMES + 60 then return end
        self:check(self.closest < self.distBefore * 0.12, "%s: ten steps of the wheel zoom in (%.3g of the distance)",
            what(self), self.closest / self.distBefore)
        self:check(map.camera.dist > self.closest * 2, "%s: five steps out zoom out", what(self))
        self:check(self.strayed < HELD_PX, "%s stays under the cursor (%.2f px off at most)", what(self), self.strayed)
        return true
    end)
end

-- The map opens on the player's ship.
add(function(self, n)
    if n == 1 then self:setMapMode(2) end
    if n < 10 then return end
    local map = self:map()
    local ship = map:playerEntry()
    if not self:check(ship ~= nil, "the player's ship is on the map") then return self:finish() end
    local x, y = at(map, ship)
    local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
    self:check(off < 2, "the map opens centred on the player's ship (%.2f px off)", off)
    self:check(map.selected == nil, "with nothing selected")
    if SHOTS then self.shot = string.format("%s/focus-open.png", SHOTS) end
    return true
end)

for _, camera in ipairs({ "2d", "3d", "tactical" }) do
    -- A mark under the cursor.
    add(function(self)
        local map = self:map()
        map:setCameraMode(camera)
        frame(map)
        return true
    end)
    settle()
    add(function(self, n)
        local map = self:map()
        if n == 1 then
            local e, x, y = pickBody(map)
            if not self:check(e ~= nil, "%s: a body to point at", camera) then return self:finish() end
            self.target, cursor = e.entity, { x = x, y = y }
        end
        if n < 5 then return end
        local hov = map.hovered and map.hovered.entry
        return self:check(hov ~= nil and hov.entity.id == self.target.id, "%s: the cursor is over the %s", camera,
            hov and hov.kind or "nothing") or self:finish()
    end)
    wheelHolds(function() return camera .. ": the mark" end, function(self, map)
        for _, e in ipairs(map.entries) do
            if e.entity.id == self.target.id then return at(map, e) end
        end
    end)
    -- A point of empty space.
    add(function(self)
        frame(self:map())
        return true
    end)
    settle()
    add(function(self)
        local map = self:map()
        local x, y = pickEmpty(map)
        if not self:check(x ~= nil, "%s: empty space to point at", camera) then return self:finish() end
        cursor = { x = x, y = y }
        self.point = { map:pointUnder(x, y) }
        return true
    end)
    wheelHolds(function() return camera .. ": the point" end, function(self, map)
        return map.camera:project(self.point[1], self.point[2], self.point[3])
    end)
end

-- Between the stars: a system under the cursor.
add(function(self)
    local map = self:map()
    map:setCameraMode("3d")
    map:select(nil)
    map:overview()
    return true
end)
settle()
add(function(self, n)
    local map = self:map()
    if n == 1 then
        local best = math.huge
        for i = 1, map.data.count do
            local x, y = map:systemScreen(i)
            if x and i ~= map.here and free(map, x, y) then
                local off = math.abs(apart(x, y, map.camera.w / 2, map.camera.h / 2) - map.camera.h * 0.25)
                if off < best then best, self.system, cursor = off, i, { x = x, y = y } end
            end
        end
    end
    if n < 5 then return end
    self.system = map.hovered and map.hovered.system
    return self:check(self.system ~= nil, "the cursor is over a system of the galaxy") or self:finish()
end)
add(function(self)
    -- The system nearest the cursor may be a pixel or so from it.
    local map = self:map()
    local x, y = map:systemScreen(self.system)
    cursor = { x = x, y = y }
    return true
end)
wheelHolds(function() return "the galaxy's system" end, function(self, map) return map:systemScreen(self.system) end)

-- A click selects, without moving the view; the wheel then closes on it from anywhere.
add(function(self)
    frame(self:map())
    return true
end)
settle()
add(function(self, n)
    local map = self:map()
    if n == 1 then
        local e, x, y = pickBody(map)
        if not self:check(e ~= nil, "a body to click") then return self:finish() end
        self.target, cursor = e.entity, { x = x, y = y }
    elseif n == 5 then
        tapped[Button.MouseLeft] = true
    elseif n == 30 then
        local s = map.selected and map.selected.entry
        if not self:check(s ~= nil and s.entity.id == self.target.id, "a click selects it") then return self:finish() end
        self:check(map.follow == s, "and the view follows it")
        local x, y = at(map, s)
        self:check(apart(x, y, cursor.x, cursor.y) < 2, "without a jump (%.2f px)", apart(x, y, cursor.x, cursor.y))
        local ex, ey = pickEmpty(map)
        if not self:check(ex ~= nil, "empty space for the cursor") then return self:finish() end
        cursor = { x = ex, y = ey }
    elseif n > 30 and n <= 30 + 12 * WHEEL_FRAMES then
        if n % WHEEL_FRAMES == 0 then wheel = 1 end
    elseif n > 30 + 12 * WHEEL_FRAMES + 60 then
        local x, y = at(map, map.selected.entry)
        local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
        self:check(off < map.camera.h * 0.05, "the wheel closes on the selection (%.1f px off the middle)", off)
        if SHOTS then self.shot = string.format("%s/focus-selected.png", SHOTS) end
        return true
    end
end)

-- The wheel during a flight: it ends at its target. Zooming out then stays with that.
add(function(self)
    frame(self:map())
    return true
end)
settle()
add(function(self, n)
    local map = self:map()
    if n == 1 then
        local x, y = pickEmpty(map)
        if not self:check(x ~= nil, "empty space for the cursor") then return self:finish() end
        cursor = { x = x, y = y }
    elseif n == 5 then
        self:check(map.hovered == nil and map.selected == nil, "nothing is selected or under the cursor")
        tapped[Button.KeyboardF] = true
    elseif n == 9 then
        self:check(map.camera:flying(), "F flies to the player's ship")
        self.flightEnd = map.camera.distTarget
        wheel = 1
    elseif n > 12 then
        return true
    end
end)
settle()
add(function(self, n)
    local map = self:map()
    local x, y = at(map, map:playerEntry())
    local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
    if n == 1 then
        self:check(off < 2 and map.follow == map:playerEntry(), "a wheel step on the way leaves the flight its end (%.2f px off)", off)
        self:check(map.camera.dist < self.flightEnd * 0.9, "but nearer (%.2f of it)", map.camera.dist / self.flightEnd)
        self.distBefore = map.camera.dist
    elseif n <= 1 + 4 * WHEEL_FRAMES then
        if n % WHEEL_FRAMES == 0 then wheel = -1 end
    elseif n > 100 then
        self:check(map.camera.dist > self.distBefore * 2 and map.follow == map:playerEntry() and off < 2,
            "zooming out, the cursor elsewhere, keeps following (%.2f px off)", off)
        return true
    end
end)

---Looks at a place from `share` of a radius away, with nothing selected.
local function lookInto(map, pos, radius, share)
    map:select(nil)
    local x, y, z = map:toMap(pos)
    map.camera:set(x, y, z, radius * share * map.sysScale)
end

---From inside something wide the view is not pushed out by selecting it, and the wheel goes on in.
local function goesInto(what, entry)
    for _, selected in ipairs({ true, false }) do
        add(function(self, n)
            local map = self:map()
            local e = entry(self, map)
            if n == 1 then
                if not self:check(e ~= nil, "%s to look into", what) then return self:finish() end
                lookInto(map, e.pos, e.radius, 0.3)
                self.most, self.distBefore = 0, map.camera.dist
                cursor = { x = map.camera.w / 2, y = map.camera.h / 2 }
            elseif n == 5 then
                if selected then
                    map:select({ entry = e })
                else
                    local hov = map.hovered and map.hovered.entry
                    self:check(hov ~= nil and hov.kind == e.kind, "the cursor is on the %s's mark", what)
                end
            elseif n > 20 and n <= 20 + 6 * WHEEL_FRAMES then
                if n % WHEEL_FRAMES == 0 then wheel = 1 end
            elseif n > 20 + 6 * WHEEL_FRAMES + 60 then
                self:check(self.most <= self.distBefore * 1.001, "%s, %s: the view is not pushed out (%.2f times as far at most)", what,
                    selected and "selected" or "pointed at", self.most / self.distBefore)
                self:check(map.camera.dist < self.distBefore * 0.35, "and the wheel goes on in (%.2f)", map.camera.dist / self.distBefore)
                map:select(nil)
                return true
            end
            self.most = math.max(self.most, map.camera.dist)
        end)
    end
end
goesInto("an ore field", function(_, map)
    for _, e in ipairs(map.entries) do
        if e.kind == "field" then return e end
    end
end)

-- A search area, of the test's own: the game's marks are read from what is known (everything, here).
local markOf, marks = DiscoveryRenderSystem.markOf, DiscoveryRenderSystem.marks
local searchMark
add(function(self)
    local map = self:map()
    local p = map.posOf(map:playerEntry())
    searchMark = {
        thing = { what = "signal", space = "test", key = "area", entity = Entity.Create("Signal") }, level = DiscoveryDefs.Level.Detected,
        pos = Position(p.x + 4000, p.y + 500, p.z), fuzz = { r = 300 },
    }
    function DiscoveryRenderSystem.markOf(thing)
        if thing.key == "area" then return searchMark end
        return markOf(thing)
    end
    function DiscoveryRenderSystem.marks() return { searchMark } end
    return true
end)
goesInto("a search area", function(_, map) return map:markEntry(searchMark) end)
add(function(self, n)
    local map = self:map()
    if n == 1 then
        lookInto(map, searchMark.pos, searchMark.fuzz.r, 3)
        map:select({ entry = map:markEntry(searchMark) })
    elseif n == 5 then
        -- A scan narrows it to a part of the area.
        local p = searchMark.pos
        searchMark = { thing = searchMark.thing, level = searchMark.level, pos = Position(p.x + 120, p.y, p.z), fuzz = { r = 100 } }
        map:scanBodies()
        local e = map.selected and map.selected.entry
        self:check(e ~= nil and e.pos.x == searchMark.pos.x and e.radius == 100, "a selected search area moves as it narrows")
    elseif n > 10 and n <= 10 + 6 * WHEEL_FRAMES then
        if n % WHEEL_FRAMES == 0 then wheel = 1 end
    elseif n > 10 + 6 * WHEEL_FRAMES + 60 then
        local x, y = at(map, map.selected.entry)
        local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
        self:check(off < map.camera.h * 0.1, "and the wheel closes on where it is now (%.1f px off the middle)", off)
        searchMark = nil
        map:scanBodies()
        self:check(map.selected == nil, "gone, it is deselected")
        DiscoveryRenderSystem.markOf, DiscoveryRenderSystem.marks = markOf, marks
        return true
    end
end)

-- A selected ship that the scan no longer finds.
add(function(self, n)
    local map = self:map()
    if n == 1 then
        frame(map)
        local p = map.posOf(map:playerEntry())
        map:select({ entry = { kind = "ship", entity = Entity.Create("Gone"), radius = 0.01, label = "Gone",
            pos = Position(p.x + 3000, p.y, p.z) } })
        self:check(map.follow ~= nil, "a selected ship is followed")
        map:scanBodies()
        self:check(map.selected == nil and map.follow == nil, "gone, it is deselected and let go")
        local x, y = pickEmpty(map)
        cursor = { x = x or 640, y = y or 360 }
    elseif n == 10 then
        self.point = { map:pointUnder(cursor.x, cursor.y) }
        wheel = 1
    elseif n > 60 then
        local x, y = map.camera:project(self.point[1], self.point[2], self.point[3])
        self:check(apart(x, y, cursor.x, cursor.y) < HELD_PX, "and the wheel closes on what is under the cursor")
        return true
    end
end)

-- A body selected, another system pointed at in the galaxy: the wheel goes there, all the way.
add(function(self)
    local map = self:map()
    frame(map)
    for _, e in ipairs(map.entries) do
        if e.kind == "planet" then self.target = e.entity end
    end
    map:selectEntity(self.target)
    map:overview()
    return true
end)
settle()
add(function(self, n)
    local map = self:map()
    if n == 1 then
        local best = math.huge
        for i = 1, map.data.count do
            local x, y = map:systemScreen(i)
            if x and i ~= map.here and free(map, x, y) then
                local off = math.abs(apart(x, y, map.camera.w / 2, map.camera.h / 2) - map.camera.h * 0.2)
                if off < best then best, cursor = off, { x = x, y = y } end
            end
        end
    elseif n == 5 then
        self.system = map.hovered and map.hovered.system
        if not self:check(self.system ~= nil and map.selected ~= nil, "a planet selected, the cursor on another system") then
            return self:finish()
        end
        local x, y = map:systemScreen(self.system)
        cursor = { x = x, y = y }
        self.strayed = 0
    elseif n > 5 and n <= 5 + 24 * WHEEL_FRAMES then
        if n % WHEEL_FRAMES == 0 then wheel = 1 end
    elseif n > 5 + 24 * WHEEL_FRAMES + 60 then
        self:check(self.strayed < HELD_PX, "the wheel closes on that system (%.2f px off at most)", self.strayed)
        self:check(map:bodiesAlpha() > 0.5, "down to a system's scale")
        local s = map.selected and map.selected.entry
        self:check(s ~= nil and s.entity.id == self.target.id, "and the planet stays selected")
        return true
    end
    if n > 6 then
        local x, y = map:systemScreen(self.system)
        self.strayed = math.max(self.strayed, apart(x, y, cursor.x, cursor.y))
    end
end)

-- A Ctrl + click moves the view to the body, keeping the zoom.
add(function(self)
    frame(self:map())
    return true
end)
settle()
add(function(self, n)
    local map = self:map()
    if n == 1 then
        local e, x, y = pickBody(map)
        if not self:check(e ~= nil, "a body to Ctrl + click") then return self:finish() end
        self.target, cursor = e.entity, { x = x, y = y }
    elseif n == 5 then
        self.distBefore = map.camera.dist
        ctrlDown, tapped[Button.MouseLeft] = true, true
    elseif n == 7 then
        ctrlDown = false
    elseif n > 5 + SETTLE_FRAMES and not map.camera:flying() then
        local s = map.selected and map.selected.entry
        if not self:check(s ~= nil and s.entity.id == self.target.id, "a Ctrl + click selects it") then return self:finish() end
        local x, y = at(map, s)
        local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
        self:check(off < 2 and map.follow == s, "moves it to the middle and follows it (%.2f px off)", off)
        self:check(math.abs(map.camera.dist / self.distBefore - 1) < 0.01, "at the zoom it had")
        return true
    end
end)

-- Centring from nearer than a body allows, with a wheel step still holding a point, ends outside it.
add(function(self, n)
    local map = self:map()
    if n == 1 then self.centred = map.selected.entry end
    local e = self.centred
    if n == 1 then
        local x, y, z = map:toMap(map.posOf(e))
        local closest = map:closestTo(e)
        map:select(nil)
        map.camera:set(x + closest * 4, y, z, closest * 0.1)
        map.camera:hold(x + closest * 4, y, z, false)
        map:centerOn(e)
    elseif n > SETTLE_FRAMES and not map.camera:flying() then
        local x, y = at(map, e)
        local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
        self:check(off < 2, "centring ends on the body (%.2f px off)", off)
        self:check(map.camera.dist >= map:closestTo(e) * 0.99, "no nearer than its closest (%.2f of it)",
            map.camera.dist / map:closestTo(e))
        return true
    end
end)

-- On Command the wheel is the cursor's, though the player's ship is selected and followed.
for _, camera in ipairs({ "3d", "tactical" }) do
    add(function(self, n)
        if n == 1 then GameMenu.show("command") end
        local map = self:map()
        if n == 5 then map:setCameraMode(camera) end
        -- Tactical first flies to the close look: framed after that.
        if n < 20 then return end
        frame(map)
        map.camera.focus[1] = map.camera.focus[1] + map.sysRadius * 0.2
        return self:check(map.modeSet == "command", "%s: Command shows", camera) or self:finish()
    end)
    settle()
    add(function(self)
        local map = self:map()
        map:select({ entry = map:playerEntry() })
        local x, y = pickEmpty(map)
        if not self:check(x ~= nil and map.follow ~= nil, "%s: a selection, and empty space to point at", camera) then
            return self:finish()
        end
        cursor = { x = x, y = y }
        self:check(not map:isFocusedOn(map.selected.entry), "%s: the view is not focused on it", camera)
        self.point = { map:pointUnder(x, y) }
        return true
    end)
    wheelHolds(function() return "Command, " .. camera .. ": the point" end, function(self, map)
        return map.camera:project(self.point[1], self.point[2], self.point[3])
    end)
    add(function(self)
        local map = self:map()
        self:check(map.selected ~= nil and map.selected.entry.kind == "player", "%s: the ship stays selected", camera)
        -- Focused on it, the wheel stays there, wherever the cursor is.
        map:flyTo(map.selected)
        return true
    end)
    settle()
    add(function(self, n)
        local map = self:map()
        if n == 1 then
            cursor = { x = map.camera.w * 0.62, y = map.camera.h * 0.4 }
            self.distBefore = map.camera.dist
            self:check(map:isFocusedOn(map.selected.entry), "%s: flown to it, the view is focused on it", camera)
        end
        if n <= 6 * WHEEL_FRAMES then
            if n % WHEEL_FRAMES == 0 then wheel = n <= 3 * WHEEL_FRAMES and -1 or 1 end
            -- The ship flies on meanwhile.
            local body = self.playerShip:get(require("Modules.Physics.Components").RigidBody):getRigidBody()
            local p = body:getPos()
            body:setPos(Position(p.x + 0.01 * map.camera.dist / map.sysScale, p.y, p.z))
        end
        if n == 3 * WHEEL_FRAMES then self.farthest = map.camera.distTarget end
        if n < 6 * WHEEL_FRAMES + 60 then return end
        local x, y = at(map, map.selected.entry)
        local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
        self:check(self.farthest > self.distBefore and off < 3, "%s: focused, the wheel keeps the ship in the middle as it flies (%.2f px off)",
            camera, off)
        return true
    end)
end
-- Close to the player's ship, the view moved off it.
add(function(self, n)
    local map = self:map()
    if n == 1 then map:panView(0.2, 0.1) end
    if n < 30 then return end
    self:check(map:closeAlpha() > 0.9, "the close look shows (%.2f)", map:closeAlpha())
    self.point, self.strayed, self.distBefore = { map:pointUnder(cursor.x, cursor.y) }, 0, map.camera.dist
    return true
end)
add(function(self, n)
    local map = self:map()
    if n <= 4 * WHEEL_FRAMES and n % WHEEL_FRAMES == 0 then wheel = -1 end
    if n > 60 and n <= 60 + 3 * WHEEL_FRAMES and n % WHEEL_FRAMES == 0 then wheel = 1 end
    local x, y = map.camera:project(self.point[1], self.point[2], self.point[3])
    self.strayed = math.max(self.strayed, apart(x, y, cursor.x, cursor.y))
    if n == 60 then self:check(map.camera.dist > self.distBefore * 2, "the wheel zooms out there") end
    if n < 130 then return end
    self:check(self.strayed < HELD_PX, "in the close look the point stays under the cursor (%.2f px off at most)", self.strayed)
    GameMenu.show("map")
    map:setCameraMode("3d")
    return true
end)
settle()

-- The view goes along with a selected ship that moves; a pan lets it go; F brings it back.
add(function(self, n)
    local map = self:map()
    if n == 1 then
        local ship = map:playerEntry()
        local x, y, z = map:toMap(map.posOf(ship))
        local dist = map.sysRadius * 0.02
        map:select(nil)
        map.camera:set(x + dist * 0.15, y, z + dist * 0.1, dist)
    elseif n == 10 then
        map:select({ entry = map:playerEntry() })
    elseif n == 15 then
        self.before = { at(map, map:playerEntry()) }
        local move = 0.3 * map.camera.dist / map.sysScale
        local body = self.playerShip:get(require("Modules.Physics.Components").RigidBody):getRigidBody()
        local p = body:getPos()
        self.from = p.x
        body:setPos(Position(p.x + move, p.y, p.z))
        self.move = move
    elseif n == 25 then
        local ship = map:playerEntry()
        local moved = map.posOf(ship).x - self.from
        self:check(math.abs(moved / self.move - 1) < 0.2, "the ship moved (%.3g of %.3g)", moved, self.move)
        local x, y = at(map, ship)
        local off = apart(x, y, self.before[1], self.before[2])
        self:check(off < 2, "the view goes along with it (%.2f px)", off)
        tapped[Button.KeyboardD] = true
    elseif n == 30 then
        self:check(map.follow == nil, "a pan lets it go")
        map:select(nil)
        frame(map)
    elseif n == 60 then
        local x, y = pickEmpty(map)
        cursor = { x = x or 640, y = y or 360 }
    elseif n == 70 then
        self:check(map.hovered == nil and map.selected == nil, "nothing is selected or under the cursor")
        tapped[Button.KeyboardF] = true
    elseif n > 70 + SETTLE_FRAMES and not map.camera:flying() then
        local ship = map:playerEntry()
        local x, y = at(map, ship)
        local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
        self:check(off < 2, "F centres the player's ship (%.2f px off)", off)
        self:check(map.follow == ship, "and the view follows it")
        self:check(map.camera.dist < map.sysRadius * 0.1, "from close by")
        self:finish()
        return true
    end
end)

function MapFocusTest:onInput(data)
    withInput(Game.onInput, self, data)
    tapped, wheel = {}, 0
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < OPEN_FRAMES then return end
    self.step = self.step or 1
    self.stepFrames = (self.stepFrames or 0) + 1
    if self.stepFrames > STEP_LIMIT then
        self:check(false, "step %d finished in time", self.step)
        return self:finish()
    end
    local step = steps[self.step]
    if step and step(self, self.stepFrames) then self.step, self.stepFrames = self.step + 1, 0 end
end

return MapFocusTest
