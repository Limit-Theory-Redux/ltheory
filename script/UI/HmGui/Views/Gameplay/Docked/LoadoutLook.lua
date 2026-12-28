-- How the Loadout screen shows modules and slots: each module type's group (its colour) and icon, the
-- weapon families' icons, size letters and pips, health bars, the diamond a pin and a card's badge
-- are, and stats as labels and values with their units. Look only; what a slot holds is the ship's
-- `SlotsComponent`'s (doc/script/fitting.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local rgb = Style.rgb
local C = Style.Color

local LoadoutLook = {}

-- A group's colour: what a module does, at a glance, on its row, pin and card.
LoadoutLook.GroupColor = {
    weapon = rgb("ff8a5c"),
    engine = rgb("fab219"),
    power = rgb("5fe3ff"),
    defense = rgb("4aa3ff"),
    systems = rgb("b9a8ff"),
    utility = rgb("4fd6b8"),
    cargo = rgb("a2b1c3"),
}

-- The groups and what they are called, in the order a ship's power is drawn up in.
---@type { id: string, name: string }[]
LoadoutLook.Groups = {
    { id = "weapon", name = "Weapons" }, { id = "engine", name = "Engines" }, { id = "power", name = "Power" },
    { id = "defense", name = "Defense" }, { id = "systems", name = "Systems" }, { id = "utility", name = "Utility" },
    { id = "cargo", name = "Cargo" },
}

-- Font Awesome (solid) code points.
local ICON = {
    sun = "\u{f185}", fire = "\u{f06d}", arrows = "\u{f0b2}", shield = "\u{f3ed}", plates = "\u{f009}",
    battery = "\u{f240}", wifi = "\u{f1eb}", chip = "\u{f2db}", signal = "\u{f012}", eyeSlash = "\u{f070}",
    wrench = "\u{f0ad}", snowflake = "\u{f2dc}", cube = "\u{f1b2}", plane = "\u{f1d8}", bolt = "\u{f0e7}",
    crosshairs = "\u{f05b}", rocket = "\u{f135}", gem = "\u{f3a5}", dot = "\u{f192}",
}

-- Module type -> its group and icon.
local TYPES = {
    reactor = { "power", ICON.sun },
    capacitor = { "power", ICON.battery },
    engine = { "engine", ICON.fire },
    ["maneuvering-thrusters"] = { "engine", ICON.arrows },
    ["shield-generator"] = { "defense", ICON.shield },
    ["armor-plating"] = { "defense", ICON.plates },
    ["sensor-array"] = { "systems", ICON.wifi },
    computer = { "systems", ICON.chip },
    ["comms-relay"] = { "systems", ICON.signal },
    cloak = { "systems", ICON.eyeSlash },
    ["repair-module"] = { "utility", ICON.wrench },
    ["heat-sink"] = { "utility", ICON.snowflake },
    ["drone-bay"] = { "utility", ICON.plane },
    ["cargo-pod"] = { "cargo", ICON.cube },
    ["mining-laser"] = { "utility", ICON.gem },
}

-- Slot type -> the module type an empty slot of it is shown as; none for a free slot.
local SLOT_MODULES = {
    reactor = "reactor", maneuvering = "maneuvering-thrusters", engine = "engine", shield = "shield-generator",
    armor = "armor-plating", capacitor = "capacitor", sensor = "sensor-array", computer = "computer",
    comms = "comms-relay", cloak = "cloak", repair = "repair-module", heatsink = "heat-sink", cargo = "cargo-pod",
    dronebay = "drone-bay", mining = "mining-laser",
}
-- Mount type -> the icon an empty mount of it shows.
local MOUNT_ICONS = { energy = ICON.bolt, ballistic = ICON.crosshairs, missile = ICON.rocket }

LoadoutLook.Icon = { miningLaser = ICON.gem, weapon = ICON.crosshairs }

---A module type's group (a `GroupColor` key) and icon; systems and a dot for one it doesn't know.
---@param moduleType string|nil
---@return string group
---@return string icon
function LoadoutLook.ofType(moduleType)
    local entry = moduleType and TYPES[moduleType]
    if not entry then return "systems", ICON.dot end
    return entry[1], entry[2]
end

---A slot's group and icon while it is empty: a mount's are a weapon's, the rest those of the one module
---type they take (a free slot, which takes several: systems, a dot).
---@param slot HullSlot
---@return string group
---@return string icon
function LoadoutLook.ofSlot(slot)
    if slot.kind == "mount" then return "weapon", MOUNT_ICONS[slot.type] or ICON.crosshairs end
    return LoadoutLook.ofType(SLOT_MODULES[slot.type])
end

local SIZE_LETTERS = { sm = "S", m = "M", l = "L", xl = "XL" }
local SIZE_RANKS = { sm = 1, m = 2, l = 3, xl = 4 }

---A size's letter: S, M, L or XL.
---@param size string|nil
---@return string
function LoadoutLook.sizeLetter(size)
    return SIZE_LETTERS[size or ""] or "-"
end

---A size's rank (its pips): sm 1, m 2, l 3, xl 4; 0 for none.
---@param size string|nil
---@return integer
function LoadoutLook.sizeRank(size)
    return SIZE_RANKS[size or ""] or 0
end

-- A stat's label and unit, where its name alone doesn't read well.
local STATS = {
    output = { "Output", "MW" }, thrust = { "Thrust", "N" }, boost = { "Boost", "%" },
    strafe = { "Strafe", "N" }, lift = { "Lift", "N" }, reverse = { "Reverse", "N" },
    maxShield = { "Shield" }, regen = { "Regen", "/s" }, sensitivity = { "Sensitivity" },
    resolution = { "Resolution", "°" }, heatBand = { "Hears heat" }, power = { "Active power" },
    scanTime = { "Scan", "s" }, accuracy = { "Accuracy", "%" }, range = { "Range", "m" }, lasts = { "Lasts", "s" },
    rate = { "Repairs", "/s" }, cooling = { "Cooling", "/s" }, drones = { "Drones" }, rangeM = { "Reach", "m" },
    recharge = { "Recharge", "/s" }, launchS = { "Launch", "s" }, quietS = { "Recall after", "s" },
    rebuildS = { "Rebuild", "s" }, rechargeGain = { "Faster recharge", "%" },
}

---A number for a player: thousands grouped, else up to three significant figures.
---@param n number
---@return string
function LoadoutLook.number(n)
    if math.abs(n) >= 1000 then return Style.thousands(math.floor(n + 0.5)) end
    return string.format("%.3g", n)
end

---A distance in metres, in km from a kilometre up.
---@param m number
---@return string
local function distance(m)
    if m >= 1000 then return string.format("%.3g km", m / 1000) end
    return string.format("%d m", math.floor(m + 0.5))
end

---A stat as a label and its value with its unit.
---@param name string
---@param value any
---@return string label
---@return string value
function LoadoutLook.stat(name, value)
    local entry = STATS[name]
    local label = entry and entry[1] or (name:gsub("(%u)", " %1"):lower():gsub("^%l", string.upper))
    local unit = entry and entry[2]
    if type(value) == "boolean" then return label, value and "yes" or "no" end
    if type(value) ~= "number" then return label, tostring(value) end
    if unit == "m" then return label, distance(value) end
    if unit == "%" then return label, string.format("%d%%", math.floor(value * 100 + 0.5)) end
    if unit == "°" or (unit and unit:sub(1, 1) == "/") then return label, LoadoutLook.number(value) .. unit end
    return label, LoadoutLook.number(value) .. (unit and (" " .. unit) or "")
end

------------------------------------------------------------------------------
-- Widgets

---A health share's colour: green, amber below 0.8, red below 0.5.
---@param ratio number
---@return Color
function LoadoutLook.healthColor(ratio)
    if ratio < 0.5 then return C.Down end
    if ratio < 0.8 then return C.Warn end
    return C.UpInk
end

---Adds a health bar `width` x `height`: its share filled in its colour over a dim track.
---@param ratio number 0 to 1
---@param width number
---@param height number
function LoadoutLook.healthBar(ratio, width, height)
    ratio = math.max(0, math.min(1, ratio))
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height)
    Gui:setBackgroundColor(C.Line)
    Style.rect(ratio * width, height, LoadoutLook.healthColor(ratio))
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

-- A size pip, without its border, and the gap between two.
local PIP, PIP_GAP = 6, 2

---How wide the pips of the largest size are, with their borders.
---@return number
function LoadoutLook.pipsWidth()
    local most = 0
    for _, rank in pairs(SIZE_RANKS) do most = math.max(most, rank) end
    return most * (PIP + 2 * Style.borderSize(1)) + (most - 1) * PIP_GAP
end

---Adds a size's pips: `count` small squares, the first `filled` of them filled (the module's size),
---the rest hollow (the slot's room to spare).
---@param count integer
---@param filled integer
function LoadoutLook.pips(count, filled)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(PIP_GAP)
    for i = 1, count do
        Gui:rect()
        Gui:setFixedSize(PIP, PIP)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(i <= filled and C.Ink or C.Ink3)
        Gui:setBackgroundColor(i <= filled and C.Ink or C.Clear)
    end
    Gui:endContainer()
end

---Begins a diamond `size` across (a square turned 45 degrees) with `icon` in it: edged in `color`
---and filled faintly with it, dim while `vacant`, edged white while `hot`. End it with `Gui:endContainer`
---(after `Style.hover`, to see if the mouse is over it).
---@param size number
---@param color Color
---@param icon string
---@param vacant boolean
---@param hot boolean
function LoadoutLook.beginDiamond(size, color, icon, vacant, hot)
    Gui:beginStackContainer()
    Gui:setFixedSize(size, size)
    Gui:setClipping(false)
    local side = math.floor(size / math.sqrt(2) + 0.5)
    Gui:beginStackContainer()
    Gui:setFixedSize(side, side)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setRotation(45)
    Gui:setBorderWidth(hot and 2 or 1.5)
    Gui:setBorderColor(hot and C.Ink or (vacant and C.Ink3 or color))
    Gui:setBackgroundColor(vacant and rgb("0a0f15", 0.85) or Color(color.r, color.g, color.b, hot and 0.38 or 0.22))
    Gui:endContainer()
    Style.icon(icon, math.floor(size * 0.4 + 0.5), vacant and C.Ink3 or (hot and C.Ink or color))
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
end

return LoadoutLook
