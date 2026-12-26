local MissionDefs = require("Shared.Definitions.MissionDefs")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local Economy = require("Modules.Economy.Components")
local Salvage = require("Modules.Salvage.Components")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local MissionManager = require("Modules.Missions.Managers.MissionManager")

-- Design: doc/script/missions.md

---Leads from wrecks (the `Wrecks` source): examining a wreck that kept its ship's log reads it, and
---the lead follows what the log holds in this world. What the ship carried that the wreck still
---holds can be taken to the nearest friendly station that buys it; whoever killed it (the nearest
---ship of the killer's faction, when that faction is hostile to the player) can be hunted. Each part
---is left out when the world has nothing for it, and a wreck with neither offers no lead. Its later
---steps stay hidden until the one before is done.
---@class WreckMissions
local WreckMissions = {}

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
    id = "WreckLead", source = "lead", title = "The loss of {wreck.shipName}",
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

MissionSources:register(SOURCE, {
    events = { "Examined" },
    heard = function(sources, _, e)
        local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
        local log = e.entity:get(Salvage.WreckLog)
        -- A lead of a save from before leads went by their log went by its wreck.
        if e.by ~= ship or not log or sources:hasOffered(SOURCE, e.entity) then return end
        -- The log's own key: a wreck is another entity once the player has left its system and come back.
        -- A site's wreck is made anew at each visit, its loss as long ago each time: the history numbers its log.
        local told = log.history
        local key = told and string.format("log:%d:%d", told.legend, told.key)
            or string.format("log:%s:%.0f", log.name, log.lostAt)
        -- Leaving ended a lead that was running: its wreck, back, offers it again.
        local earlier = MissionManager:find(key)
        local data = earlier and MissionManager:dataOf(earlier)
        local was = data and data.status == "cold" and data.bound.wreck
        sources:offer(SOURCE, { kind = "WreckLead", key = key, given = { wreck = e.entity },
            again = was and was.id ~= e.entity.id, causes = { { kind = "loss", id = e.entity.id } } })
    end,
})

return WreckMissions
