local ItemActions = require("UI.HmGui.Views.Gameplay.ItemActions")
local Motion = require("UI.HmGui.Components.Motion")
local UIMouse = require("Input.UIMouse")
local Sfx = require("Shared.Audio.Sfx")
local E = require("UI.HmGui.Styles.EdgeStyle")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local Reputation = require("Modules.NPC.Reputation")
local Factions = require("Modules.NPC.Factions")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local ScrollBar = require("UI.HmGui.Components.ScrollBar")
local StationNames = require("Shared.Generation.StationNames")

-- The drawer: one window on the left edge of the screen, its tabs opened
-- and closed by key (Meridian:toggleWindow):
--
--   Inventory (I)  the credits and what is in the hold
--   Ship (U)       your ship: its state and its fit
--   Standings (Y)  each faction's view of the player and what it means
--   Career (K)     your rank in each profession and what it gives
--   Holdings (P)   what you own besides: ships, outposts, forces
--   Academy (B)    a new pilot's training: tasks, rewards and a new hull
--
-- It fades into the screen rather than sitting in a box. While it is open
-- the cursor is free and the mouse does not steer.

local WindowsPanel = {}

local C = E.color
local WIDTH = 540        -- the drawer, fade included
local SOLID = 470        -- how much of it is solid before it fades
local PAD = 32           -- the content's left and right padding
-- The content: inside the solid part, clear of the fade by a pad
local INNER = SOLID - 2 * PAD
local TOP = 76           -- design pixels from the top of the screen
local BOTTOM = 150       -- and from the bottom (the log and the menu row)
local TABS_H = 40        -- the tab strip and its hairline

--- The tab shown last frame (a page opened anew starts at its top)
---@type string|nil
local lastTab = nil


--- Resolve a parked ship's `stationKey` ("systemId:index") to a player-facing station name.
---@param game Meridian|nil
---@param stationKey string|nil
---@return string
function WindowsPanel.resolveStationName(game, stationKey)
    if type(stationKey) ~= "string" or stationKey == "" then
        return "Unknown station"
    end
    local docks = game and game.npcs and game.npcs.places and game.npcs.places.docks
    if type(docks) == "table" then
        for _, dock in ipairs(docks) do
            if dock.key == stationKey and type(dock.label) == "string" and dock.label ~= "" then
                return dock.label
            end
        end
    end
    local sysStr, idxStr = stationKey:match("^(%d+):(%d+)$")
    local sysId, idx = tonumber(sysStr), tonumber(idxStr)
    if sysId and idx and idx >= 1 then
        local targetSystem = game and game.galaxy and game.galaxy.systems and game.galaxy.systems[math.floor(sysId)]
        if targetSystem then
            return StationNames.forStation(targetSystem, math.floor(idx), { fallbackSeed = game and game.seed })
        end
    end
    return "Unknown station"
end

---@param n number
---@return string
local function thousands(n)
    local s = tostring(math.floor(n + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

--- A row: `left` on the left, `right` on the right, across `width`.
---@param left string
---@param right? string
---@param width? number
---@param leftFont? Font
---@param leftColor? Color
---@param rightFont? Font
---@param rightColor? Color
local function row(left, right, width, leftFont, leftColor, rightFont, rightColor)
    E.splitRow(width or INNER, left, right, {
        leftFont = leftFont or E.font(13),
        leftColor = leftColor or C.sub,
        rightFont = rightFont or E.mono(12),
        rightColor = rightColor or C.text,
    })
end

--- A row of small caps labels, left and right.
---@param left string
---@param right? string
local function labels(left, right)
    local f = E.font(E.type.label, "medium")
    E.splitRow(INNER, string.upper(left), right and string.upper(right) or nil, {
        leftFont = f,
        leftColor = C.dim,
        rightFont = f,
        rightColor = C.dim,
    })
end

--- A box with a hairline border (dashed look: fainter) around `body`.
---@param width number
---@param borderColor? Color
---@param body fun()
local function card(width, borderColor, body)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setPadding(12, 10)
    Gui:setSpacing(4)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(borderColor or C.hair)
    body()
    Gui:endContainer()
end

--- A stat: a label, a big number with a dim unit, and a thin bar.
---@param label string
---@param value string
---@param unit string
---@param fraction? number
---@param color? Color
---@param width number
local function stat(label, value, unit, fraction, color, width)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(4)
    E.label(label)
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:text(value, E.mono(18), color or C.text)
    Gui:text(unit, E.mono(12), C.dim)
    Gui:endContainer()
    E.bar(fraction or 0, width, color or C.sub)
    Gui:endContainer()
end

--- An empty-state box: a dim line in a faint border.
---@param text string
---@param height? number
local function empty(text, height)
    Gui:beginStackContainer()
    Gui:setFixedSize(INNER, height or 0)
    Gui:setPadding(16, 14)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.hairSoft)
    Gui:setChildrenAlignment(height and AlignHorizontal.Center or AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(text, E.font(12), C.dim)
    Gui:endContainer()
end

---@param state string
---@return Color
local function stateColor(state)
    return state == "hostile" and C.hostile or (state == "friendly" and C.friendly or C.sub)
end

------------------------------------------------------------------------------
-- Inventory
------------------------------------------------------------------------------

local invSortKey = "name" -- "name" | "units" | "mass" | "worth"
local invSortAsc = true

---@class (exact) CachedInvRow
---@field item ItemDefinition
---@field units integer
---@field lowerName string
---@field volume number
---@field worth number

---@type { stock: StockComponent|nil, version: integer|nil, sortKey: string|nil, sortAsc: boolean|nil, rows: CachedInvRow[], worth: number }
local invCache = {
    stock = nil,
    version = nil,
    sortKey = nil,
    sortAsc = nil,
    rows = {},
    worth = 0,
}

---@param a CachedInvRow
---@param b CachedInvRow
---@return boolean
local function compareInvRows(a, b)
    if invSortKey == "name" then
        if invSortAsc then return a.lowerName < b.lowerName else return a.lowerName > b.lowerName end
    end
    local va, vb = 0, 0
    if invSortKey == "units" then
        va, vb = a.units, b.units
    elseif invSortKey == "mass" then
        va, vb = a.volume, b.volume
    elseif invSortKey == "worth" then
        va, vb = a.worth, b.worth
    end
    if va == vb then
        return a.lowerName < b.lowerName
    end
    if invSortAsc then return va < vb else return va > vb end
end

---@return CachedInvRow[] rows, number worth
local function getCachedInventoryRows()
    local activeStock = PlayerCargo.get and PlayerCargo:get() or nil
    local stockVersion = activeStock and activeStock.version or nil
    if activeStock ~= nil
        and stockVersion ~= nil
        and invCache.stock == activeStock
        and invCache.version == stockVersion
        and invCache.sortKey == invSortKey
        and invCache.sortAsc == invSortAsc
    then
        return invCache.rows, invCache.worth
    end

    local rawRows = PlayerCargo:list()
    ---@type CachedInvRow[]
    local rows = {}
    local worth = 0
    for i, r in ipairs(rawRows) do
        local units = r.units or 0
        local rowVol = (r.item.volume or r.item.mass or 0) * units
        local rowWorth = (r.item.startEquilibriumPrice or 0) * units
        worth = worth + rowWorth
        rows[i] = {
            item = r.item,
            units = units,
            lowerName = string.lower(r.item.displayName or ""),
            volume = rowVol,
            worth = rowWorth,
        }
    end
    table.sort(rows, compareInvRows)

    if activeStock ~= nil and stockVersion ~= nil then
        invCache.stock = activeStock
        invCache.version = stockVersion
        invCache.sortKey = invSortKey
        invCache.sortAsc = invSortAsc
        invCache.rows = rows
        invCache.worth = worth
    else
        invCache.stock = nil
        invCache.version = nil
    end
    return rows, worth
end

---@param label string
---@param key string
---@param width number
---@param align integer|nil
local function invSortHeader(label, key, width, align)
    local active = invSortKey == key
    local text = active and (label .. (invSortAsc and " ▲" or " ▼")) or label
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:setPadding(0, 2)
    Gui:setChildrenAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    local hover = Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
    if hover then Gui:setBackgroundColor(C.hover) end
    local col = active and C.teal or (hover and C.text or C.dim)
    Gui:text(text, E.font(E.type.label, "medium"), col)
    Gui:setAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    if hover and Input:mouse():isPressed(MouseControl.Left) then
        Sfx.play("ui_click", 0.5)
        if invSortKey == key then
            invSortAsc = not invSortAsc
        else
            invSortKey = key
            invSortAsc = (key == "name")
        end
    end
end

---@param _ Meridian
local function inventory(_)
    local used, capacity = PlayerCargo:getLoad()
    local rows, worth = getCachedInventoryRows()

    -- Credits and Cargo hold folded onto one compact row, with the 24-cell bar underneath
    Gui:beginVerticalContainer()
    Gui:setSpacing(8)
    Gui:beginStackContainer()
    Gui:setFixedWidth(INNER)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(2)
    E.label("Credits")
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:text(thousands(PlayerWallet:get()), E.mono(20), C.text)
    Gui:text(" cr", E.mono(12), C.dim)
    Gui:endContainer()
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setSpacing(2)
    E.label("Cargo hold")
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
    Gui:text(thousands(math.floor(used + 0.5)), E.mono(15), C.text)
    Gui:text(" / " .. thousands(capacity) .. " m³", E.mono(12), C.dim)
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()

    local fraction = capacity > 0 and used / capacity or 0
    local lit = math.floor(fraction * 24 + 0.5)
    if used > 0 and lit == 0 then lit = 1 end
    local volCol = fraction > 0.9 and C.hostile or (fraction > 0.7 and C.gold or C.teal)
    local cellW = (INNER - 23 * 2) / 24
    Gui:beginHorizontalContainer()
    Gui:setSpacing(2)
    for i = 1, 24 do
        Gui:beginStackContainer()
        Gui:setFixedSize(cellW, 6)
        Gui:setBackgroundColor(i <= lit and volCol or C.track)
        Gui:endContainer()
    end
    Gui:endContainer()

    -- Concept A: Dual-bar Cargo Weight telemetry with full-word impact chips
    local hull = PlayerFleet.hullOf(PlayerFleet:active())
    local w = PlayerCargo:weightPenalty(hull and hull.class or "M")
    if w.mass > 0 then
        local fPen = math.floor((1 - w.flightMult) * 100 + 0.5)
        local tPen = math.floor((1 - w.turnMult) * 100 + 0.5)
        local wPen = math.floor((1 - w.warpSpeedMult) * 100 + 0.5)
        local tag, wCol = "LIGHT", C.teal
        if fPen >= 26 then
            tag, wCol = "VERY HEAVY", C.hostile
        elseif fPen >= 14 then
            tag, wCol = "HEAVY", C.gold
        end

        E.hairline(INNER)
        Gui:beginVerticalContainer()
        Gui:setSpacing(5)
        Gui:beginStackContainer()
        Gui:setFixedWidth(INNER)
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        E.label("Cargo weight")
        Gui:endContainer()
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setSpacing(6)
        Gui:text(thousands(math.floor(w.mass + 0.5)) .. " t", E.mono(E.type.mono), C.text)
        Gui:text(tag, E.mono(E.type.mono), wCol)
        Gui:endContainer()
        Gui:endContainer()

        -- Slim weight gauge bar (full at ~2.5x hull reference dry mass)
        local massFrac = math.max(0.03, math.min(1, w.ratio / 2.5))
        Gui:beginStackContainer()
        Gui:setFixedSize(INNER, 4)
        Gui:setBackgroundColor(C.track)
        Gui:beginStackContainer()
        Gui:setFixedSize(math.max(2, math.floor(INNER * massFrac + 0.5)), 4)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setBackgroundColor(wCol)
        Gui:endContainer()
        Gui:endContainer()

        -- Three equal-width full-word impact chips: Flight / Turn / Warp
        local chipW = math.floor((INNER - 12) / 3)
        local chips = {
            fPen > 0 and string.format("Flight -%d%%", fPen) or "Flight 100%",
            tPen > 0 and string.format("Turn -%d%%", tPen) or "Turn 100%",
            wPen > 0 and string.format("Warp -%d%%", wPen) or "Warp 100%",
        }
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        for _, label in ipairs(chips) do
            Gui:beginStackContainer()
            Gui:setFixedSize(chipW, E.fitWidth(22))
            Gui:setBackgroundColor(E.alpha(C.white, 0.035))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(E.alpha(wCol, 0.35))
            Gui:text(label, E.mono(E.type.mono), wCol)
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:endContainer()
        end
        Gui:endContainer()
        Gui:endContainer()
    end
    Gui:endContainer()

    E.hairline(INNER)

    local numColW = math.min(92, E.fitWidth(68))
    local nameW = INNER - 3 * numColW
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    invSortHeader("ITEM", "name", nameW, AlignHorizontal.Left)
    invSortHeader("UNITS", "units", numColW, AlignHorizontal.Right)
    invSortHeader("VOLUME", "mass", numColW, AlignHorizontal.Right)
    invSortHeader("WORTH", "worth", numColW, AlignHorizontal.Right)
    Gui:endContainer()
    if #rows == 0 then
        empty("The hold is empty", 120)
    end
    ---@type { item: ItemDefinition, units: integer }|nil
    local menuFor = nil
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    for _, r in ipairs(rows) do
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(INNER)
        Gui:setPadding(0, 3)
        local hover = Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
        if hover then
            Gui:setBackgroundColor(C.hover)
            ItemTooltip.hover(r.item)
            if Input:mouse():isPressed(MouseControl.Right) then
                menuFor = r
            end
        end
        local tierCol = ItemTiers.colorOf(r.item) or C.text
        local rowVol = math.floor(r.volume + 0.5)
        E.cell(r.item.displayName, nameW, E.font(E.type.body), tierCol)
        E.cell(thousands(r.units), numColW, E.mono(E.type.mono), C.sub, AlignHorizontal.Right)
        E.cell(thousands(rowVol) .. " m³", numColW, E.mono(E.type.mono), C.sub, AlignHorizontal.Right)
        E.cell(thousands(r.worth), numColW, E.mono(E.type.mono), C.sub,
            AlignHorizontal.Right)
        Gui:endContainer()
    end
    Gui:endContainer()
    if menuFor then ItemActions.open(menuFor.item, "hold", menuFor.units) end
    row("Estimated cargo value", PlayerWallet.format(worth), INNER, E.font(12), C.dim, E.mono(12), C.sub)
end

------------------------------------------------------------------------------
-- Ship: your ship's state and what it has fitted
------------------------------------------------------------------------------

---@param game Meridian
local function shipTab(game)
    local ship = PlayerFleet:active()
    local hull = ship and PlayerFleet.hullOf(ship)
    local entity = game.playerShip
    local health, defense, loadout = nil, nil, nil
    if entity and entity:isValid() then
        health = entity:get(CoreComponents.Health)
        defense = entity:get(ConstructComponents.Defense)
        loadout = entity:get(ConstructComponents.Loadout)
    end

    Gui:beginVerticalContainer()
    Gui:setSpacing(4)
    Gui:text(ship and ship.name or "No ship", E.font(22, "medium"), C.text)
    if hull then
        E.label(string.format("Class %s", hull.class or "?"))
        E.label(PlayerFleet.describe(ship))
    end
    Gui:endContainer()

    local half = (INNER - 24) / 2
    Gui:beginVerticalContainer()
    Gui:setSpacing(14)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(24)
    if health then
        local cur, max = health:getCurrentHealth(), math.max(1, health:getMaxHealth())
        stat("Hull", tostring(math.floor(cur)), " / " .. math.floor(max), cur / max,
            cur / max < 0.35 and C.hostile or C.sub, half)
    else
        stat("Hull", "-", "", 0, C.sub, half)
    end
    if defense and defense:getMaxShield() > 0 then
        local cur, max = defense:getCurrentShield(), math.max(1, defense:getMaxShield())
        stat("Shield", tostring(math.floor(cur)), " / " .. math.floor(max), cur / max, C.teal, half)
    else
        stat("Shield", "-", "", 0, C.teal, half)
    end
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setSpacing(24)
    local used, capacity = PlayerCargo:getLoad()
    stat("Cargo", thousands(used), " / " .. thousands(capacity) .. " m³", capacity > 0 and used / capacity or 0,
        C.sub, half)
    local regen = hull and hull.stats.shieldRegen or 0
    stat("Shield regen", string.format("%.1f", regen), " /s", 0, C.sub, half)
    Gui:endContainer()
    Gui:endContainer()

    E.hairline(INNER)

    -- The fit: each mount and module slot, filled or empty
    ---@type { label: string, name: string|nil, weapon?: boolean }[]
    local slots = {}
    if loadout then
        ---@type string[]
        local mounts = {}
        for id in pairs(loadout.weapons or {}) do mounts[#mounts + 1] = id end
        table.sort(mounts)
        for i, id in ipairs(mounts) do
            local def = loadout:getWeapon(id)
            slots[#slots + 1] = { label = "Mount " .. i, name = def and def.displayName, weapon = true }
        end
        for slot = 1, loadout:getModuleSlots() do
            local def = loadout:getModule(slot)
            slots[#slots + 1] = { label = "Module " .. slot, name = def and def.displayName }
        end
    end
    local filled = 0
    for _, s in ipairs(slots) do if s.name then filled = filled + 1 end end
    labels(string.format("Fit · %d of %d", filled, #slots))
    if #slots == 0 then empty("Nothing to fit.") end
    local cardW = (INNER - 8) / 2
    for i = 1, #slots, 2 do
        Gui:beginHorizontalContainer()
        Gui:setSpacing(8)
        for j = i, math.min(i + 1, #slots) do
            local s = slots[j]
            card(cardW, s.name and (s.weapon and C.tealSoft or C.edge) or C.hairSoft, function()
                E.label(s.label, s.name and s.weapon and C.teal or C.dim)
                E.cell(s.name or "Empty", cardW - 24, E.font(14, s.name and "medium" or "regular"),
                    s.name and C.text or C.dim)
            end)
        end
        Gui:endContainer()
    end
end

------------------------------------------------------------------------------
-- Standings
------------------------------------------------------------------------------

local WHAT_IT_MEANS = {
    hostile = "Their ships attack on sight; their stations refuse you.",
    neutral = "They leave you be.",
    friendly = "Welcome at their stations; slow to turn on you.",
}

---@type { polities: Polities|nil, version: integer|nil, systemId: integer|nil, rows: { key: string, note: string }[] }
local standingCache = {
    polities = nil,
    version = nil,
    systemId = nil,
    rows = {},
}

--- Who the standings are with: every realm and clan (with what they hold
--- and whether they are here), then the guild; before a galaxy, the kinds.
---@return {key: string, note: string}[]
local function standingRows()
    local Polities = Factions.polities()
    local polVersion = Polities.shareVersion
    local curSystemId = Polities.currentId
    if polVersion ~= nil
        and standingCache.polities == Polities
        and standingCache.version == polVersion
        and standingCache.systemId == curSystemId
    then
        return standingCache.rows
    end
    ---@type { key: string, note: string }[]
    local rows = {}
    if #Polities.list == 0 then
        for _, faction in ipairs({ Factions.Security, Factions.Trader, Factions.Pirate }) do
            rows[#rows + 1] = { key = faction, note = "" }
        end
    else
        local here = { [Factions.here(Factions.Security)] = true, [Factions.here(Factions.Pirate)] = true }
        for _, kind in ipairs({ Factions.Security, Factions.Pirate }) do
            for _, p in ipairs(Polities.list) do
                if p.kind == kind then
                    local held = Polities:heldBy(p.id)
                    local what = kind == Factions.Security and "Realm" or "Pirate clan"
                    local arch = Factions.archetype(p.id)
                    local prefix = arch and (what .. " · " .. arch) or what
                    rows[#rows + 1] = { key = p.id, note = string.format("%s · %d system%s%s", prefix, held,
                        held == 1 and "" or "s", here[p.id] and " · here" or "") }
                end
            end
        end
        local guildArch = Factions.archetype(Factions.Trader)
        rows[#rows + 1] = { key = Factions.Trader,
            note = guildArch and ("Merchants' guild · " .. guildArch .. " · everywhere") or "Merchants' guild · everywhere" }
        rows[#rows + 1] = { key = Factions.Vesperate, note = "Navigators' guild · everywhere" }
    end
    if polVersion ~= nil then
        standingCache.polities = Polities
        standingCache.version = polVersion
        standingCache.systemId = curSystemId
        standingCache.rows = rows
    else
        standingCache.polities = nil
        standingCache.version = nil
    end
    return rows
end

--- Where a standing sits between the worst and the best: a track with
--- ticks at the two thresholds and a dot at the value.
---@param value number
---@param color Color
local function standingTrack(value, color)
    local cfg = Config.game
    local span = math.max(1e-6, cfg.dispoMax - cfg.dispoMin)
    ---@param v number
    ---@return integer
    local function at(v) return math.floor(INNER * (v - cfg.dispoMin) / span + 0.5) end
    Gui:beginStackContainer()
    Gui:setFixedSize(INNER, 6)
    Gui:beginStackContainer()
    Gui:setPosition(0, 2)
    Gui:setFixedSize(INNER, 2)
    Gui:setBackgroundColor(C.hair)
    Gui:endContainer()
    for _, v in ipairs({ cfg.dispoHostileThreshold, cfg.dispoFriendlyThreshold }) do
        Gui:beginStackContainer()
        Gui:setPosition(at(v), 0)
        Gui:setFixedSize(1, 6)
        Gui:setBackgroundColor(C.edge)
        Gui:endContainer()
    end
    Gui:beginStackContainer()
    Gui:setPosition(math.max(0, math.min(INNER - 6, at(value) - 3)), 0)
    Gui:setFixedSize(6, 6)
    Gui:circle(color, false)
    Gui:endContainer()
    Gui:endContainer()
end

local function standings(_game)
    labels("Factions")
    for _, r in ipairs(standingRows()) do
        local faction = r.key
        local value = Reputation:get(faction)
        local state = Reputation:describe(faction)
        local col = stateColor(state)
        Gui:beginVerticalContainer()
        Gui:setSpacing(4)
        row(Factions.name(faction), string.format("%+.2f", value), INNER, E.font(13, "medium"), C.text,
            E.mono(12), col)
        E.splitRow(INNER, r.note, string.upper(state), {
            leftFont = E.font(E.type.caption),
            leftColor = C.dim,
            rightFont = E.font(E.type.label, "medium"),
            rightColor = col,
        })
        standingTrack(value, col)
        Gui:endContainer()
    end
    row("Hostile: shot on sight", "Friendly: welcome at their docks", INNER, E.font(E.type.caption), C.dim, E.font(E.type.caption), C.dim)
    E.hairline(INNER)
    local stateW = math.min(110, E.fitWidth(78))
    for _, state in ipairs({ "hostile", "neutral", "friendly" }) do
        Gui:beginHorizontalContainer()
        E.cell(string.upper(state), stateW, E.font(E.type.label, "medium"), stateColor(state))
        E.cell(WHAT_IT_MEANS[state], INNER - stateW, E.font(E.type.caption), C.dim)
        Gui:endContainer()
    end
    Gui:text("Shooting a faction's ships costs standing with it;", E.font(E.type.caption), C.dim)
    Gui:text("killing its enemies earns standing with it.", E.font(E.type.caption), C.dim)
end

------------------------------------------------------------------------------
-- Career: each profession's rank and what it gives
------------------------------------------------------------------------------

local careerExpandedId = nil

local function career(_game)
    labels("Professions")
    -- Then combat: the hunter's renown, the pirate's infamy
    local rows = ProfessionTracks:all()
    local firstName = #rows + 1
    for _, name in ipairs(require("Modules.NPC.Ladder").careerRows()) do rows[#rows + 1] = name end
    for n, tr in ipairs(rows) do
        if n == firstName then labels("Combat") end
        local col = Color.from(tr.color, 1.0)
        local expanded = careerExpandedId == tr.id
        local borderCol = expanded and E.alpha(col, 0.55) or C.hair
        card(INNER, borderCol, function()
            Gui:setSpacing(6)
            local hover = Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered()
            if hover then
                Gui:setBackgroundColor(C.hover)
                if Input:mouse():isPressed(MouseControl.Left) then
                    careerExpandedId = expanded and nil or tr.id
                    expanded = careerExpandedId == tr.id
                end
            end

            -- Name + expand indicator, and a pip per rank
            local pipsW = tr.maxRank * 14 + math.max(0, tr.maxRank - 1) * 3
            E.splitRow(INNER - 24, function(availW)
                local arrowFont = E.font(E.type.caption)
                local nameFont = E.font(14, "medium")
                local arrowText = expanded and "▾" or "▸"
                local arrowW = math.ceil(arrowFont:getSize(arrowText).z) + 6
                Gui:beginHorizontalContainer()
                Gui:setFixedWidth(availW)
                Gui:setClipping(true)
                Gui:setSpacing(6)
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:text(arrowText, arrowFont, expanded and col or C.dim)
                Gui:text(E.truncate(tr.name, nameFont, math.max(16, availW - arrowW)), nameFont, C.text)
                Gui:endContainer()
            end, function()
                Gui:beginHorizontalContainer()
                Gui:setSpacing(3)
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                for i = 1, tr.maxRank do
                    Gui:beginStackContainer()
                    Gui:setFixedSize(14, 4)
                    Gui:setBackgroundColor(i <= tr.rank and col or C.track)
                    Gui:endContainer()
                end
                Gui:endContainer()
            end, { rightWidth = pipsW })

            local unit = tr.unit or "XP"
            local xpText = tr.nextXp and string.format("%d / %d %s", tr.xp, tr.nextXp, unit)
                or string.format("%d %s · max", tr.xp, unit)
            local rankSuffix = string.format(" · rank %d of %d", tr.rank, tr.maxRank)
            E.splitRow(INNER - 24, function(availW)
                local f = E.font(12)
                local suffixW = math.ceil(f:getSize(rankSuffix).z)
                local titleW = math.max(16, availW - suffixW)
                Gui:beginHorizontalContainer()
                Gui:setFixedWidth(availW)
                Gui:setClipping(true)
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:text(E.truncate(tr.title, f, titleW), f, col)
                Gui:text(rankSuffix, f, C.dim)
                Gui:endContainer()
            end, xpText, {
                rightFont = E.mono(E.type.mono),
                rightColor = C.dim,
            })
            local f = tr.nextXp and tr.xp / math.max(1, tr.nextXp) or 1
            E.bar(f, INNER - 24, col)
            E.para(tr.perk, E.font(12), C.sub, INNER - 24)

            if expanded then
                Gui:beginStackContainer()
                Gui:setFixedSize(INNER - 24, 1)
                Gui:setBackgroundColor(C.hairSoft)
                Gui:endContainer()

                if tr.description ~= "" then
                    E.label("How to earn")
                    E.para(tr.description, E.font(E.type.caption), C.sub, INNER - 24)
                end

                if tr.bountyPrice and tr.bountyPrice > 0 then
                    E.splitRow(INNER - 24, "PRICE ON YOUR HEAD", thousands(tr.bountyPrice) .. " cr", {
                        leftFont = E.font(E.type.label, "medium"),
                        leftColor = C.dim,
                        rightFont = E.mono(12),
                        rightColor = col,
                    })
                end

                if tr.ranks and #tr.ranks > 0 then
                    E.label("Rank progression")
                    for _, rd in ipairs(tr.ranks) do
                        local isCur = rd.rank == tr.rank
                        local isDone = rd.rank < tr.rank
                        local mark = isCur and "▸" or (isDone and "✓" or "·")
                        local titleCol = isCur and col or (isDone and C.text or C.dim)
                        local perkCol = isCur and C.text or (isDone and C.sub or C.dim)
                        Gui:beginVerticalContainer()
                        Gui:setFixedWidth(INNER - 24)
                        Gui:setSpacing(1)
                        E.splitRow(INNER - 24, function(availW)
                            local markFont = E.mono(E.type.mono)
                            local rankFont = E.font(E.type.caption, isCur and "medium" or nil)
                            local markW = math.ceil(markFont:getSize(mark).z) + 5
                            Gui:beginHorizontalContainer()
                            Gui:setFixedWidth(availW)
                            Gui:setClipping(true)
                            Gui:setSpacing(5)
                            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                            Gui:text(mark, markFont, titleCol)
                            Gui:text(E.truncate(string.format("%d. %s", rd.rank, rd.title), rankFont,
                                math.max(16, availW - markW)), rankFont, titleCol)
                            Gui:endContainer()
                        end, string.format("%s %s", thousands(rd.xp), unit), {
                            rightFont = E.mono(E.type.mono),
                            rightColor = isCur and col or C.dim,
                        })
                        if rd.perk and rd.perk ~= "" then
                            E.para("   " .. rd.perk, E.font(E.type.caption), perkCol, INNER - 24)
                        end
                        Gui:endContainer()
                    end
                end
            end
        end)
    end
end

------------------------------------------------------------------------------
-- Holdings: what you own besides the hold
------------------------------------------------------------------------------

---@param game Meridian
local function holdings(game)
    local ships = PlayerFleet:all()
    local outposts = PlayerStations:all()
    local drones, mercs, crew = 0, 0, 0
    for _, unit in pairs(PlayerForces.units) do
        if unit.kind == PlayerForces.Kind.Drone then
            drones = drones + 1
        elseif unit.kind == PlayerForces.Kind.Mercenary then
            mercs = mercs + 1
        else
            crew = crew + 1
        end
    end

    local third = (INNER - 16) / 3
    ---@param n number
    ---@param label string
    ---@param width number
    ---@param size? number
    local function count(n, label, width, size)
        card(width, C.hair, function()
            Gui:text(tostring(n), E.mono(size or 22), C.text)
            E.label(label)
        end)
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    count(#ships, "Ships", third)
    count(#outposts, "Outposts", third)
    count(crew + mercs + drones, "Forces", third)
    Gui:endContainer()

    -- The fleet: each ship, the one flown first
    labels("Fleet", string.format("%d ship%s", #ships, #ships == 1 and "" or "s"))
    local active = PlayerFleet:active()
    local system = game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    for _, ship in ipairs(ships) do
        local flown = ship == active
        local hull = PlayerFleet.hullOf(ship)
        card(INNER, flown and C.tealSoft or C.hair, function()
            E.splitRow(INNER - 24, ship.name, flown and "ACTIVE" or nil, {
                leftFont = E.font(14, "medium"),
                leftColor = C.text,
                rightFont = E.font(E.type.label, "medium"),
                rightColor = C.teal,
            })
            local where = flown and ("in flight" .. (system and (" · " .. system.name) or ""))
                or ("parked · " .. WindowsPanel.resolveStationName(game, ship.stationKey))
            E.para(string.format("%s · %s", hull and hull.displayName or "?", where), E.font(12), C.dim, INNER - 24)
        end)
    end

    E.hairline(INNER)
    labels("Outposts", tostring(#outposts))
    if #outposts == 0 then
        empty("No outposts yet. Deploy one from a kit at a planet, moon or belt.")
    end
    for _, o in ipairs(outposts) do
        row(o.name, PlayerWallet.format((o.income and o.income.taxes or 0) + (o.income and o.income.sales or 0)),
            INNER, E.font(13), C.text, E.mono(12), C.sub)
    end

    E.hairline(INNER)
    labels("Forces", string.format("%d unit%s", crew + mercs + drones, crew + mercs + drones == 1 and "" or "s"))
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    count(crew, "Crew", third, 16)
    count(mercs, "Mercs", third, 16)
    count(drones, "Drones", third, 16)
    Gui:endContainer()
    local wages = PlayerForces:wageBill()
    row("Wages", wages > 0 and (PlayerWallet.format(wages) .. " an hour") or "none", INNER, E.font(13), C.sub,
        E.mono(12), wages > 0 and C.hostile or C.dim)

    E.hairline(INNER)
    local t = game.simTime or 0
    row("Time in this game", string.format("%dh %02dm", math.floor(t / 3600), math.floor(t % 3600 / 60)), INNER,
        E.font(13), C.sub, E.mono(12), C.dim)
end

------------------------------------------------------------------------------

--- The tabs, in order: id, label, key and body.
WindowsPanel.TABS = {
    { id = "inventory", label = "Inventory", binding = GeneralActions.Inventory, body = inventory },
    { id = "ship", label = "Ship", binding = GeneralActions.Ship, body = shipTab },
    { id = "standings", label = "Standings", binding = GeneralActions.Standings, body = standings },
    { id = "career", label = "Career", binding = GeneralActions.Career, body = career },
    { id = "holdings", label = "Holdings", binding = GeneralActions.Holdings, body = holdings },
    { id = "academy", label = "Academy", binding = GeneralActions.Academy,
      body = function(game) require("UI.HmGui.Views.Gameplay.AcademyView").column(game, INNER, true) end },
}

function WindowsPanel.render()
    local game = Meridian
    if not (game and game.windowsShowing and game:windowsShowing()) then return end
    local s = E.hudScale()
    local open = game:getDrawerTab()

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setPaddingEx(0, TOP, 0, BOTTOM)

    Gui:beginStackContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    local over = Gui:isMouseOver(FocusType.Scroll)
    E.fade("left", SOLID, WIDTH - SOLID, 0.92)
    Gui:setAlpha(Motion.appear("drawer"))

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setFixedWidth(WIDTH - 20)

    -- The tabs, on a hairline
    local clicked = nil
    Gui:beginHorizontalContainer()
    Gui:setPaddingLeft(4)
    for _, tab in ipairs(WindowsPanel.TABS) do
        local _, click = E.tab(tab.label, ControlsHelp.keyOf(tab.binding), tab.id == open)
        if click then clicked = tab.id end
    end
    Gui:endContainer()
    E.hairline(WIDTH - 20)

    -- The tab's page: as tall as the drawer, the wheel scrolling what does
    -- not fit (a container clips what lies outside it)
    -- (a stack: the scroll bar sits over the page's right edge)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    -- A fixed height (what is left under the tabs): a container left to
    -- stretch grows to hold all it has, and then nothing scrolls and the end
    -- of a long page (Career's infamy) goes off the screen
    Gui:setFixedHeight(math.max(120, Window:height() / s - TOP - BOTTOM - TABS_H))
    local pagePos, pageScale = Gui:containerPos(), Gui:containerScale()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPadding(PAD, 22)
    Gui:setSpacing(16)
    Gui:setAlpha(Motion.appear("drawer." .. tostring(open)))
    for _, tab in ipairs(WindowsPanel.TABS) do
        if tab.id == open then tab.body(game) end
    end
    local size, need = Gui:containerSize(), Gui:containerMinSize()
    local maxOffset = math.max(0, need.y - size.y)
    local offset = Gui:updateContainerOffset(Vec2f(0, maxOffset)).y
    Gui:endContainer()
    if over then
        local wheel = Input:mouse():scroll()
        if math.abs(wheel.y) > 0.01 then Gui:updateElementOffset(Vec2f(0, wheel.y * 40)) end
    end
    if maxOffset > 0 and need.y > 0 then
        -- The scroll bar: dragged, it moves the page
        local shown = size.y / need.y
        local hit = 16 * pageScale
        local f = ScrollBar.drag("drawer", pagePos.x + size.x - hit, pagePos.y, hit, size.y, offset / maxOffset, shown)
        if f then
            Gui:updateElementOffset(Vec2f(0, offset - f * maxOffset))
            offset = f * maxOffset
        end
        ScrollBar.draw(4, size.y / pageScale, offset / maxOffset, shown, ScrollBar.dragging("drawer"), ScrollBar.hovered("drawer"))
    end
    if lastTab ~= open then
        -- A new page starts at its top
        lastTab = open
        Gui:updateElementOffset(Vec2f(0, 1e6))
    end
    Gui:endContainer()

    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()

    if over then UIMouse.claim() end
    if clicked then
        Sfx.play("ui_click", 0.6)
        game:setDrawerTab(clicked)
    end
end

return WindowsPanel
