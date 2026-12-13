local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local PlayerTrade = require("Modules.Player.Managers.PlayerTrade")
local PlayerCargo = require("Modules.Player.Managers.PlayerCargo")
local Items = require("Shared.Registries.Items")

-- The game menu's Ship screen (`GameMenu`): the ship the player flies. Its condition and flight
-- (hull, shield, hold, mass, speed, drive), its hold, an item a row with its units and mass and the
-- buttons to drop it (into a canister, `PlayerCargo:drop`) or vent it (gone, `PlayerCargo:vent`), a
-- unit or all of it, venting all asking once more; and its loadout, a mount a row with what it carries.

local ShipScreen = {}

local C, F = MapStyle.Color, MapStyle.Font

-- The item whose "vent all" waits for a second click, and until when (real seconds).
local confirm = { itemId = nil, untilT = 0 }

---Leaving the screen forgets a vent waiting to be confirmed.
function ShipScreen.leave()
    confirm.itemId = nil
end

---The ship's condition and flight.
local function drawStatus(s, x, y, w, h)
    local k = MapStyle.scale
    local ix, iy, iw = ScreenKit.panel(x, y, w, h, s.name, s.class and (s.type .. " · " .. s.class) or s.type, C.UpInk)
    iy = ScreenKit.gauge(ix, iy, iw, "Hull", s.health, s.maxHealth, C.Up)
    iy = ScreenKit.gauge(ix, iy, iw, "Shield", s.shield, s.maxShield, C.Holo)
    local full = s.cargoCapacity > 0 and s.cargoMass / s.cargoCapacity > 0.9
    iy = ScreenKit.gauge(ix, iy, iw, "Hold, by mass", s.cargoMass, s.cargoCapacity, full and C.Warn or C.Holo)
    iy = iy + 10 * k
    iy = ScreenKit.row(ix, iy, iw, "Flight profile", s.profile)
    iy = ScreenKit.row(ix, iy, iw, "Mass", ScreenKit.thousands(s.mass) .. " kg")
    iy = ScreenKit.row(ix, iy, iw, "Top speed", ScreenKit.thousands(s.maxSpeed) .. " m/s")
    iy = ScreenKit.row(ix, iy, iw, "Travel drive", s.travelDrive and "fitted" or "none", s.travelDrive and C.UpInk or C.Ink3)
    if s.engines > 0 then iy = ScreenKit.row(ix, iy, iw, "Engines", tostring(s.engines)) end
    if s.armor then iy = ScreenKit.row(ix, iy, iw, "Armour", string.format("%.0f", s.armor)) end
    if s.shieldRegen and (s.maxShield or 0) > 0 then
        iy = ScreenKit.row(ix, iy, iw, "Shield regeneration", string.format("%.1f /s", s.shieldRegen))
    end
end

---The hold, with its drop and vent buttons.
---@param overlay MapOverlay
local function drawCargo(overlay, x, y, w, h)
    local k = MapStyle.scale
    local cargo, used, capacity = PlayerManager:cargo()
    local items = {}
    for itemId, count in pairs(cargo) do
        local definition = Items:getDefinition(itemId)
        items[#items + 1] = { itemId = itemId, count = count, name = PlayerTrade:itemName(itemId),
            mass = (definition and definition.mass or 1) * count }
    end
    table.sort(items, function(a, b) return a.name < b.name end)
    local ix, iy, iw = ScreenKit.panel(x, y, w, h, "Cargo hold",
        string.format("%d of %d by mass", math.floor(used), math.floor(capacity)))
    if #items == 0 then
        ScreenKit.empty(ix, iy, iw, "The hold is empty.")
        return
    end
    -- Column heads.
    local rowH = 40 * k
    MapStyle.text("ITEM", 10, ix, iy, iw, 18 * k, C.Ink3, 1, F.Semibold)
    MapStyle.text("UNITS", 10, ix, iy, iw * 0.42, 18 * k, C.Ink3, 1, F.Semibold, 1)
    MapStyle.text("MASS", 10, ix, iy, iw * 0.54, 18 * k, C.Ink3, 1, F.Semibold, 1)
    iy = iy + 22 * k
    local t = Engine:getTime()
    if confirm.itemId and t > confirm.untilT then confirm.itemId = nil end
    local bw, bh, gap = math.floor(58 * k), math.floor(24 * k), math.floor(4 * k)
    for _, item in ipairs(items) do
        if iy + rowH > y + h - 8 * k then break end
        MapStyle.text(item.name, 14, ix, iy, iw * 0.3, rowH, C.Ink, 1, F.Medium)
        MapStyle.text(tostring(item.count), 13, ix, iy, iw * 0.42, rowH, C.Ink, 1, F.Number, 1)
        MapStyle.text(string.format("%.0f", item.mass), 13, ix, iy, iw * 0.54, rowH, C.Ink2, 1, F.Number, 1)
        local by = iy + (rowH - bh) * 0.5
        local bx = ix + iw - 4 * bw - 3 * gap
        local itemId, count = item.itemId, item.count
        ScreenKit.button(overlay, bx, by, bw, bh, "DROP 1", MapStyle.Button.Plain,
            function() PlayerCargo:drop(itemId, 1) end, 10)
        ScreenKit.button(overlay, bx + bw + gap, by, bw, bh, "DROP ALL", MapStyle.Button.Plain,
            function() PlayerCargo:drop(itemId, count) end, 10)
        ScreenKit.button(overlay, bx + 2 * (bw + gap), by, bw, bh, "VENT 1", MapStyle.Button.Off,
            function() PlayerCargo:vent(itemId, 1) end, 10)
        local armed = confirm.itemId == itemId
        ScreenKit.button(overlay, bx + 3 * (bw + gap), by, bw, bh, armed and "CONFIRM" or "VENT ALL",
            armed and MapStyle.Button.Primary or MapStyle.Button.Off, function()
                if confirm.itemId == itemId then
                    confirm.itemId = nil
                    PlayerCargo:vent(itemId, count)
                else
                    confirm.itemId, confirm.untilT = itemId, Engine:getTime() + 3
                end
            end, 10)
        iy = iy + rowH
    end
    MapStyle.text("Dropped goods drift in a canister: fly within 60 m to take them back. Vented goods are gone.", 11,
        ix, y + h - 28 * k, iw, 18 * k, C.Ink3, 1, F.Italic)
end

---The mounts and what they carry.
local function drawLoadout(s, x, y, w, h)
    local k = MapStyle.scale
    local ix, iy, iw = ScreenKit.panel(x, y, w, h, "Loadout", string.format("%d mounts", #s.mounts))
    if #s.mounts == 0 then
        ScreenKit.empty(ix, iy, iw, "No weapon mounts.")
        return
    end
    for _, m in ipairs(s.mounts) do
        if iy + ScreenKit.ROW * k > y + h - 8 * k then break end
        local where = table.concat({ m.zone or "", m.side or "", m.size and ("size " .. tostring(m.size)) or "" }, " ")
            :gsub("%s+", " "):gsub("^ ", "")
        iy = ScreenKit.row(ix, iy, iw, where ~= "" and where or ("Mount " .. m.id), m.weapon or "empty",
            m.weapon and C.Ink or C.Ink3)
    end
end

---@param overlay MapOverlay
function ShipScreen.draw(overlay, x, y, w, h)
    local k = MapStyle.scale
    local s = PlayerShipInfo:summary()
    if not s then
        MapStyle.text("You have no ship.", 16, x, y, w, 30 * k, C.Ink2, 1, F.Regular)
        return
    end
    local gap = math.floor(16 * k)
    local colW = math.floor((w - 2 * gap) / 3)
    drawStatus(s, x, y, colW, h)
    drawCargo(overlay, x + colW + gap, y, colW + math.floor(colW * 0.25), h)
    local lx = x + colW + gap + colW + math.floor(colW * 0.25) + gap
    drawLoadout(s, lx, y, x + w - lx, h)
end

return ShipScreen
