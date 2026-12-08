-- Travelling to another star system in a running game: installs its methods on the LimitTheoryRedux
-- class. The game goes on (the player, their ship, the galaxy, the history, the clocks); only the
-- star system is torn down and another one built in its place, behind the loading screen, as a load
-- builds one. The player's ship comes out at the new system's edge, on the side of the system it came
-- from.
--
-- What belongs to the game and what to its system: the player, the ship they fly and its crew are
-- the game's and travel with it; everything else the system made (its bodies, stations, ships,
-- factions, fields, wrecks, orders and projects) is the system's, and goes with it.
--
-- Design: ai/inter-system-travel.md
local UIRouter = require('UI.HmGui.UICore.UIRouter')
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
local WeatherSystem = require('Modules.Weather.Systems.WeatherSystem')
local SaveGame = require('Core.Save.SaveGame')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local FrameScheduler = require('Shared.Tools.FrameScheduler')

-- Frames between the old system's teardown and the new one's build: the GPU frees the old system's
-- textures only once the frames that drew them are done (see `LimitTheoryRedux:regenerate`).
local GPU_RELEASE_FRAMES = 4
-- How far past the outermost body's travel-drive zone the ship comes out, as a share of its distance.
local EDGE_MARGIN = 0.05

---@param LimitTheoryRedux table
return function(LimitTheoryRedux)

    --- Whether the player can travel to the galaxy's system `systemId` now: a game in a galaxy is
    --- running, nothing else is being built or saved, and `systemId` is linked to the system the
    --- player is in.
    ---@param systemId integer
    ---@return boolean ok
    ---@return string|nil why
    function LimitTheoryRedux:canSwitchSystem(systemId)
        if not self.playerShip or not self.scenario then return false, "no game is running" end
        if not self.galaxy or not self.galaxySystem then return false, "the game has no galaxy" end
        if self.historyTimelapse then return false, "the history is still playing" end
        local running = self:saveOrLoadRunning()
        if running then return false, running .. " is under way" end
        local here = self.galaxy.systems[self.galaxySystem]
        if not self.galaxy.systems[systemId] then return false, "the galaxy has no system " .. tostring(systemId) end
        for _, id in ipairs(here.links) do
            if id == systemId then return true end
        end
        return false, "the system is not linked to this one"
    end

    --- Travels to the galaxy's system `systemId`, linked to the one the player is in, without stopping
    --- the frames: a task (`FrameScheduler`) tears down this system and builds the other a frame's
    --- budget at a time behind the loading screen (`loadJob`, kind "jump"). Returns at once; false and
    --- why when it can't (`canSwitchSystem`).
    ---@param systemId integer
    ---@return boolean ok
    ---@return string|nil why
    function LimitTheoryRedux:switchSystem(systemId)
        local ok, why = self:canSwitchSystem(systemId)
        if not ok then return false, why end
        local from = self.galaxySystem
        local target = self.galaxy.systems[systemId]
        local job = { kind = "jump", title = "JUMP", name = target.name or ("System " .. systemId),
            label = "Leaving " .. (self.galaxy.systems[from].name or "the system"), fraction = 0,
            done = false, started = true, holding = true, budget = FrameScheduler.budgetMs,
            from = from, to = systemId }
        job.describe = UIPageJumpTransit.describe(self.galaxy, systemId, from)
        -- The wormhole's skies: the origin's round its throat, the destination's inside it.
        job.skyFrom = (self.galaxy.systems[from].seed or from) % 997
        job.skyTo = (target.seed or systemId) % 997
        self.loadJob = job
        SaveGame.loading = job
        GameState:HoldSim("jump")
        GameState:HoldScene("jump")
        FrameScheduler.budgetMs = math.max(job.budget, SaveGame.FRAME_BUDGET_MS)
        UIRouter:setCurrentPage("Jump_Transit")
        FrameScheduler:spawn("jump", function()
            local clock = TimeStamp.Now()
            local done, err = xpcall(function() self:runSystemSwitch(job) end, debug.traceback)
            GameState:ReleaseSim("jump")
            GameState:ReleaseScene("jump")
            FrameScheduler.budgetMs = job.budget
            job.holding = false
            job.done, job.ok = true, done
            if done then
                Log.Info("Jump: %s to %s in %.0f ms", tostring(from), tostring(systemId), clock:getElapsed() * 1000)
                UIRouter:setCurrentPage("Gameplay")
                UIPageGameplay:setView("In_Game")
            else
                job.error = tostring(err)
                Log.Warn("Jump to system %s failed: %s", tostring(systemId), job.error)
                -- A half-built system is no game: back to the menu.
                pcall(function() self:endGame() end)
                self:initMainMenu()
            end
        end)
        return true
    end

    --- The steps of a jump, run as `switchSystem`'s task.
    ---@param job table
    function LimitTheoryRedux:runSystemSwitch(job)
        FrameScheduler:nextFrame()
        local clock = TimeStamp.Now()
        self:leaveSystem()
        Log.Info("Jump: left the system in %.0f ms", clock:getElapsed() * 1000)
        job.label, job.fraction = "Crossing", 0.1
        for _ = 1, GPU_RELEASE_FRAMES do FrameScheduler:nextFrame() end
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
        job.fraction, job.label = 1, "Arriving"
        -- The overlay fades out before the exit.
        job.exitAt = Engine:getTime()
        repeat FrameScheduler:nextFrame() until Engine:getTime() - job.exitAt >= UIPageJumpTransit.EXIT_SECONDS
    end

    --- The entities that are the game's, not the system's: the player, the ship they fly with its
    --- parts, its crew, and the cameras the camera manager holds (the player's views and the map's,
    --- which their owners keep across systems). A jump keeps them.
    ---@return table<integer, boolean> ids
    function LimitTheoryRedux:gameEntities()
        local keep = {}
        local function withChildren(entity)
            if not entity or keep[entity.id] or not Registry:hasEntity(entity) then return end
            keep[entity.id] = true
            local children = entity:get(CoreComponents.Children)
            if children then
                for child in children:iterChildren() do withChildren(child) end
            end
        end
        withChildren(PlayerManager:getPlayer())
        withChildren(self.playerShip)
        if self.playerShip then
            for _, member in ipairs(PeopleManager:membersOf(self.playerShip)) do withChildren(member.person) end
        end
        for _, camera in pairs(require('Modules.Cameras.Managers.CameraManager').cameras or {}) do withChildren(camera) end
        return keep
    end

    --- Tears down the star system the player is in and keeps the game: what `endGame` does, but the
    --- player, their ship and its crew stay, and so do the galaxy, the history and the clocks.
    --- Whatever the system made that its teardown forgot is destroyed and named in the log
    --- (`lastSystemSweep` counts them, 0 when the teardown was whole).
    function LimitTheoryRedux:leaveSystem()
        self:closePauseMenu()
        -- A contract's station stays behind: it is given up.
        local PlayerContracts = require('Modules.Player.Managers.PlayerContracts')
        if PlayerContracts:current() then PlayerContracts:abandon() end
        require('Modules.Economy.Systems.EconomyAgentSystem'):setExternalClaim("player", nil)
        UIViewInGame:setPlayer(nil)
        -- The ship's motion ends with the system it was flying in.
        local rbCmp = self.playerShip:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0)) end

        self:destroyScene(true)
        if self.skybox then
            Registry:destroyEntity(self.skybox, Enums.Registry.EntityDestroyMode.DestroyChildren)
            self.skybox = nil
        end
        if self.gameMap then self.gameMap:destroy() end
        self.gameMap = nil
        self.mapMode = 0
        Nav.clearOrders()
        ProjectManager:clear()
        FormationSystem:clear()
        EngineExhaustSystem:clear()
        JumpEffectSystem:clear()
        TravelSheathSystem:clear()
        ProjectileRenderSystem:clear()
        WeatherSystem:clear()
        self:sweepSystem()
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
                Log.Warn("Jump: %s (%d) outlived its system; destroyed", name and name:getName() or "an entity", id)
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
        self.systemSince = tonumber(Guid.Create())
        self.galaxySystem = systemId
        self.sceneEntities, self.sceneConstructs = {}, {}
        self.stations = {}
        self:attachSpawner()
        self.universe = UniverseManager:createGalaxySystem(self.galaxy, systemId)
        FrameScheduler:checkpoint()
        self:materializeUniverse()
        SaveGame.markGenerated()
        require("Modules.History").Genesis:seedSystem(systemId)
        FrameScheduler:checkpoint()
        self:createSkybox()
        self:attachNavigation()
        if job then job.label, job.fraction = "Reading the traffic", 0.75 end
        self:populateScene()
        FrameScheduler:checkpoint()
        GravityWellSystem:collectZones()
        self:placeAtSystemEdge(self.playerShip, fromId)
        self:setupScenario()
        self:collectSceneSystems()
        self.player:setShip(self.playerShip)
        UIViewInGame:setPlayer(self.player)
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
    --- star.
    ---@param ship Entity
    ---@param fromId integer|nil
    function LimitTheoryRedux:placeAtSystemEdge(ship, fromId)
        local point, inward = self:systemEdgeToward(fromId)
        local rbCmp = ship:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if not body then return end
        body:setPos(point)
        body:setRot(Quat.FromLookUp(inward, Vec3f(0, 1, 0)))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
        Log.Info("Jump: the ship comes out at (%.0f, %.0f, %.0f)", point.x, point.y, point.z)
    end
end
