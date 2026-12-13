local ItemMenu = require("UI.HmGui.Views.Gameplay.ItemMenu")
local ItemSalvage = require("Modules.Economy.Managers.ItemSalvage")
local UIMouse = require("Input.UIMouse")
local Sfx = require("Shared.Audio.Sfx")
local E = require("UI.HmGui.Styles.EdgeStyle")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local Reputation = require("Modules.NPC.Reputation")
local Factions = require("Modules.NPC.Factions")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local LootSystem = require("Modules.Economy.Systems.LootSystem")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local ItemTiers = require("Shared.Definitions.ItemTiers")

-- The drawer: one window on the left edge of the screen, its tabs opened
-- and closed by key (Meridian:toggleWindow):
--
--   Inventory (I)  the credits and what is in the hold
--   Ship (U)       your ship: its state and its fit
--   Standings (Y)  each faction's view of the player and what it means
--   Career (K)     your rank in each profession and what it gives
--   Holdings (P)   what you own besides: ships, outposts, forces
--
-- It fades into the screen rather than sitting in a box. While it is open
-- the cursor is free and the mouse does not steer.

local WindowsPanel = {}

local C = E.color
local WIDTH = 420        -- the drawer, fade included
local SOLID = 350        -- how much of it is solid before it fades
local PAD = 32           -- the content's left and right padding
local INNER = WIDTH - 2 * PAD - 20
local TOP = 76           -- design pixels from the top of the screen
local BOTTOM = 150       -- and from the bottom (the bottom strip)

local CLASS_NAME = { S = "small", M = "medium", L = "large", C = "capital" }

local function thousands(n)
    local s = tostring(math.floor(n + 0.5))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

--- A row: `left` on the left, `right` on the right, across `width`.
local function row(left, right, width, leftFont, leftColor, rightFont, rightColor)
    Gui:beginStackContainer()
    Gui:setFixedWidth(width or INNER)
    Gui:text(left, leftFont or E.font(13), leftColor or C.sub)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(right, rightFont or E.mono(12), rightColor or C.text)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
end

--- A row of small caps labels, left and right.
local function labels(left, right)
    Gui:beginStackContainer()
    Gui:setFixedWidth(INNER)
    E.label(left)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if right then
        E.label(right)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    end
    Gui:endContainer()
end

--- A box with a hairline border (dashed look: fainter) around `body`.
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

local function stateColor(state)
    return state == "hostile" and C.hostile or (state == "friendly" and C.friendly or C.sub)
end

------------------------------------------------------------------------------
-- Inventory
------------------------------------------------------------------------------

local invSortKey = "name" -- "name" | "units" | "mass" | "worth"
local invSortAsc = true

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
    local hover = Gui:isMouseOver(FocusType.Mouse)
    if hover then Gui:setBackgroundColor(C.hover) end
    local col = active and C.teal or (hover and C.text or C.dim)
    Gui:text(text, E.font(10, "medium"), col)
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

---@param game Meridian
---@param item table
---@param units integer
local function jettisonCargo(game, item, units)
    if not item or units <= 0 then return end
    if not (game and not game.docked and not game.jump and game.playerShip and game.playerShip:isValid()) then
        if game and game.notify then
            game:notify("Undock to jettison cargo into space.", { 1.0, 0.72, 0.32 })
        end
        return
    end
    local rbCmp = game.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return end
    local pos = body:getPos()
    if not pos then return end

    local removed = PlayerCargo:remove(item.id, units)
    if removed <= 0 then return end

    -- Drop canister slightly behind/below the ship with a pickup delay so it isn't immediately re-collected
    local dropPos = { x = pos.x, y = pos.y, z = pos.z }
    local rot = body:getRot()
    if rot then
        local fwd = rot:getForward()
        local up = rot:getUp()
        dropPos.x = pos.x - fwd.x * 0.08 - up.x * 0.03
        dropPos.y = pos.y - fwd.y * 0.08 - up.y * 0.03
        dropPos.z = pos.z - fwd.z * 0.08 - up.z * 0.03
    else
        dropPos.y = pos.y - 0.08
    end

    LootSystem:attach(game.world, game)
    LootSystem:drop(dropPos, { { id = item.id, units = removed } }, false, 6.0)
    Sfx.play("ui_click", 0.6)
    if game.notify then
        local label = removed > 1 and string.format("%s x%d", item.displayName, removed) or item.displayName
        game:notify("Jettisoned: " .. label, { 0.85, 0.78, 0.45 })
    end
end

--- Break what is in the hold down for parts at the station docked at: the
--- parts go back into the hold, what does not fit into the station's storage.
---@param game Meridian
---@param item ItemDefinition
---@param units integer
local function salvageCargo(game, item, units)
    local key = game.docked and require("UI.HmGui.Views.Gameplay.StationTabs.Shared").stationKey()
    if not key then return end
    local storage = require("Modules.Economy.Managers.PlayerFactories"):hangar(key)
    local parts = ItemSalvage.salvage(PlayerCargo:get(), item, units, storage)
    if parts then
        Sfx.play("ui_click", 0.6)
        game:notify(string.format("Salvaged %s x%d: %s", item.displayName, units, ItemSalvage.describe(parts)),
            { 0.55, 0.85, 0.80 })
    end
end

---@param game Meridian
local function inventory(game)
    local used, capacity = PlayerCargo:getLoad()
    local rawRows = PlayerCargo:list()
    local rows = {}
    local worth = 0
    for i, r in ipairs(rawRows) do
        rows[i] = r
        worth = worth + (r.item.startEquilibriumPrice or 0) * r.units
    end

    table.sort(rows, function(a, b)
        local va, vb
        if invSortKey == "units" then
            va = a.units or 0
            vb = b.units or 0
        elseif invSortKey == "mass" then
            va = (a.item.mass or 0) * a.units
            vb = (b.item.mass or 0) * b.units
        elseif invSortKey == "worth" then
            va = (a.item.startEquilibriumPrice or 0) * a.units
            vb = (b.item.startEquilibriumPrice or 0) * b.units
        else
            va = string.lower(a.item.displayName or "")
            vb = string.lower(b.item.displayName or "")
        end
        if va == vb then
            return string.lower(a.item.displayName or "") < string.lower(b.item.displayName or "")
        end
        if invSortAsc then return va < vb else return va > vb end
    end)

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
    Gui:text(thousands(used), E.mono(15), C.text)
    Gui:text(" / " .. thousands(capacity) .. " t", E.mono(12), C.dim)
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()

    local fraction = capacity > 0 and used / capacity or 0
    local lit = math.floor(fraction * 24 + 0.5)
    if used > 0 and lit == 0 then lit = 1 end
    local cellW = (INNER - 23 * 2) / 24
    Gui:beginHorizontalContainer()
    Gui:setSpacing(2)
    for i = 1, 24 do
        Gui:beginStackContainer()
        Gui:setFixedSize(cellW, 6)
        Gui:setBackgroundColor(i <= lit and (fraction > 0.9 and C.hostile or C.teal) or C.track)
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endContainer()

    E.hairline(INNER)

    local nameW = INNER - 3 * 64
    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    invSortHeader("ITEM", "name", nameW, AlignHorizontal.Left)
    invSortHeader("UNITS", "units", 64, AlignHorizontal.Right)
    invSortHeader("MASS", "mass", 64, AlignHorizontal.Right)
    invSortHeader("WORTH", "worth", 64, AlignHorizontal.Right)
    Gui:endContainer()
    if #rows == 0 then
        empty("The hold is empty", 120)
    end
    local menuFor = nil
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    for _, r in ipairs(rows) do
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(INNER)
        Gui:setPadding(0, 3)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        if hover then
            Gui:setBackgroundColor(C.hover)
            ItemTooltip.hover(r.item)
            if Input:mouse():isPressed(MouseControl.Right) then
                menuFor = r
            end
        end
        local name = r.item.displayName
        if #name > 26 then name = name:sub(1, 24) .. ".." end
        local tierCol = ItemTiers.colorOf(r.item) or C.text
        E.cell(name, nameW, E.font(13), tierCol)
        E.cell(thousands(r.units), 64, E.mono(12), C.sub, AlignHorizontal.Right)
        E.cell(thousands(r.item.mass * r.units) .. " t", 64, E.mono(12), C.sub, AlignHorizontal.Right)
        E.cell(thousands((r.item.startEquilibriumPrice or 0) * r.units), 64, E.mono(12), C.sub,
            AlignHorizontal.Right)
        Gui:endContainer()
    end
    Gui:endContainer()
    if menuFor then
        local r = menuFor
        local units = r.units
        local docked = game.docked == true
        ItemMenu.open(r.item.displayName, {
            { label = units > 1 and ("Jettison x" .. units) or "Jettison", enabled = not docked,
                run = function() jettisonCargo(game, r.item, units) end },
            { label = docked and ((units > 1 and ("Salvage x" .. units) or "Salvage") .. " for parts")
                or "Salvage (dock first)", enabled = docked and ItemSalvage.can(r.item),
                run = function() salvageCargo(game, r.item, units) end },
        })
    end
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
        E.label(string.format("Class %s · %s hull", hull.class or "?", CLASS_NAME[hull.class] or "?"))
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
    stat("Cargo", thousands(used), " / " .. thousands(capacity) .. " t", capacity > 0 and used / capacity or 0,
        C.sub, half)
    local regen = hull and hull.stats.shieldRegen or 0
    stat("Shield regen", string.format("%.1f", regen), " /s", 0, C.sub, half)
    Gui:endContainer()
    Gui:endContainer()

    E.hairline(INNER)

    -- The fit: each mount and module slot, filled or empty
    local slots = {}
    if loadout then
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
                local name = s.name or "Empty"
                if #name > 22 then name = name:sub(1, 20) .. ".." end
                Gui:text(name, E.font(14, s.name and "medium" or "regular"), s.name and C.text or C.dim)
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

--- Who the standings are with: every realm and clan (with what they hold
--- and whether they are here), then the guild; before a galaxy, the kinds.
---@return {key: string, note: string}[]
local function standingRows()
    local Polities = Factions.polities()
    local rows = {}
    if #Polities.list == 0 then
        for _, faction in ipairs({ Factions.Security, Factions.Trader, Factions.Pirate }) do
            rows[#rows + 1] = { key = faction, note = "" }
        end
        return rows
    end
    local here = { [Factions.here(Factions.Security)] = true, [Factions.here(Factions.Pirate)] = true }
    for _, kind in ipairs({ Factions.Security, Factions.Pirate }) do
        for _, p in ipairs(Polities.list) do
            if p.kind == kind then
                local held = Polities:heldBy(p.id)
                local what = kind == Factions.Security and "Realm" or "Pirate clan"
                rows[#rows + 1] = { key = p.id, note = string.format("%s · %d system%s%s", what, held,
                    held == 1 and "" or "s", here[p.id] and " · here" or "") }
            end
        end
    end
    rows[#rows + 1] = { key = Factions.Trader, note = "Merchants' guild · everywhere" }
    return rows
end

--- Where a standing sits between the worst and the best: a track with
--- ticks at the two thresholds and a dot at the value.
local function standingTrack(value, color)
    local cfg = Config.game
    local span = math.max(1e-6, cfg.dispoMax - cfg.dispoMin)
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
    local cfg = Config.game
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
        Gui:beginStackContainer()
        Gui:setFixedWidth(INNER)
        Gui:text(r.note, E.font(11), C.dim)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        E.label(state, col)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
        standingTrack(value, col)
        Gui:endContainer()
    end
    row(string.format("Hostile below %+.2f", cfg.dispoHostileThreshold),
        string.format("Friendly from %+.2f", cfg.dispoFriendlyThreshold), INNER, E.font(11), C.dim, E.font(11), C.dim)
    E.hairline(INNER)
    for _, state in ipairs({ "hostile", "neutral", "friendly" }) do
        Gui:beginHorizontalContainer()
        E.cell(string.upper(state), 70, E.font(10, "medium"), stateColor(state))
        E.cell(WHAT_IT_MEANS[state], INNER - 70, E.font(11), C.dim)
        Gui:endContainer()
    end
    Gui:text("Shooting a faction's ships costs standing with it;", E.font(11), C.dim)
    Gui:text("killing its enemies earns standing with it.", E.font(11), C.dim)
end

------------------------------------------------------------------------------
-- Career: each profession's rank and what it gives
------------------------------------------------------------------------------

local function career(_game)
    labels("Professions", "Novice → Legend")
    for _, tr in ipairs(ProfessionTracks:all()) do
        local col = Color(tr.color[1] or 0.7, tr.color[2] or 0.85, tr.color[3] or 1.0, 1.0)
        card(INNER, C.hair, function()
            Gui:setSpacing(6)
            -- Name, and a pip per rank
            Gui:beginStackContainer()
            Gui:setFixedWidth(INNER - 24)
            Gui:text(tr.name, E.font(14, "medium"), C.text)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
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
            Gui:endContainer()

            local xpText = tr.nextXp and string.format("%d / %d XP", tr.xp, tr.nextXp)
                or string.format("%d XP · max", tr.xp)
            Gui:beginStackContainer()
            Gui:setFixedWidth(INNER - 24)
            Gui:beginHorizontalContainer()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:text(tr.title, E.font(12), col)
            Gui:text(string.format(" · rank %d of %d", tr.rank, tr.maxRank), E.font(12), C.dim)
            Gui:endContainer()
            Gui:text(xpText, E.mono(11), C.dim)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
            local f = tr.nextXp and tr.xp / math.max(1, tr.nextXp) or 1
            E.bar(f, INNER - 24, col)
            Gui:text(tr.perk, E.font(12), C.sub)
            if tr.description ~= "" then
                Gui:text(tr.description, E.font(11), C.dim)
                Gui:setTextWrap(true)
                Gui:setFixedWidth(INNER - 24)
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
            Gui:beginStackContainer()
            Gui:setFixedWidth(INNER - 24)
            Gui:text(ship.name, E.font(14, "medium"), C.text)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            if flown then
                E.label("Active", C.teal)
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            end
            Gui:endContainer()
            local where = flown and ("in flight" .. (system and (" · " .. system.name) or ""))
                or ("parked · " .. tostring(ship.stationKey or "?"))
            Gui:text(string.format("%s · %s", hull and hull.displayName or "?", where), E.font(12), C.dim)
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
    { id = "inventory", label = "Inventory", key = "I", body = inventory },
    { id = "ship", label = "Ship", key = "U", body = shipTab },
    { id = "standings", label = "Standings", key = "Y", body = standings },
    { id = "career", label = "Career", key = "K", body = career },
    { id = "holdings", label = "Holdings", key = "P", body = holdings },
}

function WindowsPanel.render()
    local game = Meridian
    if not (game and game.windowsShowing and game:windowsShowing()) then return end
    local s = E.hudScale()
    local open = game.drawerTab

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

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setFixedWidth(WIDTH - 20)

    -- The tabs, on a hairline
    local clicked = nil
    Gui:beginHorizontalContainer()
    Gui:setPaddingLeft(12)
    for _, tab in ipairs(WindowsPanel.TABS) do
        local _, click = E.tab(tab.label, tab.key, tab.id == open)
        if click then clicked = tab.id end
    end
    Gui:endContainer()
    E.hairline(WIDTH - 20)

    Gui:beginVerticalContainer()
    Gui:setPadding(PAD, 22)
    Gui:setSpacing(16)
    for _, tab in ipairs(WindowsPanel.TABS) do
        if tab.id == open then tab.body(game) end
    end
    Gui:endContainer()

    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()

    if over then UIMouse.claim() end
    if clicked then
        Sfx.play("ui_click", 0.6)
        game.drawerTab = clicked
    end
end

return WindowsPanel
