-- The Ship overview's loadout column, read only: the ship's slots as the Loadout screen lists them
-- (`Loadout.rows`), by section. Hardpoints show each weapon with its mount and the weapon group that
-- fires it, then a line for the groups (the wheel picks, the trigger fires); engines and systems each
-- module with its maker, health and size, the capacitor with its banks; and last the hold. Hovering a
-- row lights its pin on the ship column, and the other way round. Refit opens the Loadout screen.
-- Data: `PlayerShipInfo:summary`, the ship's `SlotsComponent`.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor

local ShipOverviewLoadout = {}

local PAD = 20
local ROW_H = 46
local NUMBER = 20
-- A capacitor bank's bar: its row (padding, name, bar, charge) fits the column the screen leaves.
local BANK_W = 180

-- What each group kind is called on the groups' line.
local KIND_NAMES = { guns = "guns", missiles = "missiles", mining = "mining laser" }

---A weapon group's number in a ring.
---@param n integer
---@param picked boolean
local function groupNumber(n, picked)
    Gui:beginStackContainer()
    Gui:setFixedSize(NUMBER, NUMBER)
    Gui:ring(picked and C.Cyan or C.Ink3, false)
    Gui:setFixedSize(NUMBER, NUMBER)
    Style.text(tostring(n), 11, picked and C.Cyan or C.Ink2, F.Number)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---A section's head: its name in small capitals and how many of its slots are filled.
---@param title string
---@param count string|nil
local function sectionHead(title, count)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(PAD, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(title:upper(), 11, C.Ink3, F.Semibold)
    Style.fill()
    if count then Style.text(count, 11, C.Ink3, F.Number) end
    Gui:endContainer()
end

---Begins a row: lit while it, or its pin, is under the mouse. End it with `Gui:endContainer()`.
---@param id string|nil Its loadout row's id, for the lighting
---@param state { hot: string|nil, hotNext: string|nil }
local function beginRow(id, state)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if id and Style.hover() then state.hotNext = id end
    Gui:setBackgroundColor(id and state.hot == id and Color(1, 1, 1, 0.05) or C.Clear)
end

---A row's text: its name (with a revision after it) over a dim line. It takes what the row leaves and
---asks for no width (see `Style.rect`), so a long name is cut at its edge rather than widening the column.
---@param name string
---@param revision string|nil
---@param sub string|nil
---@param vacant boolean|nil
local function rowText(name, revision, sub, vacant)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(0)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setSpacing(2)
    Gui:setClipping(true)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(name, 14, vacant and C.Ink3 or C.Ink, vacant and F.Italic or F.Medium)
    if revision then Style.text(revision, 10, C.Ink2, F.Number) end
    Gui:endContainer()
    if sub and sub ~= "" then Style.text(sub, 11, C.Ink3, F.Regular) end
    Gui:endContainer()
end

---The size pips of a row's slot and module.
---@param row LoadoutRow
local function pips(row)
    local slotRank, moduleRank = LoadoutLook.sizeRank(row.size), LoadoutLook.sizeRank(row.moduleSize)
    if slotRank > 0 then LoadoutLook.pips(math.max(slotRank, moduleRank), moduleRank) end
end

---Where a mount sits, from its zone and side ("fore port").
---@param mount PlayerShipMount|nil
---@return string
local function placeOf(mount)
    local parts = {}
    if mount and mount.zone then parts[#parts + 1] = mount.zone:lower() end
    if mount and mount.side then parts[#parts + 1] = mount.side:lower() end
    return table.concat(parts, " ")
end

---The weapon group that fires a hardpoint's row (nil for none), and the dim line under its name: the
---mount's label and where it sits, or the mining laser.
---@param row LoadoutRow
---@param s PlayerShipSummary
---@param mounts table<string, PlayerShipMount> by socket id
---@return integer|nil group, string note
local function hardpointNote(row, s, mounts)
    if row.kind == "laser" then
        for i, g in ipairs(s.groups) do
            if g.kind == "mining" then return i, "mining laser" end
        end
        return nil, "mining laser"
    end
    local slot = row.slot
    local socket = slot and (slot.socketId and tostring(slot.socketId) or slot.id:match("^mount%.(.+)$"))
    local mount = socket and mounts[socket]
    local place = placeOf(mount)
    return mount and mount.group, row.label:lower() .. (place ~= "" and " · " .. place or "")
end

---A hardpoint's row: the weapon on a mount (or the empty mount), or the mining laser, with the
---weapon group that fires it.
---@param row LoadoutRow
---@param s PlayerShipSummary
---@param mounts table<string, PlayerShipMount> by socket id
---@param state table
local function hardpointRow(row, s, mounts, state)
    local group, note = hardpointNote(row, s, mounts)
    beginRow(row.pin and row.id or nil, state)
    Style.cell(row.icon, 18, 13, row.name and Group[row.group] or C.Ink3, F.Icon, AlignHorizontal.Center)
    rowText(row.name or row.label, nil, note, row.name == nil)
    if group then groupNumber(group, group == s.picked) end
    pips(row)
    Gui:endContainer()
end

---The groups' line: each group's number and kind, and how they are used.
---@param s PlayerShipSummary
local function groupsLine(s)
    if #s.groups == 0 then return end
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 0)
    Gui:setMarginLeft(PAD)
    Gui:setMarginRight(PAD)
    Gui:setFixedHeight(34)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line3)
    for i, group in ipairs(s.groups) do
        groupNumber(i, i == s.picked)
        Style.text(KIND_NAMES[group.kind] or group.kind, 12, C.Ink2, F.Regular)
    end
    Style.fill()
    Style.text("wheel picks · trigger fires", 11, C.Ink3, F.Regular)
    Gui:endContainer()
end

---A module's row: its icon, name, revision and maker (a reactor's output after it), and its health
---over its size pips.
---@param row LoadoutRow
---@param state table
local function moduleRow(row, state)
    local module = row.module
    local sub = module and module.maker or row.label
    if module and module.type == "reactor" and module.stats.output then
        sub = string.format("%s · %g MW", sub, module.stats.output)
    end
    beginRow(row.pin and row.id or nil, state)
    Style.cell(row.icon, 18, 13, row.name and Group[row.group] or C.Ink3, F.Icon, AlignHorizontal.Center)
    rowText(row.name or row.label, row.revision, row.name and sub or "empty", row.name == nil)
    Gui:beginVerticalContainer()
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Gui:setSpacing(4)
    if row.condition then LoadoutLook.healthBar(row.condition, 34, 3) end
    pips(row)
    Gui:endContainer()
    Gui:endContainer()
end

---The capacitor's banks under its row: each bank's charge as a bar, dim when no weapon draws on it.
---@param banks PlayerShipBank[]
local function banksOf(banks)
    local most = 0
    for _, bank in ipairs(banks) do most = math.max(most, bank.maxCharge) end
    for _, bank in ipairs(banks) do
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(18)
        Gui:setPadding(PAD + 30, 0)
        Gui:setSpacing(10)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local name = bank.id:sub(1, 1):upper() .. bank.id:sub(2)
        Style.cell(name, 70, 11, C.Ink3, F.Regular)
        Gui:beginStackContainer()
        Gui:setFixedSize(BANK_W, 4)
        Gui:setBackgroundColor(C.Raise)
        local w = Group.weapon
        Style.rect(most > 0 and BANK_W * bank.charge / most or 0, 4, Color(w.r, w.g, w.b, bank.used and 1 or 0.35))
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        Style.fill()
        Style.cell(string.format("%d +%d/s", math.floor(bank.charge), math.floor(bank.rate)), 70, 11,
            bank.used and C.Ink2 or C.Ink3, F.Number, AlignHorizontal.Right)
        Gui:endContainer()
    end
    Style.gap(nil, 4)
end

---How many of a section's rows are filled, as "n/m".
---@param rows LoadoutRow[]
---@param section string
---@return string|nil
local function filled(rows, section)
    local n, total = 0, 0
    for _, row in ipairs(rows) do
        if row.section == section then
            total = total + 1
            if row.name then n = n + 1 end
        end
    end
    return total > 0 and string.format("%d/%d", n, total) or nil
end

---Draws the loadout column, `width` wide (nil: what the parent leaves).
---@param s PlayerShipSummary
---@param rows LoadoutRow[]
---@param state { hot: string|nil, hotNext: string|nil }
---@param width number|nil
function ShipOverviewLoadout.draw(s, rows, state, width)
    local mounts = {}
    for _, mount in ipairs(s.mounts) do mounts[tostring(mount.id)] = mount end
    Style.beginPanel(width, nil)
    Style.panelHead("Loadout", "read only · refit at Loadout")
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setClipping(true)
    sectionHead("Hardpoints", filled(rows, "hardpoints"))
    for _, row in ipairs(rows) do
        if row.section == "hardpoints" then hardpointRow(row, s, mounts, state) end
    end
    groupsLine(s)
    sectionHead("Engines", filled(rows, "engines"))
    for _, row in ipairs(rows) do
        if row.section == "engines" then moduleRow(row, state) end
    end
    if s.travelDrive then
        beginRow(nil, state)
        Style.cell("\u{f101}", 18, 13, Group.engine, F.Icon, AlignHorizontal.Center)
        rowText("Travel drive", nil, "for the long hauls between bodies")
        Gui:endContainer()
    end
    sectionHead("Systems", filled(rows, "systems"))
    for _, row in ipairs(rows) do
        if row.section == "systems" then
            moduleRow(row, state)
            if row.module and row.module.type == "capacitor" then banksOf(s.banks) end
        end
    end
    sectionHead("Cargo")
    beginRow(nil, state)
    Style.cell("\u{f1b2}", 18, 13, Group.cargo, F.Icon, AlignHorizontal.Center)
    rowText("Cargo hold", nil, string.format("%s by mass", Style.thousands(math.floor(s.cargoCapacity + 0.5))))
    Style.text(string.format("%s used", Style.thousands(math.floor(s.cargoMass + 0.5))), 11, C.Ink3, F.Number)
    Gui:endContainer()
    Gui:endContainer()
    Style.rule(C.Line)
    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 14)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    if Style.button("REFIT AT LOADOUT", nil, 34, Style.Button.Selected, 12) then
        require("UI.HmGui.Views.Gameplay.Docked.DockedScreen").show("Loadout")
    end
    Gui:endContainer()
    Style.endPanel()
end

return ShipOverviewLoadout
