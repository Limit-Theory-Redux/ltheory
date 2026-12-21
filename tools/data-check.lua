--[[----------------------------------------------------------------------------
  data-check: load the game's data files and check them as a whole.

  The game reads res/data/items.toml, recipes.toml, modules.toml, ores.toml
  and loot.toml
  at start-up, and each loader stops on a mistake in a single entry (a
  misspelt field, an unknown item, a repeated id). This runs those same
  loaders without the game, then checks what no single entry can:

    * every module and every flyable hull can be made by some recipe;
    * every recipe input can be had: mined (ores.toml), or made by a recipe;
    * every ore in ores.toml is an item that something uses;
    * which ids are next free in each file.

  And it can write a file out as CSV, for a spreadsheet:

      luajit tools/data-check.lua                  check, and print a summary
      luajit tools/data-check.lua --csv items      items as CSV on stdout
      luajit tools/data-check.lua --csv recipes    one row per recipe, with
                                                   input cost, output value
                                                   and margin at base prices
      luajit tools/data-check.lua --csv modules

  Exit status 1 when a check fails, so it can run in CI.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]data%-check%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, loadGameConfig = true })

---@type string[]
local args = { ... }
---@type string|nil
local csv
for i = 1, #args do
    if args[i] == "--csv" then csv = args[i + 1] end
    if args[i] == "-h" or args[i] == "--help" then
        print("usage: luajit tools/data-check.lua [--csv items|recipes|modules]")
        os.exit(0)
    end
end

local ok, reg = pcall(require, "Shared.Definitions")
if not ok then
    io.stderr:write(tostring(reg) .. "\n")
    os.exit(1)
end
local OreData = require("Shared.Data.OreData")
local LootData = require("Shared.Data.LootData")
local okLoot, lootErr = pcall(LootData.roles)
if not okLoot then
    io.stderr:write(tostring(lootErr) .. "\n")
    os.exit(1)
end
local PolityDoctrines = require("Modules.NPC.PolityDoctrines")
local okDoctrines, doctrines = pcall(PolityDoctrines.all)
if not okDoctrines then
    io.stderr:write(tostring(doctrines) .. "\n")
    os.exit(1)
end
local CommsData = require("Shared.Data.CommsData")
local okComms, commsErr = pcall(CommsData.load)
if not okComms then
    io.stderr:write(tostring(commsErr) .. "\n")
    os.exit(1)
end
local Items, Productions, Fittings, Hulls = reg.Items, reg.Productions, reg.Fittings, reg.Hulls

--- Every item, by id.
---@return ItemDefinition[]
local function allItems()
    ---@type ItemDefinition[]
    local list = {}
    for id = 1, 10000 do
        local def = Items:getDefinition(id)
        if def then list[#list + 1] = def end
    end
    return list
end

---@param def ItemDefinition|nil
---@return number
local function price(def)
    return def and def.startEquilibriumPrice or 0
end

------------------------------------------------------------------------------
-- CSV
------------------------------------------------------------------------------

---@param v string|number|boolean|nil
---@return string
local function field(v)
    local s = tostring(v == nil and "" or v)
    if s:find('[,"\n]') then s = '"' .. s:gsub('"', '""') .. '"' end
    return s
end
---@param ... string|number|boolean|nil
local function row(...)
    ---@type string[]
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = field((select(i, ...))) end
    print(table.concat(parts, ","))
end

if csv == "items" then
    row("id", "name", "group", "mass", "price")
    for _, d in ipairs(allItems()) do row(d.id, d.displayName, d.group, d.mass, d.startEquilibriumPrice) end
    os.exit(0)
elseif csv == "recipes" then
    row("id", "name", "class", "duration", "inputs", "outputs", "input_cost", "output_value", "margin")
    for _, r in ipairs(Productions:getAll()) do
        ---@param entries { item: ItemDefinition, count: number }[]
        ---@return string, number
        local function list(entries)
            ---@type string[]
            local parts = {}
            local value = 0
            for _, e in ipairs(entries) do
                parts[#parts + 1] = e.item.displayName .. " x" .. e.count
                value = value + price(e.item) * e.count
            end
            return table.concat(parts, "; "), value
        end
        local ins, cost = list(r.inputs)
        local outs, value = list(r.outputs)
        row(r.id, r.displayName, r.class, r.duration, ins, outs, cost, value, value - cost)
    end
    os.exit(0)
elseif csv == "modules" then
    row("id", "name", "item", "slot", "size", "weapon", "add", "scale", "ability", "cooldown", "price")
    ---@param t table<string, number>|nil
    ---@return string
    local function kv(t)
        ---@type string[]
        local parts = {}
        for k, v in pairs(t or {}) do parts[#parts + 1] = k .. "=" .. v end
        table.sort(parts)
        return table.concat(parts, "; ")
    end
    for _, f in ipairs(Fittings:getAll()) do
        local item = Items:getDefinition(f.itemId)
        row(f.id, f.displayName, item and item.displayName or "", f.slot, f.sizeClass, f.weaponId,
            kv(f.effects and f.effects.add), kv(f.effects and f.effects.scale),
            f.ability and f.ability.key, f.ability and f.ability.cooldown, price(item))
    end
    os.exit(0)
elseif csv then
    io.stderr:write("--csv takes items, recipes or modules\n")
    os.exit(1)
end

------------------------------------------------------------------------------
-- Checks
------------------------------------------------------------------------------

---@type string[]
local problems = {}
---@param fmt string
---@param ... string|number|boolean|nil
local function problem(fmt, ...) problems[#problems + 1] = string.format(fmt, ...) end

---@type table<integer, string>
local made = {}
---@type table<integer, boolean>
local used = {}
for _, r in ipairs(Productions:getAll()) do
    for _, e in ipairs(r.outputs) do made[e.item.id] = made[e.item.id] or r.displayName end
    for _, e in ipairs(r.inputs) do used[e.item.id] = true end
end
---@type table<integer, boolean>
local mined = {}
---@param list OreEntry[]
local function addOres(list)
    for _, e in ipairs(list) do mined[e.id] = true end
end
addOres(OreData.fallback())
for _, key in ipairs(OreData.keys()) do addOres(OreData.composition(key)) end
-- Wrecks are a source too (res/data/loot.toml)
---@type table<integer, boolean>
local salvaged = {}
for _, role in ipairs(LootData.roles()) do
    for _, drop in ipairs(LootData.drops(role) or {}) do salvaged[drop.id] = true end
end
-- Gas clouds & radiation anomalies are harvestable sources too (res/data/zones.toml)
---@type table<integer, boolean>
local harvested = {}
local okZones, zones = pcall(require("Shared.Data.Toml").load, "zones.toml")
if okZones and type(zones) == "table" then
    ---@param group { types?: table<integer, table<string, string>> }|nil
    local function addZoneGroup(group)
        for _, entry in ipairs((group and group.types) or {}) do
            for _, fieldName in ipairs({ "item", "secondary" }) do
                local itemName = entry[fieldName]
                local def = itemName and Items:getByName(itemName)
                if def then harvested[def.id] = true end
            end
        end
    end
    addZoneGroup(zones.gas --[[@as { types?: table<integer, table<string, string>> }|nil]])
    addZoneGroup(zones.radiation --[[@as { types?: table<integer, table<string, string>> }|nil]])
end

for _, f in ipairs(Fittings:getAll()) do
    -- (a bounty prize is won, a black-market fitting bought from a fence,
    -- faction gear awarded: not made)
    if not made[f.itemId] and not f.prize and not f.blackMarket and not f.line and not f.pattern then
        problem("module %d (%s): no recipe makes %s", f.id, f.displayName, Items:getDefinition(f.itemId).displayName)
    end
end
for _, h in ipairs(Hulls:getAll()) do
    if not made[h.itemId] then
        problem("hull %s: no recipe makes %s", h.displayName, Items:getDefinition(h.itemId).displayName)
    end
end
-- Every recipe must earn positive net credits at equilibrium prices after
-- the station's cut (factory.rentShare, factory.rentMinFee).
local factoryCfg = Config.game.factory
local defaultPrice = Config.game.trade.defaultPrice
for _, r in ipairs(Productions:getAll()) do
    local inValue, outValue = 0, 0
    for _, e in ipairs(r.inputs) do
        inValue = inValue + (e.item.startEquilibriumPrice or defaultPrice) * e.count
    end
    for _, e in ipairs(r.outputs) do
        outValue = outValue + (e.item.startEquilibriumPrice or defaultPrice) * e.count
    end
    local fee = math.max(factoryCfg.rentMinFee, math.ceil(outValue * factoryCfg.rentShare))
    local net = outValue - inValue - fee
    if net <= 0 then
        problem("recipe %d (%s): non-positive equilibrium margin (%d out - %d in - %d fee = %d)",
            r.id, r.displayName, outValue, inValue, fee, net)
    end
end
---@type string[]
local warnings = {}
for _, r in ipairs(Productions:getAll()) do
    for _, e in ipairs(r.inputs) do
        if not made[e.item.id] and not mined[e.item.id] and not salvaged[e.item.id] and not harvested[e.item.id] then
            warnings[#warnings + 1] = string.format("recipe %d (%s) needs %s, which nothing makes, mines, harvests or salvages (imports only)",
                r.id, r.displayName, e.item.displayName)
        end
    end
end
for id in pairs(mined) do
    if not used[id] and not made[id] then
        warnings[#warnings + 1] = string.format("the ore %s is mined but no recipe uses it (sold only)",
            Items:getDefinition(id).displayName)
    end
end
table.sort(warnings)

---@param ids integer[]
---@return integer
local function nextId(ids)
    local max = 0
    for _, id in ipairs(ids) do max = math.max(max, id) end
    return max + 1
end
---@type integer[], integer[], integer[]
local itemIds, recipeIds, moduleIds = {}, {}, {}
for _, d in ipairs(allItems()) do itemIds[#itemIds + 1] = d.id end
for _, r in ipairs(Productions:getAll()) do recipeIds[#recipeIds + 1] = r.id end
for _, f in ipairs(Fittings:getAll()) do moduleIds[#moduleIds + 1] = f.id end

-- What the wrecks give: salvage should be something a recipe turns back
-- into materials, or it is only ever sold
for _, role in ipairs(LootData.roles()) do
    for _, drop in ipairs(LootData.drops(role) or {}) do
        local def = Items:getDefinition(drop.id)
        if def and def.group == "Waste" and not used[drop.id] and def.id ~= 47 then
            warnings[#warnings + 1] = string.format("loot for %s drops %s, which no recipe recycles",
                role, def.displayName)
        end
    end
end
table.sort(warnings)

print(string.format("items %d (next id %d), recipes %d (next id %d), modules %d (next id %d), ore compositions %d, loot tables %d, polity doctrines %d/%d/%d",
    #itemIds, nextId(itemIds), #recipeIds, nextId(recipeIds), #moduleIds, nextId(moduleIds), #OreData.keys(),
    #LootData.roles(), #doctrines.realms, #doctrines.clans, #doctrines.guilds))
for _, w in ipairs(warnings) do print("note: " .. w) end
for _, p in ipairs(problems) do print("PROBLEM: " .. p) end
if #problems > 0 then os.exit(1) end
print("OK")
