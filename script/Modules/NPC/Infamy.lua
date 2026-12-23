local Ladder = require("Modules.NPC.Ladder")

--- The player's name among the pirates (Config.game.infamy, a Ladder):
--- earned by crimes (every heat a crime raises, Wanted:crime), by fencing
--- stolen goods, by smuggling and by jobs done for the hideouts. It never
--- fades: it is a career. Its ranks make the player a terror
--- (`terrorFrom`: Influence.terrorizes, and the realms' bounty hunters),
--- open the Black Flag (`blackFlag`: PlayerFaction:found with the pirate
--- path) and, once flown, the pirate ways of taking a system.
---@class (exact) Infamy: Ladder
local Infamy = setmetatable({ points = 0, key = "infamy", config = function() return Config.game.infamy end }, Ladder)

--- A crime of `heat` heat (Wanted:crime).
---@param heat number
function Infamy:crime(heat)
    self:add(heat * self:cfg().perHeat)
end

--- Goods sold to a fence for `credits`.
---@param credits number
function Infamy:fenced(credits)
    self:add(credits / 1000 * self:cfg().per1kFenced)
end

--- A job done for the pirates (a smuggling run, a hideout's contract).
function Infamy:job()
    self:add(self:cfg().job)
end

---@param level integer
---@return string
function Infamy:perkTextAt(level)
    local c = self:cfg()
    if level < c.terrorFrom then return "hideouts barely know you" end
    local text = "terror: sways systems · realms hunt you"
    if level >= c.blackFlag then text = text .. " · Black Flag unlocked" end
    return text
end

---@return string
function Infamy:perkText()
    return self:perkTextAt(self:level())
end

return Infamy
