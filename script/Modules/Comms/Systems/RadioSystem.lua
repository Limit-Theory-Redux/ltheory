local Registry            = require("Core.ECS.Registry")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local RadioLines          = require("Config.Gen.Radio.RadioLines")
local DiscoveryThings     = require("Modules.Discovery.Managers.DiscoveryThings")
local Construction        = require("Modules.Construction.Components")
local Docking             = require("Modules.Docking.Components")
local Factions            = require("Modules.Factions.Components")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local PeopleManager       = require("Modules.People.Managers.PeopleManager")
local PlayerManager       = require("Modules.Player.Managers.PlayerManager")
local PlayerStance        = require("Modules.Player.Managers.PlayerStance")
local RadioVoice          = require("Modules.Comms.Managers.RadioVoice")
local DamageEvents        = require("Shared.Helpers.DamageEvents")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local SimClock            = require("Shared.Helpers.SimClock")
local WorldEvents         = require("Shared.Helpers.WorldEvents")

---The radio: what ships and stations near the player's ship say about what happens to them. Every call
---comes from a real event (a berth asked for, a hit, a retreat) and from the ship or station it happened to.
---
---An event `ask`s for a call. One out of the player's reach (its channel's `rangeM`) is dropped at once;
---the others wait in a short queue. Every `tickS` the most urgent may be spoken, held to so many a minute
---(`perMinute`, `burst`), a sender (`senderS`) and a station's traffic (`stationPerMinute`); one that waits
---longer than `staleS` is dropped. The last call a minute has room for is kept for fights, and while there
---is one, traffic keeps quiet. Settings: `Config.game.radio`.
---
---The last `keep` calls are in `calls`, newest last. They are not saved.
---
---The cost does not grow with the ships there are: an event costs one distance, a tick walks the queue.
---
---Design: doc/script/radio.md
---@class RadioSystem
---@overload fun(self: RadioSystem): RadioSystem class internal
---@overload fun(): RadioSystem class external
local RadioSystem = Class("RadioSystem", function(self)
    self.config = Config.game.radio
    self:clear()
    self:registerEvents()
end)

---@class RadioCall A call that was spoken
---@field id integer Counts up
---@field kind string A `RadioLines` kind
---@field channel RadioChannel
---@field priority integer
---@field sender Entity
---@field name string The sender's name
---@field text string
---@field at number When (`SimClock`)
---@field stance Stance The sender's, to the player
---@field distance number How far away the sender was, game units

---@class RadioRequest A call that waits to be spoken
---@field kind string
---@field sender Entity
---@field other Entity|nil Whom it is to or about
---@field station Entity|nil The station whose traffic it belongs to
---@field from number When it may be spoken (`SimClock`)
---@field name string|nil What the sender calls itself, when that is not its name (`LureSystem`)
---@field stance Stance|nil What it passes for, when that is not how it stands to the player
---@field names table<string, string>|nil More that its line can name (`RadioVoice.line`)
---@field onSpoken fun()|nil Called once it was

-- Seconds a station takes to answer, and after which what is remembered of senders is looked through.
local ANSWER_S, PRUNE_S = 2.5, 60
-- A minute's traffic of a station must have room for the question and its answer.
local EXCHANGE = 2

function RadioSystem:registerEvents()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    WorldEvents:subscribe("DockRequested", function(e) self:onDockRequested(e) end)
    WorldEvents:subscribe("Undocked", function(e)
        if e.station then self:ask { kind = "departure", sender = e.ship, other = e.station, station = e.station } end
    end)
    WorldEvents:subscribe("Retreating", function(e)
        self:ask { kind = "retreating", sender = e.ship, other = e.from }
    end)
    WorldEvents:subscribe("RaidBegun", function(e)
        self:ask { kind = e.ship:get(Construction.Depot) and "depotRaided" or "raided", sender = e.ship, other = e.by }
    end)
    WorldEvents:subscribe("RaidEnded", function(e) self:onRaidEnded(e) end)
    WorldEvents:subscribe("StationRaidBegun", function(e)
        self:ask { kind = "stationRaided", sender = e.station, other = e.by }
    end)
    WorldEvents:subscribe("StationRaidEnded", function(e)
        if e.by then
            self:ask { kind = "saved", sender = e.station, other = e.by }
        elseif e.outcome == "robbed" then
            self:ask { kind = "stationRobbed", sender = e.station }
        end
    end)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end

---Forgets every call, for a new world.
function RadioSystem:clear()
    ---@type RadioCall[]
    self.calls = {}
    ---@type RadioRequest[]
    self.queue = {}
    self.count = 0
    ---@type table<integer, { at: number, priority: integer }> Sender id -> its last call
    self.lastOf = {}
    ---@type table<integer, number[]> Station id -> when its traffic spoke in the last minute
    self.trafficAt = {}
    ---@type table<integer, number> Ship id -> from when a hit on it is looked at again
    self.hitAgainAt = {}
    ---@type table<string, integer> An entry of `RadioLines` -> the call it was last said in
    self.said = {}
    self.tokens, self.untilTick = self.config.burst, 0
    self.quietUntil, self.pruneAt, self.reachAt = 0, 0, nil
end

-- Who hears whom ------------------------------------------------------------------------------------

---How far calls on a channel are heard, in game units.
---@param channel RadioChannel
---@return number
function RadioSystem:range(channel)
    if channel == "hail" then return math.huge end
    local rangeM = self.config.rangeM[channel]
    if rangeM then return UniverseScaleConfig:toGameUnits(rangeM, "starSystem") end
    -- A distress call carries a share of the system, whose size is looked at once a minute, and never less
    -- far than a station's traffic.
    local now = SimClock:now()
    if not self.reachAt or now - self.reachAt >= PRUNE_S then
        self.reachAt = now
        self.distressRange = math.max(self:range("traffic"), self.config.distressReach * DiscoveryThings.reach())
    end
    return self.distressRange
end

---Whether the player's ship hears `sender` on `channel`.
---@param sender Entity
---@param channel RadioChannel
---@return boolean
function RadioSystem:hears(sender, channel)
    local ship = PlayerManager:getShip()
    if not ship or not Registry:hasEntity(ship) or not Registry:hasEntity(sender) or sender.id == ship.id then
        return false
    end
    local a, b, range = EntityPosition.Get(ship), EntityPosition.Get(sender), self:range(channel)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return dx * dx + dy * dy + dz * dz <= range * range
end

---Whether someone aboard can speak: a ship's commander, or a station's control.
---@param sender Entity
---@return boolean
local function manned(sender)
    return PeopleManager:commanderOf(sender) ~= nil or sender:get(Docking.DockingPorts) ~= nil
end

-- What happens --------------------------------------------------------------------------------------

---A ship asks for a berth, and the station answers it. The player's own ship asks without words.
---@param e { ship: Entity, station: Entity, waits: boolean }
function RadioSystem:onDockRequested(e)
    local answer = { kind = e.waits and "dockWait" or "dockCleared", sender = e.station, other = e.ship,
        station = e.station }
    local function answered()
        answer.from = SimClock:now() + ANSWER_S
        self:ask(answer)
    end
    local ship = PlayerManager:getShip()
    if ship and ship.id == e.ship.id then return answered() end
    self:ask { kind = "dockRequest", sender = e.ship, other = e.station, station = e.station, onSpoken = answered }
end

---A ship, or a building depot, that was saved thanks whoever did it; one that was robbed says so.
---@param e { ship: Entity, outcome: RaidOutcome, by: Entity|nil }
function RadioSystem:onRaidEnded(e)
    if e.by then
        self:ask { kind = "saved", sender = e.ship, other = e.by }
    elseif e.outcome == "robbed" then
        self:ask { kind = e.ship:get(Construction.Depot) and "depotRobbed" or "robbed", sender = e.ship }
    end
end

---What a ship or station that is hit calls: a warship tells of the fight, a marauders' base or other ship of
---theirs calls its own, and any other calls for help.
---@param victim Entity
---@return string kind
local function hitCall(victim)
    if victim:get(Factions.CombatAgent) then return "engaged" end
    return FactionManager:isMarauders(FactionManager:factionOf(victim)) and "pirateHit" or "attacked"
end

---The first hit on a ship or station makes it speak (`hitCall`). One on the player's ship makes the hostile
---captain who fired it speak.
---@param victim Entity
---@param attacker Entity|nil
function RadioSystem:onHit(victim, attacker)
    local now = SimClock:now()
    if now < (self.hitAgainAt[victim.id] or 0) then return end
    self.hitAgainAt[victim.id] = now + self.config.hitLookS
    local ship = DamageEvents:rootOf(victim)
    local flown = PlayerManager:getShip()
    if not ship or not flown then return end
    if ship.id == flown.id then
        self.quietUntil = now + self.config.fightQuietS
        if attacker and PlayerStance.of(attacker, flown) == "hostile" then
            self:ask { kind = "threat", sender = attacker }
        end
    elseif attacker and attacker.id ~= ship.id then
        self:ask { kind = hitCall(ship), sender = ship, other = attacker }
    end
end

-- Speaking ------------------------------------------------------------------------------------------

---Whether a sender may speak again: `senderS` after its last call, or at once for something more urgent.
---A station's control speaks as often as its traffic may.
---@param request RadioRequest
---@param priority integer
---@param now number
---@return boolean
function RadioSystem:mayTalk(request, priority, now)
    if request.station and request.station.id == request.sender.id then return true end
    local last = self.lastOf[request.sender.id]
    return not last or priority > last.priority or now - last.at >= self.config.senderS
end

---The calls a station's traffic made in the last minute.
---@param station Entity
---@param now number
---@return number[] times
function RadioSystem:trafficOf(station, now)
    local times = self.trafficAt[station.id] or {}
    while times[1] and now - times[1] >= 60 do table.remove(times, 1) end
    self.trafficAt[station.id] = times
    return times
end

---Asks for a call: it waits for its turn if the player can hear it. Of a full queue the least urgent,
---oldest one goes.
---@param request RadioRequest
---@return boolean waits
function RadioSystem:ask(request)
    local def, now = RadioLines[request.kind], SimClock:now()
    if not self:hears(request.sender, def.channel) or not manned(request.sender) then return false end
    if not self:mayTalk(request, def.priority, now) then return false end
    for _, other in ipairs(self.queue) do
        if other.sender.id == request.sender.id and other.kind == request.kind and other.other == request.other then
            return false
        end
    end
    request.from = request.from or now
    local queue = self.queue
    if #queue >= self.config.maxQueue then
        local least = 1
        for i = 2, #queue do
            if RadioLines[queue[i].kind].priority < RadioLines[queue[least].kind].priority then least = i end
        end
        if RadioLines[queue[least].kind].priority > def.priority then return false end
        table.remove(queue, least)
    end
    queue[#queue + 1] = request
    return true
end

---Whether a waiting call may be spoken now.
---@param request RadioRequest
---@param now number
---@return boolean
function RadioSystem:due(request, now)
    local def = RadioLines[request.kind]
    if now < request.from or def.calm and now < self.quietUntil then return false end
    if def.priority < 2 then
        if now < self.quietUntil or self.tokens < 2 then return false end
        if request.station then
            local room = self.config.stationPerMinute - #self:trafficOf(request.station, now)
            if room < (request.onSpoken and EXCHANGE or 1) then return false end
        end
    end
    return self:mayTalk(request, def.priority, now)
end

---Speaks a call: words it and keeps it.
---@param request RadioRequest
---@param now number
function RadioSystem:speak(request, now)
    local def, sender, ship = RadioLines[request.kind], request.sender, PlayerManager:getShip()
    self.tokens, self.count = self.tokens - 1, self.count + 1
    local other = request.other and Registry:alive(request.other.id) or nil
    local rng = RNG.Create(sender.id * 7919 + self.count)
    local text, used = RadioVoice.line(request.kind, sender, other, rng, self.said, request.names)
    for _, entry in ipairs(used) do self.said[entry] = self.count end
    for entry, at in pairs(self.said) do
        if self.count - at >= self.config.noRepeat then self.said[entry] = nil end
    end
    self.lastOf[sender.id] = { at = now, priority = def.priority }
    if request.station then
        local times = self:trafficOf(request.station, now)
        times[#times + 1] = now
    end
    if def.priority >= 2 then self.quietUntil = now + self.config.fightQuietS end
    local calls = self.calls
    calls[#calls + 1] = {
        id = self.count, kind = request.kind, channel = def.channel, priority = def.priority, sender = sender,
        name = request.name or RadioVoice.nameOf(sender) or "Unknown", text = text, at = now,
        stance = request.stance or PlayerStance.of(sender, ship),
        distance = EntityPosition.Get(ship):distance(EntityPosition.Get(sender)),
    }
    if #calls > self.config.keep then table.remove(calls, 1) end
    if request.onSpoken then request.onSpoken() end
end

---Drops the calls that waited too long or can't be heard any more, and speaks the most urgent of the rest.
---@param now number
function RadioSystem:tick(now)
    local best
    for i = #self.queue, 1, -1 do
        local request = self.queue[i]
        local def = RadioLines[request.kind]
        if now - request.from > (def.staleS or self.config.staleS) or not self:hears(request.sender, def.channel) then
            table.remove(self.queue, i)
        elseif self:due(request, now) and (not best or def.priority >= RadioLines[best.kind].priority) then
            best = request
        end
    end
    if not best or self.tokens < 1 then return end
    for i, request in ipairs(self.queue) do
        if request == best then
            table.remove(self.queue, i)
            break
        end
    end
    self:speak(best, now)
end

---Forgets the senders, stations and hits that no longer hold anything back.
---@param now number
function RadioSystem:prune(now)
    self.pruneAt = now + PRUNE_S
    for id, last in pairs(self.lastOf) do
        if now - last.at >= self.config.senderS then self.lastOf[id] = nil end
    end
    for id, times in pairs(self.trafficAt) do
        if #times == 0 or now - times[#times] >= 60 then self.trafficAt[id] = nil end
    end
    for id, at in pairs(self.hitAgainAt) do
        if now >= at then self.hitAgainAt[id] = nil end
    end
end

---@param e EventData
function RadioSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.tokens = math.min(self.config.burst, self.tokens + dt * self.config.perMinute / 60)
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.config.tickS
    local now = SimClock:now()
    if now >= self.pruneAt then self:prune(now) end
    if #self.queue > 0 then self:tick(now) end
end

return RadioSystem()
