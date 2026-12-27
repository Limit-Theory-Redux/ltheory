-- The Fleets screen's shared look: the standing orders' colours, glyphs and needs; what a ship is doing
-- as a glyph, a colour and two short lines; the hull size icons (`HullIconDefs`, as the HUD draws them)
-- and a fleet group's digit in a ring.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local HullIconDefs = require("Shared.Definitions.HullIconDefs")

local rgb = Style.rgb
local C = Style.Color
local F = Style.Font

local FleetsLook = {}

local State = Enums.EconomyAgentState

---@class FleetsOrder
---@field id string Its `EconomyAgentComponent.Orders` key
---@field label string
---@field color Color
---@field icon string
---@field about string What a captain on it does
---@field needs string|nil The equipment it needs, said
---@field need string|nil The row's field that has it (`mines`, `armed`)
---@field verb string|nil What the ship can't do without it

-- The standing orders, in the order the screen lists them.
---@type FleetsOrder[]
FleetsLook.ORDERS = {
    { id = "any", label = "Any", color = rgb("4aa3ff"), icon = "\u{f005}", about = "takes whatever pays best" },
    { id = "trade", label = "Trade", color = rgb("d99a52"), icon = "\u{f1b2}",
        about = "keeps its captain to trade runs" },
    { id = "mine", label = "Mine", color = rgb("4fd6b8"), icon = "\u{f3a5}", about = "keeps its captain to mining",
        needs = "a mining laser", need = "mines", verb = "mine" },
    { id = "security", label = "Security", color = rgb("ff8a5c"), icon = "\u{f05b}",
        about = "keeps its captain to patrols, sweeps and bounties", needs = "weapons", need = "armed",
        verb = "patrol or fight" },
    { id = "escort", label = "Escort", color = rgb("b9a8ff"), icon = "\u{f102}", about = "follows your ship, unpaid",
        needs = "weapons", need = "armed", verb = "defend you" },
}
local BY_ID = {}
for _, order in ipairs(FleetsLook.ORDERS) do BY_ID[order.id] = order end

---A standing order by its id; Any for one the screen doesn't know.
---@param id string
---@return FleetsOrder
function FleetsLook.order(id)
    return BY_ID[id] or BY_ID.any
end

---Whether the ship has what `order` needs.
---@param row PlayerFleetRow
---@param order FleetsOrder
---@return boolean
function FleetsLook.can(row, order)
    return not order.need or row[order.need] == true
end

-- What a ship is doing, as a glyph: by its captain's state, or its direct order.
local GLYPH = {
    fly = "\u{f061}", dock = "\u{f015}", mine = "\u{f3a5}", fight = "\u{f05b}", wait = "\u{f017}",
    hold = "\u{f04c}", follow = "\u{f102}", attack = "\u{f05b}", guard = "\u{f3ed}", jump = "\u{f0e7}",
    warn = "\u{f071}",
}
FleetsLook.GLYPH = GLYPH
local BY_STATE = {
    [State.DockingToBuy] = "fly", [State.DockingToSell] = "fly", [State.FlyingToMine] = "fly",
    [State.FlyingToSalvage] = "fly", [State.Undocking] = "fly", [State.Buying] = "dock", [State.Selling] = "dock",
    [State.FlyingToSearch] = "fly", [State.Searching] = "mine", [State.Mining] = "mine", [State.Salvaging] = "mine",
    [State.Fighting] = "fight",
}
-- The work a job kind is, for its colour.
local WORK = { mining = "mine", search = "mine", salvage = "mine", sale = "trade", trade = "trade", patrol = "security",
    sweep = "security", raid = "security", escort = "security" }

---@class FleetsDoing
---@field icon string
---@field color Color
---@field work string The orders' id whose colour it has, or `direct`
---@field line string What it is doing
---@field sub string Where, or whose order

---The first letter of `text` in capitals.
---@param text string
---@return string
local function capital(text)
    return text:sub(1, 1):upper() .. text:sub(2)
end

---What a ship is doing: its direct order (cyan), or its work in the colour of the orders that work
---is, or a warning when its standing orders need equipment it lacks.
---@param row PlayerFleetRow
---@return FleetsDoing
function FleetsLook.doing(row)
    local activity = row.activity or "idle"
    local line, sub = activity:match("^(.-) (at .+)$")
    line, sub = line or activity, sub or ""
    if row.command then
        return { icon = GLYPH[row.command] or GLYPH.hold, color = C.Cyan, work = "direct", line = capital(line),
            sub = sub ~= "" and "your order \u{00b7} " .. sub or "your order" }
    end
    local order = FleetsLook.order(row.orders)
    if not FleetsLook.can(row, order) then
        return { icon = GLYPH.warn, color = C.Warn, work = order.id,
            line = string.format("Can't %s: no %s", order.verb, (order.needs:gsub("^a ", ""))),
            sub = string.format("on %s orders", order.label) }
    end
    local work = WORK[row.job or ""] or (row.orders == "escort" and "escort") or order.id
    return { icon = GLYPH[BY_STATE[row.state] or "wait"], color = FleetsLook.order(work).color, work = work,
        line = capital(line), sub = sub }
end

---Adds a hull size icon `size` across: its diamonds, one per size tier, in `color`, packed as the HUD
---packs them (at least a pixel apart).
---@param tier integer|nil Its size tier (`ShipTierDefs`)
---@param size number
---@param color Color
function FleetsLook.hullIcon(tier, size, color)
    local icon = HullIconDefs.of(tier)
    local step, diamond = HullIconDefs.measure(size, 1)
    local side = math.max(2.5, diamond / math.sqrt(2))
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:setClipping(false)
    for _, p in ipairs(HullIconDefs.clusters[icon.count]) do
        Gui:beginStackContainer()
        Gui:setFixedSize(side, side)
        Gui:setBackgroundColor(color)
        Gui:setRotation(45)
        Gui:setPosition(size / 2 + p[1] * step - side / 2, size / 2 + p[2] * step - side / 2)
        Gui:endContainer()
    end
    Gui:endContainer()
end

---Adds a glyph in a ring tinted with `color`, `size` across.
---@param icon string
---@param color Color
---@param size number
function FleetsLook.badge(icon, color, size)
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:setClipping(false)
    Gui:circle(Color(color.r, color.g, color.b, 0.14), false)
    Gui:setFixedSize(size, size)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:ring(Color(color.r, color.g, color.b, 0.6), false)
    Gui:setFixedSize(size, size)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Style.icon(icon, math.floor(size * 0.4 + 0.5), color)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---Adds a fleet group's digit in a ring, `size` across: cyan when `on`.
---@param n integer
---@param on boolean
---@param size number
function FleetsLook.groupDigit(n, on, size)
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:setClipping(false)
    if on then
        Gui:circle(Color(C.Holo.r, C.Holo.g, C.Holo.b, 0.18), false)
        Gui:setFixedSize(size, size)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end
    Gui:ring(on and C.Cyan or C.Ink3, false)
    Gui:setFixedSize(size, size)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Style.text(tostring(n), math.floor(size * 0.5 + 0.5), on and C.Cyan or C.Ink2, F.Number)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---A bar `width` x `height` filled to `share` (0 to 1) in `color`, on a raised ground.
---@param share number
---@param width number
---@param height number
---@param color Color
function FleetsLook.bar(share, width, height, color)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height)
    Gui:setBackgroundColor(C.Raise)
    Style.rect(math.max(0, math.min(1, share)) * width, height, color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

---A hull's colour by its health (0 to 1): green, amber below two thirds, red below a third.
---@param share number
---@return Color
function FleetsLook.hullColor(share)
    if share < 1 / 3 then return C.DownInk end
    if share < 2 / 3 then return C.Warn end
    return C.UpInk
end

return FleetsLook
