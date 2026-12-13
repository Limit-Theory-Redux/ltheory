local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local MusicPlayer = require("Shared.Audio.MusicPlayer")

--- Drives the Rust Kira procedural soundtrack (`Audio:startProceduralMusic` /
--- `setProceduralMusicState`) from live game state:
---   * Ambient space drones & modal chords seeded per star system + hostility
---   * Sparse starlight plucks during calm exploration
---   * Dramatic synth bass pulse, sub-kick & arpeggio during combat
---   * Shimmering harmonic swell during warp, industrial groove when docked
--- Each state rotates through variations on its theme inside the synth: free
--- flight moves between arp movements, each warp engage and each docking picks
--- a new style or groove, and each fight picks a new section arrangement.
---@class MusicDirector
local MusicDirector = {
    active = false,
    intensity = 0.0,
    prevPool = nil,
}

local function clamp(x, a, b)
    if x < a then return a end
    if x > b then return b end
    return x
end

local function hashSeed(val)
    local s = tostring(val or 1)
    local h = 2166136261
    for i = 1, #s do
        h = (h * 16777619 + s:byte(i)) % 2147483647
    end
    return h == 0 and 1 or h
end

--- Start the procedural soundtrack (stopping any queued static tracks).
---@param game table Meridian
function MusicDirector:start(game)
    local audio = game and game.audio
    if not audio or not audio.startProceduralMusic then return end
    MusicPlayer:clearQueue()
    local vol = MusicPlayer:getEffectiveVolume()
    if audio:startProceduralMusic(vol) then
        self.active = true
        self.intensity = 0.0
        self.prevPool = nil
    end
end

--- Stop the procedural soundtrack (e.g. returning to main menu).
---@param game table Meridian
function MusicDirector:stop(game)
    self.active = false
    self.intensity = 0.0
    self.prevPool = nil
    local audio = game and game.audio
    if audio and audio.stopProceduralMusic then
        audio:stopProceduralMusic()
    end
end

--- Update live synth parameters from the player's current situation.
---@param game table Meridian
---@param dt number
function MusicDirector:update(game, dt)
    if not self.active then return end
    local audio = game and game.audio
    if not audio or not audio.setProceduralMusicState then return end
    dt = math.min(0.1, math.max(0, dt or 0))

    -- Keep volume synced with Settings / Master / Mute / Alt-Tab
    local vol = MusicPlayer:getEffectiveVolume()
    if game.windowFocused == false then vol = 0 end
    audio:setProceduralMusicVolume(vol)

    local ship = game.playerShip
    local docked = game.docked ~= nil and 1.0 or 0.0

    -- System seed & hostility (0 = safe/secure, 1 = lawless)
    local system = game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    local seed = hashSeed(system and (system.seed or system.id) or game.seed or 1)
    local hostility = 0.2
    if game.currentHostility then
        local _, idx = game:currentHostility()
        hostility = clamp((tonumber(idx) or 1) / 4.0, 0.0, 1.0)
    end

    -- Warp & boost state (0 = sublight, 0.45 = boosting while moving, 0.35..0.8 = warp charging, 1.0 = active warp)
    local warp = 0.0
    if ship and ship:isValid() and not game.docked then
        local drive = ship:get(ConstructComponents.TravelDrive)
        if drive then
            local st = drive:getState()
            if st == "active" then
                warp = 1.0
            elseif st == "charging" then
                warp = 0.35 + 0.45 * clamp(drive:getChargeProgress() or 0, 0, 1)
            elseif st == "decelerating" then
                warp = 0.30
            end
        end
        if warp < 0.45 then
            local ShipActions = package.loaded["Input.ActionBindings.ShipActions"]
                or require("Input.ActionBindings.ShipActions")
            local ShipFlightSystem = package.loaded["Modules.Constructs.Systems.ShipFlightSystem"]
                or require("Modules.Constructs.Systems.ShipFlightSystem")
            local maxSpd = Config.game.shipFlight and Config.game.shipFlight.maxSpeedGame or 0.1
            local spd = ShipFlightSystem:getSpeed(ship) or 0
            if ShipActions.Boost and ShipActions.Boost:get() > 0.5 and spd > maxSpd * 0.2 then
                warp = math.max(warp, 0.45)
            end
        end
    end

    -- Combat intensity (fast rise, slow dramatic cool-down)
    local targetIntensity = 0.0
    if ship and ship:isValid() and not game.docked and not game.playerDead then
        -- 1. Damage taken since last frame spikes combat intensity
        local health = ship:get(CoreComponents.Health)
        local defense = ship:get(ConstructComponents.Defense)
        local curHull = health and health:getCurrentHealth() or 0
        local maxHull = health and health:getMaxHealth() or 1
        local curShield = defense and defense:getCurrentShield() or 0
        local pool = curHull + curShield
        if self.prevPool and pool < self.prevPool - 0.5 then
            targetIntensity = math.max(targetIntensity, 0.90)
        end
        self.prevPool = pool

        -- Low hull keeps tension elevated
        if maxHull > 0 and curHull / maxHull < 0.35 then
            targetIntensity = math.max(targetIntensity, 0.50)
        end

        -- 2. Player weapons firing
        local battery = game.playerBattery
        if battery and battery.turrets then
            for _, mount in ipairs(battery.turrets) do
                if mount.component and mount.component.isFiring and mount.component:isFiring() then
                    targetIntensity = math.max(targetIntensity, 0.80)
                    break
                end
            end
        end

        -- 3. Nearby hostile ships & active attackers
        local rbCmp = ship:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        local myPos = body and body:getPos()
        if myPos and game.npcs and game.npcs.records then
            local closeHostiles = 0
            local nearestDist = math.huge
            for _, rec in ipairs(game.npcs.records) do
                if not rec.dead and not rec.removed and rec.body
                    and game.isHostileFaction and game:isHostileFaction(rec.faction) then
                    local q = rec.body:getPos()
                    local dx, dy, dz = q.x - myPos.x, q.y - myPos.y, q.z - myPos.z
                    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                    if d < 7.0 then
                        closeHostiles = closeHostiles + 1
                        if d < nearestDist then nearestDist = d end
                    end
                end
            end
            if closeHostiles > 0 then
                local prox = clamp(1.0 - nearestDist / 7.0, 0.0, 1.0)
                local threat = clamp(0.35 + prox * 0.45 + math.min(closeHostiles - 1, 3) * 0.08, 0.35, 1.0)
                targetIntensity = math.max(targetIntensity, threat)
            end
        end
    else
        self.prevPool = nil
    end

    -- Asymmetric smoothing: combat rises quickly (~1.1s), fades out slowly (~12s)
    if targetIntensity > self.intensity then
        self.intensity = math.min(targetIntensity, self.intensity + dt * 0.90)
    else
        local coolRate = docked > 0.5 and 0.35 or 0.085
        self.intensity = math.max(targetIntensity, self.intensity - dt * coolRate)
    end

    audio:setProceduralMusicState(self.intensity, warp, docked, hostility, seed)
end

return MusicDirector
