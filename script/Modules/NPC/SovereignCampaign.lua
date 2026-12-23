local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")
local Actions = require("Modules.NPC.Actions")
local Copy = require("Shared.Copy")

---@alias CampaignMode "siege"|"invade"|"raid"|"garrison"

---@class (exact) CampaignTheaterSaved
---@field systemId integer
---@field mode CampaignMode
---@field ownerId string
---@field ownerName string
---@field defendersKilled integer
---@field friendlyLosses integer
---@field controlDrained number
---@field waveTimer number
---@field garrisonTimer number

---@class (exact) CampaignTheater: CampaignTheaterSaved
---@field activeSiege boolean
---@field defenderRecords NpcRecord[]

---@class (exact) SovereignCampaignSave
---@field theaters table<integer, CampaignTheaterSaved>

---@class (exact) DefenseWaveOptions
---@field isSiege boolean|nil
---@field count integer|nil
---@field flagship boolean|nil
---@field weakScale number|nil
---@field anchor { x: number, y: number, z: number }|nil

--- Shared sovereign campaign coordinator unifying:
---   - Offscreen `PlayerArmy` orders (`raid`, `invade`, `garrison`)
---   - Live 3D in-system warship combat (`OutpostsAndForces.lua`)
---   - `PlayerFaction` military sieges (`PlayerFaction.lua`)
---
--- When the player enters a contested system, live defender kills (by the player
--- or friendly army warships) and friendly losses feed directly into the same
--- `Polities` control share and theater state that offscreen ticks advance when
--- the player leaves.
---@class (exact) SovereignCampaign
---@field theaters table<integer, CampaignTheater>
---@field MAX_LIVE_DEFENDERS integer
---@field WAVE_INTERVAL number
---@field GARRISON_INTERVAL number
---@field CAPTURE_THRESHOLD number
---@field pruneDefenders fun(theater: CampaignTheater): integer
local SovereignCampaign = {
    ---@type table<integer, CampaignTheater>
    theaters = {},
    MAX_LIVE_DEFENDERS = 6,
    WAVE_INTERVAL = 24.0,
    GARRISON_INTERVAL = 42.0,
    CAPTURE_THRESHOLD = 0.18,
}

---@return PlayerArmy
local function playerArmy()
    return require("Modules.NPC.PlayerArmy")
end

---@return PlayerFaction
local function playerFaction()
    return require("Modules.NPC.PlayerFaction")
end

---@param systemId integer
---@param mode CampaignMode
---@return CampaignTheater
local function makeTheater(systemId, mode)
    local owner = Polities:ownerOf(systemId)
    return {
        systemId = systemId,
        mode = mode,
        ownerId = (owner and owner.id) or "pirate",
        ownerName = (owner and owner.name) or "Local Defense",
        defendersKilled = 0,
        friendlyLosses = 0,
        controlDrained = 0,
        waveTimer = 0,
        garrisonTimer = 0,
        activeSiege = (mode == "siege"),
        defenderRecords = {},
    }
end

---@param mode CampaignMode
---@return integer
local function modePriority(mode)
    if mode == "siege" then return 4 end
    if mode == "invade" then return 3 end
    if mode == "raid" then return 2 end
    return 1
end

function SovereignCampaign:reset()
    self.theaters = {}
end

---@param systemId integer
---@return CampaignTheater|nil
function SovereignCampaign:getTheater(systemId)
    return self.theaters[systemId]
end

---@param systemId integer
---@param mode CampaignMode
---@return CampaignTheater
function SovereignCampaign:ensureTheater(systemId, mode)
    local t = self.theaters[systemId]
    if not t then
        t = makeTheater(systemId, mode)
        self.theaters[systemId] = t
    else
        if modePriority(mode) > modePriority(t.mode) then
            t.mode = mode
        end
        if mode == "siege" then
            t.activeSiege = true
        end
        local owner = Polities:ownerOf(systemId)
        if owner and not owner.isPlayer then
            t.ownerId = owner.id
            t.ownerName = owner.name
        end
    end
    return t
end

--- Register a military siege's defender records in the shared theater.
---@param systemId integer
---@param ownerId string
---@param ownerName string
---@param records NpcRecord[]
---@return CampaignTheater
function SovereignCampaign:registerSiege(systemId, ownerId, ownerName, records)
    local t = self:ensureTheater(systemId, "siege")
    t.ownerId = ownerId
    t.ownerName = ownerName
    t.activeSiege = true
    t.mode = "siege"
    t.defenderRecords = {}
    for _, r in ipairs(records) do
        t.defenderRecords[#t.defenderRecords + 1] = r
    end
    return t
end

--- Clear active siege state once a siege concludes or is abandoned.
---@param systemId integer
function SovereignCampaign:completeSiege(systemId)
    local t = self.theaters[systemId]
    if not t then return end
    t.activeSiege = false
    t.defenderRecords = {}
    self:syncTheaters()
end

--- Prune dead/removed records from a theater's live defender list and return count alive.
---@param theater CampaignTheater
---@return integer alive
function SovereignCampaign.pruneDefenders(theater)
    ---@type NpcRecord[]
    local kept = {}
    for _, r in ipairs(theater.defenderRecords or {}) do
        if r and not r.dead and not r.removed and r.entity and r.entity:isValid() then
            kept[#kept + 1] = r
        end
    end
    theater.defenderRecords = kept
    return #kept
end

--- Synchronize active theaters from stationed `PlayerArmy` fleets and `PlayerFaction` sieges.
--- Removes orphaned theaters that no longer have any stationed fleet or active/pending siege.
function SovereignCampaign:syncTheaters()
    local army = playerArmy()
    local pf = playerFaction()

    ---@type table<integer, CampaignMode>
    local desired = {}

    if pf.activeSiege and pf.activeSiege.systemId then
        desired[pf.activeSiege.systemId] = "siege"
    end
    if pf.pendingSiegeSystemId then
        desired[pf.pendingSiegeSystemId] = "siege"
    end

    for _, fleet in ipairs(army.fleets or {}) do
        local stationed = (not fleet.route or #fleet.route == 0) and #fleet.ships > 0
        if stationed then
            local ord = fleet.order
            if ord == "invade" or ord == "raid" or ord == "garrison" then
                local mode = ord ---@type CampaignMode
                local cur = desired[fleet.systemId]
                if not cur or modePriority(mode) > modePriority(cur) then
                    desired[fleet.systemId] = mode
                end
            end
        end
    end

    for sysId, mode in pairs(desired) do
        local t = self.theaters[sysId]
        if not t then
            t = makeTheater(sysId, mode)
            self.theaters[sysId] = t
        else
            t.mode = mode
            t.activeSiege = (pf.activeSiege ~= nil and pf.activeSiege.systemId == sysId)
            local owner = Polities:ownerOf(sysId)
            if owner and not owner.isPlayer then
                t.ownerId = owner.id
                t.ownerName = owner.name
            end
        end
    end

    for sysId in pairs(self.theaters) do
        if not desired[sysId] then
            self.theaters[sysId] = nil
        end
    end
end

--- Whether `systemId` is currently running as a live 3D theater in `game`.
--- Returns false in headless offscreen simulations where `game.npcs` is absent.
---@param systemId integer
---@param game Meridian|nil
---@return boolean
function SovereignCampaign:isLiveTheater(systemId, game)
    if not game or not game.npcs then return false end
    if game.currentSystemId ~= systemId then return false end
    if game.docked or game.jump or game.playerDead then return false end
    local t = self.theaters[systemId]
    if not t then
        self:syncTheaters()
        t = self.theaters[systemId]
    end
    return t ~= nil
end

--- Pick a live hostile target entity (player ship or an active friendly army ship) for defenders.
---@param game Meridian
---@return Entity|nil
local function pickPlayerTarget(game)
    if game.playerShip and game.playerShip:isValid() and not game.playerDead then
        return game.playerShip
    end
    for _, rec in pairs(game.armyRecords or {}) do
        if rec and not rec.dead and not rec.removed and rec.entity and rec.entity:isValid() then
            return rec.entity
        end
    end
    return nil
end

--- Pick a live defender entity in `systemId` for friendly army ships to attack.
---@param systemId integer
---@return Entity|nil
function SovereignCampaign:activeDefenderTarget(systemId)
    local t = self.theaters[systemId]
    if not t then return nil end
    self.pruneDefenders(t)
    for _, r in ipairs(t.defenderRecords) do
        if r.entity and r.entity:isValid() and not r.dead and not r.removed then
            return r.entity
        end
    end
    return nil
end

--- Spawn a wave of owner-aligned defense ships (lawful `"security"` or pirate `"pirate"`)
--- with `faction = ownerId` and explicit `Actions.Attack` orders targeting player forces.
---@param game Meridian
---@param systemId integer
---@param opts DefenseWaveOptions|nil
---@return NpcRecord[] records
function SovereignCampaign:spawnDefenseWave(game, systemId, opts)
    ---@type NpcRecord[]
    local records = {}
    if not game or not game.npcs then return records end
    local anchor = (opts and opts.anchor) or (game.shipPosition and game:shipPosition())
    if not anchor then return records end

    local owner = Polities:ownerOf(systemId)
    local ownerId = (owner and not owner.isPlayer and owner.id) or "pirate"
    local ownerShort = (owner and owner.short) or "System"
    local isLawful = (owner ~= nil and owner.kind == Factions.Security)
    local role = isLawful and "security" or "pirate"
    local rolesTbl = Config and Config.game and Config.game.npc and Config.game.npc.roles
    local base = (rolesTbl and (rolesTbl[role] or rolesTbl.pirate)) or {
        maxHealth = 300,
        maxShield = 180,
        shieldRegen = 8,
        scale = 0.025,
    }

    local isSiege = opts and opts.isSiege == true
    local weak = (opts and opts.weakScale) or 1.0
    local wantFlagship = opts and opts.flagship == true
    local escortCount = (opts and opts.count) or (isSiege and 3 or 2)

    local theater = self:ensureTheater(systemId, isSiege and "siege" or "invade")
    local aliveNow = self.pruneDefenders(theater)
    local budget = math.max(0, self.MAX_LIVE_DEFENDERS - aliveNow)
    if budget <= 0 then return records end

    local rng = RNG.Create((game.seed or 1) + systemId * 409 + math.floor((game.simTime or 0) * 10) + theater.defendersKilled * 17)
    local angle = rng:getUniform() * math.pi * 2
    local dist = 2.6
    local spot = {
        x = anchor.x + math.cos(angle) * dist,
        y = anchor.y + (rng:getUniform() - 0.5) * 0.4,
        z = anchor.z + math.sin(angle) * dist,
    }

    ---@type NpcRecord|nil
    local boss = nil
    if wantFlagship and budget > 0 then
        local hpMult = isLawful and 3.4 or 5.2
        local shMult = isLawful and 3.2 or 4.4
        boss = game.npcs:spawn(role, spot, rng:get64(), {
            faction = ownerId,
            maxHealth = (base.maxHealth or 300) * hpMult * weak,
            maxShield = (base.maxShield or 180) * shMult * weak,
            shieldRegen = (base.shieldRegen or 8) * 3.0,
            scale = (base.scale or 0.025) * 1.65,
            sizeClass = "large",
        })
        if boss then
            boss.label = string.format("%s Flagship", ownerShort)
            if boss.labelEntry then boss.labelEntry.label = boss.label end
            boss.campaignSystemId = systemId
            boss.campaignRole = "flagship"
            if isSiege then boss.siegeSystemId = systemId end
            records[#records + 1] = boss
            theater.defenderRecords[#theater.defenderRecords + 1] = boss
            budget = budget - 1
        end
    end

    local toSpawn = math.min(escortCount, budget)
    for i = 1, toSpawn do
        local pos = game.npcs.near and game.npcs:near(spot, 0.55) or spot
        local escort = game.npcs:spawn(role, pos, rng:get64(), {
            faction = ownerId,
            maxHealth = (base.maxHealth or 300) * (isLawful and 1.25 or 1.6) * weak,
            maxShield = (base.maxShield or 180) * (isLawful and 1.25 or 1.5) * weak,
        })
        if escort then
            escort.label = string.format("%s Defender %d", ownerShort, i)
            if escort.labelEntry then escort.labelEntry.label = escort.label end
            escort.campaignSystemId = systemId
            escort.campaignRole = boss and "escort" or "defender"
            if isSiege then escort.siegeSystemId = systemId end
            if boss and game.npcs.assignGuard then game.npcs:assignGuard(escort, boss) end
            records[#records + 1] = escort
            theater.defenderRecords[#theater.defenderRecords + 1] = escort
        end
    end

    local target = pickPlayerTarget(game)
    for _, r in ipairs(records) do
        if r.pilot and target then
            r.pilot:clearActions(r)
            r.pilot:pushAction(Actions.Attack(target))
        end
    end

    return records
end

--- Direct live friendly army ships in `systemId` to engage active theater defenders.
---@param game Meridian
---@param systemId integer
local function engageLiveArmyShips(game, systemId)
    local target = SovereignCampaign:activeDefenderTarget(systemId)
    if not target then return end
    for _, rec in pairs(game.armyRecords or {}) do
        if rec and not rec.dead and not rec.removed and rec.pilot
            and rec.tacticalOrder ~= "escort" and rec.armyFleet then
            local ord = rec.armyFleet.order
            if ord == "invade" or ord == "raid" then
                if rec.combatTarget ~= target then
                    rec.combatTarget = target
                    rec.pilot:clearActions(rec)
                    rec.pilot:pushAction(Actions.Attack(target))
                end
            end
        end
    end
end

--- Record an offscreen `PlayerArmy` tick so theater counters remain unified.
---@param systemId integer
---@param fleet ArmyFleet
---@param drain number
---@param lost integer
---@param captured boolean
function SovereignCampaign:recordOffscreenTick(systemId, fleet, drain, lost, captured)
    local mode = fleet.order
    if mode ~= "invade" and mode ~= "raid" and mode ~= "garrison" then return end
    local t = self:ensureTheater(systemId, mode)
    if drain and drain > 0 then
        t.controlDrained = t.controlDrained + drain
    end
    if lost and lost > 0 then
        t.friendlyLosses = t.friendlyLosses + lost
    end
    if captured then
        t.mode = "garrison"
        t.activeSiege = false
    end
end

--- Feed a live defender kill (by the player or friendly army/outpost forces)
--- directly into the theater's `Polities` control share and exhaustion state.
---@param game Meridian
---@param record NpcRecord|nil
---@param byPlayer boolean
function SovereignCampaign:onNpcKilled(game, record, byPlayer)
    if not game or not record then return end
    local sysId = record.campaignSystemId or record.siegeSystemId or game.currentSystemId
    if not sysId then return end
    local t = self.theaters[sysId]
    if not t then
        self:syncTheaters()
        t = self.theaters[sysId]
    end
    if not t then return end
    if t.mode ~= "siege" and t.mode ~= "invade" and t.mode ~= "raid" then return end

    local owner = Polities:ownerOf(sysId)
    local ownerId = (owner and not owner.isPlayer and owner.id) or t.ownerId
    if not ownerId or ownerId == Polities.PLAYER then return end

    -- Only count kills of theater/siege defenders or ships belonging to the defending owner
    local isTheaterShip = (record.campaignSystemId == sysId) or (record.siegeSystemId == sysId)
    local isOwnerShip = (record.faction == ownerId)
    if not isTheaterShip and not isOwnerShip then return end

    local drain = (record.campaignRole == "flagship") and 0.14 or 0.08
    if t.mode == "raid" then
        drain = drain * 0.85
    end
    Polities:move(sysId, ownerId, Polities.PLAYER, drain)
    Polities:addExhaustion(ownerId, 0.02)
    t.defendersKilled = t.defendersKilled + 1
    t.controlDrained = t.controlDrained + drain
    self.pruneDefenders(t)

    -- Update fleet reports for stationed fleets in this theater
    local army = playerArmy()
    local pf = playerFaction()
    local sysName = game.galaxy and game.galaxy.systems[sysId] and game.galaxy.systems[sysId].name
        or ("System " .. tostring(sysId))
    local newCtrl = Polities:controlOf(sysId)

    if t.mode == "invade" and not (owner and owner.capital == sysId) then
        local cfg = Config and Config.game and Config.game.playerArmy
        local captureThreshold = (cfg and cfg.invadeCaptureThreshold) or self.CAPTURE_THRESHOLD
        if newCtrl <= captureThreshold then
            if pf.founded and Polities:claimForPlayer(sysId, 0.72) then
                Polities:addExhaustion(ownerId, 0.12)
                Polities:addExhaustion(Polities.PLAYER, 0.04)
                for _, fleet in ipairs(army:fleetsInSystem(sysId)) do
                    if fleet.order == "invade" then
                        fleet.order = "garrison"
                        fleet.lastReport = string.format("CAPTURED %s (%s down)", sysName, Copy.plural(t.defendersKilled, "defender"))
                    end
                end
                t.mode = "garrison"
                t.defenderRecords = {}
                if game.alert then
                    game:alert("SYSTEM TAKEN", string.format("Your forces have taken %s for %s.", sysName, pf.name), pf:color())
                end
                return
            elseif not pf.founded then
                for _, fleet in ipairs(army:fleetsInSystem(sysId)) do
                    if fleet.order == "invade" then
                        fleet.order = "patrol"
                        fleet.lastReport = string.format("Broke %s garrison (found faction to claim)", sysName)
                    end
                end
                if game.alert then
                    game:alert("GARRISON BROKEN", string.format("Your forces broke the garrison of %s. Found a faction to claim it.", sysName), { 1.0, 0.84, 0.30 })
                end
                return
            end
        end
    end

    for _, fleet in ipairs(army:fleetsInSystem(sysId)) do
        if fleet.order == "invade" or fleet.order == "raid" then
            fleet.lastReport = string.format("Fighting in %s: enemy at %d%% (%d down)",
                sysName, math.floor(newCtrl * 100 + 0.5), t.defendersKilled)
        end
    end
    if not byPlayer and game.logMessage then
        game:logMessage(string.format("Campaign in %s: enemy hold down to %d%%.",
            sysName, math.floor(newCtrl * 100 + 0.5)), { 0.35, 0.90, 0.78 })
    end
end

--- Feed a live friendly army warship loss back into the theater state.
---@param game Meridian
---@param fleet ArmyFleet|nil
---@param ship ArmyShip|nil
function SovereignCampaign:onFriendlyLoss(game, fleet, ship)
    if not game or not fleet then return end
    local sysId = fleet.systemId
    local t = self.theaters[sysId]
    if not t then return end
    t.friendlyLosses = t.friendlyLosses + 1
    Polities:addExhaustion(Polities.PLAYER, 0.025)
    if t.mode == "invade" or t.mode == "raid" or t.mode == "siege" then
        Polities:fortify(sysId, 0.025)
    end
    if ship then
        fleet.lastReport = string.format("Lost %s in %s", ship.name,
            game.galaxy and game.galaxy.systems[sysId] and game.galaxy.systems[sysId].name or ("System " .. tostring(sysId)))
    end
end

--- Per-frame campaign coordinator update: syncs theaters, drives live in-system
--- reinforcement waves, garrison fortification, and friendly warship engagement.
---@param game Meridian
---@param dt number
function SovereignCampaign:update(game, dt)
    if dt <= 0 or not game then return end
    self:syncTheaters()

    local curSys = game.currentSystemId
    for sysId, theater in pairs(self.theaters) do
        if sysId ~= curSys then
            -- Player left this system: clear runtime live records so offscreen ticks run cleanly
            if #theater.defenderRecords > 0 then
                theater.defenderRecords = {}
            end
        end
    end

    if not curSys or not self:isLiveTheater(curSys, game) then return end
    local theater = self.theaters[curSys]
    if not theater then return end

    local army = playerArmy()
    local pf = playerFaction()
    local sysName = game.galaxy and game.galaxy.systems[curSys] and game.galaxy.systems[curSys].name
        or ("System " .. tostring(curSys))

    -- Live garrison fortification when player is in an owned garrisoned system
    if theater.mode == "garrison" then
        local cfg = Config and Config.game and Config.game.playerArmy
        local interval = (cfg and cfg.garrisonInterval) or self.GARRISON_INTERVAL
        theater.garrisonTimer = (theater.garrisonTimer or 0) + dt
        if theater.garrisonTimer >= interval then
            theater.garrisonTimer = theater.garrisonTimer - interval
            if pf:ownsSystem(curSys) then
                local totalPower = 0
                for _, fleet in ipairs(army:fleetsInSystem(curSys)) do
                    if fleet.order == "garrison" then
                        totalPower = totalPower + army.fleetPower(fleet)
                        fleet.lastReport = "Fortifying " .. sysName
                    end
                end
                if totalPower > 0 then
                    local base = (cfg and cfg.garrisonFortifyBase) or 0.03
                    local maxBonus = (cfg and cfg.garrisonFortifyMaxBonus) or 0.06
                    local divisor = (cfg and cfg.garrisonFortifyDivisor) or 3000.0
                    Polities:fortify(curSys, base + math.min(maxBonus, totalPower / divisor))
                end
            end
        end
        return
    end

    -- Live hostile theater (`invade` or `raid`): pace defender waves under MAX_LIVE_DEFENDERS
    if theater.mode == "invade" or theater.mode == "raid" then
        local owner = Polities:ownerOf(curSys)
        if not owner or owner.isPlayer then return end
        if theater.mode == "invade" and owner.capital == curSys then return end

        local alive = self.pruneDefenders(theater)
        theater.waveTimer = math.max(0, (theater.waveTimer or 0) - dt)
        local targetDefenders = (theater.mode == "invade") and 4 or 3
        if alive < targetDefenders and theater.waveTimer <= 0 then
            Polities:escalateHostility(Polities.PLAYER, owner.id, {
                action = theater.mode,
                systemId = curSys,
                game = game,
                exhaustion = 0.02,
            })
            local needed = math.min(targetDefenders - alive, self.MAX_LIVE_DEFENDERS - alive)
            if needed > 0 then
                local spawned = self:spawnDefenseWave(game, curSys, {
                    isSiege = false,
                    count = needed,
                    flagship = (theater.mode == "invade" and alive == 0),
                })
                if #spawned > 0 and game.notify then
                    game:notify(string.format("%s defense wave (%d ship%s) engaging in %s!",
                        owner.name, #spawned, #spawned == 1 and "" or "s", sysName), { 1.0, 0.48, 0.28 })
                end
            end
            theater.waveTimer = self.WAVE_INTERVAL
        end
        engageLiveArmyShips(game, curSys)
    elseif theater.mode == "siege" then
        engageLiveArmyShips(game, curSys)
    end
end

---@return SovereignCampaignSave
function SovereignCampaign:snapshot()
    ---@type table<integer, CampaignTheaterSaved>
    local out = {}
    for sysId, t in pairs(self.theaters) do
        out[sysId] = {
            systemId = t.systemId,
            mode = t.mode,
            ownerId = t.ownerId,
            ownerName = t.ownerName,
            defendersKilled = t.defendersKilled or 0,
            friendlyLosses = t.friendlyLosses or 0,
            controlDrained = t.controlDrained or 0,
            waveTimer = t.waveTimer or 0,
            garrisonTimer = t.garrisonTimer or 0,
        }
    end
    return { theaters = out }
end

---@param data SovereignCampaignSave|nil
function SovereignCampaign:restore(data)
    self:reset()
    if type(data) == "table" and type(data.theaters) == "table" then
        for sysId, t in pairs(data.theaters) do
            if type(t) == "table" and t.systemId then
                local id = tonumber(t.systemId) or tonumber(sysId)
                if id then
                    local mode = t.mode
                    if mode ~= "siege" and mode ~= "invade" and mode ~= "raid" and mode ~= "garrison" then
                        mode = "garrison"
                    end
                    self.theaters[id] = {
                        systemId = id,
                        mode = mode,
                        ownerId = type(t.ownerId) == "string" and t.ownerId or "pirate",
                        ownerName = type(t.ownerName) == "string" and t.ownerName or "Local Defense",
                        defendersKilled = tonumber(t.defendersKilled) or 0,
                        friendlyLosses = tonumber(t.friendlyLosses) or 0,
                        controlDrained = tonumber(t.controlDrained) or 0,
                        waveTimer = tonumber(t.waveTimer) or 0,
                        garrisonTimer = tonumber(t.garrisonTimer) or 0,
                        activeSiege = false,
                        defenderRecords = {},
                    }
                end
            end
        end
    end
    -- Prune orphaned theaters and sync with restored PlayerArmy/PlayerFaction state
    self:syncTheaters()
end

return SovereignCampaign
