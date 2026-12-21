-- The running game's rules: what a scenario changes about how the whole game
-- runs (Config/Scenarios: `rules`), for the game's length, jumps included.
-- Meridian sets them when a game starts; without a scenario's rules, the
-- game runs as Config.game has it.

---@class GameRules
---@field systemCount { min: integer, max: integer }|nil
---@field pirateScale number
local GameRules = {
    systemCount = nil,
    pirateScale = 1.0,
}

---Take on a scenario's rules (nil: the defaults).
---@param rules ScenarioRules|nil
function GameRules:set(rules)
    rules = rules or {}
    self.systemCount = rules.systemCount
    self.pirateScale = rules.pirateScale or 1.0
end

---The galaxy's settings: Config.game.galaxy with the game's own size.
---@return GalaxyGenConfig
function GameRules:galaxyConfig()
    local cfg = Config.game.galaxy
    if not self.systemCount then return cfg end
    ---@type table<string, TableVal>
    local copy = {}
    for k, v in pairs(cfg --[[@as table<string, TableVal>]]) do copy[k] = v end
    copy.systemCount = self.systemCount
    return copy --[[@as GalaxyGenConfig]]
end

---How many ships of a role a system wants: `count` (its hostility level's),
---scaled for the pirate roles.
---@param role string an NPC role (Config.game.npc.roles)
---@param count integer
---@return integer
function GameRules:npcCount(role, count)
    if self.pirateScale ~= 1.0 and role:sub(1, 6) == "pirate" then
        return math.floor(count * self.pirateScale + 0.5)
    end
    return count
end

return GameRules
