--[[
RadioCallsTest: checks the radio calls of ships and stations near the player's
ship (RadioSystem, RadioVoice). A bare world of crewed ships, with the clock
moved by the test; what happens to them is reported as the game reports it.

- A fight near: a freighter that is hit calls for help, a warship that is hit
  or breaks off says so, each named by its sender; the ship that hits the
  player speaks. A marauders' base and their unarmed ship call their own instead
  of whoever is in range. The same fight out of range is silent.
- A docking: the ship asks, the station answers it a moment later; the player's
  own ship is answered without having spoken.
- A busy station's traffic, and all calls together, stay within their limits a
  minute; no words come back within the last few calls; traffic keeps quiet in a
  fight.
- 1500 ships hit at once keep the queue at its size.
- The same events give the same words; a line names only what the call has.

Logs "RadioCallsTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local RadioLines = require('Config.Gen.Radio.RadioLines')
local NameComponent = require('Modules.Core.Components.NameComponent')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Docking = require('Modules.Docking.Components')
local Factions = require('Modules.Factions.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local Radio = require('Modules.Comms').Radio
local DamageEvents = require('Shared.Helpers.DamageEvents')
local SimClock = require('Shared.Helpers.SimClock')
local WorldEvents = require('Shared.Helpers.WorldEvents')

---@class RadioCallsTest: Application
local RadioCallsTest = Subclass("RadioCallsTest", Application)

local STEP = 0.25

function RadioCallsTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("RadioCallsTest: FAILED: " .. what, ...)
    end
end

---A named thing `km` from the origin.
local function thing(name, km)
    local entity = Entity.Create(name)
    if not entity:get(NameComponent) then entity:add(NameComponent(name)) end
    entity:get(NameComponent):setName(name)
    local transform = entity:get(PhysicsComponents.Transform) or entity:add(PhysicsComponents.Transform())
    transform:setPos(Position(ScaleConfig:toGameUnits(km * 1000, "starSystem"), 0, 0))
    return entity
end

function RadioCallsTest:ship(name, km, faction)
    local ship = thing(name, km)
    ship:add(ConstructComponents.ShipData())
    PeopleManager:man(ship, { roles = { "Captain" }, rng = self.rng })
    if faction then ship:add(Factions.FactionMembership(faction.id)) end
    return ship
end

function RadioCallsTest:warship(name, km, faction)
    local ship = self:ship(name, km, faction)
    ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, {}, nil))
    return ship
end

local function station(name, km)
    local entity = thing(name, km)
    entity:add(Docking.DockingPorts())
    return entity
end

---Lets `seconds` pass for the radio.
local function pass(seconds)
    local step = { deltaTime = function() return STEP end }
    for _ = 1, math.floor(seconds / STEP + 0.5) do
        SimClock.time = SimClock.time + STEP
        Radio:onPostSim(step)
    end
end

---The calls since the radio was last cleared, as "sender/kind".
local function said()
    local list = {}
    for i, call in ipairs(Radio.calls) do list[i] = call.name .. "/" .. call.kind end
    return table.concat(list, " ")
end

local function hit(victim, attacker) DamageEvents:report(victim.id, attacker, 10) end

function RadioCallsTest:checkFight()
    local freighter, guard = self:ship("Mule", 10), self:warship("Lancer", 12)
    local raider = self:warship("Reaver", 11, self.marauders)
    Radio:clear()
    hit(freighter, raider)
    pass(1)
    self:check(said() == "Mule/attacked", "a freighter that is hit calls for help: %s", said())
    hit(freighter, raider)
    pass(6)
    hit(freighter, raider)
    pass(1)
    self:check(said() == "Mule/attacked", "once, not with every hit: %s", said())
    hit(guard, raider)
    pass(1)
    self:check(said() == "Mule/attacked Lancer/engaged", "a warship that is hit tells of the fight: %s", said())
    pass(50)
    WorldEvents:report("Retreating", { ship = guard, from = raider })
    pass(1)
    self:check(said():match("Lancer/retreating$") ~= nil, "a warship that breaks off says so: %s", said())
    hit(self.player, raider)
    pass(1)
    self:check(said():match("Reaver/threat$") ~= nil, "the ship that hits the player speaks: %s", said())
    for _, call in ipairs(Radio.calls) do
        self:check(#call.text > 0 and not call.text:find("[{}]") and not call.text:find("%l%. %l"),
            "a line's words: '%s'", call.text)
        Log.Info("RadioCallsTest: %s: %s", call.name, call.text)
    end

    local den, fence = station("Den", 18), self:ship("Magpie", 14, self.marauders)
    den:add(Factions.FactionMembership(self.marauders.id))
    Radio:clear()
    hit(den, guard)
    pass(6)
    hit(fence, guard)
    pass(6)
    self:check(said() == "Den/pirateHit Magpie/pirateHit", "marauders that are hit call their own: %s", said())
    for _, call in ipairs(Radio.calls) do
        self:check(call.channel ~= "distress", "nobody else is asked for help: '%s'", call.text)
        Log.Info("RadioCallsTest: %s: %s", call.name, call.text)
    end

    Radio:clear()
    local far, away = self:warship("Far Lancer", 40), self:ship("Far Mule", 40 * 1000 * 1000)
    hit(far, raider)
    hit(away, raider)
    WorldEvents:report("Retreating", { ship = far, from = raider })
    pass(5)
    self:check(said() == "", "a fight out of range is silent: %s", said())
end

function RadioCallsTest:checkDocking()
    local port, ship = station("Highport", 20), self:ship("Mule 2", 15)
    Radio:clear()
    WorldEvents:report("DockRequested", { ship = ship, station = port, waits = false })
    pass(1)
    self:check(said() == "Mule 2/dockRequest", "a ship asks for a berth: %s", said())
    pass(5)
    self:check(said() == "Mule 2/dockRequest Highport/dockCleared", "the station answers it: %s", said())
    self:check(Radio.calls[2] and Radio.calls[2].text:find("Mule 2", 1, true) ~= nil, "by its name")
    Radio:clear()
    WorldEvents:report("DockRequested", { ship = self.player, station = port, waits = true })
    pass(5)
    self:check(said() == "Highport/dockWait", "the player's ship is answered: %s", said())
    self.player:get(NameComponent):setName(nil)
    Radio:clear()
    WorldEvents:report("DockRequested", { ship = self.player, station = port, waits = false })
    pass(5)
    local answer = Radio.calls[1] and Radio.calls[1].text or ""
    self:check(answer:find("^Copy%. ") ~= nil, "and without a name: '%s'", answer)
    self.player:get(NameComponent):setName("Player")
end

---The most calls in any minute that `pick` takes.
local function mostInAMinute(calls, pick)
    local most = 0
    for i, first in ipairs(calls) do
        local n = 0
        for j = i, #calls do
            if calls[j].at - first.at < 60 and pick(calls[j]) then n = n + 1 end
        end
        most = math.max(most, n)
    end
    return most
end

---Ten minutes of ships docking at a station and, with `fights`, ships being hit; the calls made, and the words.
function RadioCallsTest:busy(fights)
    local config, all, last = Config.game.radio, {}, 0
    Radio:clear()
    for i = 1, 300 do
        local ship = self.fleet[i % #self.fleet + 1]
        WorldEvents:report("DockRequested", { ship = ship, station = self.port, waits = i % 3 == 0 })
        if fights then hit(self.fleet[(i * 7) % #self.fleet + 1], self.raider) end
        pass(2)
        for _, call in ipairs(Radio.calls) do
            if call.id > last then all[#all + 1], last = call, call.id end
        end
        if #Radio.queue > config.maxQueue then self.overfull = true end
    end
    return all
end

function RadioCallsTest:checkLimits()
    local config = Config.game.radio
    self.port, self.raider, self.fleet = station("Busy Port", 20), self:warship("Reaver 2", 5, self.marauders), {}
    for i = 1, 60 do self.fleet[i] = self:ship("Hauler " .. i, 5 + i / 10) end

    local traffic = self:busy(false)
    local most = mostInAMinute(traffic, function() return true end)
    self:check(#traffic >= 20 and most <= config.stationPerMinute,
        "a station's traffic: %d calls in ten minutes, at most %d a minute", #traffic, most)

    local calls = self:busy(true)
    most = mostInAMinute(calls, function() return true end)
    self:check(#calls >= 60 and most <= config.perMinute + config.burst,
        "a fight at the station: %d calls in ten minutes, at most %d a minute", #calls, most)
    local during = mostInAMinute(calls, function(call) return call.priority < 2 end)
    self:check(during <= 2, "traffic keeps quiet in a fight: %d calls", during)
    self:check(not self.overfull, "the queue keeps its size")

    local repeats, seen = 0, {}
    for i, call in ipairs(traffic) do
        local line = call.text:gsub("Hauler %d+", "")
        if seen[line] and i - seen[line] < 4 then repeats = repeats + 1 end
        seen[line] = i
    end
    self:check(repeats == 0, "the same line within four calls: %d times", repeats)

    -- The ids count on, so the same fleet and the same events are what gives the same words.
    local again, same = self:busy(true), true
    for i, call in ipairs(calls) do same = same and again[i] ~= nil and again[i].text == call.text end
    self:check(same and #again == #calls, "the same events give the same words")
end

function RadioCallsTest:checkMany()
    local ships = {}
    for i = 1, 1500 do ships[i] = self:ship("Ship " .. i, 1 + i / 100) end
    Radio:clear()
    local longest = 0
    for second = 1, 20 do
        for i = 1, #ships do hit(ships[i], self.raider) end
        longest = math.max(longest, #Radio.queue)
        pass(1)
        if second == 10 then self:check(#Radio.calls > 0, "someone of 1500 speaks") end
    end
    self:check(longest <= Config.game.radio.maxQueue, "1500 ships hit at once: %d wait", longest)
    self:check(#Radio.calls <= Config.game.radio.burst + 5, "and %d speak in 20 s", #Radio.calls)
end

function RadioCallsTest:checkLines()
    for kind, def in pairs(RadioLines) do
        local plain = true
        for _, part in ipairs(def.parts) do
            local fits = false
            for _, entry in ipairs(part) do
                local text = type(entry) == "table" and entry[1] or entry
                local own = type(entry) == "table" and (entry.manner or entry.faction)
                local open = text:gsub("{(%w+)}", function(name) return def.given and def.given[name] and "" or nil end)
                fits = fits or not own and (not open:find("{") or kind:find("^dock") ~= nil or kind == "departure")
            end
            plain = plain and fits
        end
        self:check(plain, "%s: anyone can say something in each part", kind)
        self:check(def.channel == "distress" or def.channel == "hail" or Config.game.radio.rangeM[def.channel] ~= nil,
            "%s: its channel has a range", kind)
    end
end

function RadioCallsTest:onInit()
    self.passed, self.failed = 0, 0
    Registry:clear()
    WorldEvents.checking = true
    self.rng = RNG.Create(11)
    self.marauders = FactionManager:create({ type = Enums.FactionType.Marauders, name = "the Reavers", seed = 3 })
    self.player = self:ship("Player's ship", 0)
    PlayerManager:begin(self.player, { credits = 0, holdCapacity = 10 })
    self:checkLines()
    self:checkFight()
    self:checkDocking()
    self:checkLimits()
    self:checkMany()
    Log.Info("RadioCallsTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("RadioCallsTest failed") end
    self:quit()
end

return RadioCallsTest
