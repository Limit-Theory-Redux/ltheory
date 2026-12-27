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
local LiveMarket = require("Shared.Strategy.LiveMarket")

-- Design: doc/script/diplomacy.md ("In the running game")

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function playerManager() return require("Modules.Player.Managers.PlayerManager") end
local function playerFaction() return require("Modules.Player.Managers.PlayerFaction") end
local function law() return require("Modules.Factions.Systems.LawSystem") end
local function clock() return require("Modules.Economy.Systems.MarketplaceSystem"):now() end

---The player's side of diplomacy, and what agreements do in the running game: how a deal reaches a leader, what the
---player pays and is paid, truces as held fire, trade rights as the home tax, and goods promised as projects. What a
---leader says is the history's (`Weigh`), which answers everyone alike.
---@class Diplomacy
local Diplomacy = {
    ---@type { project: integer, realm: integer, good: integer, n: number, accords: integer[], till: number }[]
    owed = {},
    ---@type table<integer, boolean> The realms the player's faction was at war with in the history when last looked at
    wars = {},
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

-- What is only promised to somebody's face, by the leader or an envoy.
local FACE = { stand = true, protect = true, swear = true }

---How a deal would reach a realm's leader now: over the radio (a truce, or with someone of the realm in the
---system), in person (docked where the leader lives), or with an envoy.
---@param model CivModel
---@param realm integer
---@param deal DiploDeal|nil
---@return "radio"|"docked"|"envoy" way
function Diplomacy.way(model, realm, deal)
    local history = live()
    local entry = history.liveOf[realm]
    local here = entry ~= nil and #entry.stations > 0
    if here and RealmFacts.seat(model, realm) == history.system then
        local station = require("Modules.Player.Systems.PlayerDockingSystem"):station()
        local faction = station and FactionManager:factionOf(station)
        if faction and faction.id == entry.entity.id then return "docked" end
    end
    local face, truce = false, deal ~= nil and #deal.terms > 0
    for _, term in ipairs(deal and deal.terms or {}) do
        face = face or FACE[term.kind] == true
        truce = truce and term.kind == "truce"
    end
    if truce or here and not face then return "radio" end
    return "envoy"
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

---What bringing goods costs the player, in credits: what they are worth and a haulers' share.
---@param itemId integer
---@param n number
---@return integer
function Diplomacy.costOf(itemId, n)
    return math.ceil(require("Shared.Economy.StartPrices"):of(itemId) * n * 1.25)
end

---Why the player can't give what a deal says, or nil.
---@param deal DiploDeal
---@return string|nil
function Diplomacy.whyNot(deal)
    local you = deal.from == Standing.playerId(Diplomacy.model()) and deal.give or deal.take
    local realm = deal.give == you and deal.to or deal.from
    local cost = you.credits or 0
    if you.good and (you.n or 0) > 0 then
        local station, item = Diplomacy.bringTo(realm, you.good)
        if not station then return "no station of theirs here takes " .. Told.good(you.good) end
        cost = cost + Diplomacy.costOf(item, you.n)
    end
    if cost > playerManager():credits() then return "you do not have the credits" end
    return nil
end

---The project that brings promised goods.
local function promise(model, realm, gift, accords)
    local station, item = Diplomacy.bringTo(realm, gift.good)
    if not station then return end
    local Inventory = require("Modules.Inventory.Managers.InventoryManager")
    local stock = Inventory:count(station:get(Economy.Inventory), item)
    local till = clock() + Config.bringS
    local project = require("Modules.Player.Managers.PlayerContracts"):create({ kind = "Supply",
        budget = Diplomacy.costOf(item, gift.n),
        target = { station = station.id, item = item, quantity = math.ceil(stock + gift.n) },
        failIf = { "Any", { "Gone", entity = station.id }, { "After", time = till } } })
    if not project then return end
    local ids = {}
    for i, accord in ipairs(accords) do ids[i] = accord.id end
    Diplomacy.owed[#Diplomacy.owed + 1] = { project = project.id, realm = realm, good = gift.good, n = gift.n,
        accords = ids, till = till }
end

---Money between the player and a realm: its leader's account when they are here, else it is out of the system.
local function pay(realm, amount)
    local player, entry = playerManager():getPlayer(), live().liveOf[realm]
    if not player or amount == 0 then return end
    local leader = entry and entry.leader
    if amount > 0 then
        if leader and AccountManager:payUpTo(player, leader, amount, "diplomacy") > 0 then return end
        AccountManager:withdraw(AccountManager:accountOf(player), amount, "diplomacy")
    else
        AccountManager:deposit(AccountManager:accountOf(player), -amount, "diplomacy")
    end
end

-- Deals -----------------------------------------------------------------------------------------------

---A deal both sides agreed to, one of them the player, comes into force.
---@param model CivModel
---@param deal DiploDeal
---@return DiploAccord[]
function Diplomacy.sign(model, deal)
    local you = Standing.playerId(model)
    local mine, realm = deal.from == you, deal.from == you and deal.to or deal.from
    local give, take = mine and deal.give or deal.take, mine and deal.take or deal.give
    pay(realm, (give.credits or 0) - (take.credits or 0))
    -- Goods are remembered once they are there (`watchOwed`).
    local signed = Weigh.copy(deal)
    local promised = mine and signed.give or signed.take
    local gift = promised.good and { good = promised.good, n = promised.n }
    promised.good, promised.n = nil, nil
    local accords = Accords.sign(model, signed)
    if gift then promise(model, realm, gift, accords) end
    Diplomacy.sync()
    local names = {}
    for i, term in ipairs(deal.terms) do names[i] = Accords.KINDS[term.kind].name end
    playerFaction():notify("accord", "SIGNED", Told.bare(model.factions[realm].name),
        #names > 0 and table.concat(names, ", ") or "They thank you")
    require("Modules.Map.Screens.RealmsPage").refresh()
    return accords
end

---The player offers a deal to a leader who can be reached now. It is weighed again, as the world is now.
---@param deal DiploDeal
---@return boolean signed, string|nil why
function Diplomacy.offer(deal)
    local model = Diplomacy.update()
    if not model then return false, "there is no one to talk to" end
    local why = Diplomacy.whyNot(deal)
    if why then return false, why end
    if not Weigh.signs(model, deal, deal.to) then return false, "they would not sign" end
    if Diplomacy.way(model, deal.to, deal) == "envoy" then return false, "someone has to go there" end
    Diplomacy.sign(model, deal)
    return true
end

---The player gives notice of an agreement, or breaks it now.
---@param accord DiploAccord
---@param now boolean|nil Without notice
function Diplomacy.leave(accord, now)
    local model = Diplomacy.model()
    if not model then return end
    local you = Standing.playerId(model)
    if now then Accords.breakWord(model, accord, you) else Accords.giveNotice(model, accord, you) end
    Diplomacy.sync()
    require("Modules.Map.Screens.RealmsPage").refresh()
end

-- What agreements do ----------------------------------------------------------------------------------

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
            if war then
                playerFaction():notify("war", "WAR", Told.bare(entry.entity:get(Factions.Faction):getName()),
                    "They are at war with you")
            end
        end
        Diplomacy.wars[id] = war or nil
    end
    local settled = model.accords and model.accords.settled
    for id in pairs(settled or {}) do
        law():forgive("player", id, "settled")
        local entry = live().liveOf[id]
        if own and entry and Registry:hasEntity(entry.entity) then
            FactionManager:setBaseline(own, entry.entity, 0)
            FactionManager:setRelation(own, entry.entity, math.max(0, FactionManager:relation(own, entry.entity)))
        end
        playerFaction():notify("accord", "PEACE", Told.bare(model.factions[id].name), "The quarrel is over")
        settled[id] = nil
    end
end

---Puts what agreements there are into force in the system the player is in.
function Diplomacy.sync()
    local model = Diplomacy.model()
    if not model then return end
    holdFire(model)
    followWars(model)
end

---Goods promised: brought in time they are remembered well; not brought, the word is broken.
function Diplomacy.watchOwed()
    local model = Diplomacy.model()
    if not model then return end
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local you, now = Standing.playerId(model), clock()
    for i = #Diplomacy.owed, 1, -1 do
        local owed = Diplomacy.owed[i]
        local data = ProjectManager:dataOf(Registry:alive(owed.project))
        local done = data and data.status == "done"
        local lost = not done and (data and not data:isOpen() or not data and now > owed.till)
        if done then
            Accords.remember(model, owed.realm, you, "gaveGoods", 0.3, { good = owed.good })
        elseif lost then
            local broke = false
            for _, id in ipairs(owed.accords) do
                for _, accord in ipairs(Accords.list(model, you, owed.realm)) do
                    if accord.id == id then
                        Accords.breakWord(model, accord, you)
                        broke = true
                    end
                end
            end
            if broke then
                playerFaction():notify("accord", "WORD BROKEN", Told.bare(model.factions[owed.realm].name),
                    string.format("The %s did not come in time. Everyone hears of it", Told.good(owed.good)))
            end
        end
        if done or lost then table.remove(Diplomacy.owed, i) end
    end
end

---Forgets the running game (another starts).
function Diplomacy.clear()
    Diplomacy.owed, Diplomacy.wars, Diplomacy.held = {}, {}, nil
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
