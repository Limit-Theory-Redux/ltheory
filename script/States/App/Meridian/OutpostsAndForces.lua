-- Meridian domain controller: OutpostsAndForces
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local ShipVoice = D.ShipVoice
    local CoreComponentsAll = D.CoreComponentsAll
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local PlayerStations = D.PlayerStations
    local BountyBoard = D.BountyBoard
    local ContractBoard = D.ContractBoard
    local Attrition = D.Attrition
    local Manifests = D.Manifests
    local Wanted = D.Wanted
    local StolenGoods = D.StolenGoods
    local PlayerForces = D.PlayerForces
    local LunarOps = D.LunarOps
    local Logistics = require("Modules.Economy.Managers.Logistics")
    local LootSystem = D.LootSystem
    local SalvageSites = D.SalvageSites
    local LootData = D.LootData
    local Items = D.Items
    local PlayerWallet = D.PlayerWallet
    local PlayerCargo = D.PlayerCargo
    local PlayerFactories = D.PlayerFactories
    local MarketSystem = D.MarketSystem
    local AsteroidOre = D.AsteroidOre
    local Factions = D.Factions
    local NpcSystem = D.NpcSystem or require("Modules.NPC.NpcLifecycle")
    local GunshipRecipe = D.GunshipRecipe
    local ArmedShipBuilder = D.ArmedShipBuilder
    local WeaponBattery = D.WeaponBattery
    local HullSizeClass = require("Shared.Helpers.HullSizeClass")

------------------------------------------------------------------------------
-- An outpost's defences: an armed platform beside it. The station is safe;
-- its guns can fall, and are repaired or rebuilt at the station.
------------------------------------------------------------------------------

--- Build an outpost's defence platform, unless it was shot down (then it
--- waits for a rebuild). Its hull and shields are the record's, as saved.
---@param entry OutpostEntry
function Meridian:buildOutpostDefense(entry)
    local record = entry.record
    record.defense = record.defense or {}
    if record.defense.destroyed or not self.weaponCombat or not self.constructManager then return end
    local cfg = Config.game.outposts.defense
    local rbCmp = entry.entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return end
    local p, radius = body:getPos(), body:getBoundingRadius()
    local position = Position(p.x + radius * cfg.offset, p.y, p.z)
    ---@type GunshipStats
    local defenseStats = {
        maxHealth = cfg.maxHealth,
        maxShield = cfg.maxShield,
        shieldRegen = cfg.shieldRegen,
        sizeClass = cfg.sizeClass,
        archetype = "defensePlatform",
    }
    local ok, construction = pcall(function()
        return ArmedShipBuilder:build(GunshipRecipe.build(1000003 * record.id + 29, Factions.Player, defenseStats), {
            constructManager = self.constructManager,
            shipConfig = { position = position, scale = cfg.scale, isKinematic = true },
        })
    end)
    if not ok then
        Log.Error("Outpost %s: its defences could not be built: %s", record.name, tostring(construction))
        return
    end
    construction.shipBody:setCollidable(true)
    local ship = construction.ship
    ship:add(ConstructComponents.Targetable(Factions.Player,
        HullSizeClass.resolve(cfg.sizeClass, Enums.Target.SizeClass.Large)))
    local battery = self.weaponCombat:addBattery(WeaponBattery(construction, {
        name = record.name .. " defenses",
        aiActive = true,
        team = Factions.Player,
        hostileTeams = Factions.hostileTeams(Factions.Player),
    }))
    -- As saved: a battered platform comes back battered
    local health = ship:get(CoreComponentsAll.Health)
    local defense = ship:get(ConstructComponents.Defense)
    if health and record.defense.hull then
        health:setCurrentHealth(math.max(1, math.min(record.defense.hull, health:getMaxHealth())))
    end
    local savedShield = record.defense.shield
    if defense and savedShield then
        defense:setCurrentShield(math.min(savedShield, defense:getMaxShield()))
    end
    local r, g, b = Factions.color(Factions.Player)
    local label = { entity = ship, label = record.name .. " Defenses", color = { r, g, b }, category = "station" }
    table.insert(self.labeledEntities, label)
    entry.defense = { handle = construction.shipHandle, entity = ship, battery = battery, label = label }
end

--- Take an outpost's platform out of the scene (a jump, or a wreck cleared).
---@param entry OutpostEntry
function Meridian:removeOutpostDefense(entry)
    local d = entry.defense
    if not d then return end
    entry.defense = nil
    for i = #(self.labeledEntities or {}), 1, -1 do
        if self.labeledEntities[i] == d.label then table.remove(self.labeledEntities, i) end
    end
    if d.battery then d.battery:setAIActive(false) end
    if self.player and self.player:getOrbitTarget() == d.entity then self.player:setOrbitTarget(nil) end
    if self.constructManager and d.handle then self.constructManager:destroy(d.handle) end
end

--- Each frame: the platforms' shields recharge, their state is kept on the
--- records (what a save writes), and one shot down goes after its wreck.
---@param dt number
function Meridian:updateOutpostDefenses(dt)
    -- Activity-linked NPC docking bonuses and recurring operating upkeep
    PlayerStations:updateEconomy(dt)

    for _, entry in ipairs(self.playerStationEntities or {}) do
        local d = entry.defense
        if d then
            if d.wreck then
                d.wreck = d.wreck - dt
                if d.wreck <= 0 then self:removeOutpostDefense(entry) end
            elseif d.entity:isValid() then
                local health = d.entity:get(CoreComponentsAll.Health)
                local defense = d.entity:get(ConstructComponents.Defense)
                if defense then defense:update(dt) end
                local state = entry.record.defense or {}
                entry.record.defense = state
                state.hull = health and health:getCurrentHealth() or state.hull
                state.shield = defense and defense:getCurrentShield() or state.shield
                if health and health:isDestroyed() then
                    state.destroyed, state.hull, state.shield = true, 0, 0
                    if d.battery then d.battery:setAIActive(false) end
                    d.wreck = Config.game.npc.wreckTime
                    self:alert("OUTPOST", string.format("%s: its defenses have been destroyed. Rebuild them there.",
                        entry.record.name), { 1.0, 0.4, 0.3 })
                    ShipVoice.play("outpost_defense_down")
                end
            end
        end
    end
end

------------------------------------------------------------------------------
-- The player's crew & forces (PlayerForces): combat units (drones, hired
-- mercenaries) and autonomous industrial crew (miners, traders, station crew,
-- harvesters), flown as live NPC ships in-system, and working in the
-- background while the player is in another star system.
------------------------------------------------------------------------------

--- Where an outpost is, for its units.
---@param key string
---@return Position|nil position, number radius
function Meridian:outpostPlace(key)
    local entry = self:outpostEntry(key)
    local rbCmp = entry and entry.entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return nil, 0 end
    return body:getPos(), body:getBoundingRadius()
end

--- Where any home base (player outpost OR NPC station in the current system) is.
---@param key string
---@return Position|nil position, number radius, StationDock|nil dock
function Meridian:basePlace(key)
    if not key then return nil, 0, nil end
    ---@type StationDock|nil
    local dockMatch
    for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
        if dock.key == key and dock.entity and dock.entity:isValid() then
            dockMatch = dock
            break
        end
    end
    local p, r = self:outpostPlace(key)
    if p then return p, r, dockMatch end
    if dockMatch then
        return dockMatch.position, dockMatch.radius or 0.5, dockMatch
    end
    return nil, 0, nil
end

--- Human-readable name for any station/outpost key (works across systems).
---@param key string|nil
---@return string
function Meridian:baseName(key)
    if not key then return "Unknown base" end
    local outpost = PlayerStations:byKey(key)
    if outpost and outpost.name then return outpost.name end
    for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
        if dock.key == key and dock.label then return dock.label end
    end
    local sysStr, idxStr = tostring(key):match("^(%d+):(%d+)$")
    if sysStr then
        local sys = self.galaxy and self.galaxy.systems and self.galaxy.systems[tonumber(sysStr)]
        if sys and sys.name then
            return string.format("%s Station %s", sys.name, idxStr)
        end
    end
    return tostring(key)
end

--- Stations and outposts eligible as a crew home base (all dockable bases in
--- the current system plus all player-owned outposts across the galaxy).
---@return { key: string, systemId: integer, label: string, isOutpost: boolean, room: integer }[]
function Meridian:availableBases()
    ---@type { key: string, systemId: integer, label: string, isOutpost: boolean, room: integer }[]
    local list = {}
    ---@type table<string, boolean>
    local seen = {}
    local curSys = self.currentSystemId or 1
    for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
        if dock.key and not seen[dock.key] and dock.entity and dock.entity:isValid() then
            local ok = (not dock.hideout or self.docked == dock)
                and not Factions.isHostile(dock.faction, Factions.Player)
            if ok then
                seen[dock.key] = true
                list[#list + 1] = {
                    key = dock.key,
                    systemId = curSys,
                    label = dock.label or self:baseName(dock.key),
                    isOutpost = dock.outpost ~= nil,
                    room = PlayerForces:room(dock.key),
                }
            end
        end
    end
    for _, st in ipairs(PlayerStations:all()) do
        local k = PlayerStations.keyOf(st.id)
        if not seen[k] then
            seen[k] = true
            local sys = self.galaxy and self.galaxy.systems and self.galaxy.systems[st.systemId]
            local suffix = (sys and sys.name and st.systemId ~= curSys) and (" (" .. sys.name .. ")") or ""
            list[#list + 1] = {
                key = k,
                systemId = st.systemId or curSys,
                label = (st.name or k) .. suffix,
                isOutpost = true,
                room = PlayerForces:room(k),
            }
        end
    end
    return list
end

--- The round a combat unit flies: four points about its home base (guard),
--- every outpost/station in the system (patrol), or close escort around player.
---@param unit PlayerUnit
---@return NpcPoint[] positions
function Meridian:unitNodes(unit)
    ---@type NpcPoint[]
    local nodes = {}
    ---@param key string
    ---@param reach number
    local function around(key, reach)
        local p, radius = self:basePlace(key)
        if not p then return end
        local r = math.max(reach, radius * 5.0 + 2.5)
        -- Each unit starts its round at a different quarter, so they spread out
        for i = 0, 3 do
            local a = (i + unit.id) * math.pi / 2
            nodes[#nodes + 1] = { x = p.x + math.cos(a) * r, y = p.y, z = p.z + math.sin(a) * r }
        end
    end
    -- Sent with a crew by a Security chief: around that crew's ship
    local wardId = unit.ward --[[@as integer|nil]]
    local ward = wardId and self.forceRecords and self.forceRecords[wardId]
    if ward and not NpcSystem:isRemoved(ward) and ward.entity:isValid() then
        local rbCmp = ward.entity:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        if body then
            local p = body:getPos()
            for i = 0, 3 do
                local a = (i + unit.id) * math.pi / 2
                nodes[#nodes + 1] = { x = p.x + math.cos(a) * 0.35, y = p.y + 0.05, z = p.z + math.sin(a) * 0.35 }
            end
            return nodes
        end
    end
    if unit.order == PlayerForces.Order.Escort then
        local p = self:shipPosition()
        if p then
            local r = 0.45
            for i = 0, 3 do
                local a = (i + unit.id) * math.pi / 2
                nodes[#nodes + 1] = { x = p.x + math.cos(a) * r, y = p.y + 0.06, z = p.z + math.sin(a) * r }
            end
            return nodes
        end
    end
    if unit.order == PlayerForces.Order.Patrol then
        for _, entry in ipairs(self.playerStationEntities or {}) do
            local p, radius = self:outpostPlace(PlayerStations.keyOf(entry.record.id))
            if p then
                local a = unit.id * 1.7
                local r = math.max(Config.game.forces.guardRadius, radius * 5.5 + 2.5)
                nodes[#nodes + 1] = { x = p.x + math.cos(a) * r, y = p.y, z = p.z + math.sin(a) * r }
            end
        end
        if #nodes < 2 then
            for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
                if dock.position and not dock.hideout and not Factions.isHostile(dock.faction, Factions.Player) then
                    local a = unit.id * 1.7
                    local r = math.max(Config.game.forces.guardRadius, (dock.radius or 0.5) * 5.5 + 2.5)
                    nodes[#nodes + 1] = { x = dock.position.x + math.cos(a) * r, y = dock.position.y, z = dock.position.z + math.sin(a) * r }
                end
            end
        end
        if #nodes > 1 then return nodes end
        nodes = {}
    end
    around(unit.homeKey, Config.game.forces.guardRadius)
    return nodes
end

--- Alternating wingman formation slot beside a guarded charge.
---@param index integer
---@return NpcPoint
local function escortSlot(index)
    local n = math.max(1, index)
    local side = (n % 2 == 1) and -1 or 1
    local row = math.ceil((n % 6 == 0 and 6 or n % 6) / 2)
    return { x = side * 0.45 * row, y = 0.08, z = 0.35 * row }
end

--- Dynamic escort charge for a PlayerForces combat unit: its Security Chief
--- ward crew ship when assigned and live, or the player ship on Escort order.
---@param unit PlayerUnit
---@return NpcContact|nil
function Meridian:unitEscortCharge(unit)
    local wardId = unit.ward --[[@as integer|nil]]
    local ward = wardId and self.forceRecords and self.forceRecords[wardId]
    if ward and NpcSystem:isAlive(ward) and ward.entity and ward.entity:isValid() then
        return ward
    end
    if unit.order == PlayerForces.Order.Escort then
        return self.npcs and self.npcs.player or nil
    end
    return nil
end

--- Patrol / guard / hold waypoints for a live PlayerArmy warship based on its
--- temporary tactical wheel order or standing fleet order.
---@param fleet ArmyFleet|nil
---@param ship ArmyShip|nil
---@param tacticalOrder string|nil
---@param anchorPos NpcPoint
---@return NpcPoint[]
function Meridian:armyNodes(fleet, ship, tacticalOrder, anchorPos)
    ---@type NpcPoint[]
    local nodes = {}
    local seedId = (ship and ship.id) or (fleet and fleet.id) or 1
    local order = tacticalOrder or (fleet and fleet.order) or "idle"
    local guardRadius = Config.game.forces.guardRadius

    ---@param p Position|NpcPoint
    ---@param radius number
    local function addRing(p, radius)
        local r = math.max(guardRadius, radius * 5.0 + 2.5)
        for i = 0, 3 do
            local a = (i + seedId) * math.pi / 2
            nodes[#nodes + 1] = { x = p.x + math.cos(a) * r, y = p.y, z = p.z + math.sin(a) * r }
        end
    end

    if order == "raid" or order == "invade" then
        for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
            if dock.position and Factions.isHostile(dock.faction, Factions.Player) then
                local a = seedId * 1.7
                local r = math.max(guardRadius, (dock.radius or 0.5) * 5.5 + 2.5)
                nodes[#nodes + 1] = { x = dock.position.x + math.cos(a) * r, y = dock.position.y, z = dock.position.z + math.sin(a) * r }
            end
        end
        if #nodes < 2 then
            for _, gate in ipairs(self.npcs and self.npcs.places and self.npcs.places.gates or {}) do
                if gate.position then
                    local a = seedId * 1.3
                    nodes[#nodes + 1] = { x = gate.position.x + math.cos(a) * 1.8, y = gate.position.y, z = gate.position.z + math.sin(a) * 1.8 }
                end
            end
        end
        if #nodes > 0 then return nodes end
    end

    if order == "patrol" then
        for _, entry in ipairs(self.playerStationEntities or {}) do
            local p, radius = self:outpostPlace(PlayerStations.keyOf(entry.record.id))
            if p then
                local a = seedId * 1.7
                local r = math.max(guardRadius, radius * 5.5 + 2.5)
                nodes[#nodes + 1] = { x = p.x + math.cos(a) * r, y = p.y, z = p.z + math.sin(a) * r }
            end
        end
        if #nodes < 2 then
            for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
                if dock.position and not dock.hideout and not Factions.isHostile(dock.faction, Factions.Player) then
                    local a = seedId * 1.7
                    local r = math.max(guardRadius, (dock.radius or 0.5) * 5.5 + 2.5)
                    nodes[#nodes + 1] = { x = dock.position.x + math.cos(a) * r, y = dock.position.y, z = dock.position.z + math.sin(a) * r }
                end
            end
        end
        if #nodes < 2 then
            for _, gate in ipairs(self.npcs and self.npcs.places and self.npcs.places.gates or {}) do
                if gate.position then
                    local a = seedId * 1.3
                    nodes[#nodes + 1] = { x = gate.position.x + math.cos(a) * 1.8, y = gate.position.y, z = gate.position.z + math.sin(a) * 1.8 }
                end
            end
        end
        if #nodes > 0 then return nodes end
    end

    -- Garrison, guard, idle, or fallback: orbit friendly outpost, friendly dock, or anchor
    for _, entry in ipairs(self.playerStationEntities or {}) do
        local p, radius = self:outpostPlace(PlayerStations.keyOf(entry.record.id))
        if p then
            addRing(p, radius)
            return nodes
        end
    end
    for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
        if dock.position and not dock.hideout and not Factions.isHostile(dock.faction, Factions.Player) then
            addRing(dock.position, dock.radius or 0.5)
            return nodes
        end
    end
    local fallback = anchorPos or self:shipPosition() or { x = 0, y = 0, z = 0 }
    addRing(fallback, 0.5)
    return nodes
end

--- Fly one unit: an NPC ship of its role near its home station/outpost, with
--- its order as its job and its hull and shields as last seen.
---@param unit PlayerUnit
---@return NpcRecord|nil record
function Meridian:spawnUnit(unit)
    if not self.npcs or not self:isTravelGame() then return nil end
    local home, radius = self:basePlace(unit.homeKey)
    if not home then
        if unit.order == PlayerForces.Order.Escort then
            home = self:shipPosition()
            radius = 0.25
        end
        if not home then
            Log.Warn("Forces: %s has no home base in this system (%s)", unit.name, tostring(unit.homeKey))
            return nil
        end
    end
    local role = PlayerForces.roleOf(unit.kind)
    local a = unit.id * 2.39996
    local r = math.max(0.35, (radius or 0.4) * 2.2)
    local spot = { x = home.x + math.cos(a) * r, y = home.y + (radius or 0.4) * 0.5, z = home.z + math.sin(a) * r }
    -- A Lunar Extraction Crew anchors off the moon holding the mineral that
    -- pays best at home (its lance drawn: Meridian:updateLunarBeams)
    ---@type Entity|nil
    local lunarMoon
    if unit.kind == PlayerForces.Kind.Lunar then
        local post, moon = self:lunarPost(LunarOps.best(unit.systemId, unit.homeKey, unit.id), unit.id)
        if not post then return nil end
        spot, lunarMoon = post, moon
    end
    local record = self.npcs:spawn(role, spot, 7919 * unit.id + 101)
    if not record then return nil end
    record.unit = unit
    record.label = unit.name
    record.lunarMoon = lunarMoon
    if PlayerForces.isCombat(unit.kind) then
        record.assignment = {
            escort = function() return self:unitEscortCharge(unit) end,
            nodes = function() return self:unitNodes(unit) end,
            slot = escortSlot(unit.id),
        }
    end
    local health = record.entity:get(CoreComponentsAll.Health)
    local defense = record.entity:get(ConstructComponents.Defense)
    if health and unit.hull then health:setCurrentHealth(math.max(1, math.min(unit.hull, health:getMaxHealth()))) end
    local savedShield = unit.shield
    if defense and savedShield then defense:setCurrentShield(math.min(savedShield, defense:getMaxShield())) end
    self.forceRecords = self.forceRecords or {}
    self.forceRecords[unit.id] = record
    return record
end

--- What the crews' background work tells the player: losses as alerts.
---@param events { alert?: string, text: string }[]
function Meridian:crewEvents(events)
    for _, ev in ipairs(events) do
        if ev.alert then
            self:alert(ev.alert, ev.text, { 1.0, 0.4, 0.3 })
            ShipVoice.play("crew_lost")
        else
            self:logMessage(ev.text, { 0.55, 0.92, 0.78 })
        end
    end
end

--- The player's units in this system (plus any escorts following the player).
--- Their background work is settled to now (the part of a payday since the last).
function Meridian:spawnPlayerForces()
    self.forceRecords = {}
    local sysId = self.currentSystemId or 1
    local now = self.simTime or 0
    PlayerForces.galaxy = self.galaxy
    self:crewEvents(PlayerForces:workSystem(sysId, now))
    PlayerForces:markLive(sysId, now)

    ---@type table<integer, boolean>
    local spawned = {}
    for _, unit in ipairs(PlayerForces:inSystem(sysId)) do
        spawned[unit.id] = true
        -- A harvester gone to another system's gas isn't here
        if not PlayerForces.isAway(unit) then self:spawnUnit(unit) end
    end
    for _, unit in ipairs(PlayerForces:escorts()) do
        if not spawned[unit.id] then
            unit.systemId = sysId
            self:spawnUnit(unit)
        end
    end
    self.armyRecords = {}
    self:syncArmyShips()
end

--- Spawn live 3D warships in-system for any PlayerArmy fleet currently
--- stationed (not in transit) in the player's current star system.
function Meridian:syncArmyShips()
    if not self.npcs then return end
    local PlayerArmy = require("Modules.NPC.PlayerArmy")
    local PlayerFaction = require("Modules.NPC.PlayerFaction")
    local sysId = self.currentSystemId or 1
    self.armyRecords = self.armyRecords or {}

    ---@type table<integer, boolean>
    local activeIds = {}
    local fleets = PlayerArmy:fleetsInSystem(sysId)
    local namePrefix = PlayerFaction.founded and (PlayerFaction.name .. " ") or ""
    local anchorPos = self:shipPosition() or { x = 0, y = 0, z = 0 }
    ---@type integer
    local count = 0
    local MAX_LIVE = 8

    for _, fleet in ipairs(fleets) do
        for _, ship in ipairs(fleet.ships) do
            if ship.hp > 0 and count < MAX_LIVE then
                count = count + 1
                activeIds[ship.id] = true
                local existing = self.armyRecords[ship.id]
                local existingLive = existing and not NpcSystem:isRemoved(existing)
                    and existing.entity and existing.entity:isValid()
                if existingLive then
                    existing.armyShip = ship
                    existing.armyFleet = fleet
                else
                    local c = count --[[@as integer]]
                    local angle = (c * 2.39996)
                    local dist = 1.6 + (c % 3) * 0.5
                    local spot = {
                        x = anchorPos.x + math.cos(angle) * dist,
                        y = anchorPos.y + ((c % 2 == 0) and 0.15 or -0.15),
                        z = anchorPos.z + math.sin(angle) * dist,
                    }
                    local scale = 0.025
                    if ship.sizeClass == "medium" then scale = 0.036
                    elseif ship.sizeClass == "large" then scale = 0.052
                    elseif ship.sizeClass == "capital" then scale = 0.072 end
                    local readyScale = PlayerArmy.readinessScale(fleet)
                    local effMaxHp = math.max(100, math.floor(ship.maxHp * readyScale + 0.5))
                    local effMaxShield = math.max(50, math.floor(ship.maxHp * 0.75 * readyScale + 0.5))
                    local effShieldRegen = math.max(3, ship.maxHp * 0.02 * readyScale)
                    local record = self.npcs:spawn("hiredMercenary", spot, 910000 + ship.id * 97, {
                        maxHealth = effMaxHp,
                        maxShield = effMaxShield,
                        shieldRegen = effShieldRegen,
                        scale = scale,
                        sizeClass = ship.sizeClass,
                        archetype = ship.archetype,
                    })
                    if record then
                        record.armyShip = ship
                        record.armyFleet = fleet
                        record.assignment = {
                            escort = function()
                                if record.tacticalOrder == "escort" then
                                    return self.npcs and self.npcs.player or nil
                                end
                                return nil
                            end,
                            nodes = function()
                                return self:armyNodes(record.armyFleet, record.armyShip, record.tacticalOrder, spot)
                            end,
                            slot = escortSlot(ship.id),
                        }
                        record.label = namePrefix .. ship.name
                        if record.labelEntry then record.labelEntry.label = record.label end
                        local health = record.entity and record.entity:get(CoreComponentsAll.Health)
                        if health then
                            health:setCurrentHealth(math.max(1, math.min(ship.hp, health:getMaxHealth())))
                        end
                        self.armyRecords[ship.id] = record
                    end
                end
            end
        end
    end

    -- Despawn any live army ships whose fleet left the system or was disbanded
    for sid, rec in pairs(self.armyRecords) do
        if not activeIds[sid] then
            if rec and not NpcSystem:isRemoved(rec) then
                self.npcs:remove(rec --[[@as NpcRecord]], "fleet departed")
            end
            self.armyRecords[sid] = nil
        end
    end
end

--- Each frame: wages, offscreen crew work, live state sync, and permanent
--- loss handling when a unit is destroyed.
---@param dt number
function Meridian:updatePlayerForces(dt)
    self.wageTimer = (self.wageTimer or 0) - dt
    if self.wageTimer <= 0 then
        self.wageTimer = Config.game.forces.wageInterval
        local now = self.simTime or 0
        require("Modules.Navigation.Managers.Navigators").payday(self)
        local events, left = PlayerForces:payWages(now)
        for _, event in ipairs(events) do self:notify(event.text, { 1.0, 0.6, 0.3 }) end
        if #left > 0 then
            ShipVoice.play("crew_unpaid")
        end
        for _, id in ipairs(left) do
            local record = self.forceRecords and self.forceRecords[id]
            if record and not NpcSystem:isRemoved(record) then self.npcs:remove(record, "wages unpaid") end
            if self.forceRecords then self.forceRecords[id] = nil end
        end
        -- The work of the crews homed in other star systems
        local curSys = self.currentSystemId or 1
        self:crewEvents(PlayerForces:workOffscreen(curSys, now, self.galaxy))
        PlayerForces:markLive(curSys, now)
        -- Harvesters (re)routed this payday: off to work elsewhere, or home
        self.forceRecords = self.forceRecords or {}
        for _, unit in ipairs(PlayerForces:inSystem(curSys)) do
            local record = self.forceRecords[unit.id]
            if PlayerForces.isAway(unit) then
                if record and not NpcSystem:isRemoved(record) then self.npcs:remove(record, "off to harvest") end
                self.forceRecords[unit.id] = nil
            elseif not record and unit.kind == PlayerForces.Kind.Harvester and self.npcs then
                self:spawnUnit(unit)
            end
        end
    end
    -- Keep escort wingmen regrouped near the player after warp/long flights
    if not self.docked and not self.jump and (self.forceRecords or self.armyRecords) then
        local p = self:shipPosition()
        if p then
            ---@param record NpcRecord
            ---@param seedId integer
            local function catchupEscort(record, seedId)
                if not NpcSystem:isTargetable(record) then
                    return
                end
                local rbCmp = record.entity:get(PhysicsComponents.RigidBody)
                local body = rbCmp and rbCmp:getRigidBody()
                if not body then return end
                local uPos = body:getPos()
                local dx, dy, dz = uPos.x - p.x, uPos.y - p.y, uPos.z - p.z
                if dx * dx + dy * dy + dz * dz > 64.0 then -- > 8.0 game units (80 km) behind: warp-catchup
                    local a = seedId * 2.1
                    body:setPos(Position(p.x + math.cos(a) * 0.55, p.y + 0.08, p.z + math.sin(a) * 0.55))
                    if record.pilot then
                        record.pilot:clearActions(record)
                        record.pilot:clearGoal()
                    end
                end
            end
            for _, record in pairs(self.forceRecords or {}) do
                local unit = record.unit
                if unit and unit.order == PlayerForces.Order.Escort then
                    catchupEscort(record, unit.id --[[@as integer]])
                end
            end
            for shipId, record in pairs(self.armyRecords or {}) do
                if record.tacticalOrder == "escort" then
                    catchupEscort(record, shipId)
                end
            end
            for bay, record in ipairs(require("Modules.Constructs.Managers.CarrierBays").out) do
                catchupEscort(record, bay)
            end
        end
    end
    for id, record in pairs(self.forceRecords or {}) do
        local unit = PlayerForces:get(id)
        if not unit or NpcSystem:isRemoved(record) then
            -- Lost elsewhere (an escort with a crew off-screen)
            if not NpcSystem:isRemoved(record) then self.npcs:remove(record, "lost") end
            self.forceRecords[id] = nil
        elseif NpcSystem:isDead(record) then
            PlayerForces:remove(id)
            Logistics:reportLoss(unit, self.galaxy.systems[self.currentSystemId or 1].name, self.simTime or 0)
            self.forceRecords[id] = nil
            self:alert("SHIP LOST", string.format("%s was destroyed.", unit.name), { 1.0, 0.4, 0.3 })
            ShipVoice.play("crew_lost")
        elseif record.entity:isValid() then
            local health = record.entity:get(CoreComponentsAll.Health)
            local defense = record.entity:get(ConstructComponents.Defense)
            unit.hull = health and health:getCurrentHealth() or unit.hull
            unit.shield = defense and defense:getCurrentShield() or unit.shield
        end
    end
    local armyLossOccurred = false
    for shipId, record in pairs(self.armyRecords or {}) do
        local ship = record.armyShip
        local fleet = record.armyFleet
        if NpcSystem:isDead(record) then
            if fleet and fleet.ships then
                for i = #fleet.ships, 1, -1 do
                    if fleet.ships[i].id == shipId then
                        table.remove(fleet.ships, i)
                        break
                    end
                end
            end
            self.armyRecords[shipId] = nil
            armyLossOccurred = true
            require("Modules.NPC.SovereignCampaign"):onFriendlyLoss(self, fleet, ship)
            local shipName = (ship and ship.name) or record.label or "Warship"
            local fleetName = fleet and fleet.name or nil
            local msg = fleetName
                and string.format("%s (%s) was destroyed.", shipName, fleetName)
                or string.format("%s was destroyed.", shipName)
            self:alert("SHIP LOST", msg, { 1.0, 0.4, 0.3 })
            ShipVoice.play("crew_lost")
            if fleet and fleet.ships and #fleet.ships == 0 and fleet.order ~= "idle" then
                fleet.order = "idle"
            end
        elseif NpcSystem:isRemoved(record) then
            self.armyRecords[shipId] = nil
        elseif ship and record.entity and record.entity:isValid() then
            local health = record.entity:get(CoreComponentsAll.Health)
            if health then
                ship.hp = math.max(0, health:getCurrentHealth())
            end
        end
    end
    if armyLossOccurred and self.syncArmyShips then
        self:syncArmyShips()
    end
end

--- A ship died: it leaves a canister of what its role's loot table rolls
--- (res/data/loot.toml). The player's own ships leave nothing.
---@param record NpcRecord
function Meridian:onNpcDestroyed(record)
    -- Only a ship that was shot to pieces: one whose entity is already gone
    -- (removed, not killed) has no wreck, and its body may be freed with it
    if record.unit or record.armyShip or record.carried or not record.body or not record.entity:isValid() then return end
    local health = record.entity:get(CoreComponentsAll.Health)
    if not (health and health:isDestroyed()) then return end
    self:onShipLost(record)
    self.lootRng = self.lootRng or RNG.Create((self.seed or 1) + 77)
    -- A pirate the player killed may leave its nav log: a lead on the hideout
    if record.killedByPlayer then
        require("Modules.Sensors.PirateIntel"):onPirateKilled(self, record, self.lootRng)
        if require("Modules.NPC.Factions").isPirate(record.faction) then
            require("Modules.Progression.Academy"):note("killPirate")
        end
    end
    local ok, contents = pcall(LootData.roll, record.role, self.lootRng)
    if not ok then
        Log.Error("Loot: %s", tostring(contents))
        return
    end
    -- A ship of a faction with a gear line may leave one of its fittings,
    -- better the tougher it was
    if record.killedByPlayer then
        local gear = require("Modules.NPC.FactionRanks").rollDrop(record.faction, record.toughness or 0, self.lootRng)
        if gear then contents[#contents + 1] = gear end
    end
    -- A bounty target's prizes: Mk II fittings
    if record.bountyTier then
        for _, prize in ipairs(BountyBoard.rollPrizes(record.bountyTier, self.lootRng)) do
            contents[#contents + 1] = prize
        end
    end
    -- What it was carrying: a share comes through the wreck. A pirate that
    -- shot a lawful hauler down takes that share aboard and flies it home to
    -- the hideout (Jobs/Pillage); otherwise it floats in the canister
    local cargo = Manifests.survivors(record, self.lootRng)
    if #cargo > 0 and not self:pillage(record, cargo) then
        for _, entry in ipairs(cargo) do contents[#contents + 1] = entry end
    end
    local p = record.body:getPos()
    LootSystem:attach(self.world, self)
    -- The wreck of a lawful ship the player destroyed: its cargo is stolen
    LootSystem:drop({ x = p.x, y = p.y, z = p.z }, contents, record.killedByPlayer and Wanted.isLawful(record.faction))

    -- Chance to leave a physical salvageable hulk requiring a Tractor Beam (salvage tool)
    if SalvageSites and SalvageSites.spawnShipWreck and self:isTravelGame() then
        local shipPos = self:shipPosition()
        local distSq = math.huge
        if shipPos then
            local dx, dy, dz = p.x - shipPos.x, p.y - shipPos.y, p.z - shipPos.z
            distSq = dx * dx + dy * dy + dz * dz
        end
        if record.killedByPlayer or distSq <= 25 * 25 then
            local wreckChance = 0.50
            if record.bountyTier then
                wreckChance = 0.80
            elseif record.entity and record.entity.get then
                local targetable = record.entity:get(ConstructComponents.Targetable)
                local sizeClass = targetable and targetable.getSizeClass and targetable:getSizeClass()
                if sizeClass == "large" or sizeClass == "capital" then
                    wreckChance = 0.65
                end
            end
            local roll = self.lootRng and self.lootRng:getUniform() or math.random()
            if roll < wreckChance then
                local ang = (self.lootRng and self.lootRng:getUniform() or math.random()) * math.pi * 2
                local wreckPos = { x = p.x + math.cos(ang) * 0.04, y = p.y, z = p.z + math.sin(ang) * 0.04 }
                SalvageSites:spawnShipWreck(self, wreckPos, record, self.lootRng)
            end
        end
    end
end

--- A pirate shot down a lawful hauler: it takes what came through the wreck
--- aboard and goes home with it, if the system has a hideout for it to go
--- to. Returns whether it took the cargo.
---@param victim NpcRecord the wreck's record
---@param cargo { id: integer, units: integer }[]
---@return boolean taken
function Meridian:pillage(victim, cargo)
    local pirate = victim.killer
    if not pirate or not NpcSystem:isAlive(pirate) or not Factions.isPirate(pirate.faction) then return false end
    if Factions.isPirate(victim.faction) or not pirate.entity:isValid() then return false end
    ---@type StationDock|nil
    local home
    for _, dock in ipairs(self.npcs.places and self.npcs.places.docks or {}) do
        if dock.hideout and self.npcs:canDock(pirate, dock) then home = dock break end
    end
    if not home then return false end
    pirate.plunder = pirate.plunder or {}
    Manifests.merge(pirate.plunder, cargo)
    -- Off home now: Think gives it the run (Jobs/Pillage) next
    pirate.pilot:clearActions(pirate)
    pirate.pilot:clearGoal()
    return true
end

--- The system's stations that rebuild a faction's ships: the hideouts for
--- the pirates, every other station (not the player's) for the rest.
---@param pirate boolean
---@return Entity[]
function Meridian:rebuildStations(pirate)
    ---@type table<Entity, boolean>
    local hideout = {}
    for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
        if dock.hideout and dock.entity then hideout[dock.entity] = true end
    end
    ---@type Entity[]
    local out = {}
    for _, station in ipairs(self.stations or {}) do
        if (hideout[station] == true) == pirate then out[#out + 1] = station end
    end
    return out
end

--- A ship shot down here: its faction orders the parts to build it again at
--- one of its stations in the system (Attrition) -- a pirate at the hideout,
--- if there is one -- and the news says so (not of a hideout still hidden).
---@param record NpcRecord the NPC's record
function Meridian:onShipLost(record)
    local pirate = Factions.isPirate(record.faction)
    local order = Attrition:lose(record.role, self:rebuildStations(pirate), record.label)
    if not order then return end
    ---@type StationDock|nil
    local where
    -- Its contract board is drawn again on the next look, with the parts
    for _, dock in ipairs(self.npcs and self.npcs.places and self.npcs.places.docks or {}) do
        if dock.entity == order.station then
            where = dock
            if dock.key then ContractBoard.boards[dock.key] = nil end
        end
    end
    if where and where.hideout and not where.revealed then return end
    require("Modules.Economy.Managers.MarketNews"):post(self, self.currentSystemId,
        string.format("%s lost. %s is building another and wants %s.", record.label or record.role,
        self:contactName(order.station), Attrition.describe(order)),
        pirate and { 1.0, 0.55, 0.35 } or { 0.95, 0.75, 0.35 })
end

--- Each frame: canisters drift in to the ship and into the hold, with a
--- word when something was collected or would not fit.
---@param dt number
function Meridian:updateLoot(dt)
    if #LootSystem.canisters == 0 then return end
    ---@type Position|nil
    local shipPos
    if self.playerShip and not self.docked and not self.jump then
        local rbCmp = self.playerShip:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        shipPos = body and body:getPos()
    end
    for _, event in ipairs(LootSystem:update(dt, shipPos, PlayerCargo:get(), self.simTime or 0)) do
        -- Taken from a lawful ship: hot for a while
        if event.hot then
            local hold = PlayerCargo:get()
            for _, t in ipairs(event.taken or {}) do StolenGoods.mark(hold, t.id, t.units, self.simTime or 0) end
        end
        if event.taken and #event.taken > 0 then
            require("Modules.Progression.Academy"):note("loot")
            require("UI.HmGui.Views.Gameplay.AckAlertsPanel").pushItems(
                "LOOT COLLECTED", event.taken, event.hot and "Stolen goods (hot)" or nil, event.color)
            if self.logMessage then self:logMessage(event.text, event.color) end
        elseif event.text and event.text:sub(1, 10) == "Hold full:" then
            self:alert("HOLD FULL", event.text, event.color)
        else
            self:notify(event.text, event.color)
        end
        if event.text and event.text:sub(1, 10) == "Hold full:" then
            ShipVoice.play("cargo_full")
        end
    end
end

--- Whether an entity is one of the player's units.
---@param entity Entity|nil
---@return boolean
function Meridian:isPlayerUnit(entity)
    if not entity or not entity.id then return false end
    for _, record in pairs(self.forceRecords or {}) do
        if record.entity and record.entity.id == entity.id then return true end
    end
    for _, record in pairs(self.armyRecords or {}) do
        if record.entity and record.entity.id == entity.id then return true end
    end
    return false
end

--- A unit's state for the Crew tab: { hull, maxHull, shield, maxShield,
--- here (flying in this system), activity, docked }.
---@param unit PlayerUnit
---@return { here: boolean, activity?: string, docked: boolean, maxHull: number, maxShield: number, hull: number, shield: number }
function Meridian:unitStatus(unit)
    local record = self.forceRecords and self.forceRecords[unit.id]
    local status = {
        here = record ~= nil,
        activity = record and record.pilot and record.pilot:getActivity() or nil,
        docked = record ~= nil and NpcSystem:isDocked(record) or false,
    }
    local role = PlayerForces.roleOf(unit.kind)
    ---@type { maxHealth: number, maxShield: number }
    local stats = Config.game.npc.roles[role] or Config.game.npc.roles.hiredMercenary
    status.maxHull, status.maxShield = stats.maxHealth, stats.maxShield
    status.hull, status.shield = unit.hull or stats.maxHealth, unit.shield or stats.maxShield
    if record and record.entity:isValid() then
        local health = record.entity:get(CoreComponentsAll.Health)
        local defense = record.entity:get(ConstructComponents.Defense)
        if health then status.hull, status.maxHull = health:getCurrentHealth(), health:getMaxHealth() end
        if defense then status.shield, status.maxShield = defense:getCurrentShield(), defense:getMaxShield() end
    end
    return status
end

--- The drone item, and the hangar of the outpost the player is docked at.
---@return ItemDefinition|nil, StockComponent|nil, string|nil key
function Meridian:droneStock()
    local key = self.docked and self.docked.key
    if not key or not PlayerStations.isOwnedKey(key) then return nil, nil, nil end
    return Items:getByName(Config.game.forces.drone.item), PlayerFactories:hangar(key), key
end

--- Launch a drone from the docked outpost's hangar.
function Meridian:launchDrone()
    local def, hangar, key = self:droneStock()
    if not def or not hangar or not key then return end
    if hangar:count(def.id) < 1 then
        self:notify("No " .. def.displayName .. " in storage here.", { 1.0, 0.7, 0.3 })
        return
    end
    local unit, reason = PlayerForces:launchDrone(self.currentSystemId or 1, key)
    if not unit then
        self:notify("Cannot launch: " .. (reason or "unknown"), { 1.0, 0.4, 0.3 })
        return
    end
    hangar:remove(def.id, 1)
    self:spawnUnit(unit)
    self:notify(string.format("%s launched: guarding %s.", unit.name, self.docked.label), { 0.3, 1.0, 0.45 })
end

--- Hire any crew member or mercenary at any docked NPC station or player outpost.
---@param kind string one of PlayerForces.HIREABLE_ORDER
---@param homeKey string|nil defaults to the currently docked station/outpost
---@return PlayerUnit|nil
function Meridian:hireCrew(kind, homeKey)
    local dock = self.docked
    local key = homeKey or (dock and dock.key)
    if not key then return nil end
    local outpost = PlayerStations:byKey(key)
    local targetSys = (outpost and outpost.systemId) or (self.currentSystemId or 1)
    local unit, reason = PlayerForces:hire(kind, targetSys, key, self.simTime or 0)
    if not unit then
        self:notify("Cannot hire: " .. tostring(reason), { 1.0, 0.4, 0.3 })
        return nil
    end
    if targetSys == (self.currentSystemId or 1) then
        self:spawnUnit(unit)
    end
    local kc = PlayerForces.configOf(kind) or {}
    self:notify(string.format("%s hired for %s (%s/hr) at %s.",
        unit.name, PlayerWallet.format(kc.hireCost or 0),
        PlayerWallet.format(kc.wagePerHour or 0), self:baseName(key)),
        { 0.3, 1.0, 0.45 })
    return unit
end

--- Hire a mercenary at the currently docked station or outpost.
function Meridian:hireMercenary()
    return self:hireCrew(PlayerForces.Kind.Mercenary)
end

--- Reassign a unit to a different home station or player outpost.
---@param unit PlayerUnit
---@param targetSystemId integer
---@param targetHomeKey string
---@return boolean
function Meridian:reassignUnit(unit, targetSystemId, targetHomeKey)
    local ok, reason = PlayerForces:setHome(unit.id, targetSystemId, targetHomeKey)
    if not ok then
        self:notify("Cannot reassign: " .. tostring(reason), { 1.0, 0.4, 0.3 })
        return false
    end
    local curSys = self.currentSystemId or 1
    local record = self.forceRecords and self.forceRecords[unit.id]
    if targetSystemId ~= curSys then
        unit.lastTick = self.simTime or 0
        if record and not NpcSystem:isRemoved(record) and unit.order ~= PlayerForces.Order.Escort then
            self.npcs:remove(record, "reassigned to another system")
            self.forceRecords[unit.id] = nil
        end
    else
        if record and NpcSystem:isAlive(record) then
            if NpcSystem:isDocked(record) then
                self.npcs:undock(record)
            end
            record.pilot:clearActions(record)
            record.pilot:clearGoal()
        elseif not record then
            self:spawnUnit(unit)
        end
    end
    self:notify(string.format("%s reassigned to %s.", unit.name, self:baseName(targetHomeKey)), { 0.6, 0.9, 1.0 })
    return true
end

--- Change a unit's order / cargo mode (guard/patrol/escort or deposit/sell).
---@param unit PlayerUnit
---@param order string
function Meridian:setUnitOrder(unit, order)
    if not PlayerForces:setOrder(unit.id, order) then return end
    local record = self.forceRecords and self.forceRecords[unit.id]
    -- The current job/round is dropped; Think gives the new one
    if record and NpcSystem:isAlive(record) then
        record.pilot:clearActions(record)
        record.pilot:clearGoal()
    end
end

--- A drone back into its outpost's hangar (it must be here and docked with
--- the player at its outpost), or a hired crew member / mercenary paid off.
---@param unit PlayerUnit
function Meridian:releaseUnit(unit)
    local record = self.forceRecords and self.forceRecords[unit.id]
    if unit.kind == PlayerForces.Kind.Drone then
        local def, hangar, key = self:droneStock()
        if not def or not hangar or key ~= unit.homeKey or not record then
            self:notify("A drone is recalled at its own outpost, while it is in the system.", { 1.0, 0.7, 0.3 })
            return
        end
        if hangar:add(def.id, 1) < 1 then
            self:notify("No room in storage for the drone.", { 1.0, 0.4, 0.3 })
            return
        end
        self:notify(unit.name .. " recalled to storage.", { 0.6, 0.9, 1.0 })
    else
        local gear = PlayerForces.gearOf(unit.kind)
        if #gear > 0 then
            ---@type string[]
            local names = {}
            for _, def in ipairs(gear) do names[#names + 1] = def.displayName end
            local back = PlayerForces.returnGear(unit)
            if back == #gear then
                self:notify(string.format("%s dismissed: its %s are back in storage.",
                    unit.name, table.concat(names, " and ")), { 0.6, 0.9, 1.0 })
            else
                self:notify(string.format("%s dismissed: storage had no room for all of its %s.",
                    unit.name, table.concat(names, " and ")), { 1.0, 0.7, 0.3 })
            end
        else
            self:notify(unit.name .. " dismissed from your service.", { 0.6, 0.9, 1.0 })
        end
    end
    PlayerForces:remove(unit.id)
    if record and not NpcSystem:isRemoved(record) then self.npcs:remove(record, "recalled or dismissed") end
    if self.forceRecords then self.forceRecords[unit.id] = nil end
end

--- Whether an entity is one of the outposts' defence platforms.
---@param entity Entity|nil
---@return boolean
function Meridian:isOutpostDefense(entity)
    if not entity then return false end
    for _, entry in ipairs(self.playerStationEntities or {}) do
        if entry.defense and entry.defense.entity.id == entity.id then return true end
    end
    return false
end

--- The scene entry of the outpost at `key`, if it is in this system.
---@param key string
---@return OutpostEntry|nil
function Meridian:outpostEntry(key)
    for _, entry in ipairs(self.playerStationEntities or {}) do
        if PlayerStations.keyOf(entry.record.id) == key then return entry end
    end
    return nil
end

--- The state of an outpost's defences and what putting them right costs.
---@param key string
---@return { destroyed: boolean, hull: number, maxHull: number, shield: number, maxShield: number, cost: number }|nil
function Meridian:outpostDefenseQuote(key)
    local entry = self:outpostEntry(key)
    if not entry then return nil end
    local cfg = Config.game.outposts.defense
    local state = entry.record.defense or {}
    if state.destroyed or not entry.defense then
        return { destroyed = true, hull = 0, maxHull = cfg.maxHealth, shield = 0,
                 maxShield = cfg.maxShield, cost = cfg.rebuildCost }
    end
    local health = entry.defense.entity:get(CoreComponentsAll.Health)
    local defense = entry.defense.entity:get(ConstructComponents.Defense)
    local hull = health and health:getCurrentHealth() or 0
    local maxHull = health and health:getMaxHealth() or cfg.maxHealth
    return {
        destroyed = false, hull = hull, maxHull = maxHull,
        shield = defense and defense:getCurrentShield() or 0,
        maxShield = defense and defense:getMaxShield() or cfg.maxShield,
        cost = math.ceil((maxHull - hull) * Config.game.economy.hullRepairCost),
    }
end

--- Repair an outpost's platform, or rebuild one that was shot down.
---@param key string
function Meridian:repairOutpostDefense(key)
    local entry = self:outpostEntry(key)
    local quote = self:outpostDefenseQuote(key)
    if not entry or not quote then return end
    if quote.cost <= 0 then
        self:notify("The defenses need no repair.", { 0.6, 0.9, 1.0 })
        return
    end
    -- A repair needs the platform still there (checked before paying)
    local health = not quote.destroyed and entry.defense
        and entry.defense.entity:get(CoreComponentsAll.Health)
    if not quote.destroyed and not health then return end
    if not PlayerWallet:remove(quote.cost, quote.destroyed and "Outpost defenses rebuilt"
            or "Outpost defenses repaired") then
        self:notify("Not enough credits.", { 1.0, 0.4, 0.3 })
        return
    end
    if quote.destroyed then
        self:removeOutpostDefense(entry)
        entry.record.defense = {}
        self:buildOutpostDefense(entry)
        self:notify(string.format("%s: defenses rebuilt for %s", entry.record.name,
            PlayerWallet.format(quote.cost)), { 0.3, 1.0, 0.45 })
    elseif health then
        health:setCurrentHealth(health:getMaxHealth())
        entry.record.defense.hull = health:getMaxHealth()
        self:notify(string.format("%s: defenses repaired for %s", entry.record.name,
            PlayerWallet.format(quote.cost)), { 0.6, 0.9, 1.0 })
    end
end

--- The dock record of an outpost, as `npcs.places.docks` keeps them.
---@param entry OutpostEntry
---@return StationDock|nil dock
function Meridian:playerStationDock(entry)
    local rbCmp = entry.entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if not body then return nil end
    local isHideout = entry.record.kind == "hideout"
    return {
        entity = entry.entity,
        label = entry.record.name,
        key = PlayerStations.keyOf(entry.record.id),
        position = body:getPos(),
        radius = body:getBoundingRadius(),
        faction = Factions.Player,
        outpost = entry.record,
        hideout = isHideout or nil,
        revealed = isHideout or nil,
        playerHideout = isHideout or nil,
    }
end

--- Open the doors of an outpost that has just been built: its dock and the
--- owner's orders back in its book (its lines never stopped: runOutposts).
---@param entry OutpostEntry
---@param docks StationDock[] the list to add the dock to
---@return StationDock|nil dock
function Meridian:openPlayerStation(entry, docks)
    local dock = self:playerStationDock(entry)
    if not dock then return nil end
    table.insert(docks, dock)
    MarketSystem:unpark(entry.entity, dock.key)
    return dock
end

--- The ores of this system's belts and rings, by item id: what its stations
--- deal in besides what they make.
---@return integer[]
function Meridian:systemOreIds()
    ---@type table<integer, boolean>
    local seen = {}
    ---@type integer[]
    local ids = {}
    for _, belt in ipairs(self.beltEntities or {}) do
        ---@type { def: { id: integer } }[]
        local ores = AsteroidOre.forField(belt)
        for _, ore in ipairs(ores) do
            if not seen[ore.def.id] then
                seen[ore.def.id] = true
                ids[#ids + 1] = ore.def.id
            end
        end
    end
    return ids
end

--- The galaxy around the first star system (made once per game: jumps keep
--- it) and the current system's jump gates, one per link, gathered at one or
--- two planets or belts.
end
