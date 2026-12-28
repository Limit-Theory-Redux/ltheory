local DrawEx = require("UI.DrawEx")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local MapStyle = require("Modules.Map.MapStyle")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local FarAssets = require("Modules.Player.Managers.FarAssets")

-- Design: doc/script/player.md

---The player's assets over the flight view, immediately (Imm), in the docked screens' style
---(`MapStyle`): a compact panel at the right, under the mission tracker, while the player owns
---anything beside the ship they fly. One row a ship or station: its hull as a bar, its name, how far
---it is, and what it does under its standing orders. Under them, a line for what the player has in
---other systems (`FarAssets`), and for `alertS` seconds a line for each ship lost there and for each
---order carried out or arrival (`FarAssets:takeNotices`). The panel
---reads only; the map's Assets panel (`MapAssets`, the Assets key) manages them.
---@class AssetsRenderSystem
---@field alerts { text: string, untilT: number }[] Losses being shown
local AssetsRenderSystem = Class("AssetsRenderSystem", function(self)
    self.alerts = {}
end)

-- Seconds a far ship's loss is shown.
AssetsRenderSystem.alertS = 12

local C, F = MapStyle.Color, MapStyle.Font

-- Rows shown at most; the rest are counted.
local MAX_ROWS = 6

-- The orders' short names, as the map's Assets panel shows them.
local ORDER_NAMES = { any = "ANY WORK", trade = "TRADE", mine = "MINING", security = "PATROL", escort = "ESCORT" }
AssetsRenderSystem.OrderNames = ORDER_NAMES

---A hull's colour: green when whole, amber when hurt, red when near lost.
---@param hull number 0..1
function AssetsRenderSystem.hullColor(hull)
    if hull > 0.6 then return C.UpInk end
    if hull > 0.3 then return C.Warn end
    return C.DownInk
end

---A short distance, or a dash when unknown.
---@param distance number|nil
---@return string
function AssetsRenderSystem.distanceText(distance)
    if not distance then return "—" end
    return UniverseScaleConfig:formatDistance(distance)
end

---Draws the panel on a `w` x `h` screen, its top at `top` design pixels (under the mission tracker).
---Nothing while the player owns nothing beside their ship and nothing is lost.
---Returns its box in window pixels (nil when there is none).
---@param w number
---@param h number
---@param top number|nil
---@return number|nil x
---@return number|nil y
---@return number|nil width
---@return number|nil height
function AssetsRenderSystem:drawHud(w, h, top)
    local rows = PlayerAssets:list()
    local others = {}
    local ships, stations = 0, 0
    for _, row in ipairs(rows) do
        if row.kind ~= "flagship" then
            others[#others + 1] = row
            if row.kind == "station" then stations = stations + 1 else ships = ships + 1 end
        end
    end
    -- The losses away, shown a while.
    local now = Engine:getTime()
    for _, loss in ipairs(FarAssets:takeLosses()) do
        self.alerts[#self.alerts + 1] = { text = string.format("%s LOST %s", loss.name:upper(),
            loss.system and ("IN " .. FarAssets:systemName(loss.system):upper()) or "BETWEEN SYSTEMS"),
            untilT = now + self.alertS, color = C.DownInk }
    end
    for _, notice in ipairs(FarAssets:takeNotices()) do
        self.alerts[#self.alerts + 1] = { text = notice:upper(), untilT = now + self.alertS, color = C.Ink2 }
    end
    for i = #self.alerts, 1, -1 do
        if self.alerts[i].untilT <= now then table.remove(self.alerts, i) end
    end
    local farShips, farStations, farSystems, onWay = FarAssets:counts()
    local away = farShips + farStations > 0
    if #others == 0 and not away and #self.alerts == 0 then return end
    MapStyle.setWindow(w, h)
    local k = MapStyle.scale
    local n = math.min(#others, MAX_ROWS)
    local pw, rowH = math.floor(300 * k), 36 * k
    local more = #others > n and 16 * k or 0
    local extra = (away and 18 * k or 0) + #self.alerts * 16 * k
    local ph = 30 * k + n * rowH + more + extra + 22 * k
    local x, y = w - pw - math.floor(24 * k), math.floor((top or 250) * k)
    MapStyle.panel(x, y, pw, ph, 0.8)
    DrawEx.SimpleRect(x + 1, y + 14 * k, 2, ph - 28 * k, MapStyle.color(C.UpInk))
    local ix, iw = x + 16 * k, pw - 30 * k
    MapStyle.text("YOUR ASSETS", 10, ix, y + 8 * k, iw, 14 * k, C.UpInk, 1, F.Semibold)
    local counts = {}
    if ships > 0 then counts[#counts + 1] = string.format("%d SHIP%s", ships, ships == 1 and "" or "S") end
    if stations > 0 then counts[#counts + 1] = string.format("%d STATION%s", stations, stations == 1 and "" or "S") end
    MapStyle.text(table.concat(counts, " · "), 10, ix, y + 8 * k, iw, 14 * k, C.Ink3, 1, F.Number, 1)
    local ly = y + 28 * k
    for i = 1, n do
        local row = others[i]
        -- The hull as a short bar left of the name.
        local bh = 22 * k
        DrawEx.SimpleRect(ix, ly + 4 * k, 3 * k, bh, MapStyle.color(C.Line3))
        DrawEx.SimpleRect(ix, ly + 4 * k + bh * (1 - row.hull), 3 * k, bh * row.hull,
            MapStyle.color(AssetsRenderSystem.hullColor(row.hull)))
        MapStyle.text(row.name, 13, ix + 10 * k, ly + 2 * k, iw - 90 * k, 16 * k, C.Ink, 1, F.Medium)
        MapStyle.text(AssetsRenderSystem.distanceText(row.distance), 11, ix, ly + 2 * k, iw, 16 * k, C.Ink2, 1,
            F.Number, 1)
        local doing = row.activity or ""
        if row.orders then doing = string.format("%s · %s", ORDER_NAMES[row.orders] or row.orders:upper(), doing) end
        MapStyle.text(doing, 11, ix + 10 * k, ly + 18 * k, iw - 10 * k, 14 * k, C.Ink3, 1, F.Regular)
        ly = ly + rowH
    end
    if more > 0 then
        MapStyle.text(string.format("+ %d more", #others - n), 11, ix + 10 * k, ly, iw, 14 * k, C.Ink3, 1, F.Italic)
        ly = ly + more
    end
    if away then
        local what = {}
        local there = farShips - onWay
        if there > 0 then what[#what + 1] = string.format("%d SHIP%s", there, there == 1 and "" or "S") end
        if farStations > 0 then what[#what + 1] = string.format("%d STATION%s", farStations, farStations == 1 and "" or "S") end
        local parts = {}
        if #what > 0 then
            parts[1] = string.format("%s IN %d SYSTEM%s", table.concat(what, " · "), farSystems,
                farSystems == 1 and "" or "S")
        end
        if onWay > 0 then
            parts[#parts + 1] = string.format("%d SHIP%s ON THE WAY", onWay, onWay == 1 and "" or "S")
        end
        MapStyle.text("ELSEWHERE  " .. table.concat(parts, " · "), 10, ix, ly + 2 * k, iw, 14 * k, C.Ink2, 1, F.Number)
        ly = ly + 18 * k
    end
    for _, alert in ipairs(self.alerts) do
        MapStyle.text(alert.text, 10, ix, ly, iw, 14 * k, alert.color or C.DownInk, 1, F.Semibold)
        ly = ly + 16 * k
    end
    MapStyle.text(ControlsHelp.keysOf(GeneralActions.Assets) .. "  MANAGE", 10, ix, y + ph - 20 * k, iw, 14 * k,
        C.Ink3, 1, F.Number, 1)
    return x, y, pw, ph
end

return AssetsRenderSystem()
