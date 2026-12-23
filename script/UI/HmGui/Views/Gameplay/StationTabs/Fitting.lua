local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local PlayerCargo = S.PlayerCargo
local PlayerFactories = S.PlayerFactories
local ShipFittingSystem, PlayerFleet = S.ShipFittingSystem, S.PlayerFleet
local StationFrame, state = S.StationFrame, S.state
local C, F = StationFrame.C, StationFrame.F
local px, txt, cell = StationFrame.px, StationFrame.txt, StationFrame.cell
local grouped, truncate = StationFrame.grouped, StationFrame.truncate
local button, rule = StationFrame.button, StationFrame.rule
local RIGHT = AlignHorizontal.Right
local game, stationKey, notify = S.game, S.stationKey, S.notify

local StationTabs = {}
------------------------------------------------------------------------------
-- SHIP FITTING

local FIT_FILTERS = {
    { id = "slot", label = "COMPATIBLE" }, -- what the selected slot takes
    { id = "all", label = "ALL" },
}
---@class (exact) FittingSlotRow
---@field kind "mount"|"module"|"auxiliary"|"keystone"
---@field id string
---@field mountId? string
---@field size? string
---@field slot? integer
---@field fitted? FittingDefinition

---@class (exact) FittingSlotGroup
---@field key string
---@field label string
---@field color Color
---@field title? string
---@field order integer
---@field slots FittingSlotRow[]
---@field continued? boolean
---@field total? FittingSlotRow[]

---@param def FittingDefinition
---@return "module"|"tool"|"weapon"
local function fitKind(def)
    if def.slot ~= "weapon" then return "module" end
    return def.tool and "tool" or "weapon"
end
local SIZE_ORDER = { s = 1, m = 2, l = 3, c = 4 }
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
local TONE_COLOR = { good = C.GAIN, warn = C.WARN, normal = C.TEXT }

--- A size class as written on the page: "s" -> "S", "c" -> "C" (Capital).
---@param class string|nil
---@return string
local function sizeLetter(class)
    return tostring(class or "S"):upper()
end

local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
--- A gun's damage a second and range in km on this fit.
---@param fitting FittingDefinition
---@param stats { weaponDamage?: number, weaponRange?: number, [string]: unknown }
---@return number dps
---@return number km
local function weaponFigures(fitting, stats)
    local weapon = fitting.weaponId and WeaponRegistry:get(fitting.weaponId)
    if not weapon then return 0, 0 end
    local dps = WeaponRegistry:getDamagePerSecond(weapon)
    if dps <= 0 and (weapon.cooldown or 0) > 0 then dps = (weapon.damage or 0) / weapon.cooldown end
    local km = (ScaleConfig:toRealMeters(weapon.range or 0, "starSystem") --[[@as number]]) / 1000
    return dps * (stats.weaponDamage or 1), km * (stats.weaponRange or 1)
end

--- A fitting's attributes as label / value rows `width` wide (design px).
---@param fitting FittingDefinition
---@param width number
local function attributeRows(fitting, width)
    local attrs = fitting:attributes()
    if #attrs == 0 then return end
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(px(width))
    Gui:setSpacing(px(4))
    for _, attr in ipairs(attrs) do
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(width))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        local labelW = math.floor(width * 0.45)
        local valW = width - labelW
        cell(labelW, truncate(attr.label, labelW, F.BODY, 13), F.BODY, 13, C.DIM)
        cell(valW, truncate(attr.value, valW, F.BODY_SEMI, 13), F.BODY_SEMI, 13,
            TONE_COLOR[attr.tone] or C.TEXT, RIGHT)
        Gui:endContainer()
    end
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
    if not ship or not loadout or not hangar then
        StationFrame.panel(W, H, { pad = 24 })
        txt("This ship cannot be refitted.", F.BODY, 16, C.DIM)
        StationFrame.endPanel()
        return
    end
    local flying = PlayerFleet:active()

    local function refresh()
        PlayerFleet:record(ship)
        g:applyFitToShip()
    end

    -- The slots: mounts by size, then modules, dedicated Auxiliary (A), and Capital Keystone (K)
    ---@type FittingSlotRow[]
    local slots = {}
    for _, mount in ipairs(ShipFittingSystem:mounts(ship)) do
        slots[#slots + 1] = { kind = "mount", id = "mount:" .. mount.mountId, mountId = mount.mountId,
            size = mount.sizeClass, fitted = loadout:getWeapon(mount.mountId) }
    end
    for slot = 1, loadout:getModuleSlots() do
        slots[#slots + 1] = { kind = "module", id = "module:" .. slot, slot = slot, fitted = loadout:getModule(slot) }
    end
    for slot = 1, loadout:getAuxiliarySlots() do
        slots[#slots + 1] = { kind = "auxiliary", id = "aux:" .. slot, slot = slot, fitted = loadout:getAuxiliary(slot) }
    end
    for slot = 1, loadout:getKeystoneSlots() do
        slots[#slots + 1] = { kind = "keystone", id = "key:" .. slot, slot = slot, fitted = loadout:getKeystone(slot) }
    end
    ---@type FittingSlotRow|nil
    local selected = nil
    for _, s in ipairs(slots) do if s.id == st.slot then selected = s end end
    if not selected then selected = slots[1]; st.slot = selected and selected.id end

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
    end
    ---@param s FittingSlotRow
    local function unfit(s)
        ---@type boolean
        local ok
        if s.kind == "mount" then ok = ShipFittingSystem:unfitWeapon(ship, hangar, s.mountId)
        elseif s.kind == "auxiliary" then ok = ShipFittingSystem:unfitAuxiliary(ship, hangar, s.slot)
        elseif s.kind == "keystone" then ok = ShipFittingSystem:unfitKeystone(ship, hangar, s.slot)
        else ok = ShipFittingSystem:unfitModule(ship, hangar, s.slot) end
        if ok then
            refresh()
            notify(string.format("%s back in storage", s.fitted and s.fitted.displayName or "It"))
        end
    end

    local leftW, rightW = 380, 400
    local midW = W - leftW - rightW - 48

    -- Modules in the hangar
    ---@type { fitting: FittingDefinition, units: integer }[]
    local avail = {}
    local query = StationFrame.query("fitAvail")
    for _, row in ipairs(ShipFittingSystem:fittableFrom(ship, hangar)) do
        ---@type boolean
        local keep
        if st.filter == "slot" then
            keep = selected ~= nil and fits(row.fitting, selected)
        else
            keep = st.filter == "all" or fitKind(row.fitting) == st.filter
        end
        if keep and StationFrame.matches(query, row.fitting.displayName) then avail[#avail + 1] = row end
    end
    StationFrame.panel(leftW, H)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(16), px(16))
    Gui:setSpacing(px(12))
    txt("Inventory", F.HEAD, 19, C.TEXT)
    if st.filter ~= "slot" and st.filter ~= "all" then st.filter = "slot" end
    local pick = StationFrame.filters(FIT_FILTERS, st.filter)
    if pick then st.filter = pick end
    StationFrame.search("fitAvail", leftW - 32 - 40, "Search modules")
    Gui:endContainer()
    rule()
    local visible = math.max(1, math.floor((H - 120 - 70 - 40) / StationFrame.CARD))
    local first, last = StationFrame.list("fitAvail", #avail, visible, StationFrame.CARD)
    if #avail == 0 and query ~= "" then
        StationFrame.empty(leftW, string.format("Nothing matches '%s'", query),
            "Try part of the name, or clear the search.", "info")
    elseif #avail == 0 then
        StationFrame.empty(leftW, st.filter == "slot" and "Nothing here fits this slot" or "Nothing here to fit",
            "Buy modules and weapons on the Market, or build them in Industry: they show here once they are in storage.",
            "module")
    end
    for i = first, last do
        local row = avail[i]
        local kind = fitKind(row.fitting)
        local good = selected and fits(row.fitting, selected)
        local _, click = StationFrame.row(StationFrame.CARD, false, 16, 12)
        StationFrame.itemBadge(row.fitting, 32)
        ---@type string
        local classBadge
        if row.fitting:isKeystone() then
            classBadge = "K · C Keystone"
        elseif row.fitting:isAuxiliary() then
            classBadge = "A · " .. sizeLetter(row.fitting.moduleClass) .. " Auxiliary"
        elseif kind == "module" then
            classBadge = sizeLetter(row.fitting.moduleClass) .. " Module"
        else
            classBadge = row.fitting.tool
                and ("A · " .. sizeLetter(row.fitting.sizeClass) .. " Tool")
                or (sizeLetter(row.fitting.sizeClass) .. " Weapon")
        end
        local rawSub = (kind ~= "weapon" and kind ~= "tool") and row.fitting:describeEffects()
            or (row.fitting.description or "")
        if selected and not good then rawSub = "won't fit slot · " .. rawSub end
        local classW = 94
        local itemW = leftW - 32 - 32 - classW - 56 - 32
        local sub = truncate(rawSub, itemW, F.BODY, 12)
        StationFrame.itemTwoLine(itemW, row.fitting, sub, 22, true)
        cell(classW, classBadge, F.BODY_SEMI, 12, C.SUB, RIGHT)
        cell(56, "×" .. grouped(row.units), F.BODY, 14, C.SUB, RIGHT)
        StationFrame.endRow()
        if click then
            -- Into the selected slot if it takes it, else the first free one that does
            local target = good and selected or nil
            if not target then
                for _, s in ipairs(slots) do
                    if not s.fitted and fits(row.fitting, s) then target = s break end
                end
            end
            if target then fitInto(row.fitting, target)
            else notify(string.format("No %s slot here takes %s",
                row.fitting:isKeystone() and "Keystone (K)"
                    or (row.fitting:isAuxiliary() and "Auxiliary (A)"
                    or (kind == "module" and "module" or "mount")),
                row.fitting.displayName), false) end
        end
    end
    StationFrame.endList()
    StationFrame.more(#avail, last, 16)
    rule()
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
    Gui:setPadding(px(16), px(12))
    StationFrame.para(leftW - 32, "COMPATIBLE lists what the selected slot takes. Click a part to fit it there "
        .. "(or into the first free slot that takes it).",
        13, C.DIM)
    Gui:endContainer()
    StationFrame.endPanel()

    -- The ship and its slots
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(midW), px(H))
    Gui:setSpacing(px(16))
    StationFrame.panel(midW, 96)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(px(24), px(18))
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    txt(flying and flying.name or "Your ship", F.HEAD, 28, C.TEXT)
    txt(PlayerFleet.classLine(flying), F.BODY, 14, C.DIM)
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setSpacing(px(16))
    txt(PlayerFleet.describe(flying), F.BODY, 13, C.VALUE)
    if button("STRIP ALL", { height = 38, size = 13, kind = "danger", hold = true, popupHold = true,
            enabled = PlayerFleet.fittingCount(flying) > 0 }) and flying then
        g:stripShip(flying)
    end
    Gui:endContainer()
    Gui:endContainer()
    StationFrame.endPanel()

    local topH = 96 + 16
    -- Hull Insurance strip
    if flying then
        local ShipInsurance = require("Modules.Economy.Managers.ShipInsurance")
        local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
        local policy = ShipInsurance:policyFor(flying.id)
        local cost = ShipInsurance:quote(flying, "hull")
        StationFrame.panel(midW, 48)
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setPadding(px(20), px(8))
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(px(12))
        txt(policy and "INSURED" or "UNINSURED", F.BODY_SEMI, 14, policy and C.VALUE or C.WARN)
        Gui:endContainer()
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setSpacing(px(8))
        if not policy then
            if button(string.format("INSURE HULL (%s)", StationFrame.credits(cost)),
                { height = 30, size = StationFrame.type.caption, enabled = PlayerWallet.balance >= cost }) then
                local ok, err = ShipInsurance:buy(flying, "hull")
                notify(ok and "Hull covered: if it is lost, a new one waits for you."
                    or StationFrame.failureText("Insurance failed", err), ok)
            end
        end
        Gui:endContainer()
        Gui:endContainer()
        StationFrame.endPanel()

        -- Saved Fittings strip (per-hull named presets)
        local TextEntry = require("UI.HmGui.Components.TextEntry")
        local presets = PlayerFleet:presetsFor(flying.hullId)
        local presetInnerW = midW - 32
        local presetRowH = 34
        local presetsPerRow = math.max(1, math.min(3, math.floor((presetInnerW - 20 + 8) / (210 + 8))))
        local presetTotalRows = math.ceil(#presets / presetsPerRow)
        local presetVisRows = math.min(presetTotalRows, 2)
        local presetsH = #presets > 0 and (52 + presetVisRows * presetRowH) or 48
        topH = topH + (48 + 16) + (presetsH + 16)
        st.presetName = st.presetName or ""
        StationFrame.panel(midW, presetsH, { pad = 16, padY = 8, spacing = 6 })
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(presetInnerW))
        Gui:setSpacing(px(8))
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        txt("SAVED FITS", F.BODY_SEMI, StationFrame.type.label, C.DIM)
        Gui:beginStackContainer()
        Gui:setFixedSize(px(170), px(30))
        Gui:setBackgroundColor(C.TILE)
        Gui:setBorderWidth(px(1))
        Gui:setBorderColor(C.RULE)
        Gui:setPadding(px(8), 0)
        Gui:setChildrenAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
        TextEntry.text("fitPresetName", st.presetName, {
            width = px(154),
            size = px(13),
            color = C.TEXT,
            selection = C.SELECT,
        }, function(val) st.presetName = val end):render()
        if st.presetName == "" then
            txt("Name fit...", F.BODY, 12, C.DIM)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        end
        Gui:endContainer()
        if button("SAVE FIT", { height = 30, size = StationFrame.type.caption, pad = 10, kind = "primary" }) then
            local ok, why = PlayerFleet:savePreset(ship, st.presetName)
            if ok then
                notify(string.format("Saved '%s' for %s", st.presetName, flying.name), true)
                st.presetName = ""
            else
                notify(StationFrame.failureText("Cannot save", why), false)
            end
        end
        Gui:endContainer()
        if #presets > 0 then
            local hasPresetBar = presetTotalRows > presetVisRows
            local presetListW = presetInnerW - (hasPresetBar and 20 or 0)
            local presetCellW = math.floor((presetListW - (presetsPerRow - 1) * 8) / presetsPerRow)
            local delW, delGap = 26, 4
            local loadW = math.max(80, presetCellW - delW - delGap)
            local firstRow, lastRow = StationFrame.list("fitPresets", presetTotalRows, presetVisRows,
                presetRowH, tostring(flying.hullId or ""))
            ---@type string|nil
            local deletePresetName = nil
            for row = firstRow, lastRow do
                local startIdx = (row - 1) * presetsPerRow + 1
                local endIdx = math.min(#presets, startIdx + presetsPerRow - 1)
                Gui:beginHorizontalContainer()
                Gui:setFixedSize(px(presetListW), px(presetRowH))
                Gui:setSpacing(px(8))
                Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                for idx = startIdx, endIdx do
                    local p = presets[idx]
                    Gui:beginHorizontalContainer()
                    Gui:setFixedSize(px(presetCellW), px(28))
                    Gui:setSpacing(px(delGap))
                    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
                    if button(truncate(p.name, math.max(24, loadW - 16), F.BODY_SEMI, StationFrame.type.caption), { width = loadW, height = 28, size = StationFrame.type.caption, pad = 8 }) then
                        local ok, fitted, missing = PlayerFleet:loadPreset(ship, hangar, p)
                        if ok then
                            refresh()
                            if #missing > 0 then
                                notify(string.format("Loaded '%s' (%d fitted, missing: %s)",
                                    p.name, fitted, table.concat(missing, ", ")), false)
                            else
                                notify(string.format("Loaded '%s' (%d parts fitted)", p.name, fitted), true)
                            end
                        end
                    end
                    if button("×", { height = 28, width = delW, size = StationFrame.type.caption }) then
                        deletePresetName = p.name
                    end
                    Gui:endContainer()
                end
                Gui:endContainer()
            end
            StationFrame.endList()
            if deletePresetName then
                PlayerFleet:deletePreset(flying.hullId, deletePresetName)
                notify("Deleted preset '" .. deletePresetName .. "'", true)
            end
        end
        StationFrame.endPanel()
    end

    -- Groups: mounts by size, then modules, then dedicated Auxiliary (A) & Keystone (K)
    ---@type FittingSlotGroup[]
    local groups = {}
    ---@type table<string, FittingSlotGroup>
    local byKey = {}
    for _, s in ipairs(slots) do
        ---@type string, string, Color, integer
        local gk, label, color, order
        if s.kind == "mount" then
            gk = "mount:" .. tostring(s.size)
            label = string.format("%s MOUNTS", sizeLetter(s.size))
            color = C.ACCENT
            order = SIZE_ORDER[s.size] or 5
        elseif s.kind == "auxiliary" then
            gk = "auxiliary"
            label = string.format("A · %s AUXILIARY", sizeLetter(loadout.hullClass))
            color = C.GAIN
            order = 10
        elseif s.kind == "keystone" then
            gk = "keystone"
            label = "K · KEYSTONE CORE"
            color = C.WARN
            order = 11
        else
            gk = "module"
            label = string.format("%s MODULES", sizeLetter(loadout.hullClass))
            color = C.VALUE
            order = 9
        end
        if not byKey[gk] then
            byKey[gk] = {
                key = gk,
                label = label,
                color = color,
                order = order,
                slots = {},
            }
            groups[#groups + 1] = byKey[gk]
        end
        table.insert(byKey[gk].slots, s)
    end
    table.sort(groups, function(a, b) return a.order < b.order end)
    local colW = math.floor((midW - 16) / 2)
    -- Into the two columns, the taller one taking the next group. A group
    -- too long for the room under the ship (a capital's many module slots)
    -- is split in two, its halves side by side, until the slots fit.
    local room = H - topH
    ---@type FittingSlotGroup[][]
    local columns = { {}, {} }
    ---@type number[]
    local heights = { 0, 0 }
    ---@param grp FittingSlotGroup
    ---@return number
    local function heightOf(grp) return 50 + #grp.slots * 60 end
    local function balance()
        columns = { {}, {} }
        heights = { 0, 0 }
        for _, grp in ipairs(groups) do
            local c = heights[1] <= heights[2] and 1 or 2
            table.insert(columns[c], grp)
            heights[c] = heights[c] + heightOf(grp) + 16
        end
    end
    balance()
    for _ = 1, 4 do
        if math.max(heights[1], heights[2]) <= room then break end
        ---@type FittingSlotGroup|nil
        local longest = nil
        ---@type integer|nil
        local at = nil
        for i, grp in ipairs(groups) do
            if #grp.slots >= 4 and (not longest or #grp.slots > #longest.slots) then longest, at = grp, i end
        end
        if not longest or not at then break end
        local half = math.ceil(#longest.slots / 2)
        ---@type FittingSlotGroup
        local rest = { key = longest.key .. "+", label = longest.label, color = longest.color,
            order = longest.order, slots = {}, continued = true, total = longest.total or longest.slots }
        for i = half + 1, #longest.slots do rest.slots[#rest.slots + 1] = longest.slots[i] end
        longest.total = longest.total or longest.slots
        ---@type FittingSlotRow[]
        local kept = {}
        for i = 1, half do kept[i] = longest.slots[i] end
        longest.slots = kept
        table.insert(groups, at + 1, rest)
        -- (a split group's halves go one to each column: the first half
        -- left, the second right, in slot order)
        columns = { {}, {} }
        heights = { 0, 0 }
        for _, grp in ipairs(groups) do
            ---@type integer
            local c
            if grp.continued then c = 2 elseif grp.total then c = 1 else c = heights[1] <= heights[2] and 1 or 2 end
            table.insert(columns[c], grp)
            heights[c] = heights[c] + heightOf(grp) + 16
        end
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(px(16))
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    for c = 1, 2 do
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(px(colW))
        Gui:setSpacing(px(16))
        for _, grp in ipairs(columns[c]) do
            -- (a split group's count is over all its slots, on its first half)
            local all = grp.total or grp.slots
            local used = 0
            for _, s in ipairs(all) do if s.fitted then used = used + 1 end end
            StationFrame.panel(colW, nil, { pad = 16, padY = 14, spacing = 8 })
            Gui:beginStackContainer()
            Gui:setFixedWidth(px(colW - 32))
            txt(grp.continued and (grp.label .. " (cont.)") or grp.label, F.HEAD, 15, grp.color)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            if not grp.continued then
                txt(string.format("%d / %d", used, #all), F.BODY, 12, C.DIM)
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            end
            Gui:endContainer()
            for _, s in ipairs(grp.slots) do
                local on = s.id == st.slot
                Gui:beginStackContainer()
                Gui:setFixedSize(px(colW - 32), px(52))
                local hover = Gui:isMouseOver(FocusType.Mouse)
                Gui:setBackgroundColor(on and C.SELECT or (hover and C.HOVER or C.TILE))
                Gui:setBorderWidth(1)
                Gui:setBorderColor(on and grp.color or (s.fitted and C.EDGE or C.DASH))
                if s.fitted then
                    Gui:beginStackContainer()
                    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
                    Gui:setFixedWidth(px(3))
                    Gui:setBackgroundColor(grp.color)
                    Gui:endContainer()
                end
                Gui:beginVerticalContainer()
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setPadding(px(12), 0)
                local slotTextW = colW - 32 - 24
                txt(s.fitted and truncate(s.fitted.displayName, slotTextW, F.BODY_SEMI, 14) or (s.kind == "mount"
                        and string.format("Empty %s Mount", sizeLetter(s.size))
                        or string.format("Empty %s Module Slot", sizeLetter(loadout.hullClass))),
                    F.BODY_SEMI, 14, s.fitted and StationFrame.itemColor(s.fitted) or C.DIM)
                txt(s.kind == "mount" and ShipFittingSystem.formatMountName(s.mountId)
                    or (s.fitted and truncate(s.fitted:describeEffects(), slotTextW, F.BODY, 12) or string.format("Slot %d", s.slot)),
                    F.BODY, 12, C.DIM)
                Gui:endContainer()
                Gui:endContainer()
                if hover and s.fitted then ItemTooltip.hover(s.fitted) end
                -- Picking a slot lists what goes in it
                if hover and Input:mouse():isPressed(MouseControl.Left) then st.slot, st.filter = s.id, "slot" end
            end
            StationFrame.endPanel()
        end
        Gui:endContainer()
    end
    Gui:endContainer()

    -- The hangar: the player's ships here, to swap between
    local shipCards = S.shipCards(key, true)
    local perRow = 2
    local totalRows = math.ceil(#shipCards / perRow)
    local spare = H - topH - math.max(heights[1], heights[2], 0) - 16
    local overflowH = 26
    local allFit = totalRows > 0 and (64 + S.shipCardsHeight(totalRows) <= spare)
    local fitRows = allFit and totalRows or math.floor((spare - 64 - overflowH + 12) / (S.SHIP_CARD_H + 12))
    local rows = math.min(totalRows, fitRows)
    if rows >= 1 then
        local hasOverflow = rows * perRow < #shipCards
        StationFrame.panel(midW, 64 + S.shipCardsHeight(rows) + (hasOverflow and overflowH or 0),
            { pad = 16, padY = 14, spacing = 10 })
        Gui:beginStackContainer()
        Gui:setFixedWidth(px(midW - 32))
        txt("HANGAR", F.HEAD, 15, C.TEXT)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        local store = key and PlayerFactories:hangar(key)
        local used, cap = store and store:getUsedVolume() or 0, store and store:getCapacity() or 0
        txt(string.format("%d ship%s · storage %s / %s m³", #shipCards,
            #shipCards == 1 and "" or "s", grouped(math.floor(used + 0.5)), grouped(cap)), F.BODY, 12,
            (cap > 0 and used >= cap * 0.9) and C.WARN or C.DIM)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
        local drawn = S.drawShipCards(shipCards, midW - 32, perRow, rows)
        if drawn < #shipCards then
            txt(string.format("+%d more on the Hangar tab", #shipCards - drawn), F.BODY, 12, C.DIM)
        end
        StationFrame.endPanel()
    end
    Gui:endContainer()

    -- What the fit comes to, and the selected slot
    Gui:beginVerticalContainer()
    Gui:setFixedSize(px(rightW), px(H))
    Gui:setSpacing(px(16))
    local used, capacity = PlayerCargo:getLoad()
    local stats = loadout.stats or {}
    local cargoDelta = stats.cargoMass or 0
    local cargoText = StationFrame.volumeSigned(cargoDelta)
    ---@type { name: string, dps: number, km: number }[]
    local guns = {}
    local totalDps = 0
    for _, s in ipairs(slots) do
        local f = s.fitted
        if s.kind == "mount" and f and not f:isTool() then
            local dps, km = weaponFigures(f, stats)
            guns[#guns + 1] = { name = f.displayName, dps = dps, km = km }
            totalDps = totalDps + dps
        end
    end
    StationFrame.panel(rightW, nil)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(14))
    Gui:setSpacing(px(8))
    txt("ATTRIBUTES", F.HEAD, 16, C.TEXT)
    Gui:beginStackContainer()
    Gui:setFixedWidth(px(rightW - 40))
    txt("Cargo hold", F.BODY_SEMI, 13, C.DIM)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    txt(string.format("%s / %s m³", grouped(used), grouped(capacity)), F.BODY, 13, C.TEXT)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    local frac = capacity > 0 and used / capacity or 0
    StationFrame.bar(rightW - 40, 8, frac, frac > 0.85 and C.WARN or C.VALUE)
    Gui:endContainer()
    rule()
    for _, grp in ipairs({
        { "DEFENSE", { { grouped(stats.maxShield or 0), "Shield" }, { grouped(stats.armor or 0), "Armor" },
            { grouped(stats.maxHealth or 0), "Hull" } } },
        { "GUNNERY", { { grouped(totalDps), "Damage / s" },
            { string.format("×%.2f", stats.weaponRange or 1), "Range" },
            { string.format("×%.2f", stats.weaponTracking or 1), "Tracking" } } },
        { "FLIGHT", { { string.format("×%.2f", stats.thrust or 1), "Thrust" }, { string.format("×%.2f", stats.turn or 1), "Turn" },
            { cargoText, "Hold" } } },
    }) do
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(20), px(12))
        Gui:setSpacing(px(6))
        txt(grp[1], F.BODY_SEMI, 12, C.DIM)
        Gui:beginHorizontalContainer()
        for _, v in ipairs(grp[2]) do
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(px(math.floor((rightW - 40) / 3)))
            txt(v[1], F.BODY_SEMI, 16, C.TEXT)
            txt(v[2], F.BODY, 12, C.DIM)
            Gui:endContainer()
        end
        Gui:endContainer()
        Gui:endContainer()
        rule()
    end
    -- Each gun: its damage a second and its reach, with the fit's bonuses
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    Gui:setPadding(px(20), px(12))
    Gui:setSpacing(px(4))
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(px(rightW - 40))
    local nameW, dpsW = rightW - 40 - 150, 80
    cell(nameW, "WEAPONS", F.BODY_SEMI, 12, C.DIM)
    cell(dpsW, "Dmg / s", F.BODY, 12, C.DIM, RIGHT)
    cell(70, "Range", F.BODY, 12, C.DIM, RIGHT)
    Gui:endContainer()
    if #guns == 0 then txt("No weapons fitted", F.BODY, 13, C.DIM) end
    for _, gun in ipairs(guns) do
        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(px(rightW - 40))
        cell(nameW, truncate(gun.name, nameW, F.BODY, 13), F.BODY, 13, C.TEXT)
        cell(dpsW, string.format("%.1f", gun.dps), F.BODY_SEMI, 13, C.VALUE, RIGHT)
        cell(70, string.format("%.0f km", gun.km), F.BODY, 13, C.SUB, RIGHT)
        Gui:endContainer()
    end
    Gui:endContainer()
    StationFrame.endPanel()

    -- The selected slot
    StationFrame.panel(rightW, nil, { pad = 20, padY = 18, spacing = 10, accent = true })
    if selected then
        local f = selected.fitted
        ---@type string
        local kindLabel
        if selected.kind == "mount" then
            kindLabel = ShipFittingSystem.formatMountName(selected.mountId):upper()
        elseif selected.kind == "auxiliary" then
            kindLabel = "AUXILIARY (A)"
        elseif selected.kind == "keystone" then
            kindLabel = "KEYSTONE CORE (K)"
        else
            kindLabel = "MODULE"
        end
        txt(string.format("SELECTED SLOT  ·  %s", kindLabel), F.BODY_SEMI, 12, C.ACCENT)
        txt(f and truncate(f.displayName, rightW - 40, F.HEAD, 22) or "Empty slot", F.HEAD, 22, f and StationFrame.itemColor(f) or C.TEXT)
        ---@type string
        local slotSub
        if f then
            if f.slot == "weapon" then
                slotSub = f.tool and ("A · " .. sizeLetter(f.sizeClass) .. " Tool")
                    or (sizeLetter(f.sizeClass) .. " Weapon")
            elseif f:isKeystone() then
                slotSub = "K · C Keystone Core"
            elseif f:isAuxiliary() then
                slotSub = "A · " .. sizeLetter(f.moduleClass) .. " Auxiliary"
            else
                slotSub = string.format("%s Module", sizeLetter(f.moduleClass))
            end
        else
            if selected.kind == "mount" then
                slotSub = string.format("Empty %s Mount", sizeLetter(selected.size))
            elseif selected.kind == "auxiliary" then
                slotSub = string.format("Empty %s Auxiliary (A) Slot", sizeLetter(loadout.hullClass))
            elseif selected.kind == "keystone" then
                slotSub = "Empty Capital Keystone (K) Core Slot"
            else
                slotSub = string.format("Empty %s Module Slot", sizeLetter(loadout.hullClass))
            end
        end
        txt(slotSub, F.BODY, 13, C.SUB)
        if f then attributeRows(f, rightW - 40) end
        StationFrame.para(rightW - 40, f and (f.description or "") or
            "Pick a part from storage on the left to fit it here.", 14, C.SUB)
        if f then
            if button("UNFIT", { width = rightW - 40, height = 44, size = 14 }) then unfit(selected) end
        end
    else
        txt("This hull has no slots.", F.BODY, 14, C.DIM)
    end
    StationFrame.endPanel()
    Gui:endContainer()
end


return StationTabs.fitting
