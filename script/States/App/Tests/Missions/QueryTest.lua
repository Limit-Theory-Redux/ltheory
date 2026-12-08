-- Checks the world query (`Query`) in a generated world with an economy: malformed roles are named
-- (an unknown kind, property, test, order or role, a cycle, a role picking several things); every
-- kind lists its things and every property gives a value of its type; `nearest` and `within` agree
-- with measuring every candidate; roles bind in the order their references need and relate (a second
-- station near the first, not it); a required role that finds nothing fails the binding, an optional
-- one leaves its dependents unbound; zones are listed (spheres only), tell whether they hold the
-- player and are found by their path cost; the same seed binds a random order the same and other
-- seeds differently; and a re-check tells a wreck whose cargo was taken (it no longer matches) and
-- one removed (gone), binding again where the role may. Logs each failed check and ends with a
-- failure exit code.
--
--   LTHEORY_QUERY_SEED   the universe seed (default 7)

local Registry       = require('Core.ECS.Registry')
local Scenarios      = require('Config.Scenarios')
local Game           = require('States.App.LTheoryRedux')
local Query          = require('Shared.Query.Query')
local QueryKinds     = require('Shared.Query.QueryKinds')
local SpawnerSystem  = require('Modules.Spawning.Systems.SpawnerSystem')
local WreckSystem    = require('Modules.Salvage.Systems.WreckSystem')
local Salvage        = require('Modules.Salvage.Components')
local ScaleConfig    = require('Config.Gen.UniverseScaleConfig')

---@class QueryTest: LimitTheoryRedux
local QueryTest = Subclass("QueryTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
QueryTest.autostartScenario = scenario
QueryTest.autostartSeed = tonumber(os.getenv('LTHEORY_QUERY_SEED')) or 7

-- Frames before the checks: the spawner's ships become agents once physics has stepped.
local SETTLE_FRAMES = 30

function QueryTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("QueryTest: FAILED: " .. what, ...)
    end
end

function QueryTest:onInit()
    self.passed, self.failed, self.frames = 0, 0, 0
    Game.onInit(self)
end

function QueryTest:onInput(data)
    Game.onInput(self, data)
    self.frames = self.frames + 1
    if self.frames ~= SETTLE_FRAMES then return end
    local ok, err = xpcall(function() self:runChecks() end, debug.traceback)
    self:check(ok, "the checks ran: %s", tostring(err))
    Log.Info("QueryTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function ctx(seed)
    return Query.context({ seed = seed or 1, player = require('Modules.Player.Managers.PlayerManager'):getShip() })
end

local function dist(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local TYPE_TESTS = {
    position = function(v) return v.x ~= nil and v.y ~= nil and v.z ~= nil end,
    entity = function(v) return rawtype(v) == "table" and v.id ~= nil end,
    number = function(v) return rawtype(v) == "number" end,
    string = function(v) return rawtype(v) == "string" end,
    boolean = function(v) return rawtype(v) == "boolean" end,
    items = function(v) return rawtype(v) == "table" end,
    item = function(v) return rawtype(v) == "number" end,
}

function QueryTest:checkMalformed()
    local function problem(roles) return Query.check(roles) end
    self:check(problem({ { name = "a", select = { kind = "nope" } } }) ~= nil, "an unknown kind is named")
    self:check(problem({ { name = "a", select = { kind = "station", where = { { "nope" } } } } }) ~= nil,
        "an unknown property is named")
    self:check(problem({ { name = "a", select = { kind = "station", where = { { "threat", nearly = 1 } } } } }) ~= nil,
        "an unknown test is named")
    self:check(problem({ { name = "a", select = { kind = "station", order = "nope" } } }) ~= nil, "an unknown order is named")
    self:check(problem({ { name = "a", select = { kind = "station", near = { role = "ghost" } } } }) ~= nil,
        "a reference to an unknown role is named")
    self:check(problem({
        { name = "a", select = { kind = "station", near = { role = "b" } } },
        { name = "b", select = { kind = "station", near = { role = "a" } } },
    }) ~= nil, "a cycle of references is named")
    self:check(problem({ { name = "a", select = { kind = "station", pick = 3 } } }) ~= nil, "a role picking several things is named")
    self:check(problem({ { name = "a", select = { kind = "station", where = { { "buys", item = 1, atLeast = 1 } } } } }) == nil,
        "a well-formed role passes")
end

---Every property of a kind's first few things gives a value of its type.
function QueryTest:checkKind(name, c)
    local kind = QueryKinds.get(name)
    local list = kind.list(c)
    local bad = {}
    for i = 1, math.min(5, #list) do
        local thing = list[i]
        self:check(kind.exists(thing), "a listed %s exists", name)
        for propName, prop in pairs(kind.props) do
            local args = prop.params and { item = 1 } or nil
            local ok, value = pcall(prop.get, thing, c, args)
            if not ok then
                bad[#bad + 1] = propName .. " raised " .. tostring(value)
            elseif value ~= nil and not TYPE_TESTS[prop.type](value) then
                bad[#bad + 1] = propName .. " is not a " .. prop.type
            end
        end
    end
    table.sort(bad)
    self:check(#bad == 0, "every %s property gives its type (%s)", name, table.concat(bad, "; "))
    return #list
end

function QueryTest:checkKinds()
    local c = ctx()
    for _, name in ipairs(QueryKinds.names()) do
        local count = self:checkKind(name, c)
        Log.Info("QueryTest: %d %s", count, name)
        if name == "ship" or name == "station" or name == "faction" or name == "body" then
            self:check(count > 0, "the world has %s things", name)
        end
    end
end

function QueryTest:checkPlace()
    local c = ctx()
    local player = c.player
    self:check(player ~= nil, "the game has a player's ship")
    if not player then return end
    local origin = QueryKinds.positionOf(player)
    local stations = QueryKinds.get("station").list(c)
    local best, bestD = nil, math.huge
    for _, s in ipairs(stations) do
        local d = dist(QueryKinds.positionOf(s), origin)
        if d < bestD or (d == bestD and s.id < best.id) then best, bestD = s, d end
    end
    local found = Query.select({ kind = "station", near = "player", order = "nearest" }, c)
    self:check(found[1] ~= nil and best ~= nil and found[1].id == best.id, "nearest finds the nearest station")
    -- Within half the way to the farthest: exactly the ones measured inside.
    local farthest = 0
    for _, s in ipairs(stations) do farthest = math.max(farthest, dist(QueryKinds.positionOf(s), origin)) end
    local metres = farthest / 2 / ScaleConfig:toGameUnits(1, "starSystem")
    local inside = Query.select({ kind = "station", near = "player", within = metres, pick = 100 }, c)
    local want = 0
    for _, s in ipairs(stations) do
        if dist(QueryKinds.positionOf(s), origin) <= farthest / 2 then want = want + 1 end
    end
    self:check(#inside == want, "within keeps exactly the stations in range (%d of %d)", #inside, want)
end

function QueryTest:checkRoles()
    local roles = {
        { name = "second", select = { kind = "station", where = { { "it", isNot = { role = "first" } } },
            near = { role = "first" }, order = "nearest" } },
        { name = "first", select = { kind = "station", order = "key" } },
    }
    self:check(Query.check(roles) == nil, "related roles are well-formed")
    local c = ctx()
    local ok, missing = Query.bind(roles, c)
    local stations = QueryKinds.get("station").list(c)
    if #stations < 2 then
        Log.Info("QueryTest: fewer than two stations; the relation is not checked")
        return
    end
    self:check(ok, "the roles bind (missing %s)", tostring(missing))
    local first, second = c.roles.first, c.roles.second
    self:check(first and second and first.id ~= second.id, "the second station is not the first")
    if not (first and second) then return end
    local origin, bestD = QueryKinds.positionOf(first), math.huge
    for _, s in ipairs(stations) do
        if s.id ~= first.id then bestD = math.min(bestD, dist(QueryKinds.positionOf(s), origin)) end
    end
    self:check(math.abs(dist(QueryKinds.positionOf(second), origin) - bestD) < 1e-6,
        "the second is the nearest other station to the first")

    local required = { { name = "none", select = { kind = "station", where = { { "threat", atLeast = 1e12 } } } } }
    local okRequired, missed = Query.bind(required, ctx())
    self:check(not okRequired and missed == "none", "a required role that finds nothing fails the binding")
    local optional = {
        { name = "none", optional = true, select = { kind = "station", where = { { "threat", atLeast = 1e12 } } } },
        { name = "after", optional = true, select = { kind = "station", near = { role = "none" } } },
        { name = "any", select = { kind = "station" } },
    }
    local c2 = ctx()
    local okOptional = Query.bind(optional, c2)
    self:check(okOptional and c2.roles.none == nil and c2.roles.after == nil and c2.roles.any ~= nil,
        "an optional role that finds nothing leaves its dependents unbound")
end

function QueryTest:checkSeeds()
    local roles = { { name = "pick", select = { kind = "ship", order = "random" } } }
    local function bound(seed)
        local c = ctx(seed)
        Query.bind(roles, c)
        return c.roles.pick and c.roles.pick.id
    end
    self:check(bound(42) ~= nil and bound(42) == bound(42), "the same seed binds the same")
    if #QueryKinds.get("ship").list(ctx()) < 2 then return end
    local seen, distinct = {}, 0
    for seed = 1, 20 do
        local id = bound(seed)
        if id and not seen[id] then seen[id], distinct = true, distinct + 1 end
    end
    self:check(distinct > 1, "other seeds bind differently (%d different of 20)", distinct)
end

function QueryTest:checkRecheck()
    local field = SpawnerSystem.fields and SpawnerSystem.fields[1]
    local item = field and field.item or 1
    local player = ctx().player
    local at = QueryKinds.positionOf(player)
    local function wreck(name, offset)
        return WreckSystem:wreck({ kind = "Hauler", seed = 7, name = name,
            position = Position(at.x + offset, at.y, at.z), velocity = Vec3d(0, 0, 0), rotation = Quat.Identity(),
            cargo = { [item] = 5 } })
    end
    local a, b = wreck("Query A", 50), wreck("Query B", 60)
    self:check(self:checkKind("wreck", ctx()) >= 2, "the wrecks are listed")
    local roles = { { name = "loaded", rebind = true, select = { kind = "wreck",
        where = { { "cargo", has = item }, { "name", oneOf = { "Wreck of Query A", "Wreck of Query B" } } },
        near = "player", order = "nearest" } } }
    local c = ctx()
    self:check(Query.bind(roles, c), "a wreck with the item binds")
    self:check(c.roles.loaded and c.roles.loaded.id == a.id, "the nearest one binds first")
    local data = a:get(Salvage.Wreck)
    data:take(item, data:countOf(item))
    local changes = Query.recheck(roles, c)
    self:check(#changes == 1 and changes[1].why == "changed" and changes[1].rebound,
        "a wreck whose cargo was taken no longer matches, and the role binds again")
    self:check(c.roles.loaded and c.roles.loaded.id == b.id, "it binds the other wreck")
    WreckSystem:remove(b, "cleared")
    changes = Query.recheck(roles, c)
    self:check(#changes == 1 and changes[1].why == "gone" and not changes[1].rebound and c.roles.loaded == nil,
        "a removed wreck is gone, with nothing to bind again")
    WreckSystem:remove(a, "cleared")
end

function QueryTest:checkZones()
    local Spatial = require('Modules.Spatial.Components')
    local SpatialEntities = require('Modules.Spatial.Entities')
    local Physics = require('Modules.Physics.Components')
    local Navigation = require('Modules.Navigation.Components')
    local c = ctx()
    if not c.player then return end
    local at = QueryKinds.positionOf(c.player)
    local function zone(offset, radius, shape)
        local z = SpatialEntities.Zone()
        z:get(Spatial.Shape):setShape(shape)
        z:get(Spatial.Shape):setRadius(radius)
        z:get(Physics.Transform):setPos(Position(at.x + offset, at.y, at.z))
        return z
    end
    local around = zone(0, 1, Enums.ZoneShape.Sphere)
    around:add(Navigation.PathCost(7))
    local away = zone(10, 0.5, Enums.ZoneShape.Sphere)
    local cube = zone(0, 1, Enums.ZoneShape.Cube)
    local listed = {}
    for _, z in ipairs(QueryKinds.get("zone").list(c)) do listed[z.id] = true end
    self:check(listed[around.id] and listed[away.id] and not listed[cube.id],
        "sphere zones are listed, a cube is not")
    self:checkKind("zone", c)
    local props = QueryKinds.get("zone").props
    self:check(props.holdsPlayer.get(around, c) == true and props.holdsPlayer.get(away, c) == false,
        "holdsPlayer tells the zone the player is in from one away")
    local costly = Query.select({ kind = "zone", where = { { "pathCost", atLeast = 7 } }, near = "player",
        order = "nearest", pick = 100 }, c)
    self:check(#costly >= 1 and costly[1].id == around.id, "a zone is found by its path cost")
    local inside = Query.select({ kind = "zone", where = { { "holdsPlayer", is = true } }, pick = 100 }, c)
    local holdsAway = false
    for _, z in ipairs(inside) do holdsAway = holdsAway or z.id == away.id end
    self:check(not holdsAway, "a zone the player is not in is not selected as holding the player")
    for _, z in ipairs({ around, away, cube }) do Registry:destroyEntity(z) end
end

function QueryTest:runChecks()
    self:checkMalformed()
    self:checkKinds()
    self:checkPlace()
    self:checkZones()
    self:checkRoles()
    self:checkSeeds()
    self:checkRecheck()
end

return QueryTest
