local Registry            = require("Core.ECS.Registry")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents      = require("Modules.Core.Components")
local Economy             = require("Modules.Economy.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local BoostCharge         = require("Modules.Constructs.Managers.BoostCharge")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local PlayerManager       = require("Modules.Player.Managers.PlayerManager")
local PlayerStance        = require("Modules.Player.Managers.PlayerStance")
local PlayerProspecting   = require("Modules.Player.Managers.PlayerProspecting")
local RadioSystem         = require("Modules.Comms.Systems.RadioSystem")
local HudFeeds            = require("Modules.UI.HudFeeds")
local CombatEvents        = require("Shared.Helpers.CombatEvents")
local JumpEvents          = require("Shared.Helpers.JumpEvents")
local ScreenEvents        = require("Shared.Helpers.ScreenEvents")
local WorldEvents         = require("Shared.Helpers.WorldEvents")
local SoundVolumes        = require("Shared.Audio.SoundVolumes")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local SoundBoard          = require("Modules.Audio.Managers.SoundBoard")
local PowerLoop           = require("Modules.Audio.Managers.PowerLoop")
local ShipSound           = require("Modules.Audio.Managers.ShipSound")
local FightSound          = require("Modules.Audio.Managers.FightSound")
local WorkSound           = require("Modules.Audio.Managers.WorkSound")
local BattleMusic         = require("Modules.Audio.Managers.BattleMusic")
local ScreenSound         = require("Modules.Audio.Managers.ScreenSound")

---What is heard of the game. Once a frame it puts the ears where the camera is, reads the player's ship and hands
---plain values to those who make the sounds: `ShipSound` its engine, `FightSound` the fight, `WorkSound` work and
---signals, `ScreenSound` the screens, `BattleMusic` the music of a fight. Moments come to it from the event hubs
---(`CombatEvents`, `JumpEvents`, `ScreenEvents`, `WorldEvents`). How everything is played: `Config.audio.mix`.
---
---`prepare` makes the sounds, and from then on the screens are heard, without a game too. `enable` adds the world
---for every game, and `disable` takes it away when the game ends. It changes nothing in the game, and does nothing
---without an output device or in a run nobody listens to.
---@class SoundSystem
---@overload fun(self: SoundSystem): SoundSystem class internal
---@overload fun(): SoundSystem class external
local SoundSystem = Class("SoundSystem", function(self)
    -- The drive runs on through a jump's lane (`GameState.lane`).
    self.runsInLane = true
    self.game = nil
    self.subscribed = false
    self:registerVars()
end)

---@private
function SoundSystem:registerVars()
    self.now = 0
    -- Its number once it has been read in this game: before, `state` has no place to play anything at.
    self.shipId = nil
    ---@type ShipState | WorkState
    self.state = { radius = 0, thrust = 0, boost = 0, speed = 0, turn = 0, travelling = false, lasing = false,
        recharging = false, taken = 0, rockEmpty = false }
    self.place = nil
    self.stunned = false
    self.front = false
    self.dipAt = -math.huge
    -- What was there last frame, to notice what is new.
    self.sweepAt, self.foundAt, self.calls, self.credits = nil, nil, nil, nil
    self.rock = nil
    -- Others' engines near the ear: ship id -> PowerLoop, and the search for the nearest.
    self.others, self.nearest, self.searchIn = {}, {}, 0
end

---@private
function SoundSystem:registerEvents()
    self.subscribed = true
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    CombatEvents:subscribe(self.fight)
    ScreenEvents:subscribe(self.screen)
    JumpEvents:subscribe(function(kind, ship, pos) self:onJump(kind, ship, pos) end)
    local function mine(ship) return self.game ~= nil and ship ~= nil and ship.id == self.shipId end
    WorldEvents:subscribe("Docked", function(event)
        if mine(event.ship) then self.work:dock(self.state.pos, false) end
    end)
    WorldEvents:subscribe("Undocked", function(event)
        if mine(event.ship) then self.work:dock(self.state.pos, true) end
    end)
    WorldEvents:subscribe("MissionEnded", function(event)
        if self.shipId and event.outcome == "complete" then self.work:jobDone(self.state.pos) end
    end)
    WorldEvents:subscribe("ContractEnded", function(event)
        if mine(event.ship) and event.why == "served" then self.work:jobDone(self.state.pos) end
    end)
    WorldEvents:subscribe("SystemScanned", function()
        if self.shipId then self.work:pulse(self.state.pos) end
    end)
end

---Whether anybody listens to this run.
---@return boolean
local function heard()
    return GameState.audio.manager:hasDevice()
        and not os.getenv("LTHEORY_MUTE") and not os.getenv("LTHEORY_BACKGROUND")
end

---Has the sounds made in the background, and lets the screens be heard as soon as they are.
---@return boolean heard Whether anybody listens
function SoundSystem:prepare()
    if not heard() then return false end
    SoundBoard:load()
    if not self.ship then
        self.ship, self.fight, self.work, self.screen = ShipSound(), FightSound(), WorkSound(), ScreenSound()
        self.battle = BattleMusic()
        self.fight.isFoe = function(ship)
            local entity = self.game and self.game.playerShip and Registry:alive(ship)
            return entity ~= nil and PlayerStance.of(entity, self.game.playerShip) == "hostile"
        end
        self.fight.locate = function(ship) return self:placeOf(ship) end
    end
    -- Subscribed once and for good: the bus may still hold an event of this frame for a subscription that is gone.
    if not self.subscribed then self:registerEvents() end
    return true
end

---A star system is about to be built, behind a loading screen: the music of its first battle is made meanwhile.
function SoundSystem:expectSystem()
    if self:prepare() then self.battle:prepare(true) end
end

---Starts to play what is heard of `game` (its `playerShip`, `player`, `mapMode` and `dockedView` are read every
---frame).
---@param game table
function SoundSystem:enable(game)
    if not self:prepare() then return end
    self:leave()
    self:registerVars()
    self.game = game
end

---The system around the ship goes: only the ship itself is heard on.
function SoundSystem:leave()
    if not self.game then return end
    if self.front then
        self.front = false
        GameState.audio.manager:setGroupVolume(MixGroup.World, 1, 200)
        GameState.audio.manager:setGroupVolume(MixGroup.Distant, 1, 200)
    end
    self.fight:stop()
    self.battle:stop(2)
    self.work:stop()
    for id, loop in pairs(self.others) do
        loop:stop()
        self.others[id] = nil
    end
end

---Everything falls silent.
function SoundSystem:disable()
    if not self.game then return end
    self:leave()
    self.game, self.shipId = nil, nil
    self.ship:stop()
    SoundVolumes.hold(false)
    GameState.audio.manager:update(0)
end

---@param ship Entity|integer
---@return RigidBody|nil
local function bodyOf(ship)
    local entity = Registry:alive(ship)
    local component = entity and entity:get(PhysicsComponents.RigidBody)
    return component and component:getRigidBody() or nil
end

---@private
---@param ship Entity|integer
---@return Position|nil
function SoundSystem:placeOf(ship)
    local body = bodyOf(ship)
    return body and body:getPos() or nil
end

---@param e EventData
function SoundSystem:onPreRender(e)
    local audio = GameState.audio.manager
    local dt = math.min(e:deltaTime(), 0.1)
    local game = self.game
    self.screen:update(game ~= nil and not GameState.paused and self:showsScreen(game), Engine:getTime())
    if not game then
        audio:update(dt)
        return
    end
    SoundVolumes.hold(GameState.paused == true)
    local body = game.playerShip and bodyOf(game.playerShip)
    if not body or GameState.paused then
        audio:update(dt)
        return
    end
    self.now = self.now + dt
    self:readShip(game.playerShip, body)
    self.shipId = game.playerShip.id
    local ear = self:placeEar(game, body)

    local health = game.playerShip:get(CoreComponents.Health)
    self.fight:update(dt, tonumber(self.shipId), health and health:getMaxHealth(), ear)
    self.ship:update(self.state, self.place, dt)
    self:hearWork()
    self.work:update(self.state, dt)
    self:hearOthers(ear, dt)
    local fierce, foes = self.fight:fierceness()
    local whole = health and health:getMaxHealth() or 0
    self.battle:update(dt, fierce, foes, whole > 0 and health:getCurrentHealth() / whole or 1, ear)
    self:mix(audio)
    audio:update(dt)
end

---@private
---Whether the game shows a screen instead of the world: the map and the menu's tabs, or a station's screens.
---@param game table
---@return boolean
function SoundSystem:showsScreen(game)
    if (game.mapMode or 0) ~= 0 then return true end
    return game.dockedView == true
        and require("UI.HmGui.Views.Gameplay.Docked.DockedScreen").isOpen()
end

---@private
---What the sounds follow, from the player's ship.
---@param ship Entity
---@param body RigidBody
function SoundSystem:readShip(ship, body)
    local state = self.state
    state.pos = body:getPos()
    state.radius = body:getBoundingRadius() / ScaleConfig:toGameUnits(1, "starSystem")

    local drive = ship:get(ConstructComponents.TravelDrive)
    state.travelling = GameState.lane ~= nil or (drive ~= nil and drive:isActive())
    local input = ship:get(ConstructComponents.ControlInput)
    if input then
        local side = math.max(math.abs(input:getThrustRight()), math.abs(input:getThrustUp())) * 0.6
        state.thrust = math.min(1, math.max(math.abs(input:getThrustForward()), side))
        state.boost = state.thrust > 0.05 and Math.Clamp01(input:getBoost()) or 0
        if state.boost > 0 then state.boost = state.boost * BoostCharge.shareOf(ship) end
    else
        state.thrust, state.boost = 0, 0
    end
    state.speed = ShipFlightSystem:getSpeed(ship) / ConstructComponents.FlightProfile.ProfileOf(ship).maxSpeed
    local pitch, yaw, roll = ShipFlightSystem:getTurnRates(ship)
    local topPitch, topYaw, topRoll = ShipFlightSystem:maxTurnRates(ship)
    state.turn = topPitch > 0
        and math.max(math.abs(pitch) / topPitch, math.abs(yaw) / topYaw, 0.7 * math.abs(roll) / topRoll) or 0
end

---@private
---The ears are at the camera; in a map or a docked screen, which show no place, in the ship.
---@param game table
---@param body RigidBody
---@return Position
function SoundSystem:placeEar(game, body)
    local audio, config = GameState.audio.manager, Config.audio.mix
    local ear, facing
    local inside = game.player ~= nil and game.player:getMode() == Enums.CameraMode.FirstPerson
    if (game.mapMode or 0) ~= 0 or game.dockedView then
        ear, facing, inside = self.state.pos, body:getRot(), true
    else
        ear, facing = CameraManager:getEye(), CameraManager:getViewRot()
    end
    audio:setListenerPos(ear)
    audio:setListenerRot(facing)
    local place = inside and config.cockpit or config.outside
    if place ~= self.place then
        self.place = place
        audio:setRoom(place.room.gain, place.room.size, 300)
        if not self.stunned then self:open(250) end
    end
    return ear
end

---@private
---Lets the world be heard as the place lets it.
---@param fadeMs integer
function SoundSystem:open(fadeMs)
    local audio = GameState.audio.manager
    audio:setGroupMuffle(MixGroup.World, self.place.world, fadeMs)
    audio:setGroupMuffle(MixGroup.Distant, self.place.world, fadeMs)
    audio:setGroupMuffle(MixGroup.Engine, self.place.engine, fadeMs)
    audio:setGroupMuffle(MixGroup.Music, 20000, fadeMs)
end

---@private
---The mix follows the fight: the soundtrack steps back in it, the world too while the player shoots or is hit, and a
---heavy blow dulls the ears for a moment.
---@param audio Audio
function SoundSystem:mix(audio)
    local config, fight = Config.audio.mix, self.fight
    local step = config.music.fight
    if self.battle:leads() then
        -- The battle's own music doesn't step back: what is left of a step ends at once.
        if self.dipAt > -math.huge then audio:dipMusic(0, 0, 0, 400) end
        self.dipAt = -math.huge
    elseif fight.now - fight.foughtAt < 0.5 and self.now - self.dipAt > 0.5 then
        self.dipAt = self.now
        audio:dipMusic(step.dip, step.down * 1000, step.hold * 1000, step.back * 1000)
    end
    local front = fight.now - fight.foughtAt < config.front.hold
    if front ~= self.front then
        self.front = front
        local volume = front and 10 ^ (config.front.under / 20) or 1
        local fadeMs = (front and config.front.down or config.front.back) * 1000
        audio:setGroupVolume(MixGroup.World, volume, fadeMs)
        audio:setGroupVolume(MixGroup.Distant, volume, fadeMs)
    end
    local stunned = fight.now - fight.stunnedAt < config.stun.hold
    if stunned == self.stunned then return end
    self.stunned = stunned
    if not stunned then return self:open(config.stun.back * 1000) end
    local down = config.stun.down * 1000
    for _, group in ipairs { MixGroup.World, MixGroup.Distant, MixGroup.Engine, MixGroup.Music } do
        audio:setGroupMuffle(group, config.stun.muffle, down)
    end
end

---@private
---Notices what is new in the player's work: ore, the pulse, calls, money, missiles.
function SoundSystem:hearWork()
    local state, work = self.state, self.work
    local mining = self.game.playerShip:get(Economy.Mining)
    state.lasing = mining ~= nil and mining.lasing == true and not mining.done
    state.recharging = mining ~= nil and mining.recharging == true
    state.taken = mining and mining.taken or 0
    -- The laser goes off as the rock runs out, and the run may end with it: the rock is looked at on.
    self.rock = mining and mining.rock or self.rock
    local rock = Registry:alive(self.rock)
    local ore = rock and rock:get(Economy.Quantity)
    state.rockEmpty = ore ~= nil and ore:getQuantity() <= 0

    if PlayerProspecting.sweepAt ~= self.sweepAt then
        self.sweepAt = PlayerProspecting.sweepAt
        if self.sweepAt then work:pulse(state.pos) end
    end
    if PlayerProspecting.foundAt ~= self.foundAt then
        self.foundAt = PlayerProspecting.foundAt
        for i, find in ipairs(self.foundAt and PlayerProspecting.found or {}) do
            local pos = self:placeOf(find.rock)
            if pos then work:echo(pos, i) end
        end
    end

    if self.calls and RadioSystem.count > self.calls and GameState.ui.hudRadio ~= "off" then work:radio(state.pos) end
    self.calls = RadioSystem.count

    local credits = PlayerManager:credits()
    local before = self.credits
    -- Interest and wages trickle in; what is worth a sound is a sum.
    if before and credits - before >= math.max(50, before * 0.002) then work:money(state.pos) end
    self.credits = credits

    local missiles = HudFeeds.missiles
    state.missile = missiles and missiles.impact or nil
end

---@private
---@param kind JumpEventKind
---@param ship Entity
---@param pos Position
function SoundSystem:onJump(kind, ship, pos)
    if not self.game or not self.game.playerShip then return end
    if ship.id == self.game.playerShip.id then
        return self.ship:jump(kind, pos, Config.game.travelDrive.chargeRequired)
    end
    if kind ~= "depart" and kind ~= "arrive" then return end
    local body, config = bodyOf(ship), Config.audio.mix.travel.others
    local reach = math.max(ScaleConfig:toGameUnits(config.least, "starSystem"),
        (body and body:getBoundingRadius() or 0) * config.reach)
    SoundBoard:play(kind == "depart" and "TravelLaunch" or "TravelDrop", MixGroup.World, 0, pos, config.gain, 1, reach)
end

---@private
---Others' engines: the few ships nearest to the ear are looked for now and then, and heard as they burn.
---@param ear Position
---@param dt number
function SoundSystem:hearOthers(ear, dt)
    local config = Config.audio.mix.engine.others
    self.searchIn = self.searchIn - dt
    if self.searchIn <= 0 then
        self.searchIn = config.every
        self:findOthers(ear, config)
    end
    for id, loop in pairs(self.others) do
        local ship = self.nearest[id] and Registry:alive(id)
        local body = ship and bodyOf(ship)
        local input = body and ship:get(ConstructComponents.ControlInput)
        if input then
            local radius = body:getBoundingRadius()
            local pitch = ShipSound.pitchOf(radius / ScaleConfig:toGameUnits(1, "starSystem"))
            local power = 0.25 + 0.75 * Math.Clamp01(math.abs(input:getThrustForward()))
            loop:follow(power, dt, body:getPos(), config.gain, pitch, radius * config.reach)
        else
            loop:stop()
            self.others[id] = nil
        end
    end
end

---@private
---@param ear Position
---@param config table
function SoundSystem:findOthers(ear, config)
    local nearest, count = {}, 0
    for ship in Registry:iterEntities(ConstructComponents.ControlInput) do
        local body = ship.id ~= self.shipId and bodyOf(ship)
        if body then
            local pos, reach = body:getPos(), body:getBoundingRadius() * config.reach
            local dx, dy, dz = pos.x - ear.x, pos.y - ear.y, pos.z - ear.z
            -- How far it is in its own reaches: a big ship far off is as loud as a small one close by.
            local far = (dx * dx + dy * dy + dz * dz) / (reach * reach)
            if far < 900 then
                local id = tonumber(ship.id)
                if count < config.most then
                    nearest[id], count = far, count + 1
                else
                    local worst, at = far, nil
                    for other, distance in pairs(nearest) do
                        if distance > worst then worst, at = distance, other end
                    end
                    if at then nearest[at], nearest[id] = nil, far end
                end
            end
        end
    end
    self.nearest = nearest
    for id in pairs(nearest) do
        if not self.others[id] then
            self.others[id] = PowerLoop("EngineThrust", MixGroup.World, Config.audio.mix.engine.thrust)
        end
    end
end

return SoundSystem()
