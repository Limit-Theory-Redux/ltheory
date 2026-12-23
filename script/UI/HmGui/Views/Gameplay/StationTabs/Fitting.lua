local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local PlayerCargo = S.PlayerCargo
local PlayerFactories = S.PlayerFactories
local ShipFittingSystem, PlayerFleet = S.ShipFittingSystem, S.PlayerFleet
local StationFrame, state = S.StationFrame, S.state
local FitPreview = require("UI.HmGui.Views.Gameplay.StationTabs.FitPreview")
local ShipPlan = require("UI.HmGui.Views.Gameplay.StationTabs.ShipPlan")
local E = require("UI.HmGui.Styles.EdgeStyle").color
local ItemTiers = require("Shared.Definitions.ItemTiers")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local truncate, button, rule = StationFrame.truncate, StationFrame.button, StationFrame.rule
local cutText = ShipPlan.cutText
local LEFT, RIGHT = AlignHorizontal.Left, AlignHorizontal.Right
local MIDDLE = AlignVertical.Center
local game, stationKey, notify = S.game, S.stationKey, S.notify

local StationTabs = {}
------------------------------------------------------------------------------
-- SHIP FITTING: the ship from above with its slots around it, what the fit
-- comes to on either side, and the parts for the chosen slot below. Picking
-- a part shows what it would change before it is fitted.

local GAP = 14
local BAR_H = 40   -- the ship's name, and what is done to the whole ship
local SIDE_W = 384 -- a column of figures
local SIDE_GAP = 20
local STAT_ROW_H = 25
local STAT_LABEL_W = 124
local STAT_BEFORE_W = 80
local STAT_DELTA_W = 70
local STAT_VALUE_W = 110
local PARTS_H = 334 -- the parts, under the ship
local PARTS_HEAD_H = 36
local CARD_W, CARD_GAP = 264, 12
local BETTER, WORSE = E.accentHi, E.hostile

---@class (exact) FittingChange
---@field shipId integer
---@field slotId string
---@field was? FittingDefinition
---@field now? FittingDefinition

---@class (exact) FittingPart
---@field fitting FittingDefinition
---@field units integer
---@field here? boolean it is what the slot holds now

---@class (exact) FittingStatItem
---@field heading? string
---@field row? FitRow
---@field spacer? boolean

--- "▲ +12%" or "▼ -8%": the arrow and the sign say which way, not the color alone.
---@param row FitRow
---@return string text, Color color
local function changeText(row)
    if row.sign == 0 then return "", C.DIM end
    return (row.sign > 0 and "▲ " or "▼ ") .. row.change, row.sign > 0 and BETTER or WORSE
end

--- One stat row at a uniform height: two columns when unchanged, four when a
--- swap moves it (`before → after` and delta).
---@param row FitRow
---@param w number design width
local function figureRow(row, w)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(px(w), px(STAT_ROW_H))
    Gui:setChildrenAlignment(LEFT, MIDDLE)
    if row.sign == 0 then
        local labelW = w - STAT_VALUE_W
        cell(labelW, truncate(row.label, labelW, F.BODY, 13), F.BODY, 13, C.SUB)
        cell(STAT_VALUE_W, row.after, F.BODY_SEMI, 14, C.TEXT, RIGHT)
    else
        local change, color = changeText(row)
        local afterW = w - STAT_LABEL_W - STAT_BEFORE_W - STAT_DELTA_W
        cell(STAT_LABEL_W, truncate(row.label, STAT_LABEL_W, F.BODY, 13), F.BODY, 13, C.SUB)
        cell(STAT_BEFORE_W, row.before .. " →", F.BODY, 13, C.DIM, RIGHT)
        cell(afterW, row.after, F.BODY_SEMI, 14, color, RIGHT)
        cell(STAT_DELTA_W, change, F.BODY_SEMI, 13, color, RIGHT)
    end
    Gui:endContainer()
end

--- A titled list of figures; what a swap would change shows as before → after.
---@param title string
---@param rows FitRow[]
local function figures(title, rows)
    local w = SIDE_W - 32
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(px(w), px(STAT_ROW_H))
    Gui:setChildrenAlignment(LEFT, MIDDLE)
    txt(title, F.HEAD, 17, C.TEXT)
    Gui:endContainer()
    for _, row in ipairs(rows) do
        figureRow(row, w)
    end
end

--- The swap in short: what for what, its biggest gains and biggest costs.
---@param held FittingDefinition|nil
---@param pick FittingDefinition|nil
---@param before table<string, number>
---@param after table<string, number>
local function changes(held, pick, before, after)
    local w = SIDE_W - 32
    txt("Changes", F.HEAD, 17, C.TEXT)
    StationFrame.gap(1, 4)
    if not pick then
        StationFrame.para(w, "Select a part below to see what it gains and what it costs.", 13, C.DIM)
        return
    end
    cutText((held and held.displayName or "Empty") .. " →", F.BODY, 13, w, C.SUB)
    cutText(pick.displayName, F.BODY_SEMI, 14, w, StationFrame.itemColor(pick))
    StationFrame.gap(1, 6)
    local gains, costs = FitPreview.changes(before, after, 3)
    for _, list in ipairs({ gains, costs }) do
        for _, row in ipairs(list) do
            local change, color = changeText(row)
            Gui:beginHorizontalContainer()
            Gui:setFixedSize(px(w), px(23))
            Gui:setChildrenAlignment(LEFT, MIDDLE)
            cell(w - 90, row.label, F.BODY, 13, C.SUB)
            cell(90, change, F.BODY_SEMI, 14, color, RIGHT)
            Gui:endContainer()
        end
    end
    if #gains + #costs == 0 then txt("No change to these figures", F.BODY, 13, C.DIM) end
end

--- The hull's saved fits, in place of the parts.
---@param ship Entity
---@param flying PlayerShip
---@param hangar StockComponent
---@param W number
---@param refresh fun()
local function savedFits(ship, flying, hangar, W, refresh)
    local st = state.fitting
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(12))
    Gui:setChildrenAlignment(LEFT, MIDDLE)
    txt("Saved fits", F.HEAD, 19, C.TEXT)
    Gui:beginStackContainer()
    Gui:setFixedSize(px(240), px(34))
    Gui:setBackgroundColor(C.TILE)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.EDGE)
    Gui:setPadding(px(10), 0)
    Gui:setChildrenAlignment(AlignHorizontal.Stretch, MIDDLE)
    StationFrame.textField("fitPresetName", st.presetName, 220, function(typed) st.presetName = typed end):render()
    if st.presetName == "" then
        txt("Name this fit", F.BODY, 13, C.DIM)
        Gui:setAlignment(LEFT, MIDDLE)
    end
    Gui:endContainer()
    if button("Save this fit", { kind = "primary" }) then
        local ok, why = PlayerFleet:savePreset(ship, st.presetName)
        if ok then
            notify(string.format("Saved '%s' for %s", st.presetName, flying.name), true)
            st.presetName = ""
        else
            notify(StationFrame.failureText("Cannot save", why), false)
        end
    end
    Gui:endContainer()
    local presets = PlayerFleet:presetsFor(flying.hullId)
    if #presets == 0 then
        StationFrame.empty(W, "No saved fits for this hull",
            "Name the fit the ship has now and save it, to put it back later in one click.", "module")
        return
    end
    local rowH = 46
    local first, last = StationFrame.list("fitPresets", #presets, math.floor((PARTS_H - 48) / rowH), rowH,
        tostring(flying.hullId))
    for i = first, last do
        local preset = presets[i]
        StationFrame.row(rowH - 1, false)
        local parts = 0
        for _, held in ipairs({ preset.weapons, preset.modules, preset.auxiliaries, preset.keystones }) do
            for _ in pairs(held) do parts = parts + 1 end
        end
        cell(360, truncate(preset.name, 350, F.BODY_SEMI, 15), F.BODY_SEMI, 15, C.TEXT)
        cell(120, StationFrame.plural(parts, "part"), F.BODY, 13, C.SUB)
        if button("Load " .. truncate(preset.name, 130, F.BODY_SEMI, 13), { height = 32, plain = true }) then
            local ok, fitted, missing = PlayerFleet:loadPreset(ship, hangar, preset)
            if ok then
                refresh()
                notify(#missing > 0
                    and string.format("Loaded '%s' (%d fitted, missing: %s)", preset.name, fitted, table.concat(missing, ", "))
                    or string.format("Loaded '%s' (%s fitted)", preset.name, StationFrame.plural(fitted, "part")), #missing == 0)
            end
        end
        if button("Delete " .. truncate(preset.name, 130, F.BODY_SEMI, 13), { height = 32, kind = "danger", hold = true, plain = true }) then
            PlayerFleet:deletePreset(flying.hullId, preset.name)
            notify("Deleted '" .. preset.name .. "'", true)
        end
        StationFrame.endRow()
    end
    StationFrame.endList()
end

--- The ship's name and class, and what is done to all of it.
---@param flying PlayerShip
---@param class string
---@param W number
---@param refresh fun() writes the ship's record and works its stats out again
local function shipBar(flying, class, W, refresh)
    local st = state.fitting
    Gui:beginStackContainer()
    Gui:setFixedSize(px(W), px(BAR_H))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(LEFT, MIDDLE)
    Gui:setChildrenAlignment(LEFT, MIDDLE)
    Gui:setSpacing(px(14))
    txt(flying.name, F.HEAD, 24, C.TEXT)
    local hull = PlayerFleet.hullOf(flying)
    txt(ItemTiers.classLabel(class) .. (hull and hull.role and "  ·  " .. hull.role or ""), F.BODY, 14, C.SUB)
    -- What the hull does by itself; a Chimera is rigged for one of several
    local running = PlayerFleet.traitOf(flying)
    local traits = hull and hull.traits or {}
    for i, trait in ipairs(traits) do
        if #traits == 1 then
            txt(trait.displayName, F.BODY_SEMI, 14, C.ACCENT_HI)
        elseif button(trait.displayName, { kind = trait == running and "on" or nil }) and trait ~= running then
            game():setShipRole(i)
            refresh()
            notify(string.format("Rigged as a %s", trait.displayName:lower()))
        end
    end
    if running then txt(running.description, F.BODY, 13, C.SUB) end
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(RIGHT, MIDDLE)
    Gui:setChildrenAlignment(LEFT, MIDDLE)
    Gui:setSpacing(px(10))
    local ShipInsurance = require("Modules.Economy.Managers.ShipInsurance")
    if ShipInsurance:policyFor(flying.id) then
        txt("✓ Hull insured", F.BODY_SEMI, 13, C.VALUE)
    else
        local cost = ShipInsurance:quote(flying, "hull")
        if button(string.format("Insure hull  %s", StationFrame.credits(cost)),
                { enabled = require("Modules.Economy.Managers.PlayerWallet").balance >= cost }) then
            local ok, err = ShipInsurance:buy(flying, "hull")
            notify(ok and "Hull covered: if it is lost, a new one waits for you."
                or StationFrame.failureText("Insurance failed", err), ok)
        end
    end
    if button(st.saved and "Back to parts" or "Saved fits", { kind = st.saved and "on" or nil }) then
        st.saved = not st.saved
    end
    if button("Strip all", { kind = "danger", hold = true, popupHold = true,
            enabled = PlayerFleet.fittingCount(flying) > 0 }) then
        game():stripShip(flying)
    end
    Gui:endContainer()
    Gui:endContainer()
end

---@param _station Entity
---@param W number
---@param H number
function StationTabs.fitting(_station, W, H)
    local st = state.fitting
    local g = game()
    local key = stationKey()
    local ship = g.playerShip
    local ConstructComponents = require("Modules.Constructs.Components")
    local loadout = ship and ship:isValid() and ship:get(ConstructComponents.Loadout)
    local hangar = key and PlayerFactories:hangar(key)
    local flying = PlayerFleet:active()
    if not ship or not loadout or not hangar or not flying then
        StationFrame.panel(W, H, { pad = 24 })
        txt("This ship cannot be refitted.", F.BODY, 16, C.DIM)
        StationFrame.endPanel()
        return
    end

    local function refresh()
        PlayerFleet:record(ship)
        g:applyFitToShip()
    end

    -- The slots: the weapon mounts, then what goes inside
    ---@type FittingSlotRow[], FittingSlotRow[]
    local mounts, inside = {}, {}
    for _, mount in ipairs(ShipFittingSystem:mounts(ship)) do
        mounts[#mounts + 1] = { kind = "mount", id = "mount:" .. mount.mountId, mountId = mount.mountId,
            label = ShipFittingSystem.formatMountName(mount.mountId), size = mount.sizeClass or "S",
            fitted = loadout:getWeapon(mount.mountId) }
    end
    local class = loadout.hullClass or "S"
    for slot = 1, loadout:getModuleSlots() do
        inside[#inside + 1] = { kind = "module", id = "module:" .. slot, slot = slot, size = class,
            label = "Module " .. slot, fitted = loadout:getModule(slot) }
    end
    for slot = 1, loadout:getAuxiliarySlots() do
        inside[#inside + 1] = { kind = "auxiliary", id = "aux:" .. slot, slot = slot, size = class,
            label = "Auxiliary " .. slot, fitted = loadout:getAuxiliary(slot) }
    end
    for slot = 1, loadout:getKeystoneSlots() do
        inside[#inside + 1] = { kind = "keystone", id = "key:" .. slot, slot = slot, size = class,
            label = "Keystone", fitted = loadout:getKeystone(slot) }
    end
    ---@type FittingSlotRow[]
    local slots = {}
    ---@type table<string, FittingSlotRow>
    local byId = {}
    for _, list in ipairs({ mounts, inside }) do
        for _, s in ipairs(list) do
            slots[#slots + 1] = s
            byId[s.id] = s
        end
    end
    local selected = st.slot and byId[st.slot] or slots[1]
    st.slot = selected and selected.id

    ---@param def FittingDefinition
    ---@param s FittingSlotRow
    ---@return boolean
    local function fits(def, s)
        if s.kind == "mount" then return def.slot == "weapon" and ShipFittingSystem:weaponFits(def, s.size) end
        if s.kind == "auxiliary" then return def:isAuxiliary() and ShipFittingSystem:auxiliaryFits(def, loadout.hullClass) end
        if s.kind == "keystone" then return def:isKeystone() and ShipFittingSystem:keystoneFits(def, loadout.hullClass) end
        return def.slot == "module" and ShipFittingSystem:moduleFits(def, loadout.hullClass)
    end
    ---@param def FittingDefinition
    ---@param s FittingSlotRow
    ---@return boolean
    local function fitInto(def, s)
        ---@type boolean, string|nil
        local ok, reason
        if s.kind == "mount" then
            ok, reason = ShipFittingSystem:fitWeapon(ship, hangar, s.mountId, def)
            if ok and not def:isTool() then require("Modules.Progression.Academy"):note("fitGun") end
        elseif s.kind == "auxiliary" then
            ok, reason = ShipFittingSystem:fitAuxiliary(ship, hangar, s.slot, def)
        elseif s.kind == "keystone" then
            ok, reason = ShipFittingSystem:fitKeystone(ship, hangar, s.slot, def)
        else
            ok, reason = ShipFittingSystem:fitModule(ship, hangar, s.slot, def)
        end
        notify(ok and string.format("%s fitted", def.displayName) or StationFrame.failureText("Cannot fit", reason), ok)
        if ok then refresh() end
        return ok
    end
    ---@param s FittingSlotRow
    ---@return boolean
    local function unfit(s)
        ---@type boolean, string|nil
        local ok, reason
        if s.kind == "mount" then ok, reason = ShipFittingSystem:unfitWeapon(ship, hangar, s.mountId)
        elseif s.kind == "auxiliary" then ok, reason = ShipFittingSystem:unfitAuxiliary(ship, hangar, s.slot)
        elseif s.kind == "keystone" then ok, reason = ShipFittingSystem:unfitKeystone(ship, hangar, s.slot)
        else ok, reason = ShipFittingSystem:unfitModule(ship, hangar, s.slot) end
        if ok then
            refresh()
            notify(string.format("%s back in storage", s.fitted and s.fitted.displayName or "It"))
        else
            notify(StationFrame.failureText("Cannot remove", reason), false)
        end
        return ok
    end

    -- What undo would put back: the last change, while its slot still holds
    -- what it left there (a loaded fit or a stripped ship ends it)
    ---@type FittingChange|nil
    local last = st.history[#st.history]
    ---@type FittingSlotRow|nil
    local lastSlot = nil
    if last then
        if last.shipId == flying.id then lastSlot = byId[last.slotId] end
        if not lastSlot or lastSlot.fitted ~= last.now then st.history, last, lastSlot = {}, nil, nil end
    end

    -- The parts for the slot: what it holds, then what is in storage
    local query = StationFrame.query("fitParts")
    ---@type FittingPart[]
    local parts = {}
    ---@type FittingDefinition|nil
    local pick = nil
    local held = selected and selected.fitted
    if selected then
        if held and StationFrame.matches(query, held.displayName) then
            parts[1] = { fitting = held, units = 0, here = true }
        end
        for _, row in ipairs(ShipFittingSystem:fittableFrom(ship, hangar)) do
            if held and row.fitting.id == held.id then
                if parts[1] and parts[1].here then parts[1].units = row.units end
            elseif fits(row.fitting, selected) then
                if row.fitting.id == st.pick then pick = row.fitting end
                if StationFrame.matches(query, row.fitting.displayName) then
                    parts[#parts + 1] = { fitting = row.fitting, units = row.units }
                end
            end
        end
    end
    if not pick then st.pick = nil end

    -- What the ship comes to now, and with the picked part in the slot
    ---@type FittingDefinition[], FittingDefinition[], FittingDefinition[]
    local fitted, others, trial = {}, {}, {}
    for _, s in ipairs(slots) do
        if s.fitted then fitted[#fitted + 1] = s.fitted end
        if s.fitted and s ~= selected then others[#others + 1] = s.fitted end
        -- (the picked part in its own mount: a Vow Engine goes by their order)
        local tried = s.fitted
        if s == selected then tried = pick end
        if tried then trial[#trial + 1] = tried end
    end
    local _, hold = PlayerCargo:getLoad()
    local statsNow = ShipFittingSystem:computeStats(ship, fitted)
    local before = FitPreview.figures(statsNow, fitted, hold)
    local after = before
    if pick then
        local stats = ShipFittingSystem:computeStats(ship, trial)
        after = FitPreview.figures(stats, trial,
            math.max(200, hold + (stats.cargoMass or 0) - (statsNow.cargoMass or 0)))
    end

    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(W), px(H))
    Gui:setSpacing(px(GAP))
    shipBar(flying, class, W, refresh)

    -- The ship, and its figures either side
    local mainH = H - BAR_H - PARTS_H - 3 * GAP
    local midW = W - 2 * (SIDE_W + SIDE_GAP)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(px(W), px(mainH))
    Gui:setSpacing(px(SIDE_GAP))
    local function beginSide()
        Gui:beginVerticalContainer()
        Gui:setFixedSize(px(SIDE_W), px(mainH))
        Gui:setClipping(true)
        Gui:setBackgroundColor(C.TILE)
        Gui:setPadding(px(16), px(14))
    end
    beginSide()
    local defenseRows = FitPreview.rows("defense", before, after)
    local avionicsRows = FitPreview.rows("avionics", before, after)
    ---@type FittingStatItem[]
    local leftItems = { { heading = "Defense" } }
    for _, row in ipairs(defenseRows) do leftItems[#leftItems + 1] = { row = row } end
    leftItems[#leftItems + 1] = { spacer = true }
    leftItems[#leftItems + 1] = { heading = "Avionics" }
    for _, row in ipairs(avionicsRows) do leftItems[#leftItems + 1] = { row = row } end
    local leftVisible = math.max(1, math.floor((mainH - 28) / STAT_ROW_H))
    local leftW = SIDE_W - 32 - (#leftItems > leftVisible and 8 or 0)
    local firstStat, lastStat = StationFrame.list("fitStats", #leftItems, leftVisible, STAT_ROW_H,
        tostring(flying.id))
    for i = firstStat, lastStat do
        local item = leftItems[i]
        if item.heading then
            Gui:beginHorizontalContainer()
            Gui:setFixedSize(px(leftW), px(STAT_ROW_H))
            Gui:setChildrenAlignment(LEFT, MIDDLE)
            txt(item.heading, F.HEAD, 17, C.TEXT)
            Gui:endContainer()
        elseif item.row then
            figureRow(item.row, leftW)
        else
            StationFrame.gap(1, STAT_ROW_H)
        end
    end
    StationFrame.endList()
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(midW), px(mainH))
    Gui:setSpacing(px(ShipPlan.TILE_GAP))
    local tilesH = ShipPlan.moduleRows(#inside) * (ShipPlan.TILE_H + ShipPlan.TILE_GAP)
    local clicked = ShipPlan.mounts(ship, mounts, selected, midW, mainH - tilesH)
    clicked = ShipPlan.modules(inside, selected, midW) or clicked
    Gui:endContainer()
    beginSide()
    figures("Offense", FitPreview.rows("offense", before, after))
    StationFrame.gap(1, 14)
    changes(held, pick, before, after)
    Gui:endContainer()
    Gui:endContainer()
    if clicked and clicked ~= st.slot then
        st.slot, st.pick, st.saved = clicked, nil, false
        StationFrame.clearSearch("fitParts")
    end

    -- The parts for the slot, or the hull's saved fits
    rule()
    if st.saved then
        savedFits(ship, flying, hangar, W, refresh)
        Gui:endContainer()
        return
    end

    --- Put a part in a slot, or take out what it holds (nil), and keep it to undo.
    ---@param s FittingSlotRow
    ---@param def FittingDefinition|nil
    local function change(s, def)
        ---@type boolean
        local done
        if def then done = fitInto(def, s) else done = unfit(s) end
        if done then
            st.history[#st.history + 1] = { shipId = flying.id, slotId = s.id, was = s.fitted, now = def }
            st.pick = nil
        end
    end
    Gui:beginStackContainer()
    Gui:setFixedSize(px(W), px(PARTS_HEAD_H))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(LEFT, MIDDLE)
    Gui:setChildrenAlignment(LEFT, MIDDLE)
    Gui:setSpacing(px(12))
    if selected then
        txt("Parts for " .. selected.label, F.HEAD, 19, C.TEXT)
        local size = ItemTiers.classLabel(selected.size)
        txt(size == "Small" and "Small only" or size .. " or smaller", F.BODY, 13, C.SUB)
        StationFrame.search("fitParts", 200, "Search parts")
    else
        txt("This hull has no slots", F.HEAD, 19, C.DIM)
    end
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(RIGHT, MIDDLE)
    Gui:setSpacing(px(10))
    if button("Undo", { enabled = last ~= nil }) and last and lastSlot then
        ---@type boolean
        local done
        if last.was then done = fitInto(last.was, lastSlot) else done = unfit(lastSlot) end
        if done then
            table.remove(st.history)
            st.slot, st.pick = lastSlot.id, nil
        end
    end
    if button("Remove part", { enabled = held ~= nil }) and selected then change(selected, nil) end
    if button(pick and "Fit " .. pick.displayName or "Select a part to fit",
            { kind = "primary", enabled = pick ~= nil, plain = true }) and selected and pick then
        change(selected, pick)
    end
    Gui:endContainer()
    Gui:endContainer()

    if selected and #parts == 0 then
        if query ~= "" then
            StationFrame.empty(W, string.format("Nothing matches '%s'", query),
                "Try part of the name, or clear the search.", "info")
        else
            StationFrame.empty(W, "Nothing in storage fits this slot",
                "Buy parts on the Market, or build them in Industry: they show here once they are in storage.", "module")
        end
    elseif selected then
        local stripH = PARTS_H - PARTS_HEAD_H - GAP
        local first, final = StationFrame.strip("fitParts", #parts, CARD_W, W, stripH, CARD_GAP)
        for i = first, final do
            local part = parts[i]
            local def = part.fitting
            local on = pick ~= nil and def.id == pick.id
            local stacks = not part.here and FitPreview.stacksWith(def, others)
            local keyed, enter = StationFrame.navSlot()
            local hover = ItemTooltip.card(def, {
                scale = StationFrame.scale(), width = CARD_W, height = stripH - 10,
                fill = on and C.SELECT or C.TILE,
                border = on and C.ACCENT or (keyed and C.ACCENT_HI or (part.here and E.dim or C.EDGE)),
                count = part.units,
                note = stacks and "Reduced: stacks with " .. stacks.displayName or nil,
                band = on and { label = "✓ Selected", fill = C.ACCENT, ink = E.ink }
                    or (part.here and { label = "Fitted now", fill = E.edgeBright, ink = C.TEXT }) or nil,
            })
            if enter and on then
                change(selected, def)
            elseif enter or ShipPlan.pressed(hover) then
                -- Pick it, or let it go (what is fitted already is the ship as it is)
                st.pick = not part.here and not on and def.id or nil
                S.Sfx.play("ui_click", 0.6)
            end
        end
        StationFrame.endStrip(stripH)
    end
    Gui:endContainer()
end


return StationTabs.fitting
