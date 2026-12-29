-- The Loadout screen's store, the column on its right: the modules the station sells (`PlayerRefit.offers`), each
-- with its maker, its price (red when the player can't pay it) and its size, and "no room" when no slot of the
-- ship takes it. The mining lasers the player found are listed before them, each with its year, as theirs (with the
-- health left in a worn one) or in use on one of their ships. Chips narrow it to one group of modules; a slot
-- picked on the ship narrows it to what fits there, until "Show all", with a line on what that slot leaves to
-- another of the ship's. A press on a module puts it on offer (`LoadoutPick.offer`), and holds it to be dragged
-- onto a slot (`LoadoutDrag`).

local FitRules = require("Modules.Fitting.FitRules")
local FittingComponents = require("Modules.Fitting.Components")
local FittingData = require("Modules.Fitting.FittingData")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerRefit = require("Modules.Player.Managers.PlayerRefit")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local LoadoutPick = require("UI.HmGui.Views.Gameplay.Docked.LoadoutPick")
local LoadoutDrag = require("UI.HmGui.Views.Gameplay.Docked.LoadoutDrag")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor

local LoadoutStore = {}

-- The column's width, with its border.
LoadoutStore.WIDTH = 340
local LIST = "loadout.store"
local PAD = 14
-- A row's height, without its border and the gap under it.
local ROW_H, ROW_GAP = 46, 4
local BADGE = 32
local CHIP_H, CHIP_GAP, CHIPS_A_LINE = 24, 5, 4

-- The group shown; nil for all of them.
local group = nil

---Shows one group's modules; nil: all.
---@param id string|nil
function LoadoutStore.showGroup(id)
    group = id
end

---The offers listed: of the slot the store is narrowed to, else of the group shown.
---@param offers RefitOffer[]
---@param slot HullSlot|nil
---@return RefitOffer[]
function LoadoutStore.listed(offers, slot)
    local data, list = FittingData.get(), {}
    for _, offer in ipairs(offers) do
        local shown
        if slot then
            shown = FitRules.fits(data, slot, offer.design)
        else
            shown = not group or LoadoutLook.ofType(offer.design.type) == group
        end
        if shown then list[#list + 1] = offer end
    end
    return list
end

---What a slot doesn't take as the ship has a slot of its own for it, as a player reads it; nil for nothing.
---@param slot HullSlot
---@return string|nil
function LoadoutStore.leftOut(slot)
    if not slot.refuses then return nil end
    local types, names = FittingData.get().types, {}
    for moduleType in pairs(slot.refuses) do names[#names + 1] = types[moduleType].name:lower() end
    table.sort(names)
    return "In slots of their own: " .. table.concat(names, ", ") .. "."
end

---@param label string
---@param color Color|nil Its dot's
---@param on boolean
---@return boolean clicked
local function groupChip(label, color, on)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(CHIP_H)
    Gui:setPadding(8, 0)
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hover = Style.hover()
    Gui:setBackgroundColor(on and C.HoloDim or (hover and C.Raise or C.Clear))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(on and C.Cyan or C.Line)
    if color then
        Gui:circle(color, false)
        Gui:setFixedSize(7, 7)
    end
    Style.text(label, 12, on and C.Cyan or C.Ink2, F.Medium)
    Gui:endContainer()
    return hover and Style.pressed()
end

---The groups with something on offer, all of them first.
---@param offers RefitOffer[]
---@return { id: string|nil, name: string }[]
local function groupsOf(offers)
    local has, list = {}, { { id = nil, name = "All" } }
    for _, offer in ipairs(offers) do has[LoadoutLook.ofType(offer.design.type)] = true end
    for _, entry in ipairs(LoadoutLook.Groups) do
        if has[entry.id] then list[#list + 1] = entry end
    end
    return list
end

---@param offers RefitOffer[]
---@param state LoadoutPick
local function chips(offers, state)
    local groups = groupsOf(offers)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 10)
    Gui:setSpacing(CHIP_GAP)
    for from = 1, #groups, CHIPS_A_LINE do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(CHIP_GAP)
        for i = from, math.min(#groups, from + CHIPS_A_LINE - 1) do
            local entry = groups[i]
            local on = not state.fitsOf and group == entry.id
            if groupChip(entry.name, entry.id and Group[entry.id], on) then
                group, state.fitsOf = entry.id, nil
            end
        end
        Gui:endContainer()
    end
    Gui:endContainer()
end

---The line over the list: the slot it is narrowed to, with a way back to everything, and what goes elsewhere.
---@param slot HullSlot|nil
---@param state LoadoutPick
local function narrowed(slot, state)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(PAD, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if slot then
        local slotType = FittingData.get().slotTypes[slot.type]
        Style.text("What fits:", 12, C.Ink3, F.Regular)
        Style.gap(5, nil)
        Style.text(string.format("%s, size %s", slotType and slotType.name or slot.type,
            LoadoutLook.sizeLetter(slot.size)), 12, C.Cyan, F.Medium)
        Style.fill()
        if Style.button("Show all", nil, 22, Style.Button.Plain, 12) then state.fitsOf = nil end
    else
        Style.text("Click a slot to see only what fits there.", 12, C.Ink3, F.Regular)
    end
    Gui:endContainer()
    local leftOut = slot and LoadoutStore.leftOut(slot)
    if not leftOut then return end
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setFixedHeight(22)
    Style.text(leftOut, 11.5, C.Ink3, F.Regular)
    Gui:endContainer()
end

---What it costs, red when the player can't pay it; a laser they found is theirs, or in use on a ship.
---@param offer RefitOffer
---@param credits number
local function price(offer, credits)
    if not offer.found then
        return Style.money(offer.price, 13, offer.price > credits and C.DownInk or C.Ink)
    end
    local stored, left = offer.found.state == "stored", offer.found.condition
    local yours = left and string.format("yours, %d%%", math.floor(left * 100 + 0.5)) or "yours"
    Style.text(stored and yours or "in use", 13, stored and C.UpInk or C.Ink3, F.Medium)
end

---@param offer RefitOffer
---@param ship Entity
---@param credits number
---@param on boolean Whether it is the one on offer
---@return boolean pressed
local function storeRow(offer, ship, credits, on)
    local design = offer.design
    local groupId, icon = LoadoutLook.ofType(design.type)
    local fits = #PlayerRefit.slotsFor(ship, design) > 0
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(8, 0)
    Gui:setSpacing(9)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hover = Style.hover()
    Gui:setBackgroundColor(on and C.HoloDim or Color(1, 1, 1, hover and 0.04 or 0.015))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(on and C.Cyan or (hover and C.Line2 or C.Line3))
    LoadoutLook.beginDiamond(BADGE, Group[groupId], icon, not fits, false)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setSpacing(3)
    Gui:setFixedWidth(0)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setClipping(true)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(4)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(design.archetype, 13, fits and C.Ink or C.Ink2, F.Medium)
    Style.text(string.format("v%.1f", design.revision), 11, C.Ink2, F.Number)
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Style.text(offer.found and string.format("%s · Y%d", design.maker, design.year) or design.maker, 11.5, C.Ink3,
        F.Regular)
    if not fits then Style.text("no room", 11.5, C.DownInk, F.Regular) end
    Gui:endContainer()
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    price(offer, credits)
    local rank = LoadoutLook.sizeRank(design.size)
    LoadoutLook.pips(rank, rank)
    Gui:endContainer()
    Gui:endContainer()
    return hover and Style.pressed()
end

---Draws the store beside the ship, as high as the room it is given.
---@param station Entity|nil
---@param ship Entity
---@param state LoadoutPick
function LoadoutStore.draw(station, ship, state)
    local offers = station and Cache.get(LIST .. ":" .. station.id, PlayerRefit.offers, station) or {}
    local slots = ship:get(FittingComponents.Slots)
    local slot = state.fitsOf and slots and slots:getSlot(state.fitsOf) or nil
    local listed, credits = LoadoutStore.listed(offers, slot), PlayerManager:credits()
    -- A row's border is outside its height.
    local rowH = ROW_H + 2 * Style.borderSize(1) + ROW_GAP
    Style.beginPanel(LoadoutStore.WIDTH, nil)
    Style.panelHead("Store", nil, function()
        Style.text(string.format("Outfitter · %d lines", #offers), 12, C.Ink3, F.Regular)
    end)
    chips(offers, state)
    Style.rule()
    narrowed(slot, state)
    Gui:beginVerticalContainer()
    Gui:setFixedHeight(0)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setPadding(10, 0)
    local first, last = Style.beginList(LIST, #listed, rowH)
    Gui:setSpacing(ROW_GAP)
    for i = first, last do
        local offer = listed[i]
        if storeRow(offer, ship, credits, state.offer == PlayerRefit.keyOf(offer.design)) then
            LoadoutPick.offer(state, ship, offer.design)
            LoadoutDrag.press(offer)
        end
    end
    if #listed == 0 then Style.placeholder("This station sells nothing for this slot.", 280) end
    Style.endList(LIST)
    Gui:endContainer()
    Style.rule()
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 10)
    Style.wrapped(string.format("Pick a module, or drag it onto a lit slot. The station buys what comes out for "
        .. "%d%% of its price, less for damage.", math.floor(PlayerRefit.WORTH * 100 + 0.5)), 11.5, C.Ink3, F.Regular,
        LoadoutStore.WIDTH - 2 * PAD - 2)
    Gui:endContainer()
    Style.endPanel()
end

return LoadoutStore
