local SoundBoard = require("Modules.Audio.Managers.SoundBoard")
local PowerLoop = require("Modules.Audio.Managers.PowerLoop")

---What is heard of the player's ship itself: the hum of its cabin, its engine, the groans of its hull under load,
---and its travel drive. It knows only the values in `ShipState`.
---@class ShipSound
---@overload fun(self: ShipSound): ShipSound class internal
---@overload fun(): ShipSound class external
local ShipSound = Class("ShipSound", function(self)
    local config = Config.audio.mix
    local engine = config.engine
    self.hum, self.idle, self.run = 0, 0, 0
    self.thrust = PowerLoop("EngineThrust", MixGroup.Engine, engine.thrust)
    self.boost = PowerLoop("EngineBoost", MixGroup.Engine, engine.boost)
    self.speed = PowerLoop("EngineSpeed", MixGroup.Engine, engine.speed)
    self.turn = PowerLoop("EngineTurn", MixGroup.Engine, engine.turn)
    self.charge = 0
    self.runFor = 0
    self.load, self.stressIn = 0, 0
end)

---What the sounds of a ship follow.
---@class ShipState
---@field pos Position
---@field radius number In metres
---@field thrust number 0 to 1: how hard its engine pushes, whichever way
---@field boost number 0 to 1
---@field speed number Share of its top speed
---@field turn number Share of its fastest turn
---@field travelling boolean Its travel drive carries it: the engine rests

---@param from number
---@param to number
---@param dt number
---@param time number
local function ease(from, to, dt, time)
    return from + (to - from) * (1 - math.exp(-dt / time))
end

---How deep a ship of `radius` metres sounds.
---@param radius number
---@return number pitch
function ShipSound.pitchOf(radius)
    local size = Config.audio.mix.engine.size
    if radius <= size.radius then return 1 end
    return math.max(size.lowest, 2 ^ (-size.deeper * math.log(radius / size.radius) / math.log(2)))
end

---@param state ShipState
---@param place table `Config.audio.mix.cockpit` or `outside`
---@param dt number
function ShipSound:update(state, place, dt)
    local config = Config.audio.mix
    local engine, pos = config.engine, state.pos
    local pitch, gain = ShipSound.pitchOf(state.radius), place.ship
    if self.hum == 0 then self.hum = SoundBoard:start("CabinHum", MixGroup.Engine, pos, place.hum, pitch) end
    if self.idle == 0 then self.idle = SoundBoard:start("EngineIdle", MixGroup.Engine, pos, -40, pitch) end
    SoundBoard:change(self.hum, pos, place.hum, pitch)
    SoundBoard:change(self.idle, pos, engine.idle.gain + gain, pitch, engine.idle.muffle)

    local rests = state.travelling
    local boost = rests and 0 or state.boost
    self.thrust:follow(rests and 0 or state.thrust * (1 - 0.35 * boost), dt, pos, gain, pitch)
    self.boost:follow(boost, dt, pos, gain, pitch)
    self.speed:follow(rests and 0 or math.min(1, state.speed) + boost * math.min(1, state.speed), dt, pos, gain, pitch)
    self.turn:follow(rests and 0 or math.min(1, state.turn), dt, pos, gain, pitch)

    self.stressIn = self.stressIn - dt
    local load = rests and 0 or math.max(state.boost, state.turn)
    local before = self.load
    self.load = ease(before, load, dt, 0.25)
    if before < engine.stress.load and self.load >= engine.stress.load and self.stressIn <= 0 then
        self.stressIn = engine.stress.every
        SoundBoard:play("HullStress", MixGroup.Own, 0, pos, engine.stress.gain + gain, pitch)
    end

    if self.run ~= 0 then
        local run = config.travel.run
        self.runFor = self.runFor + dt
        -- A drive that ended without telling
        if not state.travelling and self.runFor > 0.5 then return self:endRun() end
        local open = math.min(1, self.runFor / run.rise)
        SoundBoard:change(self.run, pos, run.gain + gain, run.pitch[1] + (run.pitch[2] - run.pitch[1]) * open,
            run.muffle[1] * (run.muffle[2] / run.muffle[1]) ^ open)
    end
end

---A moment of its travel drive.
---@param kind JumpEventKind
---@param pos Position
---@param seconds number|nil How long the charge takes
function ShipSound:jump(kind, pos, seconds)
    local travel = Config.audio.mix.travel
    if kind == "spool" then
        SoundBoard:stop(self.charge, 0.1)
        -- The recipe charges for five seconds; of a much shorter charge the launch cuts off the end.
        local pitch = math.max(0.85, math.min(1.2, 5 / math.max(seconds or 5, 0.1)))
        self.charge = SoundBoard:start("TravelCharge", MixGroup.Own, pos, travel.charge.gain, pitch)
    elseif kind == "abort" then
        SoundBoard:stop(self.charge, 0.35)
        self.charge = 0
    elseif kind == "depart" then
        SoundBoard:stop(self.charge, 0.15)
        self.charge = 0
        SoundBoard:play("TravelLaunch", MixGroup.Own, 0, pos, travel.launch.gain)
        if self.run == 0 then
            self.run, self.runFor = SoundBoard:start("TravelRun", MixGroup.Engine, pos, -40, travel.run.pitch[1]), 0
        end
    elseif kind == "arrive" then
        if self.run == 0 then return end
        self:endRun()
        SoundBoard:play("TravelDrop", MixGroup.Own, 0, pos, travel.drop.gain)
    end
end

---Ends the drive's run without the thump of an arrival.
function ShipSound:endRun()
    SoundBoard:stop(self.run, 0.08)
    self.run = 0
end

function ShipSound:stop()
    for _, loop in ipairs { self.thrust, self.boost, self.speed, self.turn } do loop:stop(0.4) end
    for _, voice in ipairs { self.hum, self.idle, self.run, self.charge } do SoundBoard:stop(voice, 0.4) end
    self.hum, self.idle, self.run, self.charge = 0, 0, 0, 0
    self.load, self.stressIn = 0, 0
end

return ShipSound
