local Action = require("Modules.NPC.Actions.Action")
local Actions = require("Modules.NPC.Actions")
local Factions = require("Modules.NPC.Factions")
local NpcWarp = require("Modules.NPC.Managers.NpcWarp")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")

--- Selling the hold at the station it is docked at (instant; the Wait before
--- it is the time it takes), the port of Legacy's sale to the station's
--- trader. The ore goes into the station's own store, which is where the ore
--- on a market comes from: mine it out of the belt, and the shelves of the
--- station fill and its prices fall.
---@class (exact) NpcSellCargo: NpcAction
local SellCargo = Subclass("NpcSellCargo", Action)
function SellCargo:getName() return "Selling" end
---@param npc NpcRecord
---@param _ctx NpcSystem
---@param _dt number
function SellCargo:onUpdate(npc, _ctx, _dt)
    local units = npc.cargo.count or 0
    local left = 0
    if units > 0 then
        local dock = npc.pilot.docked
        local station = dock and dock.entity
        local delivered = 0
        if dock and station and station:isValid() and npc.cargo.itemId then
            if dock.outpost then
                -- The player's outpost: into the owner's bids, no further;
                -- what they don't take stays aboard for the next stop
                delivered = MarketSystem:npcSell(station, dock.key, npc.cargo.itemId, units)
                left = units - delivered
            else
                delivered = StationTradeSystem:deliver(station, npc.cargo.itemId, units)
            end
        end
        Log.Debug("NPC: %s sold %d %s (%d delivered, %d kept)",
            npc.label, units, npc.cargo.item or "ore", delivered, left)
    end
    npc.cargo.count = left
    self:finish(npc)
end

--- Miner job (Legacy Jobs/Mine): over and over, find a rock with an ore a
--- station still wants (NpcSystem:oreWanted), fly to it, mine until the hold
--- is full (MineAt), dock at the best station that takes the ship, sell,
--- undock. Runs from pirates on the way, like the other haulers. Ends when
--- there is nothing left to mine, or no station wants more.
local SCAN_INTERVAL = 0.5

---@param _npc NpcRecord
---@param _ctx NpcSystem
---@return NpcAction|nil
return function(_npc, _ctx)
    local job = Actions.Repeat(
        ---@param miner NpcRecord
        ---@param system NpcSystem
        ---@return NpcAction[]|nil
        function(miner, system)
        -- Let go of the last rock; take the nearest free one with ore
        if miner.rock and miner.rock.claimed == miner then miner.rock.claimed = nil end
        -- Ore still aboard (an outpost took only part of it): sell that
        -- first, so two ores are never in one hold
        local cargo = miner.cargo
        if (cargo.count or 0) > 0 then
            local dock = system:sellDock(miner, cargo.itemId, cargo.count)
            if not dock then
                cargo.count = 0
            else
                return {
                    Actions.DockAt(dock),
                    Actions.Wait(Config.game.mining.sellTime, "Selling ore"),
                    SellCargo(),
                    Actions.Undock(),
                }
            end
        end
        -- A rift first, where the system refines remnant: it is worth more
        -- than any ore
        local rift, refinery = system:riftWork(miner)
        if rift and refinery then
            rift.claimed = miner
            miner.rock = rift
            return {
                Actions.MoveTo(rift.position, rift.radius * 1.5 + 0.1, "Flying to a rift"),
                Actions.MineAt(rift, Config.game.remnant.timePerUnit),
                Actions.DockAt(refinery),
                Actions.Wait(Config.game.mining.sellTime, "Selling remnant"),
                SellCargo(),
                Actions.Undock(),
            }
        end
        -- Only ores a station still wants: none, and the job ends (Think
        -- finds it hauling work instead)
        local wanted = system:oreWanted(miner)
        local preferred = system:oreDemand(miner)
        local rock = system.mining:findRock(miner.body:getPos(), preferred, wanted)
        if not rock then return nil end
        rock.claimed = miner
        miner.rock = rock
        local list = {
            Actions.MoveTo(rock.position, rock.radius * 1.5 + 0.1, "Flying to the belt"),
            -- The rarer the ore, the longer each unit takes (ores.toml [rarity])
            Actions.MineAt(rock, Config.game.mining.timePerUnit
                * require("Shared.Data.OreData").cutTime(rock.itemId)),
        }
        local dock = system:sellDock(miner, rock.itemId, miner.cargo.capacity or 1)
        if dock then
            table.insert(list, Actions.DockAt(dock))
            table.insert(list, Actions.Wait(Config.game.mining.sellTime, "Selling ore"))
            table.insert(list, SellCargo())
            table.insert(list, Actions.Undock())
        end
        return list
    end, "Mining")

    -- Watching for threats while it works, like Transport
    ---@param miner NpcRecord
    ---@param system NpcSystem
    ---@param dt number
    function job:onUpdatePassive(miner, system, dt)
        self.scan = (self.scan or 0) - dt
        if self.scan > 0 or system:isFleeing(miner) or miner.pilot.docked
            or NpcWarp.isActive(miner) then return end
        self.scan = SCAN_INTERVAL
        local stats = miner.pilot.stats
        local range = stats.fleeRange or 3
        local threat = system:findShip(miner, range, stats.fleeFrom or { Factions.Pirate })
        if threat then
            if system.broadcastDistress then
                system:broadcastDistress(miner, threat)
            end
            miner.pilot:pushAction(Actions.Flee(threat, range * 2.5))
        end
    end
    return job
end
