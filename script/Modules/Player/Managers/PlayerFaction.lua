local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md (player faction)

---The player's own faction. The player charters it at the station they are docked at (`charter`), for
---`charterFee` paid to the station: a faction of the player's kind (`Enums.FactionType.Player`), the
---player its member, so their ships and stations are its own.
---
---Chartered in space another faction governs (`TerritoryManager`), it swears to the governor, as a
---sub-faction of the history does (`AllegianceComponent`, loyalty `startLoyalty`):
--- - its traders pay the realm's markets the domestic tax (`FactionManager:sameRealm`);
--- - every `levyPeriodS` it pays the liege its levy (`TerritoryManager:levyOf`) of what the player
---   earned in that time;
--- - the liege takes the side of its sub-factions: whoever hits them, it turns against too
---   (`FactionSystem`).
---
---It may declare its independence (`declareIndependence`), by the history's rule: a faction at least
---`warRatio` of its liege's strength here (ships) goes to war with it, a weaker one splits coldly.
---
---What happens to it is told the player in notices (`nextNotice`, drawn as cards with the missions'):
---the charter, its independence, each levy paid, and each war its liege enters (taking its side when
---the enemy is one of the player's).
---
---In another system its liege is the live faction of the same name, when it holds stations there
---(`rebind`, looked at with the liege's wars); where it holds none, the faction is sworn by name only
---and pays no levy.
---
---Saved with the game (`Modules/Player/Save`).
---@class PlayerFaction
local PlayerFaction = Class("PlayerFaction", function(self)
    self.charterFee = 50000
    self.startLoyalty = 0.7
    self.levyPeriodS = 300
    self.warRatio = 0.5
    self.defaultName = "Free Company"
    -- How often (economy seconds) the liege's wars are looked at.
    self.watchPeriodS = 2
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end)

---Forgets the faction (the game ended).
function PlayerFaction:clear()
    ---@type integer|nil The faction entity
    self.faction = nil
    -- The player's balance when the last levy was paid, and when the next is due (economy seconds).
    self.lastBalance = nil
    self.nextLevyAt = nil
    -- The levies paid: the last one and in all.
    self.lastLevy, self.levyPaid = 0, 0
    -- The notices not shown yet, and the liege's enemies when last looked at (faction id -> true).
    self.notices = {}
    self.liegeEnemies = nil
    self.nextWatchAt = nil
end

---@class PlayerFactionNotice
---@field kind string "charter", "independence", "levy", "war", "wanted" or "hail"
---@field eyebrow string
---@field title string
---@field text string

---Queues a notice for the player.
---@param kind string
---@param eyebrow string
---@param title string
---@param text string|nil
function PlayerFaction:notify(kind, eyebrow, title, text)
    self.notices[#self.notices + 1] = { kind = kind, eyebrow = eyebrow, title = title, text = text or "" }
    if #self.notices > 8 then table.remove(self.notices, 1) end
end

-- Notices about the person the player is or what they did, rather than about what they own or what is going on.
local PERSONAL = { wanted = true, hunters = true, refusal = true, bounty = true, contract = true, trap = true }

---Drops the notices not shown yet that were for the person who died: the player is someone else now. Those about their
---ships and their faction stay, unless this one `inheritsNothing`.
---@param inheritsNothing boolean
function PlayerFaction:dropNotices(inheritsNothing)
    local kept = {}
    for _, notice in ipairs(self.notices) do
        if not inheritsNothing and not PERSONAL[notice.kind] then kept[#kept + 1] = notice end
    end
    self.notices = kept
end

---The oldest notice not shown yet, taken off the queue; nil when there is none.
---@return PlayerFactionNotice|nil
function PlayerFaction:nextNotice()
    return table.remove(self.notices, 1)
end

---@param faction Entity
---@return string
local function nameOf(faction)
    return (faction:get(Factions.Faction):getName():gsub("^the ", ""))
end

---@return Entity|nil faction The player's faction
function PlayerFaction:get()
    return Registry:alive(self.faction)
end

---How a faction stands to the player (by their faction, when they have one, and the realm they serve).
---@param faction Entity
---@return "own"|"liege"|"hostile"|"friendly"|"neutral"
function PlayerFaction:stanceOf(faction)
    local own = self:get()
    if own and faction == own then return "own" end
    if own and FactionManager:liegeOf(own) == faction then return "liege" end
    local served = FactionManager:served()
    if FactionManager:isHostile(own or served, faction) then return "hostile" end
    if served and served.id == faction.id then return "friendly" end
    if own and FactionManager:relation(own, faction) > 0.3 then return "friendly" end
    return "neutral"
end

---Why the player can't charter a faction at `station` now, or nil when they can.
---@param station Entity|nil
---@return string|nil reason
function PlayerFaction:whyNot(station)
    local player = PlayerManager:getPlayer()
    if not player then return "no player" end
    if self:get() then return "you have a faction" end
    if not station or not FactionManager:factionOf(station) then return "no station to charter at" end
    if AccountManager:balanceOf(player) < self.charterFee then return "not enough credits" end
    return nil
end

---Swears the player's faction to a realm: its liege from now on.
---@param realm Entity
function PlayerFaction:swear(realm)
    local faction = self:get()
    if not faction then return end
    faction:add(Factions.Allegiance(realm.id, realm:get(Factions.Faction):getName(), self.startLoyalty))
    local d = 0.8 * self.startLoyalty
    FactionManager:setBaseline(faction, realm, d)
    FactionManager:setRelation(faction, realm, d)
    self.liegeEnemies = nil
end

---Charters the player's faction at `station`, named `name`. In space another faction governs, at peace
---with the player, it swears to the governor; in a realm's service, to that realm. Returns the faction, or nil and
---why not.
---@param station Entity
---@param name string|nil
---@return Entity|nil faction, string|nil reason
function PlayerFaction:charter(station, name)
    local why = self:whyNot(station)
    if why then return nil, why end
    local player = PlayerManager:getPlayer()
    if AccountManager:payUpTo(player, station, self.charterFee, "charter") < self.charterFee then
        return nil, "the fee could not be paid"
    end
    local faction = FactionManager:create({ type = Enums.FactionType.Player,
        name = name or self.defaultName })
    local membership = player:get(Factions.FactionMembership)
    if membership then membership:setFaction(faction.id) else player:add(Factions.FactionMembership(faction.id)) end
    self.faction = faction.id
    -- Every ship and station the player owns fights for the faction's team now.
    FactionManager:enlistAll(player)
    local governor = FactionManager:served() or TerritoryManager:governorOf(station)
    if governor and governor ~= faction and not FactionManager:isHostile(faction, governor) then
        self:swear(governor)
    end
    if FactionManager.service then require("Modules.Player.Managers.PlayerCommission"):bind() end
    self.lastBalance = AccountManager:balanceOf(player)
    self.nextLevyAt = MarketplaceSystem:now() + self.levyPeriodS
    Log.Info("[PlayerFaction] chartered %s%s", faction:get(Factions.Faction):getName(),
        FactionManager:liegeOf(faction) and " sworn to its governor" or "")
    local liege = FactionManager:liegeOf(faction)
    self:notify("charter", "FACTION CHARTERED", nameOf(faction), liege
        and string.format("Sworn to %s, who governs here", nameOf(liege)) or "Sworn to no one")
    self.liegeEnemies = nil
    return faction
end

---The player's liege, when sworn to one here.
---@return Entity|nil
function PlayerFaction:liege()
    return FactionManager:liegeOf(self:get())
end

---A faction's ships in the scene: the spawner's agents of it, and the player's own ship.
---@param faction Entity
---@return integer
local function shipsOf(faction)
    local n = 0
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        if Registry:hasEntity(entry.entity) and FactionManager:factionOf(entry.entity) == faction then n = n + 1 end
    end
    local ship = PlayerManager:getShip()
    if ship and FactionManager:factionOf(ship) == faction then n = n + 1 end
    return n
end

---Declares the player's faction independent of its liege: at war with it when the player has at least
---`warRatio` of its ships here, else a cold split. Returns whether it is at war, or nil and why not.
---@return boolean|nil war, string|nil reason
function PlayerFaction:declareIndependence()
    local faction = self:get()
    local liege = self:liege()
    if not faction or not liege then return nil, "sworn to no one" end
    local war = self:independenceOutlook()
    -- One who serves the liege breaks with it as an officer too.
    local PlayerCommission = require("Modules.Player.Managers.PlayerCommission")
    if PlayerCommission:servesUnder(liege) then PlayerCommission:breakAway() end
    faction:remove(Factions.Allegiance)
    local d, baseline = -0.1, -0.1
    if war then d, baseline = -0.8, -0.6 end
    FactionManager:setBaseline(faction, liege, baseline)
    FactionManager:setRelation(faction, liege, d)
    Log.Info("[PlayerFaction] %s declares its independence of %s%s", faction:get(Factions.Faction):getName(),
        liege:get(Factions.Faction):getName(), war and ", at war" or "")
    self:notify("independence", "INDEPENDENCE", nameOf(faction), war
        and string.format("At war with %s, its liege no more", nameOf(liege))
        or string.format("%s lets you go", nameOf(liege)))
    self.liegeEnemies = nil
    return war
end

---Pays the liege its levy of what the player earned since the last.
---@param now number
function PlayerFaction:payLevy(now)
    local player = PlayerManager:getPlayer()
    local liege = self:liege()
    self.nextLevyAt = now + self.levyPeriodS
    if not player then return 0 end
    local balance = AccountManager:balanceOf(player)
    local earned = balance - (self.lastBalance or balance)
    local paid = 0
    if liege and earned > 0 and not FactionManager:isHostile(self:get(), liege) then
        paid = AccountManager:payUpTo(player, liege, earned * TerritoryManager:levyOf(liege), "levy")
    end
    self.lastBalance = AccountManager:balanceOf(player)
    self.lastLevy, self.levyPaid = paid, self.levyPaid + paid
    if paid >= 1 then
        self:notify("levy", "LEVY PAID", string.format("%s cr", tostring(math.floor(paid))),
            string.format("To %s, its share of what you earned", nameOf(liege)))
    end
    return paid
end

---What declaring independence would bring now: war (the faction has at least `warRatio` of its
---liege's ships here) or a cold split; nil when sworn to no one.
---@return boolean|nil war, integer ships, integer liegeShips
function PlayerFaction:independenceOutlook()
    local faction, liege = self:get(), self:liege()
    if not faction or not liege then return nil, 0, 0 end
    local own, theirs = shipsOf(faction), shipsOf(liege)
    return own >= self.warRatio * math.max(1, theirs), own, theirs
end

---Binds the allegiance to the liege's live faction here when its own is gone (after a jump, its liege
---is the faction of the same name in this system), starting from the disposition its loyalty gives.
---Returns the liege bound, or nil.
---@return Entity|nil
function PlayerFaction:rebind()
    local faction = self:get()
    local allegiance = faction and faction:get(Factions.Allegiance)
    if not allegiance then return nil end
    local name = allegiance:getLiegeName()
    -- Its own still, by its name (an id of a system left behind may be another faction's now).
    local current = FactionManager:liegeOf(faction)
    if current and current:get(Factions.Faction):getName() == name then return nil end
    allegiance:setLiege(nil)
    for _, other in ipairs(FactionManager:all()) do
        if other ~= faction and other:get(Factions.Faction):getName() == name then
            allegiance:setLiege(other.id)
            local d = 0.8 * allegiance:getLoyalty()
            FactionManager:setBaseline(faction, other, d)
            FactionManager:setRelation(faction, other, d)
            self.liegeEnemies = nil
            return other
        end
    end
    return nil
end

---Looks at the liege's enemies: a war it entered since the last look is told the player, as taking
---their side when the enemy is the player's too.
function PlayerFaction:watchLiege()
    self:rebind()
    local faction, liege = self:get(), self:liege()
    if not faction or not liege then
        self.liegeEnemies = nil
        return
    end
    local enemies = {}
    for _, other in ipairs(FactionManager:all()) do
        if other ~= liege and other ~= faction and FactionManager:isHostile(liege, other)
            and not FactionManager:isMarauders(other) then
            enemies[other.id] = other
        end
    end
    local known = self.liegeEnemies
    self.liegeEnemies = {}
    for id, other in pairs(enemies) do
        self.liegeEnemies[id] = true
        if known and not known[id] then
            if FactionManager:isHostile(faction, other) then
                self:notify("war", "YOUR LIEGE", nameOf(liege),
                    string.format("Takes your side against %s", nameOf(other)))
            else
                self:notify("war", "YOUR LIEGE", nameOf(liege), string.format("At war with %s", nameOf(other)))
            end
        end
    end
end

---@param e EventData
function PlayerFaction:onPostSim(e)
    if not self.faction or not self.nextLevyAt then return end
    local now = MarketplaceSystem:now()
    if now >= self.nextLevyAt then self:payLevy(now) end
    if now >= (self.nextWatchAt or 0) then
        self.nextWatchAt = now + self.watchPeriodS
        self:watchLiege()
    end
end

return PlayerFaction()
