-- Meridian live sensor bridge: wires upstream's passive/active SensorModel,
-- SensorSystem and tilted 3D SensorHud into Meridian's universe (ships, cloak,
-- stations, outposts, wrecks/salvage, anomalies, gates, planets and star).
--
-- Scenarios that supply their own `scenario.hud` (such as SensorTestbed) take
-- priority and run unmodified.

local SensorModel      = require("Modules.Sensors.SensorModel")
local WorldLabelRenderSystem = require("Modules.UI.Systems.WorldLabelRenderSystem")
local SensorPicture    = require("Modules.Sensors.SensorPicture")
local SensorComponents = require("Modules.Sensors.Components")
local SensorSystem     = require("Modules.Sensors.Systems.SensorSystem")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local GeneralActions      = require("Input.ActionBindings.GeneralActions")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local Factions            = require("Modules.NPC.Factions")
local Copy                = require("Shared.Copy")
local ResourceZones       = require("Modules.Exploration.Managers.ResourceZones")
local SalvageSites        = require("Modules.Exploration.Managers.SalvageSites")
local UnstableAnomalies   = require("Modules.Exploration.Managers.UnstableAnomalies")
local SignalTracker       = require("Modules.Sensors.SignalTracker")
local Sfx                 = require("Shared.Audio.Sfx")
local FeedbackCue         = require("Shared.Audio.FeedbackCue")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local Deception           = require("Modules.Constructs.Systems.Deception")

--- Seconds cloak stays locked out after an active pulse breaks stealth.
local PULSE_CLOAK_LOCKOUT = 3.0

local MeridianSensors = {
    managedByScenario = false,
    ---@type UIComponentSensorHud|nil
    hud = nil,
    lastPicture = nil,
    ---@type SensorPictureData|nil
    _picture = nil,
    syncTimer = 0,
    baseDials = nil,
    lastShipId = nil,
    pulseToastCooldown = 0,
    pulseExposureTimer = 0,
}

--- Classify the player ship's sensor surroundings from live world hazard managers.
--- Overlapping zones resolve by strongest interference: radiation > nebula > debris > open.
---@param shipPos Position|nil
---@return string
local function resolveSurroundings(shipPos)
    if not shipPos then return "open" end
    if ResourceZones.activeRadiationZone and ResourceZones:activeRadiationZone(shipPos) then
        return "radiation"
    end
    if ResourceZones.activeGasZone and ResourceZones:activeGasZone(shipPos) then
        return "nebula"
    end
    if SalvageSites.activeDebrisSite and SalvageSites:activeDebrisSite(shipPos) then
        return "debris"
    end
    return "open"
end

--- Whether cloak re-engagement is temporarily locked out after a cloaked active pulse.
---@return boolean
function MeridianSensors:isCloakLocked()
    return self.pulseExposureTimer > 0
end

--- Clear any active pulse cloak-lockout timer (on dock, death, or reset).
function MeridianSensors:clearPulseExposure()
    self.pulseExposureTimer = 0
end

--- Pick fighter / frigate / capital sensor preset from the ship's size.
---@param ship Entity
---@return SensorDials dials
local function presetForPlayerShip(ship)
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    local r = rb and rb:getBoundingRadiusCompound() or 0
    local metres = r / UniverseScaleConfig.globalScale
    local preset = SensorModel.hulls.frigate
    if metres > 0 and metres < 20 then
        preset = SensorModel.hulls.fighter
    elseif metres > 140 then
        preset = SensorModel.hulls.capital
    end
    return SensorModel.copyDials(preset)
end

--- Compute a ship's power draw (MW) from its physical radius so fighters,
--- frigates/haulers and capitals have distinct passive EM/thermal footprints.
---@param entity Entity
---@return number mw
local function shipPowerMw(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    local r = rb and rb:getBoundingRadiusCompound() or 0
    local metres = r / UniverseScaleConfig.globalScale
    if metres >= 140 then return 120 end
    if metres >= 40 then return 25 end
    return 4
end

--- Standing string for SensorHud colours ("owned", "friendly", "neutral", "hostile").
---@param game Meridian
---@param faction string|nil
---@return string
local function standingFor(game, faction)
    if not faction then return "neutral" end
    if faction == Factions.Player then return "owned" end
    if game.isHostileFaction and game:isHostileFaction(faction) then return "hostile" end
    if Factions.isHostile(Factions.Player, faction) then return "hostile" end
    return "neutral"
end

---@param entity Entity|nil
---@return string|nil
local function entityName(entity)
    if not entity or not entity:isValid() then return nil end
    local nameCmp = entity:get(CoreComponents.Name)
    return nameCmp and nameCmp:getName() or nil
end

---@param game Meridian
---@param entity Entity
---@return string|nil
local function stationFaction(game, entity)
    local places = game.npcs and game.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.entity and dock.entity.id == entity.id then
            return dock.faction
        end
    end
    return nil
end

--- Shield fraction (0..1) from DefenseComponent, or nil if unshielded.
---@param entity Entity
---@return number|nil
local function shieldFractionOf(entity)
    local def = entity:get(ConstructComponents.Defense)
    if not def then return nil end
    local maxS = def:getMaxShield() or 0
    if maxS <= 0 then return nil end
    local curS = def:getCurrentShield() or 0
    return math.max(0, math.min(1, curS / maxS))
end

--- Hull fraction (0..1) from HealthComponent, or nil if absent.
---@param entity Entity
---@return number|nil
local function hullFractionOf(entity)
    local hp = entity:get(CoreComponents.Health)
    if not hp then return nil end
    local maxH = hp:getMaxHealth() or 0
    if maxH <= 0 then return nil end
    local curH = math.max(0, hp:getCurrentHealth() or 0)
    return math.max(0, math.min(1, curH / maxH))
end

--- Ensure an entity has a SensorSignatureComponent and return its underlying object table.
---@param entity Entity
---@param args SensorSignatureArgs
---@return SensorSignature|nil
local function ensureSignature(entity, args)
    if not entity or not entity:isValid() then return nil end
    local sig = entity:get(SensorComponents.SensorSignature)
    if not sig then
        sig = SensorComponents.SensorSignature(args)
        entity:add(sig)
    end
    return sig:getObject()
end

--- Sync SensorSignature components onto Meridian's live world entities.
---@param game Meridian
local function syncSignatures(game)
    local toMetres = 1 / UniverseScaleConfig.globalScale

    -- Star (strong glow across the whole system; causes star glare)
    if game.starEntity and game.starEntity:isValid() then
        local sysName = entityName(game.starSystem) or "System"
        local obj = ensureSignature(game.starEntity, {
            kind = "star",
            label = "Star",
            name = sysName .. " Star",
            glow = 1e20,
            standing = "neutral",
        })
        if obj then
            local sp = SensorSystem:positionOf(game.starEntity)
            local pp = game.playerShip and SensorSystem:positionOf(game.playerShip)
            if sp and pp then
                local dx = (sp.x - pp.x) * toMetres
                local dy = (sp.y - pp.y) * toMetres
                local dz = (sp.z - pp.z) * toMetres
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                -- Keep the star reliably visible across any system scale
                obj.glow = math.max(1e12, d * d * 0.25)
            end
        end
    end

    -- Planets and moons (act as real line-of-sight sensor occluders)
    for _, planet in ipairs(game.planets or {}) do
        if planet and planet:isValid() then
            local pName = entityName(planet) or "Planet"
            ensureSignature(planet, {
                kind = "planet",
                label = pName,
                name = pName,
                standing = "neutral",
            })
        end
    end

    -- Stations
    for _, st in ipairs(game.stations or {}) do
        if st and st:isValid() then
            local name = (game.contactName and game:contactName(st)) or entityName(st) or "Station"
            local stStanding = standingFor(game, stationFaction(game, st))
            local obj = ensureSignature(st, {
                kind = "station",
                label = name,
                name = name,
                mw = 220,
                standing = stStanding,
            })
            if obj then
                obj.name = name
                obj.label = name
                obj.standing = stStanding
                obj.shield = shieldFractionOf(st) or 1.0
            end
        end
    end

    -- Player outposts
    for _, entry in ipairs(game.playerStationEntities or {}) do
        local ent = entry.entity
        if ent and ent:isValid() then
            local name = entry.record.name or "Outpost"
            local obj = ensureSignature(ent, {
                kind = "station",
                label = name,
                name = name,
                mw = 180,
                standing = "owned",
                shield = 1.0,
            })
            if obj then
                obj.standing = "owned"
                obj.shield = shieldFractionOf(ent) or 1.0
            end
        end
    end

    -- Jump gates (bright navigational beacon)
    for _, gate in ipairs(game.jumpGates or {}) do
        local ent = gate.entity
        if ent and ent:isValid() then
            local name = "Jump Gate"
            ensureSignature(ent, {
                kind = "station",
                label = name,
                name = name,
                mw = 140,
                standing = "friendly",
            })
        end
    end

    -- NPC ships (live standing, shields, thrust/firing activity, T4 scan contents)
    local npcs = game.npcs and game.npcs:mapEntries() or {}
    for _, entry in ipairs(npcs) do
        local ent = entry.entity
        if ent and ent:isValid() then
            local rec = entry.record
            local label = (rec and rec.label) or entry.label or "Ship"
            local st = standingFor(game, entry.faction)
            local obj = ensureSignature(ent, {
                kind = "ship",
                label = label,
                name = label,
                mw = shipPowerMw(ent),
                standing = st,
            })
            if obj then
                obj.label = label
                obj.name = label
                obj.standing = st
                -- Named in the view by the world's labels (UI/WorldMarker):
                -- the sensor HUD leaves its icon to them
                obj.labelled = rec ~= nil and rec.labelEntry ~= nil and not rec.labelEntry.hidden
                obj.shield = shieldFractionOf(ent)
                obj.hull = hullFractionOf(ent)
                -- Deep in a gravity well it is harder to hear
                local where = SensorSystem:positionOf(ent)
                obj.wellDepth = where and GravityWellSystem:depthAt(where) or 0
                obj.astern = where ~= nil and Deception.astern(game, where)

                -- Determine live ship activity for thermal/EM signature & T3 icon
                local firing = rec and rec.battery and rec.battery:isFiring()
                local speed = ShipFlightSystem:getSpeed(ent) or 0
                if firing then
                    obj.activity = "firing"
                elseif speed > 0.01 then
                    obj.activity = "thrust"
                else
                    obj.activity = "idle"
                end

                -- T4 full scan intel lines
                ---@type string[]
                local contents = {}
                if entry.faction then
                    contents[#contents + 1] = "faction: " .. Copy.factionLabel(entry.faction)
                end
                if rec and rec.role then
                    contents[#contents + 1] = "role: " .. Copy.roleLabel(rec.role)
                end
                if rec and rec.bounty and rec.bounty > 0 then
                    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
                    contents[#contents + 1] = "bounty: " .. PlayerWallet.format(math.floor(rec.bounty))
                end
                if #contents > 0 then obj.contents = contents end
            end
        end
    end

    -- Salvage sites & wrecks (cold, low passive EM: reward active sensor pulses!)
    local salvage = SalvageSites.mapEntries and SalvageSites:mapEntries(game) or {}
    for _, entry in ipairs(salvage) do
        local ent = entry.entity
        if ent and ent:isValid() then
            local name = entry.label or "Wreck"
            ensureSignature(ent, {
                kind = "wreck",
                label = name,
                name = name,
                mw = 0,
                fixedEm = 0.02,
                fixedHeat = 0.02,
                standing = "neutral",
                contents = { "salvage: Derelict Hull", "cargo: Potential Salvage" },
            })
        end
    end

    -- Unstable anomalies (strong exotic EM spike detectable at long range)
    local anomalies = UnstableAnomalies.mapEntries and UnstableAnomalies:mapEntries(game) or {}
    for _, entry in ipairs(anomalies) do
        local ent = entry.entity
        if ent and ent:isValid() then
            local name = entry.label or Copy.ANOMALY_NAME
            local obj = ensureSignature(ent, {
                kind = "anomaly",
                label = name,
                name = name,
                mw = 0,
                fixedEm = 45,
                fixedHeat = 12,
                standing = "neutral",
                contents = { Copy.anomalySignatureContent() },
            })
            -- Its emissions swell and fade
            if obj then
                local loud = entry.loudness or 1
                obj.fixedEm = 45 * loud
                obj.fixedHeat = 12 * loud
                obj.label, obj.name = name, name
            end
        end
    end
end

--- Attach either the scenario's own HUD or Meridian's live tactical SensorHud.
---@param game Meridian
---@return UIComponent[]|nil
function MeridianSensors:setup(game)
    self:reset()
    if game.scenario and game.scenario.hud then
        self.managedByScenario = true
        return game.scenario.hud
    end
    self.managedByScenario = false
    self.hud = UIComponent.SensorHud {
        visible = function()
            return game.playerShip ~= nil
                and not game.docked
                and not game.playerDead
                and not (game.isMapOpen and game:isMapOpen())
                and not (game.isPaused and game:isPaused())
        end,
        scale = function()
            return Window:height() / 1080 * GameState.ui.hudScale
        end,
        -- No radar: contacts show where they are in the view, with a wedge
        -- at the screen's edge toward each one off it
        showRadar = false,
        radarOffsetY = -132,
        focusedRadarOffsetY = -104,
        showTargetPanel = false,
    }
    return { self.hud }
end

--- Handle sensor hotkeys in flight (Focus Radar, Active Pulse, Hold Scan).
---@param game Meridian
---@param dt number
function MeridianSensors:handleInput(game, dt)
    if self.managedByScenario or not self.hud or not game.playerShip or not game.playerShip:isValid() then
        return
    end
    if game.docked or game.playerDead or (game.isMapOpen and game:isMapOpen()) then
        local sensor = game.playerShip:get(SensorComponents.Sensor)
        if sensor then sensor:setScanning(false) end
        return
    end

    GeneralActions.SensorPulse:update(dt)
    GeneralActions.SensorScan:update(dt)


    local sensor = game.playerShip:get(SensorComponents.Sensor)

    if GeneralActions.SensorPulse:isPressed() then
        local now = game.simTime or 0
        local wasCloaked = game.cloak ~= nil and game.cloak.active == true
        local pulseReady = SignalTracker:pulseWait(now) <= 0
            and game.shipPosition ~= nil
            and game:shipPosition() ~= nil
        if wasCloaked and pulseReady then
            if game.setCloak then
                game:setCloak(false)
            else
                game.cloak.active = false
            end
            self.pulseExposureTimer = PULSE_CLOAK_LOCKOUT
        end
        local fired, msg = SignalTracker:pulse(game)
        if fired then
            if sensor then sensor:requestPulse() end
            WorldLabelRenderSystem.pulse()
            FeedbackCue.emit("sensor_pulse")
            if wasCloaked then msg = msg .. " Cloak broken by active pulse." end
            game:notify(msg, { 1.0, 0.85, 0.40 })
        elseif self.pulseToastCooldown <= 0 then
            self.pulseToastCooldown = 2.5
            game:notify(msg, { 0.75, 0.8, 0.85 })
        end
    end

    -- G starts the scan and stops it; it also stops by itself at each step
    if GeneralActions.SensorScan:isPressed() then
        SignalTracker:toggleScan(game)
        if Sfx and Sfx.play then Sfx.play("ui_click", 0.45) end
    end
    -- The sensor model's beam (heat, being heard, the echo meter) is on
    -- while the locked target is scanned
    if sensor then sensor:setScanning(SignalTracker.scanning and sensor:getTarget() ~= nil) end
end

--- Step the live sensor simulation and feed Meridian's tactical SensorHud.
---@param game Meridian
---@param dt number
function MeridianSensors:update(game, dt)
    if self.managedByScenario or not self.hud then return end
    if self.pulseToastCooldown > 0 then
        self.pulseToastCooldown = math.max(0, self.pulseToastCooldown - dt)
    end
    if self.pulseExposureTimer > 0 then
        self.pulseExposureTimer = math.max(0, self.pulseExposureTimer - dt)
    end

    local ship = game.playerShip
    if not ship or not ship:isValid() or game.docked or game.playerDead then
        if game.docked or game.playerDead then
            self.pulseExposureTimer = 0
        end
        self.lastPicture = nil
        self.hud:update(nil, dt)
        return
    end

    -- Ensure the player's ship carries a SensorComponent scaled to hull & fittings
    local sensor = ship:get(SensorComponents.Sensor)
    if not sensor or self.lastShipId ~= ship.id then
        local base = presetForPlayerShip(ship)
        self.baseDials = base
        self.lastShipId = ship.id
        if not sensor then
            sensor = SensorComponents.Sensor(base)
            ship:add(sensor)
        else
            sensor:setDials(base)
        end
    end

    -- Apply fitted sensor bonuses and live stealth / flight emission state
    local dials = sensor:getDials()
    local base = self.baseDials or SensorModel.hulls.frigate
    local scanBonus = game.fitStat and game:fitStat("scanRange", 1) or 1
    local sigBonus = game.fitStat and game:fitStat("signatureRange", 1) or 1
    local sensBoost = math.max(0.5, scanBonus * sigBonus)
    dials.sensitivity = base.sensitivity * sensBoost
    dials.power = base.power * scanBonus

    local cloaked = game.cloak and game.cloak.active
    local drive = ship:get(ConstructComponents.TravelDrive)
    local driveState = drive and drive:getState()
    local speed = ShipFlightSystem:getSpeed(ship) or 0
    local maxSpeed = Config.game.shipFlight.maxSpeedGame or 1
    local firing = game.playerBattery ~= nil and game.playerBattery:isFiring()

    if SignalTracker.scanning then
        -- An active beam is loud, even under cloak
        dials.ownMw = base.ownMw * 3.5
    elseif cloaked then
        dials.ownMw = base.ownMw * 0.08
    elseif driveState == "active" or driveState == "charging" then
        dials.ownMw = base.ownMw * 4.5
    elseif firing then
        dials.ownMw = base.ownMw * 3.0
    elseif speed > maxSpeed * 1.2 then
        dials.ownMw = base.ownMw * 2.2
    elseif speed > maxSpeed * 0.15 then
        dials.ownMw = base.ownMw * 1.25
    else
        dials.ownMw = base.ownMw * 0.75
    end

    -- Classify local environmental sensor interference (radiation > nebula > debris > open)
    local shipPos = (game.shipPosition and game:shipPosition()) or SensorSystem:positionOf(ship)
    sensor:setSurroundings(resolveSurroundings(shipPos))

    -- Sync world signatures periodically (plus on first frame)
    self.syncTimer = self.syncTimer - dt
    if self.syncTimer <= 0 then
        self.syncTimer = 0.35
        syncSignatures(game)
    end

    -- Step sensor simulation
    SensorSystem:update(dt)

    -- Keep SensorComponent target synced with Meridian's locked target
    local targetView = nil
    if game.target and game.target:isValid() then
        local sig = game.target:get(SensorComponents.SensorSignature)
        if sig then
            targetView = sensor:getView(sig)
        end
    end
    sensor:setTarget(targetView)

    -- Build ship-frame picture for SensorHud
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    local rot = rb and rb:getRot()
    if rot then
        local picture = SensorPicture.build(sensor, rot:getForward(), rot:getRight(), rot:getUp(), self._picture)
        self._picture = picture
        self.lastPicture = picture
        self.hud:update(picture, dt)
    else
        self.lastPicture = nil
        self.hud:update(nil, dt)
    end
end

function MeridianSensors:reset()
    if self.hud then
        self.hud:update(nil, 0)
        self.hud:setFocused(false)
    end
    self.lastPicture = nil
    self._picture = nil
    self.managedByScenario = false
    self.syncTimer = 0
    self.baseDials = nil
    self.lastShipId = nil
    self.pulseToastCooldown = 0
    self.pulseExposureTimer = 0
end

return MeridianSensors
