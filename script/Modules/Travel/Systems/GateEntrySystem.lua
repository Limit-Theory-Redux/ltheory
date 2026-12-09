local Physics = require("Modules.Physics.Components")
local Travel = require("Modules.Travel.Components")
local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
local GateManager = require("Modules.Travel.Managers.GateManager")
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
    self:registerVars()
    self:registerEvents()
end)

-- How near a ship is told where a gate leads: in front of its mouth within `ahead` mouth radii, and
-- within `aside` of its axis. It is told again once it was farther than `again` times that.
local TELL = { ahead = 10, aside = 4, again = 1.5 }
-- The autopilot's way through a gate, in mouth radii along its axis: from the point in front of the
-- mouth (`approach`) straight to the one behind it (`past`), which the ship never reaches: crossing the
-- mouth jumps.
local THROUGH = { approach = 4, past = 3 }
-- A ship that moved this many times farther in a tick than its speed carries it was put there.
local TELEPORT = 3
local VELOCITY = Vec3f()

function GateEntrySystem:registerVars()
    ---@type LimitTheoryRedux|nil
    self.game = nil
    ---@type table<integer, Entity>|nil The gates the sides below are of
    self.gates = nil
    ---@type table<integer, number> How far in front of each gate's mouth the ship was last, by gate entity id
    self.side = {}
    ---@type { x: number, y: number, z: number, speed: number }|nil Where the ship was last, and how fast
    self.last = nil
    ---@type table<integer, boolean> The gates the ship was told of, until it leaves their approach
    self.told = {}
end

function GateEntrySystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end

---Watches the gates of `game` (a game that started).
---@param game LimitTheoryRedux
function GateEntrySystem:start(game)
    self:registerVars()
    self.game = game
end

---Stops watching (the game ended).
function GateEntrySystem:clear()
    self:registerVars()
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

---Tells the player a line on the HUD.
---@param format string
local function tell(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):notice(string.format(format, ...))
end

---The ship crossed the mouth of the gate leading to `toward`: the jump, or why not.
---@param toward integer
function GateEntrySystem:enter(toward)
    local why = self:closedWhy(toward)
    if why then return tell("The gate to %s does not open: %s", self:systemName(toward), why) end
    -- The jump flies the ship from here: an autopilot that flew it through lets go.
    AutoPilotSystem:disengage(self.game.playerShip)
    local ok, err = self.game:switchSystem(toward)
    if not ok then tell("Can't jump to %s: %s", self:systemName(toward), tostring(err)) end
end

---Has the autopilot fly the player's ship through `gate`: to the point in front of its mouth, then
---through it, which jumps (`onPreSim`). False and why when the gate can't be crossed.
---@param gate Entity A gate of the live system
---@return boolean ok
---@return string|nil why
function GateEntrySystem:flyThrough(gate)
    local game = self.game
    if not game or not game.playerShip or not GateManager:isGate(gate) then
        Log.Warn("GateEntrySystem: no gate to fly through (%s)", tostring(gate))
        return false, "there is no gate to fly through"
    end
    local toward, why = self:describe(gate)
    if why then
        Log.Info("GateEntrySystem: the gate to %d does not open: %s", toward, why)
        tell("The gate to %s does not open: %s", self:systemName(toward), why)
        return false, why
    end
    local mouth, radius = GateManager:mouthOf(gate)
    local f = gate:get(Physics.RigidBody):getRigidBody():getRot():getForward()
    local function along(k)
        return Position(mouth.x + f.x * k * radius, mouth.y + f.y * k * radius, mouth.z + f.z * k * radius)
    end
    AutoPilotSystem:engageRoute(game.playerShip, { along(THROUGH.approach), along(-THROUGH.past) }, gate)
    return true
end

---@param e EventData
function GateEntrySystem:onPreSim(e)
    local game = self.game
    if not game or not game.gates or game.loadJob or not game.playerShip then return end
    if self.gates ~= game.gates then
        -- Another system's gates: what was known of the last ones is no more.
        self.gates, self.side, self.told, self.last = game.gates, {}, {}, nil
    end
    local rbCmp = game.playerShip:get(Physics.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return end
    local p = body:getPos()
    local v = VELOCITY
    body:getVelocity(v)
    local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    local last = self.last
    self.last = { x = p.x, y = p.y, z = p.z, speed = speed }
    -- A ship moved farther than it flew (put somewhere else: a test, a jump's arrival) crossed nothing.
    if last then
        local moved = math.sqrt((p.x - last.x) ^ 2 + (p.y - last.y) ^ 2 + (p.z - last.z) ^ 2)
        if moved > TELEPORT * math.max(speed, last.speed) * e:deltaTime() then last, self.side = nil, {} end
    end
    for toward, gate in pairs(game.gates) do
        if GateManager:isGate(gate) then
            local mouth, radius = GateManager:mouthOf(gate)
            local forward = gate:get(Physics.RigidBody):getRigidBody():getRot():getForward()
            local dx, dy, dz = p.x - mouth.x, p.y - mouth.y, p.z - mouth.z
            local ahead = dx * forward.x + dy * forward.y + dz * forward.z
            local ax, ay, az = dx - forward.x * ahead, dy - forward.y * ahead, dz - forward.z * ahead
            local aside = math.sqrt(ax * ax + ay * ay + az * az)
            local before = self.side[gate.id]
            self.side[gate.id] = ahead
            if before and last and before > 0 and ahead <= 0 then
                -- Where the way from the last place to this one crosses the mouth's plane: through the
                -- ring, or past it (or a jump of the ship from one side to the other elsewhere).
                local t = before / (before - ahead)
                local cx = last.x + (p.x - last.x) * t - mouth.x
                local cy = last.y + (p.y - last.y) * t - mouth.y
                local cz = last.z + (p.z - last.z) * t - mouth.z
                if cx * cx + cy * cy + cz * cz < radius * radius then return self:enter(toward) end
            end
            local near = ahead > 0 and ahead < TELL.ahead * radius and aside < TELL.aside * radius
            if near and not self.told[gate.id] then
                self.told[gate.id] = true
                local why = self:closedWhy(toward)
                if why then
                    tell("Gate to %s: closed, %s", self:systemName(toward), why)
                else
                    tell("Gate to %s: fly through the ring to jump", self:systemName(toward))
                end
            elseif not near and self.told[gate.id]
                and (ahead > TELL.again * TELL.ahead * radius or aside > TELL.again * TELL.aside * radius) then
                self.told[gate.id] = nil
            end
        end
    end
end

return GateEntrySystem()
