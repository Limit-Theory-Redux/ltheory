local BattleReports = require("Modules.Player.Managers.BattleReports")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local ConstructComponents = require("Modules.Constructs.Components")
local MapStyle = require("Modules.Map.MapStyle")

-- Design: doc/script/battles.md

---What the maps show of the battles the player knows of (`BattleReports`): a mark in the system for each,
---the lines of a selected one's panel, the more of them that Command's Threat mode tells, and out at the
---galaxy the systems where the history's fleets fight.
---@class MapBattles
local MapBattles = {}

local C = MapStyle.Color
local COLOR = { 1.0, 0.4, 0.3 }
local STANCE = { hostile = C.DownInk, friendly = C.UpInk, own = C.Cyan, neutral = C.Warn }
-- The marks' ids are out of the way of the entities' and the ore fields' (small negative ones).
local FIRST_ID = -1000000
-- How many jumps away the player still hears of fleets that fight.
local NEWS_JUMPS = 2

---A strength as it is written: 1,240.
---@param n number
---@return string
local function number(n)
    local s = tostring(math.floor(n + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (s:gsub("^,", ""))
end

---@param seconds number
---@return string
local function ago(seconds)
    if seconds < 10 then return "just now" end
    if seconds < 60 then return string.format("%d seconds ago", math.floor(seconds)) end
    local minutes = math.floor(seconds / 60)
    return minutes == 1 and "1 minute ago" or string.format("%d minutes ago", minutes)
end

---@param side BattleReportSide
---@return string
local function strengthOf(side)
    if side.low == side.high then return number(side.low) end
    return string.format("%s to %s", number(side.low), number(side.high))
end

MapBattles.number, MapBattles.strengthText, MapBattles.STANCE = number, strengthOf, STANCE

---A battle as it is drawn, seen from its left side.
---@class BattleFacing
---@field left BattleReportSide
---@field right BattleReportSide
---@field first integer Which of the report's sides is the left one
---@field balance number The left side's part of the balance
---@field change number
---@field standing integer

---A battle's two main sides as they face each other on the screen: the player's, or the one that is no enemy, at the
---left. Nil with fewer than two.
---@param report BattleReport
---@return BattleFacing|nil
function MapBattles.facing(report)
    local one, two = report.sides[1], report.sides[2]
    if not two then return nil end
    local turned = two.stance == "own" or one.stance ~= "own" and one.stance == "hostile" and two.stance ~= "hostile"
    if turned then
        return { left = two, right = one, first = 2, balance = 1 - report.balance, change = -report.change,
            standing = -report.standing }
    end
    return { left = one, right = two, first = 1, balance = report.balance, change = report.change,
        standing = report.standing }
end

---The id a battle's mark goes by on the map.
---@param report BattleReport
---@return integer
function MapBattles.idOf(report) return FIRST_ID - report.id end

---Adds a mark for each battle the player knows of; it fades as its report gets old.
---@param add fun(e: table)
function MapBattles.addMarks(add)
    for _, report in ipairs(BattleReports:list()) do
        local place = report.place and ("Battle near " .. report.place) or "Battle"
        add({
            kind = "battle", entity = { id = MapBattles.idOf(report) }, pos = Position(report.x, report.y, report.z),
            radius = math.max(report.radius, 1e-3), label = place, color = COLOR, battle = report.id,
        })
    end
end

---The report an entry's mark stands for, as it is now; nil once it is forgotten.
---@param entry table
---@return BattleReport|nil
function MapBattles.reportOf(entry) return entry.battle and BattleReports.reports[entry.battle] or nil end

---How strong an entry's mark shows, by its report's age.
---@param entry table
---@return number
function MapBattles.strengthOf(entry)
    local report = MapBattles.reportOf(entry)
    return report and 0.35 + 0.65 * BattleReports:freshness(report) or 0.2
end

---How a battle stands, in words.
---@param report BattleReport
---@return string
local function standingOf(report)
    local s = report.standing
    if s == 0 or #report.sides < 2 then return "Even" end
    return string.format("%s %s", report.sides[s > 0 and 1 or 2].name, math.abs(s) == 2 and "far ahead" or "ahead")
end

-- What the player sees or senses for themselves is as it is now up to this age, seconds: a few looks.
local LIVE_S = 6

---The lines of a battle's panel: each side's strength, a bar of the balance, who is ahead, and how the
---player knows.
---@param entry table
---@param faced boolean|nil The sides stand as in `facing`: the player's first
---@return table[]
function MapBattles.lines(entry, faced)
    local report = MapBattles.reportOf(entry)
    if not report then return { { "Report", "Too old to go by" } } end
    local lines = {}
    local sides, balance = report.sides, report.balance
    local facing = faced and MapBattles.facing(report)
    if facing then
        sides, balance = { facing.left, facing.right }, facing.balance
        for i = 3, #report.sides do sides[i] = report.sides[i] end
    end
    for _, side in ipairs(sides) do
        lines[#lines + 1] = { side.name, strengthOf(side), color = STANCE[side.stance] }
    end
    if #sides >= 2 then
        lines[#lines + 1] = { "", "", bar = balance, from = STANCE[sides[1].stance],
            to = sides[1].stance == sides[2].stance and C.Ink3 or STANCE[sides[2].stance] }
    end
    lines[#lines + 1] = { "Standing", standingOf(report) }
    if report.source ~= "reported" and BattleReports:age(report) > LIVE_S then
        lines[#lines + 1] = { report.source == "seen" and "Last seen" or "Last sensed", ago(BattleReports:age(report)) }
    elseif report.source == "seen" then
        lines[#lines + 1] = { "Known", "Seen now" }
    elseif report.source == "sensed" then
        lines[#lines + 1] = { "Known", "Guessed from sensors" }
    else
        lines[#lines + 1] = { "Reported", ago(BattleReports:age(report)) }
        if report.by then lines[#lines + 1] = { "By", report.by } end
    end
    return lines
end

---What Command tells on top: the ships, those arriving and lost of each side, how the balance moves, and
---the player's ships in it.
---@param entry table
---@return table[]
function MapBattles.moreLines(entry)
    local report = MapBattles.reportOf(entry)
    local lines = {}
    if not report then return lines end
    local own = 0
    for _, side in ipairs(report.sides) do
        own = own + side.own
        local parts = {}
        if side.ships then parts[#parts + 1] = string.format("%d ship%s", side.ships, side.ships == 1 and "" or "s") end
        if (side.arriving or 0) >= 1 then parts[#parts + 1] = "+" .. number(side.arriving) .. " arriving" end
        if (side.lost or 0) > 0 then parts[#parts + 1] = side.lost .. " lost" end
        if #parts > 0 then lines[#lines + 1] = { side.name, table.concat(parts, ", "), color = STANCE[side.stance] } end
    end
    if math.abs(report.change) >= 0.02 and #report.sides >= 2 then
        local gains = report.sides[report.change > 0 and 1 or 2]
        lines[#lines + 1] = { "Last minute", string.format("%s gains %d %%", gains.name,
            math.floor(math.abs(report.change) * 100 + 0.5)) }
    end
    lines[#lines + 1] = { "Your ships in it", tostring(own), color = own > 0 and C.Cyan or nil }
    return lines
end

---The player's armed ships that can be sent to a battle: those picked, else all but the one flown.
---@return Entity[]
local function shipsToSend()
    local ships, flown = {}, PlayerManager:getShip()
    local picked = PlayerFleet:selected()
    for _, ship in ipairs(#picked > 0 and picked or PlayerFleet:ownShips()) do
        if (not flown or ship.id ~= flown.id) and ship:get(ConstructComponents.WeaponControl) then
            ships[#ships + 1] = ship
        end
    end
    return ships
end

MapBattles.shipsToSend = shipsToSend

---What sends the player's ships to a battle: a title and what a click does; nil without ships to send or
---an enemy of theirs in it.
---@param entry table
---@return string|nil title, fun()|nil action
function MapBattles.sendAction(entry)
    local report = MapBattles.reportOf(entry)
    local ships = report and shipsToSend() or {}
    if #ships == 0 or not BattleReports:enemyIn(report) then return nil, nil end
    local note = PlayerFleet:passNote("attack", BattleReports:enemyIn(report))
    local title = string.format("Send %d ship%s", #ships, #ships == 1 and "" or "s")
    return note and title .. ", " .. note or title, function()
        local enemy = BattleReports:enemyIn(report)
        if enemy then PlayerFleet:command(ships, "attack", enemy) end
    end
end

---The fleets that fight each other in a system by the history, strongest first, rounded as news tells
---them; nil where the player has not heard of any.
---@param data MapData
---@param id integer
---@return { faction: integer, ships: integer }[]|nil
function MapBattles.fleetsIn(data, id)
    local model, civ = data.model, data:civ(id)
    if not model or not civ or not data:known(id) or id == data.here or (data.hops[id] or math.huge) > NEWS_JUMPS then
        return nil
    end
    local fighting = {}
    for i, a in ipairs(civ.holdings or {}) do
        for j, b in ipairs(civ.holdings) do
            if i ~= j and (a.fleet or 0) >= 1 and (b.fleet or 0) >= 1 and model:atWar(a.faction, b.faction) then
                local ships = math.max(5, math.floor(a.fleet / 5 + 0.5) * 5)
                fighting[#fighting + 1] = { faction = a.faction, ships = ships }
                break
            end
        end
    end
    if #fighting < 2 then return nil end
    table.sort(fighting, function(a, b)
        if a.ships ~= b.ships then return a.ships > b.ships end
        return a.faction < b.faction
    end)
    return fighting
end

---The lines of a galaxy system's panel for the fleets that fight there.
---@param data MapData
---@param id integer
---@return table[]
function MapBattles.galaxyLines(data, id)
    local lines = {}
    for i, f in ipairs(MapBattles.fleetsIn(data, id) or {}) do
        local name = (data:factionName(f.faction) or "Unknown"):gsub("^the ", "")
        lines[i] = { i == 1 and "Fleets fighting" or "", string.format("%s, about %d ships", name, f.ships),
            color = { data.factionColor(f.faction) } }
    end
    return lines
end

return MapBattles
