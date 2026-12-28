local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Travel = require("Modules.Travel.Components")
local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
local GateManager = require("Modules.Travel.Managers.GateManager")
local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
local GalaxyGates = require("Shared.Galaxy.GalaxyGates")

-- Design: ai/inter-system-travel.md

---Takes the player's ship through the live system's gates (`game.gates`): a ship that crosses a gate's
---mouth outward (from the system's side, within its clear way) jumps to the system the gate leads to
---(`LimitTheoryRedux:switchSystem`) when the link can be crossed, and is told why not when it can't. A
---ship drawing near a gate's front is told where it leads, and the autopilot can fly it through
---(`flyThrough`). Runs at PreSim while a game with a galaxy runs and nothing is being built or saved;
---one ship against a handful of gates.
---@class GateEntrySystem
---@overload fun(self: GateEntrySystem): GateEntrySystem class internal
---@overload fun(): GateEntrySystem class external
local GateEntrySystem = Class("GateEntrySystem", function(self)
    self:reset(nil)
    self.game = nil
    self:registerEvents()
end)

-- How near a ship is told where a gate leads: in front of its mouth within `ahead` mouth radii, and
-- within `aside` of its axis. It is told again once it was farther than `again` times that.
local TELL = { ahead = 10, aside = 4, again = 1.5 }
-- The autopilot's way through a gate, in mouth radii along its axis: from the point in front of the
-- mouth (`approach`) straight to the one behind it (`past`), which the ship never reaches: crossing the
-- mouth jumps.
local THROUGH = { approach = 4, past = 3 }
-- The wormhole opens in the mouth of a gate a ship is this near the front of (mouth radii along its axis and off
-- it), and closes once the ship is so much farther off, or behind it.
local MOUTH = { ahead = 4, aside = 1.6, again = 2 }
-- A ship that moved this many times farther in a tick than its speed carries it was put there.
local TELEPORT = 3
local VELOCITY = Vec3f()

---Forgets what was known of the gates watched so far, and watches `gates` (a system's, or none).
---@param gates table<integer, Entity>|nil
function GateEntrySystem:reset(gates)
    ---@type table<integer, Entity>|nil The gates watched
    self.gates = gates
    ---@type table<integer, { mouth: Position, radius: number, forward: Vec3f }> Each gate's mouth and axis, by gate entity id (gates stay where they are built)
    self.frames = {}
    ---@type table<integer, number> How far in front of each gate's mouth the ship was last, by gate entity id
    self.side = {}
    ---@type { x: number, y: number, z: number, speed: number }|nil Where the ship was last, and how fast
    self.last = nil
    ---@type table<integer, boolean> The gates the ship was told of, until it leaves their approach
    self.told = {}
    ---@type { toward: integer, action: PlayerAction }|nil The toll of the gate the ship is near the front of
    self.asking = nil
    ---@type { toward: integer, gate: Entity, lane: LaneScene }|nil The wormhole open in a gate (`LaneScene:openIn`)
    self:closeMouth()
end

---Closes the wormhole open in a gate's mouth, if there is one: the ship turned from it, or jumps another way.
function GateEntrySystem:closeMouth()
    if not self.mouth then return end
    self.mouth.lane:close()
    require("Modules.Travel.Systems.GateGuideSystem"):showHorizons(nil, self.mouth.gate)
    self.mouth = nil
end

---The wormhole open in the mouth of the gate to `toward`, for the jump that flies into it; nil when there is none.
---@param toward integer
---@return LaneScene|nil
function GateEntrySystem:takeMouth(toward)
    local natural = self.gates and GateManager:naturalAt(self.gates[toward])
    if natural then return require("Modules.Travel.Systems.OwnWormholeSystem"):handOver(natural) end
    local mouth = self.mouth
    if not mouth or mouth.toward ~= toward then return nil end
    self.mouth = nil
    return mouth.lane
end

---Whether the wormhole in the mouth of the gate to `toward` is to stand open for the player's ship: it is near its
---front, or was until it is some way farther off, and the gate can be crossed.
---@return boolean
function GateEntrySystem:opensFor(toward, frame, ahead, aside)
    local mouth, radius = self.mouth, frame.radius
    local reach = mouth and mouth.toward == toward and MOUTH.again or 1
    return ahead > 0 and ahead < reach * MOUTH.ahead * radius and aside < reach * MOUTH.aside * radius
        and (reach > 1 or not self:closedWhy(toward))
end

---Holds the wormhole in the mouth of `gate` open (nil: none), one at a time: it opens whole by itself, and one in
---another gate closes first.
---@param gate Entity|nil
function GateEntrySystem:tendMouth(gate)
    local GateGuideSystem = require("Modules.Travel.Systems.GateGuideSystem")
    -- One nobody made stands open by itself.
    if gate and GateManager:naturalAt(gate) then gate = nil end
    local mouth = self.mouth
    if mouth and mouth.gate ~= gate then
        mouth.lane:setOpen(false)
        if mouth.lane.width <= 0 or not Registry:hasEntity(mouth.gate) then
            self:closeMouth()
        else
            GateGuideSystem:showHorizons(1 - mouth.lane.width, mouth.gate)
        end
        return
    end
    if not gate then return end
    if not mouth then
        local toward, frame = gate:get(Travel.Gate).toward, self:frameOf(gate)
        local LaneScene = require("Modules.Travel.Managers.LaneScene")
        local game = self.game
        local at, _, ring = GateManager:mouthOf(gate)
        mouth = { toward = toward, gate = gate, lane = LaneScene() }
        mouth.lane:openIn({ mouth = at, ring = ring, inward = frame.forward, entity = gate },
            game:starLightOf(game.galaxy.systems[toward]), LaneScene.seedOf(game.galaxySystem, toward))
        self.mouth = mouth
    end
    mouth.lane:setOpen(true)
    GateGuideSystem:showHorizons(1 - mouth.lane.width, gate)
end

function GateEntrySystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Watches the gates of `game` (a game that started).
---@param game LimitTheoryRedux
function GateEntrySystem:start(game)
    self:reset(nil)
    self.game = game
end

---Stops watching (the game ended).
function GateEntrySystem:clear()
    self:reset(nil)
    GatePassageSystem:clear()
    require("Modules.Travel.Systems.WormholeDriveSystem"):clear()
    self.game = nil
end

---The name of the galaxy's system `id`.
---@param id integer
---@return string
function GateEntrySystem:systemName(id)
    local system = self.game.galaxy.systems[id]
    return system and system.name or ("system " .. tostring(id))
end

---Why the link from the live system to `toward` can't be crossed, or nil when it can.
---@param toward integer
---@return string|nil
function GateEntrySystem:closedWhy(toward)
    local gates = GateManager.gates
    local here = gates and gates:between(self.game.galaxySystem, toward)
    if not here then return "it leads nowhere" end
    if not GalaxyGates.works(here) then return "it is " .. here.state end
    local far = gates.list[here.peer]
    if far and not GalaxyGates.works(far) then return "the gate at the far end is " .. far.state end
    return nil
end

---What a gate is to the player: the system it leads to, and why it can't be crossed (nil when it can).
---@param gate Entity A gate
---@return integer toward, string|nil closed
function GateEntrySystem:describe(gate)
    local toward = gate:get(Travel.Gate).toward
    if not self.game then return toward, "no game is running" end
    return toward, self:closedWhy(toward)
end

---The toll for crossing to `toward`, and the history faction it is paid to.
---@param toward integer
---@return number toll, integer|nil owner
function GateEntrySystem:tollOf(toward)
    local gates = GateManager.gates
    if not gates then return 0, nil end
    return gates:tollOf(self.game.galaxySystem, toward)
end

---Tells the player a line on the HUD.
---@param format string
local function tell(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, ...)
end

---Tells the player that the gate to `toward` does not open, and why.
---@param toward integer
---@param why string
function GateEntrySystem:tellClosed(toward, why)
    tell("The %s to %s does not open: %s", self:wayWord(toward), self:systemName(toward), why)
end

---What the way to `toward` is called: a gate, or a wormhole nobody made.
---@param toward integer
---@return string
function GateEntrySystem:wayWord(toward)
    local record = GateManager:recordOf(self.game and self.game.gates and self.game.gates[toward])
    return record and record.isNatural and "wormhole" or "gate"
end

---The ship crossed the mouth of the gate leading to `toward`: the jump, its toll paid, or why not.
---@param toward integer
function GateEntrySystem:enter(toward)
    local why = self:closedWhy(toward)
    if why then return self:tellClosed(toward, why) end
    -- The jump flies the ship from here: an autopilot that flew it through lets go.
    AutoPilotSystem:disengage(self.game.playerShip)
    local toll, owner = self:tollOf(toward)
    local ok, err = self.game:switchSystem(toward, true)
    if not ok then return tell("Can't jump to %s: %s", self:systemName(toward), tostring(err)) end
    self.asking = nil
    require("Modules.Factions.Systems.PirateRealmSystem"):payToll(toll, owner)
end

---Has the autopilot fly the player's ship through `gate`: to the point in front of its mouth, then
---through it, which jumps (`onPreSim`). False and why when the gate can't be crossed.
---@param gate Entity A gate of the live system
---@return boolean ok
---@return string|nil why
function GateEntrySystem:flyThrough(gate)
    local game = self.game
    if not game or not game.playerShip or not GateManager:isGate(gate) then
        return false, "there is no gate to fly through"
    end
    local toward, why = self:describe(gate)
    if why then
        self:tellClosed(toward, why)
        return false, why
    end
    AutoPilotSystem:engageRoute(game.playerShip,
        { GateManager:pointOnAxis(gate, THROUGH.approach), GateManager:pointOnAxis(gate, -THROUGH.past) }, gate)
    return true
end

---The mouth and axis of `gate`, read once per system.
---@param gate Entity
function GateEntrySystem:frameOf(gate)
    local frame = self.frames[gate.id]
    if not frame then
        local mouth, radius, forward = GateManager:frameOf(gate)
        frame = { mouth = mouth, radius = radius, forward = forward }
        self.frames[gate.id] = frame
    end
    return frame
end

---Whether the way from `last` to `p` crosses the mouth's plane (from `before` in front to `ahead`
---behind) within its ring.
local function throughRing(frame, last, p, before, ahead)
    local t = before / (before - ahead)
    local m = frame.mouth
    local cx = last.x + (p.x - last.x) * t - m.x
    local cy = last.y + (p.y - last.y) * t - m.y
    local cz = last.z + (p.z - last.z) * t - m.z
    return cx * cx + cy * cy + cz * cz < frame.radius * frame.radius
end

---Tells where the gate to `toward` leads when the ship comes near its front (`ahead` and `aside` of
---its mouth), once until the ship has left its approach.
function GateEntrySystem:tellNear(gate, toward, frame, ahead, aside)
    local radius = frame.radius
    local near = ahead > 0 and ahead < TELL.ahead * radius and aside < TELL.aside * radius
    if near and not self.told[gate.id] then
        self.told[gate.id] = true
        local why = self:closedWhy(toward)
        if why then
            tell("Gate to %s: closed, %s", self:systemName(toward), why)
        elseif self:wayWord(toward) == "wormhole" then
            tell("Wormhole to %s: fly into it to cross", self:systemName(toward))
        else
            tell("Gate to %s: fly through the ring to jump", self:systemName(toward))
            self:askToll(toward)
        end
    elseif not near and self.told[gate.id]
        and (ahead > TELL.again * TELL.ahead * radius or aside > TELL.again * TELL.aside * radius) then
        self.told[gate.id] = nil
        if self.asking and self.asking.toward == toward then self.asking = nil end
    end
end

---Shows the toll of the gate to `toward` on the action line until the ship has left its approach.
---@param toward integer
function GateEntrySystem:askToll(toward)
    local toll, owner = self:tollOf(toward)
    if toll <= 0 then return end
    local realm = owner and require("Modules.Factions.Systems.LawSystem"):realmName(owner)
    self.asking = { toward = toward, action = { id = "payToll",
        text = realm and "Toll to " .. realm or "Toll", value = string.format("%d cr", toll) } }
end

---What the action line shows of the gate ahead (`PlayerActions`): the toll that crossing it costs. Flying
---through pays it, so it has no key.
---@return PlayerAction|nil
function GateEntrySystem:action()
    return self.asking and self.asking.action or nil
end

---The ship came out of `gate`, whose name and way it knows: it is told of it again only once it has left
---its approach. The toll for going straight back is shown all the same, as crossing takes it.
---@param gate Entity A gate of the live system
function GateEntrySystem:cameOutOf(gate)
    if self.gates ~= self.game.gates then self:reset(self.game.gates) end
    self.told[gate.id] = true
    local toward = gate:get(Travel.Gate).toward
    if not self:closedWhy(toward) then self:askToll(toward) end
end

---Whether the ship flew to `p` from where it was last, rather than being moved (put somewhere else: a
---test, a jump's arrival), which crosses nothing.
---@param p Position
---@param speed number
---@param dt number
---@return boolean
function GateEntrySystem:flewTo(p, speed, dt)
    local last = self.last
    if not last then return false end
    local moved = math.sqrt((p.x - last.x) ^ 2 + (p.y - last.y) ^ 2 + (p.z - last.z) ^ 2)
    if moved <= TELEPORT * math.max(speed, last.speed) * dt then return true end
    self.side = {}
    return false
end

---Keeps where the ship is, and how fast, for the next tick.
---@param p Position
---@param speed number
function GateEntrySystem:remember(p, speed)
    local last = self.last or {}
    last.x, last.y, last.z, last.speed = p.x, p.y, p.z, speed
    self.last = last
end

---@param e EventData
function GateEntrySystem:onPreSim(e)
    local game = self.game
    if not game or not game.gates or game.loadJob or not game.playerShip then return end
    -- (A system on its own, without a galaxy, has no gates to keep up.)
    if game.galaxy then
        local genesis = require("Modules.History").Genesis.last
        GateManager:renew(game, genesis and genesis.model)
    end
    -- Another system's gates: what was known of the last ones is no more.
    if self.gates ~= game.gates then self:reset(game.gates) end
    local rbCmp = game.playerShip:get(Physics.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return end
    local p = body:getPos()
    body:getVelocity(VELOCITY)
    local v = VELOCITY
    local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    local flew, last = self:flewTo(p, speed, e:deltaTime()), self.last
    local opens = nil
    for toward, gate in pairs(game.gates) do
        if GateManager:isGate(gate) then
            local frame = self:frameOf(gate)
            local f, m = frame.forward, frame.mouth
            local dx, dy, dz = p.x - m.x, p.y - m.y, p.z - m.z
            local ahead = dx * f.x + dy * f.y + dz * f.z
            local before = self.side[gate.id]
            self.side[gate.id] = ahead
            if flew and before and before > 0 and ahead <= 0 and throughRing(frame, last, p, before, ahead) then
                return self:enter(toward)
            end
            local ax, ay, az = dx - f.x * ahead, dy - f.y * ahead, dz - f.z * ahead
            local aside = math.sqrt(ax * ax + ay * ay + az * az)
            self:tellNear(gate, toward, frame, ahead, aside)
            if self:opensFor(toward, frame, ahead, aside) then opens = gate end
        end
    end
    GateManager:tendNatural(game.gates)
    -- For the player's ship before the others'.
    self:tendMouth(opens or GatePassageSystem:gateInUse())
    self:remember(p, speed)
end

return GateEntrySystem()
