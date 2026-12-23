---@alias MarketNewsSave { items: MarketNewsItem[] }

--- What has moved the markets lately, and where: price events starting and
--- ending (MarketEvents), relief appeals (Relief), ships lost and the parts
--- their stations now want (Attrition), systems changing hands (Polities).
--- Each item goes to the message log (no banner: nothing to act on at once)
--- and is kept for the Sector tab's news feed, newest first.
---@class (exact) MarketNews
---@field items MarketNewsItem[]
local MarketNews = {
    ---@type MarketNewsItem[] oldest first
    items = {},
}

---@class (exact) MarketNewsItem
---@field at number the game clock
---@field systemId integer|nil where (nil: anywhere)
---@field text string
---@field color number[]

local KEEP = 80

function MarketNews:reset()
    self.items = {}
end

--- Post an item onto the feed, and into the log unless `feedOnly` (news
--- that already has its own place, such as relief appeals in the Relief tab).
---@param game Meridian|nil
---@param systemId integer|nil
---@param text string
---@param color number[]|nil
---@param feedOnly boolean|nil
function MarketNews:post(game, systemId, text, color, feedOnly)
    color = color or { 0.75, 0.82, 0.9 }
    self.items[#self.items + 1] = { at = game and game.simTime or 0, systemId = systemId, text = text, color = color }
    while #self.items > KEEP do table.remove(self.items, 1) end
    if game and not feedOnly then game:logMessage(text, color) end
end

--- The items within `range` jumps of a system, newest first.
---@param galaxy Galaxy
---@param fromId integer
---@param range integer
---@return {item: MarketNewsItem, jumps: integer|nil}[]
function MarketNews:near(galaxy, fromId, range)
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    ---@type {item: MarketNewsItem, jumps: integer|nil}[]
    local out = {}
    ---@type table<integer, integer|false>
    local jumpsTo = {}
    for i = #self.items, 1, -1 do
        local it = self.items[i]
        local j = nil
        local sysId = it.systemId
        if sysId then
            if jumpsTo[sysId] == nil then
                jumpsTo[sysId] = BountyBoard.jumpsBetween(galaxy, fromId, sysId) or false
            end
            j = jumpsTo[sysId] or nil
        end
        if not it.systemId or (j and j <= range) then out[#out + 1] = { item = it, jumps = j } end
    end
    return out
end

---@return MarketNewsSave
function MarketNews:snapshot()
    ---@type MarketNewsItem[]
    local out = {}
    for _, it in ipairs(self.items) do
        out[#out + 1] = { at = it.at, systemId = it.systemId, text = it.text, color = it.color }
    end
    return { items = out }
end

---@param state MarketNewsSave|nil
function MarketNews:restore(state)
    self:reset()
    for _, it in ipairs(state and state.items or {}) do
        if type(it.text) == "string" then
            local sid = tonumber(it.systemId)
            self.items[#self.items + 1] = { at = tonumber(it.at) or 0, systemId = sid and math.floor(sid) or nil,
                text = it.text, color = type(it.color) == "table" and it.color or { 0.75, 0.82, 0.9 } }
        end
    end
end

return MarketNews
