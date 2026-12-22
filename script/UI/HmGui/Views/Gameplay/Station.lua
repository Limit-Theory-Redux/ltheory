---@class StationView: UIView
---@field tab string
local Station = UICore.View {
    name = "Station"
}

local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local E = require("UI.HmGui.Styles.EdgeStyle")
local Copy = require("Shared.Copy")

-- The screen the player sees while docked: what the station has and what it
-- pays, what the hold is carrying, what its factory floor is making, and the
-- way out. Docking opens it (Meridian:dockPlayer) and undocking
-- closes it; F undocks as well, wherever the cursor is.
--
-- Four tabs: the Market (the station's order book: trade at the market or
-- place an order of your own), the Factory (the station's own lines and the
-- lines the player rents), the Hangar (what the player keeps here, and moving
-- it to and from the ship), Sector (what was last seen of the markets within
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
---@param id string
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

--- The tabs, in the strip's order, in groups (a divider before each
--- group's first): trade, the ship, work, making and keeping things, the
--- powers that be, then the Academy.
---@return { id: string, label: string, divider: boolean }[]
local function tabList()
    local dock = Meridian.docked
    local npc = not PlayerStations.isOwnedKey(stationKey())
    local hideout = dock and dock.hideout and true or false
    ---@type { id: string, label: string, divider?: boolean }[][]
    local groups = {}
    ---@param tabs { id: string, label: string, divider?: boolean }[]
    local function group(tabs)
        if #tabs > 0 then groups[#groups + 1] = tabs end
    end

    -- Trade: the market, a hideout's fence, the region's goings-on
    ---@type { id: string, label: string, divider?: boolean }[]
    local trade = { { id = "market", label = Copy.stationTabLabel("market") } }
    if dock and (hideout or require("Modules.NPC.PirateLord"):ownsFence(dock)) then
        trade[#trade + 1] = { id = "fence", label = Copy.stationTabLabel("fence") }
    end
    trade[#trade + 1] = { id = "nearby", label = Copy.stationTabLabel("nearby") }
    group(trade)

    group({
        { id = "hangar", label = Copy.stationTabLabel("hangar") },
        { id = "refit", label = Copy.stationTabLabel("refit") },
        { id = "crew", label = Copy.stationTabLabel("crew") },
    })

    -- Work: the boards at NPC stations (a hideout has jobs, no bounties)
    ---@type { id: string, label: string, divider?: boolean }[]
    local work = {}
    if npc then
        work[#work + 1] = { id = "contracts", label = Copy.stationTabLabel("contracts", hideout) }
        if not hideout then work[#work + 1] = { id = "bounties", label = Copy.stationTabLabel("bounties") } end
        work[#work + 1] = { id = "cartographics", label = Copy.stationTabLabel("cartographics") }
    end
    group(work)

    -- Making and keeping things
    ---@type { id: string, label: string, divider?: boolean }[]
    local industry = {
        { id = "storage", label = Copy.stationTabLabel("storage") },
        { id = "factory", label = Copy.stationTabLabel("factory") },
    }
    local key = stationKey()
    if key and not npc and PlayerStations:lines(key) > 0 then
        industry[#industry + 1] = { id = "logistics", label = Copy.stationTabLabel("logistics") }
    end
    if npc and dock and not hideout and not dock.outpost then
        industry[#industry + 1] = { id = "equity", label = Copy.stationTabLabel("equity") }
    end
    group(industry)

    -- The realms and clans: their gear and rank, and appeals for relief
    ---@type { id: string, label: string, divider?: boolean }[]
    local powers = {}
    if npc and dock and not dock.outpost then
        powers[#powers + 1] = { id = "factions", label = Copy.stationTabLabel("factions") }
    end
    if npc and not hideout then powers[#powers + 1] = { id = "relief", label = Copy.stationTabLabel("relief") } end
    -- At a station of the player's: their own faction's gear and its hub
    if require("Modules.NPC.SovereignResearch").isOwnStation(dock) then
        powers[#powers + 1] = { id = "research", label = Copy.stationTabLabel("research") }
    end
    group(powers)

    if not require("Modules.Progression.Academy"):finished() then
        group({ { id = "academy", label = Copy.stationTabLabel("academy") } })
    end

    ---@type { id: string, label: string, divider: boolean }[]
    local list = {}
    for g, tabs in ipairs(groups) do
        for i, tab in ipairs(tabs) do
            list[#list + 1] = { id = tab.id, label = tab.label, divider = g > 1 and i == 1 }
        end
    end
    return list
end

--- Draw the current tab into the main area (W x H design pixels).
---@param station Entity|nil
---@param W number
---@param H number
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
    elseif Station.tab == "cartographics" and not owned then
        StationTabs.cartographics(station, W, H)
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
    elseif Station.tab == "research" and require("Modules.NPC.SovereignResearch").isOwnStation(Meridian.docked) then
        StationTabs.research(station, W, H)
    elseif Station.tab == "logistics" and owned then
        StationTabs.logistics(station, W, H)
    elseif Station.tab == "factory" then
        StationTabs.industry(station, W, H)
    elseif Station.tab == "nearby" then
        StationTabs.nearby(station, W, H)
    elseif Station.tab == "academy" then
        StationTabs.academy(station, W, H)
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
    ---@type { label: string, value: string, color?: Color }[]
    local facts = {}
    local system = game.galaxy and game.galaxy.systems and game.galaxy.systems[game.currentSystemId]
    if system and system.name then facts[#facts + 1] = { label = "System", value = system.name } end
    local StationEquity = require("Modules.Economy.Managers.StationEquity")
    if dock and dock.outpost then
        facts[#facts + 1] = { label = "Owner", value = "Your outpost", color = C.ACCENT }
    elseif dock and StationEquity:isMajority(dock.key) then
        -- The majority's colours: the player's faction's, once founded
        local PlayerFaction = require("Modules.NPC.PlayerFaction")
        local col = PlayerFaction.founded and PlayerFaction:color() or nil
        facts[#facts + 1] = { label = "Owner", value = PlayerFaction.founded
            and string.format("%s (majority)", PlayerFaction.name) or "Your majority stake",
            color = col and E.rgb(col, 1) or C.ACCENT }
    elseif dock and dock.faction then
        local Factions = require("Modules.NPC.Factions")
        local r, g, b = Factions.color(dock.faction)
        facts[#facts + 1] = { label = "Owner", value = Factions.name(dock.faction), color = E.rgb({ r, g, b }, 1) }
    end

    StationFrame.draw({
        title = stationName(),
        facts = facts,
        tabs = tabList(),
        active = Station.tab,
        onTab = function(id) Station.tab = id end,
        actions = {
            {
                label = require("UI.HmGui.Views.Gameplay.MessageLogPanel").shown and "Hide log" or "Log",
                key = ControlsHelp.keyOf(GeneralActions.MessageLog),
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
        undockKey = ControlsHelp.keyOf(GeneralActions.Interact),
        -- How far F has been held to undock (0..1)
        undockHeld = math.min(1, (game.interactHold or 0) / Config.ui.general.holdToConfirm),
        body = function(W, H) drawTab(station, W, H) end,
    })
end

function Station:onViewOpen(_isPageOpen) end

-- Rebuilt every frame: the stock, the prices and the hold all move while the
-- screen is open (the station's factory floor is running), and the buttons
-- have to be enabled or disabled with them. One station's worth of rows is
-- about twenty, so this is cheap enough and always right.
local function mapOpen()
    return Meridian ~= nil and (Meridian.mapMode or 0) ~= 0
end

local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")
local MapOverlays = require("UI.HmGui.Views.Gameplay.MapOverlays")
Station:addContent({
    render = function()
        HudLanes.beginFrame()
        if mapOpen() then
            MapOverlays.render()
        else
            screen()
        end
    end
})

-- Dismissible item gain & reputation alerts (top-center)
local AckAlertsPanel = require("UI.HmGui.Views.Gameplay.AckAlertsPanel")
Station:addContent({ render = function() if not mapOpen() then AckAlertsPanel.render() end end })

-- Message log drawer bottom-left (toggled with L while docked)
local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
Station:addContent({ render = function() if not mapOpen() then MessageLogPanel.render() end end })

-- What the player gains (the gain feed) and milestone banners
local UIJuice = require("UI.HmGui.Components.Hud.UIJuice")
Station:addContent({ render = function() if not mapOpen() then UIJuice.renderOverlay() end end })

-- The right-click menu (ContextMenu), over everything
local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
Station:addContent({ render = function() if not mapOpen() then require("UI.HmGui.Views.Gameplay.ShowInfo").render() end end })
Station:addContent({ render = function() if not mapOpen() then ContextMenu.render() end end })

-- Floating WoW/EVE-style [Item] tooltip overlay over the station screen
local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
Station:addContent({ render = function() ItemTooltip.renderOverlay() end })
Station:addContent({ render = function() require("UI.HmGui.Components.Hud.EntityTooltip").renderOverlay() end })

-- A question that has to be answered first (Meridian:confirmStandingCost),
-- over everything
local ConfirmDialog = require("UI.HmGui.Views.Gameplay.ConfirmDialog")
Station:addContent({ render = function() ConfirmDialog.render() end })

-- The debug menu (~) over the station screen too: drawn last, over everything
local DebugMenu = require("UI.HmGui.Views.Gameplay.DebugMenu")
Station:addContent({ render = function() DebugMenu.render() end })

return Station
