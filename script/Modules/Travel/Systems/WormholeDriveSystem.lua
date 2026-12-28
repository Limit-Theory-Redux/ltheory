local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local Economy = require("Modules.Economy.Components")
local Physics = require("Modules.Physics.Components")
local Formations = require("Modules.Formations.Components")
local Travel = require("Modules.Travel.Components")
local ShipFit = require("Modules.Fitting.ShipFit")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local TravelDriveMath = require("Shared.Helpers.TravelDriveMath")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local EntityName = require("Shared.Helpers.EntityName")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Ways = require("Shared.History.Ways")
local FormationSystem = require("Modules.Formations.Systems.FormationSystem")
local Nav = require("Modules.Navigation")
local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
local OwnWormholeSystem = require("Modules.Travel.Systems.OwnWormholeSystem")

-- Design: doc/script/travel-and-weather.md

---Jumps ships that open a wormhole by themselves (`WormholeDriveComponent`) to a system next door, with their wing.
---`begin` starts the charge; the rest runs by itself (`Config.game.wormholeDrive`):
---
---  charge   hits knock charge out of it, as out of a travel drive, and the reactors go on filling it. In the last
---           minute the wormhole gathers ahead (`OwnWormholeSystem`) and the wing takes its places beside the bow.
---           `stop` breaks it off; so does a station or a body that comes too near;
---  open     the wing goes in first, small ships before large ones, then the ship itself. A captain's goes on as any
---           ship that jumps (`FarAssets:queueOwn`); the player's takes the player along (`game:switchSystem`).
---
---The player's ship and one with a captain take the same way: the player starts it from the map, a captain on a jump
---order (`AgentCommands`), whoever gave that. At the far end ships come out of a wormhole as well (`exitFrom`,
---`openExit`), beside the gate to the system they come from. Runs at PostSim, over the few ships that have such a
---drive.
---@class WormholeDriveSystem
---@overload fun(self: WormholeDriveSystem): WormholeDriveSystem class internal
---@overload fun(): WormholeDriveSystem class external
local WormholeDriveSystem = Class("WormholeDriveSystem", function(self)
    ---@type table<integer, WormholeExit> The ones open for ships from elsewhere, by the system those come from
    self.exits = {}
    DamageEvents:subscribe(function(victim, _, amount, absorbed, heat) self:onHit(victim, amount, absorbed, heat) end)
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end)

---@class WormholeExit
---@field wormhole OwnWormhole
---@field openS number How long it has stood open
---@field restS number How long nobody has come out of it

-- The shape a wing takes its places in (`FormationDefs`).
local CALLED = "Vanguard"
-- How far off its place there a ship may be and still go in from it, in the wing's spacings.
local BESIDE = 0.06
-- Charge this far below where the wormhole begins to show lets its gas go (seconds).
local LOST_S = 10
-- The player's ship goes on in the lane once the eye is this near the opening (its radii).
local EYE_NEAR = 0.15
-- Or once this much of the ship is through, before it would stop behind the opening.
local MOSTLY = 0.95
-- How far clear of a station or a body a captain flies to open one (times the least).
local CLEAR = 1.15
-- The far end: the tries to find it a place, and the ships' places round it: how many a ring, how far the first is
-- off the way out, and the next ones off that (the opening's radii).
local TRIES, PLACES, PLACE_ASIDE, PLACE_NEXT = 12, 8, 1.9, 0.9

local function config() return Config.game.wormholeDrive end
local function farAssets() return require("Modules.Player.Managers.FarAssets") end
local function player() return require("Modules.Player.Managers.PlayerManager") end

---How long a drive charges for the wormhole it opens (seconds).
---@param drive WormholeDriveComponent
---@return number
local function chargeOf(drive) return drive.chargeS or config().chargeS end

---How long an expedition ship charges for the way between two systems: the harder it is, the longer
---(`Ways.difficulty`).
---@param drive WormholeDriveComponent
---@param from integer
---@param to integer
---@return number
local function slowCharge(drive, from, to)
    local last = require("Modules.History").Genesis.last
    local model, hard = last and last.model, 1
    if model and model.ways and not Ways.isOpen(model) then
        local index = Ways.between(model, model.systems[from], to)
        if index then hard = Ways.difficulty(model, model.ways[index], model.systems[to]) end
    end
    return require("Modules.Travel.Systems.ExpeditionSystem").chargeFor(hard)
        * (drive.isDamaged and Config.game.expeditions.damagedCharge or 1)
end

---@param metres number
---@return number
local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---@param ship Entity|nil
---@return RigidBody|nil
local function bodyOf(ship)
    local component = ship and Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    return component and component:getRigidBody() or nil
end

---@param ship Entity
---@return boolean
local function isPlayers(ship)
    local flown = player():getShip()
    return flown ~= nil and flown.id == ship.id
end

---Tells the player a line on the HUD.
---@param format string
local function tell(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, ...)
end

---@param ship Entity|nil
---@return WormholeDriveComponent|nil
function WormholeDriveSystem:driveOf(ship)
    return ship and Registry:hasEntity(ship) and ship:get(Travel.WormholeDrive) or nil
end

---How long a drive charges for the jump between two systems (seconds).
---@param drive WormholeDriveComponent
---@param from integer
---@param to integer
---@return number
function WormholeDriveSystem.chargeOver(drive, from, to)
    return drive.isSlow and slowCharge(drive, from, to) or config().chargeS
end

---Whether a ship charges to open a wormhole and can still break that off.
---@param ship Entity|nil
---@return boolean
function WormholeDriveSystem:isCharging(ship)
    local drive = self:driveOf(ship)
    return drive ~= nil and drive:isCharging()
end

---Whether a ship opens a wormhole, or holds one open.
---@param ship Entity|nil
---@return boolean
function WormholeDriveSystem:isBusy(ship)
    local drive = self:driveOf(ship)
    return drive ~= nil and drive.to ~= nil
end

---Whether the galaxy's system `to` is next door.
---@param to integer|nil
---@return boolean
function WormholeDriveSystem:isNextDoor(to)
    local game = farAssets().game
    local here = game and game.galaxy and game.galaxySystem and game.galaxy.systems[game.galaxySystem]
    for _, id in ipairs(here and here.links or {}) do
        if id == to then return true end
    end
    return false
end

---Why no wormhole can open at a place: a station or a body is too near; nil when one can.
---@param at Position
---@param extra gameunit|nil How much farther off it has to be
---@return string|nil why
---@return Position|nil centre Of what is too near
---@return gameunit reach How far from there a place is clear of it
function WormholeDriveSystem:tooNear(at, extra)
    local cfg = config()
    local station, reach = GravityWellSystem:stationNear(at, units(cfg.stationM) + (extra or 0))
    if station then
        return string.format("a station is closer than %d km", math.floor(cfg.stationM / 1000)), station, reach
    end
    local zone, centre, clear = GravityWellSystem:bodyNear(at, cfg.bodyRadii)
    if zone then return "too close to " .. zone.parentName, centre, clear + (extra or 0) end
    return nil, nil, 0
end

---Why a ship can't open a wormhole to `to` where it is now; nil when it can.
---@param ship Entity
---@param to integer
---@return string|nil why
---@return Position|nil centre Of what is too near, when that is why
---@return gameunit|nil reach
function WormholeDriveSystem:blockedWhy(ship, to)
    local drive, body = self:driveOf(ship), bodyOf(ship)
    if not drive or not body then return "it has no drive for that" end
    if not self:isNextDoor(to) then return "it is not next door" end
    if drive.to and not drive:isCharging() then return "one is open already" end
    if require("Modules.Docking.Systems.DockingSystem"):phaseOf(ship) then return "the ship is in a port" end
    local travel = ship:get(Constructs.TravelDrive)
    if travel and travel:getState() ~= "idle" then return "the travel drive is on" end
    return self:tooNear(body:getPos())
end

---A place clear of what is too near a ship, straight away from it; from a station away from the body it is at too.
---@param ship Entity
---@param centre Position Of what is too near (`blockedWhy`)
---@param reach gameunit
---@return Position
function WormholeDriveSystem:clearOf(ship, centre, reach)
    local p = bodyOf(ship):getPos()
    local _, body = GravityWellSystem:bodyNear(p, 1e3)
    local from = body or centre
    local dx, dy, dz = p.x - from.x, p.y - from.y, p.z - from.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d < 1e-6 then dx, dy, dz, d = 0, 1, 0, 1 end
    local k = CLEAR * reach / d
    return Position(centre.x + dx * k, centre.y + dy * k, centre.z + dz * k)
end

---Starts the charge for a wormhole from where a ship is to the galaxy's system `to`; one it charges for already goes
---on.
---@param ship Entity
---@param to integer
---@return boolean ok
---@return string|nil why
---@return Position|nil centre Of what is too near, when that is why
---@return gameunit|nil reach How far from there a place is clear of it
function WormholeDriveSystem:begin(ship, to)
    local why, centre, reach = self:blockedWhy(ship, to)
    if why then return false, why, centre, reach end
    local drive = self:driveOf(ship)
    ---@cast drive WormholeDriveComponent
    if drive.to == to then return true end
    if drive.to then self:stop(ship) end
    drive:rest()
    drive.to = to
    drive.chargeS = drive.isSlow and slowCharge(drive, farAssets().game.galaxySystem, to) or nil
    Log.Info("[WormholeDrive] %s charges for system %d", EntityName.within(ship, tostring(ship)), to)
    return true
end

---The player has the ship they fly open a wormhole to `to`, or hears why it can't.
---@param to integer
function WormholeDriveSystem:beginForPlayer(to)
    local ship = player():getShip()
    if not ship then return end
    local name = farAssets():systemName(to)
    local ok, why = self:begin(ship, to)
    if not ok then return tell("Can't open a wormhole to %s: %s", name, why) end
    tell("Charging to open a wormhole to %s", name)
end

---Breaks off what a ship was opening: its charge is lost, and gas that has gathered drifts apart. Once the wormhole
---tears open it is too late for that.
---@param ship Entity
---@param why string|nil What the player hears, when it is their ship
---@return boolean stopped
function WormholeDriveSystem:stop(ship, why)
    local drive = self:driveOf(ship)
    if not drive or not drive:isCharging() then return false end
    if drive.wormhole then OwnWormholeSystem:close(drive.wormhole) end
    self:dismiss(ship, drive)
    if isPlayers(ship) then
        tell("The wormhole to %s breaks off%s", farAssets():systemName(drive.to), why and ": " .. why or "")
    end
    drive:rest()
    return true
end

---The ship of the same owner's that is ordered to jump to `to` as well and opens the way there by itself: near enough
---for `ship` to go through with it.
---@param ship Entity
---@param to integer
---@return Entity|nil
function WormholeDriveSystem:openerFor(ship, to)
    local own, body = ship:get(Economy.Ownership), bodyOf(ship)
    if not own or not body or self:driveOf(ship) then return nil end
    local reach = units(config().fleetM)
    for opener, drive in Registry:view(Travel.WormholeDrive) do
        local theirs, at = opener:get(Economy.Ownership), bodyOf(opener)
        local agent = PeopleManager:commandOf(opener, Economy.EconomyAgent)
        if agent and agent.command == "jump" and agent.commandSystem == to and not drive.isGoing and theirs and at
            and theirs:getOwner() == own:getOwner() and body:getPos():distance(at:getPos()) <= reach then
            return opener
        end
    end
    return nil
end

-- The charge ------------------------------------------------------------------------------------------

---A hit knocks charge out of the drive of the ship it strikes. A star's heat strikes nothing.
---@param victim Entity
---@param amount number
---@param absorbed number What the shield took of it
---@param heat boolean
function WormholeDriveSystem:onHit(victim, amount, absorbed, heat)
    if heat then return end
    local ship = DamageEvents:rootOf(victim)
    local drive = self:driveOf(ship)
    if not ship or not drive or not drive:isCharging() then return end
    if not ship:get(CoreComponents.Health) then return end
    local lost = TravelDriveMath.chargeLost(math.max(0, amount - absorbed), absorbed,
        ShipFit.strengthOf(ship) * config().hitShare, Config.game.travelDrive.shieldHitShare)
    drive.charge = math.max(0, drive.charge - chargeOf(drive) * lost)
end

---Calls the wing a ship leads to its places beside the bow, or lets it back into its own shape.
---@param ship Entity
---@param drive WormholeDriveComponent
function WormholeDriveSystem:call(ship, drive)
    local formation = FormationSystem:formationOf(ship)
    local wing = formation and formation:get(Formations.Formation)
    if not wing or wing:getLeader() ~= ship.id or wing:getShape() == CALLED then return end
    drive.shape = wing:getShape()
    wing:setShape(CALLED)
end

---@param ship Entity
---@param drive WormholeDriveComponent
function WormholeDriveSystem:dismiss(ship, drive)
    local formation = FormationSystem:formationOf(ship)
    local wing = formation and formation:get(Formations.Formation)
    if wing and wing:getShape() == CALLED then
        wing:setShape(drive.shape or require("Modules.Economy.Managers.AgentCommands").wingShape)
    end
    drive.shape = nil
end

---Whether who commands a ship still wants it to open the wormhole: the player flies it, or its captain has the order.
---@param ship Entity
---@return boolean
local function isWanted(ship)
    if isPlayers(ship) then return true end
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    return agent ~= nil and agent.command == "jump"
end

---Moves the charge of a ship on, and what shows of it.
---@param ship Entity
---@param drive WormholeDriveComponent
---@param body RigidBody
---@param dt number
function WormholeDriveSystem:chargeOn(ship, drive, body, dt)
    if not isWanted(ship) then
        self:stop(ship)
        return
    end
    local near = self:tooNear(body:getPos())
    if near then
        self:stop(ship, near)
        return
    end
    local cfg = config()
    local full = chargeOf(drive)
    drive.charge = math.min(full, drive.charge + dt)
    local shows = drive.charge - (full - cfg.gatherS)
    local wormhole = drive.wormhole
    if wormhole and shows < -LOST_S then
        OwnWormholeSystem:close(wormhole)
        self:dismiss(ship, drive)
        drive.wormhole = nil
        return
    end
    if not wormhole then
        if shows < 0 then return end
        wormhole = OwnWormholeSystem:open(ship, { gatherS = cfg.gatherS, to = drive.to })
        drive.wormhole = wormhole
        if not wormhole then
            -- One that isn't drawn shows nothing of it: once its drive is full it is gone, and its wing with it.
            if drive.charge >= full then self:goUnseen(ship, drive, body) end
            return
        end
        Log.Info("[WormholeDrive] %s's wormhole gathers", EntityName.within(ship, tostring(ship)))
    end
    self:call(ship, drive)
    -- What hits knocked out of the charge shows on the gas.
    wormhole:gatherTo(shows)
end

-- The way in ------------------------------------------------------------------------------------------

---Who goes in before a ship: its wing, as far as it is near, the small ones first, in groups.
---@param ship Entity
---@param body RigidBody
---@return WormholeFleetShip[]
function WormholeDriveSystem:fleetOf(ship, body)
    local fleet, cfg, at = {}, config(), body:getPos()
    local formation = FormationSystem:formationOf(ship)
    local wing = formation and formation:get(Formations.Formation)
    if not wing or wing:getLeader() ~= ship.id then return fleet end
    local sizes = {}
    for i, id in ipairs(wing:getMembers()) do
        local member = i > 1 and Registry:alive(id)
        local memberBody = member and bodyOf(member)
        if memberBody and memberBody:getPos():distance(at) <= units(cfg.fleetM) then
            fleet[#fleet + 1] = { ship = member }
            sizes[id] = memberBody:getBoundingRadius()
        end
    end
    table.sort(fleet, function(a, b)
        local sa, sb = sizes[a.ship.id], sizes[b.ship.id]
        if sa ~= sb then return sa < sb end
        return a.ship.id < b.ship.id
    end)
    for i, entry in ipairs(fleet) do entry.at = math.floor((i - 1) / cfg.group) * cfg.groupGapS end
    return fleet
end

---A ship and its wing go on without a wormhole to see.
---@param ship Entity
---@param drive WormholeDriveComponent
---@param body RigidBody
function WormholeDriveSystem:goUnseen(ship, drive, body)
    local door = { radius = body:getBoundingRadius() * 0.5 }
    for _, entry in ipairs(self:fleetOf(ship, body)) do farAssets():queueOwn(entry.ship, drive.to, door) end
    farAssets():queueOwn(ship, drive.to, door)
end

---Whether a ship of a wing has its place beside the bow of the one that leads it. From anywhere else its way in could
---go through that ship's hull.
---@param ship Entity
---@param leader Entity
---@return boolean
local function isBeside(ship, leader)
    local member, body = ship:get(Formations.FormationMember), bodyOf(ship)
    local offset = member and member.offset
    if not offset or not body or member.leaderId ~= leader.id then return false end
    local place = Nav.slotPoint(leader, { x = units(offset.x), y = units(offset.y), z = units(offset.z) }, ship)
    return place ~= nil
        and body:getPos():distance(place) <= math.max(body:getBoundingRadius(), units(BESIDE * member.spacingM))
end

---Sends one of the wing in, or on at once where nobody would see it go.
---It waits until it is in its place.
---@param opener Entity
---@param drive WormholeDriveComponent
---@param entry WormholeFleetShip
---@param leads boolean Whether the player's ship opened it
function WormholeDriveSystem:sendIn(opener, drive, entry, leads)
    local ship, wormhole = entry.ship, drive.wormhole
    ---@cast wormhole OwnWormhole
    if not Registry:hasEntity(ship) then
        entry.isGone = true
        return
    end
    if not isBeside(ship, opener) then return end
    local function through()
        farAssets():queueOwn(ship, wormhole.to, { radius = wormhole.frame.radius, leads = leads })
    end
    local flies, waits = OwnWormholeSystem:send(ship, wormhole, through)
    if waits then return end
    entry.isGone, entry.went = true, true
    if not flies then through() end
end

---Whether anyone but `ship` is on their way in.
---@param wormhole OwnWormhole
---@param ship Entity
---@return boolean
local function othersGoIn(wormhole, ship)
    for id, passage in pairs(GatePassageSystem.passages) do
        if passage.gate == wormhole and id ~= ship.id then return true end
    end
    return false
end

---The wormhole stands open: the wing goes in, then the ship itself.
---@param ship Entity
---@param drive WormholeDriveComponent
---@param body RigidBody
---@param dt number
function WormholeDriveSystem:goThrough(ship, drive, body, dt)
    local cfg, wormhole, leads = config(), drive.wormhole, isPlayers(ship)
    ---@cast wormhole OwnWormhole
    drive.openS = drive.openS + dt
    drive.fleet = drive.fleet or self:fleetOf(ship, body)
    local waits = false
    if drive.openS <= cfg.fleetS then
        for _, entry in ipairs(drive.fleet) do
            if not entry.isGone and drive.openS >= entry.at then self:sendIn(ship, drive, entry, leads) end
            waits = waits or not entry.isGone
        end
    end
    if not drive.isGoing and (waits or othersGoIn(wormhole, ship)) then return end
    if leads then return self:takePlayer(ship, drive) end
    local function through()
        -- Whoever of the wing found no way in goes on with it: nobody is left behind.
        for _, entry in ipairs(drive.fleet or {}) do
            if not entry.isGone and Registry:hasEntity(entry.ship) then
                entry.isGone = true
                farAssets():queueOwn(entry.ship, wormhole.to, { radius = wormhole.frame.radius })
            end
        end
        farAssets():queueOwn(ship, wormhole.to, { radius = wormhole.frame.radius })
        if drive.takesPlayer then
            drive.takesPlayer = nil
            farAssets().game:switchSystem(wormhole.to, wormhole)
        end
    end
    local flies, looks = OwnWormholeSystem:send(ship, wormhole, through)
    drive.isGoing = drive.isGoing or flies
    if not flies and not looks then through() end
end

---How far the eye is before the opening (its radii).
---@param wormhole OwnWormhole
---@return number
local function eyeBefore(wormhole)
    local eye, m, f = CameraManager:getEye(), wormhole.frame.mouth, wormhole.frame.f
    if not eye then return 0 end
    return ((eye.x - m.x) * f.x + (eye.y - m.y) * f.y + (eye.z - m.z) * f.z) / wormhole.frame.radius
end

---The player's ship goes in, and the player with it: on in the lane once nearly all of it is through, or as soon as
---the eye comes to the opening (from the bridge it does before that).
---@param ship Entity
---@param drive WormholeDriveComponent
function WormholeDriveSystem:takePlayer(ship, drive)
    local wormhole, game = drive.wormhole, farAssets().game
    ---@cast wormhole OwnWormhole
    if not game or game.loadJob and not game.loadJob.done then return end
    local function jump()
        drive.isGoing = true
        game:switchSystem(wormhole.to, wormhole)
    end
    if not drive.isGoing then require("Modules.Constructs.Systems.AutoPilotSystem"):disengage(ship) end
    local flies, waits = OwnWormholeSystem:send(ship, wormhole, jump)
    if flies then
        drive.isGoing = true
        GatePassageSystem:showInside(ship)
        game.player:eyeToAxis()
    end
    local isIn = flies and (eyeBefore(wormhole) < EYE_NEAR or GatePassageSystem:goneOf(ship) > MOSTLY)
    if isIn or not flies and not waits then jump() end
end

---The player's wormhole falls shut without them: they hear of the ships that went ahead, which arrive on their own and
---wait, still following, until the player comes or calls them back (`FarAssets:recall`).
---@param drive WormholeDriveComponent
local function tellOfFleet(drive)
    local count = 0
    for _, entry in ipairs(drive.fleet or {}) do
        if entry.went then count = count + 1 end
    end
    if count == 0 then return end
    tell(count == 1 and "%d ship went ahead to %s and waits there: Recall on the map brings it back"
        or "%d ships went ahead to %s and wait there: Recall on the map brings them back", count,
        farAssets():systemName(drive.to))
end

---Moves on what a ship is opening.
---@param ship Entity
---@param drive WormholeDriveComponent
---@param dt number
function WormholeDriveSystem:step(ship, drive, dt)
    local body, health = bodyOf(ship), ship:get(CoreComponents.Health)
    local travel = ship:get(Constructs.TravelDrive)
    -- The same drive does both: while it charges for a wormhole it takes the ship nowhere else.
    if travel then travel:setReserved(drive.to ~= nil) end
    -- Out at the far end the wing keeps its places beside the bow until the way out is shut (`keepBeside`).
    if not drive.to and drive.shape and not next(self.exits) then self:dismiss(ship, drive) end
    if not drive.to or not body then return end
    if health and health:isDestroyed() then
        if drive.wormhole then OwnWormholeSystem:close(drive.wormhole) end
        self:dismiss(ship, drive)
        if isPlayers(ship) then tellOfFleet(drive) end
        return drive:rest()
    end
    if drive:isCharging() then return self:chargeOn(ship, drive, body, dt) end
    local wormhole = drive.wormhole
    -- One that a captain took in, and that came back out as the history would not have it, does not try again.
    local isBack = drive.isGoing and not isPlayers(ship) and not GatePassageSystem:isPassing(ship)
    if wormhole:standsOpen() and drive.openS <= config().giveUpS and not isBack then
        return self:goThrough(ship, drive, body, dt)
    end
    if wormhole.phase == "tear" or GatePassageSystem:isPassing(ship) then return end
    -- The ship flew off, or came back out: what is left of it falls shut, and the next one takes a full charge again.
    if not isPlayers(ship) then
        Log.Warn("[WormholeDrive] %s's wormhole falls shut without it", EntityName.within(ship, tostring(ship)))
    end
    OwnWormholeSystem:close(wormhole)
    self:dismiss(ship, drive)
    if isPlayers(ship) then
        tell("The wormhole to %s falls shut without you", farAssets():systemName(drive.to))
        tellOfFleet(drive)
    end
    drive:rest()
end

-- The far end -----------------------------------------------------------------------------------------

---Where a wormhole from the galaxy's system `from` opens in the live one: at the edge the gate from there stands at,
---beside that, clear of stations and bodies.
---@param from integer
---@param radius gameunit
---@return GatePassageFrame
function WormholeDriveSystem:exitFrame(from, radius)
    local edge, inward = farAssets().game:systemEdgeToward(from)
    local rot = Quat.FromLookUp(inward, Vec3f(0, 1, 0))
    local r, step = rot:getRight(), units(config().exitAsideM)
    local at = edge
    for i = 1, TRIES do
        -- To one side, then the other, farther each time.
        local d = step * math.ceil(i / 2) * (i % 2 == 1 and 1 or -1)
        at = Position(edge.x + r.x * d, edge.y + r.y * d, edge.z + r.z * d)
        if not self:tooNear(at, radius) then break end
    end
    return OwnWormholeSystem.frameFor(at, radius, inward, Vec3f(0, 1, 0))
end

---The place of the `n`-th ship round the way out of a wormhole: rings round it, clear of what comes out after.
---@param frame GatePassageFrame
---@param n integer
---@param reach gameunit How far the ship reaches from its middle
---@return Position
function WormholeDriveSystem:placeAt(frame, n, reach)
    local ring, i = math.floor((n - 1) / PLACES), (n - 1) % PLACES
    local m, r, u, f = frame.mouth, frame.r, frame.u, frame.f
    -- Both sides in turn, a little above and below the middle.
    local side = i % 2 == 0 and 1 or -1
    local angle = (math.floor(i / 2) - (PLACES / 2 - 1) / 2) * 0.5
    local d = (PLACE_ASIDE + PLACE_NEXT * ring) * frame.radius + 1.5 * reach
    local x, y, z = side * math.cos(angle) * d, math.sin(angle) * d, 2 * frame.radius + 1.5 * reach
    return Position(m.x + r.x * x + u.x * y + f.x * z, m.y + r.y * x + u.y * y + f.y * z,
        m.z + r.z * x + u.z * y + f.z * z)
end

---Has ships that wait at the far end keep to their side of the ship that leads them, beside its bow, rather than fly
---past it to their places in its wing while it comes out.
---@param leader Entity
---@param ships Entity[] In the order they were placed (`placeAt`)
function WormholeDriveSystem:keepBeside(leader, ships)
    local drive = self:driveOf(leader)
    if not drive or #ships == 0 then return end
    local wing = require("Modules.Economy.Managers.AgentCommands"):wingOf(leader)
    for _, ship in ipairs(ships) do FormationSystem:join(wing, ship) end
    self:call(leader, drive)
end

---Whether the player's ship is on its way into a wormhole of its own, its bow through: the tunnel fills the view.
---@param ship Entity|nil
---@return boolean
function WormholeDriveSystem:isGoingIn(ship)
    local drive = self:driveOf(ship)
    return drive ~= nil and drive.isGoing == true and GatePassageSystem:goneOf(ship) > 0
end

---Opens the far end of a wormhole from `from`, which falls shut once nobody comes out of it any more.
---@param from integer
---@param frame GatePassageFrame
---@param isOpen boolean|nil It stands open already; else its gas gathers first, a sign that ships come
---@return OwnWormhole
function WormholeDriveSystem:openExit(from, frame, isOpen)
    local before = self.exits[from]
    if before then OwnWormholeSystem:close(before.wormhole) end
    local wormhole = OwnWormholeSystem:openAt(frame, { gatherS = config().exitGatherS, isOpen = isOpen })
    self.exits[from] = { wormhole = wormhole, openS = 0, restS = 0 }
    return wormhole
end

---The wormhole ships from `from` come out of; nil until it stands open. Opens one when there is none.
---@param from integer
---@param radius gameunit How wide the one they went into was
---@return OwnWormhole|nil
function WormholeDriveSystem:exitFrom(from, radius)
    local exit = self.exits[from]
    local phase = exit and exit.wormhole.phase
    if not exit or phase == "close" or phase == "trace" or phase == "over" then
        self:openExit(from, self:exitFrame(from, radius))
        return nil
    end
    if not exit.wormhole:standsOpen() then return nil end
    exit.restS = 0
    return exit.wormhole
end

---@param dt number
function WormholeDriveSystem:tendExits(dt)
    local cfg = config()
    for from, exit in pairs(self.exits) do
        local wormhole = exit.wormhole
        if wormhole:standsOpen() then
            exit.openS = exit.openS + dt
            exit.restS = GatePassageSystem:isAwaited(wormhole) and 0 or exit.restS + dt
            if exit.openS >= cfg.exitOpenS and exit.restS >= cfg.lingerS then
                OwnWormholeSystem:close(wormhole)
                self.exits[from] = nil
            end
        elseif wormhole:isOver() then
            self.exits[from] = nil
        end
    end
end

-- The rest --------------------------------------------------------------------------------------------

---@param e EventData
function WormholeDriveSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    for ship, drive in Registry:view(Travel.WormholeDrive) do self:step(ship, drive, dt) end
    if next(self.exits) then self:tendExits(dt) end
end

---The player leaves the system: whoever else was going through a wormhole goes on as if it was through. Forgets the
---wormholes.
function WormholeDriveSystem:leave()
    local flown, open = player():getShip(), {}
    for ship, drive in Registry:view(Travel.WormholeDrive) do
        if drive.to and not drive:isCharging() then open[#open + 1] = { ship = ship, drive = drive } end
    end
    for _, o in ipairs(open) do
        local wormhole = o.drive.wormhole
        local fleet = o.drive.fleet or bodyOf(o.ship) and self:fleetOf(o.ship, bodyOf(o.ship)) or {}
        if not flown or o.ship.id ~= flown.id then
            fleet[#fleet + 1] = { ship = o.ship }
            for _, entry in ipairs(fleet) do
                if Registry:hasEntity(entry.ship) then
                    farAssets():queueOwn(entry.ship, wormhole.to, { radius = wormhole.frame.radius })
                end
            end
        elseif o.drive.isGoing then
            -- Whoever of the player's wing was not in its place in time goes with them, as those that went ahead did.
            for _, entry in ipairs(fleet) do
                if not entry.isGone and Registry:hasEntity(entry.ship) then
                    farAssets():queueOwn(entry.ship, wormhole.to, { radius = wormhole.frame.radius, leads = true })
                end
            end
        end
        o.drive:rest()
    end
    farAssets():departQueued()
    -- The player's own ship begins anew where it comes out: a full charge for each jump.
    local drive = self:driveOf(flown)
    if drive then drive:rest() end
    self:clear()
end

---Forgets the far ends (the system or the game ended).
function WormholeDriveSystem:clear()
    self.exits = {}
    GatePassageSystem:clear()
    OwnWormholeSystem:clear()
end

---The player's ship that charges near them for a wormhole, or holds one open, and takes others with it.
---@param ship Entity The one the player flies
---@return Entity|nil opener, WormholeDriveComponent|nil drive
function WormholeDriveSystem:companionOf(ship)
    local person, body = player():getPlayer(), bodyOf(ship)
    if not person or not body then return nil, nil end
    for opener, drive in Registry:view(Travel.WormholeDrive) do
        local own, at = opener:get(Economy.Ownership), bodyOf(opener)
        if opener.id ~= ship.id and drive.to and at and own and own:getOwner() == person.id
            and body:getPos():distance(at:getPos()) <= units(config().fleetM) then
            return opener, drive
        end
    end
    return nil, nil
end

---What the action line shows of the player's ship's wormhole (`PlayerActions`): where to, how long it still charges,
---and the key that breaks it off, the travel drive's.
---@param ship Entity
---@return PlayerAction|nil
function WormholeDriveSystem:action(ship)
    local drive = self:driveOf(ship)
    if not drive or not drive.to then return nil end
    local charging, full = drive:isCharging(), chargeOf(drive)
    local left = math.ceil(full - drive.charge)
    local action = self.shown or { id = "wormhole", busy = true, keep = true,
        binding = require("Input.ActionBindings.ShipActions").TravelDrive }
    self.shown = action
    action.text = "Wormhole to " .. farAssets():systemName(drive.to)
    action.value = charging and string.format("%d:%02d", math.floor(left / 60), left % 60) or "open"
    action.verb = charging and "break off" or nil
    action.progress = charging and drive.charge / full or nil
    return action
end

WormholeDriveSystem = WormholeDriveSystem()

-- Near a ship of theirs that opens a wormhole the player can go along with it, whatever they fly.
require("Modules.Player.Managers.PlayerCalls"):addSource(15, function(ship)
    if WormholeDriveSystem:isBusy(ship) then return nil end
    local opener, drive = WormholeDriveSystem:companionOf(ship)
    if not opener or not drive then return nil end
    local left = math.max(0, math.ceil(chargeOf(drive) - drive.charge))
    return { id = "goAlong", text = "Wormhole to " .. farAssets():systemName(drive.to),
        value = string.format("%d:%02d", math.floor(left / 60), left % 60),
        verb = drive.takesPlayer and "stay behind" or "go along",
        run = function() drive.takesPlayer = not drive.takesPlayer or nil return true end }
end)

return WormholeDriveSystem
