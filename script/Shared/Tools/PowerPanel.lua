-- The power panel, a developer's view of one ship's power (`ShipPower`) at the window's right side:
-- - its load against its reactor's output, and what its modules ask for past that;
-- - each group in the order they are fed, with what it asks for and gets;
-- - each module: its state, how hard it works and what it draws. One is picked, to switch it off and on.
-- It reads the ship it is given each frame and keeps nothing but the pick.
-- Design: doc/script/power.md
local DrawEx = require("UI.DrawEx")
local Fitting = require("Modules.Fitting")

local PowerPanel = { picked = 1 }

local FONT, SIZE = "Unageo-Medium", 12
local WIDTH, TOP, PAD, ROW, GAP = 460, 206, 12, 18, 10
local NAME_W, BAR_W = 170, 120

local colors = {
    bg = Color(0.03, 0.04, 0.06, 0.84),
    border = Color(0.23, 0.25, 0.32, 1),
    track = Color(0.12, 0.15, 0.2, 1),
    drawn = Color(0.36, 0.79, 0.65, 1),
    lacking = Color(0.89, 0.29, 0.29, 1),
    pick = Color(0.17, 0.2, 0.27, 1),
}
local WHITE, MUTED, WARN = { 1, 1, 1 }, { 0.56, 0.6, 0.67 }, { 0.94, 0.62, 0.15 }
local STATE_COLORS = {
    working = { 0.36, 0.79, 0.65 }, idle = MUTED, resetting = WARN, off = { 0.52, 0.72, 0.92 },
    offline = { 0.94, 0.58, 0.58 },
}

local function text(s, x, y, w, color, alignX)
    DrawEx.TextAlpha(FONT, s, SIZE, x, y, w, ROW, color[1], color[2], color[3], 1, alignX or 0, 0.5)
end

---A bar of what is drawn, and past it what is asked for and not given, both as shares of `most`.
local function bar(x, y, w, drawn, asked, most)
    Imm.Rect(x, y + 6, w, 7, colors.track)
    if most <= 0 then return end
    local drawnW = w * math.min(1, drawn / most)
    if asked > drawn then Imm.Rect(x, y + 6, w * math.min(1, asked / most), 7, colors.lacking) end
    if drawnW > 0 then Imm.Rect(x, y + 6, drawnW, 7, colors.drawn) end
end

---The ship's modules that draw power, by slot.
---@param slots SlotsComponent
---@param power ShipPower
---@return { id: string, module: ShipModule }[]
local function modulesOf(slots, power)
    local list = {}
    for _, slot in ipairs(slots:getSlots()) do
        if power:canSwitch(slot.id) then list[#list + 1] = { id = slot.id, module = slots:getModule(slot.id) } end
    end
    return list
end

---@param ship Entity|nil
---@return SlotsComponent|nil slots, ShipPower|nil power Nil for a ship without power of its own
local function powerOf(ship)
    local slots = ship and ship:isValid() and ship:get(Fitting.Components.Slots)
    local power = slots and slots:getPower()
    if not power then return nil, nil end
    return slots, power
end

---Picks another module of the ship, `step` rows down.
---@param ship Entity|nil
---@param step integer
function PowerPanel.pick(ship, step)
    local slots, power = powerOf(ship)
    if not slots then return end
    PowerPanel.picked = (PowerPanel.picked - 1 + step) % math.max(1, #modulesOf(slots, power)) + 1
end

---Switches the ship's picked module off, or on again.
---@param ship Entity|nil
function PowerPanel.switch(ship)
    local slots, power = powerOf(ship)
    local entry = slots and modulesOf(slots, power)[PowerPanel.picked]
    if entry then Fitting.ShipFit.switch(ship, entry.id, power:isOff(entry.id)) end
end

---The load against the output.
local function drawTotals(power, x, y, w)
    local load, asked, output = power:getLoad(), power:getAsked(), power:getOutput()
    text("POWER", x, y, w, MUTED)
    text(string.format("%.1f of %g MW", load, output), x, y, w, WHITE, 1)
    y = y + ROW
    bar(x, y, w, load, asked, math.max(output, asked))
    y = y + ROW
    if power:isShort() then
        text(string.format("short: its modules ask for %.1f MW", asked), x, y, w, WARN)
    else
        text("everything is fed", x, y, w, MUTED)
    end
    return y + ROW + GAP
end

---The groups, the first fed first.
local function drawGroups(power, x, y, w)
    text("FED IN THIS ORDER", x, y, w, MUTED)
    y = y + ROW
    for i, group in ipairs(power:groupsNow()) do
        text(string.format("%d  %s", i, group.name), x, y, NAME_W, WHITE)
        bar(x + NAME_W, y, BAR_W, group.drawn, group.asked, power:getOutput())
        text(string.format("%.1f of %.1f MW", group.drawn, group.asked), x, y, w - 50, MUTED, 1)
        text(string.format("%.0f%%", group.supply * 100), x, y, w, group.supply < 1 and WARN or MUTED, 1)
        y = y + ROW
    end
    return y + GAP
end

---The modules, the picked one marked.
local function drawModules(modules, power, x, y, w)
    text("MODULES (Up/Down: pick, P: switch off or on)", x, y, w, MUTED)
    y = y + ROW
    for i, entry in ipairs(modules) do
        local state = power:stateOf(entry.id)
        if i == PowerPanel.picked then Imm.Rect(x - 6, y, w + 12, ROW, colors.pick) end
        text(entry.module.type, x, y, NAME_W, WHITE)
        text(state, x + NAME_W, y, 80, STATE_COLORS[state])
        text(string.format("%.0f%%", power:levelOf(entry.id) * 100), x, y, w - 80, MUTED, 1)
        text(string.format("%.2f MW", power:drawOf(entry.id)), x, y, w, WHITE, 1)
        y = y + ROW
    end
end

---Draws the panel for `ship`; nothing for one without power of its own.
---@param ship Entity|nil
function PowerPanel.draw(ship)
    local slots, power = powerOf(ship)
    if not slots then return end
    local modules, groups = modulesOf(slots, power), #power:groupsNow()
    local h = 2 * PAD + (5 + groups + #modules) * ROW + 2 * GAP
    local x0, y0 = Window:size().x - WIDTH - 14, TOP
    Imm.Rect(x0, y0, WIDTH, h, colors.bg)
    Imm.Border(1, x0, y0, WIDTH, h, colors.border)
    local x, w = x0 + PAD, WIDTH - 2 * PAD
    local y = drawTotals(power, x, y0 + PAD, w)
    y = drawGroups(power, x, y, w)
    drawModules(modules, power, x, y, w)
end

return PowerPanel
