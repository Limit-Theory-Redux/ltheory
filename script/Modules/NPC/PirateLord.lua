local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local Reputation = require("Modules.NPC.Reputation")
local Items = require("Shared.Registries.Items")
local Actions = require("Modules.NPC.Actions")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local ShipVoice = require("Shared.Audio.ShipVoice")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local Comms = require("Modules.NPC.Comms")
local MarketNews = require("Modules.Economy.Managers.MarketNews")
local Copy = require("Shared.Copy")

---@alias FenceStockEntry { units: integer, updatedAt: number }
---@alias FenceStockSaveEntry { key: string, itemId: integer, units: integer, updatedAt: number }
---@alias PirateLordSave { seized: { key: string, systemId: integer, label: string, clan: string }[], plunderTimer: number, plunderTotal: number, fenceStock?: FenceStockSaveEntry[] }

--- The pirate's ways (Config.game.pirateLord), past the Black Flag itself
--- (PlayerFaction, Infamy, Influence.terror):
---
---   storming   a rival clan's revealed hideout: its warlord and guards come
---              out; kill them all and it is yours. A seized hideout is a
---              den (it may seat a Black Flag), your fence, a big swing of
---              its system's share, and pays tribute like an outpost
---   fence      your own, at your seized hideouts and (flying the flag) at
---              your outposts: better rates than a clan's
---   plunder    every `plunder.every` seconds your raiders bring home hot
---              goods from each system you hold, more from those on a realm's
---              border, to your den's storage, for the fence
---   hunters    a price on your head, from your infamy: the realms' bounty
---              hunters come for you outside your own space, more and
---              harder as your name grows
---@class (exact) PirateLord
---@field seized table<string, { systemId: integer, label: string, clan: string }>
---@field pendingStorm string|nil
---@field storm { key: string, systemId: integer, clan: string, label: string, records: NpcRecord[] }|nil
---@field plunderTimer number
---@field plunderTotal number
---@field hunterTimer number|nil
---@field fenceStock table<string, table<integer, FenceStockEntry>>
local PirateLord = {
    ---@type table<string, {systemId: integer, label: string, clan: string}> hideouts seized, by dock key
    seized = {},
    ---@type string|nil a hideout to storm, once the player is in space in its system
    pendingStorm = nil,
    ---@type {key: string, systemId: integer, clan: string, label: string, records: NpcRecord[]}|nil
    storm = nil,
    plunderTimer = 0,
    plunderTotal = 0,
    ---@type number|nil seconds to the next hunter squad
    hunterTimer = nil,
    ---@type table<string, table<integer, FenceStockEntry>> per-dock, per-item remaining contraband stock
    fenceStock = {},
}

--- A spawned ship's label, past its realm's or clan's default.
---@param record NpcRecord
---@param text string
local function relabel(record, text)
    record.label = text
    if record.labelEntry then record.labelEntry.label = text end
end

---@class (exact) PirateLordConfig
---@field fence { rate: number, contrabandSell: number, contrabandBuy: number }
---@field storm { standing: number, distance: number, bossHealth: number, bossShield: number, guards: integer, guardHealth: number, share: number, infamy: number }
---@field plunder { every: number, perSystem: number, perBorder: number, goods: string[] }
---@field hunters { squad: integer, maxSquad: integer, minInterval: number, interval: number, perRank: number, distance: number, healthPerRank: number }

---@return PirateLordConfig
local function cfg()
    return Config.game.pirateLord
end

function PirateLord:reset()
    self.seized = {}
    self.pendingStorm = nil
    self.storm = nil
    self.plunderTimer = 0
    self.plunderTotal = 0
    self.hunterTimer = nil
    self.fenceStock = {}
end

---@return PlayerFaction
local function playerFaction()
    return require("Modules.NPC.PlayerFaction")
end

------------------------------------------------------------------------------
-- Hideouts

--- The seized hideouts, as den records ({ systemId, label, key }).
---@return {systemId: integer, label: string, key: string}[]
function PirateLord:dens()
    ---@type { systemId: integer, label: string, key: string }[]
    local out = {}
    for key, s in pairs(self.seized) do out[#out + 1] = { systemId = s.systemId, label = s.label, key = key } end
    table.sort(out, function(a, b) return a.key < b.key end)
    return out
end

---@param systemId integer
---@return integer
function PirateLord:seizedIn(systemId)
    local n = 0
    for _, s in pairs(self.seized) do if s.systemId == systemId then n = n + 1 end end
    return n
end

--- Whether a dock's fence is the player's own: a hideout they seized, a
--- player-built hideout, or (flying the Black Flag) one of their outposts.
---@param dock StationDock|nil
---@return boolean
function PirateLord:ownsFence(dock)
    if not dock then return false end
    if dock.playerHideout then return true end
    if dock.hideout and self.seized[dock.key] then return true end
    return dock.outpost ~= nil and playerFaction():isPirate()
end

--- The fence's rates at a dock: stolen goods, contraband sold, contraband bought.
---@param dock StationDock|nil
---@return number fenceRate, number contrabandSell, number contrabandBuy
function PirateLord:fenceRates(dock)
    local h = Config.game.hideouts
    local minSpread = h.contrabandMinSpread or 0.10
    ---@type number, number, number
    local fenceRate, sell, buy
    if self:ownsFence(dock) then
        local f = cfg().fence
        -- (better with a Fence Network)
        local R = require("Modules.NPC.SovereignResearch")
        fenceRate = math.min(1, f.rate + R:bonus("fenceRate"))
        sell = f.contrabandSell + R:bonus("contrabandSell")
        buy = f.contrabandBuy
    else
        fenceRate = h.fenceRate
        sell = h.contrabandSell
        buy = h.contrabandBuy
    end
    if buy < sell + minSpread then
        buy = sell + minSpread
    end
    return fenceRate, sell, buy
end

--- Deterministic per-system, per-item contraband demand multiplier.
---@param seed number|integer|uint64|nil
---@param systemId integer|nil
---@param hostility integer|nil
---@param itemId integer
---@return number
function PirateLord:contrabandDemand(seed, systemId, hostility, itemId)
    local h = Config.game.hideouts
    local d = h.contrabandDemand
    local lo = d and d.min or 0.75
    local hi = d and d.max or 1.35
    local biasStep = d and d.hostilityBias or 0
    local s = math.floor(math.abs(tonumber(seed) or 1))
    local sys = math.floor(math.abs(tonumber(systemId) or 1))
    local host = math.floor(tonumber(hostility) or (h.minHostility or 3))
    local item = math.floor(math.abs(tonumber(itemId) or 1))
    local m = 2147483647
    local hash = ((s % 65535) * 1103515245 + (sys % 65535) * 214013 + (item % 65535) * 48271 + (host % 32) * 16807) % m
    hash = ((hash % 131071) * 48271 + hash * 16807 + 12345) % m
    hash = ((hash % 131071) * 16807 + 2531011) % m
    local u = hash / m
    local mult = lo + u * (hi - lo) + (host - (h.minHostility or 3)) * biasStep
    if mult < lo then
        mult = lo
    elseif mult > hi then
        mult = hi
    end
    return mult
end

--- Player-facing label for a local contraband demand multiplier.
---@param mult number
---@return string
function PirateLord:contrabandDemandLabel(mult)
    if mult >= 1.18 then return "high demand" end
    if mult <= 0.90 then return "low demand" end
    return "steady demand"
end

--- Local contraband sell and buy prices at a dock with regional demand applied.
--- Unit buy price is always strictly higher than unit sell price at the same dock.
---@param dock StationDock|nil
---@param itemId integer
---@param basePrice number|nil
---@param seed number|integer|uint64|nil
---@param systemId integer|nil
---@param hostility integer|nil
---@return integer sellPrice, integer buyPrice, number mult
function PirateLord:contrabandPrices(dock, itemId, basePrice, seed, systemId, hostility)
    local _, contrabandSell, contrabandBuy = self:fenceRates(dock)
    local mult = self:contrabandDemand(seed, systemId, hostility, itemId)
    local base = basePrice or Config.game.trade.defaultPrice
    local sellPrice = math.max(1, math.floor(base * contrabandSell * mult))
    local buyPrice = math.floor(base * contrabandBuy * mult)
    if buyPrice <= sellPrice then
        buyPrice = sellPrice + 1
    end
    return sellPrice, buyPrice, mult
end

--- Remaining contraband stock for an item at a dock, lazily replenished over time.
---@param dockKey string|nil
---@param itemId integer
---@param now number|nil
---@return integer available, integer cap
function PirateLord:contrabandStock(dockKey, itemId, now)
    local sc = Config.game.hideouts.contrabandStock
    local cap = sc and sc.cap or 20
    local restockEvery = sc and sc.restockEvery or 600
    if not dockKey then return 0, cap end
    local byItem = self.fenceStock[dockKey]
    local entry = byItem and byItem[itemId]
    if not entry then return cap, cap end
    local t = now or 0
    local elapsed = math.max(0, t - (entry.updatedAt or 0))
    local gained = restockEvery > 0 and math.floor(elapsed / restockEvery) or 0
    if gained > 0 then
        local units = math.min(cap, (entry.units or 0) + gained)
        if units >= cap then
            byItem[itemId] = nil
            if next(byItem) == nil then self.fenceStock[dockKey] = nil end
            return cap, cap
        end
        entry.units = units
        entry.updatedAt = (entry.updatedAt or 0) + gained * restockEvery
    end
    local avail = math.max(0, math.min(cap, entry.units or 0))
    return avail, cap
end

--- Deduct purchased contraband units from a dock's stock.
---@param dockKey string|nil
---@param itemId integer
---@param count integer
---@param now number|nil
---@return boolean ok, integer remaining
function PirateLord:takeContrabandStock(dockKey, itemId, count, now)
    local avail, cap = self:contrabandStock(dockKey, itemId, now)
    if not dockKey or count <= 0 or avail < count then return false, avail end
    local remaining = avail - count
    local byItem = self.fenceStock[dockKey]
    if remaining < cap then
        if not byItem then
            byItem = {}
            self.fenceStock[dockKey] = byItem
        end
        local entry = byItem[itemId]
        if entry then
            entry.units = remaining
        else
            byItem[itemId] = { units = remaining, updatedAt = now or 0 }
        end
    end
    return true, remaining
end

--- Whether the player may storm a hideout, or why not.
---@param game Meridian
---@param dock StationDock|nil
---@return boolean, string|nil
function PirateLord:canStorm(game, dock)
    if not dock or not dock.hideout then return false, "not a hideout" end
    if self.seized[dock.key] then return false, "it is yours" end
    if not (game.revealedHideouts and game.revealedHideouts[dock.key]) then return false, "it has not been found out" end
    if not require("Modules.NPC.Influence").terrorizes() then
        return false, string.format("the hideouts would not follow a nobody (be a %s)",
            require("Modules.NPC.Infamy"):rankAt(Config.game.infamy.terrorFrom).name)
    end
    if self.storm or self.pendingStorm then return false, "one assault at a time" end
    return true, nil
end

--- What storming a hideout costs in standing with its clan.
---@param dock StationDock
---@return StandingChange[]
function PirateLord:stormStanding(dock)
    return { { faction = dock.faction, delta = -cfg().storm.standing } }
end

--- Storm a hideout: its warlord and guards come out once the player is in
--- space in its system.
---@param game Meridian
---@param dock StationDock
---@return boolean, string|nil
function PirateLord:scheduleStorm(game, dock)
    local ok, why = self:canStorm(game, dock)
    if not ok then return false, why end
    self.pendingStorm = dock.key
    return true, nil
end

---@param game Meridian
---@param key string
---@return StationDock|nil
local function dockOf(game, key)
    for _, dock in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
        if dock.key == key then return dock end
    end
    return nil
end

--- The hideout's defenders, out at its dock.
---@param game Meridian
---@param dock StationDock
function PirateLord:launchStorm(game, dock)
    local c = cfg().storm
    local clan = dock.faction
    local polity = Factions.polity(clan)
    local short = polity and polity.short or "Clan"
    local base = Config.game.npc.roles.pirate
    local here = game:shipPosition()
    if not here or not base then return end
    -- They come out to meet the player, just off their bow
    local rng = RNG.Create((game.seed or 1) + #dock.key * 7919 + math.floor((game.simTime or 0) * 10))
    local angle = rng:getUniform() * math.pi * 2
    local at = { x = here.x + math.cos(angle) * c.distance, y = here.y, z = here.z + math.sin(angle) * c.distance }
    ---@type NpcRecord[]
    local records = {}
    local boss = game.npcs:spawn("pirate", game.npcs:near(at, 0.4), rng:get64(), {
        faction = clan,
        maxHealth = (base.maxHealth or 300) * c.bossHealth,
        maxShield = (base.maxShield or 180) * c.bossShield,
        scale = (base.scale or 0.025) * 1.5,
        sizeClass = "large",
    })
    if boss then
        relabel(boss, short .. " Warlord")
        boss.stormKey = dock.key
        records[#records + 1] = boss
    end
    for i = 1, c.guards do
        local guard = game.npcs:spawn("pirate", game.npcs:near(at, 0.6), rng:get64(), {
            faction = clan,
            maxHealth = (base.maxHealth or 300) * c.guardHealth,
        })
        if guard then
            relabel(guard, string.format("%s Guard %d", short, i))
            guard.stormKey = dock.key
            if boss then game.npcs:assignGuard(guard, boss) end
            records[#records + 1] = guard
        end
    end
    for _, r in ipairs(records) do
        r.pilot:clearActions(r)
        r.pilot:pushAction(Actions.Attack(game.playerShip))
    end
    self.storm = { key = dock.key, systemId = game.currentSystemId, clan = clan, label = dock.label, records = records }
    local guards = math.max(0, #records - 1)
    local clanName = polity and polity.name or "The clan"
    local assaultMsg = guards > 0
        and string.format("The warlord of %s and %s come out of %s. Kill them all and it is yours.",
            clanName, Copy.plural(guards, "guard"), dock.label)
        or string.format("The warlord of %s comes out of %s. Kill them and it is yours.",
            clanName, dock.label)
    game:alert("ASSAULT", assaultMsg, { 1.0, 0.45, 0.3 })
    FeedbackCue.emit("alert_hazard")
end

--- An NPC down: an assault's defender.
---@param game Meridian
---@param record NpcRecord
function PirateLord:onNpcKilled(game, record)
    local s = self.storm
    if not s or record.stormKey ~= s.key then return end
    local alive = 0
    for _, r in ipairs(s.records) do
        if r ~= record and r.entity and r.entity:isValid() and not r.dead then alive = alive + 1 end
    end
    if alive > 0 then
        game:notify(string.format("Assault: %s left.", Copy.plural(alive, "defender")), { 1.0, 0.78, 0.3 })
        return
    end
    self.storm = nil
    self:seize(game, s.key, s.systemId, s.clan, s.label)
end

--- A hideout becomes the player's.
---@param game Meridian
---@param key string
---@param systemId integer
---@param clan string
---@param label string
function PirateLord:seize(game, key, systemId, clan, label)
    local c = cfg()
    self.seized[key] = { systemId = systemId, label = label, clan = clan }
    local moved = Polities:move(systemId, clan, Polities.PLAYER, c.storm.share)
    Polities.activeRound[systemId] = Polities.rounds
    Polities.taken[clan] = (Polities.taken[clan] or 0) + moved
    Reputation:modify(clan, -c.storm.standing)
    require("Modules.NPC.Infamy"):add(c.storm.infamy)
    local dock = dockOf(game, key)
    if dock then dock.faction = Polities.PLAYER end
    if game.refreshHostilities then game:refreshHostilities() end
    local clanName = Factions.name(clan)
    local sysName = game.galaxy and game.galaxy.systems[systemId] and game.galaxy.systems[systemId].name
        or ("system " .. tostring(systemId))
    local pf = playerFaction()
    local victorName = (pf and pf.founded and pf.name) or "An independent captain"
    game:alert("HIDEOUT TAKEN", string.format("%s is yours: your den, your fence, and a %d%% hold on the system taken from %s.",
        label, math.floor(moved * 100 + 0.5), clanName), { 1.0, 0.82, 0.3 })
    ShipVoice.play("garrison_broken")
    MarketNews:post(game, systemId,
        string.format("%s seized the %s hideout %s in %s.", victorName, clanName, label, sysName),
        { 1.0, 0.82, 0.3 }, true)
end

------------------------------------------------------------------------------
-- Plunder

--- Where plunder goes: a seized hideout, else the capital's outpost, else
--- any outpost (nil: nowhere to put it).
---@return string|nil key, string|nil label
function PirateLord:denKey()
    local PF = playerFaction()
    for key, s in pairs(self.seized) do
        if s.systemId == PF.capitalSystemId then return key, s.label end
    end
    local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
    ---@type PlayerStation|nil
    local best
    for _, st in ipairs(PlayerStations:all()) do
        if not best or st.systemId == PF.capitalSystemId then best = st end
    end
    if best then return PlayerStations.keyOf(best.id), best.name end
    local first = self:dens()[1]
    return first and first.key or nil, first and first.label or nil
end

--- What a system the player holds is worth to their raiders a haul: more on
--- a realm's border.
---@param systemId integer
---@return number credits
function PirateLord:haulValue(systemId)
    local c = cfg().plunder
    local borders = 0
    for _, nb in ipairs(Polities.adjacent[systemId] or {}) do
        local o = Polities:ownerOf(nb)
        if o and o.kind == Factions.Security then borders = borders + 1 end
    end
    return c.perSystem + c.perBorder * borders
end

---@param game Meridian
function PirateLord:haul(game)
    local key, label = self:denKey()
    if not key then return end
    local c = cfg().plunder
    local total = 0
    for _, systemId in ipairs(playerFaction():ownedSystems()) do total = total + self:haulValue(systemId) end
    -- (richer with Tribute Collectors)
    total = total * require("Modules.NPC.SovereignResearch"):scale("plunder")
    if total <= 0 then return end
    local hangar = require("Modules.Economy.Managers.PlayerFactories"):hangar(key)
    local StolenGoods = require("Modules.Economy.Managers.StolenGoods")
    local rng = RNG.Create((game.seed or 1) + math.floor((game.simTime or 0)))
    local left, got = total, 0
    for _ = 1, 12 do
        if left <= 0 then break end
        local def = Items:getByName(c.goods[rng:getInt(1, #c.goods)])
        local price = def and def.startEquilibriumPrice or 0
        if def and price > 0 then
            local units = math.max(1, math.floor(math.min(left, total / 3) / price))
            hangar:add(def.id, units)
            StolenGoods.mark(hangar, def.id, units, game.simTime or 0)
            left = left - units * price
            got = got + units * price
        end
    end
    self.plunderTotal = self.plunderTotal + got
    game:notify(string.format("Your raiders brought %s of stolen goods to %s. Fence them before they cool.",
        PlayerWallet.format(math.floor(got)), label or "your den"),
        { 1.0, 0.7, 0.3 })
end

------------------------------------------------------------------------------
-- The price on the player's head

--- The realms' bounty on the player (0 for a lawful one).
---@return integer
function PirateLord:bounty()
    if not require("Modules.NPC.Influence").terrorizes() then return 0 end
    return require("Modules.NPC.Infamy"):price()
end

--- How many hunters a squad has, at the player's infamy.
---@return integer
function PirateLord:squadSize()
    local h = cfg().hunters
    local past = require("Modules.NPC.Infamy"):level() - Config.game.fame.huntedFrom
    return math.max(1, math.min(h.maxSquad, h.squad + past))
end

---@param game Meridian
---@param dt number
function PirateLord:updateHunters(game, dt)
    local h = cfg().hunters
    -- Ranks past the one the realms start hunting at
    local past = require("Modules.NPC.Infamy"):level() - Config.game.fame.huntedFrom
    local mine = playerFaction():ownsSystem(game.currentSystemId)
    if self:bounty() <= 0 or past < 0 or mine or game.docked or game.playerDead or not game.npcs
        or not game.playerShip or not game:isTravelGame() then
        return
    end
    local interval = math.max(h.minInterval, h.interval - h.perRank * past)
    self.hunterTimer = (self.hunterTimer or interval * 0.5) - dt
    if self.hunterTimer > 0 then return end
    self.hunterTimer = interval
    local here = game:shipPosition()
    local realm = Polities:present(Factions.Security, game.currentSystemId)
    if not here or not realm then return end
    local rng = RNG.Create((game.seed or 1) + math.floor((game.simTime or 0) * 3))
    local angle = rng:getUniform() * math.pi * 2
    local spot = { x = here.x + math.cos(angle) * h.distance, y = here.y, z = here.z + math.sin(angle) * h.distance }
    local base = Config.game.npc.roles.security
    local n = self:squadSize()
    ---@type NpcRecord|nil
    local leadHunter = nil
    for _ = 1, n do
        local hunter = game.npcs:spawn("security", game.npcs:near(spot, 1.0), rng:get64(), {
            faction = realm.id,
            maxHealth = ((base and base.maxHealth) or 500) * (1 + h.healthPerRank * past),
        })
        if hunter then
            relabel(hunter, realm.short .. " Bounty Hunter")
            hunter.pilot:clearActions(hunter)
            hunter.pilot:pushAction(Actions.Attack(game.playerShip))
            if not leadHunter then leadHunter = hunter end
        end
    end
    game:alert("BOUNTY HUNTERS", string.format("Bounty hunters: %d of %s's are after the %s on your head.", n, realm.name,
        PlayerWallet.format(self:bounty())), { 1.0, 0.35, 0.3 })
    ShipVoice.play("bounty_hunters_inbound")
    if leadHunter then
        Comms.emitHunterTaunt(game, leadHunter, realm.id)
    end
end

------------------------------------------------------------------------------

---@param game Meridian
---@param dt number
function PirateLord:update(game, dt)
    -- An assault waits for the player to be out in the hideout's system
    if self.pendingStorm and not game.docked and not game.jump and not game.playerDead then
        local dock = dockOf(game, self.pendingStorm)
        if dock and dock.hideout then
            self.pendingStorm = nil
            self:launchStorm(game, dock)
        elseif not dock and tonumber(self.pendingStorm:match("^(%d+):")) ~= game.currentSystemId then
            self.pendingStorm = nil
        end
    end
    -- Left the fight: the hideout keeps its own
    if self.storm and game.currentSystemId ~= self.storm.systemId then
        self.storm = nil
        game:notify("You left the assault: the hideout holds.", { 1.0, 0.6, 0.35 })
    end
    if playerFaction():isPirate() then
        self.plunderTimer = self.plunderTimer + dt
        if self.plunderTimer >= cfg().plunder.every then
            self.plunderTimer = 0
            self:haul(game)
        end
    end
    self:updateHunters(game, dt)
end

---@return PirateLordSave
function PirateLord:snapshot()
    ---@type { key: string, systemId: integer, label: string, clan: string }[]
    local seized = {}
    for key, s in pairs(self.seized) do
        seized[#seized + 1] = { key = key, systemId = s.systemId, label = s.label, clan = s.clan }
    end
    ---@type FenceStockSaveEntry[]
    local fenceStock = {}
    for key, byItem in pairs(self.fenceStock) do
        for itemId, entry in pairs(byItem) do
            fenceStock[#fenceStock + 1] = {
                key = key,
                itemId = itemId,
                units = entry.units,
                updatedAt = entry.updatedAt,
            }
        end
    end
    table.sort(fenceStock, function(a, b)
        if a.key ~= b.key then return a.key < b.key end
        return a.itemId < b.itemId
    end)
    return {
        seized = seized,
        plunderTimer = self.plunderTimer,
        plunderTotal = self.plunderTotal,
        fenceStock = fenceStock,
    }
end

---@param state PirateLordSave|nil
function PirateLord:restore(state)
    self:reset()
    if not state then return end
    for _, s in ipairs(state.seized or {}) do
        self.seized[s.key] = { systemId = s.systemId, label = s.label, clan = s.clan }
    end
    self.plunderTimer = state.plunderTimer or 0
    self.plunderTotal = state.plunderTotal or 0
    for _, st in ipairs(state.fenceStock or {}) do
        if st.key and st.itemId then
            local byItem = self.fenceStock[st.key]
            if not byItem then
                byItem = {}
                self.fenceStock[st.key] = byItem
            end
            byItem[st.itemId] = { units = st.units or 0, updatedAt = st.updatedAt or 0 }
        end
    end
end

return PirateLord
