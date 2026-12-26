-- The weapon groups on the HUD, left of the radar (the `weapons` feed's groups; PlayerWeaponGroups):
-- a numbered circle a group, the picked one ringed and lit, pulsing while it fires; its weapons'
-- icons under it; the mining laser's charge as an arc round its circle while it is on, amber while it
-- refills; and the mouse wheel that picks them on the left, lit for a moment after a pick.
-- Drawn round the painter's anchor, the first circle's centre, in 1080p pixels.

local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

local WeaponGroupsRow = {}

local HUD, CYAN, PALE, WHITE = Style.STYLE.hud, Style.STYLE.cyan, Style.STYLE.pale, Style.STYLE.white
-- The circles: their radius and spacing; the icons' size, their spacing and how far under the circles;
-- the wheel's place, and how long it stays lit after a pick (seconds); the charge's arc, how far outside
-- the circle.
local ROW = { radius = 12, step = 40, icon = 12, iconStep = 16, iconY = 30, wheelX = -27, wheelLit = 0.35,
    chargeGap = 4 }
WeaponGroupsRow.ROW = ROW
local REFILLING = { 1, 0.67, 0.2 } -- the capacitor's low amber

-- Each weapon icon, in a box of size z round x, y (the nose up): a bolt for a gun's shots, a ray for a
-- beam, a missile, and a crystal with a beam into it for the mining laser.
local ICONS = {
    gun = function(p, x, y, z, c, alpha, w)
        p.polyline(c, alpha, w, { { x + 0.18 * z, y - 0.5 * z }, { x - 0.2 * z, y + 0.04 * z },
            { x + 0.12 * z, y + 0.04 * z }, { x - 0.16 * z, y + 0.5 * z } })
    end,
    beam = function(p, x, y, z, c, alpha, w)
        p.line(c, alpha, w, x, y + 0.5 * z, x, y - 0.5 * z)
        p.line(c, alpha, w, x - 0.25 * z, y + 0.5 * z, x + 0.25 * z, y + 0.5 * z)
        p.round("point", c, alpha, x, y - 0.4 * z, 0.3 * z)
    end,
    missile = function(p, x, y, z, c, alpha, w)
        p.shape({ { 0, -0.5 }, { 0.13, -0.28 }, { 0.13, 0.28 }, { 0.3, 0.5 }, { -0.3, 0.5 }, { -0.13, 0.28 },
            { -0.13, -0.28 } }, x, y, z, c, alpha, w)
    end,
    mining = function(p, x, y, z, c, alpha, w)
        p.shape({ { 0, -0.5 }, { 0.32, -0.1 }, { 0, 0.18 }, { -0.32, -0.1 } }, x, y, z, c, alpha, w)
        p.line(c, alpha, w, x, y + 0.18 * z, x, y + 0.5 * z)
    end,
}

--- The mouse wheel round x, y: a mouse's wheel with an arrow above and below, lit by `glow` (0 to 1).
---@param p table a HudPainter
local function drawWheel(p, x, y, glow)
    local c, alpha = glow > 0 and CYAN or HUD, 0.45 + 0.55 * glow
    p.arc(c, alpha, 1.2, x, y - 3, 5, 270, 180)
    p.arc(c, alpha, 1.2, x, y + 3, 5, 90, 180)
    p.line(c, alpha, 1.2, x - 5, y - 3, x - 5, y + 3)
    p.line(c, alpha, 1.2, x + 5, y - 3, x + 5, y + 3)
    p.line(c, alpha, 1.2, x, y - 5, x, y - 1)
    p.triangle(c, alpha, x, y - 15, x + 3, y - 11.5, x - 3, y - 11.5)
    p.triangle(c, alpha, x, y + 15, x + 3, y + 11.5, x - 3, y + 11.5)
end

--- Group `n`'s circle round x, y: "idle", "picked" or "firing" (`time` beats its pulse).
---@param p table a HudPainter
local function drawCircle(p, x, y, n, look, time)
    local r = ROW.radius
    if look == "idle" then
        p.arc(HUD, 0.4, 1.2, x, y, r, 0, 360)
    else
        local fire = look == "firing"
        p.round("point", CYAN, fire and 0.55 + 0.25 * math.sin(time * 30) or 0.35, x, y, r)
        p.arc(CYAN, 1, fire and 1.8 or 1.5, x, y, r, 0, 360, "neon")
    end
    local idle = look == "idle"
    p.text(tostring(n), x, y + 4.5, 12, idle and PALE or WHITE, idle and 0.6 or 1, "center")
end

--- A group's charge as an arc round its circle, from the top clockwise.
---@param p table a HudPainter
local function drawCharge(p, x, y, charge, recharging)
    local r, c = ROW.radius + ROW.chargeGap, recharging and REFILLING or CYAN
    p.arc(HUD, 0.2, 2.2, x, y, r, 0, 360)
    if charge > 0.005 then p.arc(c, 1, 2.2, x, y, r, 0, 360 * math.min(1, charge)) end
end

--- Draws the row (see the file) from the `weapons` feed: `time` is the feeds' clock, `pickedAgo` the
--- seconds since a group was last picked.
---@param p table a HudPainter, begun and anchored
---@param weapons HudWeaponsFeed
---@param time number
---@param pickedAgo number
function WeaponGroupsRow.render(p, weapons, time, pickedAgo)
    local groups = weapons.groups
    if #groups == 0 then return end
    if #groups > 1 then drawWheel(p, ROW.wheelX, 0, math.max(0, 1 - pickedAgo / ROW.wheelLit)) end
    for i, group in ipairs(groups) do
        local look = group.firing and "firing" or i == weapons.picked and "picked" or "idle"
        drawCircle(p, (i - 1) * ROW.step, 0, i, look, time)
        if group.charge then drawCharge(p, (i - 1) * ROW.step, 0, group.charge, group.recharging) end
    end
    local picked = groups[weapons.picked]
    if not picked then return end
    local x0 = (weapons.picked - 1) * ROW.step - (#picked.icons - 1) / 2 * ROW.iconStep
    local c, alpha = picked.firing and CYAN or PALE, picked.firing and 1 or 0.85
    for i, kind in ipairs(picked.icons) do
        ICONS[kind](p, x0 + (i - 1) * ROW.iconStep, ROW.iconY, ROW.icon, c, alpha, 1.4)
    end
end

return WeaponGroupsRow
