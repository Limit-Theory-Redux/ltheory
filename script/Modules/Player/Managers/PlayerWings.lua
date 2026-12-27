local bit = require("bit")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local CommandList = require("Modules.Player.Managers.CommandList")
local EntityName = require("Shared.Helpers.EntityName")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

-- Design: doc/script/player.md ("Wings")

---The player's wings: their fleet groups 0 to 9 (`PlayerFleet`) with a name. The digits and Ctrl+digit work on
---the same groups, so a group made with them is a wing too, called by its number until it is named. A wing the
---player made stays when its last ship leaves; one that was never named or made here goes with its ships.
---
---A ship may be in several wings, as in several groups. Its first one (1 to 9, then 0) is the one lists show it in.
---@class PlayerWings
---@field made table<integer, { name: string|nil }> The wings the player made or named, by number
local PlayerWings = Class("PlayerWings", function(self)
    self.made = {}
end)

-- The wings' numbers in the order of their keys.
PlayerWings.ORDER = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 0 }
-- The most characters a wing's name has.
PlayerWings.NAME_LENGTH = 24

---@class PlayerWing
---@field n integer Its number, 0 to 9
---@field name string
---@field ships Entity[] Its ships in the system
---@field first Entity[] Those of them that are in no wing before it

---Forgets every wing (another game).
function PlayerWings:clear()
    self.made = {}
end

---What wing `n` is called: its name, or its number.
---@param n integer
---@return string
function PlayerWings:nameOf(n)
    local wing = self.made[n]
    return wing and wing.name or string.format("Wing %d", n)
end

---The name the player or the game gave wing `n`, or nil.
---@param n integer
---@return string|nil
function PlayerWings:ownName(n)
    local wing = self.made[n]
    return wing and wing.name
end

---The player's wings, in their keys' order.
---@param ships Entity[]|nil The player's ships in the system, when the caller has them
---@return PlayerWing[]
function PlayerWings:list(ships)
    local by = {}
    for n in pairs(self.made) do by[n] = { n = n, ships = {}, first = {} } end
    for _, ship in ipairs(ships or PlayerFleet:ownShips()) do
        for i, n in ipairs(PlayerFleet:groupsOf(ship)) do
            local wing = by[n] or { n = n, ships = {}, first = {} }
            by[n] = wing
            wing.ships[#wing.ships + 1] = ship
            if i == 1 then wing.first[#wing.first + 1] = ship end
        end
    end
    local out = {}
    for _, n in ipairs(self.ORDER) do
        if by[n] then
            by[n].name = self:nameOf(n)
            out[#out + 1] = by[n]
        end
    end
    return out
end

---Whether there is a wing `n`: it was made, or a ship here or in another system is in it.
---@param n integer
---@return boolean
function PlayerWings:exists(n)
    if self.made[n] or #PlayerFleet:group(n) > 0 then return true end
    local found = false
    require("Modules.Player.Managers.FarAssets"):eachGroupMask(function(mask)
        found = found or bit.band(mask, bit.lshift(1, n)) ~= 0
        return mask
    end)
    return found
end

---The next free number, or nil with all ten in use.
---@return integer|nil
function PlayerWings:free()
    for _, n in ipairs(self.ORDER) do
        if not self:exists(n) then return n end
    end
    return nil
end

---A name for a wing of these ships, by what they are: one no other wing has.
---@param ships Entity[]
---@param n integer Its number
---@return string
function PlayerWings:propose(ships, n)
    local armed, miners, total = 0, 0, 0
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local wanted = {}
    for _, ship in ipairs(ships) do wanted[ship.id] = true end
    for _, entry in ipairs(spawner:getAgents()) do
        if wanted[entry.entity.id] then
            local kind = ShipKinds[entry.kind] or {}
            total = total + 1
            if kind.miningLaser then miners = miners + 1 elseif kind.armed then armed = armed + 1 end
        end
    end
    local name = total > 0 and (armed == total and "Strike wing" or miners == total and "Miners"
        or armed + miners == 0 and "Haulers") or nil
    if not name then return string.format("Wing %d", n) end
    local taken = {}
    for _, wing in pairs(self.made) do taken[wing.name or ""] = true end
    if not taken[name] then return name end
    for i = 2, PlayerFleet.GROUPS + 1 do
        local numbered = string.format("%s %d", name, i)
        if not taken[numbered] then return numbered end
    end
    return string.format("Wing %d", n)
end

---Puts ships in wing `n`, or in none with nil. A ship leaves the wings it was in, unless `keep`.
---@param ships Entity[]
---@param n integer|nil
---@param keep boolean|nil
---@return integer count How many ships of the player's were moved
function PlayerWings:move(ships, n, keep)
    local count = 0
    for _, ship in ipairs(ships) do
        if PlayerFleet:commands(ship) then
            if not keep then
                for _, was in ipairs(PlayerFleet:groupsOf(ship)) do
                    if was ~= n then PlayerFleet:setInGroup(ship, was, false) end
                end
            end
            if n then PlayerFleet:setInGroup(ship, n, true) end
            count = count + 1
        end
    end
    CommandList.changed = true
    return count
end

---Makes a wing of these ships (none: an empty one) under the next free number, with a proposed name.
---@param ships Entity[]
---@param keep boolean|nil The ships stay in their other wings
---@return integer|nil n Nil when all ten numbers are in use
function PlayerWings:create(ships, keep)
    local n = self:free()
    if not n then return nil end
    self.made[n] = { name = self:propose(ships, n) }
    self:move(ships, n, keep)
    CommandList.changed = true
    return n
end

---Names wing `n` by what the player typed; false when nothing is left of it (`EntityName.clean`).
---@param n integer
---@param text string
---@return boolean
function PlayerWings:rename(n, text)
    local name = EntityName.clean(text, self.NAME_LENGTH)
    if not name then return false end
    self.made[n] = self.made[n] or {}
    self.made[n].name = name
    CommandList.changed = true
    return true
end

---Turns the bits of the groups of every ship of the player's, here and in the other systems, by `change`.
---@param change fun(mask: integer): integer
local function eachMask(change)
    local groups = require("Modules.Player.Components").FleetGroup
    for _, ship in ipairs(PlayerFleet:ownShips()) do
        local cmp = ship:get(groups)
        if cmp then cmp.mask = change(cmp.mask) end
    end
    require("Modules.Player.Managers.FarAssets"):eachGroupMask(change)
end

---Ends wing `n`: its ships, here and in other systems, leave it and stay the player's.
---@param n integer
function PlayerWings:finish(n)
    local off = bit.bnot(bit.lshift(1, n))
    eachMask(function(mask) return bit.band(mask, off) end)
    self.made[n] = nil
    CommandList:moveWings({ [n] = false })
end

---Joins wing `from` to wing `to`: its ships move there, and it ends.
---@param from integer
---@param to integer
function PlayerWings:join(from, to)
    if from == to then return end
    local a, b = bit.lshift(1, from), bit.lshift(1, to)
    eachMask(function(mask)
        if bit.band(mask, a) == 0 then return mask end
        return bit.bor(bit.band(mask, bit.bnot(a)), b)
    end)
    self.made[to] = self.made[to] or self.made[from]
    self.made[from] = nil
    CommandList:moveWings({ [from] = false })
end

---Gives wing `from` the number `to`; a wing that has it gets the other's.
---@param from integer
---@param to integer
function PlayerWings:renumber(from, to)
    if from == to then return end
    local a, b = bit.lshift(1, from), bit.lshift(1, to)
    eachMask(function(mask)
        local inA, inB = bit.band(mask, a) ~= 0, bit.band(mask, b) ~= 0
        mask = bit.band(mask, bit.bnot(bit.bor(a, b)))
        if inA then mask = bit.bor(mask, b) end
        if inB then mask = bit.bor(mask, a) end
        return mask
    end)
    self.made[from], self.made[to] = self.made[to], self.made[from]
    CommandList:moveWings({ [from] = to, [to] = from })
end

return PlayerWings()
