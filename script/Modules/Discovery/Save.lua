local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveTypes = require("Core.Save.SaveTypes")
local Discovery = require("Modules.Discovery.Components")

-- What the Discovery module saves: its signals (entities, with what they hold), and what the player
-- knows (`Knowledge`): the mode, a record per known thing (an entity by reference, a field by index,
-- a galaxy system by id), the last system scan and whether the signals were placed. A save without
-- this section loads with discovery off. Rules: doc/script/savegame.md

SaveSchema.component(Discovery.Signal, {
    version = 1,
    create = function() return Discovery.Signal({}) end,
    fields = {
        kind = "string", x = "number", y = "number", z = "number", radius = "number", strength = "number",
        endsAt = "number", year = "number", faction = "string", holds = SaveTypes.plainWith({ "pointsAt" }, { "item" }),
        examined = "boolean", sourceId = "entityId",
    },
})

local function recordData(r)
    return { level = r.level, what = r.what, at = r.at, how = r.how, first = r.first, start = r.start, sold = r.sold,
        fuzz = r.fuzz }
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    return keys
end

SaveGame.section {
    id = "discovery",
    version = 1,
    optional = true,
    save = function(ctx)
        local Knowledge = require("Modules.Discovery.Managers.Knowledge")
        if not Knowledge:enabled() then return { mode = Knowledge.mode } end
        local entities, fields, systems = {}, {}, {}
        -- Sorted, so the same knowledge saves the same bytes.
        for _, id in ipairs(sortedKeys(Knowledge:all("entity"))) do
            -- A thing the save does not keep (a storm) is not a dangling reference: its record goes.
            local ref = ctx.indexOf[id] or ctx.keyOf[id]
            if ref ~= nil then
                local data = recordData(Knowledge:all("entity")[id])
                data.ref = ref
                entities[#entities + 1] = data
            end
        end
        for _, index in ipairs(sortedKeys(Knowledge:all("field"))) do
            local data = recordData(Knowledge:all("field")[index])
            data.index = index
            fields[#fields + 1] = data
        end
        for _, id in ipairs(sortedKeys(Knowledge:all("system"))) do
            local data = recordData(Knowledge:all("system")[id])
            data.id = id
            systems[#systems + 1] = data
        end
        return {
            mode = Knowledge.mode, entities = entities, fields = fields, systems = systems, scan = Knowledge.scan,
            signalsPlaced = Knowledge.signalsPlaced,
        }
    end,
    load = function(data, ctx)
        local Knowledge = require("Modules.Discovery.Managers.Knowledge")
        Knowledge:clear()
        Knowledge.mode = data.mode or "everything"
        Knowledge.loaded = true
        local function put(space, key, d)
            if key == nil or type(d.level) ~= "number" then return end
            Knowledge.records[space][key] = {
                level = d.level, what = d.what or "thing", at = d.at or 0, how = d.how or "start", first = d.first,
                start = d.start, sold = d.sold, fuzz = d.fuzz,
            }
        end
        for _, d in ipairs(data.entities or {}) do put("entity", d.ref ~= nil and ctx:idOf(d.ref) or nil, d) end
        for _, d in ipairs(data.fields or {}) do put("field", d.index, d) end
        for _, d in ipairs(data.systems or {}) do put("system", d.id, d) end
        Knowledge.scan = data.scan
        Knowledge.signalsPlaced = data.signalsPlaced == true
        Knowledge.version = Knowledge.version + 1
    end,
}

return true
