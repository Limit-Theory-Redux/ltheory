local Polities = require("Modules.NPC.Polities")
local PlayerFaction = require("Modules.NPC.PlayerFaction")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Items = require("Shared.Registries.Items")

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

---@class PlayerArmy
local PlayerArmy = {
    ---@type ArmyFleet[]
    fleets = {},
    nextFleetId = 1,
    nextShipId = 1,
    selectedFleetId = nil, ---@type integer|nil
    upkeepTimer = 0,
}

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
        desc = "Balanced medium warship. Backbone of border defence and raiding.",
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

--- Resolve one offscreen engagement / mission tick for a stationed fleet.
---@param fleet ArmyFleet
---@param game Meridian
local function resolveFleetOrder(fleet, game)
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

    if fleet.order == "garrison" or fleet.order == "patrol" then
        if isYours then
            Polities:fortify(sysId, 0.03 + math.min(0.06, power / 3000))
        end
        local bounty = math.floor(power * 14 + 0.5)
        if bounty > 0 then
            PlayerWallet:add(bounty, fleet.name .. " patrol bounties")
        end
        fleet.lastReport = string.format("Patrolling %s (+%d cr)", sysName, bounty)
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
    local hostility = (sys and sys.hostility) or 2
    local enemyPower = 90 + ctrl * 240 + hostility * 32

    if fleet.order == "raid" then
        local ratio = power / math.max(40, enemyPower)
        local drain = math.min(0.22, 0.06 + 0.08 * ratio)
        Polities:move(sysId, owner and owner.id or "", Polities.PLAYER, drain)
        local loot = math.floor(power * 34 * math.min(1.5, ratio) + 0.5)
        PlayerWallet:add(loot, fleet.name .. " raid spoils")
        local lost = applyAttrition(fleet, math.min(0.28, 0.08 / math.max(0.35, ratio)))
        local lostTxt = lost > 0 and string.format(", %d lost", lost) or ""
        fleet.lastReport = string.format("Raided %s: -%d%% share, +%d cr%s",
            sysName, math.floor(drain * 100 + 0.5), loot, lostTxt)
        if lost > 0 then
            game:notify(string.format("%s raided %s and lost %d ship%s (%s taken).",
                fleet.name, sysName, lost, lost == 1 and "" or "s", require("Modules.Economy.Managers.PlayerWallet").format(loot)),
                { 1.0, 0.55, 0.30 })
        end
    elseif fleet.order == "invade" then
        local ratio = power / math.max(50, enemyPower)
        if ratio >= 0.72 then
            local drain = math.min(0.60, 0.25 + 0.22 * math.min(2.0, ratio))
            Polities:move(sysId, owner and owner.id or "", Polities.PLAYER, drain)
            local lost = applyAttrition(fleet, math.min(0.35, 0.14 / math.max(0.45, ratio)))
            local newCtrl = Polities:controlOf(sysId)
            if newCtrl <= 0.18 then
                if PlayerFaction.founded then
                    Polities:claimForPlayer(sysId, 0.72)
                    fleet.order = "garrison"
                    fleet.lastReport = string.format("CAPTURED %s (%d lost)", sysName, lost)
                    game:alert("SYSTEM TAKEN", string.format("%s has taken %s for %s.",
                        fleet.name, sysName, PlayerFaction.name), PlayerFaction:color())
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
            local lost = applyAttrition(fleet, 0.26)
            fleet.lastReport = string.format("Driven back at %s: its garrison is too strong (%d lost)",
                sysName, lost)
            game:notify(string.format("%s is taking heavy fire in %s: the garrison there is too strong for it.",
                fleet.name, sysName), { 1.0, 0.38, 0.30 })
            if PlayerArmy.fleetHealthPct(fleet) < 28 then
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

--- Per-frame tick: jump transit, offscreen fleet combat/conquest, and upkeep.
---@param game Meridian
---@param dt number
function PlayerArmy:update(game, dt)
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
                        fleet.lastReport = string.format("Arrived in %s (%s)", sName, fleet.order:upper())
                        game:logMessage(string.format("%s has arrived in %s and is carrying out its orders (%s).",
                            fleet.name, sName, fleet.order), { 0.35, 0.88, 0.82 })
                        -- If fleet arrived in the player's current system, sync live 3D ships
                        if fleet.systemId == game.currentSystemId and game.syncArmyShips then
                            game:syncArmyShips()
                        end
                    end
                end
            elseif fleet.order ~= "idle" then
                local interval = (fleet.order == "invade") and 28 or (fleet.order == "raid" and 34 or 42)
                fleet.actionTimer = (fleet.actionTimer or 0) + dt
                if fleet.actionTimer >= interval then
                    fleet.actionTimer = fleet.actionTimer - interval
                    resolveFleetOrder(fleet, game)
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
    return {
        fleets = fleets,
        nextFleetId = self.nextFleetId,
        nextShipId = self.nextShipId,
        selectedFleetId = self.selectedFleetId,
        upkeepTimer = self.upkeepTimer,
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
