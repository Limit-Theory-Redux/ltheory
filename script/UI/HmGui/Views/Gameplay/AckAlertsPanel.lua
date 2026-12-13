--- Acknowledgeable / dismissible alert stack for Item Gains and Reputation
--- changes. Sits cleanly at top-center (clear of bottom HUD clutter) and stays
--- visible until the player explicitly dismisses individual cards or clicks
--- "DISMISS ALL". Item cards include hoverable `[Item]` tooltip links.

local UIMouse = require("Input.UIMouse")
local Sfx = require("Shared.Audio.Sfx")
local E = require("UI.HmGui.Styles.EdgeStyle")
local Items = require("Shared.Registries.Items")
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")

---@class AckAlertItem
---@field id integer
---@field units integer
---@field name string

---@class AckAlert
---@field id integer
---@field kind string "loot" | "reputation"
---@field kicker string
---@field color number[] { r, g, b }
---@field items AckAlertItem[]|nil
---@field extra string|nil
---@field faction string|nil
---@field factionName string|nil
---@field delta number|nil
---@field standing string|nil
---@field age number

---@class AckAlertsPanel
local AckAlertsPanel = {}

local C = E.color
local WIDTH = 380
local TOP_PAD = 22
local MAX_VISIBLE = 4
local MAX_QUEUED = 24

---@type AckAlert[]
local alerts = {}
local nextId = 1
---@type TimeStamp|nil
local lastTime = nil

local function stepDt()
    local now = TimeStamp.Now()
    local dt = lastTime and Math.Clamp(now:getDifference(lastTime), 0.001, 0.05) or 0.016
    lastTime = now
    return dt
end

--- Clear all pending alerts (new game / return to menu).
function AckAlertsPanel.clear()
    alerts = {}
end

--- Add a dismissible item-gain alert (loot pickup, salvage, cargo cache).
---@param kicker string e.g. "LOOT COLLECTED", "SALVAGED", "CARGO CACHE"
---@param items table[] { { id = integer, units = integer, name = string|nil } }
---@param extra string|nil optional note (e.g. "BPC: Pulse Laser Mk II (2x Runs)" or "Stolen: hot")
---@param color number[]|nil { r, g, b }
function AckAlertsPanel.pushItems(kicker, items, extra, color)
    local list = {}
    for _, entry in ipairs(items or {}) do
        if (entry.units or 0) > 0 then
            local def = entry.id and Items:getDefinition(entry.id)
            list[#list + 1] = {
                id = entry.id,
                units = entry.units,
                name = entry.name or (def and def.displayName) or ("Item " .. tostring(entry.id)),
            }
        end
    end
    if #list == 0 and (not extra or extra == "") then return end
    local upper = string.upper(kicker or "ITEMS RECEIVED")

    -- One loot card until it is dismissed: later gains (the next hulk of a
    -- salvage site, the next canister) add to its counts or its list
    -- instead of opening another card
    for i = #alerts, 1, -1 do
        local a = alerts[i]
        if a.kind == "loot" then
            for _, entry in ipairs(list) do
                local found = nil
                for _, have in ipairs(a.items or {}) do
                    if have.id == entry.id then found = have break end
                end
                if found then
                    found.units = found.units + entry.units
                else
                    a.items = a.items or {}
                    a.items[#a.items + 1] = entry
                end
            end
            if extra and extra ~= "" and not (a.extra or ""):find(extra, 1, true) then
                a.extra = (a.extra and a.extra ~= "") and (a.extra .. "  ·  " .. extra) or extra
            end
            if a.kicker ~= upper then a.kicker = "ITEMS RECEIVED" end
            a.color = color or a.color
            a.age = 0
            return
        end
    end

    while #alerts >= MAX_QUEUED do
        table.remove(alerts, 1)
    end
    nextId = nextId + 1
    alerts[#alerts + 1] = {
        id = nextId,
        kind = "loot",
        kicker = upper,
        color = color or { 0.30, 0.92, 0.85 },
        items = list,
        extra = extra,
        age = 0,
    }
end

--- Add (or coalesce) a dismissible reputation-change alert.
--- Consecutive changes for the same faction merge into one card so rapid
--- combat kills never spam duplicate alerts.
---@param faction string faction id
---@param factionName string display name
---@param delta number signed reputation delta
---@param standing string e.g. "Friendly", "Neutral", "Hostile"
---@param color number[]|nil { r, g, b }
function AckAlertsPanel.pushReputation(faction, factionName, delta, standing, color)
    if not faction or math.abs(delta or 0) < 1e-4 then return end
    for i = #alerts, 1, -1 do
        local a = alerts[i]
        if a.kind == "reputation" and a.faction == faction then
            a.delta = (a.delta or 0) + delta
            a.standing = standing
            a.color = color or a.color
            a.age = 0
            return
        end
    end
    while #alerts >= MAX_QUEUED do
        table.remove(alerts, 1)
    end
    nextId = nextId + 1
    alerts[#alerts + 1] = {
        id = nextId,
        kind = "reputation",
        kicker = "REPUTATION",
        color = color or { 0.72, 0.86, 0.96 },
        faction = faction,
        factionName = factionName or tostring(faction),
        delta = delta,
        standing = standing or "",
        age = 0,
    }
end

--- Render the dismissible alerts stack (top-center).
function AckAlertsPanel.render()
    local dt = stepDt()
    if #alerts == 0 then return end

    local game = Meridian
    if not (game and game.isTravelGame and game:isTravelGame())
        or game.hudHidden or (game.mapMode or 0) ~= 0 or game.pauseMenuOpen then
        return
    end

    for _, a in ipairs(alerts) do
        a.age = (a.age or 0) + dt
    end

    local s = E.hudScale()
    local hasTargets = (not game.docked) and game.targetList and #game:targetList() > 0
    local topY = game.docked and 146 or (hasTargets and 88 or TOP_PAD)
    local mousePressed = Input:mouse():isPressed(MouseControl.Left)
    local anyOver = false
    local dismissId = nil
    local dismissAll = false

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Top)
    Gui:setPaddingEx(0, topY, 0, 0)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setSpacing(5)
    local stackOver = Gui:isMouseOver(FocusType.Mouse)
    if stackOver then anyOver = true end

    -- Compact header strip: count + DISMISS ALL
    Gui:beginStackContainer()
    Gui:setFixedSize(WIDTH, 22)
    Gui:setPadding(10, 0)
    Gui:setBackgroundColor(Color(0.03, 0.04, 0.055, 0.88))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.edge)

    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(6)
    Gui:text(string.format("ALERTS (%d)", #alerts), E.font(10, "medium"), C.sub)
    if #alerts > MAX_VISIBLE then
        Gui:text(string.format("+%d queued", #alerts - MAX_VISIBLE), E.font(10), C.dim)
    end
    Gui:endContainer()

    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setPadding(6, 2)
    local allHover = Gui:isMouseOver(FocusType.Mouse)
    if allHover then
        anyOver = true
        Gui:setBackgroundColor(C.hover)
    end
    Gui:text("DISMISS ALL", E.font(10, "medium"), allHover and C.teal or C.dim)
    Gui:endContainer()
    if allHover and mousePressed then
        dismissAll = true
    end
    Gui:endContainer()

    -- Show newest alerts first (up to MAX_VISIBLE)
    local shown = 0
    for i = #alerts, 1, -1 do
        if shown >= MAX_VISIBLE then break end
        shown = shown + 1
        local a = alerts[i]
        local fade = math.min(1, a.age / 0.16)
        local c = a.color
        local stripeCol = Color(c[1], c[2], c[3], 0.95 * fade)

        Gui:beginHorizontalContainer()
        Gui:setFixedWidth(WIDTH)
        Gui:setBackgroundColor(Color(0.03, 0.04, 0.055, 0.93 * fade))
        Gui:setBorderWidth(1)
        Gui:setBorderColor(Color(c[1], c[2], c[3], 0.32 * fade))
        local cardHover = Gui:isMouseOver(FocusType.Mouse)
        if cardHover then anyOver = true end

        -- Left accent stripe
        Gui:beginStackContainer()
        Gui:setFixedWidth(3)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
        Gui:setBackgroundColor(stripeCol)
        Gui:endContainer()

        -- Card body
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(WIDTH - 3)
        Gui:setPadding(10, 7)
        Gui:setSpacing(4)

        -- Top row: kicker + dismiss [x]
        Gui:beginStackContainer()
        Gui:setFixedWidth(WIDTH - 23)
        Gui:text(a.kicker, E.font(10, "medium"), Color(c[1], c[2], c[3], 0.92 * fade))
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)

        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setPadding(5, 1)
        local xHover = Gui:isMouseOver(FocusType.Mouse)
        if xHover then
            anyOver = true
            Gui:setBackgroundColor(C.hover)
        end
        Gui:text("OK  ×", E.font(10, "medium"), xHover and C.teal or C.dim)
        Gui:endContainer()
        if xHover and mousePressed then
            dismissId = a.id
        end
        Gui:endContainer()

        if a.kind == "loot" then
            for _, entry in ipairs(a.items or {}) do
                Gui:beginStackContainer()
                Gui:setFixedWidth(WIDTH - 23)
                Gui:beginHorizontalContainer()
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                ItemTooltip.link(entry.id, { font = "RobotoMedium", size = 12, maxChars = 32 })
                Gui:endContainer()
                Gui:text("x" .. tostring(entry.units), E.mono(12), C.sub)
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                Gui:endContainer()
            end
            if a.extra and a.extra ~= "" then
                Gui:text(a.extra, E.font(11), C.gold)
            end
        elseif a.kind == "reputation" then
            local delta = a.delta or 0
            local deltaStr = string.format("%s%.2f", delta >= 0 and "+" or "", delta)
            local deltaCol = delta >= 0 and C.friendly or C.hostile
            Gui:beginStackContainer()
            Gui:setFixedWidth(WIDTH - 23)
            Gui:text(a.factionName or "Faction", E.font(13, "medium"), Color(c[1], c[2], c[3], fade))
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:beginHorizontalContainer()
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:setSpacing(8)
            Gui:text(deltaStr, E.mono(12, true), deltaCol)
            if a.standing and a.standing ~= "" then
                Gui:text("(" .. a.standing .. ")", E.font(11), C.dim)
            end
            Gui:endContainer()
            Gui:endContainer()
        end

        Gui:endContainer() -- body
        Gui:endContainer() -- card

        -- Clicking anywhere on the card (except on a hovered [Item] link) dismisses it
        if cardHover and mousePressed and not dismissId and not ItemTooltip.linkHeldMouse() then
            dismissId = a.id
        end
    end

    Gui:endContainer()
    Gui:endContainer()

    if anyOver then UIMouse.claim() end

    if dismissAll then
        Sfx.play("ui_click", 0.55)
        alerts = {}
    elseif dismissId then
        Sfx.play("ui_click", 0.55)
        for i = #alerts, 1, -1 do
            if alerts[i].id == dismissId then
                table.remove(alerts, i)
                break
            end
        end
    end
end

return AckAlertsPanel
