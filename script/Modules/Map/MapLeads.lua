local Atlas = require("Modules.Discovery.Managers.Atlas")
local Legends = require("Shared.History.Legends")

-- What the player was told of the past in other systems (`Atlas:leadsOf`), as the map's History mode shows
-- it. Design: doc/script/map.md

---@class MapLeads
local MapLeads = {}

---@param data MapData
---@param id integer A system
---@return boolean
function MapLeads.at(data, id)
    return data.model ~= nil and Atlas:leadsOf(id) ~= nil
end

---The places told of in a system, by name, in the order of their legends.
---@param data MapData
---@param id integer
---@return string[]
function MapLeads.titles(data, id)
    local ids, out = {}, {}
    for legend in pairs(data.model and Atlas:leadsOf(id) or {}) do ids[#ids + 1] = legend end
    table.sort(ids)
    for _, legend in ipairs(ids) do
        local l = data.model.legends and data.model.legends[legend]
        if l then out[#out + 1] = Legends.title(l) end
    end
    return out
end

---Whether a trail told in system `from` leads to system `to`.
local function leads(from, to)
    for _, told in pairs(Atlas:leadsOf(to) or {}) do
        if told == from then return true end
    end
    return false
end

---Whether a trail runs along a link: from the system it was told in to the one it leads to.
---@param data MapData
---@param index integer Into `graph.links`
---@return boolean
function MapLeads.along(data, index)
    local link = data.graph.links[index]
    return data.model ~= nil and (leads(link.a, link.b) or leads(link.b, link.a))
end

return MapLeads
