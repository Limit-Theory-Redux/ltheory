-- Travelling to another star system in a running game: installs its methods on the LimitTheoryRedux
-- class. The game goes on (the player, their ship, the galaxy, the history, the clocks); only the
-- star system is torn down and another one built in its place, behind the loading screen, as a load
-- builds one. The player's ship comes out at the new system's edge, on the side of the system it came
-- from.
--
-- What belongs to the game and what to its system: the player, the ship they fly and its crew are
-- the game's and travel with it, and so are their missions and what they know; the player's other
-- ships and their stations stay in the system, kept in its record until the player comes back
-- (`FarAssets`), and its wrecks as well (`LeftWrecks`); everything else the system made (its bodies,
-- stations, ships, factions, fields, signals, orders and projects) is the system's, and goes with it.
-- How it looked to the player stays in the atlas, for the map (`SystemMemory`).
--
-- Design: ai/inter-system-travel.md
local UIRouter = require('UI.HmGui.UICore.UIRouter')
local GalaxyRoute = require("Modules.Travel.Managers.GalaxyRoute")
local UIPageGameplay = require('UI.HmGui.Pages.Gameplay')
local UIViewInGame = require('UI.HmGui.Views.Gameplay.InGame')
local UIPageJumpTransit = require('UI.HmGui.Pages.JumpTransit')
local SolarSystemVisualizer = require('Modules.CelestialObjects.Managers.SolarSystemVisualizer')
local UniverseManager = require('Modules.CelestialObjects.Managers.UniverseManager')
local GravityWellSystem = require('Modules.Physics.Systems.GravityWellSystem')
local PhysicsComponents = require('Modules.Physics.Components')
local CoreComponents = require('Modules.Core.Components')
local PlayerManager = require('Modules.Player.Managers.PlayerManager')
local PeopleManager = require('Modules.People.Managers.PeopleManager')
local Nav = require('Modules.Navigation')
local ProjectManager = require('Modules.Projects.Managers.ProjectManager')
local FormationSystem = require('Modules.Formations.Systems.FormationSystem')
local EngineExhaustSystem = require('Modules.Constructs.Systems.EngineExhaustSystem')
local JumpEffectSystem = require('Modules.Constructs.Systems.JumpEffectSystem')
local TravelSheathSystem = require('Modules.Constructs.Systems.TravelSheathSystem')
local ProjectileRenderSystem = require('Modules.Constructs.Systems.ProjectileRenderSystem')
local ProjectileSystem = require('Modules.Constructs.Systems.ProjectileSystem')
local WeatherSystem = require('Modules.Weather.Systems.WeatherSystem')
local PlanetTerrainSystem = require('Modules.CelestialObjects.Systems.PlanetTerrainSystem')
local MissionComponent = require('Modules.Missions').Components.Mission
local Discovery = require('Modules.Discovery')
local HomeFleetSystem = require('Modules.Factions.Systems.HomeFleetSystem')
local WarFrontSystem = require('Modules.Factions.Systems.WarFrontSystem')
local LiveHistorySystem = require('Modules.Strategy.Systems.LiveHistorySystem')
local PlayerAssets = require('Modules.Player.Managers.PlayerAssets')
local FarAssets = require('Modules.Player.Managers.FarAssets')
local PlayerWarehouse = require('Modules.Player.Managers.PlayerWarehouse')
local ConstructionSites = require('Modules.Construction.Managers.ConstructionSites')
local Succession = require('Modules.Player.Managers.Succession')
local LeftWrecks = require('Modules.Salvage.Managers.LeftWrecks')
local SaveGame = require('Core.Save.SaveGame')
local GateManager = require('Modules.Travel.Managers.GateManager')
local LaneScene = require('Modules.Travel.Managers.LaneScene')
local GeneralActions = require('Input.ActionBindings.GeneralActions')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local FrameScheduler = require('Shared.Tools.FrameScheduler')

-- Frames between the old system's teardown and the new one's build: the GPU frees the old system's
-- textures only once the frames that drew them are done (see `LimitTheoryRedux:regenerate`).
local GPU_RELEASE_FRAMES = 4
-- How far past the outermost body's travel-drive zone the ship comes out, as a share of its distance.
local EDGE_MARGIN = 0.05
-- Where the ship comes out of the arrival gate (mouth radii in front of it), and how fast it is carried
-- out (metres a second).
local ARRIVAL_OUT, ARRIVAL_SPEED_M = 1.6, 400
-- The same for a wormhole of the ship's own: so many of its half lengths past it at least, and slower, as large as it
-- is; the seconds its eye takes in, and how wide the tunnel is behind the opening (its radii).
local OWN_OUT, OWN_SPEED_M, OWN_WAY = 1.4, 120, { inS = 3, wide = 1.6 }
-- Seconds the light of the mist takes to fade into the new system, when there is no gate to come out of.
local ARRIVAL_FADE = 0.7
-- The most seconds the drive spools in the live system before the lane takes over.
local SPOOL_SECONDS = 2.0
-- How long a crossing lasts at least, in seconds: a base and so much a light year of the link, within
-- its bounds (the next system usually takes longer to build; the crossing then cruises on).
local TRANSIT = { base = 2.6, perLy = 1.5, min = 4.6, max = 14.6 }

---@param LimitTheoryRedux table
return function(LimitTheoryRedux)

    --- Whether the player can travel to the galaxy's system `systemId` now: a game in a galaxy is
    --- running, nothing else is being built or saved, and `systemId` is linked to the system the
    --- player is in, by a way that works. A ship that opens its own (`through`) needs no gate, nor does one that
    --- jumps to a beacon or along with an expedition (`Expeditions`).
    ---@param systemId integer
    ---@param through boolean|OwnWormhole|string|nil As `switchSystem` has it
    ---@return boolean ok
    ---@return string|nil why
    function LimitTheoryRedux:canSwitchSystem(systemId, through)
        if not self.playerShip or not self.scenario then return false, "no game is running" end
        if not self.galaxy or not self.galaxySystem then return false, "the game has no galaxy" end
        if Succession:isBetween() then return false, "your ship is lost" end
        if self.historyTimelapse then return false, "the history is still playing" end
        local running = self:saveOrLoadRunning()
        if running then return false, running .. " is under way" end
        local here = self.galaxy.systems[self.galaxySystem]
        if not self.galaxy.systems[systemId] then return false, "the galaxy has no system " .. tostring(systemId) end
        -- The developer tools' jump goes anywhere (`DevTools:jumpTo`).
        if self.devJumpAnywhere == systemId and systemId ~= self.galaxySystem then return true end
        if through == "drive" and systemId ~= self.galaxySystem then return true end
        local linked = false
        for _, id in ipairs(here.links) do linked = linked or id == systemId end
        -- A game whose ways are built one by one lets nobody through where there is none yet.
        local last = require("Modules.History").Genesis.last
        local model = last and last.model
        if rawtype(through) ~= "table" and GateManager.gates and (not linked or model and model.spread) then
            if GateManager.gates:crossable(self.galaxySystem, systemId) then return true end
            if linked then return false, "there is no working way there" end
        end
        if linked then return true end
        return false, "the system is not linked to this one"
    end

    --- Travels to the galaxy's system `systemId`, linked to the one the player is in, without stopping
    --- the frames, as one seamless crossing (a task, `FrameScheduler`; `loadJob`, kind "jump"):
    ---   spool     in the live system, the ship's drive charges (`SPOOL_SECONDS` at most);
    ---   lane      the drive engages and the ship is in the lane (`LaneScene`): a wormhole's mouth opens
    ---             ahead and comes at it, and only once the eye is through is this system torn down, unseen;
    ---   cruise    the ship flies on through the tunnel while the next system is built behind it;
    ---   approach  once it is built and the crossing has lasted as long as its link asks, the tunnel's
    ---             far end comes up and passes, and the ship comes out of the arrival gate.
    --- Through a gate (`throughGate`: the ship flew into its horizon) there is no spool: the gate's own ring
    --- is the way in. A wormhole the ship opened by itself (`WormholeDriveSystem`) is flown into the same way, and
    --- the ship comes out of one beside the gate it would have come from. Returns at once; false and
    --- why when it can't (`canSwitchSystem`).
    ---@param systemId integer
    ---@param through boolean|OwnWormhole|string|nil True through the gate there, or the ship's own wormhole; nil: by
    ---its drive; "drive": by its drive to a system it needs no way to
    ---@return boolean ok
    ---@return string|nil why
    function LimitTheoryRedux:switchSystem(systemId, through)
        local ok, why = self:canSwitchSystem(systemId, through)
        if not ok then return false, why end
        local from = self.galaxySystem
        local target = self.galaxy.systems[systemId]
        local throughGate = through == true
        -- (`type` tells an object's class.)
        local wormhole = rawtype(through) == "table" and through or nil
        local job = { kind = "jump", title = "JUMP", name = target.name or ("System " .. systemId),
            label = throughGate and "Through the gate" or wormhole and "Through the wormhole" or "Spooling the drive",
            fraction = 0, done = false, started = false, throughGate = throughGate, wormhole = wormhole,
            holdingSim = false, holdingScene = false,
            budget = FrameScheduler.budgetMs, from = from, to = systemId }
        job.describe = UIPageJumpTransit.describe(self.galaxy, systemId, from)
        -- Which stretch of tunnel it runs along; and the destination's star ahead.
        job.skyFrom = (self.galaxy.systems[from].seed or from) % 997
        job.skyTo = (target.seed or systemId) % 997
        job.star = self:starLightOf(target)
        -- How long the crossing lasts at least: by the link's length.
        local ly = self.galaxy:distance(from, systemId) or 0
        job.transitS = math.min(TRANSIT.max, math.max(TRANSIT.min, TRANSIT.base + TRANSIT.perLy * ly))
        self.loadJob = job
        SaveGame.loading = job
        FrameScheduler:spawn("jump", function()
            local clock = TimeStamp.Now()
            local done, err = xpcall(function() self:runSystemSwitch(job) end, debug.traceback)
            if job.chase then job.chase:holdTrail(nil) end
            if job.holdingSim then GameState:ReleaseSim("jump") end
            if job.holdingScene then GameState:ReleaseScene("jump") end
            if job.started then FrameScheduler.budgetMs = job.budget end
            job.holdingSim, job.holdingScene = false, false
            job.done, job.ok = true, done
            if job.calledOff then
                Log.Info("Jump: called off, the ship was lost")
            elseif done then
                Log.Info("Jump: %s to %s in %.0f ms", tostring(from), tostring(systemId), clock:getElapsed() * 1000)
                UIRouter:setCurrentPage("Gameplay")
                UIPageGameplay:setView("In_Game")
                -- A journey of several jumps flies on to its next gate.
                GalaxyRoute:arrived(systemId)
                if job.wormhole then
                    require('Modules.Travel.Systems.ExpeditionSystem'):arrived(self.playerShip, job.from)
                end
            else
                job.error = tostring(err)
                Log.Warn("Jump to system %s failed: %s", tostring(systemId), job.error)
                if self.lane then pcall(function() self.lane:finish() end) end
                self.lane = nil
                -- A half-built system is no game: back to the menu.
                pcall(function() self:endGame() end)
                self:initMainMenu()
            end
        end)
        return true
    end

    --- The light of the first star of the galaxy's system `target`, known before the system is built: its black
    --- body's colour at its temperature, a dim star's made up halfway as the scene's star light is.
    ---@param target GalaxySystem
    ---@return number[] # { r, g, b, brightness }
    function LimitTheoryRedux:starLightOf(target)
        local star = require('Shared.Galaxy.GalaxyGenerator').primaryStar(self.galaxy, target)
        if not star then return UIPageJumpTransit.DEFAULT_STAR end
        local c = require('Shared.Rendering.Blackbody').color(star.temperature)
        local up = 1 / math.sqrt(math.max(0.05, 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z))
        return { c.x * up, c.y * up, c.z * up, UIPageJumpTransit.DEFAULT_STAR[4] }
    end

    --- The steps of a jump, run as `switchSystem`'s task.
    ---@param job table
    function LimitTheoryRedux:runSystemSwitch(job)
        -- Spool: the drive charges in the live system, its engines flaring (the game runs on).
        -- Through a gate, the gate is the drive, and a wormhole of its own is open already: straight into the lane.
        local ship = self.playerShip
        local drive = ship:get(require('Modules.Constructs.Components').TravelDrive)
        if not job.throughGate and not job.wormhole then
            if drive and drive:getState() == "idle" then
                drive:setState("charging")
                drive:setChargeTime(0)
                local rb = ship:get(PhysicsComponents.RigidBody):getRigidBody()
                require('Shared.Helpers.JumpEvents'):report("spool", ship, rb:getPos(), rb:getRot():getForward(), false)
            end
            local spoolAt = Engine:getTime()
            repeat FrameScheduler:nextFrame()
            until Engine:getTime() - spoolAt >= SPOOL_SECONDS or (drive and drive:getState() == "active")
                or not ship:isValid() or Succession:isBetween()
            -- Destroyed as its drive spooled: there is no jump.
            if not ship:isValid() or Succession:isBetween() then
                job.calledOff = true
                return
            end
        end

        -- The map closes first, a pause menu opened from it staying closed: its camera is the scene's, which
        -- goes with the system.
        self.pausedFromMap = nil
        if self.mapMode ~= 0 then self:setMapMode(0) end

        -- Into the lane: the world holds still, the lane is drawn alone in the same sky.
        job.started, job.holdingSim, job.holdingScene = true, true, true
        GameState:HoldSim("jump")
        GameState:HoldScene("jump")
        -- A storm the ship left from stays behind at once, not when its system is torn down some frames on.
        WeatherSystem:clear()
        FrameScheduler.budgetMs = math.max(job.budget, SaveGame.FRAME_BUDGET_MS)
        UIRouter:setCurrentPage("Jump_Transit")
        local GateEntrySystem = require('Modules.Travel.Systems.GateEntrySystem')
        local OwnWormholeSystem = require('Modules.Travel.Systems.OwnWormholeSystem')
        self.lane = job.throughGate and GateEntrySystem:takeMouth(job.to)
            or job.wormhole and OwnWormholeSystem:handOver(job.wormhole) or LaneScene()
        -- One open in the mouth of a gate it doesn't fly through closes: its system goes.
        GateEntrySystem:closeMouth()
        local gate = job.throughGate and self.gates and self.gates[job.to]
        if gate and GateManager:isGate(gate) then
            local mouth, _, ring = GateManager:mouthOf(gate)
            local inward = gate:get(PhysicsComponents.RigidBody):getRigidBody():getRot():getForward()
            self.lane:begin(ship, job, self:laneDrawn(), { mouth = mouth, ring = ring, inward = inward },
                GateManager:naturalAt(gate) and OWN_WAY or nil)
        elseif job.wormhole then
            local frame = job.wormhole.frame
            self.lane:begin(ship, job, self:laneDrawn(), { mouth = frame.mouth, ring = frame.radius, inward = frame.f },
                OWN_WAY)
        else
            self.lane:begin(ship, job, self:laneDrawn())
            self:faceLane()
        end
        -- The chase camera stays as far behind as it was: the lane's speeds, and the next system's
        -- limits once it is built, would pull it back.
        local chase = self.player and self.player.controllers[Enums.CameraMode.Chase]
        if chase and chase.holdTrail then
            chase:holdTrail(chase.trail or 0)
            job.chase = chase
        end
        job.laneAt = Engine:getTime()
        job.label = "Leaving " .. (self.galaxy.systems[job.from].name or "the system")
        -- The old system stays in view round the way in until the eye is through it.
        repeat FrameScheduler:nextFrame() until self.lane:inside()

        -- The old system goes, unseen; then the drive engages in the lane.
        local clock = TimeStamp.Now()
        -- A station whose hull is being made is waited for: it goes into the system's records whole.
        ConstructionSites.settle()
        self:leaveSystem()
        Log.Info("Jump: left the system in %.0f ms", clock:getElapsed() * 1000)
        self.lane:setDrawn(self:laneDrawn())
        self.lane:depart()
        require('Modules.Rendering.Systems.SpeedFeelSystem'):enable(self)
        job.label, job.fraction = "Crossing", 0.1
        for _ = 1, GPU_RELEASE_FRAMES do FrameScheduler:nextFrame() end

        -- Cruise while the next system is built.
        job.label = "Charting the system"
        SolarSystemVisualizer.onProgress = function(done, total)
            job.fraction = 0.1 + 0.6 * done / math.max(1, total)
            job.label = format("Charting the system   %d / %d", math.floor(done), total)
        end
        clock = TimeStamp.Now()
        local ok, err = pcall(self.enterSystem, self, job.to, job.from, job)
        Log.Info("Jump: built the system in %.0f ms", clock:getElapsed() * 1000)
        SolarSystemVisualizer.onProgress = nil
        if not ok then error(err, 0) end
        job.fraction, job.label = 1, "Ready"
        -- What the crossing charted of the new system, for the overlay's card.
        local star = self.starEntity
        local temperature = star and star:get(require('Modules.CelestialObjects.Components').Temperature)
        local starType = star and star:get(require('Modules.Core.Components').Type)
        job.charted = { star = UIPageJumpTransit.starClass(temperature and temperature:getTemperature(),
            starType and starType:getSubtype()),
            planets = #(self.planets or {}), belts = #(self.beltEntities or {}) }
        -- The ship stands before its arrival gate, and the system is drawn once behind the lane; the scene runs
        -- again (the world still holds still).
        self:readyPortal(job)
        repeat FrameScheduler:nextFrame() until Engine:getTime() - job.laneAt >= job.transitS

        -- The approach: only now the tunnel's end comes in sight, onto the new system through its arrival gate,
        -- comes up and passes; the overlay fades out first.
        job.label = "Entering " .. job.name
        self.lane:startApproach()
        job.exitAt = Engine:getTime()
        repeat FrameScheduler:nextFrame() until self.lane:approached()
        -- Out of the arrival gate's mouth, into the new system (the approach took the ship
        -- through it): the lane ends first (it stills the ship), then the ship flies on from where it is.
        local isOut = self.lane.portalAt ~= nil
        self.lane:finish()
        self.lane = nil
        local exit = nil
        if job.exit then
            self:comeOutOfWormhole(ship, job)
            exit = require('Modules.Travel.Systems.WormholeDriveSystem'):openExit(job.from, job.exit, true)
        else
            self:comeOutOfGate(ship, job.from, isOut)
        end
        -- The followers that came along come out behind it, still following (`FarAssets:landCarried`).
        FarAssets:landCarried(ship, exit)
        -- Through a gate the approach ends in the new system itself; without one it ends in the mist's
        -- light, which fades into the system.
        if not isOut then self.arrivalFadeUntil = Engine:getTime() + ARRIVAL_FADE end
        -- The controls as the camera mode has them, from rest: the cursor back in the middle (in the
        -- chase view where it is steers, and it wandered through the crossing) and no steering left.
        if self.player then
            self.player:setMode(self.player:getMode())
            self.player:resetSteering()
            local input = ship:get(require('Modules.Constructs.Components').ControlInput)
            if input then input:clearAxes() end
            -- The speed the gate carries the ship out at is the one it holds.
            self.player:keepSpeed()
        end
    end

    --- Readies the lane's far end at the gate that leads back to where the ship came from: the scene runs
    --- again, the ship is set there and the system is drawn once behind the lane (`LaneScene:arrive`, over
    --- frames), for the approach to open onto it (`LaneScene:startApproach`). Without such a gate the end
    --- holds mist and the ship comes out at the system's edge. A ship that opened its own wormhole comes out of one
    --- beside the gate (`job.exit`), those of its fleet that went before it there already.
    ---@param job table
    function LimitTheoryRedux:readyPortal(job)
        if not self.lane then return end
        local mouth, radius, ring, inward, out
        local speedM = ARRIVAL_SPEED_M
        if job.wormhole then
            local WormholeDriveSystem = require('Modules.Travel.Systems.WormholeDriveSystem')
            local frame = WormholeDriveSystem:exitFrame(job.from, job.wormhole.frame.radius)
            job.exit = frame
            mouth, radius, ring, inward = frame.mouth, frame.radius, frame.radius, frame.f
            out = math.max(radius * ARRIVAL_OUT, OWN_OUT * (job.wormhole.half or 0))
            speedM = OWN_SPEED_M
            FarAssets:landFleet(job.from, frame)
        else
            local gate = self.gates and self.gates[job.from]
            if not gate or not GateManager:isGate(gate) then return end
            mouth, radius, ring = GateManager:mouthOf(gate)
            inward = gate:get(PhysicsComponents.RigidBody):getRigidBody():getRot():getForward()
            out = radius * ARRIVAL_OUT
        end
        -- The scene's systems run again while the system is warmed (the meshes they choose, the
        -- details they make, go up behind the lane too); the lane still draws its own light and gas.
        if job.holdingScene then
            GameState:ReleaseScene("jump")
            job.holdingScene = false
        end
        local lane = self.lane
        local dx, dy, dz = lane:eyeWay()
        lane:arrive(mouth, ring, inward, out,
            require('Config.Gen.UniverseScaleConfig'):toGameUnits(speedM, "starSystem"), self:starSeen())
        self:faceLane(dx, dy, dz)
        local clock = TimeStamp.Now()
        repeat FrameScheduler:nextFrame() until not self.lane or self.lane:warmed()
        Log.Info("Jump: the new system drawn once in %.0f ms", clock:getElapsed() * 1000)
    end

    --- The star of the system the player is in, as the lane's opening shows it: where it is, its radius and its
    --- light's colour (as `starLightOf`).
    ---@return { position: Position, radius: number, color: Vec3f }|nil
    function LimitTheoryRedux:starSeen()
        local star = self.starEntity
        local transform = star and star:get(PhysicsComponents.Transform)
        if not transform then return nil end
        local light = self:starLightOf(self.galaxy.systems[self.galaxySystem])
        return { position = transform:getPos(), radius = transform:getScale(),
            color = Vec3f(light[1], light[2], light[3]) }
    end

    --- Turns an orbit camera round the ship to look down the lane, behind the ship and a little above
    --- it: as the jump starts, as the lane turns at the arrival gate, and when the player switches to it
    --- in the lane (its angles are the world's: left as they were, it looks at the ship from wherever it
    --- last did). The player turns it on from there.
    ---@param dx number|nil The way from the ship to the eye instead, in the lane's frame (`LaneScene:eyeWay`)
    ---@param dy number|nil
    ---@param dz number|nil
    function LimitTheoryRedux:faceLane(dx, dy, dz)
        local lane = self.lane
        if not lane or not self.player or self.player:getMode() ~= Enums.CameraMode.Orbit then return end
        if self.player:getOrbitTarget() ~= self.playerShip then return end
        local a, u = lane.axis, lane.up
        dx, dy, dz = dx or 0, dy or 0.35, dz or -1
        local rx, ry, rz = u.y * a.z - u.z * a.y, u.z * a.x - u.x * a.z, u.x * a.y - u.y * a.x
        local x, y, z = rx * dx + u.x * dy + a.x * dz, ry * dx + u.y * dy + a.y * dz, rz * dx + u.z * dy + a.z * dz
        local l = math.sqrt(x * x + y * y + z * z)
        if l <= 0 then return end
        self.player:setOrbitAngles(math.atan2(x, z), math.asin(Math.Clamp(y / l, -1, 1)))
    end

    --- Puts `body` at `pos`, the view going with it: a camera that keeps its own place (the free
    --- camera) would be left behind in the system the ship left. The cameras that follow the ship
    --- place themselves again on it.
    ---@param body RigidBody
    ---@param pos Position
    function LimitTheoryRedux:moveShipTo(body, pos)
        local from = body:getPos()
        body:setPos(pos)
        local view = require('Modules.Cameras.Managers.CameraManager').activeCameraTransform
        if view then
            local c = view:getPos()
            view:setPos(Position(c.x + pos.x - from.x, c.y + pos.y - from.y, c.z + pos.z - from.z))
        end
    end

    --- What the renderer draws in the lane: the game's entities (the ship, its parts and crew, the
    --- cameras) and the lane's own, but no sky kept only for its light.
    ---@return table<integer, boolean>
    function LimitTheoryRedux:laneDrawn()
        local drawn = self:gameEntities()
        if self.skybox then drawn[self.skybox.id] = nil end
        if self.oldSkybox then drawn[self.oldSkybox.id] = nil end
        return drawn
    end

    --- Moves the lane on each frame of a jump; and the player's camera
    --- modes, which work in the lane as anywhere.
    ---@param realDt number
    function LimitTheoryRedux:updateLane(realDt)
        local job, lane = self.loadJob, self.lane
        if not lane or not job then return end
        -- The new system's star lights it again from when it shows (`LaneScene:light` mixes it with the lane's).
        if lane.arrivedAt then
            require('Modules.Rendering.Systems.CelestialLightingSystem'):update(self.starEntity)
        end
        lane:update(realDt)
        -- Through the opening it comes out of, too, the eye is on the ship's axis.
        if job.wormhole and self.player then self.player:eyeToAxis() end
        GeneralActions.CycleCamera:update(realDt)
        if self.player and GeneralActions.CycleCamera:isPressed() then
            self.player:cycleMode()
            -- An orbit camera switched to in the lane looks down it too, not where its angles last were.
            self:faceLane()
        end
    end

    --- How much of the mist's light is still over the new system (1 just out of the gate, 0 once it is
    --- gone).
    ---@return number
    function LimitTheoryRedux:arrivalFade()
        if not self.arrivalFadeUntil then return 0 end
        return math.max(0, (self.arrivalFadeUntil - Engine:getTime()) / ARRIVAL_FADE)
    end

    --- Puts `ship` in front of the mouth of the gate that leads back to `fromId`, its nose into the system,
    --- carried out at speed; at the system's edge when there is no such gate.
    ---@param ship Entity
    ---@param fromId integer|nil
    ---@param out boolean|nil It is out of the mouth already (the lane brought it): it only flies on from there
    function LimitTheoryRedux:comeOutOfGate(ship, fromId, out)
        local gate = fromId and self.gates and self.gates[fromId]
        if not gate or not GateManager:isGate(gate) then
            self:placeAtSystemEdge(ship, fromId)
            return
        end
        local mouth, radius = GateManager:mouthOf(gate)
        local inward = gate:get(PhysicsComponents.RigidBody):getRigidBody():getRot():getForward()
        local d = radius * ARRIVAL_OUT
        local at = out and ship:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
            or Position(mouth.x + inward.x * d, mouth.y + inward.y * d, mouth.z + inward.z * d)
        self:placeShip(ship, at, inward,
            require('Config.Gen.UniverseScaleConfig'):toGameUnits(ARRIVAL_SPEED_M, "starSystem"))
        require('Modules.Travel.Systems.GateEntrySystem'):cameOutOf(gate)
        Log.Info("Jump: the ship comes out of %s's gate", tostring(self.galaxy.systems[fromId].name))
    end

    --- The ship is out of its own wormhole (the lane brought it): it flies on from there.
    ---@param ship Entity
    ---@param job table
    function LimitTheoryRedux:comeOutOfWormhole(ship, job)
        local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
        self:placeShip(ship, body:getPos(), job.exit.f,
            require('Config.Gen.UniverseScaleConfig'):toGameUnits(OWN_SPEED_M, "starSystem"))
        Log.Info("Jump: the ship comes out of its own wormhole from %s", tostring(self.galaxy.systems[job.from].name))
    end

    --- Puts `ship` at `point`, its nose along `inward` unless it keeps its heading, moving at `speed`
    --- along it (at rest without one); the view goes with it (`moveShipTo`).
    ---@param ship Entity
    ---@param point Position
    ---@param inward Vec3f Unit length
    ---@param speed number|nil
    ---@param keepHeading boolean|nil
    function LimitTheoryRedux:placeShip(ship, point, inward, speed, keepHeading)
        local rbCmp = ship:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if not body then return end
        self:moveShipTo(body, point)
        if not keepHeading then body:setRot(Quat.FromLookUp(inward, Vec3f(0, 1, 0))) end
        speed = speed or 0
        body:setVelocity(Vec3f(inward.x * speed, inward.y * speed, inward.z * speed), Vec3f(0, 0, 0))
    end

    --- The entities that are the game's, not the system's: the player, the ship they fly with its
    --- parts and its cargo, its crew, the player's missions (running and done; one whose roles stay
    --- behind ends as its kind says when they are checked again), and the cameras the camera manager
    --- holds (the player's views and the map's, which their owners keep across systems). A jump keeps
    --- them.
    ---@return table<integer, boolean> ids
    function LimitTheoryRedux:gameEntities()
        local Economy = require('Modules.Economy.Components')
        local keep = {}
        local function withChildren(entity)
            if not entity or keep[entity.id] or not Registry:hasEntity(entity) then return end
            keep[entity.id] = true
            local children = entity:get(CoreComponents.Children)
            if children then
                for child in children:iterChildren() do withChildren(child) end
            end
            -- Its cargo: the stacks are entities of their own, not its children (cargo taken on in
            -- the system, ore mined there, is younger than the system).
            local inventory = entity:get(Economy.Inventory)
            if inventory then
                for _, stacks in pairs(inventory:getInventory()) do
                    for _, stack in pairs(stacks) do withChildren(stack) end
                end
            end
        end
        withChildren(PlayerManager:getPlayer())
        -- The player's faction goes with them.
        withChildren(require('Modules.Player.Managers.PlayerFaction'):get())
        withChildren(self.playerShip)
        if self.playerShip then
            for _, member in ipairs(PeopleManager:membersOf(self.playerShip)) do withChildren(member.person) end
        end
        for mission in Registry:view(MissionComponent) do withChildren(mission) end
        for _, camera in pairs(require('Modules.Cameras.Managers.CameraManager').cameras or {}) do withChildren(camera) end
        -- The lane's own (its sky), and the old system's sky kept for its light, while a jump runs.
        if self.lane then
            for id in pairs(self.lane:entities()) do keep[id] = true end
        end
        if self.oldSkybox then keep[self.oldSkybox.id] = true end
        return keep
    end

    --- Tears down the star system the player is in and keeps the game: what `endGame` does, but the
    --- player, their ship and its crew stay, and so do the galaxy, the history and the clocks.
    --- Whatever the system made that its teardown forgot is destroyed and named in the log
    --- (`lastSystemSweep` counts them, 0 when the teardown was whole).
    function LimitTheoryRedux:leaveSystem()
        self:closePauseMenu()
        -- A mining run's rock stays behind.
        require('Modules.Player.Managers.PlayerMining'):finish(self.playerShip)
        -- A contract's station stays behind: it is given up.
        local PlayerContracts = require('Modules.Player.Managers.PlayerContracts')
        if PlayerContracts:current() then PlayerContracts:abandon() end
        require('Modules.Economy.Systems.EconomyAgentSystem'):setExternalClaim("player", nil)
        -- The ships a realm lent the player stay with its fleet, and the fleet they lead gets another admiral.
        require('Modules.Player.Managers.PlayerCommission'):onLeaving()
        UIViewInGame:setPlayer(nil)
        -- The ship's motion ends with the system it was flying in.
        local rbCmp = self.playerShip:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0)) end
        -- Truces end with the system, before the player's ships are written down: each keeps its own team.
        require('Modules.Factions.Managers.FactionManager'):clearTruces()
        -- The drones that are out are taken aboard while their carriers are there to take them.
        require('Modules.Drones.Systems.DroneSystem'):clear()
        -- Their ships that follow them near enough go through the jump with them (`FarAssets:carry`).
        FarAssets:setGame(self)
        -- Who was on their way through a wormhole a ship opened goes on as if they were through.
        require('Modules.Travel.Systems.WormholeDriveSystem'):leave()
        local carried = FarAssets:carry(self.playerShip)
        -- Trade convoys go on without the player, or through the same gate (`ConvoySystem`).
        require('Modules.Convoys.Systems.ConvoySystem'):leave(self.galaxySystem, self.loadJob and self.loadJob.to)
        -- Other direct orders to the player's ships end here: they fly their standing orders (`AgentCommands`).
        require('Modules.Economy.Managers.AgentCommands'):liftAll()
        -- Hunters on the player's tail follow them through the gate (`HunterSystem`).
        require('Modules.Factions.Systems.HunterSystem'):leave(self.galaxySystem, self.loadJob and self.loadJob.to)
        -- What the player owns here is kept in the system's record (`FarAssets`), then goes with it.
        FarAssets:leave(self.galaxySystem, self, carried)
        -- Their projects that aren't kept with a building end here and pay back (`PlayerOperations`).
        require('Modules.Player.Managers.PlayerOperations'):callOffLeftBehind()
        -- Their warehouses stay with them, and let go of the stations they are at.
        PlayerWarehouse:leave(self.galaxySystem)
        -- How the system looked, for the map, and its wrecks, for the next visit.
        Discovery.Memory:capture(self.galaxySystem)
        LeftWrecks:leave(self.galaxySystem)
        -- The system's last facts go into the history before its stations and ships go.
        LiveHistorySystem:leave()

        self:destroyScene(true)
        -- The old sky is kept, unseen, until the new system has its own: its maps light the ship in
        -- the lane meanwhile (the environment every material reads).
        self.oldSkybox, self.skybox = self.skybox, nil
        if self.gameMap then self.gameMap:destroy() end
        self.gameMap = nil
        self.mapMode = 0
        Nav.clearOrders()
        ProjectManager:clear()
        FormationSystem:clear()
        EngineExhaustSystem:clear()
        JumpEffectSystem:clear()
        require('Modules.Travel.Systems.GateGuideSystem'):clear()
        GateManager:leave()
        require('Modules.Docking.Systems.BerthGuideSystem'):clear()
        require('Modules.Construction.Systems.ConstructionRenderSystem'):clear()
        TravelSheathSystem:clear()
        require('Modules.Constructs.Systems.ShieldSystem'):clearDrawer()
        require('Modules.Constructs.Systems.StationDroneSystem'):clear()
        ProjectileSystem:clear()
        ProjectileRenderSystem:clear()
        WeatherSystem:clear()
        PlanetTerrainSystem:clear()
        PlayerAssets:clear()
        require('Modules.Rendering.Systems.RenderCoreSystem'):forgetScene()
        require('Modules.CelestialObjects.PlanetDrainage').forgetGrids()
        Discovery.System:leaveSystem()
        -- The rocks marked and scanned stay behind; what the player knows of them is kept by system.
        require('Modules.Player.Managers.PlayerProspecting'):clear()
        require('Modules.Economy.Managers.RockKnowledge'):leaveSystem()
        self:sweepSystem()
        -- LuaJIT's compiled code keeps the functions it was made from, and with them what they hold of this system. It
        -- goes here, where the lane hides it, and what the next system runs often is compiled anew as it is built.
        jit.flush()
    end

    ---The names of an entity's components: what it was, for one that has no name.
    ---@param id integer
    ---@return string
    local function componentsOf(id)
        local names = {}
        for archetype in pairs(Registry.entities[id] or {}) do
            local store = Registry.components[archetype]
            local component = store and store.sparse[id]
            if component then names[#names + 1] = tostring(component:getComponentName()) end
        end
        table.sort(names)
        return table.concat(names, ", ")
    end

    --- Destroys whatever the system made that is still in the registry after its teardown: every
    --- entity made since it began (`systemSince`) that is not the game's (`gameEntities`).
    function LimitTheoryRedux:sweepSystem()
        self.lastSystemSweep = 0
        local since = self.systemSince or self.gameSince
        if not since then return end
        local keep = self:gameEntities()
        local left = {}
        for id in pairs(Registry.entities) do
            if id > since and not keep[id] then left[#left + 1] = id end
        end
        table.sort(left)
        local NameComponent = require("Modules.Core.Components.NameComponent")
        for _, id in ipairs(left) do
            local entity = Entity(id)
            if Registry:hasEntity(entity) and not keep[id] then
                local name = entity:get(NameComponent)
                Log.Warn("Jump: %s (%d) outlived its system; destroyed (%s)", name and name:getName() or "an entity", id,
                    componentsOf(id))
                Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
                self.lastSystemSweep = self.lastSystemSweep + 1
            end
        end
    end

    --- Builds the galaxy's system `systemId` around the player's ship: its bodies (keyed as the
    --- generated world, `SaveGame.beginSystem`), its planned economy seeded from the game's history,
    --- its sky, stations and ships; the ship comes out at the system's edge facing in, on the side of
    --- `fromId`.
    ---@param systemId integer
    ---@param fromId integer|nil
    ---@param job table|nil
    function LimitTheoryRedux:enterSystem(systemId, fromId, job)
        SaveGame.beginSystem()
        require('Modules.Audio.Systems.SoundSystem'):expectSystem()
        self.systemSince = tonumber(Guid.Create())
        self.galaxySystem = systemId
        self.sceneEntities, self.sceneConstructs = {}, {}
        self.stations = {}
        self:attachSpawner()
        self.universe = UniverseManager:createGalaxySystem(self.galaxy, systemId)
        FrameScheduler:checkpoint()
        self:materializeUniverse()
        SaveGame.markGenerated()
        self:makeSight()
        require("Modules.History").Genesis:seedSystem(systemId)
        FrameScheduler:checkpoint()
        self:createSkybox()
        if self.oldSkybox then
            -- In the lane the old sky stays the environment until its far end opens onto this system.
            if self.lane then
                self.lane:holdEnvironment(self.oldSkybox, self.skybox)
            else
                require("Shared.Generation.Skybox").Destroy(self.oldSkybox)
            end
            self.oldSkybox = nil
        end
        self:attachNavigation()
        if job then job.label, job.fraction = "Reading the traffic", 0.75 end
        self:populateScene()
        -- What the player left here comes back where it was (`FarAssets`).
        FarAssets:enter(systemId, self)
        LeftWrecks:enter(systemId)
        -- The player's weapons in this system's weapon system (the teardown destroyed their battery).
        require('Modules.Player.Managers.PlayerArmament'):rearm(self.weaponCombat)
        FrameScheduler:checkpoint()
        GravityWellSystem:collectZones()
        self:materializeGates()
        -- Where the ship waits until the lane takes it to the gate. In the
        -- lane it keeps its heading: the lane turns it at the arrival gate, with the tunnel and the
        -- camera (`LaneScene:arrive`); turned here, the camera would look away from the way ahead.
        self:placeAtSystemEdge(self.playerShip, fromId, self.lane ~= nil)
        -- What the player knows of it, after its stations (which it may name), as a game's start does.
        Discovery.System:enterSystem(self)
        -- The player's warehouses here find their stations, by the keys the atlas just gave them.
        PlayerWarehouse:enter(systemId)
        self:setupScenario()
        self:collectSceneSystems()
        self.player:setShip(self.playerShip)
        UIViewInGame:setPlayer(self.player)
    end

    --- Builds the gates of the system the player is in (`GateManager`), from the galaxy's gate records
    --- and the game's history, at its edge: `gates`, by the system each leads to. None without a galaxy.
    --- Then finds the war fronts through them (`WarFrontSystem`).
    function LimitTheoryRedux:materializeGates()
        self.gates = {}
        if self.galaxy and self.galaxySystem then
            local last = require("Modules.History").Genesis.last
            self.gates = GateManager:materialize(self, self.galaxySystem, last and last.model)
        end
        -- (The home fleets are the first of their admirals' wings.)
        HomeFleetSystem:enter()
        WarFrontSystem:enter(self)
        -- The system's live factions, linked to the history's (`LiveHistorySystem`).
        LiveHistorySystem:enter(self)
        -- The truces that hold in it, and the wars of the player's faction.
        require('Modules.Diplomacy.Systems.DiplomacySystem'):enter()
        -- Its lawlessness, from the history's order and piracy.
        require('Modules.Factions.Systems.LawlessnessSystem'):enter(self)
        -- The pirate realm that governs it, if one does.
        require('Modules.Factions.Systems.PirateRealmSystem'):enter(self)
        require('Modules.Travel.Systems.GateMendSystem'):enter()
        require('Modules.Travel.Systems.ExpeditionSystem'):enter()
    end

    --- The point at the edge of the system the player is in (`galaxySystem`), toward the galaxy's
    --- system `fromId` (or along +x without one), just past the outermost travel-drive zone; and the
    --- way in, toward the star.
    ---@param fromId integer|nil
    ---@return Position point
    ---@return Vec3f inward Unit length
    function LimitTheoryRedux:systemEdgeToward(fromId)
        local here = self.galaxy and self.galaxy.systems[self.galaxySystem]
        local there = fromId and self.galaxy and self.galaxy.systems[fromId]
        -- The galaxy's plane is the system's ecliptic (x, z); its height is the system's up (y).
        local dx, dy, dz = 1, 0, 0
        if here and there then
            dx, dy, dz = there.x - here.x, (there.z or 0) - (here.z or 0), there.y - here.y
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len > 0 then dx, dy, dz = dx / len, dy / len, dz / len else dx, dy, dz = 1, 0, 0 end
        end
        local cx, cy, cz = 0, 0, 0
        if self.starEntity then
            local p = self.starEntity:get(PhysicsComponents.Transform):getPos()
            cx, cy, cz = p.x, p.y, p.z
        end
        local reach = 0
        for _, zone in ipairs(GravityWellSystem.zones or {}) do
            local t = zone.parentEntity:get(PhysicsComponents.Transform)
            if t then
                local p = t:getPos()
                local d = math.sqrt((p.x - cx) ^ 2 + (p.y - cy) ^ 2 + (p.z - cz) ^ 2)
                reach = math.max(reach, d + zone.radius)
            end
        end
        for _, planet in ipairs(self.planets or {}) do
            local p = planet:get(PhysicsComponents.Transform):getPos()
            reach = math.max(reach, math.sqrt((p.x - cx) ^ 2 + (p.y - cy) ^ 2 + (p.z - cz) ^ 2))
        end
        local r = reach * (1 + EDGE_MARGIN)
        return Position(cx + dx * r, cy + dy * r, cz + dz * r), Vec3f(-dx, -dy, -dz)
    end

    --- Puts `ship` at rest at the system's edge toward `fromId` (`systemEdgeToward`), its nose to the
    --- star unless it keeps its heading (`keepHeading`).
    ---@param ship Entity
    ---@param fromId integer|nil
    ---@param keepHeading boolean|nil
    function LimitTheoryRedux:placeAtSystemEdge(ship, fromId, keepHeading)
        local point, inward = self:systemEdgeToward(fromId)
        self:placeShip(ship, point, inward, nil, keepHeading)
        Log.Info("Jump: the ship comes out at (%.0f, %.0f, %.0f)", point.x, point.y, point.z)
    end
end
