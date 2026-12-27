local Registry          = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local Celestial         = require("Modules.CelestialObjects.Components")
local Constructs        = require("Modules.Constructs.Components")
local ShipKinds         = require("Shared.Definitions.ShipKindDefs")
local HullClasses       = require("Shared.Economy.HullClasses")
local ScaleConfig       = require("Config.Gen.UniverseScaleConfig")
local EntityPosition    = require("Shared.Helpers.EntityPosition")
local FrameScheduler    = require("Shared.Tools.FrameScheduler")
local DevRealms         = require("Shared.Tools.DevRealms")

---Makes ships for testing, the way the game makes its own (`SpawnerSystem:spawnAgent`) and without a price: the
---player's own, which hold where they appear until ordered; a realm's or a neutral captain's, which trade and mine;
---pirates, which raid; and an enemy realm's, which come for the player (`HunterSystem:spawnHunter`). They are placed
---by their own size, clear of every body.
---@class DevSpawner
---@field report string|nil What was made last, or why it wasn't
---@field job FrameTask|nil The ships being made
---@field made Entity[] The ships made last
local DevSpawner = { report = nil, job = nil, made = {} }

---Whose a ship can be.
DevSpawner.Side = { Mine = "mine", Friendly = "friendly", Neutral = "neutral", Pirate = "pirate", Enemy = "enemy" }
local Side = DevSpawner.Side

-- The free space round a ship, as a share of its radius, and how much further the places are apart than that
-- takes (so rounding never makes two too near).
local GAP, SPARE = 1, 1.02
-- Places tried for each ship.
local TRIES = 200
local GOLDEN_ANGLE = math.pi * (3 - math.sqrt(5))
-- The directions tried when there is no room ahead: turns from the one asked for (degrees).
local TURNS = { 0, 45, -45, 90, -90, 135, -135, 180 }
-- How much further out is tried when there is no room on any side: shares of the way there, from one thing to the
-- other.
local FURTHER = { 1, 2, 4 }
-- How long one hull may take to be made, seconds, and a new ship to get its captain, seconds of the game's time.
local HULL_S, CAPTAIN_S = 180, 30

local function spawner()
    return require("Modules.Spawning.Systems.SpawnerSystem")
end

local function players()
    return require("Modules.Player.Managers.PlayerManager")
end

------------------------------------------------------------------------------
-- The ship kinds

---The keys of `ShipKindDefs`, the smallest hulls first.
---@return string[]
function DevSpawner.kinds()
    local kinds, lengths = {}, {}
    for kind in pairs(ShipKinds) do
        kinds[#kinds + 1] = kind
        lengths[kind] = HullClasses:lengthOf(kind)
    end
    table.sort(kinds, function(a, b)
        if lengths[a] ~= lengths[b] then return lengths[a] < lengths[b] end
        return a < b
    end)
    return kinds
end

---A kind's key in words ("ContainerShip": "Container ship").
---@param kind string
---@return string
function DevSpawner.wordsFor(kind)
    local words = kind:gsub("(%l)(%u)", function(a, b) return a .. " " .. b:lower() end)
    return words
end

------------------------------------------------------------------------------
-- Room

---@class DevObstacle
---@field x number
---@field y number
---@field z number
---@field r number
---@field entity Entity|nil Whose body it is

---Whether a ball at a place keeps `gap` from every obstacle.
---@param obstacles DevObstacle[]
---@param x number
---@param y number
---@param z number
---@param radius number
---@param gap number
---@return boolean
local function isClear(obstacles, x, y, z, radius, gap)
    for _, o in ipairs(obstacles) do
        local dx, dy, dz = x - o.x, y - o.y, z - o.z
        local apart = o.r + radius + gap
        if dx * dx + dy * dy + dz * dz < apart * apart then return false end
    end
    return true
end

---Places for balls of the given radii on a flat disc round a centre, the innermost clear ones first. Fewer
---than asked for when the space is full.
---@param centre { x: number, y: number, z: number }
---@param radii number[]
---@param obstacles DevObstacle[]
---@return { x: number, y: number, z: number }[]
function DevSpawner.placesFor(centre, radii, obstacles)
    local taken, places, largest = {}, {}, 0
    for _, r in ipairs(radii) do largest = math.max(largest, r) end
    local step = largest * (2 + GAP) * SPARE
    local reach = step * math.sqrt(TRIES)
    for _, o in ipairs(obstacles) do
        local dx, dy, dz = o.x - centre.x, o.y - centre.y, o.z - centre.z
        local near = reach + o.r + largest * (1 + GAP)
        if dx * dx + dy * dy + dz * dz <= near * near then taken[#taken + 1] = o end
    end
    for _, r in ipairs(radii) do
        for i = 0, TRIES - 1 do
            local out, turn = step * math.sqrt(i), i * GOLDEN_ANGLE
            local x, z = centre.x + math.cos(turn) * out, centre.z + math.sin(turn) * out
            if isClear(taken, x, centre.y, z, r, r * GAP) then
                places[#places + 1] = { x = x, y = centre.y, z = z }
                taken[#taken + 1] = { x = x, y = centre.y, z = z, r = r }
                break
            end
        end
    end
    return places
end

---Whether an entity is only a part of something: a turret, a station's moving part or its drone. Nothing collides
---with those.
---@param entity Entity
---@return boolean
local function isPart(entity)
    return (entity:get(Constructs.Turret) or entity:get(Constructs.StationPart)
        or entity:get(Constructs.StationDrone)) ~= nil
end

---Every body in the system, as large as it is.
---@return DevObstacle[]
local function bodies()
    local list = {}
    for entity in Registry:view(PhysicsComponents.RigidBody) do
        local body = not isPart(entity) and entity:get(PhysicsComponents.RigidBody):getRigidBody()
        if body then
            local at = EntityPosition.Get(entity)
            list[#list + 1] = { x = at.x, y = at.y, z = at.z, r = body:getBoundingRadiusCompound(), entity = entity }
        end
    end
    -- A star may have no body: its transform says how large it is.
    for star in Registry:view(Celestial.Star) do
        local transform = star:get(PhysicsComponents.Transform)
        if transform and not star:get(PhysicsComponents.RigidBody) then
            local at = transform:getPos()
            list[#list + 1] = { x = at.x, y = at.y, z = at.z, r = transform:getScale(), entity = star }
        end
    end
    return list
end

---What is in the way at a place: the obstacle reaching furthest over it, and how large it is.
---@param obstacles DevObstacle[]
---@param at { x: number, y: number, z: number }
---@return string name
---@return number km Across
local function inTheWay(obstacles, at)
    local worst, over = nil, -math.huge
    for _, o in ipairs(obstacles) do
        local dx, dy, dz = at.x - o.x, at.y - o.y, at.z - o.z
        local reach = o.r - math.sqrt(dx * dx + dy * dy + dz * dz)
        if reach > over then worst, over = o, reach end
    end
    if not worst then return "nothing", 0 end
    return worst.entity and require("Shared.Tools.DevCheats").nameOf(worst.entity) or "a signal",
        ScaleConfig:toRealMeters(worst.r * 2, "starSystem") / 1000
end

---Places for things of the given radii, `distance` from the player's ship between the hulls: at its right side for
---none, else ahead of it; to another side when there is no room, and then further out. The log says how many
---tries it took, and what was in the way at the first.
---@param radii number[] Game units
---@param distance number Game units
---@param near Entity|nil Something else with a body to place them by
---@param others DevObstacle[]|nil What else to keep clear of
---@return Position[] places Fewer than asked for when no side has room for all
---@return string|nil why In words, when there is none
function DevSpawner.placesBy(radii, distance, near, others)
    local ship = near or players():getShip()
    if not ship then return {}, "You fly no ship" end
    local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
    local at, rotation = body:getPos(), body:getRot()
    local toward = distance > 0 and rotation:getForward() or rotation:getRight()
    local largest = 0
    for _, r in ipairs(radii) do largest = math.max(largest, r) end
    local out = body:getBoundingRadiusCompound() + largest * (1 + GAP) * SPARE + distance
    local obstacles, best, first, tries = bodies(), {}, nil, 0
    for _, other in ipairs(others or {}) do obstacles[#obstacles + 1] = other end
    for _, share in ipairs(FURTHER) do
        for _, turn in ipairs(TURNS) do
            local a = math.rad(turn)
            local x = toward.x * math.cos(a) + toward.z * math.sin(a)
            local z = toward.z * math.cos(a) - toward.x * math.sin(a)
            local d = out * share
            local centre = { x = at.x + x * d, y = at.y + toward.y * d, z = at.z + z * d }
            first, tries = first or centre, tries + 1
            local places = DevSpawner.placesFor(centre, radii, obstacles)
            if #places > #best then best = places end
            if #best == #radii then break end
        end
        if #best == #radii then break end
    end
    local why
    if tries > 1 then
        local blocker, km = inTheWay(obstacles, first)
        Log.Info("DevSpawner: %d of %d places by %s after %d tries; in the way at the first: %s, %.1f km across", #best,
            #radii, tostring(ship), tries, blocker, km)
        why = string.format("No free space within %.0f km: %s is in the way",
            ScaleConfig:toRealMeters(out * FURTHER[#FURTHER], "starSystem") / 1000, blocker)
    end
    local positions = {}
    for i, p in ipairs(best) do positions[i] = Position(p.x, p.y, p.z) end
    return positions, #positions == 0 and why or nil
end

------------------------------------------------------------------------------
-- Waiting

---The seconds of the game's time: they stand still while it is paused.
---@return number
local function gameTime() return require("Modules.Economy.Systems.MarketplaceSystem"):now() end

---@return number
local function realTime() return Engine:getTime() end

---Waits over frames until something is so, within `run`. It ends by itself: too late, or once the player has left the
---system or the game.
---@param isSo fun(): boolean
---@param seconds number At most
---@param clock (fun(): number)|nil Whose seconds; the game's own by default
---@return "left"|"late"|nil why Nil when it is so
function DevSpawner.waitFor(isSo, seconds, clock)
    clock = clock or gameTime
    local s, history = spawner(), require("Modules.Strategy.Systems.LiveHistorySystem")
    local world, system, untilS = s.world, history.system, clock() + seconds
    while true do
        if s.world ~= world or history.system ~= system then return "left" end
        if isSo() then return nil end
        if clock() >= untilS then return "late" end
        FrameScheduler:nextFrame()
    end
end

---Waits until new ships have their captains, which takes the game running on.
---@param ships Entity[]
---@return "left"|"late"|nil why
function DevSpawner.awaitCaptains(ships)
    local People, Economy = require("Modules.People.Managers.PeopleManager"), require("Modules.Economy.Components")
    return DevSpawner.waitFor(function()
        for _, ship in ipairs(ships) do
            if Registry:hasEntity(ship) and not People:commandOf(ship, Economy.EconomyAgent) then return false end
        end
        return true
    end, CAPTAIN_S)
end

---Waits until a design's hull is made.
---@param owner Entity|nil
---@param kind string
---@param seed integer
---@return "left"|"late"|nil why
function DevSpawner.awaitHull(owner, kind, seed)
    return DevSpawner.waitFor(function() return DevSpawner.isHullMade(owner, kind, seed) end, HULL_S, realTime)
end

------------------------------------------------------------------------------
-- Making them

---@class DevShipOrder
---@field kind string One of `kinds`
---@field side string One of `Side`
---@field count integer
---@field distanceM number Metres from the player's ship, between the hulls; 0: beside it
---@field sameDesign boolean|nil All built on one design; each on its own by default
---@field fly boolean|nil The player flies the first of their own ones
---@field entry SpawnedFaction|nil The faction whose they are, instead of `side`'s
---@field near Entity|nil What they appear by, instead of the player's ship
---@field quiet boolean|nil Nothing is said when all are made: they are part of something that says more

---The designs of the ships to come: the owner's few of the kind first (a faction's fleet is built on those), new
---ones after.
---@param owner Entity|nil
---@param order DevShipOrder
---@return integer[] seeds
local function designsFor(owner, order)
    local s, seeds = spawner(), {}
    local known, first = owner and s:designsOf(owner, ShipKinds[order.kind]) or {}, 1
    if order.side == Side.Mine then
        first = require("Modules.Player.Managers.PlayerShipyard").nextDesign(order.kind)
    end
    for i = 1, order.count do
        if order.sameDesign and i > 1 then
            seeds[i] = seeds[1]
        elseif i <= #known then
            seeds[i] = known[(first + i - 2) % #known + 1]
        else
            seeds[i] = s.rng:get31()
        end
    end
    return seeds
end

---Whether the hull of a ship's design is made; the first ask starts it.
---@param owner Entity|nil
---@param kind string
---@param seed integer
---@return boolean
function DevSpawner.isHullMade(owner, kind, seed)
    -- Its own hull alone: `designsReady` would wait for all of the owner's designs of the kind.
    local s, key = spawner(), string.format("dev:%s:%s:%d", owner and owner.id or "none", kind, seed)
    s:makeHulls(key, { seed }, ShipKinds[kind], s.hullConfigOf(ShipKinds[kind], { owner = owner }))
    return s.designHulls[key][1] ~= nil
end

---Who a side's ships belong to: the player, a leader, or nil for a captain of their own.
---@param side string
---@return Entity|nil owner
---@return string|nil whose In words; nil when there is no such side here
local function ownerOf(side)
    if side == Side.Mine then return players():getPlayer(), "yours" end
    if side == Side.Neutral then return nil, "with captains of their own" end
    local entry
    if side == Side.Pirate then entry = DevRealms.pirates() end
    if side == Side.Friendly then entry = DevRealms.friend() end
    if side == Side.Enemy then entry = DevRealms.enemy() end
    if not entry then return nil, nil end
    return entry.leader, "of " .. DevRealms.nameOf(entry)
end

---Makes the ships of an order, over frames as their hulls are ready: within `run`.
---@param order DevShipOrder
---@return Entity[] ships
function DevSpawner:makeShips(order)
    local before = #self.made
    self:make(order)
    local ships = {}
    for i = before + 1, #self.made do
        if Registry:hasEntity(self.made[i]) then ships[#ships + 1] = self.made[i] end
    end
    return ships
end

---The ships of an order, over frames as their hulls are ready, after those in `made`.
---@private
---@param order DevShipOrder
function DevSpawner:make(order)
    local s, ship, words = spawner(), players():getShip(), DevSpawner.wordsFor(order.kind)
    local world = s.world
    local function gone()
        return s.world ~= world or not Registry:hasEntity(ship)
    end
    local owner, whose
    if order.entry then
        owner, whose = order.entry.leader, "of " .. DevRealms.nameOf(order.entry)
    else
        owner, whose = ownerOf(order.side)
    end
    if not whose then return self:say("Nothing made: no such realm is known here") end
    if not owner and order.count == 1 then whose = "with a captain of its own" end
    local seeds, radii = designsFor(owner, order), {}
    local config = s.hullConfigOf(ShipKinds[order.kind], { owner = owner })
    for i, seed in ipairs(seeds) do radii[i] = s.scaleOf(config, seed) end
    -- All are begun; each has its time from when the one before it is made.
    for _, seed in ipairs(seeds) do DevSpawner.isHullMade(owner, order.kind, seed) end
    for i, seed in ipairs(seeds) do
        self.report = string.format("Building %s: %d of %d hulls ready", words, i - 1, order.count)
        local late = DevSpawner.awaitHull(owner, order.kind, seed)
        if late == "left" or gone() then return self:say("Nothing made: you left before the ships were ready") end
        if late then return self:say("Nothing made: a hull took too long to build") end
    end

    local Hunters = require("Modules.Factions.Systems.HunterSystem")
    local hunts = order.side == Side.Enemy and ShipKinds[order.kind].armed
    local places, why = DevSpawner.placesBy(radii, ScaleConfig:toGameUnits(order.distanceM, "starSystem"), order.near)
    local patrol = hunts and places[1] and Hunters:patrolRound(places[1])
    for i, place in ipairs(places) do
        local spec = { kind = order.kind, position = place, owner = owner, seed = seeds[i],
            awaitsOrders = order.side == Side.Mine or nil }
        self.made[#self.made + 1] = hunts and Hunters:spawnHunter(spec, players():getShip(), patrol)
            or s:spawnAgent(spec)
        FrameScheduler:checkpoint()
        if gone() then return end
    end
    if hunts and #places > 0 then DevRealms.makeEnemy(owner) end
    if order.fly and self.made[1] then return self:board(self.made[1], words) end
    if #places == 0 then
        self:say("Nothing made. " .. (why or "No free space there"))
    elseif #places < order.count then
        self:say(string.format("Made %d of %d %s, %s: no free place for more", #places, order.count, words, whose))
    elseif order.quiet then
        return
    elseif order.side == Side.Enemy and not hunts then
        self:say(string.format("Made %d %s, %s. It has no weapons, so it won't attack", #places, words, whose))
    else
        self:say(string.format("Made %d %s, %s", #places, words, whose))
    end
end

---The player goes over to a ship just made, once the game has run on and it has its captain.
---@private
---@param ship Entity
---@param words string
function DevSpawner:board(ship, words)
    local PlayerShipSwap = require("Modules.Player.Managers.PlayerShipSwap")
    local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
    local late = DevSpawner.waitFor(function()
        return not Registry:hasEntity(ship) or PlayerFleet:owns(ship)
    end, CAPTAIN_S)
    if late == "left" or not Registry:hasEntity(ship) then return self:say("You left before the new ship was ready") end
    if late then
        return self:say(string.format("The %s is made, but got no captain, so you can't change to it", words))
    end
    local why = PlayerShipSwap:spaceBlocker(ship)
    if not why and PlayerShipSwap:flyInSpace(ship) then
        self:say(string.format("You fly the new %s; your last ship waits where you left it", words))
    elseif why == "travel" then
        self:say(string.format("The %s is made. Leave the travel drive before you change ships", words))
    else
        self:say(string.format("The %s is made, but you can't change ships now", words))
    end
end

---Whether ships are still being made.
---@return boolean
function DevSpawner:isBusy()
    return self.job ~= nil and not self.job:isDone()
end

---Says how something went: in the menu's lower edge, and as a notice while the game runs.
---@param text string
function DevSpawner:say(text)
    self.report = text
    if not GameState.paused then require("UI.HmGui.Views.Gameplay.InGame"):noticef("%s", text) end
end

---Makes something over the coming frames, one after the other.
---@param work fun()
---@return boolean started
function DevSpawner:run(work)
    if self:isBusy() then
        self.report = "Wait: the last one is still being made"
        return false
    end
    local flown = players():getShip()
    if not require("Shared.Tools.DevCheats").hasHull(flown) or not players():getPlayer()
        or not spawner():isAttached() then
        self.report = "Nothing made: you fly no ship"
        return false
    end
    self.job = FrameScheduler:spawn("DevSpawner", work)
    return true
end

---Makes ships over the coming frames; `status` says how it went, `made` holds them.
---@param order DevShipOrder
---@return boolean started
function DevSpawner:spawn(order)
    local ship = players():getShip()
    if order.fly and ship and require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then
        self.report = "Undock first: you change ships in open space"
        return false
    end
    return self:run(function()
        self.made = {}
        self:make(order)
    end)
end

---What was made last, or why it wasn't, for the menu's lower edge.
---@return string|nil
function DevSpawner:status()
    if self.job and self.job:getError() then return "Making it failed: the log says why" end
    return self.report
end

return DevSpawner
