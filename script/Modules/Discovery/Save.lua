local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveTypes = require("Core.Save.SaveTypes")
local Discovery = require("Modules.Discovery.Components")
local Atlas = require("Modules.Discovery.Managers.Atlas")

-- What the Discovery module saves: its signals (entities, with what they hold), and what the player
-- knows (`Knowledge`): the mode, a record per known thing (an entity by reference, a field by
-- index, a galaxy system or a legend by id), the last system scan, whether the signals were placed,
-- where the game's first find lies, and the atlas (`Atlas`: each system's visits, scan, chart,
-- things by their atlas keys and examined signals). A save without this section loads with
-- discovery off; one without the atlas takes the live system's records into it as the game starts,
-- and counts the systems it arrived in as visited. Rules: doc/script/savegame.md

SaveSchema.component(Discovery.Signal, {
    version = 1,
    create = function() return Discovery.Signal({}) end,
    fields = {
        kind = "string", x = "number", y = "number", z = "number", radius = "number", strength = "number",
        endsAt = "number", year = "number", faction = "string", holds = SaveTypes.plainWith({ "pointsAt" }, { "item" }),
        examined = "boolean", sourceId = "entityId", key = "any", place = "number", legend = "number",
        site = SaveTypes.plainWith({}),
        lure = "boolean",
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
        if not Knowledge:enabled() then return { mode = Knowledge.mode, atlas = Atlas:data(recordData) } end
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
        local legends = {}
        for _, id in ipairs(sortedKeys(Knowledge:all("legend"))) do
            local data = recordData(Knowledge:all("legend")[id])
            data.id = id
            legends[#legends + 1] = data
        end
        return {
            legends = #legends > 0 and legends or nil,
            mode = Knowledge.mode, entities = entities, fields = fields, systems = systems, scan = Knowledge.scan,
            signalsPlaced = Knowledge.signalsPlaced, firstFind = Knowledge.firstFind, atlas = Atlas:data(recordData),
        }
    end,
    load = function(data, ctx)
        local Knowledge = require("Modules.Discovery.Managers.Knowledge")
        Knowledge:clear()
        Knowledge.mode = data.mode or "everything"
        Knowledge.loaded = true
        local function record(d)
            if type(d.level) ~= "number" then return nil end
            return {
                level = d.level, what = d.what or "thing", at = d.at or 0, how = d.how or "start", first = d.first,
                start = d.start, sold = d.sold, fuzz = d.fuzz,
            }
        end
        local function put(space, key, d)
            if key ~= nil then Knowledge.records[space][key] = record(d) end
        end
        for _, d in ipairs(data.entities or {}) do put("entity", d.ref ~= nil and ctx:idOf(d.ref) or nil, d) end
        for _, d in ipairs(data.fields or {}) do put("field", d.index, d) end
        for _, d in ipairs(data.systems or {}) do put("system", d.id, d) end
        for _, d in ipairs(data.legends or {}) do put("legend", d.id, d) end
        Knowledge.scan = data.scan
        Knowledge.signalsPlaced = data.signalsPlaced == true
        Knowledge.firstFind = data.firstFind
        -- The live system's records meet their atlas entries as the game starts (`Atlas:enter`).
        if data.atlas then
            Atlas:load(data.atlas, record)
        else
            Atlas:inferVisits(Knowledge.records.system)
        end
        Knowledge.version = Knowledge.version + 1
    end,
}

return true
