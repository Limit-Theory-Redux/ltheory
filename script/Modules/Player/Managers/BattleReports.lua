local Registry = require("Core.ECS.Registry")
local NameComponent = require("Modules.Core.Components.NameComponent")
local BattleSystem = require("Modules.Factions.Systems.BattleSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerStance = require("Modules.Player.Managers.PlayerStance")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local SimClock = require("Shared.Helpers.SimClock")

-- Design: doc/script/battles.md

---What the player knows of the battles (`BattleSystem`), which is what the maps show: only what someone
---could have told them.
---
---| How | What |
---|---|---|
---| a ship of theirs fights in it, or their sensor identifies most of it | the strengths, live ("seen") |
---| their sensor makes out what most of its ships are | a guess, live ("sensed") |
---| a ship or station near it that isn't their enemy tells of it | a guess and its age ("reported") |
---
---A battle nobody told of has no report. A report stays when nobody tells more, and is forgotten after
---`forgetS`: the battle may long be over.
---@class BattleReports
---@overload fun(self: BattleReports): BattleReports class internal
---@overload fun(): BattleReports class external
local BattleReports = Class("BattleReports", function(self)
    self.config = Config.game.battles
    self.witnessRange = ScaleConfig:toGameUnits(self.config.witnessM, "starSystem")
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end)

---@alias BattleSource "seen"|"sensed"|"reported"

---@class BattleReportSide
---@field name string
---@field faction Entity|nil
---@field stance Stance
---@field low number Its strength is at least this
---@field high number And at most this
---@field ships integer|nil How many ships it has; nil for a guess
---@field arriving number|nil The strength on its way; nil for a guess
---@field lost integer|nil Ships it lost; nil for a guess
---@field own integer The player's ships on it

---@class BattleReport
---@field id integer The battle's
---@field at number When it was told, sim seconds
---@field source BattleSource
---@field by string|nil Who told of it
---@field x number
---@field y number
---@field z number
---@field radius number
---@field place string|nil What it is near
---@field since number
---@field sides BattleReportSide[] The two main sides first
---@field balance number The first side's part of the balance
---@field change number
---@field standing integer `CombatPower.standing`, for the first side
---@field track { at: number, balance: number }[] The balance each time it was told
---@field members table<integer, string> What the ships the player saw in it are, by id

---One kind of ship on a side of a battle.
---@class BattleKind
---@field name string
---@field own boolean Whether it is the ship the player flies, not a kind
---@field count integer
---@field lost integer
---@field hull number What is left of their hulls and armor
---@field full number And at most
---@field strength number

---What the player makes out of one side of a battle.
---@class BattleSideDetail
---@field hull number|nil What is left of its hulls and armor, 0 to 1; nil when it is only sensed
---@field shield number|nil And of its shields; nil without any
---@field rate number|nil Damage a second its weapons deal when every shot hits
---@field kinds BattleKind[] Strongest first
---@field own Entity[] The player's ships on it
---@field unknown integer Ships nobody could make out

-- The most points of a battle's balance a report keeps.
local TRACK_MOST = 120

---Forgets every report, for a new world.
function BattleReports:clear()
    ---@type table<integer, BattleReport> By battle
    self.reports = {}
    self.version = -1
end

---The reports the player has, the newest battle first.
---@return BattleReport[]
function BattleReports:list()
    local list = {}
    for _, report in pairs(self.reports) do list[#list + 1] = report end
    table.sort(list, function(a, b) return a.id > b.id end)
    return list
end

---How old a report is, seconds.
---@param report BattleReport
---@return number
function BattleReports:age(report) return math.max(0, SimClock:now() - report.at) end

---How much a report still counts for, 1 fresh to 0 forgotten.
---@param report BattleReport
---@return number
function BattleReports:freshness(report)
    return math.max(0, 1 - self:age(report) / self.config.forgetS)
end

---The enemy ship of a battle the player's ships can be sent after: the one nearest its middle, on the
---side that is hostile to them; nil while the player sees none.
---@param report BattleReport
---@return Entity|nil
function BattleReports:enemyIn(report)
    local battle = report.source ~= "reported" and BattleSystem:getBattle(report.id)
    if not battle then return nil end
    local best, near = nil, math.huge
    for i, side in ipairs(battle.sides) do
        if report.sides[i] and report.sides[i].stance == "hostile" then
            for _, ship in ipairs(side.ships) do
                local d2 = (ship.x - battle.x) ^ 2 + (ship.y - battle.y) ^ 2 + (ship.z - battle.z) ^ 2
                if d2 < near and Registry:alive(ship.id) then best, near = ship.entity, d2 end
            end
        end
    end
    return best
end

---The tier the player's sensor reads each thing at now, by entity.
---@return table<integer, integer>
function BattleReports.tiersNow()
    local tiers, ship = {}, PlayerManager:getShip()
    local Sensor = require("Modules.Sensors.Components").Sensor
    local sensor = ship and Registry:alive(ship.id) and ship:get(Sensor)
    if not sensor then return tiers end
    local readings = sensor:getReadings()
    for _, view in ipairs(sensor:getObjects() or {}) do
        local reading = readings[view]
        if view.entity and reading then tiers[view.entity.id] = reading.tier end
    end
    return tiers
end

---How the player sees a battle themselves, or nil.
---@param battle Battle
---@param tiers table<integer, integer>
---@return BattleSource|nil
function BattleReports:sourceOf(battle, tiers)
    local total, identified, classed = 0, 0, 0
    for _, side in ipairs(battle.sides) do
        for _, ship in ipairs(side.ships) do
            if Reputation:isPlayers(ship.entity) then return "seen" end
            local tier = tiers[ship.id] or 0
            total = total + ship.strength
            if tier >= 3 then identified = identified + ship.strength end
            if tier >= 2 then classed = classed + ship.strength end
        end
    end
    if total <= 0 then return nil end
    if identified >= total * self.config.seenShare then return "seen" end
    if classed >= total * self.config.seenShare then return "sensed" end
    return nil
end

---Someone near a battle who would tell the player of it, the nearest first: a station, else a ship in it, else
---a ship nearby.
---@param battle Battle
---@return Entity|nil
function BattleReports:witnessOf(battle)
    local ship = PlayerManager:getShip()
    if not ship or not Registry:alive(ship.id) then return nil end
    local best, bestAt = nil, math.huge
    local function consider(entity, at)
        local faction = FactionManager:factionOf(entity)
        if not at or (faction and FactionManager:isMarauders(faction)) then return end
        local d = math.sqrt((at.x - battle.x) ^ 2 + (at.y - battle.y) ^ 2 + (at.z - battle.z) ^ 2)
        if d > self.witnessRange + battle.radius or d >= bestAt then return end
        if PlayerStance.of(entity, ship) ~= "hostile" then best, bestAt = entity, d end
    end
    local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
    ---@param records { entity: Entity }[]
    local function considerAll(records)
        for _, record in ipairs(records) do
            local body = Registry:alive(record.entity) and record.entity:get(PhysicsComponents.RigidBody)
            body = body and body:getRigidBody()
            if body and not Reputation:isPlayers(record.entity) then consider(record.entity, body:getPos()) end
        end
    end
    considerAll(SpawnerSystem:getStations())
    if best then return best end
    for _, side in ipairs(battle.sides) do
        for _, member in ipairs(side.ships) do
            if Registry:alive(member.id) then consider(member.entity, member) end
        end
    end
    if not best then considerAll(SpawnerSystem:getAgents()) end
    return best
end

---@param entity Entity|nil
---@return string|nil
local function nameOf(entity)
    local name = entity and entity:get(NameComponent)
    return name and name:getOwnName() or nil
end

---The named station, planet or moon nearest a battle.
---@param battle Battle
---@return string|nil
local function placeOf(battle)
    local best, near = nil, math.huge
    local function consider(entity)
        local name = nameOf(entity)
        if not name then return end
        local p = EntityPosition.Get(entity)
        local d2 = (p.x - battle.x) ^ 2 + (p.y - battle.y) ^ 2 + (p.z - battle.z) ^ 2
        if d2 < near then best, near = name, d2 end
    end
    local Celestial = require("Modules.CelestialObjects.Components")
    for entity in Registry:view(require("Modules.Constructs.Components").SpaceStation) do consider(entity) end
    for entity in Registry:view(Celestial.Planet) do consider(entity) end
    for entity in Registry:view(Celestial.Moon) do consider(entity) end
    return best
end

---Rounded to two figures, as one says a guess.
---@param n number
---@return number
local function rough(n)
    if n <= 0 then return 0 end
    local step = 10 ^ math.max(0, math.floor(math.log(n) / math.log(10)) - 1)
    return math.max(1, math.floor(n / step + 0.5) * step)
end

---What a battle's guesses are off by: the same for as long as it lasts, another for each side.
---@param id integer
---@param side integer
---@return number -1 to 1
local function offBy(id, side)
    local x = math.sin(id * 12.9898 + side * 78.233) * 43758.5453
    return (x - math.floor(x)) * 2 - 1
end

---A strength as someone who can't make it all out would put it: between two rounded numbers.
---@param strength number
---@param id integer What the guess is about, and `side`: the same guess every time
---@param side integer
---@return number low, number high
function BattleReports.guessOf(strength, id, side)
    local guess = Config.game.battles.guess
    local middle = strength * (1 + offBy(id, side) * guess * 0.5)
    return rough(middle * (1 - guess)), rough(middle * (1 + guess))
end

---@param side BattleSide
---@return string
local function sideName(side)
    if side.team == "player" then return "You" end
    local name = nameOf(side.faction)
    if not name then return "Unknown ships" end
    local others = -1
    for _ in pairs(side.teams) do others = others + 1 end
    return (name:gsub("^the ", "")) .. (others > 0 and " and allies" or "")
end

---@param side BattleSide
---@param ship Entity
---@return Stance
local function stanceOf(side, ship)
    if side.teams.player then return "own" end
    local first = side.ships[1]
    for _, member in ipairs(side.ships) do
        if member.team == side.team then
            first = member
            break
        end
    end
    return first and Registry:alive(first.id) and PlayerStance.of(first.entity, ship) or "neutral"
end

---@param battle Battle
---@param source BattleSource
---@param by string|nil
---@param now number
---@return BattleReport
function BattleReports:write(battle, source, by, now)
    local ship = PlayerManager:getShip()
    local exact = source == "seen"
    local sides = {}
    for i, side in ipairs(battle.sides) do
        local own = 0
        for _, member in ipairs(side.ships) do
            if Reputation:isPlayers(member.entity) then own = own + 1 end
        end
        local low, high = side.strength, side.strength
        if not exact then low, high = self.guessOf(side.strength, battle.id, i) end
        sides[i] = { name = sideName(side), faction = side.faction, stance = stanceOf(side, ship), low = low,
            high = high, own = own, ships = exact and #side.ships or nil,
            arriving = exact and side.arrivingStrength or nil, lost = exact and side.lost or nil }
    end
    local before = self.reports[battle.id]
    -- How the balance went, as far as the player heard of it.
    local track = before and before.track or {}
    track[#track + 1] = { at = now, balance = battle.balance }
    if #track > TRACK_MOST then
        -- Half as many tell a long battle as well: every other one goes, not the first or the last.
        for i = math.floor((#track - 1) / 2), 1, -1 do table.remove(track, i * 2) end
    end
    return { id = battle.id, at = now, source = source, by = by, x = battle.x, y = battle.y, z = battle.z,
        radius = battle.radius, place = before and before.place or placeOf(battle), since = battle.since, sides = sides,
        balance = battle.balance, change = battle.change, standing = battle.standing, track = track,
        members = before and before.members or {} }
end

-- What the ship the player flies is called among the kinds of a battle.
local FLOWN = "Your ship"

---What each ship in the system is, in words, by id.
---@return table<integer, string>
local function shipKinds()
    local ShipKinds, kinds = require("Shared.Definitions.ShipKindDefs"), {}
    for _, record in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        kinds[record.entity.id] = ShipKinds[record.kind] and ShipKinds[record.kind].name
    end
    for drone in Registry:view(ConstructComponents.StationDrone) do kinds[drone.id] = "Drone" end
    local flown = PlayerManager:getShip()
    if flown then kinds[flown.id] = FLOWN end
    return kinds
end

---What the player makes out of the ships in a battle, side by side with the report's; nil for one they only heard of,
---or that is over. Read from the ships as they are, so asked for while someone looks at it.
---@param report BattleReport
---@return BattleSideDetail[]|nil
function BattleReports:detail(report)
    local battle = report.source ~= "reported" and BattleSystem:getBattle(report.id)
    if not battle then return nil end
    local exact = report.source == "seen"
    local kindOf, tiers = shipKinds(), exact and {} or self.tiersNow()
    local details = {}
    for i, side in ipairs(battle.sides) do
        local out = { rate = 0, kinds = {}, own = {}, unknown = 0 }
        local hull, hullFull, shield, shieldFull, byKind = 0, 0, 0, 0, {}
        local function entryOf(name)
            local entry = byKind[name]
            if not entry then
                entry = { name = name, own = name == FLOWN, count = 0, lost = 0, hull = 0, full = 0, strength = 0 }
                byKind[name], out.kinds[#out.kinds + 1] = entry, entry
            end
            return entry
        end
        for _, member in ipairs(side.ships) do
            local ship = Registry:alive(member.id)
            local health = ship and ship:get(CoreComponents.Health)
            local defense = ship and ship:get(ConstructComponents.Defense)
            if health and not exact and (tiers[member.id] or 0) < 2 then
                out.unknown = out.unknown + 1
            elseif health then
                local name = kindOf[member.id] or "Ship"
                local h = health:getCurrentHealth() + (defense and defense:getArmor() or 0)
                local full = health:getMaxHealth() + (defense and defense:getMaxArmor() or 0)
                hull, hullFull, out.rate = hull + h, hullFull + full, out.rate + member.rate
                if defense then
                    shield, shieldFull = shield + defense:getCurrentShield(), shieldFull + defense:getMaxShield()
                end
                local entry = entryOf(name)
                entry.count, entry.strength = entry.count + 1, entry.strength + member.strength
                entry.hull, entry.full = entry.hull + h, entry.full + full
                if Reputation:isPlayers(ship) then out.own[#out.own + 1] = ship end
            end
        end
        if exact then
            out.hull = hullFull > 0 and hull / hullFull or 0
            out.shield = shieldFull > 0 and shield / shieldFull or nil
        else
            out.rate = nil
        end
        -- Those the player saw in it before they were lost.
        for _, id in ipairs(side.fallen) do
            local name = report.members[id]
            if name then entryOf(name).lost = entryOf(name).lost + 1 end
        end
        table.sort(out.kinds, function(a, b)
            if a.strength ~= b.strength then return a.strength > b.strength end
            return a.name < b.name
        end)
        details[i] = out
    end
    return details
end

---Brings the reports up to date with what the player can see and is told.
---@param now number
function BattleReports:update(now)
    local ship = PlayerManager:getShip()
    if not ship or not Registry:alive(ship.id) then return end
    local battles = BattleSystem:getBattles()
    local tiers = #battles > 0 and self.tiersNow() or {}
    local kinds
    for _, battle in ipairs(battles) do
        local report = self.reports[battle.id]
        local source = self:sourceOf(battle, tiers)
        if source then
            report = self:write(battle, source, nil, now)
            self.reports[battle.id] = report
            if source == "seen" then
                kinds = kinds or shipKinds()
                for _, side in ipairs(battle.sides) do
                    for _, member in ipairs(side.ships) do report.members[member.id] = kinds[member.id] or "Ship" end
                end
            end
        elseif not report or now - report.at >= self.config.reportS then
            local witness = self:witnessOf(battle)
            if witness then
                self.reports[battle.id] = self:write(battle, "reported", nameOf(witness), now)
                if not report then
                    require("Modules.Comms").Radio:ask { kind = "battle", sender = witness }
                end
            end
        end
    end
    for id, report in pairs(self.reports) do
        -- A battle that is over: whoever told of it tells that too, and one the player saw they saw end.
        local over = not BattleSystem:getBattle(id)
        if now - report.at > self.config.forgetS or (over and now - report.at < self.config.reportS * 2 + 60) then
            self.reports[id] = nil
        end
    end
end

---@param e EventData
function BattleReports:onPostSim(e)
    if e:deltaTime() <= 0 or BattleSystem.version == self.version then return end
    self.version = BattleSystem.version
    if #BattleSystem:getBattles() > 0 or next(self.reports) then self:update(SimClock:now()) end
end

return BattleReports()
