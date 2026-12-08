local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSteps = require("Modules.Missions.Managers.MissionSteps")

-- Design: doc/script/missions.md

---What the HUD, the map and the Missions panel show of a mission, read from it: its title, the step
---being done and how far it is, how many steps are still to come and how many of them are hidden,
---and what the step marks. Reads only; nothing here changes a mission.
---@class MissionHud
local MissionHud = {}

---@class MissionLine
---@field mission Entity
---@field title string
---@field source string "tutorial", "lead" or "contract"
---@field status string
---@field step string|nil The current step's line
---@field progress number|nil 0 to 1, for a step done bit by bit
---@field done integer Steps done
---@field shown integer Steps known to the player: the done ones, the current one and those not hidden
---@field hidden integer Steps still to come that are hidden
---@field mark MissionMark|nil Where the current step points
---@field label string|nil The mark's short line

---@param mission Entity
---@return MissionLine|nil
function MissionHud.lineOf(mission)
    local data = MissionManager:dataOf(mission)
    if not data then return nil end
    local view = data:isActive() and MissionManager:viewOf(mission) or nil
    local line = { mission = mission, source = data.source, status = data.status, done = 0, shown = 0, hidden = 0 }
    for i, step in ipairs(data.steps) do
        if step.done then line.done = line.done + 1 end
        if step.hidden and not step.done and i > data.current then
            line.hidden = line.hidden + 1
        else
            line.shown = line.shown + 1
        end
    end
    -- An ended mission keeps no roles: its title is the one it had when it ended.
    if not view then
        line.title = data.title or data.kind
        return line
    end
    line.title = MissionManager:title(view)
    local step = view.data:currentStep()
    if step then
        local kind = MissionSteps.get(step.kind)
        line.step = MissionManager:stepText(view, step)
        line.progress = kind.progress and kind.progress(step, view) or nil
        line.mark = kind.mark and kind.mark(step, view) or nil
        line.label = line.mark and (step.role and MissionManager:fill(view, "{role}", step) or line.step) or nil
    end
    return line
end

return MissionHud
