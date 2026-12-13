local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local Factions = require("Modules.NPC.Factions")
local FactionRanks = require("Modules.NPC.FactionRanks")
local PlayerFactories = S.PlayerFactories
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local button = StationFrame.button
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

------------------------------------------------------------------------------
-- FACTIONS
--
-- Left: the dock owner's gear line, your rank and merit with it, and its
-- four fittings: handed over, for sale, or the rank each needs. Right: your
-- rank with every realm and clan.

---@param faction string
---@return Color
local function factionColor(faction)
    local r, g, b = Factions.color(faction)
    return Color(r, g, b, 1)
end

--- Merit towards the next rank, as "12 / 36" and a share.
---@param faction string
---@return string, number
local function progress(faction)
    local merit, nextAt = FactionRanks:meritOf(faction), FactionRanks:nextAt(faction)
    if not nextAt then return string.format("%d merit", math.floor(merit)), 1 end
    return string.format("%d / %d merit", math.floor(merit), nextAt), merit / nextAt
end

---@param faction string
---@param rank integer
---@return string
local function rankText(faction, rank)
    if rank == 0 then return "No rank" end
    return string.format("Rank %d  ·  %s", rank, FactionRanks:title(faction, rank) or "")
end

--- One line: the rank on the left, the merit on the right, in one font,
--- each in a cell of its own so they never run into each other.
---@param width number
---@param faction string
---@param rank integer
---@param size number
---@param color Color the rank's
local function rankLine(width, faction, rank, size, color)
    local said = progress(faction)
    local meritW = math.floor(size * 10)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    cell(width - meritW, rankText(faction, rank), F.BODY_SEMI, size, color)
    cell(meritW, said, F.BODY_SEMI, size, C.DIM, RIGHT)
    Gui:endContainer()
end

---@param _station Entity
---@param W number
---@param H number
local function factions(_station, W, H)
    local dock = game().docked
    local faction = dock and dock.faction or ""
    local gear = FactionRanks.gear(faction)
    local key = stationKey()
    local hangar = key and PlayerFactories:hangar(key)
    local sideW = 460
    local mainW = W - sideW - 24
    local rank = FactionRanks:rankOf(faction)
    local given = FactionRanks.awarded[faction] or 0

    StationFrame.panel(mainW, H)
    local line = FactionRanks.lineOf(faction)
    StationFrame.titleBar(Factions.name(faction),
        line and (line:sub(1, 1):upper() .. line:sub(2) .. " gear") or nil)
    -- (top: the gear table follows right under it)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(12))
    if #gear == 0 then
        txt("Nothing to offer.", F.BODY, 15, C.DIM)
        Gui:endContainer()
        StationFrame.endPanel()
    else
        local _, share = progress(faction)
        rankLine(mainW - 40, faction, rank, 17, factionColor(faction))
        StationFrame.bar(mainW - 40, 8, share, factionColor(faction))
        txt("Earn merit with their contracts, and by cashing bounty vouchers at their stations.", F.BODY, 13, C.DIM)
        Gui:endContainer()

        StationFrame.columns({ { 70, "RANK" }, { mainW - 40 - 70 - 140 - 130 - 48, "FITTING" },
            { 140, "PRICE", RIGHT }, { 130, "" } })
        for _, f in ipairs(gear) do
            local need = f.rank or 1
            StationFrame.row(64, false, 20, 16)
            cell(70, tostring(need), F.MONO, 16, rank >= need and C.TEXT or C.DIM)
            StationFrame.itemTwoLine(mainW - 40 - 70 - 140 - 130 - 48, f.itemId, f.description or "", 40)
            local can, why = FactionRanks:canBuy(faction, f)
            if rank < need then
                -- Locked: what it will cost, and the rank it needs
                cell(140, StationFrame.credits(FactionRanks.price(f)), F.MONO, 14, C.DIM, RIGHT)
                cell(130, FactionRanks:title(faction, need) or "", F.BODY_SEMI, 13, C.DIM, RIGHT)
            else
                local price = FactionRanks.price(f)
                cell(140, StationFrame.credits(price), F.MONO, 14, can and C.AMBER or C.DIM, RIGHT)
                if need > given then
                    cell(130, "Owed", F.BODY_SEMI, 13, C.GREEN, RIGHT)
                elseif button("BUY", { width = 130, height = 30, size = 12, enabled = can and hangar ~= nil }) then
                    local ok, reason = FactionRanks:buy(faction, f, hangar)
                    notify(ok and string.format("%s bought: in your storage here.", f.displayName)
                        or ("Cannot buy it: " .. (reason or "no")), ok, ok and "trade_buy" or nil)
                end
            end
            StationFrame.endRow()
            if rank >= need and not can and why then
                txt("  " .. why, F.BODY, 12, C.RED)
            end
        end
        StationFrame.endPanel()
    end

    -- Every realm and clan
    StationFrame.panel(sideW, H)
    StationFrame.titleBar("YOUR RANKS")
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(14))
    for _, polity in ipairs(Factions.polities().list) do
        local r = FactionRanks:rankOf(polity.id)
        local _, share = progress(polity.id)
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setSpacing(px(4))
        txt(polity.name, F.BODY_SEMI, 15, factionColor(polity.id))
        rankLine(sideW - 40, polity.id, r, 13, C.SUB)
        StationFrame.bar(sideW - 40, 6, share, factionColor(polity.id))
        Gui:endContainer()
    end
    Gui:endContainer()
    StationFrame.endPanel()
end

return factions
