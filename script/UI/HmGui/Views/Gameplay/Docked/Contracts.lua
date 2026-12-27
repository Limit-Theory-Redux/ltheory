-- The Contracts screen of the docked station screens: the contracts on the job board that the
-- player's ship may take (each project's `takers`), those taken with Take first and then the best
-- paying, with who posted each and how it pays the player. Deliveries pay when the player sells the
-- item to the station's bid (the Commodities screen), bounties when the player's ship hit the target
-- last before it went, scouting when the player gets to the region first; a patrol, sweep or escort
-- is taken with Take (one at a time) and paid once served. The others can be tracked (Track): they
-- become missions (`ContractMissions`, doc/script/missions.md). Data: `PlayerContracts`
-- (doc/script/player.md).
--
-- The other way round, the player can hire escorts for the ship they fly: an Escort project of the
-- player's (`PlayerContracts:escortMe`), its contract on the board for anyone (or the player's own
-- ships) for the minutes asked, paid out of the money put in.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerContracts = require("Modules.Player.Managers.PlayerContracts")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Look = require("UI.HmGui.Views.Gameplay.Docked.ProjectsLook")
local ContractMissions = require("Modules.Missions.Sources.ContractMissions")

local C = Style.Color
local F = Style.Font

local Contracts = {}

-- Each kind's chip, and how it pays the player.
local KINDS = {
    haul = { "DELIVERY", C.Holo, "Sell the item to that station's bid: the fee comes on top, a unit." },
    bounty = { "BOUNTY", C.DownInk, "Destroy the ship: the pay is split by the damage each did in its last minute." },
    patrol = { "PATROL", C.Warn, "Take it, then stay by the station for its duration.", true },
    sweep = { "SWEEP", C.Warn, "Take it, then stay at the hotspot for its duration.", true },
    escort = { "ESCORT", C.Warn, "Take it, then keep by the ship until it arrives.", true },
    rescue = { "RESCUE", C.DownInk, "Drive its attacker off or destroy it: whoever saves the ship is paid." },
    scout = { "SCOUT", C.Cyan, "Be the first to reach the region." },
    recover = { "RECOVER", C.Holo,
        "Find the wreck in the region and sell its cargo there: the fee comes on top, a unit." },
    photo = { "PHOTO", C.Cyan,
        "Photo mode shows what the picture needs. Take it, then dock at the client. A better shot pays more." },
}
local COLUMNS = { { "Kind", 120 }, { "Contract", nil }, { "Posted by", 220 }, { "Pay", 170, AlignHorizontal.Right },
    { "", 110 } }
-- A contract's row, without its rule.
local ROW_H = 50

---@param ctx DockedContext
---@param row PlayerContractRow
local function contractRow(ctx, row)
    local kind = KINDS[row.kind] or { row.kind:upper(), C.Ink2, "" }
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setFixedWidth(120)
    Style.chip(kind[1], kind[2])
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Style.sizeOrStretch(nil, ROW_H)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(row.text, 13, row.playable and C.Ink or C.Ink2, F.Medium)
    Style.text(kind[3], 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.cell(row.owner, 220, 13, C.Ink2, F.Regular)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(170)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if row.total then
        -- A delivery: the fee a unit, and in all for what your hold can carry of what is still wanted.
        if row.units > 0 then
            Style.money(row.total, 14, C.UpInk)
            local units = string.format("+%d a unit, %d unit%s", row.pay, row.units, row.units == 1 and "" or "s")
            Style.text(units, 11, C.Ink3, F.Regular)
        else
            -- Not one unit fits the hold.
            Style.text("too heavy", 13, C.Ink3, F.Regular)
            Style.text(string.format("+%d a unit", row.pay), 11, C.Ink3, F.Regular)
        end
    else
        Style.money(row.pay, 14, row.playable and C.UpInk or C.Ink2)
    end
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedWidth(110)
    if kind[4] then
        local free = PlayerContracts:current() == nil
        if Style.button("TAKE", 84, 28, free and Style.Button.Primary or Style.Button.Off, 12) then
            if PlayerContracts:accept(row) then ctx.notify("Contract taken: " .. row.text) end
        end
    elseif ContractMissions.trackable[row.kind] then
        -- Followed as a mission: the tracker and the map show where to go.
        local tracked = ContractMissions.missionOf(row.project) ~= nil
        local look = tracked and Style.Button.Off or Style.Button.Plain
        if Style.button(tracked and "TRACKED" or "TRACK", 84, 28, look, 12) and not tracked then
            if ContractMissions.track(row.project, row.kind) then
                ctx.notify("Tracking: " .. row.text)
            else
                ctx.notify("This contract can't be followed now")
            end
        end
    end
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    Gui:endContainer()
    Style.rule()
end

-- The contract the player has taken: what it is, the time on post, and a button to give it up.
---@param ctx DockedContext
local function takenPanel(ctx)
    local contract = PlayerContracts:current()
    if not contract then return end
    Style.beginPanel(nil, 96)
    Style.panelHead("Your contract", contract.kind:upper(), function()
        if Style.button("GIVE UP", 96, 28, Style.Button.Plain, 12) then
            PlayerContracts:abandon()
            ctx.notify("Contract given up.")
        end
    end)
    Gui:beginHorizontalContainer()
    Gui:setPadding(20, 10)
    Gui:setSpacing(24)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local progress = contract.kind == "escort" and "until the ship arrives"
        or string.format("%d of %d s on post", math.floor(contract.onPost), math.floor(contract.duration))
    Style.text(progress, 14, C.Ink, F.Medium)
    Style.money(contract.payout, 14, C.UpInk)
    Gui:endContainer()
    Style.endPanel()
end

-- The escort being set up: its minutes, the money put in and who may take it.
local hire = { minutes = 10, budget = 500, takers = ProjectDefs.Takers.Anyone }

---The player's open Escort project for the ship they fly, if any.
---@return Entity|nil project, ProjectComponent|nil data
local function myEscort()
    local ship = PlayerManager:getShip()
    if not ship then return nil, nil end
    for _, project in ipairs(PlayerContracts:own()) do
        local data = ProjectManager:dataOf(project)
        local mine = data and data.kind == "Escort" and data:isOpen() and data.target and data.target.ward == ship.id
        if mine then return project, data end
    end
    return nil, nil
end

-- Hiring escorts for the ship the player flies.
---@param ctx DockedContext
local function escortPanel(ctx)
    local project, data = myEscort()
    Style.beginPanel(nil, 104)
    Style.panelHead("Hire an escort", "for the ship you fly: a contract on the board, paid out of what you put in")
    Gui:beginHorizontalContainer()
    Gui:setPadding(20, 10)
    Gui:setSpacing(18)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if project and data then
        local left = math.max(0, (data.target.untilTime or 0) - MarketplaceSystem:now())
        Style.text(string.format("Escort hired: %d min left", math.ceil(left / 60)), 14, C.Ink, F.Medium)
        Style.text(string.format("%s · held", data.status), 12, C.Ink3, F.Regular)
        Style.money(data.escrow, 14, C.UpInk)
        Style.text(string.format("paid out %d", math.floor(data.spent or 0)), 12, C.Ink3, F.Regular)
        Style.fill()
        if Style.button("CANCEL", 96, 28, Style.Button.Plain, 12) and PlayerContracts:cancel(project) then
            ctx.notify("Escort called off: what it held came back")
        end
    else
        Style.text("FOR", 11, C.Ink3, F.Medium)
        local minutes = Look.stepper(hire.minutes, { 5 }, 5, 50)
        if minutes then hire.minutes = math.min(minutes, 120) end
        Style.text("min", 12, C.Ink2, F.Regular)
        Style.text("PAY", 11, C.Ink3, F.Medium)
        local budget = Look.stepper(hire.budget, { 100, 500 }, 100, 70)
        if budget then hire.budget = budget end
        local options = { { ProjectDefs.Takers.Anyone, "Anyone" }, { ProjectDefs.Takers.Own, "Own ships" } }
        local takers = Style.segmented(options, hire.takers, nil, 28)
        if takers then hire.takers = takers end
        Style.fill()
        local canPay = PlayerManager:credits() >= hire.budget
        if Style.button("HIRE", 96, 30, canPay and Style.Button.Primary or Style.Button.Off, 13) and canPay then
            if PlayerContracts:escortMe(hire.minutes * 60, hire.budget, hire.takers) then
                ctx.notify(string.format("Escort contract posted: %d min, %d held", hire.minutes, hire.budget))
            else
                ctx.notify("No escort could be posted")
            end
        end
    end
    Gui:endContainer()
    Style.endPanel()
end

---Draws the Contracts screen into the content area.
---@param ctx DockedContext
function Contracts.draw(ctx)
    -- The contracts to take (patrols, sweeps, escorts) first, so they show without scrolling; then by pay.
    local rows = PlayerContracts:open()
    local function taken(row) return (KINDS[row.kind] or {})[4] and 1 or 0 end
    table.sort(rows, function(a, b)
        if taken(a) ~= taken(b) then return taken(a) > taken(b) end
        return a.pay > b.pay
    end)
    local playable = 0
    for _, row in ipairs(rows) do if row.playable then playable = playable + 1 end end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("CONTRACTS", 22, C.Ink, F.Semibold)
    takenPanel(ctx)
    escortPanel(ctx)
    Style.beginPanel(nil, nil)
    local note = playable == #rows and string.format("%d", #rows)
        or string.format("%d, %d you can take now", #rows, playable)
    Style.panelHead("Open to you", note)
    if #rows == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("No contract on the board is open to you right now.", 14, C.Ink2, F.Regular, 700)
        Gui:endContainer()
    else
        -- As many as fit under the panels above (one taken, Hire an escort); the wheel scrolls the rest.
        Style.columnHeads(COLUMNS)
        local first, last = Style.beginList("contracts", #rows, ROW_H + 1)
        for i = first, last do contractRow(ctx, rows[i]) end
        Style.endList("contracts")
    end
    Style.endPanel()
    Gui:endContainer()
end

return Contracts
