local Polities = require("Modules.NPC.Polities")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Items = require("Shared.Registries.Items")
local Copy = require("Shared.Copy")

--- 4X / RTS Fleet Command manager.
---
--- Build armies by commissioning crafted/bought hulls from station storage or
--- recruiting Mercenary squadrons, group them into named Fleets, and dispatch
--- them across the Galaxy Map (Garrison, Patrol, Raid, Invade) with real
--- jump-by-jump transit, offscreen fleet battles & conquest, and live 3D
--- in-system warship presence when you fly into the same system.
---@class PlayerArmySave
---@field fleets ArmyFleet[]
---@field nextFleetId integer
---@field nextShipId integer
---@field selectedFleetId integer|nil
---@field upkeepTimer number
---@field patrolBudget number|nil
---@field raidCooldowns table<integer, number>|nil

---@class PlayerArmy
local PlayerArmy = {
    ---@type ArmyFleet[]
    fleets = {},
    nextFleetId = 1,
    nextShipId = 1,
    selectedFleetId = nil, ---@type integer|nil
    upkeepTimer = 0,
    patrolBudget = 0,
    ---@type table<integer, number>
    raidCooldowns = {},
}

---@class PlayerArmyConfig
---@field garrisonInterval number
---@field patrolInterval number
---@field raidInterval number
---@field invadeInterval number
---@field garrisonFortifyBase number
---@field garrisonFortifyMaxBonus number
---@field garrisonFortifyDivisor number
---@field patrolMinHostility integer
---@field patrolBaseRate number
---@field patrolHostilityStep number
---@field patrolUpkeepCap number
---@field patrolHourlyCap number
---@field patrolAttritionPerHost number
---@field raidBaseRate number
---@field raidCooldown number
---@field raidDrainBase number
---@field raidDrainPerRatio number
---@field raidDrainMax number
---@field raidAttritionFactor number
---@field raidAttritionMax number
---@field invadeBasePower number
---@field invadeControlWeight number
---@field invadeHostilityWeight number
---@field invadeCoreBonus number
---@field invadeMinRatio number
---@field invadeDrainBase number
---@field invadeDrainPerRatio number
---@field invadeDrainMax number
---@field invadeCaptureThreshold number
---@field invadeAttritionFactor number
---@field invadeAttritionMax number
---@field invadeRepulsedAttrition number
---@field invadeRetreatHealthPct number

---@type PlayerArmyConfig
local DEFAULT_ARMY_CFG = {
    garrisonInterval        = 42.0,
    patrolInterval          = 42.0,
    raidInterval            = 34.0,
    invadeInterval          = 28.0,
    garrisonFortifyBase     = 0.03,
    garrisonFortifyMaxBonus = 0.06,
    garrisonFortifyDivisor  = 3000.0,
    patrolMinHostility      = 2,
    patrolBaseRate          = 10.0,
    patrolHostilityStep     = 0.25,
    patrolUpkeepCap         = 0.75,
    patrolHourlyCap         = 24000,
    patrolAttritionPerHost  = 0.015,
    raidBaseRate            = 48.0,
    raidCooldown            = 300.0,
    raidDrainBase           = 0.06,
    raidDrainPerRatio       = 0.08,
    raidDrainMax            = 0.22,
    raidAttritionFactor     = 0.08,
    raidAttritionMax        = 0.28,
    invadeBasePower         = 220.0,
    invadeControlWeight     = 520.0,
    invadeHostilityWeight   = 90.0,
    invadeCoreBonus         = 140.0,
    invadeMinRatio          = 0.72,
    invadeDrainBase         = 0.10,
    invadeDrainPerRatio     = 0.05,
    invadeDrainMax          = 0.18,
    invadeCaptureThreshold  = 0.18,
    invadeAttritionFactor   = 0.14,
    invadeAttritionMax      = 0.35,
    invadeRepulsedAttrition = 0.26,
    invadeRetreatHealthPct  = 28,
}

---@return PlayerArmyConfig
local function armyCfg()
    local cfg = Config and Config.game and Config.game.playerArmy
    return cfg or DEFAULT_ARMY_CFG
end

---@class ArmyShip
---@field id integer
---@field name string
---@field classKey string
---@field hullId integer|nil
---@field power number
---@field hp number
---@field maxHp number
---@field upkeep number credits per hour
---@field archetype string
---@field sizeClass string
---@field commissioned boolean|nil

---@class ArmyFleet
---@field id integer
---@field name string
---@field systemId integer
---@field order string "idle"|"garrison"|"patrol"|"raid"|"invade"
---@field targetSystemId integer|nil
---@field route integer[]|nil remaining systems to jump through
---@field legProgress number 0..1 progress along current jump
---@field ships ArmyShip[]
---@field actionTimer number
---@field lastReport string|nil

PlayerArmy.MAX_FLEETS = 6
PlayerArmy.MAX_SHIPS_PER_FLEET = 12
PlayerArmy.JUMP_TIME = 12.0 -- seconds per jump-gate transit on the galaxy map

PlayerArmy.SQUADRON_ORDER = { "interceptor", "frigate", "cruiser", "carrier" }

PlayerArmy.SQUADRONS = {
    interceptor = {
        key = "interceptor",
        name = "Interceptor Wing",
        desc = "Fast light fighters. Cheap to field, ideal for patrols and raids.",
        cost = 18000,
        upkeep = 600,
        power = 28,
        maxHp = 420,
        archetype = "small",
        sizeClass = "small",
    },
    frigate = {
        key = "frigate",
        name = "Assault Frigate",
        desc = "Balanced medium warship. Backbone of border defense and raiding.",
        cost = 45000,
        upkeep = 1400,
        power = 68,
        maxHp = 1100,
        archetype = "medium",
        sizeClass = "medium",
    },
    cruiser = {
        key = "cruiser",
        name = "Heavy Cruiser",
        desc = "Armored line breaker built to crack fortified system garrisons.",
        cost = 110000,
        upkeep = 3200,
        power = 160,
        maxHp = 2500,
        archetype = "large",
        sizeClass = "large",
    },
    carrier = {
        key = "carrier",
        name = "Dreadnought Carrier",
        desc = "Capital flagship with overwhelming firepower for system invasions.",
        cost = 240000,
        upkeep = 6500,
        power = 360,
        maxHp = 5400,
        archetype = "capital",
        sizeClass = "capital",
    },
}

local HULL_CLASS_STATS = {
    S  = { power = 32,  maxHp = 480,  upkeep = 260,  archetype = "small",   sizeClass = "small" },
    M  = { power = 78,  maxHp = 1250, upkeep = 580,  archetype = "medium",  sizeClass = "medium" },
    L  = { power = 180, maxHp = 2800, upkeep = 1250, archetype = "large",   sizeClass = "large" },
    XL = { power = 390, maxHp = 5800, upkeep = 2400, archetype = "capital", sizeClass = "capital" },
    C  = { power = 390, maxHp = 5800, upkeep = 2400, archetype = "capital", sizeClass = "capital" },
}

local HULL_ARCHETYPE = {
    [1] = "solo", [2] = "small", [3] = "compact", [4] = "medium", [5] = "large", [6] = "capital",
    [7] = "scarab", [8] = "behemoth", [9] = "sphinx", [10] = "titan",
    [11] = "phoenix", [12] = "wraith", [13] = "basilisk", [14] = "minotaur", [15] = "bakunawa", [16] = "jormungandr",
}

local ORDINALS = { "1st", "2nd", "3rd", "4th", "5th", "6th" }

function PlayerArmy:reset()
    self.fleets = {}
    self.nextFleetId = 1
    self.nextShipId = 1
    self.selectedFleetId = nil
    self.upkeepTimer = 0
    self.patrolBudget = 0
    self.raidCooldowns = {}
end

---@param fleetId integer|nil
---@return ArmyFleet|nil
function PlayerArmy:getFleet(fleetId)
    if not fleetId then return nil end
    for _, f in ipairs(self.fleets) do
        if f.id == fleetId then return f end
    end
    return nil
end

--- Currently selected fleet (falls back to first fleet).
---@return ArmyFleet|nil
function PlayerArmy:selectedFleet()
    local f = self:getFleet(self.selectedFleetId)
    if f then return f end
    self.selectedFleetId = self.fleets[1] and self.fleets[1].id or nil
    return self.fleets[1]
end

---@param name string|nil
---@param systemId integer
---@return ArmyFleet|nil fleet, string|nil reason
function PlayerArmy:createFleet(name, systemId)
    if #self.fleets >= self.MAX_FLEETS then
        return nil, "maximum " .. self.MAX_FLEETS .. " fleets reached"
    end
    local id = self.nextFleetId
    self.nextFleetId = id + 1
    local ord = ORDINALS[((id - 1) % #ORDINALS) + 1]
    local fleetName = (name and #name > 0) and name or (ord .. " Strike Fleet")
    ---@type ArmyFleet
    local fleet = {
        id = id,
        name = fleetName,
        systemId = systemId or 1,
        order = "idle",
        targetSystemId = nil,
        route = nil,
        legProgress = 0,
        ships = {},
        actionTimer = 0,
        lastReport = nil,
    }
    self.fleets[#self.fleets + 1] = fleet
    self.selectedFleetId = id
    return fleet, nil
end

---@param fleetId integer
---@return boolean
function PlayerArmy:disbandFleet(fleetId)
    for i, f in ipairs(self.fleets) do
        if f.id == fleetId then
            table.remove(self.fleets, i)
            if self.selectedFleetId == fleetId then
                self.selectedFleetId = self.fleets[1] and self.fleets[1].id or nil
            end
            return true
        end
    end
    return false
end

---@param fleet ArmyFleet|nil
---@return number
function PlayerArmy.fleetPower(fleet)
    if not fleet then return 0 end
    local total = 0
    for _, s in ipairs(fleet.ships) do
        if s.hp > 0 then
            total = total + s.power * math.max(0.25, s.hp / math.max(1, s.maxHp))
        end
    end
    -- (stronger under a Vanguard Doctrine)
    return math.floor(total * require("Modules.NPC.SovereignResearch"):scale("fleetPower") + 0.5)
end

---@param fleet ArmyFleet|nil
---@return number
function PlayerArmy.fleetUpkeep(fleet)
    if not fleet then return 0 end
    local total = 0
    for _, s in ipairs(fleet.ships) do
        total = total + (s.upkeep or 0)
    end
    return total * require("Modules.NPC.SovereignResearch"):scale("fleetUpkeep")
end

---@param fleet ArmyFleet|nil
---@return integer pct 0..100
function PlayerArmy.fleetHealthPct(fleet)
    if not fleet or #fleet.ships == 0 then return 100 end
    local cur, max = 0, 0
    for _, s in ipairs(fleet.ships) do
        cur = cur + math.max(0, s.hp)
        max = max + math.max(1, s.maxHp)
    end
    return math.floor(100 * cur / math.max(1, max) + 0.5)
end

---@param fleet ArmyFleet|nil
---@return number
function PlayerArmy.repairCost(fleet)
    if not fleet then return 0 end
    local missing = 0
    for _, s in ipairs(fleet.ships) do
        missing = missing + math.max(0, s.maxHp - s.hp)
    end
    if missing <= 0 then return 0 end
    return math.max(500, math.floor(missing * 4.5 + 0.5))
end

---@param fleetId integer
---@return boolean ok, string|nil reason
function PlayerArmy:repairFleet(fleetId)
    local fleet = self:getFleet(fleetId)
    if not fleet then return false, "fleet not found" end
    if fleet.route and #fleet.route > 0 then return false, "fleet is in transit" end
    local cost = self.repairCost(fleet)
    if cost <= 0 then return false, "fleet is already at full hull" end
    if not PlayerWallet:remove(cost, "Fleet repairs (" .. fleet.name .. ")") then
        return false, "not enough credits"
    end
    for _, s in ipairs(fleet.ships) do s.hp = s.maxHp end
    fleet.lastReport = "Repaired to 100% hull"
    return true, nil
end

---@return number
function PlayerArmy:totalUpkeepPerHour()
    local total = 0
    for _, f in ipairs(self.fleets) do
        total = total + self.fleetUpkeep(f)
    end
    return total
end

--- Ensure a fleet exists in `systemId` (or use `fleetId`), then add a mercenary squadron.
---@param fleetId integer|nil
---@param classKey string
---@param systemId integer
---@return boolean ok, string|nil reason
function PlayerArmy:recruitSquadron(fleetId, classKey, systemId)
    local spec = self.SQUADRONS[classKey]
    if not spec then return false, "unknown squadron class" end
    local fleet = self:getFleet(fleetId)
    if not fleet then
        local created, err = self:createFleet(nil, systemId)
        if not created then return false, err end
        fleet = created
    end
    if fleet.route and #fleet.route > 0 then
        return false, "fleet is in transit — wait for arrival or create a new fleet"
    end
    if #fleet.ships >= self.MAX_SHIPS_PER_FLEET then
        return false, "fleet is at max capacity (" .. self.MAX_SHIPS_PER_FLEET .. " ships)"
    end
    if not PlayerWallet:remove(spec.cost, "Recruit " .. spec.name) then
        return false, "not enough credits"
    end
    local sid = self.nextShipId
    self.nextShipId = sid + 1
    fleet.ships[#fleet.ships + 1] = {
        id = sid,
        name = spec.name,
        classKey = spec.key,
        hullId = nil,
        power = spec.power,
        hp = spec.maxHp,
        maxHp = spec.maxHp,
        upkeep = spec.upkeep,
        archetype = spec.archetype,
        sizeClass = spec.sizeClass,
        commissioned = false,
    }
    return true, nil
end

--- Commission a crafted/bought ship hull from station storage into a permanent AI warship.
---@param fleetId integer|nil
---@param hull HullDefinition
---@param hangar StockComponent|nil
---@param systemId integer
---@return boolean ok, string|nil reason
function PlayerArmy:commissionHull(fleetId, hull, hangar, systemId)
    if not hull or not hull.itemId or not hangar then return false, "no hull in storage" end
    if hangar:count(hull.itemId) < 1 then return false, "hull not in storage here" end
    local fleet = self:getFleet(fleetId)
    if not fleet then
        local created, err = self:createFleet(nil, systemId)
        if not created then return false, err end
        fleet = created
    end
    if fleet.route and #fleet.route > 0 then
        return false, "fleet is in transit"
    end
    if #fleet.ships >= self.MAX_SHIPS_PER_FLEET then
        return false, "fleet is at max capacity (" .. self.MAX_SHIPS_PER_FLEET .. " ships)"
    end
    local item = Items:getDefinition(hull.itemId)
    local basePrice = (item and item.startEquilibriumPrice) or 12000
    local crewFee = math.max(1500, math.floor(basePrice * 0.15 + 0.5))
    if not PlayerWallet:remove(crewFee, "Commission " .. hull.name) then
        return false, "need " .. tostring(crewFee) .. " cr crew fee"
    end
    if hangar:remove(hull.itemId, 1) < 1 then
        PlayerWallet:add(crewFee, "Commission refund")
        return false, "hull could not be taken from storage"
    end
    local st = HULL_CLASS_STATS[hull.class or "S"] or HULL_CLASS_STATS.S
    local sid = self.nextShipId
    self.nextShipId = sid + 1
    fleet.ships[#fleet.ships + 1] = {
        id = sid,
        name = hull.name .. " Warship",
        classKey = "hull:" .. tostring(hull.id),
        hullId = hull.id,
        power = st.power,
        hp = st.maxHp,
        maxHp = st.maxHp,
        upkeep = st.upkeep,
        archetype = HULL_ARCHETYPE[hull.id] or st.archetype,
        sizeClass = st.sizeClass,
        commissioned = true,
    }
    return true, nil
end

--- Dispatch a fleet to a target star system with an RTS/4X order.
---@param fleetId integer
---@param targetSystemId integer
---@param order string "garrison"|"patrol"|"raid"|"invade"
---@param galaxy Galaxy
---@return boolean ok, string|nil reason
function PlayerArmy:dispatch(fleetId, targetSystemId, order, galaxy)
    local fleet = self:getFleet(fleetId)
    if not fleet then return false, "no fleet selected" end
    if #fleet.ships == 0 then return false, "fleet has no ships" end
    if not galaxy then return false, "no galaxy" end

    if order == "invade" then
        local owner = Polities:ownerOf(targetSystemId)
        if owner and owner.capital == targetSystemId then
            return false, "a capital is never given up"
        end
    end

    if fleet.systemId == targetSystemId then
        fleet.order = order
        fleet.targetSystemId = targetSystemId
        fleet.route = nil
        fleet.legProgress = 0
        fleet.actionTimer = 0
        fleet.lastReport = "Order set: " .. order:upper()
        return true, nil
    end

    local route = GalaxyGenerator:route(galaxy, fleet.systemId, targetSystemId)
    if not route or #route == 0 then
        return false, "no gate route to target system"
    end
    fleet.order = order
    fleet.targetSystemId = targetSystemId
    fleet.route = route
    fleet.legProgress = 0
    fleet.actionTimer = 0
    local destName = galaxy.systems[targetSystemId] and galaxy.systems[targetSystemId].name or ("System " .. targetSystemId)
    fleet.lastReport = string.format("En route to %s (%d jump%s)", destName, #route, #route == 1 and "" or "s")
    return true, nil
end

--- Fleets currently stationed (not in transit) in `systemId`.
---@param systemId integer
---@return ArmyFleet[]
function PlayerArmy:fleetsInSystem(systemId)
    ---@type ArmyFleet[]
    local out = {}
    for _, f in ipairs(self.fleets) do
        if f.systemId == systemId and (not f.route or #f.route == 0) and #f.ships > 0 then
            out[#out + 1] = f
        end
    end
    return out
end

--- Apply proportional attrition damage across a fleet's ships; returns count lost.
---@param fleet ArmyFleet
---@param dmgShare number 0..1 fraction of maxHp dealt
---@return integer lost
local function applyAttrition(fleet, dmgShare)
    local lost = 0
    for i = #fleet.ships, 1, -1 do
        local s = fleet.ships[i]
        local dmg = s.maxHp * dmgShare * (0.75 + (i % 3) * 0.2)
        s.hp = s.hp - dmg
        if s.hp <= 0 then
            table.remove(fleet.ships, i)
            lost = lost + 1
        end
    end
    return lost
end

--- Extra garrison power for a realm's core systems (within 1 jump of capital).
---@param sysId integer
---@param owner Polity|nil
---@param cfg PlayerArmyConfig
---@return number
local function systemCoreBonus(sysId, owner, cfg)
    if not owner or not owner.capital then return 0 end
    local distMap = Polities.capitalDist and Polities.capitalDist[owner.id]
    if not distMap and Polities.jumpsFrom then
        distMap = Polities:jumpsFrom(owner.capital)
        if Polities.capitalDist then Polities.capitalDist[owner.id] = distMap end
    end
    local jumps = distMap and distMap[sysId]
    if jumps and jumps <= 1 then
        return cfg.invadeCoreBonus or DEFAULT_ARMY_CFG.invadeCoreBonus
    end
    return 0
end

--- Resolve one offscreen engagement / mission tick for a stationed fleet.
---@param fleet ArmyFleet
---@param game Meridian
local function resolveFleetOrder(fleet, game)
    local cfg = armyCfg()
    local sysId = fleet.systemId
    local galaxy = game.galaxy
    local sys = galaxy and galaxy.systems[sysId]
    local sysName = sys and sys.name or ("System " .. sysId)
    local power = PlayerArmy.fleetPower(fleet)
    if power <= 0 then
        fleet.order = "idle"
        return
    end

    local isYours = PlayerFaction:ownsSystem(sysId)

    if fleet.order == "garrison" then
        if isYours then
            local base = cfg.garrisonFortifyBase or DEFAULT_ARMY_CFG.garrisonFortifyBase
            local maxBonus = cfg.garrisonFortifyMaxBonus or DEFAULT_ARMY_CFG.garrisonFortifyMaxBonus
            local divisor = cfg.garrisonFortifyDivisor or DEFAULT_ARMY_CFG.garrisonFortifyDivisor
            Polities:fortify(sysId, base + math.min(maxBonus, power / divisor))
            fleet.lastReport = "Fortifying " .. sysName
        else
            fleet.lastReport = "Garrisoned in " .. sysName
        end
        return
    end

    if fleet.order == "patrol" then
        local _, rivalPressure = Polities:pressureOn(sysId, "hostile")
        local hostility = (sys and sys.hostility)
            or (Polities.hold and Polities.hold[sysId] and Polities:hostilityOf(sysId))
            or 1
        local minHostility = cfg.patrolMinHostility or DEFAULT_ARMY_CFG.patrolMinHostility
        if hostility < minHostility and (rivalPressure or 0) <= 0 then
            fleet.lastReport = string.format("Patrolling %s (sector is quiet)", sysName)
            return
        end

        local interval = cfg.patrolInterval or DEFAULT_ARMY_CFG.patrolInterval
        local ticksPerHour = 3600 / interval
        local fleetTickUpkeep = PlayerArmy.fleetUpkeep(fleet) / ticksPerHour
        local upkeepCap = math.floor(fleetTickUpkeep * (cfg.patrolUpkeepCap or DEFAULT_ARMY_CFG.patrolUpkeepCap))
        local hourlyCap = cfg.patrolHourlyCap or DEFAULT_ARMY_CFG.patrolHourlyCap
        local globalTickCap = math.floor(hourlyCap / ticksPerHour)
        local maxTickBounty = math.min(upkeepCap, globalTickCap)
        local effHostility = math.max(1, hostility)
        local baseRate = cfg.patrolBaseRate or DEFAULT_ARMY_CFG.patrolBaseRate
        local hostilityScale = 1 + math.max(0, effHostility - 1) * (cfg.patrolHostilityStep or DEFAULT_ARMY_CFG.patrolHostilityStep)
        local rawBounty = math.floor(math.sqrt(power) * baseRate * hostilityScale + 0.5)
        local budgetAvail = math.max(0, math.floor(PlayerArmy.patrolBudget or 0))
        local bounty = math.min(maxTickBounty, rawBounty, budgetAvail)
        if bounty > 0 then
            PlayerArmy.patrolBudget = math.max(0, (PlayerArmy.patrolBudget or 0) - bounty)
            PlayerWallet:add(bounty, fleet.name .. " patrol bounties")
        end

        local attritionFactor = cfg.patrolAttritionPerHost or DEFAULT_ARMY_CFG.patrolAttritionPerHost
        local lost = applyAttrition(fleet, attritionFactor * effHostility)
        local lostTxt = lost > 0 and string.format(", %d lost", lost) or ""
        fleet.lastReport = string.format("Patrolling %s (+%d cr%s)", sysName, bounty, lostTxt)
        if #fleet.ships == 0 then
            game:alert("FLEET LOST", string.format("%s was wiped out in %s.", fleet.name, sysName), { 1.0, 0.30, 0.28 })
            fleet.order = "idle"
        end
        return
    end

    if isYours then
        -- Already conquered! Switch to Garrison automatically
        fleet.order = "garrison"
        fleet.lastReport = "Holding " .. sysName
        return
    end

    local owner = Polities:ownerOf(sysId)
    local ctrl = Polities:controlOf(sysId)
    local hostility = (sys and sys.hostility)
        or (Polities.hold and Polities.hold[sysId] and Polities:hostilityOf(sysId))
        or 2
    local coreBonus = systemCoreBonus(sysId, owner, cfg)
    local enemyPower = (cfg.invadeBasePower or DEFAULT_ARMY_CFG.invadeBasePower)
        + ctrl * (cfg.invadeControlWeight or DEFAULT_ARMY_CFG.invadeControlWeight)
        + hostility * (cfg.invadeHostilityWeight or DEFAULT_ARMY_CFG.invadeHostilityWeight)
        + coreBonus

    if fleet.order == "raid" then
        local ratio = power / math.max(40, enemyPower)
        local drain = math.min(
            cfg.raidDrainMax or DEFAULT_ARMY_CFG.raidDrainMax,
            (cfg.raidDrainBase or DEFAULT_ARMY_CFG.raidDrainBase)
                + (cfg.raidDrainPerRatio or DEFAULT_ARMY_CFG.raidDrainPerRatio) * ratio)
        Polities:move(sysId, owner and owner.id or "", Polities.PLAYER, drain)
        local cd = (PlayerArmy.raidCooldowns and PlayerArmy.raidCooldowns[sysId]) or 0
        local loot = 0
        if cd <= 0 then
            local raidBaseRate = cfg.raidBaseRate or DEFAULT_ARMY_CFG.raidBaseRate
            loot = math.floor(math.sqrt(power) * raidBaseRate * math.min(1.5, ratio) + 0.5)
            PlayerArmy.raidCooldowns = PlayerArmy.raidCooldowns or {}
            PlayerArmy.raidCooldowns[sysId] = cfg.raidCooldown or DEFAULT_ARMY_CFG.raidCooldown
        end
        if loot > 0 then
            PlayerWallet:add(loot, fleet.name .. " raid spoils")
        end
        local lost = applyAttrition(fleet, math.min(
            cfg.raidAttritionMax or DEFAULT_ARMY_CFG.raidAttritionMax,
            (cfg.raidAttritionFactor or DEFAULT_ARMY_CFG.raidAttritionFactor) / math.max(0.35, ratio)))
        local lostTxt = lost > 0 and string.format(", %d lost", lost) or ""
        local lootTxt = loot > 0 and string.format("+%d cr", loot) or "lanes already stripped"
        fleet.lastReport = string.format("Raided %s: -%d%% share, %s%s",
            sysName, math.floor(drain * 100 + 0.5), lootTxt, lostTxt)
        if lost > 0 then
            game:notify(string.format("%s raided %s and lost %d ship%s (%s taken).",
                fleet.name, sysName, lost, lost == 1 and "" or "s", require("Modules.Economy.Managers.PlayerWallet").format(loot)),
                { 1.0, 0.55, 0.30 })
        end
    elseif fleet.order == "invade" then
        if owner and owner.capital == sysId then
            fleet.order = "idle"
            fleet.lastReport = "Cannot invade " .. sysName .. ": a capital is never given up"
            return
        end
        local ratio = power / math.max(50, enemyPower)
        local minRatio = cfg.invadeMinRatio or DEFAULT_ARMY_CFG.invadeMinRatio
        if ratio >= minRatio then
            local drain = math.min(
                cfg.invadeDrainMax or DEFAULT_ARMY_CFG.invadeDrainMax,
                (cfg.invadeDrainBase or DEFAULT_ARMY_CFG.invadeDrainBase)
                    + (cfg.invadeDrainPerRatio or DEFAULT_ARMY_CFG.invadeDrainPerRatio) * math.min(2.0, ratio))
            Polities:move(sysId, owner and owner.id or "", Polities.PLAYER, drain)
            local lost = applyAttrition(fleet, math.min(
                cfg.invadeAttritionMax or DEFAULT_ARMY_CFG.invadeAttritionMax,
                (cfg.invadeAttritionFactor or DEFAULT_ARMY_CFG.invadeAttritionFactor) / math.max(0.45, ratio)))
            local newCtrl = Polities:controlOf(sysId)
            local captureThreshold = cfg.invadeCaptureThreshold or DEFAULT_ARMY_CFG.invadeCaptureThreshold
            if newCtrl <= captureThreshold then
                if PlayerFaction.founded then
                    if Polities:claimForPlayer(sysId, 0.72) then
                        fleet.order = "garrison"
                        fleet.lastReport = string.format("CAPTURED %s (%d lost)", sysName, lost)
                        game:alert("SYSTEM TAKEN", string.format("%s has taken %s for %s.",
                            fleet.name, sysName, PlayerFaction.name), PlayerFaction:color())
                    else
                        fleet.order = "idle"
                        fleet.lastReport = "Cannot capture " .. sysName .. ": a capital is never given up"
                    end
                else
                    fleet.order = "patrol"
                    fleet.lastReport = string.format("Broke %s garrison (found faction to claim)", sysName)
                    game:alert("GARRISON BROKEN", string.format("%s broke the garrison of %s. Found a faction to claim it.",
                        fleet.name, sysName), { 1.0, 0.84, 0.30 })
                end
            else
                fleet.lastReport = string.format("Assaulting %s: enemy at %d%% (%d lost)",
                    sysName, math.floor(newCtrl * 100 + 0.5), lost)
                game:logMessage(string.format("%s is winning in %s: %s holds %d%% of it now.",
                    fleet.name, sysName, owner and owner.name or "the enemy", math.floor(newCtrl * 100 + 0.5)),
                    { 0.35, 0.90, 0.78 })
            end
        else
            -- Outgunned: take heavy attrition and small control dent
            Polities:fortify(sysId, -0.05)
            local lost = applyAttrition(fleet, cfg.invadeRepulsedAttrition or DEFAULT_ARMY_CFG.invadeRepulsedAttrition)
            fleet.lastReport = string.format("Driven back at %s: its garrison is too strong (%d lost)",
                sysName, lost)
            game:notify(string.format("%s is taking heavy fire in %s: the garrison there is too strong for it.",
                fleet.name, sysName), { 1.0, 0.38, 0.30 })
            if PlayerArmy.fleetHealthPct(fleet) < (cfg.invadeRetreatHealthPct or DEFAULT_ARMY_CFG.invadeRetreatHealthPct) then
                fleet.order = "idle"
                fleet.lastReport = "Retreated to hold position (" .. sysName .. ")"
            end
        end
    end

    if #fleet.ships == 0 then
        game:alert("FLEET LOST", string.format("%s was wiped out in %s.", fleet.name, sysName), { 1.0, 0.30, 0.28 })
        fleet.order = "idle"
    end
end

--- Whether `fleet` has at least one active live 3D ship in `game.armyRecords`.
---@param fleet ArmyFleet
---@param game Meridian
---@return boolean
local function hasLiveArmyShips(fleet, game)
    local records = game and game.armyRecords
    if not records then return false end
    for _, ship in ipairs(fleet.ships) do
        local rec = records[ship.id]
        if rec and not rec.dead and not rec.removed then
            return true
        end
    end
    return false
end

--- Per-frame tick: jump transit, offscreen fleet combat/conquest, and upkeep.
---@param game Meridian
---@param dt number
function PlayerArmy:update(game, dt)
    if dt <= 0 then return end
    local cfg = armyCfg()

    -- Decay per-system raid cooldowns even when no fleets are active
    if self.raidCooldowns then
        for sysId, remaining in pairs(self.raidCooldowns) do
            local nextRem = remaining - dt
            if nextRem <= 0 then
                self.raidCooldowns[sysId] = nil
            else
                self.raidCooldowns[sysId] = nextRem
            end
        end
    end

    -- Refill global hourly patrol bounty budget (capped to one tick's global share
    -- so idle periods never stockpile bursts above the hourly cap)
    local hourlyCap = cfg.patrolHourlyCap or DEFAULT_ARMY_CFG.patrolHourlyCap
    local patrolInterval = cfg.patrolInterval or DEFAULT_ARMY_CFG.patrolInterval
    local maxBucket = hourlyCap * (patrolInterval / 3600)
    self.patrolBudget = math.min(maxBucket, (self.patrolBudget or 0) + hourlyCap * (dt / 3600))

    if #self.fleets == 0 then return end
    local galaxy = game.galaxy

    -- Upkeep every 60s
    self.upkeepTimer = (self.upkeepTimer or 0) + dt
    if self.upkeepTimer >= 60 then
        local mins = math.floor(self.upkeepTimer / 60)
        self.upkeepTimer = self.upkeepTimer - mins * 60
        local bill = math.floor(self:totalUpkeepPerHour() * (mins / 60) + 0.5)
        if bill > 0 then
            PlayerWallet:remove(bill, "Fleet army upkeep")
        end
    end

    for _, fleet in ipairs(self.fleets) do
        if #fleet.ships > 0 then
            if fleet.route and #fleet.route > 0 then
                -- Jump-by-jump transit across the galaxy
                fleet.legProgress = (fleet.legProgress or 0) + dt / self.JUMP_TIME
                if fleet.legProgress >= 1.0 then
                    fleet.legProgress = fleet.legProgress - 1.0
                    local nextSys = table.remove(fleet.route, 1)
                    if nextSys then fleet.systemId = nextSys end
                    if #fleet.route == 0 then
                        fleet.route = nil
                        fleet.legProgress = 0
                        fleet.actionTimer = 0
                        local sName = galaxy and galaxy.systems[fleet.systemId] and galaxy.systems[fleet.systemId].name
                            or ("System " .. tostring(fleet.systemId))
                        local orderLabel = Copy.fleetOrderLabel(fleet.order)
                        fleet.lastReport = string.format("Arrived in %s (%s)", sName, orderLabel)
                        game:logMessage(string.format("%s has arrived in %s and is carrying out its orders (%s).",
                            fleet.name, sName, orderLabel), { 0.35, 0.88, 0.82 })
                        -- If fleet arrived in the player's current system, sync live 3D ships
                        if fleet.systemId == game.currentSystemId and game.syncArmyShips then
                            game:syncArmyShips()
                        end
                    end
                end
            elseif fleet.order ~= "idle" then
                local liveInSystem = fleet.systemId == game.currentSystemId
                    and hasLiveArmyShips(fleet, game)
                if not liveInSystem then
                    local interval = (fleet.order == "invade") and (cfg.invadeInterval or DEFAULT_ARMY_CFG.invadeInterval)
                        or (fleet.order == "raid" and (cfg.raidInterval or DEFAULT_ARMY_CFG.raidInterval)
                        or (fleet.order == "garrison" and (cfg.garrisonInterval or DEFAULT_ARMY_CFG.garrisonInterval)
                        or patrolInterval))
                    fleet.actionTimer = (fleet.actionTimer or 0) + dt
                    if fleet.actionTimer >= interval then
                        fleet.actionTimer = fleet.actionTimer - interval
                        resolveFleetOrder(fleet, game)
                    end
                end
            end
        end
    end
end

---@return PlayerArmySave
function PlayerArmy:snapshot()
    local fleets = {}
    for _, f in ipairs(self.fleets) do
        local ships = {} ---@type ArmyShip[]
        for _, s in ipairs(f.ships) do
            ships[#ships + 1] = {
                id = s.id, name = s.name, classKey = s.classKey, hullId = s.hullId,
                power = s.power, hp = s.hp, maxHp = s.maxHp, upkeep = s.upkeep,
                archetype = s.archetype, sizeClass = s.sizeClass, commissioned = s.commissioned,
            }
        end
        ---@type integer[]|nil
        local routeCopy = nil
        if f.route then
            routeCopy = {}
            for i, id in ipairs(f.route) do routeCopy[i] = id end
        end
        fleets[#fleets + 1] = { ---@type ArmyFleet
            id = f.id, name = f.name, systemId = f.systemId, order = f.order,
            targetSystemId = f.targetSystemId, route = routeCopy,
            legProgress = f.legProgress or 0, ships = ships,
            actionTimer = f.actionTimer or 0, lastReport = f.lastReport,
        }
    end
    ---@type table<integer, number>
    local raidCooldowns = {}
    for sysId, remaining in pairs(self.raidCooldowns or {}) do
        if type(remaining) == "number" and remaining > 0 then
            raidCooldowns[sysId] = remaining
        end
    end
    return {
        fleets = fleets,
        nextFleetId = self.nextFleetId,
        nextShipId = self.nextShipId,
        selectedFleetId = self.selectedFleetId,
        upkeepTimer = self.upkeepTimer,
        patrolBudget = self.patrolBudget or 0,
        raidCooldowns = raidCooldowns,
    }
end

---@param data PlayerArmySave|nil
function PlayerArmy:restore(data)
    self:reset()
    if not data then return end
    self.nextFleetId = tonumber(data.nextFleetId) or 1
    self.nextShipId = tonumber(data.nextShipId) or 1
    self.selectedFleetId = data.selectedFleetId
    self.upkeepTimer = tonumber(data.upkeepTimer) or 0
    self.patrolBudget = tonumber(data.patrolBudget) or 0
    if type(data.raidCooldowns) == "table" then
        for sysId, remaining in pairs(data.raidCooldowns) do
            local num = tonumber(remaining)
            if num and num > 0 then
                self.raidCooldowns[sysId] = num
            end
        end
    end
    for _, f in ipairs(data.fleets or {}) do
        if type(f) == "table" and f.id then
            self.fleets[#self.fleets + 1] = {
                id = f.id,
                name = f.name or ("Fleet " .. tostring(f.id)),
                systemId = f.systemId or 1,
                order = f.order or "idle",
                targetSystemId = f.targetSystemId,
                route = f.route,
                legProgress = tonumber(f.legProgress) or 0,
                ships = f.ships or {},
                actionTimer = tonumber(f.actionTimer) or 0,
                lastReport = f.lastReport,
            }
        end
    end
end

return PlayerArmy
