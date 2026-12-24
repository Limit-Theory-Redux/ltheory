-- Meridian domain controller: DockingAndMarket
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local FeedbackCue = D.FeedbackCue
    local ShipVoice = D.ShipVoice
    local Phase = D.Phase
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local EconomyComponents = D.EconomyComponents
    local RenderComponent = D.RenderComponent
    local AutoPilotSystem = D.AutoPilotSystem
    local BountyBoard = D.BountyBoard
    local ContractBoard = D.ContractBoard
    local Wanted = D.Wanted
    local Reputation = D.Reputation
    local PlayerWallet = D.PlayerWallet
    local PlayerCargo = D.PlayerCargo
    local PlayerFactories = D.PlayerFactories
    local MarketSystem = D.MarketSystem
    local MarketIntel = D.MarketIntel
    local Factions = D.Factions
    local Polities = D.Polities
    local FactionRanks = require("Modules.NPC.FactionRanks")
    local CameraImpulse = require("Modules.Cameras.Managers.CameraImpulse")
    local Copy = require("Shared.Copy")
    local Gatefire = require("Modules.Navigation.Managers.Gatefire")
    local Navigators = require("Modules.Navigation.Managers.Navigators")

    --- What a gate's prompt says of its fire: nothing while it is bright.
    ---@type table<string, string>
    local GATE_STATE = { guttering = "  ·  Gate guttering", ember = "  ·  Gate down to embers",
        dark = "  ·  Gate out" }

--- Docked at a realm's or clan's dock: the faction gear it owes the player,
--- into the hangar here. One notice for all of it, unless `quiet` (the
--- caller says so itself).
---@param quiet boolean|nil
---@return string[] names what was handed over
function Meridian:handOverFactionGear(quiet)
    local dock = self.docked
    if not dock or dock.outpost or not dock.key then return {} end
    ---@type string[]
    local names = {}
    for _, f in ipairs(FactionRanks:handOver(dock.faction, PlayerFactories:hangar(dock.key))) do
        names[#names + 1] = f.displayName
    end
    if #names > 0 and not quiet then
        self:alert("FACTION GEAR", string.format("%s gives you %s: in your storage here.", Factions.name(dock.faction),
            table.concat(names, ", ")), { 0.45, 0.95, 0.6 })
    end
    if #FactionRanks:owed(dock.faction) > 0 then
        self:notify("No room in storage here for the rest of your faction gear.", { 1.0, 0.75, 0.35 })
    end
    return names
end

--- A new rank with a faction: one notice, with the gear it brings (handed
--- over at once when docked there, else waiting at their docks).
---@param faction string
---@param rank integer
function Meridian:onFactionRankUp(faction, rank)
    local f = FactionRanks.gear(faction)[rank]
    local given = {}
    if self.docked and self.docked.faction == faction then given = self:handOverFactionGear(true) end
    local gear = ""
    if #given > 0 then
        gear = string.format(" %s is in your storage here.", table.concat(given, ", "))
    elseif f then
        gear = string.format(" A %s waits at their docks.", f.displayName)
    end
    self:alert("RANK", string.format("%s names you %s.%s", Factions.name(faction),
        FactionRanks:title(faction, rank) or "one of its own", gear), { 0.45, 0.95, 0.6 })
end

function Meridian:updatePlayerVisibility()
    if not self.npcs then return end
    local cloaked = self.cloak and self.cloak.active
    -- Deep in a gravity well the body's mass and glare hide the ship too
    local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
    local well = 1 - Config.game.gravityWells.masking * GravityWellSystem.depth
    -- Just arrived and holding still: nothing sees the ship yet (arrival grace)
    local unseen = self.docked ~= nil or self.arrivalGrace ~= nil
    local Deception = require("Modules.Constructs.Systems.Deception")
    self.npcs:setPlayerVisibility(unseen, (cloaked and Config.game.cloak.detection or 1) * well
        * Deception.signature(self), Deception.masked(self))
end

---@class (exact) MeridianInteraction
---@field kind string "undock", "dock", "refused", "gate", "slow" (in reach, too fast), "anomaly", "relight" (a gate that is out) or "closeRift"
---@field hold boolean|nil F is held to do it (`Config.ui.general.holdToConfirm`), not tapped
---@field key string the key that does it
---@field label string what it does
---@field sub string|nil a second line
---@field subColor number[]|nil its colour
---@field sub2 string|nil a third line
---@field sub2Color number[]|nil its colour
---@field position Position|NpcPoint|nil where to pin the prompt (nil: undocking)
---@field drop number|nil how much further under the thing to pin it (px at 1080p)
---@field enabled boolean|nil false: shown, but F does not do it (says why)
---@field dock StationDock|nil
---@field gate JumpGatePlacement|nil
---@field anomaly UnstableAnomaly|nil an unstable anomaly (UnstableAnomalies)

--- What the interact key (F) does now, nearest purpose first: undock; jump
--- through a gate in range; enter an unstable anomaly; close a rift; dock.
--- nil: nothing.
---@return MeridianInteraction|nil
function Meridian:interaction()
    if self.docked then
        return { kind = "undock", key = "F", label = "Undock", dock = self.docked, hold = true }
    end
    if not self.playerShip or self.jump or self.jumpDepart or self.playerDead then return nil end
    -- A gate: where it goes, how dangerous it is there and who holds it,
    -- on the gate itself (spooling: the count down)
    local spool = self.gateSpool
    local gate = spool and spool.gate or self:gateInRange()
    if gate then
        local dest = gate.destination
        local levels = Config.game.hostility.levels
        ---@type { name: string, color: number[] }
        local level = levels[dest.hostility] or levels[1]
        local held, heldColor = require("Modules.NPC.Polities"):describe(dest.id)
        local slow = self:slowEnoughForGate()
        local toll = Gatefire.toll(self.currentSystemId or 1, dest.id, self:playerHullClass(), Navigators.licensed())
        local it = {
            kind = spool and "spooling" or (slow and "gate" or "slow"), key = "F", gate = gate,
            position = gate.position,
            label = spool and string.format("Entering %s in %.1fs", dest.name, math.max(0, spool.left))
                or ((slow and "Hold to jump to " or "Jump to ") .. dest.name),
            hold = slow and not spool,
            sub = level.name .. " space" .. (GATE_STATE[Gatefire.state(self.currentSystemId or 1, dest.id)] or ""),
            subColor = level.color,
            sub2 = held,
            sub2Color = heldColor,
            enabled = slow and not spool,
        }
        if toll and toll > 0 then
            local booked = self:playerHullClass() == "C" and Gatefire.state(self.currentSystemId or 1, dest.id) ~= "bright"
            it.sub = it.sub .. (booked and "  ·  Passage " or "  ·  Toll ") .. PlayerWallet.format(toll)
        end
        local GateRaids = require("Modules.Navigation.Managers.GateRaids")
        local relit = GateRaids.relitIn(self, gate)
        if relit and not spool then
            local relight = Config.game.gatefire.raids.relight
            local ready = PlayerCargo:get():count(Gatefire.itemId()) >= relight.units
            it.kind, it.hold, it.enabled = ready and "relight" or "refused", ready or nil, ready
            it.label = ready and ("Hold to light the gate to " .. dest.name) or ("The gate to " .. dest.name .. " is out")
            it.sub = string.format("The Vesperate lights it in about %d min", math.max(1, math.ceil(relit / 60)))
            it.sub2 = string.format("%d Gatefire lights it now: pays %s", relight.units, PlayerWallet.format(relight.pay))
            it.sub2Color = { 1.0, 0.75, 0.35 }
        elseif not toll and not spool then
            it.kind, it.hold, it.enabled = "refused", nil, false
            it.label = "Jump to " .. dest.name
            it.sub2 = Gatefire.toll(self.currentSystemId or 1, dest.id, self:playerHullClass(), true)
                and "Too low on gatefire for a capital ship without a licensed navigator"
                or "Too low on gatefire for a capital ship"
            it.sub2Color = { 1.0, 0.45, 0.35 }
        elseif not slow and not spool then
            it.sub2, it.sub2Color = "Drop out of warp and slow down first", { 1.0, 0.75, 0.35 }
        end
        return it
    end
    local Proctors = require("Modules.NPC.Proctors")
    local waits, stray = Proctors.asking(self), Navigators.stray()
    if waits and stray then
        return { kind = "handOver", key = "F", hold = true, label = "Hold to hand over " .. stray.name,
            position = Proctors.records[1] and Proctors.records[1].body:getPos() or nil,
            sub = string.format("%s waits %ds more", Proctors.name or "The Proctor", math.ceil(waits)),
            subColor = { 1.0, 0.75, 0.35 },
            sub2 = "The Vesperate pays " .. PlayerWallet.format(Proctors.reward(stray)),
            sub2Color = { 0.80, 0.66, 1.00 } }
    end
    local UnstableAnomalies = require("Modules.Exploration.Managers.UnstableAnomalies")
    local anom = UnstableAnomalies:inRange(self:shipPosition())
    if anom then
        return { kind = "anomaly", key = "F", anomaly = anom, position = anom.position, hold = true,
            label = "Hold to enter the anomaly", sub = string.format("To %s  ·  %s space", anom.destName, anom.destHostilityName),
            subColor = { 0.68, 0.50, 1.00 } }
    end
    local Rifts = require("Modules.Exploration.Managers.Rifts")
    local rift = Rifts.at(self:shipPosition())
    local harrow = self:harrowJobInfo()
    if rift and self:toolMountOfKind("harrow") and not (harrow and harrow.reverse) then
        return { kind = "closeRift", key = "F", position = rift.position, hold = true,
            drop = 44, -- (clear of what its label says of the harrow)
            label = "Hold to close the rift", sub = "The Vesperate pays "
                .. PlayerWallet.format(Rifts.payFor(rift)),
            subColor = { 0.80, 0.66, 1.00 } }
    end
    local dock, refused, viaBerth = self:dockInRange()
    if dock then
        local CapitalBerths = require("Modules.Exploration.Managers.CapitalBerths")
        local berth = viaBerth and CapitalBerths.berthForDock(dock) or nil
        local label = berth and ("Dock at Capital Berth — " .. dock.label) or ("Dock at " .. dock.label)
        local sub = berth and "Exterior capital berth · transfer drones standing by" or nil
        return {
            kind = "dock",
            key = "F",
            dock = dock,
            position = berth and berth.position or dock.position,
            label = label,
            sub = sub,
            subColor = berth and { 0.32, 0.90, 0.84 } or nil,
        }
    elseif refused then
        return { kind = "refused", key = "F", dock = refused, position = refused.position,
            label = "Dock at " .. refused.label, sub = self:dockRefusal(refused) or "Docking refused",
            subColor = { 1.0, 0.45, 0.35 }, enabled = false }
    end
    return nil
end

--- The interact key (F): do what `interaction` says.
function Meridian:interact()
    local it = self:interaction()
    if not it then return end
    if it.kind == "undock" then
        self:undockPlayer()
    elseif it.kind == "gate" and it.gate then
        self:spoolGate(it.gate)
    elseif it.kind == "slow" then
        self:notify("Too fast for the gate: drop out of warp speed and slow down.", { 1.0, 0.75, 0.35 })
    elseif it.kind == "anomaly" and it.anomaly then
        require("Modules.Exploration.Managers.UnstableAnomalies"):enter(self, it.anomaly)
    elseif it.kind == "relight" and it.gate then
        require("Modules.Navigation.Managers.GateRaids").relightWith(self, it.gate)
    elseif it.kind == "handOver" then
        require("Modules.NPC.Proctors").handOver(self)
    elseif it.kind == "closeRift" then
        self:toggleHarrow(nil, true)
    elseif it.kind == "dock" and it.dock then
        self:dockPlayer(it.dock)
        self:autosave()
    elseif it.kind == "refused" and it.gate then
        self:spoolGate(it.gate) -- (says why not)
    elseif it.kind == "refused" and it.dock then
        self:notify(self:dockRefusal(it.dock) or "Docking refused.", { 1.0, 0.4, 0.3 })
        ShipVoice.play("docking_denied")
    end
end

--- The station the player can dock at now: the nearest one in range whose
--- owner isn't hostile to the player. Second result: the nearest in range
--- that refuses (to say why). Third result: true if capturing via exterior Capital Berth.
---@return StationDock|nil dock, StationDock|nil refused, boolean viaBerth
function Meridian:dockInRange()
    local places = self.npcs and self.npcs.places
    if not places or not places.docks or not self.playerShip then return nil, nil, false end
    local pos = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    local CapitalBerths = require("Modules.Exploration.Managers.CapitalBerths")
    local isCap = CapitalBerths.isCapitalHull()
    local best, refused, bestDist, bestViaBerth = nil, nil, math.huge, false
    for _, dock in ipairs(places.docks) do
        if dock.entity:isValid() then
            local d = pos:distance(dock.position)
            local inMain = d <= dock.radius * Config.game.docking.rangeFactor
            local berth = CapitalBerths.berthForDock(dock)
            local dBerth = berth and pos:distance(berth.position) or math.huge
            local inBerth = berth ~= nil and dBerth <= berth.captureRadius
            local effDist = math.min(d, dBerth)
            if (inMain or inBerth) and effDist < bestDist then
                if self:dockRefusal(dock) then
                    refused = dock
                else
                    best, bestDist = dock, effDist
                    bestViaBerth = inBerth or (isCap and berth ~= nil)
                end
            end
        end
    end
    return best, refused, bestViaBerth
end

--- Whether a station turns the player away, and why: its owner is hostile,
--- or the player is wanted here (Config.game.wanted: a fine they cannot pay,
--- or too many stars). Nil: welcome. The pirates ask no questions, and an
--- outpost is the player's own.
---@param dock StationDock
---@return string|nil reason
function Meridian:dockRefusal(dock)
    if dock.outpost or dock.faction == Factions.Player or dock.faction == Polities.PLAYER then return nil end
    -- A hideout: open to the pirates' friends, and to anyone the law here
    -- is after
    if dock.hideout then
        if Reputation:isHostile(dock.faction) and Wanted:stars() < 1 then
            return "The pirates won't let you in: they don't trust you. Crimes earn their trust; being wanted here gets you in."
        end
        return nil
    end
    if Reputation:isHostile(dock.faction) then
        return Factions.name(dock.faction) .. " refuse you docking."
    end
    if Factions.isPirate(dock.faction) then return nil end
    local stars = Wanted:stars()
    if stars >= Config.game.wanted.refuseAt then
        return string.format("Wanted (%d stars): the stations here refuse you. Lie low, leave, or bribe a pirate.", stars)
    end
    if stars >= 1 and not PlayerWallet:has(Wanted:fine()) then
        return string.format("Wanted: docking means paying your fine of %s, and you cannot.",
            PlayerWallet.format(Wanted:fine()))
    end
    return nil
end

--- Dock the player's ship (Legacy Dockable:addDocked): inside the station,
--- hidden, out of reach; hull and shields repaired; the camera orbits the
--- station. Smoothly fades to black before opening the station screen unless
--- `instant` is true (e.g. restoring a docked save).
---@param dock StationDock
---@param instant boolean|nil
function Meridian:dockPlayer(dock, instant)
    if instant then
        self:completeDockPlayer(dock)
        return
    end
    if self.dockFade or self.docked then return end
    CameraImpulse.reset()
    FeedbackCue.emit("dock_engage")
    self:startDockFade("dock", dock.label or "Station", function()
        self:completeDockPlayer(dock)
    end)
end

---@param dock StationDock
function Meridian:completeDockPlayer(dock)
    if not self.flow:to(Phase.Docked, dock.label) then return end
    CameraImpulse.reset()
    -- The travel drive cannot stay engaged (nor the ship passing through
    -- things) inside a station
    require("Modules.Constructs.Systems.TravelDriveSystem"):reset(self.playerShip)
    if self.cloak.active then self:setCloak(false) end
    require("Modules.Sensors.MeridianSensors"):clearPulseExposure()
    AutoPilotSystem:disengage(self.playerShip)
    self.course = nil
    local rb = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    rb:setKinematic(true)
    rb:setPos(Position(dock.position.x, dock.position.y, dock.position.z))
    local render = self.playerShip:get(RenderComponent)
    if render then render:setVisible(false) end
    local targetable = self.playerShip:get(ConstructComponents.Targetable)
    if targetable then targetable:setEnabled(false) end
    if self.playerBattery then self.playerBattery:setAIActive(false) end

    -- Shields recharge free at a station; the hull costs (R, repairHull)
    local defense = self.playerShip:get(ConstructComponents.Defense)
    if defense then defense:setCurrentShield(defense:getMaxShield()) end

    self.docked = dock
    require("Modules.Constructs.Systems.Deception").rearm(self)
    require("Modules.Constructs.Managers.CarrierBays").refill(self)
    require("Modules.NPC.Renown"):resetStreak()
    -- What was picked up out there stays out there: the loot cards close
    require("UI.HmGui.Views.Gameplay.AckAlertsPanel").clear()
    ShipVoice.play("docking_complete", { skipCue = true })
    self:updatePlayerVisibility()
    self:setOrbitFocus(dock.entity, self:orbitDistances(dock.radius))
    -- (not as a game starts or loads in a dock: the welcome comes first)
    if not self.startingUp then self:logMessage("Docked. Shields recharged.", { 0.6, 0.9, 1.0 }) end
    -- Wanted here: a lawful station takes the fine first (dockRefusal
    -- made sure it can be paid)
    if not Factions.isPirate(dock.faction) and not dock.hideout and not dock.outpost
        and dock.faction ~= Polities.PLAYER and Wanted:stars() >= 1 then
        local fine = Wanted:fine()
        if PlayerWallet:remove(fine, "Fine") then
            Wanted:clear()
            self:notify(string.format("Fine of %s paid: you are no longer wanted here.", PlayerWallet.format(fine)),
                { 1.0, 0.75, 0.35 })
        end
    end
    if Factions.isLawful(dock.faction) and not dock.hideout and not self.startingUp then
        Navigators.notice(self, Config.game.navigators.noticedBy.dock)
    end
    -- Bounty vouchers are cashed at any station that is not a pirate's,
    -- and never for a captain flying the Black Flag
    if require("Modules.NPC.PlayerFaction"):isPirate() then
        if #BountyBoard.vouchers > 0 then
            self:notify("No realm pays a pirate's bounty vouchers.", { 1.0, 0.5, 0.35 })
        end
    elseif not Factions.isPirate(dock.faction) and not dock.hideout and not dock.outpost and #BountyBoard.vouchers > 0 then
        local n, credits = BountyBoard:voucherTotal()
        self:notify(string.format("%d bounty voucher%s worth %s to cash: the Bounties tab.", n, n == 1 and "" or "s",
            PlayerWallet.format(credits)), { 1.0, 0.85, 0.35 })
    end
    -- Faction gear earned with the owner since the last visit
    self:handOverFactionGear()
    -- Station contracts to hand in here
    local due = 0
    for _, k in ipairs(ContractBoard.contracts) do
        if ContractBoard:canDeliver(self, dock, k) then due = due + 1 end
    end
    if due > 0 then
        local tabLabel = Copy.stationTabLabel("contracts", dock.hideout and true or false)
        self:notify(string.format("%s can be handed in here: the %s tab.",
            Copy.plural(due, "contract"), tabLabel), { 0.45, 0.95, 0.6 })
    end
    self:recordMarketIntel()
    -- The station's own screen: its market, its production and the way out
    self:openStationScreen()
end

--- Where the market moves the player's goods: the hangar at the station
--- being traded with, and the ship's hold. Set once, before any trading.
function Meridian:connectMarket()
    MarketSystem:setPlayerAccess({
        hangar = function(key) return key and PlayerFactories:hangar(key) or nil end,
        cargo = function() return PlayerCargo:get() end,
    })
end

--- This system's stations by key, for the market and the player's lines.
---@return Entity[] stations, table<Entity, string> keys
function Meridian:marketStations()
    ---@type Entity[]
    local stations = {}
    ---@type table<Entity, string>
    local keys = {}
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key and dock.entity:isValid() then
            stations[#stations + 1] = dock.entity
            keys[dock.entity] = dock.key
        end
    end
    return stations, keys
end

--- What the player knows of this system's books, written down so the markets
--- of nearby systems can be read from the station screen later.
function Meridian:recordMarketIntel()
    require("Modules.Exploration.Managers.SystemSurveyLog"):recordSystemVisit(self)
    local places = self.npcs and self.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key and dock.entity:isValid() then
            local book = dock.entity:get(EconomyComponents.OrderBook)
            if book then
                MarketIntel:record(dock.key, self.currentSystemId or 1, dock.label,
                    book, self.simTime or 0)
            end
        end
    end
end

--- Take one of the player's other ships, parked at this station. The ship
--- being flown is left here with its fittings in it, and the one taken comes
--- with whatever is in its own mounts and slots: a fit belongs to a ship, so
--- nothing moves between them (`PlayerFleet`).
---@param ship PlayerShip
---@return boolean taken
function Meridian:flyShip(ship)
    if not ship then return false end
    if not self.docked then
        self:notify("Ships are changed at a station.", { 1.0, 0.7, 0.3 })
        return false
    end
    -- The button that calls this is drawn by the station screen, and the
    -- change destroys the ship the screen is reading: it happens on the next
    -- simulation step instead, with the screen between frames.
    self.pendingShipChange = { ship = ship }
    return true
end

--- Make a ship of a hull in this station's hangar and fly it. The hull item
--- is spent, the new ship has nothing in it, and the ship being flown stays
--- here with its fit.
---@param hull HullDefinition
---@return boolean commissioned
function Meridian:commissionHull(hull)
    if not hull then return false end
    if not self.docked then
        self:notify("A hull is fitted out at a station.", { 1.0, 0.7, 0.3 })
        return false
    end
    self.pendingShipChange = { hull = hull }
    return true
end

end
