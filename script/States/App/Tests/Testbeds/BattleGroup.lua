-- Battle group testbed: starts the default scenario with its economy and has the first faction that is
-- not the marauders keep a battle group (`SpawnerSystem:keepBattleGroup`, as a budget that pays for one
-- does). The test funds the faction's leader and keeps the shipyard's hulls stocked, so the group's
-- ships are bought as soon as the project orders them, and runs the clock fast until the group is
-- mustered and flying. Checks that the project musters a battleship, its destroyer, frigate and fighters, that an
-- admiral leads them, that they lie at anchor by its station and go on patrol as one wing the battleship
-- leads, and saves screenshots of the group to LTHEORY_GROUP_SHOTS (default: the working folder). Logs
-- each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/BattleGroup
--
-- Design: doc/script/projects.md

local Scenarios         = require('Config.Scenarios')
local Registry          = require('Core.ECS.Registry')
local Economy           = require('Modules.Economy.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local Factions          = require('Modules.Factions.Components')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local AdmiralSystem     = require('Modules.Factions.Systems.AdmiralSystem')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local PeopleManager     = require('Modules.People.Managers.PeopleManager')
local ProjectManager    = require('Modules.Projects.Managers.ProjectManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local FormationSystem   = require('Modules.Formations.Systems.FormationSystem')
local Formations        = require('Modules.Formations.Components')
local BattleGroups      = require('Shared.Definitions.BattleGroupDefs')
local Items             = require('Shared.Registries.Items')
local Game              = require('States.App.LTheoryRedux')

---@class BattleGroupTestbed: LimitTheoryRedux
local BattleGroupTest = Subclass("BattleGroupTestbed", Game)

local SHOTS = os.getenv('LTHEORY_GROUP_SHOTS') or '.'
local TIME_SCALE = 4
-- Simulated seconds the group has to muster and form up before the test gives up.
local MUSTER_LIMIT_S = 1500
-- Simulated seconds the wing gets to settle once it is whole.
local SETTLE_S = 30
-- Hulls the test keeps at the shipyard.
local HULLS = 24

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
BattleGroupTest.autostartScenario = scenario
BattleGroupTest.autostartSeed = 5

function BattleGroupTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("BattleGroup: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("BattleGroup: %s failed", what)
    end
end

function BattleGroupTest:finishTest()
    Log.Info("BattleGroup: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The shipyard's hulls of every class topped up to `HULLS` (a battleship takes a very large hull, a
---destroyer a large one, a frigate a medium one, a fighter a solo one: `HullClasses`).
local function stockYard()
    for _, class in ipairs({ "Solo", "Medium", "Large", "VeryLarge" }) do
        local hullId = Items.Constructs["ShipHull," .. class].id
        for _, station in ipairs(SpawnerSystem.stations) do
            local inventory = station.kind == "Shipyard" and Registry:hasEntity(station.entity)
                and station.entity:get(Economy.Inventory)
            if inventory then
                local have = InventoryManager:count(inventory, hullId)
                if have < HULLS then InventoryManager:add(inventory, hullId, HULLS - have) end
            end
        end
    end
end

---The group's ships by kind, from the captains assigned to its project.
---@param project Entity
---@return table<string, Entity[]>
local function membersOf(project)
    local byKind = {}
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local ship = PeopleManager:postOf(commander)
        if ship and Registry:hasEntity(ship) and agent.projectId == project.id then
            byKind[agent.kind] = byKind[agent.kind] or {}
            table.insert(byKind[agent.kind], ship)
        end
    end
    return byKind
end

---Starts the group: the first trading faction's leader keeps one, its treasury funded and its
---defense budget taken as paying for the group (a young economy earns too little to keep one). The
---other factions keep theirs by their own budgets, which are logged.
function BattleGroupTest:startGroup()
    local keep = SpawnerSystem.keepBattleGroup
    local test = self
    SpawnerSystem.keepBattleGroup = function(spawner, leader, fighters, budget)
        test.budgets = test.budgets or {}
        test.budgets[tostring(leader)] = budget
        if test.entry and leader == test.entry.leader then budget = math.huge end
        return keep(spawner, leader, fighters, budget)
    end
    for _, entry in ipairs(SpawnerSystem.factions) do
        if not FactionManager:isMarauders(entry.entity) and #entry.stations > 0 then
            AccountManager:deposit(AccountManager:accountOf(entry.leader), 2000000, "test")
            SpawnerSystem:keepBattleGroup(entry.leader, 0, math.huge)
            self.project = ProjectManager:openOf(entry.leader.id, "BattleGroup")[1]
            self.entry = entry
            Log.Info("BattleGroup: %s keeps project %s", tostring(entry.entity), tostring(self.project))
            return
        end
    end
end

---Whether the whole group is mustered and in one wing the battleship leads; the wing.
---@return boolean whole, Entity|nil battleship, table<string, Entity[]> members
function BattleGroupTest:groupState()
    local members = membersOf(self.project)
    local battleship = members.Battleship and members.Battleship[1]
    local whole = battleship ~= nil
    for _, ships in ipairs(BattleGroups.Line.ships) do whole = whole and #(members[ships.kind] or {}) >= ships.count end
    if not whole then return false, battleship, members end
    if not self.atAnchor then
        for _, ships in pairs(members) do
            for _, ship in ipairs(ships) do
                local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
                if not agent or agent.command ~= "hold" then return false, battleship, members end
            end
        end
        -- They lie at anchor: the admiral has had enough of it, and sends them out.
        local command = AdmiralSystem:commandOf(self.entry.leader.id)
        self.atAnchor = command ~= nil and command.admiral.plan == "anchor"
        if not self.atAnchor or not command then return false, battleship, members end
        command.admiral.since, command.thinkAt = command.admiral.since - Config.game.admirals.anchorS * 2, 0
    end
    local wing = FormationSystem:formationOf(battleship)
    local formation = wing and wing:get(Formations.Formation)
    local list = formation and formation:getMembers() or {}
    local count = 0
    for _, ships in pairs(members) do count = count + #ships end
    return list[1] == battleship.id and #list >= count, battleship, members
end

---@param data EventData
function BattleGroupTest:onInput(data)
    Game.onInput(self, data)
    if not self.slow then EventBus:setTimeScale(TIME_SCALE) end
end

---@param data EventData
function BattleGroupTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.testDone or not self.playerShip or not self.player then return end
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("BattleGroup: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
    local now = MarketplaceSystem:now()
    if not self.project then
        self:startGroup()
        self:check(self.project ~= nil, "a faction keeps a battle group")
        if not self.project then return self:finishTest() end
        self.startedAt = now
        return
    end
    stockYard()
    local wall = Engine:getTime()
    if not self.formedAt then
        local whole, battleship, members = self:groupState()
        if now - (self.lastLog or 0) > 30 then
            self.lastLog = now
            Log.Info("BattleGroup: %.0f s: %s", now - self.startedAt, ProjectManager:dataOf(self.project).note or "")
            for leader, budget in pairs(self.budgets or {}) do
                Log.Info("BattleGroup: %s's defense budget keeps %.1f fighters", leader, budget)
            end
        end
        if whole then
            self.formedAt, self.battleship, self.members = now, battleship, members
        elseif now - self.startedAt > MUSTER_LIMIT_S then
            self:check(false, "the group mustered and formed up within the limit")
            return self:finishTest()
        end
        return
    end
    if not self.viewAt and now - self.formedAt >= SETTLE_S then
        self.slow = true
        EventBus:setTimeScale(1)
        local bs = self.battleship
        local radius = bs:get(require('Modules.Physics.Components').RigidBody):getRigidBody():getBoundingRadius()
        self:setOrbitFocus(bs, self:orbitDistances(radius * 1.4))
        self.viewAt = wall
    elseif self.viewAt and not self.shot1 and wall - self.viewAt > 2.5 then
        self.shot1 = true
        self.pendingShot = SHOTS .. "/group-close.png"
    elseif self.shot1 and not self.wideAt and wall - self.viewAt > 3 then
        -- From behind and above the leader, along the wedge that trails it.
        local rb = self.battleship:get(require('Modules.Physics.Components').RigidBody):getRigidBody()
        self:setOrbitFocus(self.battleship, self:orbitDistances(rb:getBoundingRadius() * 4))
        local fwd = rb:getRot():getForward()
        self.player:setOrbitAngles(math.atan2(-fwd.x, -fwd.z), 0.3)
        self.wideAt = wall
    elseif self.wideAt and not self.shot2 and wall - self.wideAt > 2.5 then
        self.shot2 = true
        self.pendingShot = SHOTS .. "/group-wide.png"
    elseif self.shot2 and wall - self.wideAt > 3 then
        self:checkGroup()
        self:finishTest()
    end
end

function BattleGroupTest:checkGroup()
    local data = ProjectManager:dataOf(self.project)
    local whole, battleship, members = self:groupState()
    Log.Info("BattleGroup: mustered in %.0f s: %s", self.formedAt - self.startedAt, data.note or "")
    self:check(data:isOpen(), "the group's project stands")
    self:check(battleship ~= nil, "a battleship was built and mustered")
    local targetable = battleship and battleship:get(ConstructComponents.Targetable)
    self:check(targetable ~= nil and targetable:getSizeClass() == "large", "the battleship is a large hull")
    for _, ships in ipairs(BattleGroups.Line.ships) do
        local count = #(members[ships.kind] or {})
        self:check(count == ships.count, string.format("%d of its %d %ss mustered", count, ships.count, ships.kind))
    end
    self:check(whole, "the group flies as one wing the battleship leads")
    self:check(self.atAnchor == true, "at first the group lay at anchor")
    local command = AdmiralSystem:commandOf(self.entry.leader.id)
    self:check(command ~= nil and command.person ~= nil and command.admiral.plan == "patrol",
        "an admiral has it patrol")
    local patrols, key, keyed = true, nil, true
    for _, ships in pairs(members) do
        for _, ship in ipairs(ships) do
            local combat = ship:get(Factions.CombatAgent)
            if not combat or not command or combat.postId ~= command.admiral.targetId then patrols = false end
            key = key or combat and combat.wingKey
            if not combat or combat.wingKey ~= key then keyed = false end
        end
    end
    self:check(patrols, "every ship of the group is on it")
    self:check(keyed and key ~= nil, "the group's wing is its own")
end

return BattleGroupTest
