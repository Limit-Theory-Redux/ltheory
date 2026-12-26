local MissionDefs = require("Shared.Definitions.MissionDefs")
local Query = require("Shared.Query.Query")
local QueryKinds = require("Shared.Query.QueryKinds")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Economy = require("Modules.Economy.Components")
local Salvage = require("Modules.Salvage.Components")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local WreckLogs = require("Modules.Salvage.Managers.WreckLogs")
local MissionManager = require("Modules.Missions.Managers.MissionManager")

-- Design: doc/script/missions.md

---Leads from wrecks (the `Wrecks` source): examining a wreck that kept its ship's log reads it, and
---the lead follows what the log holds in this world. What the ship carried that the wreck still
---holds can be taken to the nearest friendly station that buys it; whoever killed it (the nearest
---ship of the killer's faction, when that faction is hostile to the player) can be hunted. Each part
---is left out when the world has nothing for it, and a wreck with neither offers no lead. Its later
---steps stay hidden until the one before is done. A log locked in the ship's black box (`WreckLogs`) leads
---nowhere until the box is decrypted: the player follows it from there (`IntelBroker.follow`).
---@class WreckMissions
local WreckMissions = {}

WreckMissions.KIND = "WreckLead"

local SOURCE = "Wrecks"

local CARRIED = { role = "wreck", prop = "carriedTop" }

-- What the player can take of the carried item: what the wreck holds, as far as the hold has room.
local function unitsToTake(ctx)
    local wreck = ctx.roles.wreck
    local item = ctx.kinds.wreck.props.carriedTop.get(wreck, ctx)
    if not item then return 1 end
    local held = wreck:get(Salvage.Wreck):countOf(item)
    local inventory = ctx.player and ctx.player:get(Economy.Inventory)
    local room = inventory and InventoryManager:getRoomFor(inventory, item) or held
    return math.max(1, math.min(held, room))
end

MissionDefs.register({
    id = WreckMissions.KIND, source = "lead", title = "The loss of {wreck.shipName}",
    text = "Its log tells what it carried and who killed it.",
    roles = {
        { name = "wreck", keep = true, select = { kind = "wreck", where = { { "hasLog" } } } },
        { name = "buyer", optional = true, rebind = true, select = { kind = "station",
            where = { { "buys", item = CARRIED, atLeast = 1 }, { "hostileToPlayer", is = false } },
            near = { role = "wreck" }, order = "nearest" } },
        { name = "raider", optional = true, rebind = true, select = { kind = "ship",
            -- A faction it has, and the killer's: a wreck whose killer is unknown names no raider.
            where = { { "faction" }, { "faction", is = { role = "wreck", prop = "killerFaction" } },
                { "hostileToPlayer", is = true } },
            near = { role = "wreck" }, order = "nearest" } },
    },
    steps = {
        { kind = "Collect", role = "wreck", needs = { "buyer" }, item = CARRIED, units = unitsToTake,
            text = "Salvage the {item} it carried" },
        { kind = "Dock", role = "buyer", hidden = true },
        { kind = "Deliver", role = "buyer", item = CARRIED, units = unitsToTake, hidden = true },
        { kind = "Reach", role = "raider", within = 20e3, hidden = true, text = "Track down {raider}, who killed it" },
        { kind = "Destroy", role = "raider", hidden = true },
    },
})

---Whether a wreck's lead would have a step now: a buyer for its cargo, or its killer to hunt.
---@param wreck Entity
---@return boolean
function WreckMissions.leads(wreck)
    local ctx = Query.context({ seed = wreck.id, player = require("Modules.Player.Managers.PlayerManager"):getShip() })
    ctx.roles.wreck, ctx.kinds.wreck = wreck, QueryKinds.get("wreck")
    return Query.bind(MissionDefs.get(WreckMissions.KIND).roles, ctx)
        and (ctx.roles.buyer ~= nil or ctx.roles.raider ~= nil)
end

---Offers a wreck's lead, by its log's own key: a wreck is another entity once the player has left its
---system and come back. None for a log that was sold: its lead is the buyer's.
---@param wreck Entity
---@param again boolean|nil Even when it was offered before
---@return Entity|nil mission
function WreckMissions.lead(wreck, again)
    local key = WreckLogs.keyOf(WreckLogs.of(wreck))
    if require("Modules.Intel.Managers.IntelStore"):isSold({ key = key }) then return nil end
    return MissionSources:offer(SOURCE, { kind = WreckMissions.KIND, key = key, given = { wreck = wreck },
        causes = { { kind = "loss", id = wreck.id } }, again = again })
end

MissionSources:register(SOURCE, {
    events = { "Examined" },
    heard = function(sources, _, e)
        local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
        local log = e.entity:get(Salvage.WreckLog)
        -- A lead of a save from before leads went by their log went by its wreck.
        if e.by ~= ship or not log or sources:hasOffered(SOURCE, e.entity) then return end
        if WreckLogs.isLocked(e.entity) then return end
        -- Leaving ended a lead that was running: its wreck, back, offers it again.
        local earlier = MissionManager:find(WreckLogs.keyOf(log))
        local data = earlier and MissionManager:dataOf(earlier)
        local was = data and data.status == "cold" and data.bound.wreck
        WreckMissions.lead(e.entity, was and was.id ~= e.entity.id)
    end,
})

return WreckMissions
