local PhysicsComponents   = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local AutoPilotSystem     = require("Modules.Constructs.Systems.AutoPilotSystem")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Factions            = require("Modules.NPC.Factions")
local Copy                = require("Shared.Copy")

--- Seconds for a marker's shown uncertainty to close half the way to the
--- sensors' (SignalTracker:observe)
local SHOWN_HALF_LIFE = 1.2

---@return string, string
local function sensorKeys()
    if not rawget(_G, "Button") and not package.loaded["Input.ControlsHelp"] then
        return "G", "Z"
    end
    local ControlsHelp = require("Input.ControlsHelp")
    local GeneralActions = require("Input.ActionBindings.GeneralActions")
    return ControlsHelp.keyOf(GeneralActions.SensorScan) or "G",
        ControlsHelp.keyOf(GeneralActions.SensorPulse) or "Z"
end

--- Signal tracking: where the sensors put what they hear but cannot name
--- (ships beyond identification, salvage, resource zones, unstable
--- anomalies), how sure they are, and what the player's scans and pulses
--- have made of it. Also the scan of things already named: a locked ship, a
--- station (a pirate hideout gives itself away), a charted anomaly, site or
--- zone, analysed for more.
---
--- Every signal is a track with an uncertainty (`sigma`, game units). The
--- estimate is the truth plus a fixed direction times 0.6 sigma, so the
--- truth is always inside the sphere drawn round the estimate, and the
--- estimate closes in on the truth as sigma shrinks: it does not jump about.
--- Sigma is the smaller of
--- - `passive`: what listening gives at this distance (Config.game.sensors),
--- - `refined`: what scans and pulses narrowed it to. A signal that moves
---   (a ship) grows it by how far it moves.
---
--- The scan (G, Config.game.sensors.scan), on the selected signal or the
--- locked target: it locates (sigma shrinks), then identifies (the
--- manager's discovery: a ship is named and locked, a site, zone or anomaly
--- charted), and scanned again close enough, analyses (readings in the
--- target panel). It stops by itself at each step. The pulse (Z,
--- Config.game.sensors.pulse) narrows every signal at once, and two from
--- places far enough apart triangulate -- but the pirates hear it.
---@class (exact) SignalTracker
---@field tracks table<string, SignalTrack>
---@field selected string|nil the selected track: what G scans when no ship is locked
---@field scanning boolean
---@field scanTime number seconds into the scan running now
---@field status string|nil what the scan is doing, for the target panel
---@field pulseReady number sim time the next pulse can go
---@field approaching string|nil the signal the autopilot is flying to
---@field approachPos Position|nil where the autopilot was last sent
---@field reaimTimer number
---@field shipKey fun(entity: Entity): string
---@field offsetOf fun(t: SignalTrack): NpcPoint
---@field estimateOf fun(t: SignalTrack): NpcPoint|nil
---@field locatedSigma fun(t: SignalTrack): number
---@field Stage { Signal: string, Located: string, Identified: string, Analysed: string }
---@field stageOf fun(t: SignalTrack): string, number
local SignalTracker = {
    tracks = {},
    selected = nil,
    scanning = false,
    scanTime = 0,
    status = nil,
    pulseReady = 0,
    approaching = nil,
    approachPos = nil,
    reaimTimer = 0,
}

---@alias SignalKind "ship"|"station"|"anomaly"|"salvage"|"zone"
---@alias SignalSubject NpcRecord|StationDock|UnstableAnomaly|SalvageSite|ResourceZone

---@class (exact) SignalFix
---@field x number
---@field y number
---@field z number
---@field t number sim time

--- What the sensors make of one thing.
---@class (exact) SignalTrack
---@field stageFsm StateMachine|nil
---@field key string
---@field kind SignalKind
---@field entity Entity what it is: its true place
---@field subject SignalSubject|nil the manager's record of it: an NPC record, a dock, an anomaly, a site or a zone
---@field dir NpcPoint the estimate's direction from the truth (fixed)
---@field passive number what listening gives, game units
---@field refined number|nil what scans and pulses narrowed it to
---@field sigma number the uncertainty now: the smaller of the two
---@field shownSigma number|nil the uncertainty the marker shows: `sigma`, eased (`observe`)
---@field truth NpcPoint|nil where it was at the last look
---@field distance number from the player's ship at the last look
---@field identifyAt number its identify range (the scan reaches a multiple of it)
---@field loudness number 0..1: scans and pulses work better on something loud
---@field label string
---@field fix SignalFix|nil where the last pulse that reached it came from
---@field progress number identifying, 0..1
---@field analysis number analysing, 0..1
---@field identified boolean
---@field analysed boolean
---@field readout string[] what the analysis read, "key: value" lines
---@field seenAt number sim time of the last look
---@field noticed boolean|nil a hostile ship noticed this scan
---@field bounty boolean|nil a bounty contract's target

--- One look at a signal, from the code that lists it (Meridian:mapNpcs,
--- the exploration managers' mapEntries).
---@class (exact) SignalObservation
---@field key string
---@field kind SignalKind
---@field entity Entity
---@field subject SignalSubject|nil
---@field pos NpcPoint|Position its true place
---@field here Position|NpcPoint the player's ship
---@field noise number what listening gives (game units)
---@field identifyAt number
---@field seed number|uint64 a direction hash: any number, or a uint64 seed
---@field label string
---@field loudness number|nil
---@field now number sim time
---@field bounty boolean|nil

local function cfg() return Config.game.sensors end

---@param t SignalTrack|nil
---@return boolean
local function isCollapsedAnomaly(t)
    if t == nil or t.kind ~= "anomaly" then return false end
    local subject = t.subject
    if subject == nil then return true end
    ---@cast subject -NpcRecord, -StationDock, -SalvageSite, -ResourceZone
    return subject.collapsed == true
end

---@param a NpcPoint|Position
---@param b NpcPoint|Position
---@return number
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

---@param a Entity|nil
---@param b Entity|nil
---@return boolean
local function same(a, b)
    return a ~= nil and b ~= nil and a.id == b.id
end

---@param entity Entity
---@return Position|nil
local function positionOf(entity)
    if not entity or not entity:isValid() then return nil end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then return rb:getPos() end
    local transform = entity:get(PhysicsComponents.Transform)
    return transform and transform:getPos() or nil
end

--- A fixed direction from a seed, flattened toward the system's plane.
---@param seed number|uint64
---@return NpcPoint
local function dirFromSeed(seed)
    -- Seeds can be uint64 cdata (game seeds come from rng:get64), which math.sin rejects
    local s = tonumber(seed % 65536)
    ---@param ch number
    ---@return number
    local function h(ch)
        local v = math.sin(s * 12.9898 + ch * 37.719) * 43758.5453
        return (v - math.floor(v)) * 2 - 1
    end
    local x, y, z = h(1), h(2) * 0.3, h(3)
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-6 then return { x = 1, y = 0, z = 0 } end
    return { x = x / l, y = y / l, z = z / l }
end

--- The key of a ship's track.
---@param entity Entity
---@return string
function SignalTracker.shipKey(entity)
    return "ship:" .. tostring(entity.id)
end

--- A track's estimate less its truth: where the sensors put it.
---@param t SignalTrack
---@return NpcPoint
function SignalTracker.offsetOf(t)
    local s = (t.identified and 0 or (t.shownSigma or t.sigma)) * 0.6
    return { x = t.dir.x * s, y = t.dir.y * s, z = t.dir.z * s }
end

--- Where the sensors put a track (its truth when it is identified).
---@param t SignalTrack
---@return NpcPoint|nil
function SignalTracker.estimateOf(t)
    if not t.truth then return nil end
    local o = SignalTracker.offsetOf(t)
    return { x = t.truth.x + o.x, y = t.truth.y + o.y, z = t.truth.z + o.z }
end

--- Forget everything: a new system or a new game.
function SignalTracker:reset()
    self.tracks = {}
    self.selected = nil
    self.scanning = false
    self.scanTime = 0
    self.status = nil
    self.pulseReady = 0
    self.approaching = nil
    self.approachPos = nil
end

---@param key string
---@return SignalTrack|nil
function SignalTracker:get(key)
    return self.tracks[key]
end

--- Whether a scan has identified it.
---@param key string
---@return boolean
function SignalTracker:isIdentified(key)
    local t = self.tracks[key]
    return t ~= nil and t.identified
end

---@param key string
---@param kind SignalKind
---@param entity Entity
---@param seed number|uint64
---@return SignalTrack
function SignalTracker:ensure(key, kind, entity, seed)
    local t = self.tracks[key]
    if not t then
        t = {
            key = key, kind = kind, entity = entity, subject = nil, dir = dirFromSeed(seed),
            passive = 0, sigma = 0, distance = 0, identifyAt = 1, loudness = 1, label = "Signal",
            progress = 0, analysis = 0, identified = false, analysed = false, readout = {}, seenAt = 0,
        }
        self.tracks[key] = t
    end
    t.entity = entity
    return t
end

--- One look at a signal: keeps its track up to date, and says where the
--- sensors put it (an offset from where it is) and how sure they are.
---@param o SignalObservation
---@return NpcPoint offset the estimate less the truth
---@return SignalTrack track
function SignalTracker:observe(o)
    local t = self:ensure(o.key, o.kind, o.entity, o.seed)
    t.kind, t.subject, t.label, t.identifyAt = o.kind, o.subject, o.label, o.identifyAt
    t.loudness = o.loudness or 1
    t.bounty = o.bounty
    -- Something that moves: what was narrowed grows by how far it went
    if t.refined and t.truth then
        t.refined = t.refined + distance(t.truth, o.pos)
    end
    local truth = t.truth
    if truth then
        truth.x, truth.y, truth.z = o.pos.x, o.pos.y, o.pos.z
    else
        truth = { x = o.pos.x, y = o.pos.y, z = o.pos.z }
        t.truth = truth
    end
    t.distance = distance(o.here, o.pos)
    t.passive = o.noise
    t.sigma = math.min(t.passive, t.refined or math.huge)
    -- If the player has flown right to the estimated point and the target isn't
    -- there (not yet identified), rule out that empty spot and pull the estimate
    -- closer to the real position instead of letting the marker jitter on the nose.
    if not t.identified and t.sigma > 0.04 then
        local s = (t.shownSigma or t.sigma) * 0.6
        local dx = o.here.x - (truth.x + t.dir.x * s)
        local dy = o.here.y - (truth.y + t.dir.y * s)
        local dz = o.here.z - (truth.z + t.dir.z * s)
        local thresh = math.max(0.25, t.sigma * 0.45)
        if dx * dx + dy * dy + dz * dz < thresh * thresh then
            t.refined = math.min(t.refined or t.passive, math.max(0.03, t.sigma * 0.30))
            t.sigma = math.min(t.passive, t.refined)
        end
    end
    -- What the marker shows eases to it: the passive noise is a share of
    -- the distance, so flying in fast (in warp) would shrink it, and slide
    -- the estimate across the screen, every frame. Seen afresh: at once.
    local since = o.now - (t.seenAt or 0)
    if not t.shownSigma or since > 2 or since < 0 then
        t.shownSigma = t.sigma
    else
        local k = 1 - 0.5 ^ (since / SHOWN_HALF_LIFE)
        t.shownSigma = t.shownSigma + (t.sigma - t.shownSigma) * k
    end
    t.seenAt = o.now
    return SignalTracker.offsetOf(t), t
end

------------------------------------------------------------------------------
-- What can be scanned: a signal, or something already named

---@param game Meridian
---@param record NpcRecord
---@return number
local function shipIdentifyRange(game, record)
    local loud = game.npcs and record.pilot and game.npcs:loudness(record) or 0.5
    return cfg().range * game:fitStat("scanRange", 1) * (0.6 + 0.8 * loud)
end

--- The track of something named (a locked ship, a station, a charted
--- anomaly, site or zone), made if need be; nil for anything the sensors
--- have nothing more to say about.
---@param game Meridian
---@param entity Entity
---@return SignalTrack|nil
function SignalTracker:trackOf(game, entity)
    if not entity or not entity:isValid() then return nil end
    local npcs = game.npcs
    local record = npcs and npcs:recordOf(entity)
    if record then
        local t = self:ensure(SignalTracker.shipKey(entity), "ship", entity, tonumber(entity.id % 1000003) or 0)
        t.subject = record
        t.label = record.label or "Ship"
        t.identifyAt = shipIdentifyRange(game, record)
        t.identified = true
        return t
    end
    for _, dock in ipairs(npcs and npcs.places and npcs.places.docks or {}) do
        if same(dock.entity, entity) and not dock.outpost then
            local t = self:ensure("station:" .. tostring(dock.key), "station", entity, #tostring(dock.key) * 7.1)
            t.subject = dock
            t.label = dock.label or "Station"
            t.identifyAt = Config.game.hideouts.analyseRange / cfg().scan.analyseReach
            t.identified = true
            return t
        end
    end
    local UnstableAnomalies = require("Modules.Exploration.Managers.UnstableAnomalies")
    for _, a in ipairs(UnstableAnomalies.anomalies) do
        if not a.collapsed and same(a.anchorEntity, entity) then
            local t = self:ensure("anomaly:" .. a.key, "anomaly", entity, a.seed)
            t.subject = a
            t.label = Copy.anomalyDestinationLabel(a.destName)
            t.identifyAt = UnstableAnomalies.IDENTIFY_RANGE
            t.identified = a.discovered
            t.analysed = t.analysed or a.analysed == true
            t.loudness = UnstableAnomalies:loudnessOf(a)
            return t
        end
    end
    local SalvageSites = require("Modules.Exploration.Managers.SalvageSites")
    for _, site in ipairs(SalvageSites.sites) do
        if same(site.anchorEntity, entity) then
            local t = self:ensure("salvage:" .. site.key, "salvage", entity, site.seed)
            t.subject = site
            t.label = site.name
            t.identifyAt = SalvageSites:identifyRange()
            t.identified = site.discovered
            return t
        end
    end
    local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
    for _, zone in ipairs(ResourceZones.zones) do
        if same(zone.anchorEntity, entity) then
            local t = self:ensure("zone:" .. zone.key, "zone", entity, zone.seed)
            t.subject = zone
            t.label = zone.name
            t.identifyAt = ResourceZones:identifyRange()
            t.identified = zone.discovered
            return t
        end
    end
    return nil
end

--- What G scans now: the selected track, else the locked target's.
---@param game Meridian
---@return SignalTrack|nil
function SignalTracker:subject(game)
    if self.selected then
        ---@type SignalTrack|nil
        local t = self.tracks[self.selected]
        if isCollapsedAnomaly(t) then
            self.tracks[self.selected] = nil
            self.selected = nil
            self.scanning = false
        elseif t and t.entity and t.entity:isValid() then
            return t
        else
            self.selected = nil
        end
    end
    if game.target and game.target:isValid() then
        return self:trackOf(game, game.target)
    end
    return nil
end

--- Make a track the one G scans (a lock on a ship is let go: one thing at
--- a time).
---@param game Meridian
---@param key string
function SignalTracker:select(game, key)
    if self.selected ~= key then
        self.scanning = false
        self.status = nil
    end
    if game.target then game:clearTarget() end
    self.selected = key
end

--- Select something named for a scan (the overview's Scan on a station, an
--- anomaly...): its track, made if need be.
---@param game Meridian
---@param entity Entity
---@return SignalTrack|nil
function SignalTracker:selectEntity(game, entity)
    local t = self:trackOf(game, entity)
    if not t then return nil end
    if t.kind == "ship" then
        -- A ship is scanned through the lock
        local record = t.subject
        if record then
            ---@cast record -StationDock, -UnstableAnomaly, -SalvageSite, -ResourceZone
            game:lockTarget(entity, record.label, record.faction)
        end
        self.selected = nil
    else
        self:select(game, t.key)
    end
    return t
end

--- The lock moved on to a ship: the selection gives way to it.
function SignalTracker:onLock()
    self.selected = nil
    self.scanning = false
    self.status = nil
end

--- The signals heard just now, the bounty's first, then nearest (by where
--- the sensors put them).
---@param now number
---@return SignalTrack[]
function SignalTracker:heard(now)
    ---@type SignalTrack[]
    local list = {}
    for _, t in pairs(self.tracks) do
        if not t.identified and t.truth and now - t.seenAt <= 1.0 and t.entity:isValid()
            and not isCollapsedAnomaly(t) then
            list[#list + 1] = t
        end
    end
    table.sort(list, function(a, b)
        if (a.bounty == true) ~= (b.bounty == true) then return a.bounty == true end
        return a.distance < b.distance
    end)
    return list
end

--- Shift+Tab: the next signal heard.
---@param game Meridian
function SignalTracker:cycle(game)
    local list = self:heard(game.simTime or 0)
    if #list == 0 then
        game:notify("No unresolved signal heard.", { 0.75, 0.8, 0.85 })
        return
    end
    local pick = 1
    for i, t in ipairs(list) do
        if t.key == self.selected then
            pick = i % #list + 1
            break
        end
    end
    local t = list[pick]
    self:select(game, t.key)
    local scanKey, pulseKey = sensorKeys()
    game:notify(string.format("Signal: %s  ±%s  (%s scan, %s pulse)", t.label,
        UniverseScaleConfig:formatDistance(t.sigma), scanKey, pulseKey), { 1.0, 0.86, 0.45 })
end

------------------------------------------------------------------------------
-- The scan

--- G: start the scan, or stop it.
---@param game Meridian
function SignalTracker:toggleScan(game)
    if self.scanning then
        self.scanning = false
        self.status = "Scan stopped"
        return
    end
    local t = self:subject(game)
    local overviewSel = require("Modules.Navigation.Systems.SystemOverview").selected
    if overviewSel and overviewSel:isValid() and (not t or t.entity ~= overviewSel) then
        local picked = self:selectEntity(game, overviewSel)
        if picked then t = picked end
    end
    if not t then
        game:notify("Nothing to scan: select a signal or POI in the overview, or lock a target.",
            { 0.75, 0.8, 0.85 })
        return
    end
    if t.analysed then
        self.status = "Fully analyzed"
        return
    end
    self.scanning = true
    self.scanTime = 0
    t.noticed = nil
end

--- How hard the scan reaches it from here (0 when out of reach).
---@param game Meridian
---@param t SignalTrack
---@return number
function SignalTracker:strengthOf(game, t)
    local sc = cfg().scan
    local reach = t.identifyAt * sc.reach * game:fitStat("scanRange", 1)
    local s = math.min(sc.maxStrength, reach / math.max(t.distance, 1e-3))
    if s < sc.minStrength then return 0 end
    return s * (0.25 + 0.75 * t.loudness)
end

--- How sure the scan has to be before it can name it.
---@param t SignalTrack
---@return number
function SignalTracker.locatedSigma(t)
    local sc = cfg().scan
    return math.max(t.distance * sc.locatedShare, sc.locatedFloor)
end

--- Signal discovery lifecycle:
---
---   SIGNAL ---> LOCATED ---> IDENTIFIED ---> ANALYZED
---      '------------------>'
---@enum SignalStage
SignalTracker.Stage = {
    Signal     = "SIGNAL",
    Located    = "LOCATED",
    Identified = "IDENTIFIED",
    Analysed   = "ANALYZED",
}

local STAGE_TRANSITIONS = {
    [SignalTracker.Stage.Signal]     = { [SignalTracker.Stage.Located] = true, [SignalTracker.Stage.Identified] = true },
    [SignalTracker.Stage.Located]    = { [SignalTracker.Stage.Identified] = true },
    [SignalTracker.Stage.Identified] = { [SignalTracker.Stage.Analysed] = true },
    [SignalTracker.Stage.Analysed]   = {},
}

---@param t SignalTrack
---@return StateMachine
local function stageFsmOf(t)
    if not t.stageFsm then
        local StateMachine = require("Shared.Helpers.StateMachine")
        local init = t.analysed and SignalTracker.Stage.Analysed
            or (t.identified and SignalTracker.Stage.Identified)
            or (t.sigma <= SignalTracker.locatedSigma(t) and SignalTracker.Stage.Located)
            or SignalTracker.Stage.Signal
        t.stageFsm = StateMachine.new("SignalTrack", init, STAGE_TRANSITIONS)
    end
    return t.stageFsm
end

--- What the panel says the scan is up to: the stage and its progress.
---@param t SignalTrack
---@return string stage, number progress
function SignalTracker.stageOf(t)
    local fsm = stageFsmOf(t)
    if t.analysed then
        if not fsm:is(SignalTracker.Stage.Analysed) then fsm:reset(SignalTracker.Stage.Analysed) end
        return SignalTracker.Stage.Analysed, 1
    end
    if t.identified then
        if not fsm:is(SignalTracker.Stage.Identified) then fsm:to(SignalTracker.Stage.Identified, "identified") end
        return SignalTracker.Stage.Identified, t.analysis
    end
    if t.sigma <= SignalTracker.locatedSigma(t) then
        if fsm:is(SignalTracker.Stage.Signal) then fsm:to(SignalTracker.Stage.Located, "sigma threshold") end
        return SignalTracker.Stage.Located, t.progress
    end
    return SignalTracker.Stage.Signal, 0
end

---@param game Meridian
---@param dt number
function SignalTracker:update(game, dt)
    self:updateApproach(game, dt)
    local t = self:subject(game)
    if not t then
        self.scanning = false
        return
    end
    if isCollapsedAnomaly(t) then
        self.tracks[t.key] = nil
        if self.selected == t.key then self.selected = nil end
        if self.scanning then self.status = "Signal lost" end
        self.scanning = false
        return
    end
    local here = game:shipPosition()
    local truth = positionOf(t.entity)
    if not here or not truth then return end
    local now = game.simTime or 0
    -- A named thing: where it is now. A signal keeps its last look, and is
    -- lost when nothing has heard it for a while.
    if t.identified then
        t.truth = { x = truth.x, y = truth.y, z = truth.z }
        t.distance = distance(here, truth)
        if t.kind == "anomaly" then
            local anomaly = t.subject
            if anomaly then
                ---@cast anomaly -NpcRecord, -StationDock, -SalvageSite, -ResourceZone
                t.loudness = require("Modules.Exploration.Managers.UnstableAnomalies"):loudnessOf(anomaly)
            end
        end
    elseif now - t.seenAt > 3 then
        if self.scanning then self.status = "Signal lost" end
        self.scanning = false
        return
    elseif self.scanning and t.refined and t.truth then
        -- The beam follows it: what was narrowed grows as it moves, a frame
        -- at a time. Left to the next look (`observe`, a few times a
        -- second), the scan would pin it to "located" between looks and
        -- each look would knock it back by all the ground covered since:
        -- the fix bar flickering full and back.
        t.refined = t.refined + distance(t.truth, truth)
        t.sigma = math.min(t.passive, t.refined)
        t.truth = { x = truth.x, y = truth.y, z = truth.z }
        t.distance = distance(here, truth)
    end
    if not self.scanning then return end
    if game.docked or game.playerDead then
        self.scanning = false
        return
    end
    self.scanTime = self.scanTime + dt
    local sc = cfg().scan
    local strength = self:strengthOf(game, t)

    -- A hostile ship notices a beam held on it
    if t.kind == "ship" and not t.noticed and self.scanTime >= sc.noticeAfter then
        t.noticed = true
        local record = t.subject
        if record then
            ---@cast record -StationDock, -UnstableAnomaly, -SalvageSite, -ResourceZone
            self:alert(game, record, here)
        end
    end

    if not t.identified then
        if strength <= 0 then
            self.status = string.format("Echo too weak: close to %s",
                UniverseScaleConfig:formatDistance(t.identifyAt * sc.reach * game:fitStat("scanRange", 1)))
            return
        end
        local located = SignalTracker.locatedSigma(t)
        if t.sigma > located then
            t.refined = math.max(located, t.sigma * math.exp(-dt * sc.locateRate * strength))
            t.sigma = math.min(t.passive, t.refined)
            self.status = "Locating"
            return
        end
        local time = sc.identifyTime[t.kind] or 5
        t.progress = math.min(1, t.progress + dt * strength / time)
        self.status = "Identifying"
        if t.progress >= 1 then
            self:identify(game, t)
            self.scanning = false
        end
        return
    end

    -- Named: analysed from close enough
    local analyseAt = t.identifyAt * sc.analyseReach * game:fitStat("scanRange", 1)
    if t.distance > analyseAt then
        self.status = "Close to " .. UniverseScaleConfig:formatDistance(analyseAt) .. " to analyze"
        return
    end
    local time = sc.analyseTime[t.kind] or 6
    local power = math.min(2, analyseAt / math.max(t.distance, 1e-3)) * (0.25 + 0.75 * t.loudness)
    t.analysis = math.min(1, t.analysis + dt * power / time)
    self.status = "Analyzing"
    if t.analysis >= 1 then
        self:analyse(game, t)
        self.scanning = false
    end
end

--- A scan or pulse heard by a hostile ship: it goes quiet for a while, and
--- comes for the player if they are close enough.
---@param game Meridian
---@param record NpcRecord
---@param here Position|NpcPoint
---@return boolean heard
function SignalTracker:alert(game, record, here)
    if not record or record.dead or not record.body or not record.faction then return false end
    if not Factions.isHostile(record.faction, Factions.Player) then return false end
    local pc = cfg().pulse
    record.quietUntil = (game.simTime or 0) + pc.quiet.time
    local d = distance(record.body:getPos(), here)
    local reach = (record.pilot.stats.detectRange or 5) * pc.attackRange
    local busy = game.npcs ~= nil and game.npcs:isFighting(record)
    if d <= reach and not busy and game.playerShip and not (game.cloak and game.cloak.active) then
        local Actions = require("Modules.NPC.Actions")
        record.pilot:pushAction(Actions.Attack(game.playerShip))
    end
    return true
end

--- Named by the scan: the manager charts it (a ship is locked).
---@param game Meridian
---@param t SignalTrack
function SignalTracker:identify(game, t)
    if not stageFsmOf(t):to(SignalTracker.Stage.Identified, t.key) then return end
    t.identified = true
    t.progress = 1
    require("Modules.Progression.Academy"):note("signal")
    local subject = t.subject
    if subject then
        if t.kind == "ship" then
            ---@cast subject -StationDock, -UnstableAnomaly, -SalvageSite, -ResourceZone
            game:lockTarget(t.entity, subject.label, subject.faction)
        elseif t.kind == "anomaly" then
            ---@cast subject -NpcRecord, -StationDock, -SalvageSite, -ResourceZone
            require("Modules.Exploration.Managers.UnstableAnomalies"):discover(subject, game, false)
            t.label = Copy.anomalyDestinationLabel(subject.destName)
        elseif t.kind == "salvage" then
            ---@cast subject -NpcRecord, -StationDock, -UnstableAnomaly, -ResourceZone
            require("Modules.Exploration.Managers.SalvageSites"):discoverSite(subject, game, false)
            t.label = subject.name
        elseif t.kind == "zone" then
            ---@cast subject -NpcRecord, -StationDock, -UnstableAnomaly, -SalvageSite
            require("Modules.Exploration.Managers.ResourceZones"):discoverZone(subject, game, false)
            t.label = subject.name
        end
    end
    require("Modules.Progression.ProfessionTracks"):addXp("explorer", 5, game)
    if t.kind ~= "ship" then require("Modules.NPC.Influence").chart() end
    self.status = "Identified: " .. t.label
    -- Flying to where it was thought to be: on to where it is
    if self.approaching == t.key and game.playerShip then
        AutoPilotSystem:engageEntity(game.playerShip, t.entity)
        self.approaching = nil
    end
    -- Signal is now identified and charted: dismiss the selected signal card
    if self.selected == t.key then
        self.selected = nil
        self.scanning = false
    end
end

--- Analysed: the readings, by kind.
---@param game Meridian
---@param t SignalTrack
function SignalTracker:analyse(game, t)
    if not stageFsmOf(t):to(SignalTracker.Stage.Analysed, t.key) then return end
    t.analysed = true
    t.analysis = 1
    local lines = {}
    local subject = t.subject
    if subject then
        if t.kind == "ship" then
            ---@cast subject -StationDock, -UnstableAnomaly, -SalvageSite, -ResourceZone
            lines = self:readShip(game, subject)
        elseif t.kind == "station" then
            ---@cast subject -NpcRecord, -UnstableAnomaly, -SalvageSite, -ResourceZone
            lines = self:readStation(game, subject)
        elseif t.kind == "anomaly" then
            ---@cast subject -NpcRecord, -StationDock, -SalvageSite, -ResourceZone
            lines = require("Modules.Exploration.Managers.UnstableAnomalies"):analyse(subject, game)
        elseif t.kind == "salvage" then
            ---@cast subject -NpcRecord, -StationDock, -UnstableAnomaly, -ResourceZone
            lines = {
                "site: " .. (subject.archetypeLabel or "Wreckage"),
                string.format("hulks: %d", #(subject.hulks or {})),
                string.format("cargo caches: %d", #(subject.caches or {})),
                "guards: " .. ((subject.hasGuards and not subject.guardsSpawned)
                    and string.format("%d lying in wait", subject.guardCount) or "none read"),
            }
        elseif t.kind == "zone" then
            ---@cast subject -NpcRecord, -StationDock, -UnstableAnomaly, -SalvageSite
            lines = {
                "yields: " .. tostring(subject.primaryItem) .. (subject.secondaryItem and (", " .. subject.secondaryItem) or ""),
                string.format("remaining: %d%%", math.floor(100 * subject.remaining / math.max(1, subject.capacity) + 0.5)),
            }
            if subject.kind == "radiation" then lines[#lines + 1] = "hazard: radiation burns shields, then hull" end
            if subject.kind == "rift" then
                for _, line in ipairs(require("Modules.Exploration.Managers.Rifts").readings(game, subject.key)) do
                    lines[#lines + 1] = line
                end
            end
        end
    end
    t.readout = lines
    require("Modules.Progression.ProfessionTracks"):addXp("explorer", 8, game)
    self.status = "Analysis complete"
end

--- A ship analysed: who, what it carries, and for a pirate the way home.
---@param game Meridian
---@param record NpcRecord
---@return string[]
function SignalTracker:readShip(game, record)
    ---@type string[]
    local lines = {}
    if record.faction then lines[#lines + 1] = "faction: " .. Copy.factionLabel(record.faction) end
    if record.role then lines[#lines + 1] = "role: " .. Copy.roleLabel(record.role) end
    local Items = require("Shared.Registries.Items")
    local Manifests = require("Modules.Economy.Managers.Manifests")
    local carried = Manifests.carried(record)
    if #carried == 0 then
        lines[#lines + 1] = "cargo: empty"
    else
        for i, entry in ipairs(carried) do
            if i > 3 then
                lines[#lines + 1] = string.format("cargo: and %d more", #carried - 3)
                break
            end
            local def = Items:getDefinition(entry.id)
            lines[#lines + 1] = string.format("cargo: %d x %s", entry.units, def and (def.displayName or def.name) or "?")
        end
        local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
        lines[#lines + 1] = "worth: ~" .. PlayerWallet.format(math.floor(Manifests.worth(carried)))
    end
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    local contract = BountyBoard:contractOn(record)
    if contract then lines[#lines + 1] = string.format("bounty: %s '%s'", contract.tierName or "?", contract.callsign) end
    if Factions.isPirate(record.faction) then
        local PirateIntel = require("Modules.Sensors.PirateIntel")
        local line = PirateIntel:homeVector(game, record)
        if line then lines[#lines + 1] = line end
    end
    return lines
end

--- A station analysed: a hideout gives itself away.
---@param game Meridian
---@param dock StationDock
---@return string[]
function SignalTracker:readStation(game, dock)
    if dock.hideout then
        if not dock.revealed then game:revealHideout(dock) end
        require("Modules.Sensors.PirateIntel"):clearLead(dock.key)
        return { "traffic: pirate", "verdict: PIRATE HIDEOUT", "fence: buys stolen goods" }
    end
    dock.scannedClean = true
    return { "traffic: lawful", "verdict: no pirate dockings logged" }
end

------------------------------------------------------------------------------
-- The pulse

--- Z: every signal heard is narrowed; one pulsed before from somewhere else
--- is triangulated. Hostile ships in earshot hear it.
---@param game Meridian
---@return boolean fired, string message
function SignalTracker:pulse(game)
    local now = game.simTime or 0
    if now < self.pulseReady then
        return false, string.format("Pulse recharging: %.0fs", self.pulseReady - now)
    end
    local here = game:shipPosition()
    if not here then return false, "" end
    local pc = cfg().pulse
    local usedProbe = false
    do
        local Items = require("Shared.Registries.Items")
        local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
        local probeDef = Items:getByName("Aether Survey Probe")
        local probeId = probeDef and probeDef.id or nil
        local hold = probeId and PlayerCargo:get() or nil
        if probeId and hold and hold:count(probeId) >= 1 and hold:remove(probeId, 1) > 0 then
            usedProbe = true
        end
    end
    self.pulseReady = now + pc.cooldown * (usedProbe and 0.5 or 1.0)
    local good = math.sin(math.rad(pc.goodAngle))
    local narrowed, triangulated = 0, 0
    for _, t in pairs(self.tracks) do
        if not t.identified and t.truth and now - t.seenAt <= 2 then
            local loud = t.loudness
            local f = 1 - (1 - pc.single) * loud
            local fix = t.fix
            if fix and now - fix.t <= pc.fixWindow then
                -- The two bearings' angle at the signal
                local ax, ay, az = fix.x - t.truth.x, fix.y - t.truth.y, fix.z - t.truth.z
                local bx, by, bz = here.x - t.truth.x, here.y - t.truth.y, here.z - t.truth.z
                local la = math.sqrt(ax * ax + ay * ay + az * az)
                local lb = math.sqrt(bx * bx + by * by + bz * bz)
                if la > 1e-6 and lb > 1e-6 then
                    local cos = math.max(-1, math.min(1, (ax * bx + ay * by + az * bz) / (la * lb)))
                    local sin = math.sqrt(1 - cos * cos)
                    local quality = math.min(1, sin / good)
                    local tf = 1 - (1 - pc.best) * quality * loud
                    if tf < f then f = tf end
                    if quality >= 0.5 then triangulated = triangulated + 1 end
                end
            end
            if usedProbe then f = f * 0.45 end
            t.refined = math.min(t.refined or t.passive, t.sigma) * f
            t.sigma = math.min(t.passive, t.refined)
            t.fix = { x = here.x, y = here.y, z = here.z, t = now }
            narrowed = narrowed + 1
        end
    end
    -- Who heard it
    local heard = 0
    for _, record in ipairs(game.npcs and game.npcs.records or {}) do
        if not record.dead and record.body and distance(record.body:getPos(), here) <= pc.heardRange then
            if self:alert(game, record, here) then heard = heard + 1 end
        end
    end
    local prefix = usedProbe and "Aether Survey Probe deployed: " or "Pulse: "
    local msg = string.format("%s%d signal%s narrowed", prefix, narrowed, narrowed == 1 and "" or "s")
    if triangulated > 0 then msg = msg .. string.format(", %d triangulated", triangulated) end
    if narrowed > 0 and triangulated == 0 then msg = msg .. " (move and pulse again to triangulate)" end
    if heard > 0 then msg = msg .. string.format(". %d hostile ship%s heard it.", heard, heard == 1 and "" or "s") end
    return true, msg
end

--- Seconds until the next pulse (0: ready).
---@param now number
---@return number
function SignalTracker:pulseWait(now)
    return math.max(0, self.pulseReady - now)
end

------------------------------------------------------------------------------
-- Approach: to the estimate, not the truth

---@param t SignalTrack
---@return Position|nil pos, number arrival
local function approachTarget(t)
    local e = SignalTracker.estimateOf(t)
    if not e then return nil, 0 end
    local ac = cfg().approach
    local base = (Config.game.autoPilot and Config.game.autoPilot.arrivalRange) or 500
    return Position(e.x, e.y, e.z), math.max(base, t.sigma * ac.arrival)
end

--- Fly to where the sensors put a signal; aimed afresh as it narrows.
---@param game Meridian
---@param key string
---@return boolean
function SignalTracker:approach(game, key)
    local t = self.tracks[key]
    if not t or not game.playerShip then return false end
    if game.docked then
        game:notify("Undock first.", { 1.0, 0.7, 0.3 })
        return false
    end
    local pos, arrival = approachTarget(t)
    if not pos then return false end
    game.arrivalAction = nil
    AutoPilotSystem:engagePosition(game.playerShip, pos, arrival)
    self.approaching = key
    self.approachPos = pos
    self.reaimTimer = cfg().approach.reaim
    game:notify(string.format("Autopilot: to where %s should be (±%s)", t.label,
        UniverseScaleConfig:formatDistance(t.sigma)), { 0.55, 0.85, 1.0 })
    return true
end

---@param game Meridian
---@param dt number
function SignalTracker:updateApproach(game, dt)
    local key = self.approaching
    if not key then return end
    local t = self.tracks[key]
    local ship = game.playerShip
    local ap = ship and ship:isValid() and ship:get(ConstructComponents.AutoPilot)
    if not t or not ap then
        self.approaching = nil
        return
    end
    -- Somebody else took the autopilot (another approach, the player)
    if ap:getTargetPos() ~= self.approachPos or ap:getTargetEntity() ~= nil then
        self.approaching = nil
        return
    end
    if not ap:isActive() then
        self.approaching = nil
        if not t.identified then
            self:select(game, key)
            local scanKey, pulseKey = sensorKeys()
            game:notify(string.format("At the signal's estimated position: pulse (%s) or scan (%s) to pin it down.",
                pulseKey, scanKey), { 0.55, 0.85, 1.0 })
        end
        return
    end
    self.reaimTimer = self.reaimTimer - dt
    if self.reaimTimer > 0 then return end
    self.reaimTimer = cfg().approach.reaim
    local pos, arrival = approachTarget(t)
    if pos then
        ap:setTargetPos(pos)
        ap:setArrivalRange(arrival)
        self.approachPos = pos
    end
end

return SignalTracker
