local Registry = require("Core.ECS.Registry")
local Config = require("Config.Economy.DiplomacyConfig")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local PlayerRealm = require("Modules.Diplomacy.Managers.PlayerRealm")
local Accords = require("Shared.Diplomacy.Accords")
local PlayerParty = require("Shared.Diplomacy.PlayerParty")
local RealmFacts = require("Shared.Diplomacy.RealmFacts")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")
local Weigh = require("Shared.Diplomacy.Weigh")
local LiveEntries = require("Shared.History.LiveEntries")
local LiveMarket = require("Shared.Strategy.LiveMarket")

-- Design: doc/script/diplomacy.md ("In the running game")

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function playerManager() return require("Modules.Player.Managers.PlayerManager") end
local function playerFaction() return require("Modules.Player.Managers.PlayerFaction") end
local function law() return require("Modules.Factions.Systems.LawSystem") end
local function clock() return require("Modules.Economy.Systems.MarketplaceSystem"):now() end

---@class DiplomacyOwed Goods the player promised in a deal
---@field project integer The contract that brings them
---@field realm integer
---@field good integer
---@field n number
---@field came number Units that have come in
---@field freight integer What the haulers are paid
---@field accords integer[] The agreements they were promised for
---@field till number

---The player's side of diplomacy, and what agreements do in the running game: how a deal reaches a leader, what the
---player pays and is paid, truces as held fire, trade rights as the home tax, and goods promised as projects. What a
---leader says is the history's (`Weigh`), which answers everyone alike.
---@class Diplomacy
local Diplomacy = {
    ---@type DiplomacyOwed[]
    owed = {},
    ---@type table<integer, boolean> The realms the player's faction was at war with in the history when last looked at
    wars = {},
    ---@type table<integer, integer> The war the player was last told of, by realm: the chronicle's entry
    knownWars = {},
    ---@type fun(model: CivModel)[] What waits for a year of the history to end, or for the next look
    queue = {},
    ---@type table<integer, boolean> The realms whose truce with the player was just shot at
    breaking = {},
}

---@return CivModel|nil
function Diplomacy.model()
    local history = live()
    return history.system and history:model() or nil
end

---Tells the history what the player has now, unless it steps.
---@return CivModel|nil
function Diplomacy.update()
    local history, model = live(), Diplomacy.model()
    if not model then return nil end
    if not history:yearUnderWay() then
        Accords.play(model)
        Accords.of(model).ahead = history.elapsed / history.config.yearS
        local facts = PlayerRealm.facts()
        if facts then
            PlayerParty.update(model, facts)
            PlayerRealm.link()
        end
    end
    return model
end

---A live faction's id in the history, or nil.
---@param faction Entity|nil
---@return integer|nil
local function historyOf(faction)
    local id = faction and live().factionOf[faction.id] or 0
    return id > 0 and id or nil
end

-- Who can be talked to --------------------------------------------------------------------------------

---How a deal would reach a realm's leader now: in person (docked where the leader lives), over the radio (a truce, or
---with someone of the realm in the system), or not at all.
---@param model CivModel
---@param realm integer
---@param deal DiploDeal|nil
---@return "docked"|"radio"|"none" way
function Diplomacy.way(model, realm, deal)
    local history = live()
    local entry = history.liveOf[realm]
    local here = entry ~= nil and #entry.stations > 0
    if here and RealmFacts.seat(model, realm) == history.system then
        local station = require("Modules.Player.Systems.PlayerDockingSystem"):station()
        local faction = station and FactionManager:factionOf(station)
        if faction and faction.id == entry.entity.id then return "docked" end
    end
    local truce = deal ~= nil and #deal.terms > 0
    for _, term in ipairs(deal and deal.terms or {}) do truce = truce and term.kind == "truce" end
    return (truce or here) and "radio" or "none"
end

-- What the two give -----------------------------------------------------------------------------------

---Where the player can bring a realm a good: one of its stations here that takes it in, and the item. Nil when
---there is none.
---@param realm integer
---@param good integer
---@return Entity|nil station, integer|nil itemId
function Diplomacy.bringTo(realm, good)
    local entry = live().liveOf[realm]
    for _, station in ipairs(entry and entry.stations or {}) do
        local production = Registry:hasEntity(station) and station:get(Economy.Production)
        for _, line in ipairs(production and production:getLines() or {}) do
            for _, stack in ipairs(line.recipe.inputs) do
                if LiveMarket.goodOf(stack.item.id) == good then return station, stack.item.id end
            end
        end
    end
    return nil
end

---The goods a realm is short of that a station of theirs here takes, those it lacks most first.
---@param model CivModel
---@param realm integer
---@return integer[]
function Diplomacy.wanted(model, realm)
    local out = {}
    for _, good in ipairs((Standing.goodsOf(model, realm))) do
        if Diplomacy.bringTo(realm, good) then out[#out + 1] = good end
    end
    return out
end

---What bringing goods costs the player, in credits: the goods, and what haulers are paid for the way.
---@param station Entity
---@param itemId integer
---@param n number
---@return integer goods, integer freight
function Diplomacy.costOf(station, itemId, n)
    return math.ceil(require("Shared.Economy.StartPrices"):of(itemId) * n),
        math.ceil(require("Modules.Projects.Managers.ProjectMethods").feeCap(itemId, station) * n)
end

---The two sides of a deal as the player's and the realm's.
---@param deal DiploDeal
---@return integer realm, DiploGift give What the player gives, DiploGift take, boolean mine Whether they offer it
local function sidesOf(model, deal)
    if deal.from == Standing.playerId(model) then return deal.to, deal.give, deal.take, true end
    return deal.from, deal.take, deal.give, false
end

---What the player pays for a deal in all, in credits, and why they can't give what it says, or nil.
---@param deal DiploDeal
---@return integer credits, string|nil why
function Diplomacy.priceOf(deal)
    local realm, give = sidesOf(Diplomacy.model(), deal)
    local cost = give.credits or 0
    if give.good and (give.n or 0) > 0 then
        local station, item = Diplomacy.bringTo(realm, give.good)
        if not station then return cost, "No station of theirs here takes " .. Told.good(give.good) end
        local goods, freight = Diplomacy.costOf(station, item, give.n)
        cost = cost + goods + freight
    end
    if cost > playerManager():credits() then return cost, "You do not have that much" end
    return cost, nil
end

---Money between the player and a realm: its leader's account when they are here, else it is out of the system.
local function pay(realm, amount)
    local player, entry = playerManager():getPlayer(), live().liveOf[realm]
    if not player or amount == 0 then return end
    local leader = entry and entry.leader
    if amount > 0 then
        if leader and Registry:hasEntity(leader)
            and AccountManager:payUpTo(player, leader, amount, "diplomacy") > 0 then
            return
        end
        AccountManager:withdraw(AccountManager:accountOf(player), amount, "diplomacy")
    else
        AccountManager:deposit(AccountManager:accountOf(player), -amount, "diplomacy")
    end
end

---The project that brings promised goods: the realm's station buys them with what the player paid for them, and
---haulers are paid for the way.
local function promise(realm, gift, accords)
    local station, item = Diplomacy.bringTo(realm, gift.good)
    if not station then return end
    local goods, freight = Diplomacy.costOf(station, item, gift.n)
    pay(realm, goods)
    local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
    local stock = InventoryManager:count(station:get(Economy.Inventory), item)
    local till = clock() + Config.bringS
    local project = require("Modules.Player.Managers.PlayerContracts"):create({ kind = "Supply", budget = freight,
        target = { station = station.id, item = item, quantity = math.ceil(stock + gift.n) },
        failIf = { "Any", { "Gone", entity = station.id }, { "After", time = till } } })
    if not project then return end
    local ids = {}
    for i, accord in ipairs(accords) do ids[i] = accord.id end
    Diplomacy.owed[#Diplomacy.owed + 1] = { project = project.id, realm = realm, good = gift.good, n = gift.n, came = 0,
        freight = freight, accords = ids, till = till }
end

---Goods a hauler was paid for came in.
---@param project Entity
---@param amount number What was paid out of its escrow
function Diplomacy.onPaid(project, amount)
    for _, owed in ipairs(Diplomacy.owed) do
        if owed.project == project.id then
            local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
            local data = ProjectManager:dataOf(project)
            local fee = data and data.contract and data.contract.fee or 0
            if fee > 0 then owed.came = owed.came + amount / fee end
        end
    end
end

-- Deals -----------------------------------------------------------------------------------------------

---Does something to the history: now, or once the year under way is done (`DiplomacySystem`).
---@param act fun(model: CivModel)
function Diplomacy.when(act)
    local model = Diplomacy.model()
    if not model then return end
    if live():yearUnderWay() then
        Diplomacy.queue[#Diplomacy.queue + 1] = act
        return
    end
    local from, game = #model.events, live().game
    act(model)
    LiveEntries.stamp(model, from, game and game.playTime)
    Diplomacy.sync()
    require("Modules.Map.Screens.RealmsPage").refresh()
end

---Does what waited for a year to end.
function Diplomacy.whenDone()
    local queue = Diplomacy.queue
    if #queue == 0 or live():yearUnderWay() then return end
    Diplomacy.queue = {}
    for _, act in ipairs(queue) do Diplomacy.when(act) end
end

local function nameOf(model, id) return Told.bare(model.factions[id].name) end

---A deal both sides agreed to, one of them the player, comes into force.
---@param model CivModel
---@param deal DiploDeal
---@return DiploAccord[]
function Diplomacy.sign(model, deal)
    local realm, give, take, mine = sidesOf(model, deal)
    local cause = Weigh.cause(model, deal)
    pay(realm, (give.credits or 0) - (take.credits or 0))
    -- Goods are remembered once they are there (`watchOwed`).
    local signed = Weigh.copy(deal)
    local promised = mine and signed.give or signed.take
    local gift = promised.good and (promised.n or 0) > 0 and { good = promised.good, n = promised.n }
    promised.good, promised.n = nil, nil
    local accords = Accords.sign(model, signed, cause)
    if gift then promise(realm, gift, accords) end
    local names = {}
    for i, term in ipairs(deal.terms) do names[i] = Accords.KINDS[term.kind].name end
    playerFaction():notify("accord", "AGREED", nameOf(model, realm),
        #names > 0 and table.concat(names, ", ") or "They thank you for your gift")
    return accords
end

---The player offers a deal to a leader who can be reached now. It is weighed again, as the world is then.
---@param deal DiploDeal
function Diplomacy.offer(deal)
    Diplomacy.when(function(model)
        Diplomacy.update()
        local _, why = Diplomacy.priceOf(deal)
        if not why and Diplomacy.way(model, deal.to, deal) == "none" then why = "Nobody of theirs is here any more" end
        if not why and not Weigh.signs(model, deal, deal.to) then why = "They would not sign any more" end
        if why then return playerFaction():notify("accord", "NO DEAL", nameOf(model, deal.to), why) end
        Diplomacy.sign(model, deal)
    end)
end

---The player takes what a leader offered.
---@param from integer
function Diplomacy.agree(from)
    Diplomacy.when(function(model)
        local offer = Accords.offered(model, from)
        if not offer then return end
        Accords.closeOffer(model, offer, "taken")
        if not Weigh.signs(model, offer.deal, from) then
            return playerFaction():notify("accord", "NO DEAL", nameOf(model, from), "They do not want it any more")
        end
        Diplomacy.sign(model, offer.deal)
    end)
end

---The player turns an offer down.
---@param from integer
---@param mute boolean|nil They don't want to be asked again by that realm
function Diplomacy.decline(from, mute)
    Diplomacy.when(function(model)
        local offer = Accords.offered(model, from)
        if offer then Accords.closeOffer(model, offer, "refused") end
        if mute then Accords.of(model).mute[from] = true end
    end)
end

---The player lets a realm ask again.
---@param from integer
function Diplomacy.unmute(from)
    Diplomacy.when(function(model) Accords.of(model).mute[from] = nil end)
end

---The player gives notice of an agreement, or breaks it now.
---@param accord DiploAccord
---@param now boolean|nil Without notice
function Diplomacy.leave(accord, now)
    Diplomacy.when(function(model)
        local you = Standing.playerId(model)
        if Accords.find(model, accord.a, accord.b, accord.kind) ~= accord then return end
        if now then Accords.breakWord(model, accord, you) else Accords.giveNotice(model, accord, you) end
    end)
end

---The player says whether they would go on with an agreement when it runs out; of a truce, whether they want peace.
---@param accord DiploAccord
---@param on boolean
function Diplomacy.goOn(accord, on)
    Diplomacy.when(function(model) accord.renew[Standing.playerId(model)] = on end)
end

-- What agreements do ----------------------------------------------------------------------------------

---Whether an offender of the law's books (`LawSystem:offenderOf`) is the player or their faction.
---@param owner string|nil
---@return boolean
function Diplomacy.isPlayers(owner)
    local model = Diplomacy.model()
    local id = model and Standing.playerId(model) or Standing.ALONE
    return owner == "player" or id ~= Standing.ALONE and owner == "faction:" .. id
end

---Whether an offender of the law's books (`LawSystem:offenderOf`) and a realm have a truce.
---@param owner string
---@param realm integer|string
---@return boolean
function Diplomacy.holdsTruce(owner, realm)
    local model = Diplomacy.model()
    if not model or not model.truces or rawtype(realm) ~= "number" then return false end
    local id = owner == "player" and Standing.playerId(model) or tonumber(owner:match("^faction:(%d+)$"))
    return id ~= nil and model.truces[model.pairKey(id, realm)] ~= nil
end

---Whether a trader's side has trade rights with a market's.
---@param trader Entity
---@param own Entity|nil Their factions
---@param theirs Entity|nil
---@return boolean
function Diplomacy.tradeRights(trader, own, theirs)
    local model = Diplomacy.model()
    if not model or not model.accords or #model.accords.list == 0 then return false end
    local b, a = historyOf(theirs), historyOf(own)
    if not b then return false end
    if not a and not own then
        -- The player alone, or a ship of theirs.
        local player = playerManager():getPlayer()
        local ownership = player and trader:get(Economy.Ownership)
        if player and (trader == player or ownership and ownership:getOwner() == player.id) then a = Standing.ALONE end
    end
    if not a then return false end
    if Accords.find(model, a, b, "trade") then return true end
    -- A realm signs for those sworn to it.
    local fa, fb = model.factions[a], model.factions[b]
    local la, lb = fa and fa.liege or a, fb and fb.liege or b
    return (la ~= a or lb ~= b) and la ~= lb and (Accords.find(model, la, lb, "trade") ~= nil
        or Accords.find(model, a, lb, "trade") ~= nil or Accords.find(model, la, b, "trade") ~= nil)
end

---The weapons' teams of a party here.
local function teamsOf(model, id)
    if id == Standing.playerId(model) then
        local own = playerFaction():get()
        local teams = { FactionManager.PLAYER_TEAM, FactionManager.PLAYER_FLEET_TEAM }
        if own then teams[3] = own:get(Factions.Faction):getTeam() end
        return teams
    end
    local entry = live().liveOf[id]
    if not entry or not Registry:hasEntity(entry.entity) then return {} end
    return { entry.entity:get(Factions.Faction):getTeam() }
end

---Truces as held fire: both sides' guns, whatever they think of each other.
local function holdFire(model)
    local peace, held = {}, {}
    for key in pairs(model.truces or {}) do held[#held + 1] = key end
    table.sort(held)
    for _, key in ipairs(held) do
        local a, b = model.pairOf(key)
        for _, x in ipairs(teamsOf(model, a)) do
            for _, y in ipairs(teamsOf(model, b)) do
                peace[x], peace[y] = peace[x] or {}, peace[y] or {}
                peace[x][y], peace[y][x] = true, true
            end
        end
    end
    local now = table.concat(held, ",")
    if now ~= Diplomacy.held then law():refreshHunts() end
    Diplomacy.held = now
    FactionManager:setPeace(peace, "truce")
end

---The history's wars of the player's faction, as the live factions' relations, and quarrels that are over.
local function followWars(model)
    local you, own = Standing.playerId(model), playerFaction():get()
    for id, entry in pairs(live().liveOf) do
        local war = you ~= Standing.ALONE and model.activeWars[model.pairKey(you, id)] == true
        if own and Registry:hasEntity(entry.entity) and war ~= (Diplomacy.wars[id] or false) then
            local d = war and -0.8 or 0
            FactionManager:setBaseline(own, entry.entity, war and -0.6 or 0)
            FactionManager:setRelation(own, entry.entity, d)
        end
        Diplomacy.wars[id] = war or nil
    end
    for key in pairs(you ~= Standing.ALONE and model.activeWars or {}) do
        local a, b = model.pairOf(key)
        local foe = a == you and b or b == you and a or nil
        local event = foe and model.relations[key].warEvent
        if foe and Diplomacy.knownWars[foe] ~= event then
            Diplomacy.knownWars[foe] = event
            playerFaction():notify("war", "WAR", nameOf(model, foe), "You are at war with them")
        end
    end
    local settled = model.accords and model.accords.settled
    for id in pairs(settled or {}) do
        law():forgive("player", id, "settled")
        local entry = live().liveOf[id]
        if own and entry and Registry:hasEntity(entry.entity) then
            FactionManager:setBaseline(own, entry.entity, 0)
            FactionManager:setRelation(own, entry.entity, math.max(0, FactionManager:relation(own, entry.entity)))
        end
        playerFaction():notify("accord", "PEACE", nameOf(model, id), "The fight between you is over")
        settled[id] = nil
    end
end

---What the player is told of an agreement that is over, by its kind and how it ended.
---@type table<string, table<string, string>>
local OVER = {
    truce = { ["ran out"] = "The truce is over. The fight goes on", broken = "They broke the truce",
        gone = "There is no one left to have a truce with" },
    trade = { ["ran out"] = "Your trade rights ran out", notice = "Your trade rights have ended, as agreed",
        broken = "They broke their word on trade rights", gone = "There is no one left to trade with" },
}

---Tells the player what became of their agreements, which run out soon, and what they are offered.
local function tellPlayer(model)
    local state, notice = model.accords, playerFaction()
    if not state then return end
    local you = Standing.playerId(model)
    for _, told in ipairs(state.told or {}) do
        local text = OVER[told.kind] and OVER[told.kind][told.how]
        if told.how == "broken" and told.by ~= told.realm then
            text = "You broke your word. Every leader hears of it"
        end
        if text then
            notice:notify("accord", told.how == "broken" and "WORD BROKEN" or "OVER", nameOf(model, told.realm), text)
        end
    end
    if #(state.told or {}) > 0 then require("Modules.Map.Screens.RealmsPage").refresh() end
    state.told = {}
    for _, accord in ipairs(Accords.list(model, you)) do
        local left = Accords.left(model, accord) * 3600
        -- A trade right that goes on by itself is no news.
        local ends = accord.kind == "truce" or accord.notice or accord.renew[you] == false
        if ends and not accord.warned and left <= Config.warnS then
            accord.warned = true
            notice:notify("accord", "ENDS SOON", nameOf(model, Accords.other(accord, you)),
                string.format("%s: %s left", Accords.KINDS[accord.kind].name, Told.left(left)))
        end
    end
    for _, offer in ipairs(state.offers) do
        if not offer.heard then
            offer.heard = Accords.now(model)
            notice:notify("offer", "OFFER", nameOf(model, offer.from), string.format("%s. Open for %s",
                Accords.KINDS[offer.deal.terms[1].kind].name,
                Told.left((offer.till - Accords.now(model)) / Accords.PLAY * 3600)))
        end
    end
end

---Puts what agreements there are into force in the system the player is in, and tells the player what changed.
function Diplomacy.sync()
    local model = Diplomacy.model()
    if not model then return end
    holdFire(model)
    followWars(model)
    tellPlayer(model)
end

---The player's side destroyed a ship of a realm, or was seen attacking it: that breaks a truce they have, at the next
---look (`DiplomacySystem`), not in the middle of the law's own work.
---@param realm integer|nil
function Diplomacy.attacked(realm)
    local model = Diplomacy.model()
    if not realm or not model or not model.truces or Diplomacy.breaking[realm] then return end
    local truce = Accords.find(model, Standing.playerId(model), realm, "truce")
    if not truce then return end
    Diplomacy.breaking[realm] = true
    Diplomacy.queue[#Diplomacy.queue + 1] = function(history)
        Diplomacy.breaking[realm] = nil
        local you = Standing.playerId(history)
        if Accords.find(history, you, realm, "truce") == truce then Accords.breakWord(history, truce, you) end
    end
end

---Goods promised: brought in time they are remembered well. What is not there in time is paid for instead; calling the
---haulers off breaks the word.
function Diplomacy.watchOwed()
    local model = Diplomacy.model()
    if not model or #Diplomacy.owed == 0 then return end
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local you, now = Standing.playerId(model), clock()
    for i = #Diplomacy.owed, 1, -1 do
        local owed = Diplomacy.owed[i]
        local project = Registry:alive(owed.project)
        local data = ProjectManager:dataOf(project)
        local status = data and data.status
        if owed.came >= owed.n - 0.5 or status == "done" then
            table.remove(Diplomacy.owed, i)
            if data and data:isOpen() then ProjectManager:finish(project, "done") end
            Accords.remember(model, owed.realm, you, "gaveGoods", 0.3, { good = owed.good })
            playerFaction():notify("accord", "DELIVERED", nameOf(model, owed.realm),
                string.format("The %s has come in", Told.good(owed.good)))
        elseif status == "cancelled" then
            table.remove(Diplomacy.owed, i)
            for _, accord in ipairs(Accords.list(model, you, owed.realm)) do
                for _, id in ipairs(owed.accords) do
                    if accord.id == id then Diplomacy.leave(accord, true) end
                end
            end
        elseif not data or not data:isOpen() or now > owed.till then
            table.remove(Diplomacy.owed, i)
            if data and data:isOpen() then ProjectManager:finish(project, "failed") end
            local rest = math.floor(owed.freight * math.max(0, 1 - owed.came / owed.n))
            pay(owed.realm, math.min(rest, math.floor(playerManager():credits())))
            playerFaction():notify("accord", "LATE", nameOf(model, owed.realm),
                string.format("Not all the %s came in time. You paid for the rest", Told.good(owed.good)))
        end
    end
end

---The game is in another system: who is there, and whose guns to hold, is looked at again.
function Diplomacy.enter()
    Diplomacy.wars, Diplomacy.held = {}, nil
end

---Forgets the running game (another starts).
function Diplomacy.clear()
    Diplomacy.owed, Diplomacy.wars, Diplomacy.knownWars, Diplomacy.held = {}, {}, {}, nil
    Diplomacy.queue, Diplomacy.breaking = {}, {}
    FactionManager:setPeace({}, "truce")
end

---What the player has with a realm, in a few words: "Trade rights · 6 h".
RealmFacts.agreement = function(model, id)
    local list = Accords.list(model, Standing.playerId(model), id)
    if #list == 0 then return nil end
    local words, least = {}, math.huge
    for i, accord in ipairs(list) do
        words[i] = Accords.KINDS[accord.kind].name
        least = math.min(least, Accords.left(model, accord))
    end
    return string.format("%s · %s", table.concat(words, ", "), Told.left(least * 3600))
end

return Diplomacy
