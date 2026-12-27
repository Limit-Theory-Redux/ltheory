local Registry = require("Core.ECS.Registry")
local GateManager = require("Modules.Travel.Managers.GateManager")
local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Physics = require("Modules.Physics.Components")
local Ways = require("Shared.History.Ways")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/travel-and-weather.md

---A wormhole that opened by itself between two systems far apart, and closes again.
---@class PassingWormhole
---@field id integer
---@field a integer The galaxy system it was seen to open in
---@field b integer The one it leads to
---@field size integer As `GalaxyGate.size`: it is no more than a gate for small or medium ships
---@field seed integer
---@field opensAt number (`MarketplaceSystem:now()`)
---@field closesAt number
---@field left number The seconds it still stands open
---@field warned number|nil The last time left the player was warned of (seconds)
---@field wasSeen boolean|nil Whether it stood open in the scene already: it doesn't tear open again
---@field scanned boolean|nil Whether the player has had a good look at it
---@field found table<integer, boolean> The history's factions that have learned from it

---The unstable wormholes: now and then one opens at the edge of the system the player is in, to a system many jumps
---away in another cluster, about every other time one nobody lives in. It stands open for the better part of an hour,
---takes small and medium ships both ways, and falls shut. It is a record of plain data, saved, and no link: no route
---goes over it, and its two ends are gates of the galaxy while it lasts (`GalaxyGates:addPassing`), so everything
---that flies through a gate can go through it.
---
---A realm that holds the system it opens in may learn from it (`CivSpreadProcess:find`), and so does one whose broker
---the player sells what they saw of it (`IntelSources.fromWormhole`). New Game can leave them out
---(`GalaxyGenSettings.unstableWormholes`). Runs once a second at PreSim.
---@class PassingWormholeSystem
---@overload fun(self: PassingWormholeSystem): PassingWormholeSystem class internal
---@overload fun(): PassingWormholeSystem class external
local PassingWormholeSystem = Class("PassingWormholeSystem", function(self)
    self.game = nil
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("Scanned", function(e) self:onScanned(e) end)
end)

local TICK_S = 1

local function config() return Config.game.passingWormholes end

---Forgets them all (the game ends).
function PassingWormholeSystem:clear()
    ---@type PassingWormhole[]
    self.list = {}
    self.made = 0
    ---@type number|nil When the next one opens (economy seconds)
    self.nextAt = nil
    self.untilTick = 0
    ---@type GalaxyGates|nil The galaxy's gates they were added to
    self.shownIn = nil
end

---@param game LimitTheoryRedux
function PassingWormholeSystem:setGame(game)
    self.game = game
end

---Whether they open in this game.
---@return boolean
function PassingWormholeSystem:isOn()
    local game = self.game
    local settings = game and game.scenario and game.scenario.galaxySettings or GameState.gen.galaxy
    return game ~= nil and game.galaxy ~= nil and not (settings and settings.unstableWormholes == false)
end

---@return CivModel|nil
local function history()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

---The systems one from `from` can lead to: in another cluster, as many jumps away as `config().jumps` has it.
---@param graph GalaxyGraph
---@param from integer
---@return integer[]
function PassingWormholeSystem.targets(graph, from)
    local least, most = config().jumps[1], config().jumps[2]
    local jumps, queue, head, list = { [from] = 0 }, { from }, 1, {}
    while queue[head] do
        local id = queue[head]
        head = head + 1
        local n = jumps[id]
        if n >= least and graph.systems[id].cluster ~= graph.systems[from].cluster then list[#list + 1] = id end
        if n < most then
            for _, other in ipairs(graph.systems[id].links) do
                if not jumps[other] then
                    jumps[other] = n + 1
                    queue[#queue + 1] = other
                end
            end
        end
    end
    table.sort(list)
    return list
end

---Where one from `from` leads: about every other time to a system nobody lives in, when there is one.
---@param graph GalaxyGraph
---@param from integer
---@param rng RNG
---@return integer|nil
function PassingWormholeSystem:pick(graph, from, rng)
    local model = history()
    local wild, lived = {}, {}
    for _, id in ipairs(self.targets(graph, from)) do
        local list = model and not Ways.civilized(model.systems[id]) and wild or lived
        if not self:between(from, id) then list[#list + 1] = id end
    end
    local list = rng:getUniform() < config().wildShare and wild or lived
    if #list == 0 then list = #wild > 0 and wild or lived end
    return #list > 0 and list[rng:getInt(1, #list)] or nil
end

---The one between two systems, either way.
---@param a integer
---@param b integer
---@return PassingWormhole|nil
function PassingWormholeSystem:between(a, b)
    for _, passing in ipairs(self.list) do
        if passing.a == a and passing.b == b or passing.a == b and passing.b == a then return passing end
    end
    return nil
end

---@param rng RNG
---@param range number[]
---@return number
local function within(rng, range)
    return range[1] + (range[2] - range[1]) * rng:getUniform()
end

---Opens one from `from`, to `to` or wherever it leads.
---@param from integer
---@param now number
---@param to integer|nil
---@return PassingWormhole|nil
function PassingWormholeSystem:open(from, now, to)
    local graph = self.game.galaxy
    self.made = self.made + 1
    local rng = RNG.Create((graph.seed or 0) * 31 + self.made * 7919 + from)
    to = to or self:pick(graph, from, rng)
    if not to then return nil end
    local life = within(rng, config().lifeS)
    local passing = { id = self.made, a = from, b = to, size = rng:getInt(1, 2), seed = rng:getInt(1, 2 ^ 30),
        opensAt = now, closesAt = now + life, left = life, found = {} }
    self.list[#self.list + 1] = passing
    GateManager.gates:addPassing(graph, passing)
    Log.Info("PassingWormhole: %d opens from system %d to %d for %.0f s", passing.id, from, to, life)
    self:tell("A wormhole to %s has opened at the edge of the system. It will close in about %d minutes", passing,
        math.floor(life / 60 + 0.5))
    -- The realm that holds the system may learn from it.
    local model = history()
    local owner = model and model.spread and model.systems[from].owner
    if owner and rng:getUniform() < config().findShare then self:teach(passing, owner) end
    return passing
end

---A faction of the history learns from one, once.
---@param passing PassingWormhole
---@param faction integer
---@return boolean learned
function PassingWormholeSystem:teach(passing, faction)
    local model = history()
    local spread = model and model.spread and model:process("spread")
    if not spread or not model.factions[faction] or passing.found[faction] then return false end
    passing.found[faction] = true
    spread:find(model, model.factions[faction], config().findWorth, passing.a)
    return true
end

---The far end of one as the player's system has it: the system it leads to from there; nil when it is elsewhere.
---@param passing PassingWormhole
---@return integer|nil
function PassingWormholeSystem:farEnd(passing)
    local here = self.game and self.game.galaxySystem
    return here == passing.a and passing.b or here == passing.b and passing.a or nil
end

---Tells the player of one at whose either end they are.
---@param format string With the name of the system it leads to first
---@param passing PassingWormhole
function PassingWormholeSystem:tell(format, passing, ...)
    local far = self:farEnd(passing)
    if not far then return end
    local system = self.game.galaxy.systems[far]
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, system.name or ("system " .. far), ...)
end

---Warns the player as one is about to close.
---@param passing PassingWormhole
function PassingWormholeSystem:warn(passing)
    for _, at in ipairs(config().warnS) do
        if passing.left <= at and (not passing.warned or passing.warned > at) then
            local late = passing.left < at - 60
            passing.warned = at
            if not late then
                self:tell("The wormhole to %s closes in %d min", passing, math.floor(at / 60))
            end
        end
    end
end

---Whether a ship is half through one here: it waits to close.
---@param passing PassingWormhole
---@return boolean
function PassingWormholeSystem:isInUse(passing)
    local far = self:farEnd(passing)
    local gate = far and self.game.gates and self.game.gates[far]
    return gate ~= nil and Registry:hasEntity(gate) and GatePassageSystem:isInUse(gate)
end

---@param now number
function PassingWormholeSystem:tick(now)
    local game = self.game
    -- (Another galaxy's gates, or those of a game just loaded, know nothing of them.)
    if self.shownIn ~= GateManager.gates then
        self.shownIn = GateManager.gates
        for _, passing in ipairs(self.list) do GateManager.gates:addPassing(game.galaxy, passing) end
    end
    for i = #self.list, 1, -1 do
        local passing = self.list[i]
        passing.left = passing.closesAt - now
        if passing.left <= 0 and not self:isInUse(passing) then
            self:tell("The wormhole to %s has closed", passing)
            GateManager.gates:removePassing(passing)
            table.remove(self.list, i)
        elseif passing.left > 0 then
            self:warn(passing)
        end
    end
    if not self:isOn() then return end
    if not self.nextAt then
        local rng = RNG.Create((game.galaxy.seed or 0) * 17 + self.made)
        -- Chance alone, but never two at once, and none in the first minutes.
        self.nextAt = now + math.max(config().leastS, -math.log(1 - rng:getUniform() * 0.95) * config().everyS)
    elseif now >= self.nextAt and #self.list == 0 then
        self.nextAt = nil
        self:open(game.galaxySystem, now)
    end
end

---@param e EventData
function PassingWormholeSystem:onPreSim(e)
    local game = self.game
    if not game or not game.galaxy or not game.gates or not game.playerShip or not GateManager.gates then return end
    self.untilTick = self.untilTick - e:deltaTime()
    if self.untilTick > 0 or game.loadJob then return end
    self.untilTick = TICK_S
    self:tick(MarketplaceSystem:now())
    self:look()
end

---The player's ship near one has a good look at it: that is worth something to a realm.
function PassingWormholeSystem:look()
    for _, passing in ipairs(self.list) do
        local far = self:farEnd(passing)
        local gate = far and self.game.gates[far]
        if gate and Registry:hasEntity(gate) and not passing.scanned then
            local mouth, radius = GateManager:mouthOf(gate)
            local body = self.game.playerShip:get(Physics.RigidBody):getRigidBody()
            if body and body:getPos():distance(mouth) <= config().lookRadii * radius then self:scanned(passing) end
        end
    end
end

---@param e { by: Entity, entity: Entity }
function PassingWormholeSystem:onScanned(e)
    local game = self.game
    if not game or e.by ~= game.playerShip then return end
    local record = GateManager:recordOf(e.entity)
    if record and record.passing then self:scanned(record.passing) end
end

---The player knows one: it becomes intel they can sell.
---@param passing PassingWormhole
function PassingWormholeSystem:scanned(passing)
    if passing.scanned then return end
    passing.scanned = true
    require("Modules.Intel.Managers.IntelSources").fromWormhole(passing)
end

---The one of an id, while it lasts.
---@param id integer|nil
---@return PassingWormhole|nil
function PassingWormholeSystem:find(id)
    for _, passing in ipairs(self.list) do
        if passing.id == id then return passing end
    end
    return nil
end

return PassingWormholeSystem()
