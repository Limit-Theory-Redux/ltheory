local SaveGame = require("Core.Save.SaveGame")
local SaveArchetypes = require("Core.Save.SaveArchetypes")
local SavedBody = require("Shared.Helpers.SavedBody")
local ConstructComponents = require("Modules.Constructs.Components")
local ShipData = ConstructComponents.ShipData

-- The game's own part of a save, and where saves are kept:
--   * the "game" section: what the world is generated from (seed, scenario, New Game's settings)
--     and where the game stands (play time), read before the world is rebuilt;
--   * the "galaxy" section: the galaxy as generated (`GalaxyGraph:toData`), so a save keeps its
--     galaxy whatever later generators would make of the seed;
--   * the player's ship archetype ("player.ship");
--   * the save slots on disk: named saves, the quicksave and the rotating autosaves.
--
-- The game (`LimitTheoryRedux`) calls `capture`/`restore` around `SaveGame`. Design:
-- doc/script/savegame.md

local GameSave = {
    -- The game the sections describe while it runs (set by `attach`).
    game = nil,
    AUTOSAVES = 3,
}

---@param game table The running game state (LimitTheoryRedux)
function GameSave.attach(game)
    GameSave.game = game
end

---A seed as text, every digit of it: a 64-bit seed is a uint64 cdata, which no Lua number holds
---exactly; a number is written whole (`tostring` would round one of 15 digits or more).
---@param seed number|ffi.cdata*
---@return string
function GameSave.seedText(seed)
    if rawtype(seed) == "number" then return string.format("%.0f", seed) end
    local s = tostring(seed)
    return (s:gsub("U?LL$", ""))
end

---A seed back from its text: a Lua number when it is exact as one, else a uint64 cdata.
---@param text string
---@return number|ffi.cdata*
function GameSave.parseSeed(text)
    local n = tonumber(text)
    if n and n < 2 ^ 53 then return n end
    local v = ffi.new("uint64_t", 0)
    for d in text:gmatch("%d") do v = v * 10 + tonumber(d) end
    return v
end

SaveGame.section {
    id = "game",
    version = 1,
    order = -1000,
    save = function()
        local game = GameSave.game
        if not game or not game.scenario then return nil end
        return {
            scenario = game.scenario.id,
            seed = GameSave.seedText(game.seed),
            gen = GameState.gen,
            galaxySystem = game.galaxySystem,
            playTime = (game.playTime or 0),
        }
    end,
    -- Read by the game before it rebuilds the world (`LimitTheoryRedux:loadGame`).
    load = function(data)
        local game = GameSave.game
        if game then game.playTime = data.playTime or 0 end
    end,
}

SaveGame.section {
    id = "galaxy",
    version = 1,
    order = -1000,
    save = function()
        local game = GameSave.game
        return game and game.galaxy and game.galaxy:toData() or nil
    end,
    -- Read by the game before it rebuilds the world.
    load = function() end,
}

SaveGame.rng("game", function() return GameSave.game and GameSave.game.rng end)

-- The player's ship as New Game makes it (`LimitTheoryRedux:createPlayerShip`), flown or, after the
-- player took another of theirs (`PlayerShipSwap`), a fleet ship (`parked`). A ship the player took
-- over from the spawner is that ship's archetype instead.
SaveArchetypes.define("player.ship", {
    version = 1,
    save = function(entity)
        local parked = require("Modules.Player.Managers.PlayerShipSwap"):parkedRecipe(entity)
        if parked then return parked end
        local data = entity:get(ShipData)
        local game = GameSave.game
        return {
            seed = game and game.playerShipHandle and game.playerShipHandle.seed,
            shipType = data and data:getShipType() or Enums.ShipType.Fighter,
            hullIdx = game and game.playerShipHull or 1,
            styled = game and game.playerShipStyled ~= false,
            body = SavedBody.capture(entity),
        }
    end,
    build = function(recipe)
        local game = assert(GameSave.game, "no game to build the player's ship in")
        local generation = nil
        if recipe.styled then
            local HullStyles = require("Shared.Definitions.HullStyleDefs")
            generation = HullStyles.generationOf(HullStyles.forFactionType(nil), "Fighter")
        end
        if recipe.parked then
            return require("Modules.Player.Managers.PlayerShipSwap"):buildParked(game, recipe, generation)
        end
        game:createPlayerShip(SavedBody.position(recipe.body), recipe.shipType, recipe.hullIdx, recipe.seed, generation)
        SavedBody.apply(game.playerShip, recipe.body)
        return game.playerShip
    end,
    finish = function(ship, recipe)
        if GameSave.game then GameSave.game:strengthenPlayerHull(ship) end
        if recipe.parked then require("Modules.Player.Managers.PlayerShipSwap"):finishParked(ship, recipe) end
    end,
})

-- Slots ------------------------------------------------------------------------------------------

---The folder saves are kept in.
---@return string
function GameSave.dir()
    return Config.paths.files .. "saves/"
end

---@param slot string A slot name: letters, digits, '-' and '_'
---@return string
function GameSave.path(slot)
    return GameSave.dir() .. slot .. SaveGame.EXTENSION
end

---@class SaveSlotInfo
---@field slot string
---@field path string
---@field name string
---@field created number Unix milliseconds
---@field info table
---@field error string|nil Why it can't be read

---The saves on disk, newest first: each one's header and info only (a save is not read whole to
---be listed).
---@return SaveSlotInfo[]
function GameSave.list()
    local SaveFile = require("SaveFile")
    local out = {}
    local dir = GameSave.dir()
    if lfs.attributes(dir, "mode") ~= "directory" then return out end
    for file in lfs.dir(dir) do
        local slot = file:match("^(.*)%" .. SaveGame.EXTENSION .. "$")
        if slot then
            local head, err = SaveFile.readHead(dir .. file)
            local info = head and head.info or {}
            out[#out + 1] = { slot = slot, path = dir .. file, name = info.name or slot, created = head and head.created or 0,
                info = info, error = err }
        end
    end
    table.sort(out, function(a, b)
        if a.created ~= b.created then return a.created > b.created end
        return a.slot < b.slot
    end)
    return out
end

---Deletes a save's file (one of `GameSave.list`'s, readable or not).
---@param save SaveSlotInfo
---@return boolean ok
---@return string|nil err Why it could not be deleted
function GameSave.delete(save)
    local ok, err = os.remove(save.path)
    if not ok then return false, tostring(err) end
    return true
end

---A save's line in a list: its name, when it was made, and where.
---@param save SaveSlotInfo
---@return string
function GameSave.describe(save)
    if save.error then return save.slot .. " (unreadable)" end
    local when = save.created > 0 and os.date("%Y-%m-%d %H:%M", math.floor(save.created / 1000)) or "?"
    local where = save.info.system and ("  " .. save.info.system) or ""
    return string.format("%s  %s%s", save.name, when, where)
end

---The slot the next autosave goes to: the oldest of the rotating ones.
---@return string
function GameSave.nextAutosave()
    local oldest, oldestTime = "autosave-1", math.huge
    local SaveFile = require("SaveFile")
    for i = 1, GameSave.AUTOSAVES do
        local slot = "autosave-" .. i
        local head = SaveFile.readHead(GameSave.path(slot))
        if not head then return slot end
        if head.created < oldestTime then oldest, oldestTime = slot, head.created end
    end
    return oldest
end

---A new slot name for a save made from the menu: the date and time.
---@return string
function GameSave.newSlot()
    return "save-" .. os.date("%Y%m%d-%H%M%S")
end

return GameSave
