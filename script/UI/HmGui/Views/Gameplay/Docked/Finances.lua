-- The Finances screen of the docked station screens: the player's credits over time (a line of the
-- balance, and what came in and went out in the last hour), the ledger by category since the game
-- began (sales, purchases, ships, projects, patrol pay...) with each category's share, and what each
-- of the player's ships has earned. Data: `PlayerFinancesSystem` and `PlayerFleet`
-- (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerFinancesSystem = require("Modules.Player.Systems.PlayerFinancesSystem")

local C = Style.Color
local F = Style.Font

local Finances = {}

-- The window of the "last hour" totals, in economy seconds.
local WINDOW_S = 3600
local SHARE_W = 180
local COLUMNS = { { "Category", nil }, { "In", 150, AlignHorizontal.Right }, { "Out", 150, AlignHorizontal.Right },
    { "", 40 }, { "Share", SHARE_W } }

---The categories' names as the ledger books them, in words.
local NAMES = {
    sales = "Sales", purchases = "Purchases", ships = "Ships", projects = "Projects",
    patrol = "Security pay", loot = "Loot", wages = "Wages", income = "Income",
    harbour = "Harbour fees", taxes = "Taxes", living = "Living", provisions = "Provisions", defense = "Defense",
    fines = "Fines and bounties",
}

---@param category string
---@return string
local function nameOf(category)
    return NAMES[category] or (category:sub(1, 1):upper() .. category:sub(2))
end

---A labelled figure: a small dim label over an amount.
---@param label string
---@param amount number
---@param color Color
local function figure(label, amount, color)
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    Style.text(label:upper(), 11, C.Ink3, F.Medium)
    Style.money(amount, 20, color)
    Gui:endContainer()
end

local function drawOverTime()
    local samples = PlayerFinancesSystem:history()
    local balances, earned, spent = {}, 0, 0
    local last = samples[#samples]
    for _, sample in ipairs(samples) do
        balances[#balances + 1] = sample.balance
        if last and last.at - sample.at < WINDOW_S then earned, spent = earned + sample.earned, spent + sample.spent end
    end
    Style.beginPanel(nil, 210)
    Style.panelHead("Over time", string.format("a sample a minute, the last %d", #samples))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(20, 16)
    Gui:setSpacing(40)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    figure("Credits", PlayerManager:credits(), C.Ink)
    figure("In, last hour", earned, earned > 0 and C.UpInk or C.Ink2)
    figure("Out, last hour", spent, spent > 0 and C.DownInk or C.Ink2)
    figure("Net, last hour", earned - spent, earned >= spent and C.UpInk or C.DownInk)
    Style.fill()
    if #balances >= 2 then
        Style.sparkline(balances, 520, 110)
    else
        Style.text("The line starts after a minute.", 13, C.Ink3, F.Italic)
    end
    Gui:endContainer()
    Style.endPanel()
end

---@param rows { category: string, amount: number }[]
local function drawLedger(rows)
    local total = 0
    for _, row in ipairs(rows) do total = total + math.abs(row.amount) end
    Style.beginPanel(nil, nil)
    Style.panelHead("Ledger", "by category, since the game began")
    if #rows == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("Nothing booked yet: trades, ships bought, projects funded and contracts paid show here.",
            14, C.Ink2, F.Regular, 700)
        Gui:endContainer()
    else
        Style.columnHeads(COLUMNS)
        for _, row in ipairs(rows) do
            local incoming = row.amount > 0
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(40)
            Gui:setPadding(16, 0)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.cell(nameOf(row.category), nil, 14, C.Ink, F.Medium)
            Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
            for _, side in ipairs({ incoming, not incoming }) do
                Gui:beginStackContainer()
                Gui:setFixedWidth(150)
                if side then Style.money(math.abs(row.amount), 14, incoming and C.UpInk or C.DownInk) end
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                Gui:endContainer()
            end
            Style.gap(40, 0)
            local share = total > 0 and math.abs(row.amount) / total or 0
            Gui:beginHorizontalContainer()
            Gui:setFixedSize(SHARE_W, 6)
            Gui:setBackgroundColor(C.Raise)
            Style.rect(math.max(1, math.floor(SHARE_W * share)), 6, incoming and C.Up or C.Down)
            Gui:endContainer()
            Gui:endContainer()
            Style.rule()
        end
    end
    Style.fill()
    Style.endPanel()
end

local function drawFleet()
    local ships = PlayerFleet:ships()
    Style.beginPanel(420, nil)
    Style.panelHead("Your ships' earnings", string.format("%d", #ships))
    if #ships == 0 then
        Gui:beginVerticalContainer()
        Gui:setPadding(20, 18)
        Style.wrapped("No ships beside the one you fly.", 14, C.Ink2, F.Regular, 360)
        Gui:endContainer()
    end
    for _, row in ipairs(ships) do
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(40)
        Gui:setPadding(16, 0)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.cell(row.name, nil, 14, C.Ink, F.Medium)
        Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
        Style.money(row.earned, 14, row.earned > 0 and C.UpInk or C.Ink2)
        Gui:endContainer()
        Style.rule()
    end
    Style.fill()
    Style.endPanel()
end

---Draws the Finances screen into the content area.
---@param ctx DockedContext
function Finances.draw(ctx)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    Style.text("FINANCES", 22, C.Ink, F.Semibold)
    drawOverTime()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(16)
    drawLedger(PlayerFinancesSystem:categories())
    drawFleet()
    Gui:endContainer()
    Gui:endContainer()
end

return Finances
