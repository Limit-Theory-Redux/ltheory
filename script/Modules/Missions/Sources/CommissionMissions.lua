local MissionDefs = require("Shared.Definitions.MissionDefs")
local MissionSources = require("Modules.Missions.Managers.MissionSources")

-- Design: doc/script/missions.md, doc/script/careers.md ("In a realm's service")

---The orders of the player who serves a realm, as missions (the `Orders` source): one kind for each plan of an
---admiral (`AdmiralPlan`). They fly to what it is about and stay there for a while, longer than that only by their own
---wish; an enemy destroyed before ends it too, whoever did it. `PlayerCommission` gives them, lifts them, and settles
---what came of each: dropping one is refusing it.
---@class CommissionMissions
local CommissionMissions = {}

local SOURCE = "Orders"
local cfg = Config.game.commissions

-- What each plan asks for on the way and once there, and what it means when its target is lost.
local PLANS = {
    attack = { go = "attack {target}", stay = "Fight at {target}", lost = "done" },
    defend = { go = "defend {target}", stay = "Defend {target}" },
    hold = { go = "hold at {target}", stay = "Hold at {target}" },
    patrol = { go = "patrol to {target}", stay = "Look round at {target}" },
    anchor = { go = "guard {target}", stay = "Stand guard at {target}" },
    withdraw = { go = "fall back to {target}" },
}

-- Who gives the order being offered, for its line.
local from = nil

---@param plan string
---@return string id The mission kind of an admiral's plan
function CommissionMissions.kindOf(plan)
    return "Order" .. plan:sub(1, 1):upper() .. plan:sub(2)
end

for plan, texts in pairs(PLANS) do
    local steps = { { kind = "Reach", role = "target", within = cfg.reachM,
        text = function() return string.format("Admiral %s: %s", from or "", texts.go) end } }
    if texts.stay then
        steps[2] = { kind = "Stand", role = "target", within = cfg.leaveM, leave = cfg.leaveM, seconds = cfg.guardS,
            lost = texts.lost, text = texts.stay }
    end
    MissionDefs.register({
        id = CommissionMissions.kindOf(plan), source = "orders", title = "Orders from {realm}", lost = "lifted",
        roles = {
            { name = "realm", keep = true, select = { kind = "faction" } },
            { name = "target", keep = true, select = { kind = "orderTarget" } },
        },
        steps = steps,
    })
end

---Gives the player an order.
---@param order { number: integer, order: string, target: Entity } As `AdmiralSystem:orderFor` gives it
---@param realm Entity The faction they serve
---@param admiral string The admiral's name
---@return Entity|nil mission
function CommissionMissions.give(order, realm, admiral)
    if not PLANS[order.order] then return nil end
    from = admiral
    local mission = MissionSources:offer(SOURCE, { kind = CommissionMissions.kindOf(order.order),
        key = "order " .. order.number, given = { realm = realm, target = order.target }, again = true })
    from = nil
    return mission
end

return CommissionMissions
