local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local Items = require("Shared.Registries.Items")
local Copy = require("Shared.Copy")

--- Relief appeals (Config.game.relief): the galaxy's crises, posted on one
--- board every station shows, for the player to meet in person or by a
--- convoy they pay for. Each is a swing in its system's contest
--- (Config.game.influence.gains.relief, times its severity).
---
---   shortage  a station off-screen short of a good its people live on
---             (GalaxyEconomy ledgers); hand the goods in there
---   rebuild   a station of the system being played waiting on the parts
---             of two or more lost ships (Attrition); hand the parts in
---   blockade  a realm's system the clans are pressing hard (their share
---             rising round on round); kill pirates there
---
--- The owner and the guild answer each appeal too, a little more every
--- minute until its deadline, when they would have met it all. The player
--- earns the part they met before the rest was met by others, and leaves
--- the system grateful: their share there does not fade and their
--- contracts there count for more.
--- What a game saves of the relief appeals.
---@class (exact) ReliefSave
---@field appeals ReliefAppeal[]
---@field nextId integer
---@field timer number
---@field grateful { [1]: integer, [2]: number }[] system id, when its gratitude ends
---@field samples { [1]: integer, [2]: number[] }[] system id, its clans' shares
---@field sampledRound integer

---@class (exact) Relief
---@field appeals ReliefAppeal[]
---@field nextId integer
---@field timer number
---@field grateful table<integer, number>
---@field samples table<integer, number[]>
---@field sampledRound integer
---@field now number
---@field KIND_NAMES table<string, string>
---@field KIND_COLORS table<string, number[]>
---@field progress fun(a: ReliefAppeal): number
---@field credit fun(a: ReliefAppeal): number
---@field outstanding fun(a: ReliefAppeal): integer
---@field influenceOf fun(a: ReliefAppeal): number
---@field title fun(a: ReliefAppeal): string
local Relief = {
    ---@type ReliefAppeal[]
    appeals = {},
    nextId = 1,
    timer = 0,
    ---@type table<integer, number> system id -> game time its gratitude ends
    grateful = {},
    ---@type table<integer, number[]> system id -> the clans' share at the last rounds, oldest first
    samples = {},
    sampledRound = -1,
    --- The game clock at the last update
    now = 0,
}

---@class (exact) ReliefConvoy
---@field units number
---@field arriveAt number
---@field loss number chance it is lost
---@field cost number

---@class (exact) ReliefAppeal
---@field id integer
---@field kind string "shortage", "rebuild" or "blockade"
---@field systemId integer
---@field key string|nil the station's key (none for a blockade)
---@field label string where: the station's name, or the system's
---@field itemId integer|nil what it asks for (none for a blockade)
---@field need integer units (kills for a blockade)
---@field got number met in person
---@field funded number met by convoys arrived
---@field convoys ReliefConvoy[] on their way
---@field rivals number the part the owner and guild have met, 0..1
---@field severity number 1..2
---@field owner string the system's owner when posted
---@field postedAt number
---@field expiresAt number

Relief.KIND_NAMES = { shortage = "Shortage", rebuild = "Rebuild", blockade = "Blockade" }
Relief.KIND_COLORS = {
    shortage = { 0.95, 0.75, 0.3 },
    rebuild = { 0.45, 0.75, 1.0 },
    blockade = { 1.0, 0.4, 0.35 },
}

local function cfg()
    return Config.game.relief
end

---@param game Meridian
---@return number
local function now(game)
    return game.simTime or 0
end

function Relief:reset()
    self.appeals = {}
    self.nextId = 1
    self.timer = 0
    self.grateful = {}
    self.samples = {}
    self.sampledRound = -1
    self.now = 0
end

------------------------------------------------------------------------------
-- Reading an appeal

--- The part of an appeal the player has met, by them or their convoys,
--- 0..1.
---@param a ReliefAppeal
---@return number
function Relief.progress(a)
    return math.min(1, (a.got + a.funded) / math.max(1, a.need))
end

--- The player's credit for an appeal: what they met, their convoys'
--- part counting `convoyWeight`, 0..1.
---@param a ReliefAppeal
---@return number
function Relief.credit(a)
    return math.min(1, (a.got + a.funded * cfg().convoyWeight) / math.max(1, a.need))
end

--- Units (or kills) still wanted, convoys under way counted.
---@param a ReliefAppeal
---@return integer
function Relief.outstanding(a)
    local coming = 0
    for _, c in ipairs(a.convoys) do coming = coming + c.units end
    return math.max(0, math.ceil(a.need - a.got - a.funded - coming))
end

--- The board: the most severe first, then the soonest due.
---@return ReliefAppeal[]
function Relief:board()
    ---@type ReliefAppeal[]
    local out = {}
    for _, a in ipairs(self.appeals) do out[#out + 1] = a end
    table.sort(out, function(x, y)
        if x.severity ~= y.severity then return x.severity > y.severity end
        return x.expiresAt < y.expiresAt
    end)
    return out
end

---@param systemId integer
---@return boolean
function Relief:isGrateful(systemId)
    local untilT = self.grateful[systemId]
    return untilT ~= nil and untilT > self.now
end

--- What meeting the whole appeal would move the player's share by, before
--- resistance.
---@param a ReliefAppeal
---@return number
function Relief.influenceOf(a)
    return Config.game.influence.gains.relief * a.severity
end

--- The title of an appeal, for lists.
---@param a ReliefAppeal
---@return string
function Relief.title(a)
    if a.kind == "blockade" then
        return string.format("Break the blockade: %s", Copy.plural(a.need, "pirate"))
    end
    local def = a.itemId and Items:getDefinition(a.itemId)
    local what = def and def.displayName or "goods"
    if a.kind == "rebuild" then return string.format("Rebuild the patrols: %d %s", a.need, what) end
    return string.format("Shortage: %d %s", a.need, what)
end

------------------------------------------------------------------------------
-- Posting appeals

---@param systemId integer
---@return number
local function clanShare(systemId)
    local total = 0
    for _, s in ipairs(Polities:sharesOf(systemId)) do
        local p = Polities.byId[s.id]
        if p and p.kind == Factions.Pirate and not p.isPlayer then total = total + s.share end
    end
    return total
end

---@param kind string
---@param systemId integer
---@param key string|nil
---@return boolean
function Relief:has(kind, systemId, key)
    for _, a in ipairs(self.appeals) do
        if a.kind == kind and a.systemId == systemId and a.key == key then return true end
    end
    return false
end

---@param game Meridian
---@param fields { kind: string, systemId: integer, key?: string, label: string, itemId?: integer, need: integer, severity: number }
---@return ReliefAppeal|nil
function Relief:post(game, fields)
    local c = cfg()
    if #self.appeals >= c.maxAppeals then return nil end
    local owner = Polities:ownerOf(fields.systemId)
    if not owner or owner.isPlayer then return nil end
    local t = now(game)
    ---@type ReliefAppeal
    local a = {
        id = self.nextId,
        kind = fields.kind,
        systemId = fields.systemId,
        key = fields.key,
        label = fields.label,
        itemId = fields.itemId,
        need = fields.need,
        got = 0,
        funded = 0,
        convoys = {},
        rivals = 0,
        severity = fields.severity,
        owner = owner.id,
        postedAt = t,
        expiresAt = t + c.deadline[1] + math.random() * (c.deadline[2] - c.deadline[1]),
    }
    self.nextId = self.nextId + 1
    self.appeals[#self.appeals + 1] = a
    local system = game.galaxy and game.galaxy.systems[a.systemId]
    require("Modules.Economy.Managers.MarketNews"):post(game, a.systemId, string.format("Relief appeal from %s in %s: %s.",
        a.label, system and system.name or "?", Relief.title(a)), Relief.KIND_COLORS[a.kind], true)
    return a
end

--- Off-screen stations short of what their people live on.
---@param game Meridian
function Relief:scanShortages(game)
    local c = cfg()
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local basket = Config.game.demand.population.basket
    ---@type { key: string, ledger: GalaxyLedger, def: ItemDefinition, keep: number, ratio: number }[]
    local worst = {}
    for key, ledger in pairs(GalaxyEconomy.stations) do
        if ledger.systemId ~= game.currentSystemId and not ledger.isHideout
            and not self:has("shortage", ledger.systemId, key) then
            for _, entry in ipairs(basket) do
                local def = Items:getByName(entry[1])
                local keep = def and GalaxyEconomy.keepOf(ledger, def.id)
                if def and keep and keep > 0 then
                    local ratio = (ledger.stock[def.id] or 0) / keep
                    if ratio < c.shortageBelow then
                        worst[#worst + 1] = { key = key, ledger = ledger, def = def, keep = keep, ratio = ratio }
                    end
                end
            end
        end
    end
    table.sort(worst, function(x, y)
        if x.ratio ~= y.ratio then return x.ratio < y.ratio end
        return x.key < y.key
    end)
    ---@type table<string, boolean>
    local seen = {}
    for _, w in ipairs(worst) do
        if not seen[w.key] then
            seen[w.key] = true
            local need = math.floor(w.keep * c.fillTo - (w.ledger.stock[w.def.id] or 0))
            need = math.max(c.units[1], math.min(c.units[2], need))
            if not self:post(game, { kind = "shortage", systemId = w.ledger.systemId, key = w.key,
                    label = w.ledger.label, itemId = w.def.id, need = need,
                    severity = 1 + (1 - w.ratio / c.shortageBelow) }) then
                return
            end
        end
    end
end

--- Stations of the system being played waiting on lost ships' parts.
---@param game Meridian
function Relief:scanRebuilds(game)
    local c = cfg()
    local Attrition = require("Modules.Economy.Managers.Attrition")
    local docks = game.npcs and game.npcs.places and game.npcs.places.docks or {}
    for _, dock in ipairs(docks) do
        if dock.entity and dock.entity:isValid() and not dock.hideout and not dock.outpost
            and not self:has("rebuild", game.currentSystemId, dock.key) then
            local orders = Attrition:ordersAt(dock.entity)
            if #orders >= c.rebuildOrders then
                ---@type table<integer, integer>
                local wanted = {}
                for _, order in ipairs(orders) do
                    for itemId, units in pairs(order.needs) do wanted[itemId] = (wanted[itemId] or 0) + units end
                end
                ---@type integer|nil
                local best = nil
                local most = 0
                for itemId, units in pairs(wanted) do
                    if units > most or (units == most and best and itemId < best) then best, most = itemId, units end
                end
                if best and most > 0 then
                    self:post(game, { kind = "rebuild", systemId = game.currentSystemId, key = dock.key,
                        label = dock.label, itemId = best, need = math.min(c.units[2], most),
                        severity = math.min(2, 1 + (#orders - c.rebuildOrders) * 0.25) })
                end
            end
        end
    end
end

--- Realms' systems whose clans gained fast: sampled once a round.
---@param game Meridian
function Relief:scanBlockades(game)
    local c = cfg()
    if Polities.rounds == self.sampledRound then return end
    self.sampledRound = Polities.rounds
    for systemId in pairs(Polities.hold) do
        local list = self.samples[systemId] or {}
        list[#list + 1] = clanShare(systemId)
        while #list > c.blockadeRounds + 1 do table.remove(list, 1) end
        self.samples[systemId] = list
        local owner = Polities:ownerOf(systemId)
        if #list == c.blockadeRounds + 1 and owner and owner.kind == Factions.Security and not owner.isPlayer
            and list[#list] - list[1] >= c.blockadeRise and not self:has("blockade", systemId, nil) then
            local system = game.galaxy and game.galaxy.systems[systemId]
            local rise = list[#list] - list[1]
            self:post(game, { kind = "blockade", systemId = systemId, label = system and system.name or "?",
                need = math.random(c.kills[1], c.kills[2]),
                severity = math.min(2, 1 + (rise - c.blockadeRise) / c.blockadeRise) })
        end
    end
end

------------------------------------------------------------------------------
-- Meeting appeals

--- The live station with a key, in the system being played.
---@param game Meridian
---@param key string
---@return StationDock|nil
local function liveDock(game, key)
    for _, dock in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
        if dock.key == key and dock.entity and dock.entity:isValid() then return dock end
    end
    return nil
end

--- Puts goods on a station's shelves: the live station's, else its ledger's.
---@param game Meridian
---@param key string
---@param itemId integer
---@param units number
local function stock(game, key, itemId, units)
    local dock = liveDock(game, key)
    if dock then
        require("Modules.Economy.Systems.StationTradeSystem"):deliver(dock.entity, itemId, math.floor(units))
        return
    end
    local ledger = require("Modules.Economy.Managers.GalaxyEconomy").stations[key]
    if ledger then ledger.stock[itemId] = (ledger.stock[itemId] or 0) + units end
end

--- What the player could hand in at this station for an appeal: units on
--- hand (hold and hangar, clean), or why not.
---@param game Meridian
---@param dock StationDock|nil
---@param a ReliefAppeal
---@return integer, string|nil
function Relief:canDeliver(game, dock, a)
    if a.kind == "blockade" then return 0, "met by killing pirates there" end
    if not dock or dock.key ~= a.key then return 0, "hand it in at " .. a.label end
    local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
    local have = ContractBoard.onHand(dock, a.itemId, true, now(game))
    local want = Relief.outstanding(a)
    if have <= 0 then return 0, "none on hand" end
    if want <= 0 then return 0, "convoys are bringing the rest" end
    return math.min(have, want), nil
end

--- Hand in what the player has for an appeal here: the goods go on the
--- station's shelves and pay `payMult` times their base price.
---@param game Meridian
---@param dock StationDock
---@param a ReliefAppeal
---@return integer units, integer pay
function Relief:deliver(game, dock, a)
    local units = self:canDeliver(game, dock, a)
    if units <= 0 or not a.itemId then return 0, 0 end
    local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
    local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
    local _, hangar = ContractBoard.onHand(dock, a.itemId, true, now(game))
    local need = units
    for _, store in ipairs({ PlayerCargo:get(), hangar or false }) do
        if store and need > 0 then
            local can = store:count(a.itemId) - store:hotCount(a.itemId, now(game))
            need = need - store:remove(a.itemId, math.min(need, can))
        end
    end
    units = units - need
    if units <= 0 then return 0, 0 end
    stock(game, a.key, a.itemId, units)
    local def = Items:getDefinition(a.itemId)
    local pay = math.floor(units * (def and def.startEquilibriumPrice or 0) * cfg().payMult)
    require("Modules.Economy.Managers.PlayerWallet"):add(pay, "Relief: " .. Relief.title(a))
    a.got = a.got + units
    require("Modules.Progression.Academy"):note("relief")
    self:check(game, a)
    return units, pay
end

--- A pirate the player shot down: a blockade there is met by one.
---@param game Meridian
---@param record NpcRecord the NPC's record
function Relief:onKill(game, record)
    if not Factions.isPirate(record.faction) then return end
    for _, a in ipairs(self.appeals) do
        if a.kind == "blockade" and a.systemId == game.currentSystemId then
            a.got = a.got + 1
            self:check(game, a)
            return
        end
    end
end

--- A convoy for the rest of an appeal: units, its price, the seconds it
--- takes and the chance it is lost; nil and why when none can go.
---@param game Meridian
---@param a ReliefAppeal
---@return {units: integer, cost: integer, eta: number, loss: number}|nil, string|nil
function Relief:quote(game, a)
    local c = cfg()
    local units = Relief.outstanding(a)
    if units <= 0 then return nil, "nothing left to send" end
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    local jumps = BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId, a.systemId) or 0
    local each = c.mercPerKill
    if a.itemId then
        local def = Items:getDefinition(a.itemId)
        each = (def and def.startEquilibriumPrice or 0) * c.convoyMult
    end
    local level = Polities:hostilityOf(a.systemId) or 2
    return {
        units = units,
        cost = math.ceil(units * each + c.convoyPerJump * jumps),
        eta = c.convoyTime + c.convoyJumpTime * jumps,
        loss = c.convoyLoss[math.max(1, math.min(#c.convoyLoss, level + 1))],
    }, nil
end

--- Pay for a convoy (or, for a blockade, hired guns) to meet the rest.
---@param game Meridian
---@param a ReliefAppeal
---@return boolean, string|nil
function Relief:fund(game, a)
    local q, why = self:quote(game, a)
    if not q then return false, why end
    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
    if not PlayerWallet:remove(q.cost, "Relief convoy: " .. Relief.title(a)) then
        return false, "not enough credits"
    end
    a.convoys[#a.convoys + 1] = { units = q.units, arriveAt = now(game) + q.eta, loss = q.loss, cost = q.cost }
    require("Modules.Progression.Academy"):note("relief")
    return true, nil
end

------------------------------------------------------------------------------
-- Closing appeals

---@param game Meridian
---@param a ReliefAppeal
local function close(game, a)
    local c = cfg()
    local mine = math.min(Relief.credit(a), 1 - a.rivals)
    local full = Relief.influenceOf(a)
    local system = game.galaxy and game.galaxy.systems[a.systemId]
    local where = system and system.name or "?"
    -- What the owner and the guild met is theirs
    if a.rivals > 0 then
        local owner = Polities:ownerOf(a.systemId)
        if owner then Polities:influence(a.systemId, owner.id, full * a.rivals * 0.5, Polities.PLAYER) end
        Polities:influence(a.systemId, Polities.GUILD, full * a.rivals * 0.5, Polities.PLAYER)
    end
    if mine > 0.01 then
        Polities:gain(a.systemId, full * mine, "relief")
        Relief.grateful[a.systemId] = now(game) + c.gratitude
        require("Modules.NPC.Reputation"):modify(a.owner, c.standing * mine)
        game:notify(string.format("Relief met at %s, %s: %d%% of it yours. They will remember.", a.label, where,
            math.floor(mine * 100 + 0.5)), { 0.45, 0.95, 0.6 })
    else
        require("Modules.Economy.Managers.MarketNews"):post(game, a.systemId,
            string.format("The relief appeal at %s, %s, has been met by others.", a.label, where), { 0.7, 0.7, 0.7 }, true)
    end
end

--- Close an appeal once met, by the player and the rest together.
---@param game Meridian
---@param a ReliefAppeal
function Relief:check(game, a)
    if Relief.progress(a) + a.rivals < 0.999 then return end
    for i, b in ipairs(self.appeals) do
        if b == a then
            table.remove(self.appeals, i)
            break
        end
    end
    close(game, a)
end

---@param game Meridian
---@param dt number
function Relief:update(game, dt)
    if not game.galaxy then return end
    local c = cfg()
    local t = now(game)
    self.now = t
    self.timer = self.timer + dt
    if self.timer >= c.scan then
        self.timer = 0
        self:scanShortages(game)
        self:scanRebuilds(game)
        self:scanBlockades(game)
    end
    -- Gratitude: the player's share there does not fade
    for systemId, untilT in pairs(self.grateful) do
        if untilT <= t then
            self.grateful[systemId] = nil
        else
            Polities.activeRound[systemId] = Polities.rounds
        end
    end
    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    for i = #self.appeals, 1, -1 do
        local a = self.appeals[i]
        -- Convoys come in, or do not
        for j = #a.convoys, 1, -1 do
            local cv = a.convoys[j]
            if cv.arriveAt <= t then
                table.remove(a.convoys, j)
                if math.random() < cv.loss then
                    local refund = math.floor(cv.cost * c.convoyRefund)
                    PlayerWallet:add(refund, "Relief convoy lost: insurance")
                    game:notify(string.format("Your relief convoy to %s was lost on the way (%s back).", a.label,
                        PlayerWallet.format(refund)), { 1.0, 0.5, 0.35 })
                else
                    a.funded = a.funded + cv.units
                    if a.itemId and a.key then stock(game, a.key, a.itemId, cv.units) end
                    game:notify(string.format("Your relief convoy reached %s.", a.label), { 0.45, 0.95, 0.6 })
                end
            end
        end
        -- The owner and the guild get there in the end
        local span = math.max(1, a.expiresAt - a.postedAt)
        a.rivals = math.min(1 - Relief.progress(a), math.max(a.rivals, (t - a.postedAt) / span))
        -- A rebuild is the live system's: it goes when the player leaves
        local gone = a.kind == "rebuild" and a.systemId ~= game.currentSystemId
        -- A station the economy no longer keeps (a provisional one the real
        -- system did not have)
        if a.kind == "shortage" and a.key and not GalaxyEconomy.stations[a.key] then
            gone = a.systemId ~= game.currentSystemId or not liveDock(game, a.key)
        end
        if gone or t >= a.expiresAt or Relief.progress(a) + a.rivals >= 0.999 then
            if #a.convoys == 0 or gone then
                table.remove(self.appeals, i)
                close(game, a)
            end
        end
    end
end

------------------------------------------------------------------------------
-- Saving

---@return ReliefSave
function Relief:snapshot()
    ---@type { [1]: integer, [2]: number }[]
    local grateful = {}
    for systemId, untilT in pairs(self.grateful) do grateful[#grateful + 1] = { systemId, untilT } end
    ---@type { [1]: integer, [2]: number[] }[]
    local samples = {}
    for systemId, list in pairs(self.samples) do samples[#samples + 1] = { systemId, list } end
    ---@type ReliefAppeal[]
    local appeals = {}
    for _, a in ipairs(self.appeals) do
        appeals[#appeals + 1] = {
            id = a.id,
            kind = a.kind,
            systemId = a.systemId,
            key = a.key,
            label = a.label,
            itemId = a.itemId,
            need = a.need,
            got = a.got,
            funded = a.funded,
            convoys = a.convoys,
            rivals = a.rivals,
            severity = a.severity,
            owner = a.owner,
            postedAt = a.postedAt,
            expiresAt = a.expiresAt,
        }
    end
    return { appeals = appeals, nextId = self.nextId, timer = self.timer, grateful = grateful,
        samples = samples, sampledRound = self.sampledRound }
end

---@param state ReliefSave|nil
function Relief:restore(state)
    self:reset()
    if not state then return end
    for _, a in ipairs(state.appeals or {}) do
        a.convoys = a.convoys or {}
        self.appeals[#self.appeals + 1] = a
    end
    self.nextId = state.nextId or self.nextId
    self.timer = state.timer or 0
    for _, g in ipairs(state.grateful or {}) do self.grateful[g[1]] = g[2] end
    for _, s in ipairs(state.samples or {}) do self.samples[s[1]] = s[2] end
    self.sampledRound = state.sampledRound or -1
end

return Relief
