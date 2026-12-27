-- What the modules of ships far from the camera do (`VirtualWork`), and so what the Command map and a sensor can
-- count on to hear of them. Real hulls with their default loadouts, stepped by hand in a bare physics world:
--   1. One that waits, and one in a port, draw what their modules draw idle.
--   2. One under way has its engines at full work till it is there, and idles again.
--   3. One that patrols close points works its engines all the time.
--   4. A wingman works its engines as long as its leader does, and waits with it.
--   5. Two that fight work their engines and recharge their capacitors, within what their reactors give, and stop
--      with the fight; an unarmed one with a target doesn't.
--   6. One that comes back into the scene works its engines by its controls again.
-- Logs each failed check, and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Presence/VirtualWorkTest
-- Design: doc/script/presence.md

local Application         = require("States.Application")
local Registry            = require("Core.ECS.Registry")
local Constructs          = require("Modules.Constructs.Components")
local Docking             = require("Modules.Docking.Components")
local Factions            = require("Modules.Factions.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local PresenceComponents  = require("Modules.Presence.Components")
local DormantShipSystem   = require("Modules.Presence.Systems.DormantShipSystem")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local Fitting             = require("Modules.Fitting")
local HullSignatures      = require("Modules.Sensors.HullSignatures")
local Nav                 = require("Modules.Navigation")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local ShipGenerator       = require("Modules.Constructs.Managers.Generators.ShipGenerator")
local HullClasses         = require("Shared.Economy.HullClasses")
local HullStyles          = require("Shared.Definitions.HullStyleDefs")
local ShipKinds           = require("Shared.Definitions.ShipKindDefs")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")

---@class VirtualWorkTest: Application
local VirtualWorkTest = Subclass("VirtualWorkTest", Application)

local ShipPower, PowerSystem = Fitting.ShipPower, Fitting.Systems.ShipPower
local SEED, STEP = 5791, 1 / 60
-- How far off a goal is, how far apart a patrol's points are, and how near each other two ships fly or fight,
-- in metres.
local FAR_M, CIRCLE_M, NEAR_M = 5e6, 6000, 2000
-- Longer than any ship takes between two decisions, and the longest a flight here may take.
local DECIDE_S, FLIGHT_S = 1, 3600

local function units(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function VirtualWorkTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("VirtualWorkTest: FAILED: " .. what, ...)
    end
end

---A ship of the kind as it is built, far from the camera.
---@param kindName string
---@param xM number metres
---@return Entity
function VirtualWorkTest:spawn(kindName, xM)
    local kind, hull = ShipKinds[kindName], HullClasses:sizeOf(kindName)
    local ship = ShipGenerator:create(SEED, Enums.ShipType.Fighter, {
        generation = HullStyles.generationOf(HullStyles.forFactionType(nil), kind.style or kindName), hull = hull,
        scale = Config.game.shipHulls.scale[hull], position = Position(units(xM), 0, 0), loadout = kindName,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"],
    })
    ship:add(Constructs.ControlInput())
    ship:add(Constructs.TravelDrive())
    self.world:addRigidBody(ship:get(PhysicsComponents.RigidBody):getRigidBody())
    DormantShipSystem:allow(ship)
    -- A step of flight first: its power is then left by the one who flew it, as in the game.
    PowerSystem:update(STEP)
    DormantShipSystem:sleep(ship)
    ship:get(PresenceComponents.Dormant).kindDef = kind
    self.ships[#self.ships + 1] = ship
    return ship
end

---@param seconds number
function VirtualWorkTest:step(seconds)
    local event = { deltaTime = function() return STEP end }
    for _ = 1, math.ceil(seconds / STEP) do
        DormantShipSystem:onPreSim(event)
        PowerSystem:update(STEP)
    end
end

---Destroys the ships so far, back in the scene.
function VirtualWorkTest:despawn()
    for _, ship in ipairs(self.ships) do
        DormantShipSystem:wake(ship)
        self.world:removeRigidBody(ship:get(PhysicsComponents.RigidBody):getRigidBody())
        Registry:destroyEntity(ship, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    self.ships = {}
end

---@param ship Entity
---@return number engine How hard its engines are asked to work, 0 to 1
---@return number capacitor
local function work(ship)
    local power = ShipPower.of(ship)
    return power:askedOf("engine"), power:askedOf("capacitor")
end

---@param ship Entity
---@return boolean Whether it draws what its running modules draw idle, and no more
local function idles(ship)
    local idle = 0
    local power, slots = ShipPower.of(ship), ship:get(Fitting.Components.Slots)
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        if module and module.type ~= "reactor" then idle = idle + (power:drawsOf(module)) end
    end
    return idle > 0 and math.abs(HullSignatures.drawOf(ship) - idle) < 1e-6 * idle
end

function VirtualWorkTest:runWaiting()
    local waiting, docked = self:spawn("Frigate", 0), self:spawn("Freighter", FAR_M)
    docked:add(Docking.Docking(0, 1)).phase = Enums.DockingPhase.Docked
    self:step(DECIDE_S)
    self:check(idles(waiting), "a ship that waits draws %.2f MW", HullSignatures.drawOf(waiting))
    self:check(idles(docked), "one in a port draws %.2f MW", HullSignatures.drawOf(docked))
    docked:remove(Docking.Docking)
    self:despawn()
end

function VirtualWorkTest:runUnderWay()
    local ship = self:spawn("Freighter", 0)
    self:step(DECIDE_S)
    local rest, flown = HullSignatures.drawOf(ship), 0
    local order = Nav.order(ship, Nav.Orders.MoveTo { target = Position(units(FAR_M), 0, 0) })
    self:step(DECIDE_S)
    local draw = HullSignatures.drawOf(ship)
    self:check(work(ship) == 1 and draw > 1.5 * rest, "under way it draws %.2f MW, %.2f at rest", draw, rest)
    while flown < FLIGHT_S and ship:get(Nav.Components.OrderQueue):head() == order.id do
        self:step(DECIDE_S)
        flown = flown + DECIDE_S
    end
    self:step(DECIDE_S)
    self:check(flown < FLIGHT_S and idles(ship), "there after %d s, it draws %.2f MW again", flown,
        HullSignatures.drawOf(ship))
    Log.Info("VirtualWorkTest: a freighter draws %.2f MW at rest, %.2f under way", rest, draw)
    self:despawn()
end

function VirtualWorkTest:runPatrol()
    local ship, least = self:spawn("Fighter", 0), 1
    Nav.order(ship, Nav.Orders.Patrol { points = { Position(0, 0, 0), Position(units(CIRCLE_M), 0, 0) }, loop = true })
    self:step(DECIDE_S)
    for _ = 1, 200 do
        self:step(3 * STEP)
        least = math.min(least, (work(ship)))
    end
    self:check(least == 1, "a patrol's engines never rest (%.1f)", least)
    self:despawn()
end

function VirtualWorkTest:runWing()
    local leader, wingman = self:spawn("Frigate", 0), self:spawn("Fighter", -NEAR_M)
    Nav.order(wingman, Nav.Orders.Follow { target = leader, offset = Vec3d(0, 0, -NEAR_M) })
    self:step(60)
    self:check(work(leader) == 0 and work(wingman) == 0, "a wing that waits rests its engines (%.1f)", work(wingman))
    Nav.order(leader, Nav.Orders.MoveTo { target = Position(units(FAR_M), 0, 0) })
    self:step(5)
    self:check(work(leader) == 1 and work(wingman) == 1, "under way both work theirs (%.1f)", work(wingman))
    self:step(FLIGHT_S / 4)
    self:check(work(leader) == 0 and work(wingman) == 0, "and there both rest them (%.1f)", work(wingman))
    self:despawn()
end

---@param ship Entity
---@param target Entity
---@return CombatAgentComponent
local function setOn(ship, target)
    local agent = ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, {}, nil))
    agent.target = target.id
    if not target:get(Constructs.WeaponControl) then target:add(Constructs.WeaponControl()) end
    return agent
end

function VirtualWorkTest:runFight()
    local first, second, trader = self:spawn("Frigate", 0), self:spawn("Frigate", NEAR_M), self:spawn("Freighter", 0)
    local agents = { setOn(first, second), setOn(second, first), setOn(trader, first) }
    FactionManager.engages = function() return true end
    self:step(DECIDE_S)
    FactionManager.engages = nil
    for i, ship in ipairs({ first, second }) do
        local power, engine, capacitor = ShipPower.of(ship), work(ship)
        self:check(engine == 1 and capacitor == 1 and power:getLoad() <= power:getOutput() + 1e-6,
            "frigate %d fights: engines %.1f, capacitors %.1f, %.2f of %.2f MW", i, engine, capacitor,
            power:getLoad(), power:getOutput())
    end
    local engine, capacitor = work(trader)
    self:check(engine == 0 and capacitor == 0, "an unarmed one doesn't (engines %.1f, capacitors %.1f)", engine,
        capacitor)
    Log.Info("VirtualWorkTest: a frigate draws %.2f of %.2f MW in a fight", ShipPower.of(first):getLoad(),
        ShipPower.of(first):getOutput())
    for _, agent in ipairs(agents) do agent.target = nil end
    self:step(DECIDE_S)
    self:check(idles(first) and idles(second), "after it they draw %.2f and %.2f MW", HullSignatures.drawOf(first),
        HullSignatures.drawOf(second))
    self:despawn()
end

function VirtualWorkTest:runBackInScene()
    local ship = self:spawn("Fighter", 0)
    Nav.order(ship, Nav.Orders.MoveTo { target = Position(units(FAR_M), 0, 0) })
    self:step(DECIDE_S)
    self:check(work(ship) == 1, "on its way it works its engines")
    DormantShipSystem:wake(ship)
    ship:get(Constructs.ControlInput):setThrustForward(0.25)
    ShipFlightSystem:update()
    PowerSystem:update(STEP)
    self:check(math.abs(work(ship) - 0.25) < 1e-6, "in the scene by its throttle (%.2f)", work(ship))
    self:despawn()
end

function VirtualWorkTest:onInit()
    self.passed, self.failed, self.ships = 0, 0, {}
    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
    Nav.attach(self.world)
    DormantShipSystem:attach(self.world, nil)

    self:runWaiting()
    self:runUnderWay()
    self:runPatrol()
    self:runWing()
    self:runFight()
    self:runBackInScene()

    DormantShipSystem:clear()
    Nav.detach()
    Log.Info("VirtualWorkTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return VirtualWorkTest
