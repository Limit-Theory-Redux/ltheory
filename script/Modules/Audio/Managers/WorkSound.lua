local SoundBoard = require("Modules.Audio.Managers.SoundBoard")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---What is heard of the player's work and what the ship's computer calls out: the mining laser and the rock under it,
---the pulse and its echoes, docking, the radio, a missile on its way, a job done, money. It knows only the values it
---is given.
---@class WorkSound
---@overload fun(self: WorkSound): WorkSound class internal
---@overload fun(): WorkSound class external
local WorkSound = Class("WorkSound", function(self)
    self.now = 0
    self.beam, self.contact = 0, 0
    self.taken, self.empty = 0, false
    self.splinterAt, self.radioAt, self.moneyAt, self.missileAt = -math.huge, -math.huge, -math.huge, -math.huge
    ---@type table[] Echoes still to come: `{ at, pos }`
    self.echoes = {}
end)

---What the sounds of work follow.
---@class WorkState
---@field pos Position The ship's
---@field lasing boolean Its mining laser cuts rock
---@field recharging boolean The laser's capacitor is empty and refills
---@field taken number Units of ore this run took
---@field rockEmpty boolean The rock under the laser has none left
---@field missile number|nil Seconds until the nearest missile on its way hits; nil when there is none

---@param state WorkState
---@param dt number
function WorkSound:update(state, dt)
    self.now = self.now + dt
    self:mine(state)
    for i = #self.echoes, 1, -1 do
        local echo = self.echoes[i]
        if self.now >= echo.at then
            local config = Config.audio.mix.work.echo
            SoundBoard:play("ScanEcho", MixGroup.World, 0, echo.pos, config.gain, echo.pitch,
                ScaleConfig:toGameUnits(config.reach, "starSystem"))
            table.remove(self.echoes, i)
        end
    end
    if state.missile then
        local config = Config.audio.mix.signals.missile
        local wait = math.max(config.every[1], math.min(config.every[2], state.missile * config.share))
        if self.now - self.missileAt >= wait then
            self.missileAt = self.now
            SoundBoard:play("MissileWarning", MixGroup.Interface, 0, state.pos, config.gain)
        end
    end
end

---@private
---@param state WorkState
function WorkSound:mine(state)
    local config, pos = Config.audio.mix.work, state.pos
    if state.lasing and self.beam == 0 then
        self.beam = SoundBoard:start("MiningBeam", MixGroup.Own, pos, config.mining.gain)
        self.contact = SoundBoard:start("BeamContact", MixGroup.Own, pos, config.mining.contact)
    elseif not state.lasing and self.beam ~= 0 then
        self:stopMining()
    end
    if state.recharging and not self.recharging then
        SoundBoard:play("Overheat", MixGroup.Own, 0, pos, config.empty.gain)
    end
    self.recharging = state.recharging
    if state.rockEmpty and not self.empty and self.taken > 0 then
        SoundBoard:play("RockSplit", MixGroup.Own, 0, pos, config.rock.gain)
    elseif state.taken > self.taken and self.now - self.splinterAt >= config.splinter.every then
        self.splinterAt = self.now
        SoundBoard:play("RockSplit", MixGroup.Own, 0, pos, config.splinter.gain, config.splinter.pitch)
    end
    self.taken, self.empty = state.taken, state.rockEmpty
end

---@private
function WorkSound:stopMining()
    SoundBoard:stop(self.beam, 0.12)
    SoundBoard:stop(self.contact, 0.12)
    self.beam, self.contact = 0, 0
end

---The ship sends out a pulse.
---@param pos Position
function WorkSound:pulse(pos)
    SoundBoard:play("ScanPulse", MixGroup.Own, 0, pos, Config.audio.mix.work.pulse.gain)
end

---Something the pulse found answers, `order` after the first: later than the ones before it, and each a little
---higher or lower.
---@param pos Position
---@param order integer 1 for the first
function WorkSound:echo(pos, order)
    local config = Config.audio.mix.work.echo
    if order > config.most then return end
    self.echoes[#self.echoes + 1] = {
        at = self.now + config.first + (order - 1) * config.apart,
        pos = pos,
        pitch = 1 + ((order * 5) % 4 - 1.5) * 0.04,
    }
end

---@param pos Position
---@param out boolean Whether the clamps let the ship go
function WorkSound:dock(pos, out)
    local config = Config.audio.mix.work
    SoundBoard:play(out and "Undock" or "DockClamp", MixGroup.Own, 0, pos, (out and config.undock or config.dock).gain)
end

---Somebody speaks on the radio.
---@param pos Position
function WorkSound:radio(pos)
    local config = Config.audio.mix.signals.radio
    if self.now - self.radioAt < config.every then return end
    self.radioAt = self.now
    SoundBoard:play("Radio", MixGroup.Interface, 0, pos, config.gain)
end

---@param pos Position
function WorkSound:jobDone(pos)
    SoundBoard:play("JobDone", MixGroup.Interface, 0, pos, Config.audio.mix.signals.job.gain)
end

---@param pos Position
function WorkSound:money(pos)
    local config = Config.audio.mix.signals.money
    if self.now - self.moneyAt < config.every then return end
    self.moneyAt = self.now
    SoundBoard:play("Money", MixGroup.Interface, 0, pos, config.gain)
end

function WorkSound:stop()
    self:stopMining()
    self.taken, self.empty, self.recharging, self.echoes = 0, false, false, {}
end

return WorkSound
