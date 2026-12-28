local NewsFacts = require("Modules.News.Managers.NewsFacts")
local Words = require("Shared.News.Words")
local Economy = require("Modules.Economy.Components")
local FarAssets = require("Modules.Player.Managers.FarAssets")
local GalaxyRoute = require("Modules.Travel.Managers.GalaxyRoute")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/news.md ("The page")

---What a story has to do with the player, as facts: whose it was, who of theirs is there, what they carry. It never
---promises anything.
---@class NewsForYou
local NewsForYou = {}

-- At most so many sentences.
local MOST = 2

---The player's ships (without the one they fly) and stations in a system.
---@param system integer
---@param here integer
---@return integer ships, integer stations
local function thingsIn(system, here)
    local ships, stations = 0, 0
    if system == here then
        for _, row in ipairs(PlayerAssets:list()) do
            if row.kind == "ship" then ships = ships + 1 elseif row.kind == "station" then stations = stations + 1 end
        end
    else
        for _, record in ipairs(FarAssets.bySystem[system] or {}) do
            ships, stations = ships + record.ships - (record.lost or 0), stations + record.stations
        end
    end
    return ships, stations
end

---"Three of your ships", "One of your stations".
local function someOf(n, what) return string.format("%s of your %s", Words.cap(Words.num(n)), what) end

---Whether the ship the player flies carries a good, by what the story calls it.
---@param good string
---@return boolean
local function carries(good)
    local ship = PlayerManager:getShip()
    local inventory = ship and ship:get(Economy.Inventory)
    for item in pairs(inventory and inventory:getInventory() or {}) do
        if NewsFacts.good(item) == good then return true end
    end
    return false
end

---Whether the player's journey still leads to or through a system.
---@param system integer
---@return "to"|"through"|nil
local function onCourse(system)
    local path = GalaxyRoute.path
    for i = GalaxyRoute.at + 1, path and #path or 0 do
        if path[i] == system then return i == #path and "to" or "through" end
    end
    return nil
end

---@param item NewsItem
---@param here integer The system the player is in
---@return string|nil
function NewsForYou.line(item, here)
    local says, sheet = {}, item.sheet
    if item.mine then
        if sheet.event == "shipLost" or sheet.event == "robbery" and not sheet.station then
            says[1] = "That was your ship."
        elseif sheet.event == "deed" or sheet.event == "goodDeed" then
            says[1] = "That was you."
        elseif sheet.station then
            says[1] = sheet.station .. " is yours."
        end
    end
    if sheet.event == "shortage" and carries(sheet.good) then
        says[#says + 1] = "You have " .. sheet.good .. " on board."
    end
    if item.place then
        local ships, stations = thingsIn(item.place, here)
        if ships > 0 then
            says[#says + 1] = string.format("%s %s in this system.", someOf(ships, "ships"), ships == 1 and "is" or "are")
        elseif stations > 0 and not item.mine then
            says[#says + 1] = string.format("%s %s in this system.", someOf(stations, "stations"),
                stations == 1 and "is" or "are")
        end
        local course = onCourse(item.place)
        if course then says[#says + 1] = course == "to" and "You are on your way there." or "Your course leads through it." end
    end
    return says[1] and table.concat(says, " ", 1, math.min(MOST, #says)) or nil
end

return NewsForYou
