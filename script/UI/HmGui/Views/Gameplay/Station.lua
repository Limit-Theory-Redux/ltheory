---@class StationView: UIView
---@field tab string
local Station = UICore.View {
    name = "Station"
}

local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")

-- The screen the player sees while docked: what the station has and what it
-- pays, what the hold is carrying, what its factory floor is making, and the
-- way out. Docking opens it (Meridian:dockPlayer) and undocking
-- closes it; F undocks as well, wherever the cursor is.
--
-- Four tabs: the Market (the station's order book: trade at the market or
-- place an order of your own), the Factory (the station's own lines and the
-- lines the player rents), the Hangar (what the player keeps here, and moving
-- it to and from the ship), Nearby (what was last seen of the markets within
-- reach, which is where the spreads worth flying for show up) and Refit (the
-- ship's mounts and module slots, fitted out of this station's hangar).
--
-- NOTE: the prices and the stock are the station's own
-- (Modules/Economy/Systems/MarketSystem.lua: a station posts orders, and a
-- price is whatever someone will pay), the leases and the hangar are
-- PlayerFactories'; this view only shows them and asks them to act.

--- Which tab is up. Kept on the view, so it survives a redraw.
---
--- The market trades out of the hangar, as it must: an order has to be backed
--- by goods that are at the station. The Hangar tab moves goods between the
--- hangar and the ship.
Station.tab = "market"

-- The look is StationFrame's: slate panels, amber for what you act on,
-- cyan for values
local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")
local StationTabs = require("UI.HmGui.Views.Gameplay.StationTabs")
-- A tab sending the player to another (the fitting screen's BUY PARTS)
StationTabs.goTo = function(id) Station.tab = id end
local C = StationFrame.C

---@return Entity|nil station the station the player is docked at
local function dockedStation()
    local dock = Meridian.docked
    local station = dock and dock.entity
    if station and station:isValid() then return station end
    return nil
end

---@return string|nil key the station key the player's hangar is filed under
local function stationKey()
    local dock = Meridian.docked
    return dock and dock.key or nil
end

---@return string
local function stationName()
    local dock = Meridian.docked
    return dock and dock.label or "Station"
end

--- The tabs, in the strip's order
local function tabList()
    local list = {
        { id = "market", label = "Market" },
        { id = "refit", label = "Fitting" },
        { id = "hangar", label = "Hangar" },
        { id = "storage", label = "Storage" },
    }
    -- The bounty/contract boards at NPC stations; hideouts offer jobs + fence
    local dock = Meridian.docked
    local npc = not PlayerStations.isOwnedKey(stationKey())
    if npc then
        if dock and dock.hideout then
            list[#list + 1] = { id = "contracts", label = "Jobs" }
        else
            list[#list + 1] = { id = "contracts", label = "Contracts" }
            list[#list + 1] = { id = "bounties", label = "Bounties" }
            list[#list + 1] = { id = "relief", label = "Relief" }
        end
    end
    list[#list + 1] = { id = "factory", label = "Industry" }
    if npc and dock and not dock.hideout and not dock.outpost then
        list[#list + 1] = { id = "equity", label = "Equity" }
    end
    list[#list + 1] = { id = "crew", label = "Crew" }
    -- A realm's or clan's own gear, for rank with it; a hideout's fence
    if npc and dock and not dock.outpost then
        list[#list + 1] = { id = "factions", label = "Factions" }
    end
    if dock and (dock.hideout or require("Modules.NPC.PirateLord"):ownsFence(dock)) then
        list[#list + 1] = { id = "fence", label = "Fence" }
    end
    list[#list + 1] = { id = "nearby", label = "Nearby" }
    if not require("Modules.Progression.FlightPlan"):finished() then
        list[#list + 1] = { id = "flightPlan", label = "Flight Plan" }
    end
    return list
end

--- Draw the current tab into the main area (W x H design pixels).
local function drawTab(station, W, H)
    if not station then
        StationTabs.panelled("NOT DOCKED", nil, nil, W, H)
        return
    end
    local owned = PlayerStations.isOwnedKey(stationKey())
    if Station.tab == "hangar" then
        StationTabs.hangar(station, W, H)
    elseif Station.tab == "storage" then
        StationTabs.storage(station, W, H)
    elseif Station.tab == "refit" then
        StationTabs.fitting(station, W, H)
    elseif Station.tab == "crew" or Station.tab == "forces" then
        Station.tab = "crew"
        StationTabs.crew(station, W, H)
    elseif Station.tab == "contracts" and not owned then
        StationTabs.contracts(station, W, H)
    elseif Station.tab == "fence" and Meridian.docked
        and (Meridian.docked.hideout or require("Modules.NPC.PirateLord"):ownsFence(Meridian.docked)) then
        StationTabs.fence(station, W, H)
    elseif Station.tab == "bounties" and not owned and not (Meridian.docked and Meridian.docked.hideout) then
        StationTabs.bounties(station, W, H)
    elseif Station.tab == "relief" and not owned and not (Meridian.docked and Meridian.docked.hideout) then
        StationTabs.relief(station, W, H)
    elseif Station.tab == "equity" and not owned and not (Meridian.docked and Meridian.docked.hideout) then
        StationTabs.equity(station, W, H)
    elseif Station.tab == "factions" and not owned then
        StationTabs.factions(station, W, H)
    elseif Station.tab == "factory" then
        StationTabs.industry(station, W, H)
    elseif Station.tab == "nearby" then
        StationTabs.nearby(station, W, H)
    elseif Station.tab == "flightPlan" then
        StationTabs.flightPlan(station, W, H)
    else
        Station.tab = "market"
        StationTabs.market(station, W, H)
    end
end

local function screen()
    local game = Meridian
    local station = dockedStation()
    local dock = game.docked
    local missing, repairCost = game:hullRepairQuote()

    -- Where: the system, whose it is
    local facts = {}
    local system = game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    if system and system.name then facts[#facts + 1] = { label = "System", value = system.name } end
    local StationEquity = require("Modules.Economy.Managers.StationEquity")
    if dock and dock.outpost then
        facts[#facts + 1] = { label = "Owner", value = "Your outpost", color = C.AMBER }
    elseif dock and StationEquity:isMajority(dock.key) then
        -- The majority's colours: the player's faction's, once founded
        local PlayerFaction = require("Modules.NPC.PlayerFaction")
        local col = PlayerFaction.founded and PlayerFaction:color() or nil
        facts[#facts + 1] = { label = "Owner", value = PlayerFaction.founded
            and string.format("%s (majority)", PlayerFaction.name) or "Your majority stake",
            color = col and Color(col[1], col[2], col[3], 1) or C.AMBER }
    elseif dock and dock.faction then
        local Factions = require("Modules.NPC.Factions")
        local r, g, b = Factions.color(dock.faction)
        facts[#facts + 1] = { label = "Owner", value = Factions.name(dock.faction), color = Color(r, g, b, 1) }
    end

    StationFrame.draw({
        title = stationName(),
        facts = facts,
        tabs = tabList(),
        active = Station.tab,
        onTab = function(id) Station.tab = id end,
        actions = {
            {
                label = require("UI.HmGui.Views.Gameplay.MessageLogPanel").shown and "Hide log (L)" or "Log (L)",
                enabled = true,
                callback = function() require("UI.HmGui.Views.Gameplay.MessageLogPanel").toggle() end,
            },
            {
                label = missing > 0 and string.format("Repair hull  %s", PlayerWallet.format(repairCost))
                    or "Hull intact",
                enabled = missing > 0,
                callback = function() game:repairHull() end,
            },
        },
        isHome = game.homeStation ~= nil and dock ~= nil and game.homeStation.key == dock.key,
        onSetHome = dock and function() game:setHomeStation(dock) end or nil,
        onUndock = function() game:undockPlayer() end,
        body = function(W, H) drawTab(station, W, H) end,
    })
end

function Station:onViewOpen(_isPageOpen) end

-- Rebuilt every frame: the stock, the prices and the hold all move while the
-- screen is open (the station's factory floor is running), and the buttons
-- have to be enabled or disabled with them. One station's worth of rows is
-- about twenty, so this is cheap enough and always right.
Station:addContent({
    render = function()
        screen()
    end
})

-- Dismissible item gain & reputation alerts (top-center)
local AckAlertsPanel = require("UI.HmGui.Views.Gameplay.AckAlertsPanel")
Station:addContent({ render = function() AckAlertsPanel.render() end })

-- Message log drawer bottom-left (toggled with L while docked)
local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
Station:addContent({ render = function() MessageLogPanel.render() end })

-- Subtle UI action feedback (pulses, floating deltas, milestone banners)
local UIJuice = require("UI.HmGui.Components.Hud.UIJuice")
Station:addContent({ render = function() UIJuice.renderOverlay() end })

-- The right-click menu (ContextMenu), over everything
local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
Station:addContent({ render = function() ContextMenu.render() end })

-- Floating WoW/EVE-style [Item] tooltip overlay over the station screen
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
Station:addContent({ render = function() ItemTooltip.renderOverlay() end })
Station:addContent({ render = function() require("UI.HmGui.Components.Hud.EntityTooltip").renderOverlay() end })

-- The debug menu (~) over the station screen too
local DebugMenu = require("UI.HmGui.Views.Gameplay.DebugMenu")
Station:addContent({ render = function() DebugMenu.render() end })

return Station
