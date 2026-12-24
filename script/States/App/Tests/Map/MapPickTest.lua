-- What a click on the map picks (doc/script/map.md, "Controls"; `Modules/Map/MapPick`), in a running game: a
-- planet with a ring and a moon, stations and ore fields beside it, everything known.
-- From far off, where the planet is a dot, to close by, where it fills the view:
--   1. a double click on it, at its middle and at its edge beside the nearest other mark, selects it and
--      flies to it: it ends in the middle of the view, with the stations and fields round it on the screen,
--      also where no moon's orbit widens the view;
--   2. a station and an ore field are still picked on their own marks, a station in front of the planet's
--      disc too, and the disc beside that station is the planet, also where its moon is behind it;
--   3. on the Command tab a box can be dragged from the planet's disc.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Map/MapPickTest
--   LTHEORY_PICK_SHOTS   a folder: the view before a double click on the planet's edge, and after it

local Scenarios = require('Config.Scenarios')
local GameMenu = require('Modules.Map.GameMenu')
local MapView = require('Modules.Map.MapView')
local Game = require('States.App.LTheoryRedux')

---@class MapPickTest: LimitTheoryRedux
local MapPickTest = Subclass("MapPickTest", Game)

local SHOTS = os.getenv('LTHEORY_PICK_SHOTS')
local OPEN_FRAMES, SETTLE_FRAMES = 120, 40
-- Frames any one step may take before it counts as failed.
local STEP_LIMIT = 1200
-- The planet's radius on the screen in each view, pixels: a dot (drawn no smaller than its mark) to a
-- disc that fills it.
local SIZES = { 2, 14, 60, 250 }

local scenario = {}
for key, value in pairs(Scenarios.find("SinglePlanetWithBelt")) do scenario[key] = value end
scenario.knowledge = "everything"
MapPickTest.autostartScenario = scenario
MapPickTest.autostartSeed = 7

-- The test's keys and buttons, down for one frame; the wheel's steps this frame; the cursor.
local tapped, wheel, held = {}, 0, nil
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
    return (tapped[button] or button == held) and 1 or 0
end
function FakeInput:isDown(button) return tapped[button] or button == held end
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

function MapPickTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function MapPickTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("MapPickTest: saved %s", path)
end

function MapPickTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("MapPickTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("MapPickTest: FAILED: " .. what, ...)
    end
    return ok
end

function MapPickTest:finish()
    Log.Info("MapPickTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function shotOf(self, name)
    if SHOTS then self.shot = string.format("%s/%s.png", SHOTS, name) end
end

---Where an entry is on the screen now, and how far off.
local function at(map, e)
    return map.camera:project(map:toMap(map.posOf(e)))
end

local function apart(x1, y1, x2, y2)
    if not (x1 and x2) then return math.huge end
    return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
end

---The planet's entry now (a scan makes new ones).
local function planetOf(map)
    for _, e in ipairs(map.entries) do
        if e.kind == "planet" then return e end
    end
end

---How large the planet is drawn, pixels in radius.
local function sizeOf(map, planet)
    local _, _, depth = at(map, planet)
    return math.max(map.MIN_PX.planet, map.camera:pixels(planet.radius * map.sysScale, depth))
end

---The stations and ore fields beside the planet.
local function beside(map, planet)
    local list, p = {}, map.posOf(planet)
    for _, e in ipairs(map.entries) do
        if (e.kind == "station" or e.kind == "field") and map.posOf(e):distance(p) < planet.radius * 8 then list[#list + 1] = e end
    end
    return list
end

---Whether a pixel is on the screen and on no panel or button.
local function free(map, x, y)
    return x and x > 5 and x < map.camera.w - 5 and y > 5 and y < map.camera.h - 5 and not map:overControls(x, y)
end

---Looks at the planet `px` pixels large, a little off the middle, with nothing selected.
local function lookAt(map, planet, px)
    local cam = map.camera
    map:select(nil)
    map:letGo()
    local dist = cam:pixels(planet.radius * map.sysScale, 1) / px
    local x, y, z = map:toMap(map.posOf(planet))
    local off = dist * 0.12
    cam:set(x + cam.rx * off, y + cam.ry * off, z + cam.rz * off, dist)
end

---The pixel to click on: the planet's middle, or its edge towards the nearest other mark.
local function placeOn(map, planet, edge)
    local x, y = at(map, planet)
    if not edge then return x, y end
    local nearest, tx, ty = math.huge, x + 1, y
    for _, e in ipairs(beside(map, planet)) do
        local ex, ey = at(map, e)
        local d = apart(x, y, ex, ey)
        if d > 1 and d < nearest then nearest, tx, ty = d, ex, ey end
    end
    local d, r = apart(x, y, tx, ty), sizeOf(map, planet) * 0.85
    return x + (tx - x) / d * r, y + (ty - y) / d * r
end

local function nameOf(target)
    local e = target and target.entry
    return e and e.kind .. " " .. e.label or "nothing"
end

---Checks that the planet is in the middle of the view, with all the stations and fields beside it on the screen.
local function checkView(self, what)
    local map = self:map()
    local planet = planetOf(map)
    local x, y = at(map, planet)
    local off = apart(x, y, map.camera.w / 2, map.camera.h / 2)
    self:check(off < 2, "%s: it is in the middle (%.1f px off, %.0f px large)", what, off, sizeOf(map, planet))
    local all, seen = 0, 0
    for _, e in ipairs(beside(map, planet)) do
        local ex, ey = at(map, e)
        all = all + 1
        if ex and ex > 0 and ex < map.camera.w and ey > 0 and ey < map.camera.h then seen = seen + 1 end
    end
    self:check(seen == all, "%s: the view shows %d of the %d stations and fields round it", what, seen, all)
end

local steps = {}
local function add(step) steps[#steps + 1] = step end

---Waits for the view to settle, a flight to its end.
local function settle()
    local since = 0
    add(function(self, n)
        if self:map().camera:flying() then since = n end
        return n - since >= SETTLE_FRAMES
    end)
end

-- 1. A double click on the planet, from each distance.
add(function(self, n)
    if n == 1 then self:setMapMode(2) end
    if n < 10 then return end
    local map = self:map()
    local planet = planetOf(map)
    if not self:check(planet ~= nil, "the system has a planet") then return self:finish() end
    local stations, fields = 0, 0
    for _, e in ipairs(beside(map, planet)) do
        if e.kind == "station" then stations = stations + 1 else fields = fields + 1 end
    end
    if not self:check(stations > 0 and fields > 0, "with %d stations and %d ore fields beside it", stations, fields) then
        return self:finish()
    end
    return true
end)
for _, size in ipairs(SIZES) do
    for _, edge in ipairs({ false, true }) do
        local what = string.format("%d px, %s", size, edge and "edge" or "middle")
        add(function(self, n)
            local map = self:map()
            local planet = planetOf(map)
            if n == 1 then lookAt(map, planet, size) return end
            if n < 4 then return end
            -- The cursor keeps on the planet, wherever the view has it.
            if n <= 24 then
                local x, y = placeOn(map, planet, edge)
                cursor = { x = x, y = y }
            end
            if n == 10 and edge and size == 60 then shotOf(self, "before") end
            if n == 20 or n == 24 then tapped[Button.MouseLeft] = true end
            if n < 27 then return end
            local s = map.selected and map.selected.entry
            self:check(s ~= nil and s.entity.id == planet.entity.id and map.camera:flying(),
                "%s: a double click selects the planet and flies to it (%s)", what, nameOf(map.selected))
            cursor = { x = 5, y = 5 }
            return true
        end)
        settle()
        add(function(self)
            checkView(self, what)
            if edge and size == 60 then shotOf(self, "after") end
            return true
        end)
        add(function(_, n) return n > 3 end)
    end
end

-- Without its moon and ring, whose orbits reach farther, it is the stations and fields that are shown.
add(function(self)
    local map = self:map()
    local orbits = map.orbits
    map.orbits = {}
    map:flyTo({ entry = planetOf(map) })
    map.orbits = orbits
    return true
end)
settle()
add(function(self)
    checkView(self, "without a moon")
    return true
end)

-- 2. Stations and fields on their own marks.
for _, size in ipairs({ 14, 60 }) do
    for _, kind in ipairs({ "station", "field" }) do
        add(function(self, n)
            local map = self:map()
            local planet = planetOf(map)
            if n == 1 then
                lookAt(map, planet, size)
                self.target = nil
                return
            end
            if n < 4 then return end
            if n == 4 then
                -- The one clearest of the other marks.
                local most = 0
                for _, e in ipairs(beside(map, planet)) do
                    local x, y = at(map, e)
                    if e.kind == kind and free(map, x, y) then
                        local room = apart(x, y, at(map, planet)) - sizeOf(map, planet)
                        for _, o in ipairs(map.entries) do
                            if o ~= e and o.kind ~= "planet" then room = math.min(room, (apart(x, y, at(map, o)))) end
                        end
                        if room > most then most, self.target = room, e.entity.id end
                    end
                end
                if not self:check(self.target ~= nil, "%d px: a %s beside the planet to point at", size, kind) then return true end
            end
            if n <= 20 then
                for _, e in ipairs(map.entries) do
                    if e.entity.id == self.target then
                        local x, y = at(map, e)
                        cursor = { x = x, y = y }
                    end
                end
            end
            if n == 20 then tapped[Button.MouseLeft] = true end
            if n < 23 then return end
            local s = map.selected and map.selected.entry
            self:check(s ~= nil and s.entity.id == self.target, "%d px: a click on a %s's mark selects it (%s)", size, kind,
                nameOf(map.selected))
            return true
        end)
    end
end
-- A station in front of the planet, from where it is before the disc.
add(function(self, n)
    local map, cam = self:map(), self:map().camera
    local planet = planetOf(map)
    if n == 1 then
        self.target = nil
        for _, e in ipairs(beside(map, planet)) do
            if e.kind == "station" then self.target = e.entity.id break end
        end
    end
    local station
    for _, e in ipairs(map.entries) do
        if e.entity.id == self.target then station = e end
    end
    if n == 1 then
        local p, q = map.posOf(planet), map.posOf(station)
        local x, y, z = q.x - p.x, q.y - p.y, q.z - p.z
        cam.yaw = math.atan2(x, z) + 0.08
        cam.pitch = math.asin(y / math.sqrt(x * x + y * y + z * z)) + 0.05
        cam.yawTarget, cam.pitchTarget = cam.yaw, cam.pitch
        lookAt(map, planet, 60)
    end
    if n < 4 then return end
    local x, y = at(map, station)
    local px, py = at(map, planet)
    if n <= 20 then cursor = { x = x, y = y } end
    if n == 20 then
        self:check(apart(x, y, px, py) < sizeOf(map, planet) * 0.8, "a station stands before the planet's disc (%.0f px off its middle)",
            apart(x, y, px, py))
        tapped[Button.MouseLeft] = true
    elseif n == 23 then
        self:check(map.selected and map.selected.entry.entity.id == self.target, "a click on it selects it (%s)", nameOf(map.selected))
    elseif n > 23 and n <= 50 then
        -- The other side of the disc.
        local d = math.max(apart(x, y, px, py), 1)
        local r = sizeOf(map, planet) * 0.6
        cursor = { x = px - (x - px) / d * r, y = py - (y - py) / d * r }
        if n == 50 then tapped[Button.MouseLeft] = true end
    elseif n == 53 then
        self:check(map.selected and map.selected.entry.kind == "planet", "a click on the disc beside it selects the planet (%s)",
            nameOf(map.selected))
        return true
    end
end)

-- The moon behind the planet, from the other side of it.
add(function(self, n)
    local map, cam = self:map(), self:map().camera
    local planet, moon = planetOf(map), nil
    for _, e in ipairs(map.entries) do
        if e.kind == "moon" then moon = e end
    end
    if n == 1 then
        if not self:check(moon ~= nil, "the planet has a moon") then return true end
        local p, q = map.posOf(planet), map.posOf(moon)
        local x, y, z = p.x - q.x, p.y - q.y, p.z - q.z
        cam.yaw = math.atan2(x, z) + 0.02
        cam.pitch = math.asin(y / math.sqrt(x * x + y * y + z * z))
        cam.yawTarget, cam.pitchTarget = cam.yaw, cam.pitch
        lookAt(map, planet, 60)
        local mx, my, mz = map:toMap(p)
        cam:set(mx, my, mz, cam.dist)
    end
    if n < 4 then return end
    local x, y, depth = at(map, moon)
    local px, py, planetDepth = at(map, planet)
    if n <= 20 then cursor = { x = x, y = y } end
    if n == 20 then
        local on, surface = map:onBody(moon, cam:ray(x, y))
        self:check(on and not surface and (moon.shown or 1) > 0.2 and depth > planetDepth
            and apart(x, y, px, py) < sizeOf(map, planet) * 0.8,
            "the moon is small and behind the planet's disc (%.0f px off its middle)", apart(x, y, px, py))
        tapped[Button.MouseLeft] = true
    end
    if n < 23 then return end
    self:check(map.selected and map.selected.entry.kind == "planet", "a click there selects the planet, not the moon (%s)",
        nameOf(map.selected))
    return true
end)

-- 3. A box on the Command tab, from the planet's disc.
add(function(self, n)
    local map = self:map()
    local planet = planetOf(map)
    if n == 1 then
        GameMenu.show("command")
        return
    end
    if n == 5 then lookAt(map, planet, 250) end
    if n > 5 and n <= 20 then
        local x, y = placeOn(map, planet, false)
        cursor = { x = x, y = y }
    end
    if n == 20 then tapped[Button.MouseLeft], held = true, Button.MouseLeft end
    if n == 24 then cursor = { x = cursor.x + 60, y = cursor.y + 40 } end
    if n == 28 then
        self:check(map.box ~= nil and map.box.x2 - map.box.x == 60, "on the Command tab a box starts on the planet's disc")
        held = nil
    elseif n == 32 then
        self:check(map.box == nil and map.selected and map.selected.entry.kind == "planet",
            "and ends with the button, the planet selected (%s)", nameOf(map.selected))
        self:finish()
        return true
    end
end)

function MapPickTest:onInput(data)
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

return MapPickTest
