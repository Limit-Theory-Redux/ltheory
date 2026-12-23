-- Meridian domain controller: TravelAndJump
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local Repro = require('Shared.Tools.Repro')
    local GameRules = require('Shared.GameRules')
    local ShipFlightSystem = require('Modules.Constructs.Systems.ShipFlightSystem')
    local FeedbackCue = D.FeedbackCue
    local ShipVoice = D.ShipVoice
    local UIViewInGame = D.UIViewInGame
    local LoadingScreen = D.LoadingScreen
    local Phase = D.Phase
    local Registry = D.Registry
    local CoreComponentsAll = D.CoreComponentsAll
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local RenderComponent = D.RenderComponent
    local AutoPilotSystem = D.AutoPilotSystem
    local Rulesets = D.Rulesets
    local PlayerStations = D.PlayerStations
    local BountyBoard = D.BountyBoard
    local Items = D.Items
    local GalaxyGenerator = D.GalaxyGenerator
    local Polities = D.Polities
    local JumpGateGenerator = D.JumpGateGenerator
    local JumpGateSystem = D.JumpGateSystem
    local Gatefire = require("Modules.Navigation.Managers.Gatefire")
    local Navigators = require("Modules.Navigation.Managers.Navigators")
    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
    local CombatLog = D.CombatLog
    local PlayerCargo = D.PlayerCargo
    local GalaxyEconomy = D.GalaxyEconomy
    local Demand = D.Demand
    local UniverseScaleConfig = D.UniverseScaleConfig
    local Scenarios = D.Scenarios
    local REBUILD_DELAY_FRAMES = D.REBUILD_DELAY_FRAMES
    local SYSTEM_BANNER_TIME = D.SYSTEM_BANNER_TIME

--- The galaxy, its realms and clans, made once per game: before the first
--- system's stations, which belong to them.
function Meridian:ensureGalaxy()
    if self.galaxy or not self.starSystem then return end
    -- A seed of its own, next to the game seed (RNG.Create mixes the
    -- seed, so neighbouring seeds give unrelated streams)
    self.galaxy = GalaxyGenerator:generate(self.seed + 1, { position = self.systemOrigin },
        UniverseScaleConfig.universe, GameRules:galaxyConfig())
    self:assignRulesets()
    for _, line in ipairs(GalaxyGenerator:describe(self.galaxy)) do
        Log.Info("Galaxy: %s", line)
    end
    -- The first system has its name now
    self:nameCelestials()
end

function Meridian:spawnJumpGates()
    if not self.starSystem then return end
    self:ensureGalaxy()

    local system = self.galaxy.systems[self.currentSystemId]
    self.jumpGates = JumpGateGenerator:createGates({
        seed = system.seed + 2,
        galaxy = self.galaxy,
        systemId = system.id,
        starSystem = self.starSystem,
        planets = self.planets or {},
        belts = self.beltEntities or {},
        star = self.starEntity,
        world = self.world,
        cfg = Config.game.jumpGates,
    })
    -- Each gate's label is where it goes, in the colour of how dangerous
    -- the other side is; the level and who holds it show up close (on
    -- the interact prompt on the gate)
    local levels = Config.game.hostility.levels
    for _, gate in ipairs(self.jumpGates) do
        ---@type { name: string, color: number[] }
        local level = levels[gate.destination.hostility] or levels[1]
        table.insert(self.labeledEntities, {
            entity = gate.entity,
            label = "Gate to " .. gate.destination.name,
            color = level.color,
            category = "gate",
        })
    end
end

--- Each galaxy system's seed and ruleset: the first is the game's own star
--- system (the game seed, the scenario's ruleset); the others pick a ruleset
--- by weight (Config.game.galaxy.rulesets) from their seed.
function Meridian:assignRulesets()
    local choices = Config.game.galaxy.rulesets
    local total = 0
    for _, choice in ipairs(choices) do total = total + choice.weight end

    for _, system in ipairs(self.galaxy.systems) do
        if system.id == 1 then
            system.seed = assert(self.seed, "the galaxy is taken on after the game's seed is set")
            system.ruleset = self.scenario.ruleset or Scenarios.default.ruleset
        else
            local pick = RNG.Create(system.seed):getUniformRange(0, total)
            for _, choice in ipairs(choices) do
                pick = pick - choice.weight
                if pick <= 0 or choice == choices[#choices] then
                    system.ruleset = Rulesets[choice.name]
                    break
                end
            end
        end
    end
    self:assignHostility()
end

--- The galaxy's realms and pirate clans, who holds which system, and so
--- each system's hostility level (Modules/NPC/Polities.lua). The first
--- system is the capital of the first realm; the start may ask for its own
--- level there (the Sandbox's: Peaceful).
function Meridian:assignHostility()
    local start = self.scenario and self.scenario.start
    ---@param text string
    ---@param color number[]|nil
    ---@param systemId integer|nil
    ---@param urgent boolean|string|nil
    Polities.announce = function(text, color, systemId, urgent)
        local MarketNews = require("Modules.Economy.Managers.MarketNews")
        if urgent == "alert" then
            self:alert("SCANNER ARRAY", text, color)
            ShipVoice.play("scanner_activity")
            MarketNews:post(self, systemId, text, color, true)
        elseif urgent then
            self:notify(text, color)
            MarketNews:post(self, systemId, text, color, true)
        else
            MarketNews:post(self, systemId, text, color)
        end
    end
    ---@param rank LadderRank
    require("Modules.NPC.Infamy").onRank = function(rank)
        self:alert("INFAMY", string.format("Infamy: the hideouts call you %s now.", rank.name), { 1.0, 0.45, 0.35 })
        FeedbackCue.emit("faction_rank_up")
    end
    ---@param rank LadderRank
    require("Modules.NPC.Renown").onRank = function(rank)
        self:alert("RENOWN", string.format("Renown: the realms' stations know you as a %s now.", rank.name), { 1.0, 0.85, 0.35 })
        FeedbackCue.emit("faction_rank_up")
    end
    ---@param systemId integer
    Polities.onPlayerLead = function(systemId)
        local PlayerFaction = require("Modules.NPC.PlayerFaction")
        local system = self.galaxy and self.galaxy.systems[systemId]
        local name = system and system.name or ("System " .. systemId)
        if PlayerFaction.founded then
            self:alert("CLAIM READY", string.format(PlayerFaction:isPirate()
                and "%s will bend the knee to %s for %s. Claim it from the galaxy map or the Factions tab."
                or "The council of %s will accept the charter of %s for %s. Claim it from the galaxy map or the Factions tab.",
                name, PlayerFaction.name, PlayerWallet.format(PlayerFaction:claimCost(systemId))),
                PlayerFaction:color())
        else
            self:alert("CLAIM READY", string.format("Your goodwill now leads in %s. Found a faction to claim it.", name), { 1.0, 0.82, 0.3 })
        end
        FeedbackCue.emit("alert_chime")
    end
    Polities.onHostilityChange = function()
        self:refreshHostilities()
    end
    Polities:generate(self.galaxy, assert(self.seed, "the galaxy is taken on after the game's seed is set") + 11,
        start and start.homeLevel or nil, self.currentSystemId or 1)
    for _, polity in ipairs(Polities.list) do
        Log.Info("Galaxy: %s (%s), %d systems", polity.name, polity.kind, Polities:heldBy(polity.id))
    end
end

--- Follow a route through the galaxy: autopilot to the gate of the next
--- system on it; arriving there jumps (see `updateJumps`), and in each new
--- system the course carries on until the last.
---@param route integer[] the systems after the current one
function Meridian:setCourse(route)
    if not route or #route == 0 then
        self.course = nil
        return
    end
    self.course = route
    self:continueCourse()
end

--- Autopilot to the gate of the course's next system, if there is one here.
function Meridian:continueCourse()
    if not self.course or #self.course == 0 or not self.gateWatch then
        self.course = nil
        return
    end
    local here = self.currentSystemId or 1
    local size = self:playerHullClass()
    if self.galaxy and not Gatefire.toll(here, self.course[1], size, Navigators.licensed()) then
        -- That gate has run low since the course was set: another way round
        self.course = Gatefire.route(self.galaxy, here, self.course[#self.course], size, Navigators.licensed()) or self.course
    end
    local gate = JumpGateSystem:gateTo(self.gateWatch, self.course[1])
    if not gate then
        Log.Warn("Course: no gate to %s here", self.galaxy.systems[self.course[1]].name)
        self.course = nil
        return
    end
    AutoPilotSystem:engageEntity(self.playerShip, gate.entity,
        Config.game.jumpGates.activationRange * 0.5)
end

--- Whether the ship is slow enough to go through a gate: out of warp speed
--- (not engaged, charging down or still winding down) and near its normal
--- top speed. A gate does not take a ship at warp: it slows first.
---@return boolean
function Meridian:slowEnoughForGate()
    local ship = self.playerShip
    if not ship then return false end
    local drive = ship:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState() or "idle"
    if state == "active" or state == "decelerating" then return false end
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return false end
    local cfg = Config.game.jumpGates
    return rb:getSpeed() <= Config.game.shipFlight.maxSpeedGame * (cfg.entrySpeed or 1.6)
end

local StateMachine = require("Shared.Helpers.StateMachine")

-- How fast the camera turns round the wreck behind the death screen
-- (radians per second: a turn in about 70 s)
local DEATH_ORBIT = 0.09

--- System jump lifecycle:
---
---   idle ---> gate_spool  ---> departing ---> transit ---> arriving ---> idle
---     |-----> drive_spool --->   ^                            |
---     '------------------------->'                            '---> gate/drive/departing
---@enum JumpPhase
local JumpPhase = {
    Idle       = "idle",
    GateSpool  = "gate_spool",
    DriveSpool = "drive_spool",
    Departing  = "departing",
    Transit    = "transit",
    Arriving   = "arriving",
}

local JUMP_TRANSITIONS = {
    [JumpPhase.Idle]       = { [JumpPhase.GateSpool] = true, [JumpPhase.DriveSpool] = true, [JumpPhase.Departing] = true, [JumpPhase.Transit] = true },
    [JumpPhase.GateSpool]  = { [JumpPhase.Departing] = true, [JumpPhase.Idle] = true },
    [JumpPhase.DriveSpool] = { [JumpPhase.Departing] = true, [JumpPhase.Idle] = true },
    [JumpPhase.Departing]  = { [JumpPhase.Transit] = true, [JumpPhase.Idle] = true },
    [JumpPhase.Transit]    = { [JumpPhase.Arriving] = true, [JumpPhase.Idle] = true },
    [JumpPhase.Arriving]   = { [JumpPhase.Idle] = true, [JumpPhase.GateSpool] = true, [JumpPhase.DriveSpool] = true, [JumpPhase.Departing] = true },
}

---@param self Meridian
---@return StateMachine
local function jumpFsm(self)
    if not self._jumpFsm then
        self._jumpFsm = StateMachine.new("JumpSequence", JumpPhase.Idle, JUMP_TRANSITIONS)
    end
    return self._jumpFsm
end

--- Clear all jump sequence sub-states and reset the jump FSM to idle.
function Meridian:resetJumpState()
    jumpFsm(self):reset(JumpPhase.Idle)
    self.gateSpool = nil
    self.driveJump = nil
    self.jumpDepart = nil
    self.jump = nil
    self.arrivalGrace = nil
end

--- Each simulation step: a jump when the ship flew through a gate, or when
--- the course's autopilot brought it to the gate it heads for. Either way
--- only out of warp and at flight speed: at warp the ring is flown through
--- and the course's gate passed, the autopilot slows and comes back. Then
--- the gate spools up for a moment (`gateSpool`, its line on the HUD)
--- before the jump, rather than cutting from warp to the loading screen.
---@param dt number|nil
function Meridian:updateJumps(dt)
    local fsm = jumpFsm(self)
    local phase = fsm:get()
    if phase == JumpPhase.Departing or phase == JumpPhase.Transit or phase == JumpPhase.DriveSpool then
        return
    end
    if not self.gateWatch or #self.gateWatch.gates == 0 then return end
    local rb = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local pos = rb:getPos()
    local cfg = Config.game.jumpGates
    -- Fresh out of warp, the gate takes a few seconds more to spool
    local drive = self.playerShip:get(ConstructComponents.TravelDrive)
    local driveState = drive and drive:getState() or "idle"
    if driveState == "active" or driveState == "decelerating" then
        self.warpSettle = cfg.postWarpDelay
    elseif self.warpSettle then
        self.warpSettle = self.warpSettle - (dt or 0)
        if self.warpSettle <= 0 then self.warpSettle = nil end
    end

    -- A gate spooling up: it goes when the time is up, unless the ship left
    local spool = self.gateSpool
    if spool then
        local c = spool.gate.position
        local dx, dy, dz = pos.x - c.x, pos.y - c.y, pos.z - c.z
        if dx * dx + dy * dy + dz * dz > (cfg.activationRange * 1.6) ^ 2 then
            self.gateSpool = nil
            fsm:to(JumpPhase.Idle, "left gate field")
            self:notify("Left the gate's field: jump canceled.", { 1.0, 0.75, 0.35 })
            ShipVoice.play("jump_aborted")
        else
            spool.left = spool.left - (dt or 0)
            if spool.left <= 0 then
                self.gateSpool = nil
                self:startJump(spool.gate)
                return
            end
        end
        JumpGateSystem:update(self.gateWatch, pos) -- keep its sides current
        return
    end

    local slow = self:slowEnoughForGate()
    local lastPos = self.gateWatch.lastPos
    local crossed = JumpGateSystem:update(self.gateWatch, pos)
    if crossed and slow then
        self:spoolGate(crossed)
        return
    end

    if self.course and #self.course > 0 and slow then
        local gate = JumpGateSystem:gateTo(self.gateWatch, self.course[1])
        if gate and JumpGateSystem:passedWithin(gate, lastPos, pos, cfg.activationRange) then
            self:spoolGate(gate)
        end
    end
end

--- The class of the hull the player flies: "S", "M", "L" or "C".
---@return string
function Meridian:playerHullClass()
    local loadout = self.playerShip and self.playerShip:get(ConstructComponents.Loadout)
    return loadout and loadout.hullClass or "S"
end

--- The gate takes the ship: a moment's spool-up, then the jump.
---@param gate JumpGatePlacement
function Meridian:spoolGate(gate)
    local fsm = jumpFsm(self)
    if not fsm:can(JumpPhase.GateSpool) then return end
    if not Gatefire.toll(self.currentSystemId or 1, gate.destination.id, self:playerHullClass(), Navigators.licensed()) then
        -- (a course would ask again every step)
        if (self.simTime or 0) >= (self.gateRefusedUntil or 0) then
            self.gateRefusedUntil = (self.simTime or 0) + 12
            self:notify(Gatefire.state(self.currentSystemId or 1, gate.destination.id) == "dark"
                and "The gate is out. Light it with gatefire, wait for the Vesperate, or take another way."
                or "The gate is too low on gatefire for a capital ship. Bring it fuel, or take another way."
                    .. (Gatefire.toll(self.currentSystemId or 1, gate.destination.id, self:playerHullClass(), true)
                        and " A licensed navigator could book you a passage." or ""),
                { 1.0, 0.45, 0.35 })
        end
        return
    end
    local spoolScale = math.max(0.25, self:fitStat("warpSpool", 1)) * Navigators.spool(self)
    local time = (Config.game.jumpGates.spoolTime or 1.5) / spoolScale + math.max(0, self.warpSettle or 0)
    -- Down to its embers, a gate takes large ships one at a time
    local queue = Gatefire.queueFor(self.currentSystemId or 1, gate.destination.id, self:playerHullClass())
    if queue > 0 then
        self:notify(string.format("The gate is down to its embers. Large ships wait their turn: %ds.", queue),
            { 1.0, 0.75, 0.35 })
        time = time + queue
    end
    if time <= 0 then
        self:startJump(gate)
        return
    end
    if fsm:to(JumpPhase.GateSpool, gate.destination and gate.destination.name) then
        self.gateSpool = { gate = gate, left = time, total = time }
        FeedbackCue.emit("jump_spool")
        ShipVoice.play("jump_initiating", { skipCue = true })
    end
end

--- The nearest gate, if it is close enough to jump through with F (interact).
---@return JumpGatePlacement|nil
function Meridian:gateInRange()
    if not self.gateWatch or not self.playerShip then return nil end
    local pos = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local gate, dist = JumpGateSystem:nearest(self.gateWatch, pos)
    if gate and dist < Config.game.jumpGates.activationRange then return gate end
    return nil
end

------------------------------------------------------------------------------
-- The jump drive (Config.game.jumpDrive): a capital's way between systems
-- without a gate
------------------------------------------------------------------------------

--- How far the fitted jump drive reaches, in shares of the galaxy's radius
--- (0: no drive).
---@return number
function Meridian:jumpDriveReach()
    return self:fitStat("jumpRange", 0) or 0
end

--- How far a system is from this one, in shares of the galaxy's radius.
---@param targetId integer
---@return number|nil
function Meridian:galaxyDistance(targetId)
    local galaxy = self.galaxy
    if not galaxy then return nil end
    local here = galaxy.systems[self.currentSystemId]
    local there = galaxy.systems[targetId]
    if not here or not there or not galaxy.radius or galaxy.radius <= 0 then return nil end
    local a, b = here.position, there.position
    return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2) / galaxy.radius
end

--- The ember the next jump burns: the best there is in the hold.
---@return { item: string, rest: number, tear: number }|nil ember
---@return ItemDefinition|nil def
function Meridian:jumpEmber()
    for _, ember in ipairs(Config.game.jumpDrive.embers) do
        local def = Items:getByName(ember.item)
        if def and PlayerCargo:get():count(def.id) >= 1 then return ember, def end
    end
    return nil, nil
end

--- Whether the drive can jump to a system now, and if not, why.
---@param targetId integer|nil
---@return boolean, string|nil reason
function Meridian:canDriveJump(targetId)
    local reach = self:jumpDriveReach()
    if reach <= 0 then return false, "no jump drive fitted (a capital's C module)" end
    if self.flow and not self.flow:is(Phase.InSystem) then return false, "not now" end
    if not targetId or targetId == self.currentSystemId then return false, "you are in that system" end
    if self.docked then return false, "undock first" end
    local phase = jumpFsm(self):get()
    if phase ~= JumpPhase.Idle and phase ~= JumpPhase.Arriving then return false, "already jumping" end
    local d = self:galaxyDistance(targetId)
    if not d then return false, "no such system" end
    if d > reach then
        return false, string.format("out of reach (%.0f%% of the drive's range)", 100 * d / reach)
    end
    local left = (self.jumpDriveReady or 0) - (self.simTime or 0)
    if not Navigators.aboard() then
        return false, "needs a navigator aboard (a station's Crew tab)"
    end
    if left > 0 then return false, string.format("your navigator is resting: %ds", math.ceil(left)) end
    if not self:jumpEmber() and not Navigators.throughRift(self) then
        return false, "needs a Void Ember in the hold"
    end
    return true
end

--- What the galaxy map says about jumping to a system with the drive.
---@param targetId integer
---@return string|nil text, number[]|nil color
function Meridian:jumpDriveLine(targetId)
    if self:jumpDriveReach() <= 0 or targetId == self.currentSystemId then return nil end
    if self.driveJump then
        return string.format("Jump drive charging: %ds", math.ceil(self.driveJump.time)), { 0.6, 0.9, 1.0 }
    end
    local ok, reason = self:canDriveJump(targetId)
    if ok then
        if Navigators.throughRift(self) then return "J: jump drive (through the rift)", { 0.4, 1.0, 0.6 } end
        local ember = self:jumpEmber()
        return "J: jump drive (burns 1 " .. (ember and ember.item or "Void Ember") .. ")", { 0.4, 1.0, 0.6 }
    end
    return "Jump drive: " .. reason, { 1.0, 0.6, 0.4 }
end

--- Start the drive's charge toward a system.
---@param targetId integer
function Meridian:engageJumpDrive(targetId)
    local fsm = jumpFsm(self)
    if self.driveJump then
        self.driveJump = nil
        fsm:to(JumpPhase.Idle, "jump drive cancelled")
        self:notify("Jump drive charge canceled.", { 0.75, 0.8, 0.85 })
        ShipVoice.play("jump_aborted")
        return
    end
    local ok, reason = self:canDriveJump(targetId)
    if not ok then
        self:notify("Jump drive: " .. reason, { 1.0, 0.6, 0.4 })
        return
    end
    local spoolScale = math.max(0.25, self:fitStat("warpSpool", 1)) * Navigators.spool(self)
    local spoolTime = Config.game.jumpDrive.spoolTime / spoolScale
    if fsm:to(JumpPhase.DriveSpool, self.galaxy.systems[targetId].name) then
        self.driveJump = { to = targetId, time = spoolTime }
        self:notify(string.format("Jump drive charging for %s: %.1fs", self.galaxy.systems[targetId].name,
            spoolTime), { 0.6, 0.9, 1.0 })
        FeedbackCue.emit("jump_drive_spool")
        ShipVoice.play("jump_initiating", { skipCue = true })
    end
end

--- The crossing. An ember burns down for it, unless a stray takes the ship
--- through an open rift. How long the navigator rests after it is up to the
--- ember, to them, and to a cup of Quieting Draught. A cut ember or a stray
--- may leave a rift where the ship was, and a stray may miss.
---@param to integer
---@return integer landed the system the ship comes out in
function Meridian:cross(to)
    local cfg = Config.game.jumpDrive
    local hold = PlayerCargo:get()
    local ember, def = self:jumpEmber()
    if Navigators.throughRift(self) then
        ember = { item = "", rest = 1, tear = 0, strain = 0 }
    elseif ember and def then
        hold:remove(def.id, 1)
    else
        return to
    end
    local rest = cfg.cooldown * ember.rest * Navigators.rest()
    local draught = Items:getByName(cfg.draught)
    if draught and hold:count(draught.id) >= 1 then
        hold:remove(draught.id, 1)
    else
        rest = rest * cfg.restless
        self:logMessage("There was no Quieting Draught aboard. Your navigator will need a long rest.", { 1.0, 0.75, 0.35 })
    end
    self.jumpDriveReady = (self.simTime or 0) + rest
    local far = (self:galaxyDistance(to) or 0) > self:jumpDriveReach() * 0.5
    local landed, tore = Navigators.cross(self, to, far, ember.strain)
    local pos = self:shipPosition()
    if pos and (tore or math.random() < ember.tear) then
        require("Modules.Exploration.Managers.ResourceZones"):tear(self, pos, cfg.tearLasts)
        self:notify(tore and "The crossing tore. You have left a rift behind you."
            or "The ember burned through. You have left a rift behind you.", { 0.80, 0.66, 1.00 })
        Navigators.notice(self, Config.game.navigators.noticedBy.tear)
    end
    if landed ~= to then
        self:notify(string.format("The crossing slid. This isn't %s: you've come out at %s.",
            self.galaxy.systems[to].name, self.galaxy.systems[landed].name), { 1.0, 0.75, 0.35 })
    end
    return landed
end

--- Each frame: the charge runs down, and at its end the ship jumps.
---@param dt number
function Meridian:updateJumpDrive(dt)
    local charge = self.driveJump
    if not charge then return end
    local fsm = jumpFsm(self)
    if self.docked or self.jump or self.jumpDepart or not self.playerShip then
        self.driveJump = nil
        if fsm:is(JumpPhase.DriveSpool) then fsm:to(JumpPhase.Idle, "drive jump aborted") end
        return
    end
    charge.time = charge.time - dt
    if charge.time > 0 then return end
    self.driveJump = nil
    if fsm:is(JumpPhase.DriveSpool) then fsm:to(JumpPhase.Idle, "drive charge ready") end
    -- Checked again: the hold or the fit may have changed while it charged
    local ok, reason = self:canDriveJump(charge.to)
    if not ok then
        self:notify("Jump drive: " .. reason, { 1.0, 0.6, 0.4 })
        ShipVoice.play("jump_aborted")
        return
    end
    self:startJump({ destination = self.galaxy.systems[self:cross(charge.to)] }, true)
end

--- Jump through a gate: the screen goes dark, this star system goes, and a
--- few frames later (the GPU frees the old system's memory meanwhile) the
--- destination is built and the ship arrives at its gate back.
---@param gate JumpGatePlacement|{ destination: GalaxySystem } (the jump drive: no gate)
---@param drive boolean|nil by the jump drive: the ship arrives in open space
function Meridian:startJump(gate, drive)
    local fsm = jumpFsm(self)
    if self.jumpDepart or self.jump or not fsm:can(JumpPhase.Departing) then return end
    self.gateSpool = nil
    self.driveJump = nil
    if not self.flow:to(Phase.Jumping, gate.destination and gate.destination.name) then return end
    fsm:to(JumpPhase.Departing, gate.destination and gate.destination.name)
    FeedbackCue.emit("jump_transit")
    ShipVoice.play("jump_initiating", { skipCue = true })
    local from = assert(self.currentSystemId, "a jump starts from a system")
    local to = gate.destination.id
    if not drive then
        -- The toll: whoever can't pay it all pays what they have, so nobody
        -- is stranded
        local toll = math.min(Gatefire.toll(from, to, self:playerHullClass(), Navigators.licensed()) or 0, PlayerWallet:get())
        if toll > 0 then
            PlayerWallet:remove(toll, "gate toll")
            self:notify(string.format("Gate toll paid: %s", PlayerWallet.format(toll)), { 0.75, 0.8, 0.85 })
        end
        Gatefire.passage(from, to, self:playerHullClass())
    end
    Log.Info("Jump: %s -> %s", self.galaxy.systems[from].name, gate.destination.name)
    Repro.fact("system", string.format("jumped to %s (%s)", gate.destination.name, tostring(to)))

    if self.course and self.course[1] == to then
        table.remove(self.course, 1)
        if #self.course == 0 then self.course = nil end
    elseif self.course then
        self.course = nil -- flew off course
    end
    AutoPilotSystem:disengage(self.playerShip)

    -- Close any map (a course can jump while one is open)
    self:closeMap()

    -- The loading screen comes up over the view while the world goes on
    -- under it; the system is left once it covers the view
    -- (`updateJumpDepart`), so there is no cut to black.
    local destination = self.galaxy.systems[to]
    local levels = Config.game.hostility.levels
    ---@type { name: string, color: number[], description?: string }
    local level = destination and levels[destination.hostility] or levels[1]
    local fade = Config.game.jumpGates.departFade
    LoadingScreen.show({
        fadeIn = fade,
        kind = "jump",
        kicker = drive and "Jump drive to" or "Jumping to",
        title = gate.destination.name,
        subtitle = level and level.name or nil,
        note = level and level.description or nil,
        from = self.galaxy and self.galaxy.systems[self.currentSystemId]
            and self.galaxy.systems[self.currentSystemId].name or nil,
        color = level and level.color or nil,
        minTime = 1.6,
        steps = { "Entering the gate's field", "Crossing", "Forming " .. gate.destination.name, "Arriving" },
    })
    self.jumpDepart = { gate = gate, drive = drive, from = from, to = to, left = fade }
end

--- The view fading into the loading screen: the system is left when the
--- fade is done.
---@param dt number
function Meridian:updateJumpDepart(dt)
    local depart = self.jumpDepart
    if not depart then return end
    -- (a long frame, a hitch, takes no more than a 30th of the fade: it is
    -- never skipped)
    depart.left = depart.left - math.min(dt, 1 / 30)
    if depart.left > 0 then return end
    self.jumpDepart = nil
    self:leaveSystem(depart)
end

--- Queue the cooperative destination-system build in SceneBuild.
function Meridian:queueJumpBuild()
    ---@async
    local function build()
        self:finishJump()
        LoadingScreen.finish()
    end
    self:queueSceneBuild("jump", REBUILD_DELAY_FRAMES, build)
end

--- Enter jump transit directly from idle for a cross-system save load
--- (called from SaveAndLifecycle:finishLoad, skipping spool and departure fade).
---@param targetSystemId integer
---@param targetName string
---@param arrival SavedPlayer
function Meridian:beginSaveJumpTransit(targetSystemId, targetName, arrival)
    self.flow:to(Phase.Jumping, "to the saved system")
    jumpFsm(self):to(JumpPhase.Transit, "save load to " .. targetName)
    self.jump = {
        from = nil,
        to = targetSystemId,
        name = targetName,
        frames = REBUILD_DELAY_FRAMES,
        arrival = arrival,
    }
    self:queueJumpBuild()
end

--- The first half of a jump, under the loading screen: the system left
--- behind is recorded and taken down.
---@param depart { gate: JumpGatePlacement|{ destination: GalaxySystem }, drive: boolean|nil, from: integer, to: integer }
function Meridian:leaveSystem(depart)
    local gate, from, to = depart.gate, depart.from, depart.to
    -- The stations left behind go on in the background (GalaxyEconomy)
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key and dock.entity:isValid() and not PlayerStations.isOwnedKey(dock.key) then
            GalaxyEconomy:record(dock.key, from, dock.label, dock.entity, self.simTime or 0)
        end
    end
    -- Its belts' ores, for its miners, and when it next expands
    ---@type integer[]
    local oreIds = {}
    for id in pairs(self.npcs and self.npcs.mining and self.npcs.mining:ores() or {}) do oreIds[#oreIds + 1] = id end
    table.sort(oreIds)
    GalaxyEconomy:recordSystem(from, oreIds, Demand.nextProject)
    self:closeMap()

    -- Leaving the scenario's own system ends the scenario: its things go
    -- with the scene (destroyScene runs its teardown), and from the next
    -- system on it is plain travel (finishJump).
    self.jump = { from = from, to = to, name = gate.destination.name, frames = REBUILD_DELAY_FRAMES, drive = depart.drive }
    jumpFsm(self):to(JumpPhase.Transit, gate.destination.name)
    self:queueJumpBuild()
    self:destroyScene(true)
    if self.skybox then
        Registry:destroyEntity(self.skybox, Enums.Registry.EntityDestroyMode.DestroyChildren)
        self.skybox = nil
    end
    UIViewInGame:setPlayer(nil)
end

--- The second half of a jump: build the destination system around the ship.
---@async
function Meridian:finishJump()
    local jump = assert(self.jump, "no jump is under way")
    local galaxy = assert(self.galaxy, "a jump needs a galaxy")
    local system = galaxy.systems[jump.to]
    self.currentSystemId = jump.to
    require("Modules.Progression.Academy"):note("jump")
    -- The system left is decided now (with what the player did there)
    Polities:enter(jump.to)

    self.scenario = {
        id = self.scenario.id,
        name = self.scenario.name,
        ruleset = self.scenario.ruleset,
        orbits = self.scenario.orbits,
        start = self.scenario.start,
        rules = self.scenario.rules,
        settings = self.scenario.settings,
    }
    UIViewInGame:setOverlayLines(nil)

    LoadingScreen.stage("Crossing", 0.12)
    self.rng = RNG.Create(system.seed)
    self:createSkybox(system.seed)

    self.sceneEntities = {}
    self.sceneConstructs = {}
    LoadingScreen.stage("Forming " .. (system.name or "the system"), 0.25)
    self:generateUniverse(system.ruleset, system.seed)
    LoadingScreen.stage("Building stations", 0.58)
    self:spawnStations()
    LoadingScreen.stage("Opening the gates", 0.70)
    self:spawnJumpGates()
    self.gateWatch = JumpGateSystem:watch(self.jumpGates)
    LoadingScreen.stage("Arriving", 0.78)

    if jump.arrival then
        -- A loaded game arriving where it was saved
        self:placeShipFromSave(jump.arrival)
        if not jump.arrival.position then self:placeShipAtArrival(nil) end
    elseif jump.drive then
        -- The jump drive: in the system's open space, no gate
        self:placeShipAtArrival(nil)
    else
        self:placeShipAtArrival(jump.from)
    end
    assert(self.player, "the player outlives a jump"):setShip(self.playerShip)
    UIViewInGame:setPlayer(self.player)
    LoadingScreen.stage("Ships under way", 0.86)
    self:populateSystem()
    self:collectSceneSystems()
    local MeridianSensors = require("Modules.Sensors.MeridianSensors")
    UIViewInGame:setScenarioHud(MeridianSensors:setup(self))

    self.jump = nil
    self.flow:to(Phase.InSystem, "arrived")
    -- A moment unseen on arrival, while the ship holds still (updateArrivalGrace)
    if not jump.arrival then self:startArrivalGrace() end
    if jumpFsm(self):is(JumpPhase.Transit) then
        jumpFsm(self):to(JumpPhase.Idle, jump.arrival and "save load arrived" or "arrived without grace")
    end
    self.jumpFade = nil -- the loading screen fades out over the arrival
    self.systemBanner = SYSTEM_BANNER_TIME
    self:resetShipVoiceState(false)
    require("Modules.Exploration.Managers.SystemSurveyLog"):recordSystemVisit(self)
    if jump.arrival then
        self:dockFromSave(jump.arrival)
    else
        FeedbackCue.emit("jump_arrive")
        ShipVoice.play("jump_complete", { skipCue = true })
        self:announceSystemSecurity()
        self:autosave()
        self:continueCourse()
        if self.pendingHomeDock and self.homeStation and self.homeStation.systemId == (self.currentSystemId or 1) then
            self:navigateHome()
        end
    end
end

--- Arriving through a gate or by the jump drive: for a while nothing sees
--- the ship (as if docked) while it holds still and its guns are quiet, so
--- a system's ships don't jump it as it loads in. Moving or firing ends it.
function Meridian:startArrivalGrace()
    local cfg = Config.game.jumpGates
    if (cfg.arrivalGrace or 0) <= 0 then return end
    self.arrivalGrace = { left = cfg.arrivalGrace }
    jumpFsm(self):to(JumpPhase.Arriving, "arrival grace started")
    self:setPlayerTargetable(false)
    self:updatePlayerVisibility()
end

--- Whether other ships' guns can pick the player's ship: not while cloaked
--- or under arrival cover.
---@param targetable boolean
function Meridian:setPlayerTargetable(targetable)
    local t = self.playerShip and self.playerShip:get(ConstructComponents.Targetable)
    if t then t:setEnabled(targetable) end
end

--- Whether something already hides the player's ship from other ships' guns.
---@return boolean
function Meridian:unseen()
    return self.docked ~= nil or self.playerDead ~= nil or self.arrivalGrace ~= nil
        or (self.cloak ~= nil and self.cloak.active == true)
        or require("Modules.Constructs.Systems.Deception").masked(self)
end

--- The arrival grace runs down; it ends early once the ship moves or fires.
---@param dt number
function Meridian:updateArrivalGrace(dt)
    local grace = self.arrivalGrace
    if not grace then return end
    local cfg = Config.game.jumpGates
    local ship = self.playerShip
    local moved = false
    if ship and ship:isValid() then
        -- Top speed as the HUD's speed tape has it (SpeedFeelSystem:readShip)
        ---@type { ProfileOf: fun(ship: Entity): { maxSpeed: number } }|nil
        local profile = ConstructComponents.FlightProfile
        local top = profile and profile.ProfileOf(ship).maxSpeed or Config.game.shipFlight.maxSpeedGame
        moved = ShipFlightSystem:getSpeed(ship) > cfg.graceSpeed * top
    end
    local fired = self.playerBattery ~= nil and self.playerBattery:isFiring()
    grace.left = grace.left - dt
    if grace.left <= 0 or moved or fired or self.docked or self.playerDead then
        self.arrivalGrace = nil
        if jumpFsm(self):is(JumpPhase.Arriving) then
            jumpFsm(self):to(JumpPhase.Idle, "arrival grace ended")
        end
        self:setPlayerTargetable(not self:unseen())
        if not self.docked and not self.playerDead then
            self:notify(grace.left <= 0 and "Arrival cover gone: you can be seen."
                or "On the move: arrival cover gone.", { 0.7, 0.7, 1.0 })
        end
        self:updatePlayerVisibility()
    end
end

--- Put the player's ship (a new one of the same kind: it arrives at rest)
--- just outside the gate that leads back to `fromId`, on the far side from
--- that system, facing away from the gate.
---@param fromId integer|nil
function Meridian:placeShipAtArrival(fromId)
    local cfg = Config.game.jumpGates
    local gate = JumpGateSystem:gateTo(self.gateWatch, fromId)
    ---@type Position
    local position
    ---@type Vec3f
    local facing
    if gate then
        local a, d = gate.axis, gate.radius * cfg.arrivalDistance
        position = Position(gate.position.x - a.x * d, gate.position.y - a.y * d, gate.position.z - a.z * d)
        facing = Vec3f(-a.x, -a.y, -a.z)
    else
        position = self:defaultShipSpawn()
    end

    self:respawnPlayerShip(position, facing)

    JumpGateSystem:reset(self.gateWatch)
end

------------------------------------------------------------------------------
-- The ship lost
--
-- When the hull reaches zero the ship blows up (WeaponCombatSystem's death
-- explosion) and is gone: hidden, frozen where it died, out of the fight,
-- its guns silent. Nothing flies any more; the camera goes to the orbit view
-- round the wreck so the player can swing it about (right mouse) and see
-- what happened, while the screen fades down (DeathPanel) and offers the
-- way back. Escape and the pause menu still work.
--
-- One life a pilot, no reloading: the death is settled and saved the
-- moment it happens (`settleDeath`). The wreck keeps the cargo and every
-- fitting, to be found and picked over; the pilot comes back at the
-- nearest station in a basic hull (the same hull, if it was insured), with
-- credits, storage, holdings and standing as they were.

--- Once a frame: has the ship just been lost? And the death's clock.
---@param dt number
function Meridian:checkPlayerDeath(dt)
    if self.playerDead then
        self.playerDead.time = self.playerDead.time + dt
        return
    end
    if self.docked or self.debugGod or not self:isTravelGame() then return end
    local ship = self.playerShip
    local health = ship and ship:isValid() and ship:get(CoreComponentsAll.Health)
    if health and health:isDestroyed() then self:enterDeath() end
end

--- The ship is lost: take it out of the world and the player out of it.
function Meridian:enterDeath()
    ShipVoice.play("hull_failure", { force = true })
    -- Behind the death screen the camera turns slowly round the wreck
    require("Modules.Cameras.FreeLook").setDrift(DEATH_ORBIT)
    -- Whatever was being asked (fire on them? turn them hostile?) no longer stands
    self.confirmation = nil
    local ship = assert(self.playerShip, "only a ship can be destroyed")
    local now = self.simTime or 0
    local lastCause = CombatLog:getLastCause(ship, now)
    local attacker = lastCause and lastCause.attacker or nil
    local killer = attacker and self:contactName(attacker) or nil
    local cause = (not attacker) and lastCause and lastCause.hazard or nil
    ---@type MeridianPlayerDeath
    local dead = {
        time = 0,
        killer = killer,
        cause = cause,
        hudWasHidden = self.hudHidden,
    }
    self.playerDead = dead
    local attribution = killer or (cause and cause:lower())
    Log.Info("The player's ship was destroyed%s", attribution and (" by " .. attribution) or "")
    -- The vouchers aboard go with it; a bounty target that did it remembers
    dead.lostVouchers = BountyBoard:loseVouchers()
    local killerRecord = attacker and self.npcs and self.npcs:recordOf(attacker)
    local killerContract = killerRecord and BountyBoard:contractOn(killerRecord)
    if killerContract then
        local n = BountyBoard:promote(killerContract, "won")
        BountyBoard:abandon(killerContract)
        dead.nemesis = string.format("%s has become a %s Nemesis.", n.callsign, BountyBoard.tier(n.tier).name)
    end

    -- Its hull cover, if it had one: a new hull of the kind
    local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
    local lostShip = PlayerFleet:active()
    dead.hull = lostShip and lostShip.name or nil
    local system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    dead.system = system and system.name or nil
    dead.recorder = require("Modules.Constructs.Systems.FlightRecorder"):summary(self.simTime or 0)
    if lostShip then PlayerFleet:record(ship) end
    Navigators.lost(self)
    local insuredHull = require("Modules.Economy.Managers.ShipInsurance"):claim(lostShip)

    -- The wreck keeps all of it: the cargo and every fitting
    local deathPos = self:shipPosition()
    if deathPos then
        ---@type { id: integer, units: integer, name: string }[]
        local drops = {}
        -- (a Dead Man's Covenant has sent its share home and scuttled the rest)
        dead.sentHome = require("Modules.Constructs.Systems.Deception").sendHome(self, self:respawnDock())
        for _, entry in ipairs(dead.sentHome and {} or PlayerCargo:list()) do
            local units = math.floor(entry.units or 0)
            if entry.item and units > 0 then
                drops[#drops + 1] = { id = entry.item.id, units = units, name = entry.item.displayName }
            end
        end
        if lostShip then
            local Fittings = require("Shared.Registries.Fittings")
            for _, fitId in ipairs(PlayerFleet.fittingIds(lostShip)) do
                local fit = Fittings:get(fitId)
                local def = fit and fit.itemId and Items:getDefinition(fit.itemId)
                if def then
                    drops[#drops + 1] = { id = def.id, units = 1, name = def.displayName }
                end
            end
        end
        if #drops > 0 then
            require("Modules.Exploration.Managers.SalvageSites"):spawnPlayerWreck(
                self, deathPos, lostShip and lostShip.name or "Ship", drops)
            dead.wreckItems = #drops
        end
    end

    -- What it was doing stops
    if self.flow then self.flow:to(Phase.Dead, "ship destroyed") end
    AutoPilotSystem:disengage(ship)
    require("Modules.Constructs.Systems.TravelDriveSystem"):reset(ship)
    self:stopAllHarvesting({ force = true })
    self:stopLunarBeams()
    if self.cloak then self.cloak.active = false end
    require("Modules.Sensors.MeridianSensors"):clearPulseExposure()
    self.course = nil
    self:resetJumpState()
    self:cancelDockFade()
    self:clearArrivalAction()
    self:setDebugMenuOpen(false)
    self:dismissOpenUI()
    self:uiCoordinator():syncCursor()

    -- Gone: unseen, untouchable, out of the fight, its guns silent
    local render = ship:get(RenderComponent)
    if render then render:setVisible(false) end
    for _, mount in pairs(self.playerMounts or {}) do
        local turretRender = mount.entity and mount.entity:isValid() and mount.entity:get(RenderComponent)
        if turretRender then turretRender:setVisible(false) end
    end
    local targetable = ship:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(false) end
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if rb then
        rb:setCollidable(false)
        rb:setKinematic(true) -- held where it died
    end
    if self.playerBattery then
        self.weaponCombat:removeBattery(self.playerBattery)
        self.playerBattery = nil
        self.weaponCombat:removeRiders(self.playerTurretRiders)
        self.playerTurretRiders = nil
    end

    -- The player only looks: the orbit camera round the wreck, no flying
    self.player.dead = true
    self.player:setOrbitTarget(nil)
    self.player:setMode(Enums.CameraMode.Orbit)
    self.hudHidden = true
    self:settleDeath(dead, lostShip, insuredHull)
end

--- The station a lost pilot comes back to: the nearest lawful one in the
--- system, else the nearest of any.
---@return StationDock|nil
function Meridian:respawnDock()
    local shipPos = self:shipPosition()
    local places = self.npcs and self.npcs.places
    local bestLawful, bestLawfulD = nil, math.huge
    local bestAny, bestAnyD = nil, math.huge
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.entity and dock.entity:isValid() then
            local rbCmp = dock.entity:get(PhysicsComponents.RigidBody)
            local rb = rbCmp and rbCmp:getRigidBody()
            local dp = rb and rb:getPos()
            local d = 0
            if shipPos and dp then
                local dx, dy, dz = dp.x - shipPos.x, dp.y - shipPos.y, dp.z - shipPos.z
                d = math.sqrt(dx * dx + dy * dy + dz * dz)
            end
            if d < bestAnyD then bestAny, bestAnyD = dock, d end
            if not dock.hideout and d < bestLawfulD then bestLawful, bestLawfulD = dock, d end
        end
    end
    return bestLawful or bestAny
end

--- A death settled at once, and saved: the lost ship leaves the fleet and
--- the hold is emptied (it is all in the wreck), and a new ship waits at
--- the station the pilot comes back to -- the insured hull, else a basic
--- one -- with a mining laser and a gun. Saved as if docked there, so
--- quitting now, or the game ending, changes nothing.
---@param dead MeridianPlayerDeath
---@param lostShip PlayerShip|nil
---@param insuredHull integer|nil the lost hull's id, when it was insured
function Meridian:settleDeath(dead, lostShip, insuredHull)
    local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
    local Hulls = require("Shared.Registries.Hulls")
    local Fittings = require("Shared.Registries.Fittings")
    local dock = self:respawnDock()
    dead.dock = dock

    if lostShip then PlayerFleet.ships[lostShip.id] = nil end
    PlayerFleet.activeId = nil
    PlayerCargo:reset()
    require("Modules.NPC.Renown"):resetStreak()

    local hull = insuredHull and Hulls:get(insuredHull) or nil
    dead.hullReplaced = hull ~= nil
    hull = hull or Hulls:get(1) or Hulls:getAll()[1]
    local fresh = hull and PlayerFleet:commission(hull, dock and dock.key or nil)
    if fresh then
        PlayerFleet:setActive(fresh, dock and dock.key or nil)
        local gun = Fittings:getByName("Ember Repeater")
        local laser = Fittings:getByName("Mining Laser Mk I")
        if gun then PlayerFleet:grantWeapon(gun) end
        if laser then PlayerFleet:grantWeapon(laser) end
    end
    dead.newHull = hull and hull.displayName or nil
    self:autosave()
end

--- A ship again (loading a game builds a new one; the debug menu's fly-a-
--- hull too): the controls come back.
function Meridian:leaveDeath()
    local dead = self.playerDead
    if not dead then return end
    self.playerDead = nil
    require("Modules.Cameras.FreeLook").setDrift(0)
    if self.flow and self.flow:is(Phase.Dead) then
        self.flow:to(Phase.InSystem, "leave death")
    end
    self.hudHidden = dead.hudWasHidden or false
    if self.player then
        self.player.dead = false
        self.player:setMode(Enums.CameraMode.Chase)
    end
end

--- The death screen's Respawn: the pilot is back at the station the death
--- was settled at (`settleDeath`), in the ship waiting there.
function Meridian:respawnAfterDeath()
    local dead = self.playerDead
    if not dead then return end
    local dock = dead.dock
    if dock and dock.entity and dock.entity:isValid() then
        local rbCmp = dock.entity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        local dp = rb and rb:getPos() or Position(0, 0, 0)
        local offset = (dock.radius or 0.5) * 1.4 + 0.1
        self:respawnPlayerShip(Position(dp.x + offset, dp.y, dp.z))
        self:dockPlayer(dock, true)
    else
        self:respawnPlayerShip(Position(0, 0, 0))
    end
    self:autosave()
    self:notify(string.format("Back at %s in %s %s. Your wreck is where you fell.",
        dock and dock.label or "the system's center", dead.hullReplaced and "your insured" or "a basic",
        dead.newHull or "ship"), { 0.45, 0.92, 0.85 })
end

--- Replace the player's ship with a new one of the same kind (at rest,
--- whole) at `position`, facing `facing` (nil: as built).
---@param position Position
---@param facing Vec3f|nil
function Meridian:respawnPlayerShip(position, facing)
    local spec = self.playerShipSpec
    if self.player:getOrbitTarget() == self.playerShip then
        self.player:setOrbitTarget(nil)
    end
    if self.playerBattery then
        self.weaponCombat:removeBattery(self.playerBattery)
        self.playerBattery = nil
        self.weaponCombat:removeRiders(self.playerTurretRiders)
        self.playerTurretRiders = nil
    end
    self.constructManager:destroy(self.playerShipHandle)
    self:createPlayerShip(position, spec.shipType, spec.hullIdx, spec.seed)
    if facing then
        local up = math.abs(facing.y) > 0.99 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setRot(Quat.FromLookUp(facing, up))
    end
    if self.cloak then self.cloak.active = false end
    -- A new ship is a live one (the debug menu's fly-a-hull after a death)
    if self.playerDead then self:leaveDeath() end
    -- The controls, the camera, the NPCs and the HUD follow the new ship:
    -- left on the old (destroyed) one, nothing the player pressed moved it
    self.player:setShip(self.playerShip)
    if self.npcs then self.npcs:setPlayer(self.playerShip) end
    UIViewInGame:setPlayer(self.player)
    self:updatePlayerVisibility()
end

--- The frame over an open map: which map, its controls, how to leave.
end
