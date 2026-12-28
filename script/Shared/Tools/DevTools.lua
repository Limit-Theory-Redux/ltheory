--[[
DevTools - developer actions in the running game: moving the player's ship (teleports), taking it
through gates, and a chain of gate jumps that drives the game the way a player does.

Shown only while Settings > Interface > Developer Tools is on (`GameState.ui.devTools`), or with
LTR_DEV_TOOLS=1: as rows of the map's right-click menu (`MapView:menuItems`) and as the Debug
menu of the pause menu (Views/Gameplay/Debug). The game state calls `DevTools:update(game)` once a
frame while it runs.

A gate chain jumps through `count` gates in a row, each time to a system it has not been to yet
(else any whose gate can be crossed): it waits until the game has settled in a system, flies the ship
through a gate (`GateEntrySystem:flyThrough`, the autopilot's way through the mouth, which starts
the jump as the player's flight does) and waits for the jump to arrive. Unless the chain flies the
whole way, the ship is first put in front of the gate's mouth.

    LTR_DEV_GATE_CHAIN=<n>       starts a chain of n jumps once a game runs (with LTR_AUTOSTART=1
                                 and LTR_SCENARIO=Galaxy: New Game, without the menu)
    LTR_DEV_GATE_CHAIN_FLY=1     flies to each gate from where the ship is instead
    LTR_DEV_GATE_CHAIN_QUIT=1    quits once the chain is done (or failed)
]]

local Physics = require("Modules.Physics.Components")
local Registry = require("Core.ECS.Registry")
local Celestial = require("Modules.CelestialObjects.Components")
local Constructs = require("Modules.Constructs.Components")
local StarHeat = require("Modules.CelestialObjects.StarHeat")
local NavConfig = require("Config.Navigation.NavConfig")

---@class DevTools
local DevTools = {
    ---@type table|nil The gate chain under way
    chain = nil,
    ---@type LimitTheoryRedux|nil The running game (the state that calls `update`)
    game = nil,
    -- Whether the chain of LTR_DEV_GATE_CHAIN was started.
    envChainStarted = false,
}

-- How far in front of a gate's mouth a teleport puts the ship, in mouth radii: farther out than the
-- autopilot's first point through it (GateEntrySystem's THROUGH.approach).
local GATE_APPROACH = 6
-- How far from a body a teleport puts the ship: past its bounding radius by this share, and at least
-- this many of the ship's radii.
local BODY_CLEARANCE, SHIP_RADII = 0.5, 6
-- Frames a chain waits in a system before it jumps on (the arrival settles, the map refreshes).
local SETTLE_FRAMES = 180
-- Seconds a chain waits for the ship to get through a gate before it gives up.
local GO_SECONDS = 900

---Whether the developer tools are shown.
---@return boolean
function DevTools.enabled()
    return GameState.ui.devTools == true or os.getenv("LTR_DEV_TOOLS") == "1"
end

---The game while one runs with a player's ship, else nil.
---@return LimitTheoryRedux|nil
local function game()
    local g = DevTools.game
    return g and g.playerShip and g or nil
end

---The rigid body of `entity`, or nil.
local function bodyOf(entity)
    local rb = entity and entity:get(Physics.RigidBody)
    return rb and rb:getRigidBody() or nil
end

---`v` turned round.
local function negated(v)
    return Vec3f(-v.x, -v.y, -v.z)
end

---Whether a load or a jump is under way.
local function busy(g)
    return g.historyTimelapse ~= nil or (g.loadJob ~= nil and not g.loadJob.done)
end

---The unit vector from `a` to `b`, or `fallback` when they are (almost) the same place.
local function direction(a, b, fallback)
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d < 1e-6 then return fallback end
    return Vec3f(dx / d, dy / d, dz / d)
end

---Ends what flies or holds `ship`, so that it stays where it is put, its controls the player's: a docking (its port
---is free again), the autopilot's flight and the journey or the course plotted it is for, and the drive's run.
---@param ship Entity
local function letGo(ship)
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    require("Modules.Travel.Managers.GalaxyRoute"):clear()
    PlayerDockingSystem:plot(nil)
    PlayerDockingSystem.waitingAt = nil
    require("Modules.Docking.Systems.DockingSystem"):release(ship)
    require("Modules.Constructs.Systems.AutoPilotSystem"):disengage(ship)
    require("Modules.Constructs.Systems.ControlOwnerSystem"):setManual(ship, true)
    local drive, input = ship:get(Constructs.TravelDrive), ship:get(Constructs.ControlInput)
    if input then input:setDriveRequest(Enums.TravelDriveRequest.None) end
    if not drive or drive:getState() == "idle" then return end
    drive:setState("idle")
    drive:setCurrentMult(1)
    drive:setSettleTime(0)
end

---Why the player's ship can't be put elsewhere now, or nil.
---@return string|nil
function DevTools:blocker()
    local g = game()
    if not g or not bodyOf(g.playerShip) then return "you fly no ship" end
    return busy(g) and "a jump or a load is under way" or nil
end

---Puts the player's ship at `point`, at rest, its nose along `inward`.
---@param g LimitTheoryRedux
---@param point Position
---@param inward Vec3f Unit length
---@param keepHeading boolean|nil Leaves its nose as it is
---@return boolean ok
---@return string|nil why As `blocker` says
local function put(g, point, inward, keepHeading)
    local why = DevTools:blocker()
    if why then return false, why end
    letGo(g.playerShip)
    g:placeShip(g.playerShip, point, inward, 0, keepHeading)
    return true
end

---How far from the centre of `entity` its heat ends, as the autopilot keeps off a star; 0 for anything else.
---@param entity Entity
---@return number
local function heatReach(entity)
    local luminosity = entity:get(Celestial.Star) and entity:get(Celestial.Luminosity)
    if not luminosity then return 0 end
    return StarHeat.radius(Config.game.starHeat.warn, luminosity:getLuminosity()) * NavConfig.starStandOff.warnRadii
end

---Puts the player's ship next to `entity` (a body, a station, a ship...), on the side it is on now,
---clear of the thing and at rest, facing it; outside the heat of a star.
---@param entity Entity
---@return boolean ok
---@return string|nil why
function DevTools:teleportTo(entity)
    local g = game()
    local ship, target = g and bodyOf(g.playerShip), bodyOf(entity)
    if not g or not ship then return false, self:blocker() end
    if not target then return false, "there is nothing there to be put next to" end
    local at, from = target:getPos(), ship:getPos()
    local out = direction(at, from, negated(ship:getRot():getForward()))
    local reach = target:getBoundingRadius() * (1 + BODY_CLEARANCE) + ship:getBoundingRadius() * SHIP_RADII
    reach = math.max(reach, heatReach(entity))
    local point = Position(at.x + out.x * reach, at.y + out.y * reach, at.z + out.z * reach)
    local ok, why = put(g, point, negated(out))
    if not ok then return false, why end
    Log.Info("DevTools: teleported next to %s", tostring(entity.name or entity.id))
    return true
end

---Puts the player's ship at `pos`, at rest, keeping its heading.
---@param pos Position
---@return boolean ok
---@return string|nil why
function DevTools:teleportToPoint(pos)
    local g = game()
    local ship = g and bodyOf(g.playerShip)
    if not g or not ship then return false, self:blocker() end
    local ok, why = put(g, pos, ship:getRot():getForward(), true)
    if not ok then return false, why end
    Log.Info("DevTools: teleported to %.0f, %.0f, %.0f", pos.x, pos.y, pos.z)
    return true
end

---Puts the player's ship in front of `gate`'s mouth, at rest, facing it.
---@param gate Entity
---@return boolean ok
---@return string|nil why
function DevTools:teleportToGate(gate)
    local GateManager = require("Modules.Travel.Managers.GateManager")
    local g = game()
    if not g then return false, self:blocker() end
    if not GateManager:isGate(gate) then return false, "not a gate of this system" end
    local point = GateManager:pointOnAxis(gate, GATE_APPROACH)
    local mouth = GateManager:mouthOf(gate)
    return put(g, point, direction(point, mouth, Vec3f(0, 0, 1)))
end

---Takes the player's ship through `gate` as the autopilot does, from in front of its mouth unless
---`fly` (then from where the ship is): crossing the mouth starts the jump.
---@param gate Entity
---@param fly boolean|nil
---@return boolean ok
---@return string|nil why
function DevTools:jumpThrough(gate, fly)
    local GateEntrySystem = require("Modules.Travel").EntrySystem
    if not fly then
        local ok, why = self:teleportToGate(gate)
        if not ok then return false, why end
    end
    return GateEntrySystem:flyThrough(gate)
end

---Jumps the player to the galaxy's system `systemId`, linked or not and without a gate: the jump's
---crossing as through a gate's link, from wherever the ship is.
---@param systemId integer
---@return boolean ok
---@return string|nil why
function DevTools:jumpTo(systemId)
    local g = game()
    if not g then return false, "no game is running" end
    g.devJumpAnywhere = systemId
    local ok, why = g:switchSystem(systemId)
    g.devJumpAnywhere = nil
    return ok, why
end

---Whether the history's system `id` is on a war front: a holder there at war with a neighbour's owner.
---@param model table The history
---@param id integer
---@return boolean
function DevTools.onFront(model, id)
    local here = model.systems[id]
    for _, toward in ipairs(here and here.links or {}) do
        local enemy = model.systems[toward] and model.systems[toward].owner
        for _, holding in ipairs(here.holdings or {}) do
            if enemy and holding.faction ~= enemy and model:atWar(enemy, holding.faction) then return true end
        end
    end
    return false
end

---The galaxy's system nearest the player's (fewest links, the player's own skipped) that `isIt` is true of, or nil.
---@param isIt fun(id: integer): boolean
---@return integer|nil
function DevTools:nearestSystem(isIt)
    local g = game()
    if not (g and g.galaxy and g.galaxySystem) then return nil end
    local from = g.galaxySystem
    local queue, seen, head = { from }, { [from] = true }, 1
    while head <= #queue do
        local id = queue[head]
        head = head + 1
        if id ~= from and isIt(id) then return id end
        for _, n in ipairs(g.galaxy.systems[id].links or {}) do
            if not seen[n] then
                seen[n] = true
                queue[#queue + 1] = n
            end
        end
    end
    return nil
end

---The galaxy's system on a war front nearest the player's, or nil.
---@return integer|nil
function DevTools:nearestFront()
    local genesis = require("Modules.History").Genesis
    local model = genesis and genesis.last and genesis.last.model
    if not model then return nil end
    return self:nearestSystem(function(id) return DevTools.onFront(model, id) end)
end

---The live system's gate to a system not in `visited` (else any) that can be crossed, and the system
---it leads to; nil when there is none.
---@param visited table<integer, boolean>|nil
---@return Entity|nil gate
---@return integer|nil toward
function DevTools:nextGate(visited)
    local GateEntrySystem = require("Modules.Travel").EntrySystem
    local g = game()
    local pick, pickTo
    for toward, gate in pairs(g and g.gates or {}) do
        if not GateEntrySystem:closedWhy(toward) then
            local better = not pick or (visited and visited[pickTo] and not visited[toward])
                or ((visited and visited[pickTo]) == (visited and visited[toward]) and toward < pickTo)
            if better then pick, pickTo = gate, toward end
        end
    end
    return pick, pickTo
end

---The nearest entity with `component` to the player's ship, or nil.
---@param component table
---@return Entity|nil
function DevTools:nearest(component)
    local g = game()
    local ship = g and bodyOf(g.playerShip)
    if not ship then return nil end
    local here, best, bestD = ship:getPos(), nil, nil
    for entity in Registry:view(component) do
        local body = bodyOf(entity)
        if body and entity ~= g.playerShip then
            local d = here:distance(body:getPos())
            if not bestD or d < bestD then best, bestD = entity, d end
        end
    end
    return best
end

-- GATE CHAIN

---Starts a chain of `count` gate jumps (see the file's header).
---@param count integer
---@param fly boolean|nil Fly to each gate from where the ship is
function DevTools:startChain(count, fly)
    local g = game()
    self.chain = { left = count, count = count, fly = fly, phase = "settle", frames = 0,
        visited = g and g.galaxySystem and { [g.galaxySystem] = true } or {} }
    Log.Info("DevTools: gate chain of %d jumps%s", count, fly and " (flying to each gate)" or "")
end

---Stops the gate chain.
function DevTools:stopChain()
    if self.chain then Log.Info("DevTools: gate chain stopped") end
    self.chain = nil
end

---What the gate chain is doing, for the Debug menu.
---@return string
function DevTools:chainStatus()
    local c = self.chain
    if not c then return "No gate chain" end
    return string.format("Gate chain: jump %d of %d, %s", c.count - c.left + 1, c.count, c.phase)
end

---Ends the chain, quitting with LTR_DEV_GATE_CHAIN_QUIT=1.
local function endChain(self, g, ok)
    self.chain = nil
    if os.getenv("LTR_DEV_GATE_CHAIN_QUIT") == "1" then
        g:quit(ok and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

---Moves the gate chain on: called once a frame by the game state.
---@param g LimitTheoryRedux
function DevTools:update(g)
    self.game = g
    if not self.envChainStarted and os.getenv("LTR_DEV_GATE_CHAIN") and g.playerShip and g.gates
        and not busy(g) then
        self.envChainStarted = true
        self:startChain(tonumber(os.getenv("LTR_DEV_GATE_CHAIN")) or 3, os.getenv("LTR_DEV_GATE_CHAIN_FLY") == "1")
    end
    local c = self.chain
    if not c or not g.playerShip then return end
    -- Nothing moves on while a jump, a load or the history's timelapse runs.
    if busy(g) then
        if c.phase == "going" and g.loadJob and g.loadJob.kind == "jump" then c.phase = "jumping" end
        return
    end
    if c.phase == "jumping" then
        c.visited[g.galaxySystem] = true
        c.left = c.left - 1
        Log.Info("DevTools: gate chain: arrived in %s (%d of %d)", tostring(g.galaxySystem), c.count - c.left, c.count)
        if c.left <= 0 then
            Log.Info("DevTools: gate chain done")
            return endChain(self, g, true)
        end
        c.phase, c.frames = "settle", 0
    elseif c.phase == "settle" then
        c.frames = c.frames + 1
        if c.frames < SETTLE_FRAMES then return end
        local gate, toward = self:nextGate(c.visited)
        if not gate then
            Log.Warn("DevTools: gate chain: system %s has no gate that can be crossed", tostring(g.galaxySystem))
            return endChain(self, g, false)
        end
        local ok, why = self:jumpThrough(gate, c.fly)
        if not ok then
            Log.Warn("DevTools: gate chain: can't go through the gate to %s (%s)", tostring(toward), tostring(why))
            return endChain(self, g, false)
        end
        Log.Info("DevTools: gate chain: through the gate to %s", tostring(toward))
        c.phase, c.since = "going", Engine:getTime()
    elseif c.phase == "going" and Engine:getTime() - c.since > GO_SECONDS then
        Log.Warn("DevTools: gate chain: not through the gate after %d s", GO_SECONDS)
        return endChain(self, g, false)
    end
end

return DevTools
