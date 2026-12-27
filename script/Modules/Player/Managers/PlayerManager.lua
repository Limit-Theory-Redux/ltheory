local Registry = require("Core.ECS.Registry")
local CoreEntities = require("Modules.Core.Entities")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local NameComponent = require("Modules.Core.Components.NameComponent")
local People = require("Modules.People.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local SimRandom = require("Shared.Helpers.SimRandom")

-- What the ship flown is called wherever a player reads its name.
local FLOWN_LABEL = "You"

-- Design: doc/script/player.md

---The human player in the economy: a player entity with an account (`Config.game.player`), who owns
---the ship they fly, its hold their cargo. Projects, contracts and markets take the player as any
---other owner: a project the player sets is owned by the player entity, and what their ship earns is
---paid into the player's account through the ship's ownership. The player is independent (no
---faction), so only marauders are hostile to them, and in a realm's service its enemies (`Commissions`). They are
---a person as any other (`PersonComponent`, `CareerComponent`): the player entity stays the game's owner of
---everything, and who it is changes when the player dies and goes on as someone else (`become`, `Succession`).
---@class PlayerManager
local PlayerManager = Class("PlayerManager", function(self)
    ---@type Entity|nil
    self.player = nil
    ---@type Entity|nil
    self.ship = nil
end)

---The ship flown is labelled so, and the one left is called by its own name again.
---@param old Entity|nil
---@param new Entity|nil
local function relabel(old, new)
    local name = old and Registry:hasEntity(old) and old:get(NameComponent)
    if name then name:setLabel(nil) end
    name = new and new:get(NameComponent)
    if name then name:setLabel(FLOWN_LABEL) end
end

---Makes the player for a new game and gives them the ship: the ship is owned by the player, and its
---hold is `holdCapacity`. A player made before is destroyed first.
---@param ship Entity The ship the player flies
---@param spec { name: string|nil, credits: number|nil, holdCapacity: number|nil }|nil `Config.game.player` by default
---@return Entity player
function PlayerManager:begin(ship, spec)
    self:clear()
    local config = Config.game.player
    spec = spec or {}
    local player = CoreEntities.Player(spec.name or config.name, true)
    player:get(Economy.PlayerBankAccount):setAccountBalance(spec.credits or config.startCredits)
    self.player = player
    self:become(PlayerManager.named(spec.name or config.name))
    self:setShip(ship, spec.holdCapacity)
    return player
end

---What the player has done so far, as for any person (`CareerComponent`): their experience, and the trust of the
---realm they serve. A player of a save without one starts it here.
---@return CareerComponent|nil
function PlayerManager:career()
    local player = self:getPlayer()
    if not player then return nil end
    return player:get(People.Career) or player:add(People.Career())
end

---Who a name as typed is: the last word is the family's when there are several.
---@param name string
---@return { given: string, family: string }
function PlayerManager.named(name)
    local given, family = name:match("^(.-)%s+(%S+)$")
    return { given = given or name, family = family or "" }
end

---Makes the player who `who` says (`PeopleManager:embody`), under that name.
---@param who { given: string, family: string|nil, born: number|nil, home: integer|nil, traits: table<string, number>|nil }
---@return PersonComponent|nil person Nil without a player
function PlayerManager:become(who)
    local player = self:getPlayer()
    if not player then return nil end
    local person = PeopleManager:embody(player, who)
    player:get(NameComponent):setName(person:getFullName())
    return person
end

---The person the player is, or nil without a player.
---@return PersonComponent|nil
function PlayerManager:person()
    local player = self:getPlayer()
    return player and player:get(People.Person) or nil
end

---A new game's player comes from the system it starts in, and is named as its people are unless `name` is given.
---Without a history no system has people of its own: they keep the name they have.
---@param systemId integer|nil
---@param name string|nil
function PlayerManager:beginLife(systemId, name)
    local rng = SimRandom.get("PlayerLives")
    local who
    if name then
        who = PlayerManager.named(name)
    elseif not require("Modules.History").Genesis.last then
        return
    else
        local given, family = PeopleManager:nameIn(systemId, rng)
        who = { given = given, family = family }
    end
    who.home, who.born = systemId, PeopleManager:bornFor(rng)
    self:become(who)
end

---Gives the player a ship (a new one after a swap): the player owns it, and it has a hold, its own
---size. A ship with none yet gets a new player's (`Config.game.player.holdCapacity`).
---@param ship Entity
---@param holdCapacity number|nil The hold's size, instead of the ship's own
function PlayerManager:setShip(ship, holdCapacity)
    local old = self.ship
    self.ship = ship
    relabel(old, ship)
    if not self.player or not ship then return end
    -- The player's ships under standing "escort" orders escort the ship the player flies now.
    if old and old ~= ship then
        for _, agent in Registry:view(Economy.EconomyAgent) do
            if agent.escortWardId == old.id then agent.escortWardId = ship.id end
        end
    end
    local ownership = ship:get(Economy.Ownership)
    if ownership then ownership:setOwner(self.player.id) else ship:add(Economy.Ownership(self.player.id)) end
    -- A target by its team (`FactionManager:teamOf`): the ship the independent player flies is one only
    -- to those hunting them; the one they left flies with their fleet.
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    FactionManager:enlist(ship)
    if old and old ~= ship and Registry:hasEntity(old) then FactionManager:enlist(old) end
    local inventory = ship:get(Economy.Inventory) or ship:add(Economy.Inventory())
    if holdCapacity or not inventory:getCapacity() then
        inventory:setCapacity(holdCapacity or Config.game.player.holdCapacity)
    end
end

---Forgets the player (the game ended); the player entity is destroyed, and its warehouses with it.
function PlayerManager:clear()
    if self.player and Registry:hasEntity(self.player) then
        Registry:destroyEntity(self.player, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    relabel(self.ship, nil)
    self.player, self.ship = nil, nil
    require("Modules.Player.Managers.PlayerShipSwap"):clear()
    require("Modules.Player.Managers.Succession"):clear()
end

---@return Entity|nil
function PlayerManager:getPlayer()
    return self.player and Registry:hasEntity(self.player) and self.player or nil
end

---@return Entity|nil
function PlayerManager:getShip()
    return self.ship and Registry:hasEntity(self.ship) and self.ship or nil
end

---@return number
function PlayerManager:credits()
    return AccountManager:balanceOf(self:getPlayer())
end

---What the ship carries: `{ itemId = count }`, and the hold's room by mass.
---@return table<integer, integer> cargo, number usedMass, number capacity
function PlayerManager:cargo()
    local ship = self:getShip()
    local inventory = ship and ship:get(Economy.Inventory)
    if not inventory then return {}, 0, 0 end
    local cargo = {}
    for itemId in pairs(inventory:getInventory()) do
        local count = InventoryManager:count(inventory, itemId)
        if count > 0 then cargo[itemId] = count end
    end
    return cargo, InventoryManager:getMass(inventory), inventory:getCapacity()
end

return PlayerManager()
