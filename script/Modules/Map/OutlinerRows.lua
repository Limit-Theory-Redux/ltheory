local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerWings = require("Modules.Player.Managers.PlayerWings")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local FarAssets = require("Modules.Player.Managers.FarAssets")
local AssetAlerts = require("Modules.Player.Managers.AssetAlerts")
local CommandList = require("Modules.Player.Managers.CommandList")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local QueryKinds = require("Shared.Query.QueryKinds")
local Items = require("Shared.Registries.Items")
local MapStyle = require("Modules.Map.MapStyle")

-- Design: doc/script/map.md ("Command")

---The rows of the Command screen's list (`MapOutliner`): what the player commands, in groups whose order never
---changes: what they pinned, their ships (the wings first), stations, building sites, projects and missions,
---battles they know of, and what they have in other systems. Each row carries what the list shows of it, ready
---to draw.
---
---They are made again when `PlayerAssets` made its list again (twice a second), or when something was changed by
---hand (`CommandList.changed`); drawing in between only reads them.
---@class OutlinerRows
local OutlinerRows = {}

local C, F = MapStyle.Color, MapStyle.Font
local State = Enums.EconomyAgentState

-- A hull below this needs the player.
OutlinerRows.LOW_HULL = 0.35

---What is wrong with a row, the worst last: an icon at its right, its colour, and the words a folded group says.
---@class OutlinerSign
---@field rank integer
---@field icon string
---@field color Color
---@field word string
---@field needs boolean Whether the player is needed
local SIGNS = {
    idle = { rank = 1, icon = "\u{f236}", color = C.Warn, word = "idle", needs = false },
    waits = { rank = 2, icon = "\u{f254}", color = C.Warn, word = "waiting", needs = true },
    lost = { rank = 3, icon = "\u{f05e}", color = C.DownInk, word = "lost", needs = true },
    hull = { rank = 4, icon = "\u{f0ad}", color = C.DownInk, word = "badly hit", needs = true },
    fire = { rank = 5, icon = "\u{f06d}", color = C.DownInk, word = "under fire", needs = true },
}
OutlinerRows.SIGNS = SIGNS

local ICONS = { flagship = "\u{f124}", ship = "\u{f0fb}", station = "\u{f0e8}", site = "\u{f1ad}", project = "\u{f0ae}",
    mission = "\u{f024}", battle = "\u{f05b}", far = "\u{f0ac}", journey = "\u{f0e7}" }

---@class OutlinerRow
---@field kind string "group", "flagship", "ship", "wing", "station", "site", "project", "mission", "battle", "far", "journey" or "nowing"
---@field key string
---@field name string
---@field icon string|nil
---@field note string|nil What it does, or how far it is
---@field doing string|nil The word for what it does, when `note` says why it waits
---@field short string|nil `note` in fewer words, for where there is little room
---@field sign OutlinerSign|nil
---@field depth integer 1 for a ship under its wing
---@field entity Entity|nil
---@field ships Entity[]|nil The ships an order to the row goes to
---@field asset PlayerAssetRow|nil
---@field wing integer|nil
---@field count integer|nil
---@field folded boolean|nil
---@field orders string|nil
---@field hull number|nil
---@field hold number|nil
---@field distance number|nil
---@field rate number|nil Credits a second
---@field parent integer|nil The wing a ship is listed under

---@param list OutlinerRow[]
---@return OutlinerSign|nil
local function worst(list)
    local sign
    for _, row in ipairs(list) do
        if row.sign and (not sign or row.sign.rank > sign.rank) then sign = row.sign end
    end
    return sign
end

---Whether a ship of the player's has nothing to do: no order, no job, and not resting between two.
---@param asset PlayerAssetRow
---@return boolean
local function idle(asset)
    if asset.command or asset.orders == "escort" then return false end
    return asset.state == State.Idle or asset.state == State.Waiting and asset.activity == "looking for work"
end

---@param asset PlayerAssetRow
---@return OutlinerSign|nil
local function signOf(asset)
    if AssetAlerts:underFire(asset.entity) then return SIGNS.fire end
    if asset.hull < OutlinerRows.LOW_HULL then return SIGNS.hull end
    if asset.site and asset.site.waits then return SIGNS.waits end
    if asset.kind == "ship" and idle(asset) then return SIGNS.idle end
    return nil
end

local ORDER_WORDS = { follow = "follow you", hold = "hold", attack = "attack", assault = "assault", guard = "guard",
    dock = "dock", jump = "jump", move = "move" }

---@param asset PlayerAssetRow
---@return string|nil
local function ordersOf(asset)
    if asset.command then
        local command = PlayerFleet:headingFor(asset.entity) and "move" or asset.command
        return "your order: " .. (ORDER_WORDS[command] or command)
    end
    return asset.orders and (AssetsRenderSystem.OrderNames[asset.orders] or asset.orders):lower() or nil
end

-- What a captain's job is, by its state, in few words: the way there and the work itself read the same.
local SHORT = {
    [State.DockingToBuy] = "buying %s", [State.Buying] = "buying %s",
    [State.DockingToSell] = "selling %s", [State.Selling] = "selling %s",
    [State.FlyingToMine] = "mining %s", [State.Mining] = "mining %s",
    [State.FlyingToSearch] = "looking for %s", [State.FlyingToHandOver] = "handing over %s",
}

---What an asset does in few words; nil where its whole line has no shorter form.
---@param asset PlayerAssetRow
---@return string|nil
local function shortOf(asset)
    if asset.site and asset.site.waits then return "needs goods" end
    local words = asset.kind == "ship" and not asset.command and asset.item and SHORT[asset.state]
    return words and string.format(words, Items:displayName(asset.item)) or nil
end

---@param asset PlayerAssetRow
---@param now number|nil The economy's time, when the row says what it earns
---@return OutlinerRow
local function assetRow(asset, now)
    local site = asset.kind == "station" and asset.site ~= nil
    local kind = site and "site" or asset.kind
    local rate
    if now and asset.kind == "ship" then
        rate = FarAssets:ownRateOf(asset.entity, now)
    elseif now and asset.kind == "station" and not site then
        rate = require("Modules.Economy.Managers.AccountManager"):earningRate(asset.entity)
    end
    local sign = signOf(asset)
    -- A ship that waits says what for.
    local waits, few
    if asset.kind == "ship" and (asset.state == State.Idle or asset.state == State.Waiting) then
        local _, why, words = PlayerAssets.reasonOf(asset)
        waits, few = why, words
    end
    return {
        kind = kind, key = CommandList.assetKey(asset.entity), icon = ICONS[kind], depth = 0,
        note = sign == SIGNS.fire and sign.word or waits or sign == SIGNS.idle and sign.word
            or asset.kind == "flagship" and "you fly it" or asset.activity,
        doing = asset.kind == "ship" and idle(asset) and SIGNS.idle.word or waits and "waits" or nil,
        -- Its group says that a site is one.
        name = site and asset.name:gsub(" %(under construction%)$", "") or asset.name,
        short = sign ~= SIGNS.fire and (waits and few or not waits and sign ~= SIGNS.idle and shortOf(asset)) or nil,
        sign = sign, entity = asset.entity, asset = asset, ships = asset.kind == "ship" and { asset.entity } or nil,
        orders = ordersOf(asset), hull = asset.hull, hold = asset.hold,
        distance = asset.kind ~= "flagship" and asset.distance or nil, rate = rate,
    }
end

---What the ships of a wing do, in a word: what they all do, or "mixed".
---@param rows OutlinerRow[]
---@return string
local function doingOf(rows)
    local word
    for _, row in ipairs(rows) do
        local own = row.doing or row.note and row.note:match("^%S+") or ""
        if word and own ~= word then return "mixed" end
        word = own
    end
    return word or "no ships here"
end

---@param n integer
---@param name string
---@param ships Entity[] All its ships
---@param rows OutlinerRow[] Those of them listed under it
---@param all OutlinerRow[] The rows of all its ships
---@return OutlinerRow
local function wingRow(n, name, ships, rows, all)
    local hull, hold, holds, rate, near, orders = 0, 0, 0, nil, nil, nil
    for i, row in ipairs(all) do
        hull = hull + row.hull
        if row.hold then hold, holds = hold + row.hold, holds + 1 end
        if row.rate then rate = (rate or 0) + row.rate end
        if row.distance then near = math.min(near or math.huge, row.distance) end
        if i == 1 then orders = row.orders elseif orders ~= row.orders then orders = "mixed" end
    end
    local sign = worst(all)
    return {
        kind = "wing", key = CommandList.wingKey(n), wing = n, name = name, count = #ships, depth = 0, ships = ships,
        note = sign == SIGNS.fire and sign.word or doingOf(all), sign = sign, orders = orders,
        hull = #all > 0 and hull / #all or nil, hold = holds > 0 and hold / holds or nil, distance = near, rate = rate,
        folded = CommandList.folded[CommandList.wingKey(n)] == true, members = rows,
    }
end

---@param rate number
---@return string
local function perMinute(rate)
    return string.format("%+.0f/min", rate * 60)
end

---@param n integer
---@param word string
---@return string
local function counted(n, word)
    return string.format("%d %s%s", n, word, n == 1 and "" or "s")
end

---@param s number
---@return string
local function clock(s)
    s = math.max(0, math.floor(s + 0.5))
    return string.format("%d:%02d", math.floor(s / 60), s % 60)
end
OutlinerRows.clock, OutlinerRows.counted, OutlinerRows.perMinute = clock, counted, perMinute

---The player's open projects, and those that failed; one that builds a station listed as a site is not told twice.
---@param sites table<integer, boolean>
---@return OutlinerRow[]
local function projectRows(sites)
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
    local rows = {}
    for _, project in ipairs(require("Modules.Player.Managers.PlayerContracts"):own()) do
        local data = ProjectManager:dataOf(project)
        local site = data.kind == "BuildStation" and data.target.station
        local needs = PlayerOperations:needsAttention(data)
        if (data:isOpen() or needs) and not (site and sites[site]) then
            local text = PlayerOperations:progress(data, project)
            rows[#rows + 1] = { kind = "project", key = "project:" .. tostring(project.id), icon = ICONS.project, depth = 0,
                name = PlayerOperations:projectName(data), note = data.status == "failed" and "failed" or text,
                -- Up to its first comma: the rest is terms and counts, which the card has.
                short = data.status ~= "failed" and text:match("^[^,]*"):gsub("^its ship is ", "") or nil,
                orders = data.note ~= text and data.note or nil,
                sign = needs and SIGNS.waits or nil, project = project }
        end
    end
    return rows
end

---@return OutlinerRow[]
local function missionRows()
    local MissionHud = require("Modules.Missions.Managers.MissionHud")
    local tracked = require("Modules.Missions.Systems.MissionSystem"):tracked()
    local rows = {}
    for _, mission in ipairs(require("Modules.Map.MapMissions").listed()) do
        local line = MissionHud.lineOf(mission)
        if line then
            local isTracked = tracked ~= nil and tracked.id == mission.id
            rows[#rows + 1] = { kind = "mission", key = "mission:" .. tostring(mission.id), icon = ICONS.mission, depth = 0,
                name = line.title, mission = mission, orders = line.step,
                note = line.progress and string.format("%d %%", math.floor(line.progress * 100 + 0.5))
                    or isTracked and "tracked" or nil }
        end
    end
    return rows
end

---@return OutlinerRow[]
local function battleRows()
    local MapBattles = require("Modules.Map.MapBattles")
    local own = PlayerManager:getShip()
    local here = own and QueryKinds.positionOf(own)
    local rows = {}
    for _, report in ipairs(require("Modules.Player.Managers.BattleReports"):list()) do
        -- The player's side first, as in the battle's window.
        local facing = MapBattles.facing(report)
        local a, b = facing and facing.left or report.sides[1], facing and facing.right
        local ours = (a and a.own or 0) + (b and b.own or 0)
        local id = MapBattles.idOf(report)
        rows[#rows + 1] = { kind = "battle", key = "battle:" .. id, icon = ICONS.battle, depth = 0,
            name = report.place and "Battle near " .. report.place or "Battle", entity = { id = id },
            note = a and b and a.ships and b.ships and string.format("%d against %d", a.ships, b.ships) or report.source,
            sign = ours > 0 and SIGNS.fire or nil,
            distance = here and here:distance(Position(report.x, report.y, report.z)) or nil }
    end
    return rows
end

---@param now number
---@return OutlinerRow[]
local function farRows(now)
    local rows = {}
    for _, far in ipairs(FarAssets:summary()) do
        local what = {}
        if far.ships > 0 then what[#what + 1] = counted(far.ships, "ship") end
        if far.stations > 0 then what[#what + 1] = counted(far.stations, "station") end
        if #what == 0 then what[1] = "nothing left" end
        rows[#rows + 1] = { kind = "far", key = "far:" .. far.system, icon = ICONS.far, depth = 0, name = far.name,
            note = table.concat(what, ", "), far = far, rate = far.rate, sign = far.lost > 0 and SIGNS.lost or nil,
            orders = far.ordered > 0 and "called back, " .. clock(far.reachAt - now) or nil }
    end
    for i, trip in ipairs(FarAssets:journeys()) do
        rows[#rows + 1] = { kind = "journey", key = "journey:" .. i, icon = ICONS.journey, depth = 0, name = trip.name,
            note = string.format("to %s, %s", FarAssets:systemName(trip.to), clock(trip.arriveAt - now)) }
    end
    return rows
end

-- What each column of the wide list sorts by.
local SORT = {
    name = function(row) return row.name:lower() end,
    note = function(row) return (row.note or ""):lower() end,
    orders = function(row) return row.orders or "" end,
    hull = function(row) return row.hull or 2 end,
    hold = function(row) return row.hold or -1 end,
    distance = function(row) return row.distance or math.huge end,
    rate = function(row) return row.rate or -math.huge end,
}

-- The order the rows were last sorted in, by row key, and by what.
local ranks, rankedBy = {}, nil

---Sorts rows by the chosen column. While `still` (the pointer is over the list) they keep the order they have, so
---that no row moves from under the pointer; new ones come last.
---@param rows OutlinerRow[]
---@param still boolean
local function sortRows(rows, still)
    local sort = CommandList.sort
    local value = sort and SORT[sort.key]
    if not value then return end
    local by = sort.key .. (sort.down and "<" or ">")
    local kept = still and rankedBy == by
    local values, places = {}, {}
    for i, row in ipairs(rows) do
        places[row] = i
        values[row] = kept and (ranks[row.key] or math.huge) or value(row)
    end
    local down = sort.down and not kept
    table.sort(rows, function(a, b)
        local va, vb = values[a], values[b]
        if va ~= vb then
            if down then return va > vb end
            return va < vb
        end
        return places[a] < places[b]
    end)
    if not kept then
        for i, row in ipairs(rows) do ranks[row.key] = i end
    end
end

---@class OutlinerModel
---@field rows OutlinerRow[] Those the list shows, top to bottom
---@field ships integer
---@field stations integer
---@field needs integer How many rows need the player
---@field idle integer How many ships have nothing to do
---@field byKey table<string, OutlinerRow> Every row, whether the list shows it or not
---@field attention OutlinerRow[] The rows that need the player, then the idle ships

---Makes the rows.
---@param options { filter: string|nil, find: string|nil, dragging: table|nil, wing: integer|nil, still: boolean|nil, wide: boolean|nil }
---`filter`: "needs" or "idle"; `find`: a part of a name; `dragging`: the ships being dragged, `wing` when they are one whole;
---`still`: keep the order; `wide`: also what the rows earn
---@return OutlinerModel
function OutlinerRows.build(options)
    local assets = PlayerAssets:list()
    local now = require("Modules.Economy.Systems.MarketplaceSystem"):now()
    local rateNow = options.wide and now or nil
    local model = { rows = {}, ships = 0, stations = 0, needs = 0, idle = 0, attention = {}, byKey = {} }
    if not options.still then rankedBy = nil end
    local still = options.still == true
    local filter, find = options.filter, options.find and options.find ~= "" and options.find:lower() or nil
    local byShip, own, stations, sites, siteIds, flagship = {}, {}, {}, {}, {}, nil
    for _, asset in ipairs(assets) do
        local row = assetRow(asset, rateNow)
        if row.kind == "flagship" then
            flagship = row
        elseif row.kind == "ship" then
            own[#own + 1] = asset.entity
            byShip[asset.entity.id] = row
            model.ships = model.ships + 1
        elseif row.kind == "site" then
            sites[#sites + 1], siteIds[asset.entity.id] = row, true
        else
            stations[#stations + 1] = row
            model.stations = model.stations + 1
        end
    end

    -- What the player looks for, and what they asked to see.
    local function shown(row)
        if find and not row.name:lower():find(find, 1, true) then return false end
        if filter == "needs" then return row.sign ~= nil and row.sign.needs end
        if filter == "idle" then return row.sign == SIGNS.idle end
        return true
    end
    local narrowed = filter ~= nil or find ~= nil
    local function kept(rows)
        if not narrowed then return rows end
        local out = {}
        for _, row in ipairs(rows) do if shown(row) then out[#out + 1] = row end end
        return out
    end

    -- The wings, each with the ships it is the first wing of, and the ships in none.
    local wings, inWing, pinned, byKey = {}, {}, {}, model.byKey
    for _, wing in ipairs(PlayerWings:list(own)) do
        local first, all = {}, {}
        for _, ship in ipairs(wing.ships) do all[#all + 1] = byShip[ship.id] end
        for _, ship in ipairs(wing.first) do
            local row = byShip[ship.id]
            inWing[ship.id], row.parent = true, wing.n
            first[#first + 1] = row
        end
        local row = wingRow(wing.n, wing.name, wing.ships, first, all)
        wings[#wings + 1], byKey[row.key] = row, row
    end
    local single = {}
    for _, ship in ipairs(own) do
        local row = byShip[ship.id]
        byKey[row.key] = row
        if not inWing[ship.id] then single[#single + 1] = row end
    end
    for _, list in ipairs({ stations, sites }) do
        for _, row in ipairs(list) do byKey[row.key] = row end
    end
    for _, key in ipairs(CommandList.pins) do
        local row = byKey[key]
        if row then
            row.pinned = true
            pinned[#pinned + 1] = row
        end
    end
    local function unpinned(rows)
        if #pinned == 0 then return rows end
        local out = {}
        for _, row in ipairs(rows) do if not row.pinned then out[#out + 1] = row end end
        return out
    end

    local jobs = projectRows(siteIds)
    for _, row in ipairs(missionRows()) do jobs[#jobs + 1] = row end
    local battles, far = battleRows(), farRows(now)

    for _, list in ipairs({ jobs, battles, far }) do
        for _, row in ipairs(list) do byKey[row.key] = row end
    end

    -- How many need the player, over everything, whatever is shown.
    local quiet = {}
    local function tell(rows)
        for _, row in ipairs(rows) do
            if row.sign and row.sign.needs then
                model.needs = model.needs + 1
                model.attention[#model.attention + 1] = row
            elseif row.sign == SIGNS.idle then
                model.idle = model.idle + 1
                quiet[#quiet + 1] = row
            end
        end
    end
    if flagship then tell({ flagship }) end
    for _, ship in ipairs(own) do tell({ byShip[ship.id] }) end
    for _, rows in ipairs({ stations, sites, jobs, battles, far }) do tell(rows) end
    for _, row in ipairs(quiet) do model.attention[#model.attention + 1] = row end

    local out = model.rows
    -- A wing and, unfolded, its ships.
    local function addWing(row)
        local members = kept(unpinned(row.members))
        if narrowed and #members == 0 and not (find and shown(row)) then return end
        out[#out + 1] = row
        if narrowed or not row.folded then
            sortRows(members, still)
            for _, member in ipairs(members) do
                member.depth = 1
                out[#out + 1] = member
            end
        end
    end
    local function add(row)
        if row.kind == "wing" then addWing(row) elseif shown(row) then out[#out + 1] = row end
    end
    ---A group's head and its rows; without rows no head, unless `always`.
    local function group(key, name, count, rows, always, more)
        local head = { kind = "group", key = key, name = name, count = count, depth = 0, sign = worst(rows),
            folded = not narrowed and CommandList.folded[key] == true, rate = more }
        local at = #out + 1
        out[at] = head
        if not head.folded then for _, row in ipairs(rows) do add(row) end end
        if #out == at and not head.folded and not (always and not narrowed) then out[at] = nil end
    end

    if #pinned > 0 or options.dragging then group("pinned", "Pinned", #pinned, pinned, options.dragging ~= nil) end
    local fleet = {}
    if flagship then fleet[1] = flagship end
    for _, row in ipairs(unpinned(wings)) do fleet[#fleet + 1] = row end
    -- While ships of a wing are dragged, where to drop them to be in none.
    local leaves = false
    for _, ship in ipairs(not options.wing and options.dragging or {}) do leaves = leaves or inWing[ship.id] == true end
    if leaves and not narrowed then fleet[#fleet + 1] = { kind = "nowing", key = "nowing", name = "Drop here: no wing", depth = 0 } end
    single, stations, sites = unpinned(single), unpinned(stations), unpinned(sites)
    sortRows(single, still)
    sortRows(stations, still)
    sortRows(sites, still)
    for _, row in ipairs(single) do fleet[#fleet + 1] = row end
    group("ships", "Ships", model.ships, fleet, true)
    local income
    for _, row in ipairs(stations) do if row.rate then income = (income or 0) + row.rate end end
    group("stations", "Stations", #stations, stations, false, income)
    group("sites", "Building sites", #sites, sites)
    group("jobs", "Projects and missions", #jobs, jobs)
    group("battles", "Battles", #battles, battles)
    group("elsewhere", "Elsewhere", #far, far)
    local sort = CommandList.sort
    if sort then rankedBy = sort.key .. (sort.down and "<" or ">") end
    return model
end

-- The texts cut to fit, by face, size, width and text; the scale they were cut at, and how many there are.
local fits, fitsScale, fitsCount = {}, nil, 0
-- So many and they are all forgotten: distances, clocks and names long gone would pile up.
local MAX_FITS = 2000

---@param from table
---@param key any
---@return table
local function branch(from, key)
    local at = from[key]
    if not at then
        at = {}
        from[key] = at
    end
    return at
end

---`text` cut to `w` pixels. It is asked for every frame, and the rows are made anew twice a second with mostly
---the same texts, so what was cut is kept beyond the rows.
---@param text string
---@param face string|nil
---@param size number
---@param w number
---@return string
function OutlinerRows.fit(text, face, size, w)
    if fitsScale ~= MapStyle.scale or fitsCount >= MAX_FITS then
        fits, fitsScale, fitsCount = {}, MapStyle.scale, 0
    end
    face = face or F.Medium
    local cut = branch(branch(branch(fits, face), size), w)
    local was = cut[text]
    if not was then
        was = MapStyle.fit(text, face, size, w)
        cut[text], fitsCount = was, fitsCount + 1
    end
    return was
end

return OutlinerRows
