local Registry = require("Core.ECS.Registry")
local NameComponent = require("Modules.Core.Components.NameComponent")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local EntityName = require("Shared.Helpers.EntityName")
local MissionDefs = require("Shared.Definitions.MissionDefs")
local PhotoSubjectDefs = require("Shared.Definitions.PhotoSubjectDefs")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSteps = require("Modules.Missions.Managers.MissionSteps")
-- Battles are told by who fired just now: it listens from the start of the game.
require("Modules.Cameras.Managers.BattleWatch")

-- Design: doc/script/missions.md

---Photo commissions: a station pays for a picture of a world, a star, a station, a storm or a battle
---(`PhotoProjectSystem`, `PhotoSubjectDefs`). The player tracks one on the Contracts screen, takes the
---picture in photo mode and docks at the station with it. A picture is judged when it is taken
---(`judgeShot`): every running commission for what it shows, the best passing shot kept until it is
---handed in. A better picture pays more.
---@class PhotoMissions
local PhotoMissions = {}

local KIND = "PhotoCommission"
-- Verdicts the note after a shot lists.
local MAX_LINES = 3

---@class PhotoRecord
---@field score number 0 to 1
---@field path string The picture's file
---@field at number Simulated time it was taken

---The project's data and its contract while it is open.
---@param project Entity|nil
---@return ProjectComponent|nil data
---@return table|nil contract
local function openContract(project)
    local data = project and Registry:hasEntity(project)
        and require("Modules.Projects.Managers.ProjectManager"):dataOf(project) or nil
    if not data or not data:isOpen() then return nil, nil end
    return data, data.contract
end

---What a commission asks for, in words: "Kepler III, a terran world", "an ion storm".
---@param contract table A project's `photo` contract
---@return string
function PhotoMissions.describe(contract)
    local def = PhotoSubjectDefs.get(contract.subject)
    if not def then return "a picture" end
    local entity = contract.entity and Registry:alive(contract.entity)
    local name
    local named = entity and entity:get(NameComponent)
    local own = named and named:getOwnName()
    if own then
        local kind = require("Shared.Query.QueryKinds").get(def.form == "station" and "station" or "body")
        name = kind.props.name.get(entity)
        -- A body known only by its kind adds nothing to the words for the subject.
        if def.form == "body" and name ~= own then name = nil end
    end
    return PhotoSubjectDefs.describe(def, name)
end

---A mission's `Photograph` step: it keeps the picture to hand in.
local function photoStep(data)
    for _, step in ipairs(data.steps) do
        if step.kind == "Photograph" then return step end
    end
end

---The picture a commission's mission has to hand in.
---@param mission Entity
---@return PhotoRecord|nil
function PhotoMissions.recordOf(mission)
    local data = MissionManager:dataOf(mission)
    local step = data and photoStep(data)
    return step and step.photo or nil
end

---Keeps a passing picture if it beats the one kept. The first one ends the time limit: only the
---station's end does from then on, for as long as the mission holds the picture.
---@return boolean kept
local function keep(view, projectData, contract, verdict, path)
    local step = photoStep(view.data)
    if step.photo and verdict.score <= step.photo.score then return false end
    if not step.photo then
        step.timeLimit = projectData.failIf
        projectData.failIf = { "Gone", entity = contract.station }
        projectData.note = "picture taken"
    end
    step.photo = {
        score = verdict.score, path = path,
        at = require("Modules.Economy.Systems.MarketplaceSystem"):now(),
    }
    return true
end

---A commission given up after a picture passed gets its time limit back: left open for good, it would
---hold its station's money and its place for commissions.
WorldEvents:subscribe("MissionEnded", function(e)
    if e.missionKind ~= KIND or e.outcome ~= "dropped" then return end
    local view = MissionManager:viewOf(e.mission)
    local step = view and photoStep(view.data)
    if not step or not step.photo or not step.timeLimit then return end
    local data = openContract(view.ctx.roles.contract)
    if data then data.failIf, data.note = step.timeLimit, nil end
end)

local function capitalised(text)
    return (text:gsub("^%l", string.upper))
end

---A running commission: its mission's view, its project's data and contract, and what it asks for.
---@class PhotoCommission
---@field mission Entity
---@field view MissionView
---@field project ProjectComponent
---@field contract table
---@field def PhotoSubjectDef

---The running commissions, oldest first.
---@return PhotoCommission[]
local function commissions()
    local out = {}
    for _, mission in ipairs(MissionManager:active()) do
        local data = MissionManager:dataOf(mission)
        if data and data.kind == KIND then
            local view = MissionManager:viewOf(mission)
            local project, contract = openContract(view and view.ctx.roles.contract)
            local def = contract and PhotoSubjectDefs.get(contract.subject)
            if def then
                out[#out + 1] = { mission = mission, view = view, project = project, contract = contract, def = def }
            end
        end
    end
    return out
end

---The one judging of a commission's subject, for the live check and the picture alike.
---@param shot PhotoShot
---@param c PhotoCommission
---@return PhotoVerdict
local function judge(shot, c)
    local entity = c.contract.entity and Registry:alive(c.contract.entity)
    return require("Modules.Cameras.Managers.PhotoScene").judge(shot, c.def, entity)
end

---What photo mode shows of the commission it goes by.
---@class PhotoAim
---@field subject string What the picture is of
---@field verdict PhotoVerdict What a picture taken now would be
---@field other boolean Not the tracked mission's, but the one the picture would pass for
---@field def PhotoSubjectDef
---@field entity Entity|nil The thing a body's or station's commission names
---@field client string Who pays
---@field pay integer What a picture taken now would be paid, 0 while it would not pass
---@field most integer What a perfect one is paid
---@field kept { score: number, pay: integer }|nil The picture held to hand in

---What the camera sees now, for photo mode's live check: the tracked commission's subject. With no
---commission tracked, that of the one whose subject is in the picture, else of the oldest. While the picture
---would not pass for that one but would for another, it is the other's, and with one tracked marked `other`.
---Nil without a commission.
---@return PhotoAim|nil
function PhotoMissions.aim()
    local running = commissions()
    if #running == 0 then return nil end
    local tracked = require("Modules.Missions.Systems.MissionSystem"):tracked()
    local chosen
    for _, c in ipairs(running) do
        if tracked and c.mission.id == tracked.id then chosen = c end
    end
    local shot = require("Modules.Cameras.Managers.PhotoScene").shot()
    local pick = chosen or running[1]
    local verdict = judge(shot, pick)
    for _, c in ipairs(running) do
        if verdict.ok then break end
        if c ~= pick then
            local seen = judge(shot, c)
            -- The tracked one gives way to a passing picture only.
            if seen.ok or not chosen and seen.fill > verdict.fill then pick, verdict = c, seen end
        end
    end
    local photoPay = require("Modules.Projects.Managers.ProjectMethods").photoPay
    local record = PhotoMissions.recordOf(pick.mission)
    return {
        subject = capitalised(PhotoMissions.describe(pick.contract)), verdict = verdict,
        other = chosen ~= nil and pick ~= chosen,
        def = pick.def, entity = pick.contract.entity and Registry:alive(pick.contract.entity) or nil,
        client = EntityName.of(pick.contract.station, "the client"),
        pay = verdict.ok and photoPay(pick.project, verdict.score) or 0, most = photoPay(pick.project, 1),
        kept = record and { score = record.score, pay = photoPay(pick.project, record.score) } or nil,
    }
end

---Whether the picture being taken shows what a running commission asks for, good enough or not.
---@return boolean
function PhotoMissions.inPicture()
    local shot
    for _, c in ipairs(commissions()) do
        shot = shot or require("Modules.Cameras.Managers.PhotoScene").shot()
        if judge(shot, c).fill > 0 then return true end
    end
    return false
end

---Judges the picture being taken for every running commission and keeps what passes.
---@param path string The file it is saved to, "" if it isn't
---@return string|nil text A line a commission, to show; nil without one
function PhotoMissions.judgeShot(path)
    local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
    local shot
    local passed, failed, kept = {}, {}, {}
    for _, c in ipairs(commissions()) do
        shot = shot or require("Modules.Cameras.Managers.PhotoScene").shot()
        local verdict = judge(shot, c)
        local subject = PhotoMissions.describe(c.contract)
        if not verdict.ok then
            failed[#failed + 1] = capitalised(subject) .. ": " .. verdict.reason
        else
            local percent = verdict.score * 100
            if keep(c.view, c.project, c.contract, verdict, path) then
                passed[#passed + 1] = string.format("For %s: %.0f%%, pays %d", subject, percent,
                    ProjectMethods.photoPay(c.project, verdict.score))
                kept[#kept + 1] = { mission = c.mission, score = verdict.score, path = path }
            else
                passed[#passed + 1] = string.format("For %s: %.0f%%, your %.0f%% picture stays", subject, percent,
                    photoStep(c.view.data).photo.score * 100)
            end
        end
    end
    -- Told after the loop: a mission moves on as it hears of its picture.
    for _, payload in ipairs(kept) do WorldEvents:report("PhotoTaken", payload) end

    for _, line in ipairs(failed) do passed[#passed + 1] = line end
    if #passed == 0 then return nil end
    if #passed > MAX_LINES then
        local more = #passed - MAX_LINES
        for i = #passed, MAX_LINES + 1, -1 do passed[i] = nil end
        passed[#passed + 1] = string.format("and %d more", more)
    end
    return table.concat(passed, "\n")
end

-- Steps ----------------------------------------------------------------------------------------------

---How a commission whose project is over ends.
local function endOf(project)
    local data = project and Registry:hasEntity(project)
        and require("Modules.Projects.Managers.ProjectManager"):dataOf(project) or nil
    return data and data.status == "failed" and "failed" or "closed"
end

-- A passing picture of what the commission asks for.
MissionSteps.register("Photograph", {
    events = { "PhotoTaken", "ProjectEnded" },
    prepare = function(step, view)
        local _, contract = openContract(view.ctx.roles.contract)
        if contract then
            step.text = "Photograph " .. PhotoMissions.describe(contract)
                .. ": get near, then open photo mode ({key.PhotoToggle})"
        end
    end,
    heard = function(_, view, kind, e)
        if kind == "PhotoTaken" then return e.mission.id == view.entity.id and "done" or nil end
        local project = view.ctx.roles.contract
        return project and e.project.id == project.id and endOf(project) or nil
    end,
    check = function(step, view)
        if step.photo then return "done" end
        local project = view.ctx.roles.contract
        if not openContract(project) then return endOf(project) end
    end,
    roles = function() return {} end,
    mark = function(_, view)
        local _, contract = openContract(view.ctx.roles.contract)
        if not contract then return nil end
        local def = PhotoSubjectDefs.get(contract.subject)
        if def and def.form == "storm" then
            local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
            local here = ship and require("Shared.Query.QueryKinds").positionOf(ship)
            local storm = require("Modules.Cameras.Managers.PhotoScene").nearestStorm(here)
            return storm and { position = Position(storm.x, storm.y, storm.z), radius = storm.storm.radius } or nil
        end
        local entity = contract.entity and Registry:alive(contract.entity)
        if not entity then return nil end
        return { entity = entity, position = require("Shared.Query.QueryKinds").positionOf(entity) }
    end,
    text = "Take the picture",
})

---Pays for the kept picture, docked at the client.
local function handIn(step, view)
    local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
    local station = PlayerDockingSystem:isDocked() and PlayerDockingSystem:station()
    local client = view.ctx.roles[step.role]
    if not station or not client or station.id ~= client.id then return nil end
    local project = view.ctx.roles.contract
    if not openContract(project) then return endOf(project) end
    local record = PhotoMissions.recordOf(view.entity)
    local paid = require("Modules.Projects.Managers.ProjectMethods").payPhoto(project,
        require("Modules.Player.Managers.PlayerManager"):getShip(), record and record.score or 0)
    step.text = string.format("Paid %d credits for the picture", paid)
    return "done"
end

-- The picture handed to the client, docked there.
MissionSteps.register("HandIn", {
    events = { "Docked" },
    heard = function(step, view, _, e)
        if e.ship ~= require("Modules.Player.Managers.PlayerManager"):getShip() then return nil end
        return handIn(step, view)
    end,
    check = handIn,
    mark = function(step, view)
        local position = MissionSteps.positionOf(view, step.role)
        return position and { entity = MissionSteps.thing(view, step.role), position = position } or nil
    end,
    text = "Hand the picture in at {role}",
})

MissionDefs.register({
    id = KIND, source = "contract", title = "{contract}", lost = "closed",
    text = "Photo mode ({key.PhotoToggle}) lists what the picture still needs. Take it ({key.PhotoHiResShot}), then "
        .. "dock at {station} to be paid: half the pay for any that passes, up to all of it for a better one.",
    roles = {
        { name = "contract", keep = true,
            select = { kind = "contract", where = { { "contractKind", oneOf = { "photo" } } } } },
        { name = "station", keep = true,
            select = { kind = "station", where = { { "it", is = { role = "contract", prop = "target" } } } } },
    },
    steps = {
        { kind = "Photograph", role = "contract" },
        { kind = "Dock", role = "station" },
        { kind = "HandIn", role = "station" },
    },
})

return PhotoMissions
