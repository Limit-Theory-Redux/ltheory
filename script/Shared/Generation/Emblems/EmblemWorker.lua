-- Worker script of the emblems (`Emblems`): draws every faction's recipe in the order they were founded, so that each
-- is unlike those before it (`EmblemRecipe`), keeps them, and makes the pictures asked for.
-- A task is { facts, fresh } (more factions; `fresh`: forget the others) or { draw, lord, path } (faction ids and the
-- file its pictures go to: RGBA8, one size after the other, as `Emblems.SIZES`).
-- Design: doc/script/emblems.md
-- The game's own paths first: a LUA_PATH set for another LuaJIT must not shadow its modules.
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;./script/?/__init__.lua;'
    .. './script/?.ext.lua;./script/?.ffi.lua;' .. package.path

require('Init')

-- The globals the rules read, loaded as the main state's start (`Main.lua`) loads them.
dofile('./script/Config/App.lua')
for _, fname in ipairs(io.listdirex(Config.paths.enums)) do dofile(Config.paths.enums .. fname) end

local WorkerFunction = require("Core.Util.WorkerFunction")
local Layers = require("Shared.Generation.Emblems.EmblemLayers")
local Raster = require("Shared.Generation.Emblems.EmblemRaster")
local Recipes = require("Shared.Generation.Emblems.EmblemRecipe")
local SIZES = require("Shared.Generation.Emblems.EmblemSizes")
local rules = require("Config.Gen.Rulesets.Factions.StandardEmblems")

---@type table<integer, EmblemRecipe>
local recipes = {}
---@type EmblemLook[]
local looks = {}

---An emblem's pixels at one size, RGBA8. The empty ones beside it have its colour: a sampler that takes in a few of
---them would else darken its edge.
---@param layers EmblemLayer[]
---@param size integer
---@return string
local function pixels(layers, size)
    local out = ffi.new("uint8_t[?]", size * size * 4)
    Raster.draw(layers, size, function(x, y, r, g, b, a)
        local at = (y * size + x) * 4
        out[at], out[at + 1], out[at + 2], out[at + 3] = r, g, b, a
    end)
    for y = 0, size - 1 do
        for x = 0, size - 1 do
            local at = (y * size + x) * 4
            if out[at + 3] == 0 then
                local best = 0
                for v = math.max(0, y - 1), math.min(size - 1, y + 1) do
                    for u = math.max(0, x - 1), math.min(size - 1, x + 1) do
                        local from = (v * size + u) * 4
                        if out[from + 3] > best then
                            best = out[from + 3]
                            out[at], out[at + 1], out[at + 2] = out[from], out[from + 1], out[from + 2]
                        end
                    end
                end
            end
        end
    end
    return ffi.string(out, size * size * 4)
end

---@param task { facts: EmblemFacts[], fresh: boolean } | { draw: integer, lord: integer|nil, path: string }
---@return { lost: boolean|nil } lost: this state doesn't know the faction (its scripts were loaded again)
Run = WorkerFunction.Create(function(task)
    if task.facts then
        if task.fresh then recipes, looks = {}, {} end
        for _, facts in ipairs(task.facts) do
            recipes[facts.id] = Recipes.of(rules, facts, looks, facts.parent and recipes[facts.parent])
        end
        return {}
    end
    local recipe = recipes[task.draw]
    if not recipe then return { lost = true } end
    local file = assert(io.open(task.path, "wb"))
    for _, size in ipairs(SIZES) do
        file:write(pixels(Layers.of(recipe, size, task.lord and recipes[task.lord]), size))
    end
    file:close()
    -- LuaJIT's compiled code keeps the functions it was made from, and an emblem's shapes are all functions of its own.
    jit.flush()
    return {}
end)
