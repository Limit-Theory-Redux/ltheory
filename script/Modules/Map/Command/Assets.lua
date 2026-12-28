local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local CommandMarks = require("Modules.Map.Command.CommandMarks")

-- What the player commands (the Command tab's first mode): its ship and the ships and stations it
-- owns stand out in the command amber, its enemies in red, everything else steps back. Each asset is ringed, an armed one
-- with its weapons' reach too, a working one with the leg it flies now; the legend counts them by their
-- standing orders (a click picks those out) and a selected asset's panel tells its orders, what it
-- does, its hull, cargo and earnings. Out at the galaxy, the system the player is in.

local A, OTHER, HOSTILE = CommandMarks.ACCENT, CommandMarks.OTHER, CommandMarks.HOSTILE
local ORDERS = {
    { "any", "Any work" }, { "trade", "Trading" }, { "mine", "Mining" }, { "security", "Patrolling" }, { "escort", "Escorting" },
}
local ORDER_NAME = {}
for _, o in ipairs(ORDERS) do ORDER_NAME[o[1]] = o[2] end
local TO_SOURCE = { buy = true, mine = true, salvage = true }

---An entry's key in the legend: "flagship", "station" or its orders for an asset, "hostile" for an enemy.
local function keyOf(entry)
    if entry.kind == "player" then return "flagship" end
    if not entry.own then return CommandMarks.isHostile(entry) and "hostile" or nil end
    if entry.kind == "station" then return "station" end
    local row = CommandMarks.rowOf(entry)
    return row and row.orders or "any"
end

local keys = CommandMarks.perScan(function(view)
    local byEntry = {}
    for _, e in ipairs(view.entries or {}) do byEntry[e] = keyOf(e) end
    return byEntry
end)

return MapMode {
    name = "Assets",
    hint = "What you command: your ship, fleet and stations, their orders and work",
    system = function(data, id, out)
        if id == data.here then
            out.r, out.g, out.b, out.a, out.size, out.haze = A[1], A[2], A[3], 1, 1.25, 0.35
        else
            out.r, out.g, out.b, out.a, out.size = OTHER[1], OTHER[2], OTHER[3], 0.45, 0.8
        end
    end,
    link = function(_, _, out)
        out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], 0.18
    end,
    body = function(_, entry, out)
        if CommandMarks.isAsset(entry) then
            out.r, out.g, out.b, out.a = A[1], A[2], A[3], 1.15
        elseif CommandMarks.isHostile(entry) then
            out.r, out.g, out.b, out.a = HOSTILE[1], HOSTILE[2], HOSTILE[3], 1.1
        elseif entry.kind == "ship" or entry.kind == "station" then
            out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], out.a * 0.4
        else
            out.a = out.a * 0.6
        end
    end,
    bodyMatches = function(_, entry, key, view)
        return view ~= nil and keys(view)[entry] == key
    end,
    zones = function(view, add)
        for _, e in ipairs(CommandMarks.assets(view)) do
            local flagship = e.kind == "player"
            add({ at = e, roundGlyph = true, px = flagship and 18 or 13, color = { A[1], A[2], A[3], 0.9 }, width = flagship and 2 or 1.4,
                dash = flagship and 0 or 6, flow = 8, pulse = flagship and 0.25 or 0, key = keys(view)[e] })
            local reach = e.kind ~= "station" and SystemMarks.weaponRange(e.entity) or 0
            if reach > 0 then
                add({ at = e, reach = true, radius = reach, minPx = 6, color = { A[1], A[2], A[3], 0.35 }, width = 1, dash = 4, key = keys(view)[e] })
            end
        end
    end,
    lanes = function(view, add)
        for _, e in ipairs(CommandMarks.assets(view)) do
            local job = e.kind == "ship" and SystemMarks.jobOf(e.entity)
            local id = job and (TO_SOURCE[job.stage] and job.source or job.destination)
            local to = id and SystemMarks.where(SystemMarks.entityOf(id))
            if to then
                add({ from = e, to = to, color = { A[1], A[2], A[3], 0.65 }, width = 1.4, dash = 14, flow = 26, key = keys(view)[e],
                    farOnly = true })
            end
        end
    end,
    systemLegend = function(view)
        local counts = SystemMarks.count(view, function(e) return keys(view)[e] end)
        local list = {}
        local function row(key, name, c)
            c = c or A
            if counts[key] then list[#list + 1] = { c[1], c[2], c[3], name, key = key, count = counts[key] } end
        end
        row("flagship", "Your ship")
        for _, o in ipairs(ORDERS) do row(o[1], o[2]) end
        row("station", "Stations")
        row("hostile", "Enemies", HOSTILE)
        return list
    end,
    bodyInfo = function(_, entry)
        if not CommandMarks.isAsset(entry) or entry.kind == "player" then return nil end
        local row = CommandMarks.rowOf(entry)
        if not row then return nil end
        local lines = {}
        if entry.kind ~= "station" then
            lines[#lines + 1] = { "Orders", ORDER_NAME[row.orders or "any"] or tostring(row.orders), color = A }
        end
        if row.activity then lines[#lines + 1] = { "Doing", tostring(row.activity) } end
        if row.hull then lines[#lines + 1] = { "Hull", string.format("%d %%", math.floor(row.hull * 100 + 0.5)) } end
        if (row.cargo or 0) > 0 then lines[#lines + 1] = { "Cargo", SystemMarks.units(row.cargo) .. " units" } end
        if row.earned then lines[#lines + 1] = { "Earned", string.format("%d cr", math.floor(row.earned + 0.5)) } end
        return lines
    end,
    legend = function()
        return { { A[1], A[2], A[3], "You are here" } }
    end,
}
