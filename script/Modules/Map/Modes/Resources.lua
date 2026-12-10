local MapMode = require("Modules.Map.MapMode")

-- What the systems are rich in (the galaxy's resource fields): each system in its richest resource's
-- colour, as large and bright as it is rich.

local KINDS = {
    { "Metals", 0.78, 0.84, 0.95 },
    { "Silicates", 0.92, 0.68, 0.4 },
    { "Ices", 0.45, 0.85, 1.0 },
    { "Gases", 0.55, 1.0, 0.6 },
    { "Rare", 1.0, 0.42, 0.95 },
}

---The richest resource of a system: its entry in KINDS and how rich, or nil.
local function richest(s)
    local best, amount = nil, 0
    for _, k in ipairs(KINDS) do
        local v = s.resources and s.resources[k[1]] or 0
        if v > amount then best, amount = k, v end
    end
    return best, amount
end

local mode = MapMode {
    name = "Resources",
    hint = "Each system's richest resource, by how rich",
    system = function(data, id, out)
        local k, amount = richest(data.graph.systems[id])
        if not k then
            out.r, out.g, out.b, out.a, out.size = 0.35, 0.4, 0.5, 0.35, 0.7
            return
        end
        out.r, out.g, out.b = k[2], k[3], k[4]
        out.a = 0.35 + 0.8 * amount
        out.size = 0.7 + 0.8 * amount
        out.haze = amount * amount * 0.9
    end,
    link = function(_, _, out)
        out.r, out.g, out.b, out.a = 0.35, 0.45, 0.6, 0.2
    end,
    body = function(data, entry, out)
        if entry.kind == "belt" then
            out.a = 1.1
        elseif entry.kind ~= "star" and entry.kind ~= "planet" then
            out.a = out.a * 0.45
        end
    end,
    legend = function()
        local list = {}
        for _, k in ipairs(KINDS) do list[#list + 1] = { k[2], k[3], k[4], k[1], key = k[1] } end
        return list
    end,
    matches = function(data, id, key)
        local k = richest(data.graph.systems[id])
        return k ~= nil and k[1] == key
    end,
    info = function(data, id)
        local s = data.graph.systems[id]
        local lines = {}
        for _, k in ipairs(KINDS) do
            local v = s.resources and s.resources[k[1]] or 0
            lines[#lines + 1] = { k[1], string.format("%d %%", math.floor(v * 100 + 0.5)), color = { k[2], k[3], k[4] } }
        end
        return lines
    end,
}

-- The kinds of richness, in order, with their colours: { name, r, g, b }.
mode.kinds = KINDS

return mode
