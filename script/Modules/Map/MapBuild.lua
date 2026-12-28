local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")

-- Build here (doc/script/map.md, "Command"): the menu a right click on a free spot opens in the player's system. It
-- lists the kinds of station with what each would cost there, and starts the one picked as an ordinary Build station
-- project (`PlayerOperations:buildAt`).

-- What the kinds cost is read again this often, real seconds.
local READ_S = 1

-- What keeps a station from being started (`ConstructionQuote.why`), as short as a menu row's right end needs.
local SHORT = {
    ["building already"] = "building already",
    ["no room"] = "no clear place",
    ["funds"] = "too little money",
    ["permission"] = "needs standing " .. ConstructionConfig.permit.level,
}

---@param credits number
---@return string
local function money(credits)
    return require("UI.HmGui.Views.Gameplay.Docked.Style").thousands(credits) .. " credits"
end

---@param text string
local function notice(text)
    require("UI.HmGui.Views.Gameplay.InGame"):notice(text)
end

---@param MapView table
return function(MapView)
    ---Opens the menu of a free spot at the cursor, where that meets the active plane in the player's system.
    ---@param x number
    ---@param y number
    ---@return boolean opened
    function MapView:openSpotMenu(x, y)
        if self.away or not self:planeShown() or not PlayerManager:getPlayer() then return false end
        local _, _, _, at = self:cursorOnPlane(x, y)
        if not at then return false end
        self:openItems("Free spot", function()
            local items = { { "Build here", function() self:openKinds(at, x, y) end, hint = "\u{203a}" } }
            local move = self:moveRow(at)
            if move then table.insert(items, 1, move) end
            return items
        end, x, y)
        return true
    end

    ---What each kind of station would cost the player at a spot, in the kinds' order, read again every `READ_S`.
    ---@param at Position
    ---@return fun(): { kind: string, name: string, quote: ConstructionQuote }[]
    local function quotesAt(self, at)
        local list, readAt = {}, -math.huge
        return function()
            local player = PlayerManager:getPlayer()
            if not player or self.time - readAt < READ_S then return list end
            list, readAt = {}, self.time
            for _, kind in ipairs(ConstructionSites.kinds()) do
                list[#list + 1] = { kind = kind, name = StationEconomies[kind].name,
                    quote = ConstructionSites.quote({ owner = player, kind = kind, position = at }) }
            end
            return list
        end
    end

    ---Opens the kinds of station a spot can have, each with its price, or with what keeps it from being built there.
    ---@param at Position
    ---@param x number
    ---@param y number
    function MapView:openKinds(at, x, y)
        local quotes = quotesAt(self, at)
        self:openItems("Build here", function()
            local items = {}
            for i, entry in ipairs(quotes()) do
                local why = entry.quote.why
                items[i] = { entry.name, function() self:openStart(quotes, i, at, x, y) end,
                    hint = why and (SHORT[why] or why) or money(entry.quote.total) }
            end
            return items
        end, x, y)
    end

    ---Opens the last step for a kind: start it, or change it first.
    ---@param quotes fun(): { kind: string, name: string, quote: ConstructionQuote }[]
    ---@param index integer The kind's, in `quotes`
    ---@param at Position
    ---@param x number
    ---@param y number
    function MapView:openStart(quotes, index, at, x, y)
        local picked = quotes()[index]
        self:openItems(picked.name, function()
            local quote = quotes()[index].quote
            local why = quote.why
            local first
            if why then
                first = { why == "funds" and "It takes " .. money(quote.total) or "It can't start now",
                    function() self:openStart(quotes, index, at, x, y) end, hint = SHORT[why] or why }
            else
                first = { "Start: " .. money(quote.total), function() self:buildAt(picked.kind, at) end }
            end
            local docked = self.openScreen ~= nil and self.openScreen()
            return { first, { "Change it on the Projects screen", function() self:planAt(picked.kind, at) end,
                hint = not docked and "at a station" or nil } }
        end, x, y)
    end

    ---Starts a station of a kind at a spot, as a project of the player's.
    ---@param kind string
    ---@param at Position
    ---@return PlayerRun|nil run
    function MapView:buildAt(kind, at)
        local op = PlayerOperations:buildAt(kind, at)
        local problem = PlayerOperations:operationProblem(op)
        local run = PlayerOperations:start(op)
        local name = PlayerOperations:operationName(op)
        notice(run and name .. ": the site is being set up" or string.format("%s can't start: %s", name, problem or "?"))
        return run
    end

    ---Puts a station of a kind at a spot on the Projects screen without starting it, and shows it there in a port.
    ---@param kind string
    ---@param at Position
    function MapView:planAt(kind, at)
        local op, task = PlayerOperations:buildAt(kind, at)
        require("UI.HmGui.Views.Gameplay.Docked.Projects").openBuilder(op.id, task.id)
        if not (self.openScreen and self.openScreen("Projects")) then
            notice(PlayerOperations:operationName(op) .. ": it waits on the Projects screen, at any station")
        end
    end
end
