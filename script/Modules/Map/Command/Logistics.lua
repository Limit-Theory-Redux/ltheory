local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local CommandMarks = require("Modules.Map.Command.CommandMarks")
local Economy = require("Modules.Map.Modes.Economy")

-- How the player's fleet earns: each working asset's leg now flowing from it to where it goes and the
-- leg after it faint, coloured by its job; the stations they trade with ringed; each asset's ring as
-- bright as its hold is full. The legend counts the fleet by job; an asset's panel tells its job,
-- goods, margin, hold, trips and earnings. Out at the galaxy, wealth and trade lanes as the Map's
-- Economy mode draws them.

local A, OTHER, HOSTILE = CommandMarks.ACCENT, CommandMarks.OTHER, CommandMarks.HOSTILE
local JOBS = {
    trade = { 0.98, 0.698, 0.098, "Trading" },
    sale = { 1.0, 0.86, 0.52, "Selling" },
    mining = { 0.95, 0.5, 0.25, "Mining" },
    search = { 0.95, 0.68, 0.5, "Prospecting" },
    salvage = { 0.6, 0.78, 0.9, "Salvaging" },
    patrol = { 0.45, 0.72, 1.0, "Patrolling" },
    raid = { 1.0, 0.51, 0.533, "Raiding" },
    park = { 0.55, 0.6, 0.7, "Parked" },
}
local IDLE = { 0.5, 0.56, 0.66, "Idle" }
local ORDER = { "trade", "sale", "mining", "search", "salvage", "patrol", "raid", "park", "idle" }
local TO_SOURCE = { buy = true, mine = true, salvage = true }

---How full an asset's hold is, 0 to 1 (nil: it has none).
local function fillOf(entity)
    local EconomyComponents = require("Modules.Economy.Components")
    local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
    local inventory = entity:get(EconomyComponents.Inventory)
    local capacity = inventory and inventory:getCapacity()
    if not capacity or capacity <= 0 then return nil end
    return math.min(1, InventoryManager:getMass(inventory) / capacity), InventoryManager:getMass(inventory), capacity
end

-- The fleet's work, made once a scan: each asset ship's job, its kind and hold.
local fleet = CommandMarks.perScan(function(view)
    local list, entryOf = {}, {}
    for _, e in ipairs(view.entries or {}) do
        if e.entity then entryOf[e.entity] = e end
    end
    for _, e in ipairs(CommandMarks.assets(view)) do
        if e.kind == "ship" then
            local job = SystemMarks.jobOf(e.entity)
            local kind = job and JOBS[job.kind] and job.kind or "idle"
            list[#list + 1] = { entry = e, job = job, kind = kind, fill = fillOf(e.entity) }
        end
    end
    local function endOf(id)
        local entity = SystemMarks.entityOf(id)
        return entity and (entryOf[entity] or SystemMarks.where(entity)) or nil
    end
    return { list = list, endOf = endOf }
end)

local function styleOf(kind)
    return JOBS[kind] or IDLE
end

return MapMode {
    name = "Logistics",
    legs = true,
    hint = "Your fleet's work: its routes, holds and earnings",
    system = Economy.system,
    link = Economy.link,
    legend = Economy.legend,
    matches = Economy.matches,
    info = Economy.info,
    body = function(_, entry, out)
        if CommandMarks.isAsset(entry) then
            out.r, out.g, out.b, out.a = A[1], A[2], A[3], 1.1
        elseif CommandMarks.isHostile(entry) then
            out.r, out.g, out.b, out.a = HOSTILE[1], HOSTILE[2], HOSTILE[3], 1.1
        elseif entry.kind == "station" then
            out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], 0.8
        elseif entry.kind == "ship" then
            out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], out.a * 0.3
        else
            out.a = out.a * 0.55
        end
    end,
    bodyMatches = function(_, entry, key, view)
        if not view then return false end
        for _, f in ipairs(fleet(view).list) do
            if f.entry == entry then return f.kind == key end
        end
        return false
    end,
    zones = function(view, add)
        local f = fleet(view)
        local ringed = {}
        for _, w in ipairs(f.list) do
            local c = styleOf(w.kind)
            add({ at = w.entry, px = 13, color = { c[1], c[2], c[3], 0.35 + 0.6 * (w.fill or 0) }, width = 1.2 + 1.6 * (w.fill or 0), key = w.kind })
            -- The stations the fleet works with.
            for _, id in ipairs(w.job and { w.job.source, w.job.destination } or {}) do
                local at = not ringed[id] and f.endOf(id)
                if at then
                    ringed[id] = true
                    add({ at = at, px = 20, color = { c[1], c[2], c[3], 0.55 }, width = 1.2, dash = 5, flow = 6, key = w.kind })
                end
            end
        end
    end,
    lanes = function(view, add)
        local f = fleet(view)
        for _, w in ipairs(f.list) do
            local job = w.job
            if job and w.kind ~= "patrol" and w.kind ~= "park" then
                local c = styleOf(w.kind)
                local toSource = TO_SOURCE[job.stage] == true
                local target = f.endOf(toSource and job.source or job.destination)
                if target then
                    add({ from = w.entry, to = target, color = { c[1], c[2], c[3], 0.85 }, width = 1.7, dash = 18, flow = 32, key = w.kind })
                    local after = toSource and f.endOf(job.destination)
                    if after then
                        add({ from = target, to = after, color = { c[1], c[2], c[3], 0.3 }, width = 1.1, dash = 10, flow = 14, key = w.kind })
                    end
                end
            end
        end
    end,
    systemLegend = function(view)
        local counts = {}
        for _, w in ipairs(fleet(view).list) do counts[w.kind] = (counts[w.kind] or 0) + 1 end
        local list = {}
        for _, kind in ipairs(ORDER) do
            local c = styleOf(kind)
            if counts[kind] then list[#list + 1] = { c[1], c[2], c[3], c[4], key = kind, count = counts[kind] } end
        end
        if #list == 0 then list[1] = { A[1], A[2], A[3], "No fleet in the system" } end
        return list
    end,
    bodyInfo = function(view, entry)
        for _, w in ipairs(fleet(view).list) do
            if w.entry == entry then
                local c = styleOf(w.kind)
                local lines = { { "Job", c[4], color = { c[1], c[2], c[3] } } }
                local job = w.job
                if job and job.itemId and job.quantity then
                    lines[#lines + 1] = { "Goods", string.format("%s × %d", SystemMarks.itemName(job.itemId), job.quantity or 0) }
                end
                if job and job.buyPrice and job.sellPrice then
                    lines[#lines + 1] = { "Margin", string.format("%d → %d cr", job.buyPrice, job.sellPrice) }
                end
                local fill, mass, capacity = fillOf(entry.entity)
                if fill then lines[#lines + 1] = { "Hold", string.format("%d %% · %s / %s t", math.floor(fill * 100 + 0.5), SystemMarks.units(mass), SystemMarks.units(capacity)) } end
                local row = CommandMarks.rowOf(entry)
                if row and row.earned then lines[#lines + 1] = { "Earned", string.format("%d cr", math.floor(row.earned + 0.5)) } end
                return lines
            end
        end
        return nil
    end,
}
