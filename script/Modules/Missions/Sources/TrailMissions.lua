local Query = require("Shared.Query.Query")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSources = require("Modules.Missions.Managers.MissionSources")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local Discovery = require("Modules.Discovery.Components")
local LegendTrail = require("Modules.Discovery.Managers.LegendTrail")

-- Design: doc/script/missions.md, doc/script/discovery.md (Battle sites of the past)

---Follows a war's trail from system to system (the `Trails` source): examining a place whose trail goes on
---in another system offers it. Each leg is to arrive in the next place's system, to find the place there
---and to survey it; a survey adds the next leg, and the last place ends the mission. A player who leaves a
---system before the place there is surveyed is to arrive there again.
---@class TrailMissions
local TrailMissions = {}

local SOURCE = "Trails"
local KIND = "FollowTrail"

local ARRIVE = { kind = "Arrive", system = { role = "legend", prop = "system" },
    name = { role = "legend", prop = "systemName" } }
local LEG = {
    { kind = "Survey", role = "place", level = "located", text = "Find {legend} in the marked area" },
    { kind = "Survey", role = "place", level = "mapped", text = "Survey {legend} up close" },
}

---The steps from `legend` on: to its system, or to its place when the player is there. A place its system does
---not have (an old save's) is passed over, and so is one the player examined already.
---@param view MissionView
---@param legend CivLegend|nil
---@return MissionStepSpec[]|nil
local function legTo(view, legend)
    local ctx = view.ctx
    local steps
    while legend and not steps do
        ctx.roles.legend, ctx.roles.place = legend, nil
        if legend.system ~= Atlas.here then
            steps = { ARRIVE }
        else
            Query.bind(view.def.roles, ctx)
            if ctx.roles.place then steps = LEG else legend = LegendTrail.onward(legend) end
        end
    end
    MissionManager:rememberRoles(view.entity)
    return steps
end

MissionDefs.register({
    id = KIND, source = "discovery", title = "Follow the trail to {legend}",
    text = "The log points on to {legend}, in the {legend.systemName} system.",
    roles = {
        { name = "legend", select = { kind = "legend" } },
        { name = "place", optional = true, select = { kind = "signal",
            where = { { "legend", is = { role = "legend", prop = "id" } } } } },
    },
    steps = { ARRIVE },
    stepDone = function(view, index)
        local step, legend = view.data.steps[index], view.ctx.roles.legend
        if step.kind == "Arrive" then return legTo(view, legend) end
        return step.level == "mapped" and legTo(view, LegendTrail.onward(legend)) or nil
    end,
    -- The place stays behind when the player leaves its system.
    roleLost = function(view, role)
        if role ~= "place" or view.ctx.roles.legend.system == Atlas.here then return false end
        MissionManager:replaceSteps(view, { ARRIVE })
        return true
    end,
})

---Whether a trail being followed leads to `legend`.
---@param id integer|nil
---@return boolean
function TrailMissions.leadsTo(id)
    if not id then return false end
    for _, mission in ipairs(MissionManager:active()) do
        if MissionManager:dataOf(mission).kind == KIND then
            local legend = MissionManager:viewOf(mission).ctx.roles.legend
            while legend do
                if legend.id == id then return true end
                legend = LegendTrail.legendOf(legend.next)
            end
        end
    end
    return false
end

MissionSources:register(SOURCE, {
    events = { "Examined" },
    heard = function(sources, _, e)
        local signal = e.entity and e.entity:get(Discovery.Signal)
        local legend = signal and LegendTrail.legendOf(signal.legend)
        local onto = legend and LegendTrail.onward(legend)
        if not onto or TrailMissions.leadsTo(onto.id) then return end
        -- The next place here is the one this place points at already.
        if onto.system == legend.system and onto.id == legend.next then return end
        sources:offer(SOURCE, { kind = KIND, key = "legend " .. onto.id, given = { legend = onto } })
    end,
})

return TrailMissions
