-- The Contracts screen of the docked station screens: the contracts on the job board that the
-- player's ship may take (each project's `takers`), best paying first, with who posted each and how
-- it pays the player. Deliveries pay when the player sells the item to the station's bid (the
-- Commodities screen), bounties when the player's ship hit the target last before it went; patrols,
-- sweeps and escorts are NPC captains' for now. Data: `PlayerContracts:open` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerContracts = require("Modules.Player.Managers.PlayerContracts")

local C = Style.Color
local F = Style.Font

local Contracts = {}

-- Each kind's chip, and how it pays the player.
local KINDS = {
    haul = { "DELIVERY", C.Holo, "Sell the item to that station's bid: the fee comes on top, a unit." },
    bounty = { "BOUNTY", C.DownInk, "Destroy the ship: paid to whoever hits it last." },
    patrol = { "PATROL", C.Ink2, "NPC captains take these for now." },
    sweep = { "SWEEP", C.Ink2, "NPC captains take these for now." },
    escort = { "ESCORT", C.Ink2, "NPC captains take these for now." },
}
local COLUMNS = { { "Kind", 120 }, { "Contract", nil }, { "Posted by", 220 }, { "Pay", 130, AlignHorizontal.Right } }
local MAX_ROWS = 12

---@param row PlayerContractRow
local function contractRow(row)
    local kind = KINDS[row.kind] or { row.kind:upper(), C.Ink2, "" }
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(50)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setFixedWidth(120)
    Style.chip(kind[1], kind[2])
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Style.sizeOrStretch(nil, 50)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(row.text, 13, row.playable and C.Ink or C.Ink2, F.Medium)
    Style.text(kind[3], 11, C.Ink3, F.Regular)
    Gui:endContainer()
    Style.cell(row.owner, 220, 13, C.Ink2, F.Regular)
    Gui:beginStackContainer()
    Gui:setFixedWidth(130)
    Style.money(row.pay, 14, row.playable and C.UpInk or C.Ink2)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    Gui:endContainer()
    Style.rule()
end

---Draws the Contracts screen into the content area.
---@param ctx DockedContext
function Contracts.draw(ctx)
    local rows = PlayerContracts:open()
    local playable = 0
    for _, row in ipairs(rows) do if row.playable then playable = playable + 1 end end
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("CONTRACTS", 22, C.Ink, F.Semibold)
    Style.beginPanel(nil, nil)
    Style.panelHead("Open to you", string.format("%d, %d you can take now", #rows, playable))
    if #rows == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("No contract on the board is open to you right now.", 14, C.Ink2, F.Regular, 700)
        Gui:endContainer()
    else
        Style.columnHeads(COLUMNS)
        for i = 1, math.min(#rows, MAX_ROWS) do contractRow(rows[i]) end
        if #rows > MAX_ROWS then
            Gui:beginVerticalContainer()
            Gui:setPadding(16, 10)
            Style.text(string.format("and %d more", #rows - MAX_ROWS), 12, C.Ink3, F.Regular)
            Gui:endContainer()
        end
    end
    Style.fill()
    Style.endPanel()
    Gui:endContainer()
end

return Contracts
