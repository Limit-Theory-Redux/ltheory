-- Meridian domain controller: SensorsAndHud
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local Sfx = D.Sfx
    local FeedbackCue = D.FeedbackCue
    local ShipVoice = D.ShipVoice
    local DrawEx = D.DrawEx
    local LoadingScreen = D.LoadingScreen
    local Phase = D.Phase
    local MapFrame = D.MapFrame
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local CameraManager = D.CameraManager
    local SystemOverview = D.SystemOverview
    local BountyBoard = D.BountyBoard
    local SalvageSites = D.SalvageSites
    local ResourceZones = D.ResourceZones
    local PlayerWallet = D.PlayerWallet
    local PlayerCargo = D.PlayerCargo
    local ActionBar = D.ActionBar
    local PlayerFactories = D.PlayerFactories
    local PlayerStations = D.PlayerStations
    local MarketSystem = D.MarketSystem
    local GalaxyEconomy = D.GalaxyEconomy
    local MarketIntel = D.MarketIntel
    local Factions = D.Factions
    local PlayerFleet = D.PlayerFleet
    local AbilitySystem = D.AbilitySystem
    local SignalTracker = require("Modules.Sensors.SignalTracker")
    local PirateIntel = require("Modules.Sensors.PirateIntel")
    local HullSizeClass = require("Shared.Helpers.HullSizeClass")
    local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")
    local Copy = require("Shared.Copy")

------------------------------------------------------------------------------
-- The system map, from elsewhere
------------------------------------------------------------------------------

--- Open the 2D system map, its list of things rebuilt. (The M key's first
--- step, and Show on map.)
function Meridian:openSystemMap()
    self:uiCoordinator():openSystemMap()
end

--- Open the system map with something selected: the map follows the
--- selection, so it is centred and its details are up, and the autopilot
--- key there flies to it as usual.
---@param entity Entity
---@param name string|nil
function Meridian:showOnMap(entity, name)
    if not entity or not entity:isValid() or not self.mapState then return end
    self:openSystemMap()
    -- The map's own entry for it when it has one (planets, stations, gates,
    -- ships); an asteroid streamed in around the ship is not in the map's
    -- list, so it gets an entry of its own to follow
    for _, entry in ipairs(self.mapState.entities or {}) do
        if SystemOverview.same(entry.entity, entity) then
            self.mapState.selected = entry
            return
        end
    end
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    local transform = entity:get(PhysicsComponents.Transform)
    local pos = body and body:getPos() or (transform and transform:getPos())
    if not pos then return end
    self.mapState.selected = {
        entity = entity,
        label = name or "Selected",
        pos = pos,
        scale = body and body:getBoundingRadius() or 0,
        color = { 0.8, 0.7, 0.5 },
        size = 3,
    }
end

--- Fire the active module, auxiliary or keystone an action bar slot holds. One
--- with nothing in it, or a passive module, says so rather than doing nothing
--- silently.
---@param index integer the bar slot
---@param ref string what it holds (ActionBar.lua)
function Meridian:fireFitting(index, ref)
    if not self.playerShip or not self.playerShip:isValid() then return end
    local loadout = self.playerShip:get(ConstructComponents.Loadout)
    local fitting = loadout and ActionBar.fitting(loadout, ref)
    if not fitting then
        self:notify(string.format("Slot %d of the action bar is empty.", index), { 0.7, 0.7, 0.7 })
        return
    end
    if not fitting:isActive() then
        self:notify(string.format("%s works on its own.", fitting.displayName), { 0.7, 0.7, 0.7 })
        return
    end
    local fired, reason = AbilitySystem:trigger(self.playerShip, fitting.ability.key, self)
    if not fired and reason then
        local formatted = Copy.sentence(reason)
        if formatted ~= "" then
            self:notify(formatted, { 1.0, 0.7, 0.3 })
        end
    end
end

--- Rig the ship for another of its hull's roles (a Chimera, docked).
---@param role integer which of the hull's traits
function Meridian:setShipRole(role)
    local ship = PlayerFleet:active()
    local loadout = self.playerShip and self.playerShip:isValid() and self.playerShip:get(ConstructComponents.Loadout)
    if not ship or not loadout then return end
    ship.role = role
    loadout.trait = PlayerFleet.traitOf(ship)
    require("Modules.Constructs.Systems.ShipFittingSystem"):apply(self.playerShip)
end

--- What the fit changes beyond the ship's own components: the hold's
--- capacity, which lives with the player, not the hull.
function Meridian:applyFitToShip()
    if not self.playerShip or not self.playerShip:isValid() then return end
    local loadout = self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return end
    local Hulls = require("Shared.Registries.Hulls")
    local active = PlayerFleet:active()
    local hull = active and Hulls:get(active.hullId)
    local targetable = self.playerShip:get(ConstructComponents.Targetable)
    if targetable then
        targetable:setSizeClass(HullSizeClass.forHull(hull))
    end
    -- (more under a Freighter Refit)
    local baseCap = ((hull and hull.cargoCapacity) or Config.game.cargo.holdCapacity)
        * require("Modules.NPC.SovereignResearch"):scale("holdCapacity")
    local added = loadout:getStat("cargoMass", 0)
    PlayerCargo:setCapacity(math.max(200, baseCap + added))
    -- How far out the order books can be read is a fitted thing too: a
    -- datalink in a module slot buys a wider view of the market
    MarketIntel:setRange(math.floor(loadout:getStat("marketReach",
        Config.game.market.remoteJumps)))
end

--- What the fit says about a stat, or the default when nothing is fitted.
---@param stat string
---@param fallback number
---@return number
function Meridian:fitStat(stat, fallback)
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    local val = loadout and loadout:getStat(stat, fallback) or fallback
    local Hulls = require("Shared.Registries.Hulls")
    local active = PlayerFleet:active()
    local hull = active and Hulls:get(active.hullId)
    if hull and hull.bonuses and hull.bonuses[stat] and val then
        val = val * hull.bonuses[stat]
    end
    if stat == "scanRange" and val then
        val = val * require("Modules.Progression.ProfessionTracks"):multiplier("explorer")
    elseif stat == "miningRate" and val then
        val = val * require("Modules.Progression.ProfessionTracks"):multiplier("prospector")
    elseif stat == "weaponDamage" and val then
        val = val * require("Modules.Progression.ProfessionTracks"):multiplier("vanguard")
    end
    return val
end

--- Whether the player knows what a rock holds. A rock is just a rock until
--- a Lodestar Scanner reads it, or until the laser has cut a unit out of it
--- and the hold says what came up.
---@param info MineableRockInfo|nil the rock, from `mineableRock`
---@return boolean
function Meridian:knowsRock(info)
    if not info or not info.rock then return false end
    return (self.surveyedRocks or {})[info.rock] == true
end

--- Note that a rock's contents are known (a survey, or a unit mined out).
---@param info MineableRockInfo|nil
function Meridian:markSurveyed(info)
    if not info or not info.rock then return end
    self.surveyedRocks = self.surveyedRocks or {}
    self.surveyedRocks[info.rock] = true
end

--- The module the player has fitted for an ability, or nil.
---@param abilityKey string
---@return FittingDefinition|nil fitting, integer|nil slot the key it is on
function Meridian:fittedAbility(abilityKey)
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if not loadout then return nil end
    return loadout:findAbility(abilityKey)
end

--- The market of the system in the scene, for the Quartermasters
--- (Logistics.liveMarket): the asks on its stations' books, and buying off
--- them as an NPC would (the Quartermaster pays and takes delivery).
---@return LogisticsMarket
function Meridian:logisticsMarket()
    if self.liveLogisticsMarket then return self.liveLogisticsMarket end
    local game = self
    ---@param systemId integer
    ---@param itemId integer
    ---@return LogisticsOffer[]|nil
    local function quote(systemId, itemId)
        if systemId ~= (game.currentSystemId or 1) or not game.npcs then return nil end
        ---@type LogisticsOffer[]
        local out = {}
        for _, dock in ipairs(game.npcs.places and game.npcs.places.docks or {}) do
            if dock.key and not PlayerStations.isOwnedKey(dock.key) and not dock.hideout and dock.entity:isValid()
                and not MarketSystem.playerRates(dock.key).embargo then
                local q = MarketSystem:quote(dock.entity, itemId)
                if q.ask and (q.askUnits or 0) > 0 then
                    out[#out + 1] = { ask = math.ceil(q.ask), units = math.floor(q.askUnits), dock = dock }
                end
            end
        end
        return out
    end
    ---@type LogisticsMarket
    local market = {
        quote = quote,
        ---@param dock StationDock
        ---@param itemId integer
        ---@param units integer
        ---@param maxPrice integer
        ---@return integer, number
        buyAt = function(dock, itemId, units, maxPrice)
            if not dock.entity:isValid() then return 0, 0 end
            return MarketSystem:npcBuyItem(dock.entity, dock.key, itemId, units, maxPrice)
        end,
        sell = function(systemId, itemId, units, minPrice)
            if systemId ~= (game.currentSystemId or 1) or not game.npcs then return 0, 0 end
            local sold, gross = 0, 0
            for _, dock in ipairs(game.npcs.places and game.npcs.places.docks or {}) do
                if sold >= units then break end
                if dock.key and not PlayerStations.isOwnedKey(dock.key) and not dock.hideout
                    and dock.entity:isValid() and not MarketSystem.playerRates(dock.key).embargo then
                    local result = MarketSystem:submit(dock.entity, dock.key, "sell", itemId, units - sold, minPrice,
                        "npc", false)
                    sold, gross = sold + (result.filled or 0), gross + (result.credits or 0)
                end
            end
            return sold, gross
        end,
        bid = function(systemId, itemId)
            if systemId ~= (game.currentSystemId or 1) or not game.npcs then return nil end
            local best = nil
            for _, dock in ipairs(game.npcs.places and game.npcs.places.docks or {}) do
                if dock.key and not PlayerStations.isOwnedKey(dock.key) and not dock.hideout
                    and dock.entity:isValid() and not MarketSystem.playerRates(dock.key).embargo then
                    local q = MarketSystem:quote(dock.entity, itemId)
                    if q.bid and (q.bidUnits or 0) > 0 and (not best or q.bid > best) then best = math.floor(q.bid) end
                end
            end
            return best
        end,
    }
    self.liveLogisticsMarket = market
    return self.liveLogisticsMarket
end

--- The player's rented lines at this system's stations, after the stations'
--- own lines have claimed the crew (ProductionSystem:update); and every
--- outpost of theirs, in this system or not.
---@param dt number
function Meridian:updatePlayerFactories(dt)
    local Logistics = require("Modules.Economy.Managers.Logistics")
    Logistics.liveMarket = self:logisticsMarket()
    Logistics.liveSystemId = self.currentSystemId or 1
    Logistics.galaxy = self.galaxy
    for _, event in ipairs(PlayerFactories:runOutposts(dt)) do
        if event.alert then
            self:alert(event.alert, event.text, { 1.0, 0.45, 0.3 })
        else
            self:notify(event.text, { 1.0, 0.7, 0.3 })
        end
        if event.kind == "job_done" then ShipVoice.play("job_complete") end
    end
    -- The markets of the outposts in other systems trade on (every few seconds)
    self.parkedTradeTimer = (self.parkedTradeTimer or 0) + dt
    if self.parkedTradeTimer >= 5 then
        MarketSystem:tradeParked(self.simTime or 0, self.parkedTradeTimer, function(key)
            local outpost = PlayerStations:byKey(key)
            local sys = outpost and GalaxyEconomy.systems[outpost.systemId]
            return sys and sys.oreIds or {}
        end)
        self.parkedTradeTimer = 0
    end
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key and not PlayerStations.isOwnedKey(dock.key) and dock.entity:isValid() then
            for _, event in ipairs(PlayerFactories:update(dock.entity, dock.key, dt)) do
                self:notify(event.text, { 1.0, 0.7, 0.3 })
                if event.kind == "job_done" then
                    ShipVoice.play("job_complete")
                end
            end
            PlayerFactories:mark(dock.key, self.simTime or 0)
        end
    end
end

--- Open the docked station's screen (the market). The cursor is freed: the
--- screen is clicked, not flown.
function Meridian:openStationScreen()
    self:uiCoordinator():openStationScreen()
end

--- Whether the station screen is the view that should be up.
---@return boolean
function Meridian:stationScreenOpen()
    return self.docked ~= nil and not self:isPaused()
end

local DOCK_FADE_TRANSITIONS = {
    out  = { hold = true },
    hold = { ["in"] = true },
    ["in"] = { done = true },
}

--- Start a smooth fade-to-black -> switch -> fade-from-black transition for
--- docking and undocking.
---@param kind "dock"|"undock"
---@param label string|nil
---@param onBlack fun()
function Meridian:startDockFade(kind, label, onBlack)
    if self.dockFade then return end
    local StateMachine = require("Shared.Helpers.StateMachine")
    self.dockFade = {
        kind = kind,
        label = label or "Station",
        fsm = StateMachine.new("DockFade", "out", DOCK_FADE_TRANSITIONS),
        phase = "out",
        elapsed = 0,
        outDur = 0.36,
        holdDur = 0.14,
        inDur = 0.46,
        onBlack = onBlack,
    }
end

--- Abort any in-flight dock/undock fade (called on ship destruction / endGame).
function Meridian:cancelDockFade()
    self.dockFade = nil
end

--- Draw and advance the full-screen dock/undock fade transition on top of both
--- space and station screens.
---@param dt number
function Meridian:drawDockFade(dt)
    local f = self.dockFade
    if not f then return end
    local step = math.min(0.1, math.max(0, dt or (1 / 60)))
    f.elapsed = f.elapsed + step

    ---@type number
    local alpha
    local phase = f.fsm:get()
    if phase == "out" then
        alpha = math.min(1.0, f.elapsed / f.outDur)
        if f.elapsed >= f.outDur then
            f.fsm:to("hold", "fade-out complete")
            f.phase = f.fsm:get()
            f.elapsed = 0
            local cb = f.onBlack
            f.onBlack = nil
            if cb then cb() end
            alpha = 1.0
        end
    elseif phase == "hold" then
        alpha = 1.0
        if f.elapsed >= f.holdDur then
            f.fsm:to("in", "hold complete")
            f.phase = f.fsm:get()
            f.elapsed = 0
        end
    else
        alpha = math.max(0.0, 1.0 - (f.elapsed / f.inDur))
        if f.elapsed >= f.inDur then
            f.fsm:to("done", "fade-in complete")
            self.dockFade = nil
            return
        end
    end

    local w, h = Window:width(), Window:height()
    local font = 'Roboto'
    DrawEx.SimpleRect(0, 0, w, h, Color(0, 0, 0, alpha))
    local accent = f.kind == "dock" and { 0.30, 0.85, 1.0 } or { 0.40, 0.96, 0.72 }
    local heading = f.kind == "dock" and "Docking" or "Undocking"
    local textAlpha = math.min(1.0, alpha * 1.15)
    local by = h * 0.44
    DrawEx.TextAlpha(font, heading, 16, 0, by, w, 24, accent[1], accent[2], accent[3], textAlpha, 0.5, 0.5)
    DrawEx.TextAlpha(font, f.label or "", 26, 0, by + 28, w, 34, 1.0, 1.0, 1.0, textAlpha, 0.5, 0.5)
end

-- Seconds a map's dip takes to clear
local MAP_FADE = 0.28

--- A map opened, closed or switched (however: M, Esc, a course set, Show on
--- map): a quick dip to dark that clears, so the cut between the views does
--- not jump. Drawn over the UI.
---@param dt number
function Meridian:drawMapFade(dt)
    local mode = self:getMapMode()
    if self.mapFadeMode == nil then self.mapFadeMode = mode end
    if mode ~= self.mapFadeMode then
        self.mapFadeMode = mode
        self.mapFadeLeft = MAP_FADE
    end
    local left = self.mapFadeLeft
    if not left or left <= 0 then return end
    self.mapFadeLeft = left - math.min(0.1, math.max(0, dt or 0))
    local k = left / MAP_FADE
    DrawEx.SimpleRect(0, 0, Window:width(), Window:height(), Color(0.0, 0.012, 0.024, 0.85 * k * k))
end

--- Undock (Legacy Undock): smoothly fades to black, then places the ship above
--- the station and fades back in to space.
function Meridian:undockPlayer()
    local dock = self.docked
    if not dock or self.dockFade then return end
    FeedbackCue.emit("undock")
    self:startDockFade("undock", dock.label or "Station", function()
        self:completeUndockPlayer()
    end)
end

function Meridian:completeUndockPlayer()
    local dock = self.docked
    if not dock then return end
    local p = dock.position
    local position = Position(p.x, p.y + dock.radius * 1.5 + 0.05, p.z + dock.radius * 0.5)
    self.flow:to(Phase.InSystem, "undocked")
    self.docked = nil
    ShipVoice.play("undocking", { skipCue = true })
    self:uiCoordinator():leaveStationScreen()
    self:respawnPlayerShip(position, Vec3f(0, 0, -1))
    self.player:setShip(self.playerShip)
    self.player:setOrbitTarget(nil)
    self.player:setMode(Enums.CameraMode.Chase)
    self.npcs:setPlayer(self.playerShip)
    self:updatePlayerVisibility()
    self.mapState._entityListBuilt = false
end

--- Switch the cloak on or off (Legacy Elements/Components/Cloak): while on,
--- weapons can't lock on to the ship, NPCs notice it only close by, and its
--- turrets hold fire.
---@param active boolean
function Meridian:setCloak(active)
    if active and (self.docked or self.cloak.charge < Config.game.cloak.minCharge
        or require("Modules.Sensors.MeridianSensors"):isCloakLocked()) then return end
    local wasActive = self.cloak.active == true
    self.cloak.active = active
    local targetable = self.playerShip and self.playerShip:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(not self:unseen()) end
    if self.playerBattery then self.playerBattery:setAIActive(not active) end
    self:updatePlayerVisibility()
    if active ~= wasActive and not self.docked and not self.playerDead then
        FeedbackCue.emit(active and "cloak_engage" or "cloak_disengage")
        ShipVoice.play(active and "cloak_active" or "cloak_disengaged", { skipCue = true })
    end
end

--- The cloak's charge drains while it is on and refills while it is off.
---@param dt number
function Meridian:updateCloak(dt)
    local cloak, cfg = self.cloak, Config.game.cloak
    if cloak then
        if cloak.active then
            cloak.charge = cloak.charge - dt
            if cloak.charge <= 0 then
                cloak.charge = 0
                self:setCloak(false)
                self:notify("Cloak drained.", { 0.7, 0.7, 1.0 })
            end
        else
            cloak.charge = math.min(cfg.maxCharge, cloak.charge + cfg.rechargeRate * dt)
        end
    end
    local CloakVisuals = require("Shared.Helpers.CloakVisuals")
    local isCloaked = cloak ~= nil and cloak.active == true
    local isArrival = self.arrivalGrace ~= nil
    CloakVisuals.update(self.playerShip, (isCloaked or isArrival) and not self.docked and not self.playerDead,
        isArrival and not isCloaked, dt)
end

--- Where a bounty target was last seen (`Config.game.sensors.leads`): a
--- contract's first sighting in a system is the board's report, a while
--- old; sightings after it come from stations, patrols and gunfire
--- (Meridian:updateBountyLeads).
---@param contract BountyContract
---@param pos Position|NpcPoint the target's place, for a first report
---@return BountyLead
function Meridian:bountyLead(contract, pos)
    ---@type BountyLead|nil
    local lead = contract.lead
    if not lead or lead.systemId ~= self.currentSystemId then
        lead = { x = pos.x, y = pos.y, z = pos.z, systemId = self.currentSystemId,
            t = (self.simTime or 0) - Config.game.sensors.leads.initialAge, source = "board report" }
        contract.lead = lead
    end
    return lead
end

--- How far off a sighting may be by now: its target moved on.
---@param lead BountyLead
---@return number
function Meridian:bountyLeadSigma(lead)
    local lc = Config.game.sensors.leads
    return math.min(lc.max, lc.base + lc.drift * math.max(0, (self.simTime or 0) - lead.t))
end

--- Every few seconds: bounty targets seen near a lawful station or a
--- security patrol, or loud (firing), are reported -- the contract's lead
--- moves to where it is.
---@param dt number
function Meridian:updateBountyLeads(dt)
    self.leadTimer = (self.leadTimer or 0) - dt
    if self.leadTimer > 0 or not self.npcs then return end
    local lc = Config.game.sensors.leads
    self.leadTimer = lc.interval
    local now = self.simTime or 0
    for _, c in ipairs(BountyBoard.contracts) do
        local r = c.record
        if r and not r.dead and not r.removed and r.body then
            local p = r.body:getPos()
            ---@type string|nil
            local source
            for _, dock in ipairs(self.npcs.places and self.npcs.places.docks or {}) do
                if not dock.hideout and not dock.outpost and dock.position and p:distance(dock.position) <= lc.stationRange then
                    source = "near " .. (dock.label or "a station")
                    break
                end
            end
            if not source then
                for _, other in ipairs(self.npcs.records) do
                    if other ~= r and not other.dead and other.body and Factions.isLawful(other.faction)
                        and p:distance(other.body:getPos()) <= lc.patrolRange then
                        source = "patrol report"
                        break
                    end
                end
            end
            if not source and self.npcs:loudness(r) >= lc.loudAbove then source = "weapons fire" end
            if source then
                c.lead = { x = p.x, y = p.y, z = p.z, systemId = self.currentSystemId, t = now, source = source }
            end
        end
    end
end

--- Ion trails (Modules/Sensors/PirateIntel): faint dots where pirates
--- passed on their way home, fading with age.
---@param w number
---@param h number
function Meridian:drawIonTrails(w, h)
    local here = self:shipPosition()
    if not here then return end
    local crumbs = PirateIntel:visibleCrumbs(self, here)
    if #crumbs == 0 then return end
    local camEntity = CameraManager:getActiveCameraEntity()
    local camTransform = camEntity and camEntity:get(PhysicsComponents.Transform)
    if not camTransform then return end
    local cam = camTransform:getPos()
    local rot = CameraManager:getViewRot()
    local fwd, rt, up = rot:getForward(), rot:getRight(), rot:getUp()
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2)
    local cx, cy = w / 2, h / 2
    local life = Config.game.sensors.trails.life
    local now = self.simTime or 0
    for _, c in ipairs(crumbs) do
        local rx, ry, rz = c.x - cam.x, c.y - cam.y, c.z - cam.z
        local depth = rx * fwd.x + ry * fwd.y + rz * fwd.z
        if depth > 0 then
            local px = cx + (rx * rt.x + ry * rt.y + rz * rt.z) / (depth * tanHalf * (w / h)) * cx
            local py = cy - (rx * up.x + ry * up.y + rz * up.z) / (depth * tanHalf) * cy
            if px > 0 and px < w and py > 0 and py < h then
                local fresh = math.max(0, 1 - (now - c.t) / life)
                DrawEx.Point(px, py, 2 + 2 * fresh, Color(1.0, 0.5, 0.3, 0.25 + 0.6 * fresh))
            end
        end
    end
end

---@class (exact) MeridianMapEntry
---@field entity Entity
---@field label? string
---@field color? number[]
---@field faction? string
---@field role? string
---@field record? NpcRecord
---@field sizeClass? string
---@field signature? boolean
---@field lead? boolean
---@field loudness? number
---@field offset? NpcPoint
---@field uncertainty? number
---@field trackKey? string
---@field bounty? boolean
---@field salvage? boolean
---@field resourceZone? boolean
---@field anomaly? boolean

--- The NPC ships for the system maps ({entity, label, color} each), and the
--- exploration signals. What the sensors cannot name is a signature: a
--- tracked signal (Modules/Sensors/SignalTracker) with its uncertainty, or
--- for a bounty target out of earshot, its last sighting.
---@return MeridianMapEntry[]
function Meridian:mapNpcs()
    local entries = self.npcs and self.npcs:mapEntries() or {}
    local here = self:shipPosition()
    if not here then return entries end
    local cfg = Config.game.sensors
    local Deception = require("Modules.Constructs.Systems.Deception")
    local scan = self:fitStat("scanRange", 1) * Deception.sensorScale(self)
    local reach = self:fitStat("signatureRange", 1)
    local accuracy = math.max(0.1, self:fitStat("signatureAccuracy", 1))
    local now = self.simTime or 0
    ---@type MeridianMapEntry[]
    local out = {}
    for _, npc in ipairs(entries) do
        local record = npc.record
        local rbCmp = npc.entity:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        local p = body and body:getPos()
        local d = p and math.sqrt((p.x - here.x) ^ 2 + (p.y - here.y) ^ 2 + (p.z - here.z) ^ 2) or 0
        local loud = record and self.npcs:loudness(record) or 0.5
        -- It heard a scan or a pulse: lying low for a while
        if record and record.quietUntil and now < record.quietUntil then
            loud = math.max(0.05, loud - cfg.pulse.quiet.loudness)
        end
        local contract = BountyBoard:contractOn(record)
        local identifyAt = cfg.range * scan * (0.6 + 0.8 * loud)
        local detectAt = cfg.detectRange * scan * reach * (0.25 + loud)
        local key = SignalTracker.shipKey(npc.entity)
        local reveal = Config.game.debug and Config.game.debug.revealShips
        if reveal or npc.faction == Factions.Player or d <= identifyAt or Deception.revealed(self, record)
            or (d <= detectAt and SignalTracker:isIdentified(key)) then
            if contract then
                contract.shownOffset = nil
                contract.sighting = { kind = "identified" }
                -- Identified: named for the contract, in gold
                npc = {
                    entity = npc.entity, faction = npc.faction, role = npc.role, record = record,
                    sizeClass = npc.sizeClass, color = { 1.0, 0.82, 0.3 },
                    label = string.format("'%s'", contract.callsign),
                    bounty = true,
                }
            end
            out[#out + 1] = npc --[[@as MeridianMapEntry]]
        elseif p and d <= detectAt then
            -- A signal: where the sensors put it, how sure they are, how
            -- loud it is, nothing else
            local noise = math.min(d * cfg.noiseShare * (1.5 - loud), cfg.maxNoise) / accuracy
            local strength = "Moderate"
            for _, step in ipairs(cfg.strength) do
                if loud < step[1] then strength = step[2] break end
            end
            -- (A bounty's: its name and "(estimate)"; how loud it is and
            -- where it was seen go in the bounty tracker, StatusPanel)
            local label = contract and string.format("'%s' (estimate)", contract.callsign)
                or (strength .. " signature")
            if contract then contract.sighting = { kind = "signal", strength = strength } end
            -- Entity ids are 64-bit integers (FFI cdata): reduced and made a
            -- plain number before any maths
            local offset, track = SignalTracker:observe({
                key = key, kind = "ship", entity = npc.entity, subject = record, pos = p, here = here,
                noise = noise, identifyAt = identifyAt, seed = tonumber(npc.entity.id % 1000003) or 0,
                label = label, loudness = loud, now = now, bounty = contract ~= nil,
            })
            if contract then contract.shownOffset = offset end
            out[#out + 1] = {
                entity = npc.entity, signature = true, sizeClass = npc.sizeClass, loudness = loud,
                label = label,
                color = contract and { 1.0, 0.82, 0.3 } or { 0.85, 0.75, 0.45 },
                offset = offset, uncertainty = track.shownSigma or track.sigma, trackKey = key,
                bounty = contract ~= nil,
            }
        elseif p and contract then
            -- Out of earshot: only where it was last seen. If the player reaches
            -- those stale coordinates and the target is gone, refresh the lead.
            local lead = self:bountyLead(contract, p)
            local ldx, ldy, ldz = here.x - lead.x, here.y - lead.y, here.z - lead.z
            local sweepR = 50.0 -- 500 km sensor sweep clears stale last-known coordinates
            if ldx * ldx + ldy * ldy + ldz * ldz < sweepR * sweepR then
                lead.x, lead.y, lead.z = p.x, p.y, p.z
                lead.t = now
                lead.source = "your sweep"
                if self.notify and (not contract.leadRefreshedAt or now - contract.leadRefreshedAt > 6) then
                    contract.leadRefreshedAt = now
                    self:logMessage(string.format("'%s' has left the vicinity. Coordinates have been updated.",
                        contract.callsign), { 1.0, 0.82, 0.3 })
                end
            end
            local offset = { x = lead.x - p.x, y = lead.y - p.y, z = lead.z - p.z }
            contract.shownOffset = offset
            contract.sighting = { kind = "lead", age = math.max(0, now - lead.t), source = lead.source }
            out[#out + 1] = {
                entity = npc.entity, signature = true, lead = true, sizeClass = npc.sizeClass,
                label = string.format("'%s' (estimate)", contract.callsign),
                color = { 1.0, 0.82, 0.3 },
                offset = offset, uncertainty = self:bountyLeadSigma(lead),
                bounty = true,
            }
        end
    end
    for _, s in ipairs(SalvageSites:mapEntries(self)) do
        out[#out + 1] = s --[[@as MeridianMapEntry]]
    end
    for _, z in ipairs(ResourceZones:mapEntries(self)) do
        out[#out + 1] = z --[[@as MeridianMapEntry]]
    end
    for _, a in ipairs(require("Modules.Exploration.Managers.UnstableAnomalies"):mapEntries(self)) do
        out[#out + 1] = a --[[@as MeridianMapEntry]]
    end
    for _, ghost in ipairs(require("Modules.Exploration.Managers.Rifts").falseContacts(self)) do
        out[#out + 1] = ghost
    end
    return out
end

--- Refresh and cache the sensor snapshot used by the system map.
---@return MeridianMapEntry[]
function Meridian:refreshMapNpcs()
    local entries = self:mapNpcs()
    self._cachedMapNpcs = entries
    return entries
end

--- The latest cached sensor snapshot for the system map, populated on demand.
---@return MeridianMapEntry[]
function Meridian:cachedMapNpcs()
    if not self._cachedMapNpcs then
        return self:refreshMapNpcs()
    end
    return self._cachedMapNpcs
end

--- Where the system's undiscovered salvage, zones and anomalies roughly
--- are: wide circles on the system map (MapAreas).
---@return MapArea[]
function Meridian:mapAreas()
    ---@type MapArea[]
    local out = {}
    local managers = {
        SalvageSites, ResourceZones, require("Modules.Exploration.Managers.UnstableAnomalies"),
    }
    for _, manager in ipairs(managers) do
        for _, area in ipairs(manager:mapAreas()) do out[#out + 1] = area end
    end
    return out
end

--- Testing (debug.traceNpcLoss): anything other than NpcSystem that
--- destroys an NPC ship's entity is logged with its call stack.

function Meridian:drawMapFrame()
    if not self:isMapOpen() or self:isPaused() then return end
    MapFrame.draw(self:getMapMode(), self.galaxy and 2 or 1, 0, 0, Window:width(), Window:height())
end

--- Open a map by number (1 the 2D system map, 2 the galaxy map; 0 closes):
--- M cycles through them, the map's tabs pick one.
---@param mode integer
function Meridian:setMapMode(mode)
    self:uiCoordinator():setMapMode(mode)
end

function Meridian:closeMap()
    self:uiCoordinator():closeMap()
end

--- The jump's fade: black during a jump (when no loading screen covers
--- it) and fading out after one. Drawn over the UI.
function Meridian:drawJumpFade()
    if self.jump and LoadingScreen.active() then return end
    if not (self.jump or (self.jumpFade and self.jumpFade > 0)) then return end
    local w, h = Window:width(), Window:height()
    local levels = Config.game.hostility.levels
    local font = 'Roboto'
    local alpha = self.jump and 1.0 or math.min(1.0, self.jumpFade / Config.game.jumpGates.fadeTime)
    DrawEx.SimpleRect(0, 0, w, h, Color(0, 0, 0, alpha))
    if self.jump then
        local destination = self.galaxy.systems[self.jump.to]
        ---@type { name: string, color: number[] }
        local level = levels[destination.hostility] or levels[1]
        DrawEx.TextAlpha(font, "Jumping to " .. self.jump.name, 24,
            0, h * 0.42, w, 40, 0.6, 0.9, 1.0, alpha, 0.5, 0.5)
        DrawEx.TextAlpha(font, level.name:upper() .. " SPACE", 18,
            0, h * 0.42 + 44, w, 30, level.color[1], level.color[2], level.color[3], alpha, 0.5, 0.5)
    end
end

--- The status lines over the action bar (what is in reach, the course,
--- contracts' time...): set by `drawNavigation`, drawn over the UI, as they
--- sit just over the action bar. Drawn once.
function Meridian:drawStatusLines()
    local draw = self.statusLines
    self.statusLines = nil
    -- (Not over the game menu or a map: those cover the HUD)
    if draw and not self:isPaused() and not self:isMapOpen() then draw() end
end

--- The navigation overlay, drawn under the UI: the banner of the system
--- just entered (its name and how dangerous it is), and the status lines
--- over the action bar, kept for `drawStatusLines` (a dock or a gate in range, mining, the course).
---@param dt number seconds since the last frame
function Meridian:drawNavigation(dt)
    local w, h = Window:width(), Window:height()
    local levels = Config.game.hostility.levels
    local font = 'Roboto'

    -- Nothing under a jump's fade
    if self.jump then return end
    if not self.galaxy then return end
    ---@type { name: string, color: number[], description?: string }
    local level = self:currentHostility() or levels[1]
    local c = level.color
    local name = self.galaxy.systems[self.currentSystemId].name

    -- The banner after arriving: fades out over its last second
    if self.systemBanner and self.systemBanner > 0 and not self:isMapOpen() and not self:isPaused() then
        local alpha = math.min(1.0, self.systemBanner)
        local y = h * 0.16
        local held, heldColor = require("Modules.NPC.Polities"):describe(self.currentSystemId)
        -- Edge look: no band, light type, the level as a small label
        DrawEx.TextAlpha('RobotoLight', name:upper(), 34, 0, y, w, 44, 0.89, 0.91, 0.93, alpha, 0.5, 0.5)
        DrawEx.TextAlpha('RobotoMedium', level.name:upper(), 12, 0, y + 48, w, 18,
            0.35 + 0.6 * c[1], 0.35 + 0.6 * c[2], 0.35 + 0.6 * c[3], alpha, 0.5, 0.5)
        DrawEx.TextAlpha(font, level.description or "", 13, 0, y + 70, w, 20,
            0.55, 0.58, 0.62, alpha, 0.5, 0.5)
        if held and heldColor then
            DrawEx.TextAlpha(font, held, 13, 0, y + 92, w, 20,
                heldColor[1], heldColor[2], heldColor[3], alpha, 0.5, 0.5)
        end
    end

    -- Warp entry crisp flash when TravelDrive transitions charging -> active
    if self.playerShip and self.playerShip:isValid() then
        local drive = self.playerShip:get(ConstructComponents.TravelDrive)
        local dState = drive and drive:getState() or "idle"
        if dState == "active" and self._prevDriveState == "charging" then
            self.warpFlash = 0.55
            if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.55) end
        end
        self._prevDriveState = dState
        if self.warpFlash and self.warpFlash > 0 then
            self.warpFlash = math.max(0, self.warpFlash - dt)
            local a = (self.warpFlash / 0.55) ^ 2
            DrawEx.SimpleRect(0, 0, w, h, Color(0.35, 0.85, 1.0, 0.22 * a))
        end
    end

    if not self:isHudVisible() then return end
    -- (The system and its hostility are top left: StatusPanel)
    local lines = {}
    -- The locked target, under the system line: who, how far, how hurt
    -- The target and the notifications go nearer the middle of the screen
    -- (below the reticle), the standing lines above the action bar
    if self.docked then
        local missing, cost = self:hullRepairQuote()
        local repair = missing > 0 and string.format("hull repair %s on the station screen", PlayerWallet.format(cost))
            or "Hull intact"
        table.insert(lines, { text = "Docked  ·  " .. repair, color = Color(0.6, 0.9, 1.0, 1.0) })
    elseif self:isTravelGame() then
        if self.driveJump and self.galaxy then
            table.insert(lines, { text = string.format("Jump drive  ·  %s in %ds  ·  J on the galaxy map cancels",
                self.galaxy.systems[self.driveJump.to].name, math.ceil(self.driveJump.time)), color = Color(0.6, 0.9, 1.0, 1.0) })
        end
        -- (Mining shows on the rock itself, UI/InteractMarkers; what blocks
        -- it goes to the log with the error sound: Meridian:blocked)
    end
    if self.arrivalGrace and not self.docked then
        table.insert(lines, { text = string.format("Arrival cover  %ds  ·  unseen while you hold still",
            math.ceil(self.arrivalGrace.left)), color = Color(0.7, 0.7, 1.0, 1.0) })
    end
    if self.cloak and self:isTravelGame() then
        local cfg = Config.game.cloak
        if self.cloak.active then
            table.insert(lines, { text = string.format("Cloaked  %.0fs  ·  X: decloak", self.cloak.charge),
                color = Color(0.7, 0.7, 1.0, 1.0) })
        elseif self.cloak.charge < cfg.maxCharge then
            table.insert(lines, { text = string.format("Cloak charging %d%%", math.floor(100 * self.cloak.charge / cfg.maxCharge)),
                color = Color(0.55, 0.55, 0.8, 1.0) })
        end
    end
    -- (the gravity well is on the flight ring: RadialFlightHud)
    -- (bounties and contracts are listed top left: StatusPanel)
    if self.course and #self.course > 0 then
        local names = {}
        for _, id in ipairs(self.course) do table.insert(names, self.galaxy.systems[id].name) end
        table.insert(lines, { text = "Course: " .. table.concat(names, " > "), color = Color(0.6, 0.9, 1.0, 1.0) })
    end
    -- Fixed non-overlapping vertical zones in the centre column:
    --   1. Center SDF RadialFlightHud (Shield left, Hull right, Speed bottom, Cloak top)
    --   2. Notifications / prompts: strictly inside the breathing lane below the radial HUD
    --      and above the compact 3D SensorHud radar
    --   3. Bottom status lines: anchored cleanly above the compact radar / weapon console
    local hudScale = math.max(0.7, math.min(1.3, h / 1080)) * GameState.ui.hudScale
    local lineSize = math.floor(16 * hudScale + 0.5) -- big enough to read at a glance
    local lineStep = math.floor(23 * hudScale)
    local notifStep = math.floor(20 * hudScale)
    -- The game's sensor HUD is up unless the scenario brings its own
    local liveSensorHud = not (self.scenario and self.scenario.hud)

    -- (They sit just over the action bar, so they are drawn after the UI:
    -- `drawStatusLines`, after `Gui:draw` has published live HudLanes bounds)
    self.statusLines = function()
        -- (No radar any more: the lines sit just over the action bar's row, which
        -- has the guns in it too: its padding, slots and a gap)
        local radarClearTop = h - (22 + 44 + 14) * hudScale
        local bottomCenterTop = HudLanes.bottomCenterTop()
        local bottom = bottomCenterTop
            and math.min(radarClearTop, bottomCenterTop - 10 * hudScale)
            or radarClearTop

        -- RadialFlightHud occupies the centre down to its speed readout (and
        -- active weapon range readout when visible)
        local radialBottom = HudLanes.centerRadialBottom()
            or require("UI.HmGui.Components.Hud.RadialFlightHud").bottomY(h, hudScale)
        local minTop = radialBottom + 8 * hudScale

        -- Cap bottom status lines so they stay strictly between the radial HUD
        -- bottom and the action bar / HarvestReadout top
        local maxStatusLines = math.min(#lines, math.max(0, math.floor((bottom - minTop) / math.max(1, lineStep))))
        local statusStart = #lines - maxStatusLines + 1
        local top = bottom - maxStatusLines * lineStep
        for i = 1, maxStatusLines do
            ---@type { text: string, color: ColorLike, alpha?: number }
            local line = lines[statusStart + i - 1]
            local lc = Color.from(line.color)
            DrawEx.TextAlpha(font, line.text, lineSize, 0, top + (i - 1) * lineStep, w, lineStep - 2,
                lc.r, lc.g, lc.b, 0.95 * (line.alpha or 1), 0.5, 0.5)
        end
    end

    -- Notices are in the log (MessageLogPanel); what must not be missed is a
    -- banner up top (Meridian:alert), and item gains are in AckAlertsPanel.
    local _ = notifStep

    -- (Signals are marked with the rest of what the overview lists:
    -- UI/InteractMarkers)
    if self:isTravelGame() and not self.docked and not liveSensorHud then
        self:drawIonTrails(w, h)
    end
    -- (No guides round the reticle: the markers in the view point the way)
    if self:isTravelGame() and not self.docked and not self.playerDead then
        -- What can be worked, opened or collected: marked in the view
        require("UI.InteractMarkers").draw(self, w, h)
        -- What F does, pinned on the thing it is done to
        require("UI.InteractPrompt").draw(self, w, h)
    else
        require("Input.UIMouse").overMarker = false
    end

    -- Credits, the hold and the standings are in the drawer (I, U, Y, K, P);
    -- the modules are on the action bar; Shield/Hull/Speed/Reticle are in RadialFlightHud.
end

end
