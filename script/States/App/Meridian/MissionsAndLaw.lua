-- Meridian domain controller: MissionsAndLaw
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class Meridian
    ---@field scan? { record: NpcRecord, t: number }
    local Meridian = MeridianClass
    local ShipVoice = D.ShipVoice
    local FeedbackCue = D.FeedbackCue
    local CoreComponents = D.CoreComponents
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local StationNames = D.StationNames
    local BountyBoard = D.BountyBoard
    local ContractBoard = D.ContractBoard
    local Wanted = D.Wanted
    local StolenGoods = D.StolenGoods
    local Actions = D.Actions
    local LootSystem = D.LootSystem
    local LootData = D.LootData
    local Items = D.Items
    local Reputation = D.Reputation
    local PlayerWallet = D.PlayerWallet
    local PlayerCargo = D.PlayerCargo
    local Factions = D.Factions
    local Comms = D.Comms
    local CommsData = require("Shared.Data.CommsData")
    local Units = require("Shared.Units")
    local SensorText = require("Modules.Sensors.SensorText")

function Meridian:traceNpcLoss()
    if not (Config.game.debug and Config.game.debug.traceNpcLoss) or self.npcLossHooked then return end
    self.npcLossHooked = true
    local Reg = require("Core.ECS.Registry")
    local original = Reg.destroyEntity
    local game = self
    ---@param registry Registry
    ---@param entity Entity
    ---@param mode integer?
    ---@return unknown
    Reg.destroyEntity = function(registry, entity, mode)
        local npcs = game.npcs
        if npcs and entity and entity.id then
            for _, record in ipairs(npcs.records or {}) do
                if record.entity and record.entity.id == entity.id and not record.removing then
                    Log.Warn("NPC ship destroyed from outside NpcSystem: %s (%s)\n%s",
                        tostring(record.label), tostring(record.role), debug.traceback("", 2))
                    break
                end
            end
        end
        return original(registry, entity, mode)
    end
end

--- Where a ship was last seen, in words, for the bounty board.
---@param record NpcRecord
---@return string
function Meridian:lastSeenArea(record)
    local p = record.body and record.body:getPos()
    if not p then return "somewhere in the system" end
    return self:areaOf(p, record.lurkSpot)
end

--- A place in the system, in words: nearest which station or gate (and in
--- an asteroid field, if `lurk`).
---@param p { x: number, y: number, z: number }
---@param lurk NpcPoint|nil the lurk spot among the rocks (`Think.lurkSpot`), if any
---@return string
function Meridian:areaOf(p, lurk)
    local best, bestD = nil, math.huge
    local places = self.npcs and self.npcs.places or {}
    for _, dock in ipairs(places.docks or {}) do
        local q = dock.position
        local d = (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2
        if d < bestD then best, bestD = dock.label, d end
    end
    for _, gate in ipairs(places.gates or {}) do
        local q = gate.position
        local d = (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2
        if d < bestD then best, bestD = "the gate to " .. (gate.destination and gate.destination.name or "?"), d end
    end
    if lurk then
        return "in an asteroid field" .. (best and (", nearest " .. best) or "")
    end
    return best and ("near " .. best) or "somewhere in the system"
end

---@class NpcRoleStatsConfig
---@field sizeClass? string
---@field armor? number
---@field offenseTier? integer
---@field maxHealth? number
---@field maxShield? number
---@field shieldRegen? number
---@field scale? number
---@field maxSpeed? number
---@field label? string

--- Build a bounty target: a pirate of its tier (tougher and bigger up the
--- list, Config.game.bounties.tiers) where the offer says it lurks, named
--- for it, with its escorts, ready to run when badly hurt.
---@param offer { tier: integer, callsign: string, spot: NpcPoint|nil }
---@return NpcRecord|nil record
function Meridian:spawnBountyTarget(offer)
    local spawnSpot = offer.spot
    if not self.npcs or not spawnSpot then return nil end
    local t = BountyBoard.tier(offer.tier)
    ---@type NpcRoleStatsConfig|nil
    local base = Config.game.npc.roles[t.role]
    if not base then return nil end
    self.bountyRng = self.bountyRng or RNG.Create((self.seed or 1) + 131)
    -- Never spawn a bounty target inside or right next to the star
    if self.starEntity and self.starEntity:isValid() then
        local tr = self.starEntity:get(PhysicsComponents.Transform)
        if tr then
            local sp = tr:getPos()
            local minDist = math.max((tr:getScale() or 1) * Config.game.starHazard.outer * 1.25, 20.0)
            local dx, dy, dz = spawnSpot.x - sp.x, spawnSpot.y - sp.y, spawnSpot.z - sp.z
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            if dist < minDist then
                if dist < 1e-4 then dx, dy, dz, dist = 1, 0, 0, 1 end
                local k = (minDist * 1.15) / dist
                spawnSpot = { x = sp.x + dx * k, y = sp.y + dy * k, z = sp.z + dz * k }
                offer.spot = spawnSpot
            end
        end
    end
    ---@type string|nil
    local sizeClass = t.sizeClass or base.sizeClass
    if not t.sizeClass and sizeClass ~= "capital" and (t.scale or 1) >= 1.3 then
        sizeClass = "large"
    end
    local armor = t.armor ~= nil and t.armor or base.armor
    local rawOffenseTier = t.offenseTier or base.offenseTier
    local offenseTier = rawOffenseTier and math.floor(rawOffenseTier) or nil
    local record = self.npcs:spawn(t.role, spawnSpot, self.bountyRng:get64(), {
        maxHealth = (base.maxHealth or 300) * (t.health or 1),
        maxShield = (base.maxShield or 0) * (t.shield or 1),
        shieldRegen = (base.shieldRegen or 0) * (t.shield or 1),
        armor = armor,
        offenseTier = offenseTier,
        scale = (base.scale or 0.025) * (t.scale or 1),
        sizeClass = sizeClass,
    })
    if not record then return nil end
    record.label = string.format("%s '%s'", t.name, offer.callsign)
    record.labelEntry.label = record.label
    record.bountyTier = offer.tier
    if (t.flee or 0) > 0 then record.fleeAt = t.flee end
    ---@type string[]|nil
    local escortRoles = t.escortRoles
    for i = 1, t.escorts or 0 do
        local escortRole = (escortRoles and escortRoles[i])
            or (escortRoles and escortRoles[#escortRoles])
            or t.escortRole
            or "pirate"
        local guard = self.npcs:spawn(escortRole, self.npcs:near(spawnSpot, 0.6), self.bountyRng:get64())
        if guard then self.npcs:assignGuard(guard, record) end
    end
    return record
end

--- A tracked bounty target engaged the player: emit a nemesis or bounty taunt.
---@param record NpcRecord
function Meridian:onBountyEngaged(record)
    if not record or record._bountyTauntedEngage then return end
    local contract = BountyBoard:contractOn(record)
    if not contract then return end
    BountyBoard.buildDossier(self, contract)
    record._bountyTauntedEngage = true
    Comms.emitBountyTaunt(self, record, contract, "engage")
end

--- A bounty target ran for a gate: say so, so the player can cut it off.
---@param record NpcRecord
---@param gate JumpGatePlacement|nil
function Meridian:onBountyFleeing(record, gate)
    local contract = BountyBoard:contractOn(record)
    if not contract then return end
    BountyBoard.buildDossier(self, contract)
    Comms.emitBountyTaunt(self, record, contract, "flee", gate)
    self:notify(string.format("'%s' is running for the gate to %s.", contract.callsign,
        gate and gate.destination and gate.destination.name or "?"), { 1.0, 0.7, 0.3 })
end

--- An escort contract's trader, launched from the station that posted it,
--- bound for its destination (Actions.Convoy, paced by updateEscorts).
---@param offer Contract
---@param dock StationDock the station's dock
---@return NpcRecord|nil record
function Meridian:spawnConvoy(offer, dock)
    if not self.npcs or not self.npcs.places then return nil end
    local places, t = self.npcs.places, offer.escortTo
    if not t then return nil end
    ---@type { position: { x: number, y: number, z: number }|Position, dock?: StationDock, gate?: JumpGatePlacement }|nil
    local to
    if t.kind == "station" then
        for _, d in ipairs(places.docks or {}) do
            if d.key == t.key then to = { position = self.npcs:dockingPoint(d), dock = d } end
        end
    else
        for _, g in ipairs(places.gates or {}) do
            if g.destination and g.destination.id == t.gateTo then to = { position = g.position, gate = g } end
        end
    end
    if not to then return nil end
    ---@type { maxDistance?: number, traderHealth: number, cruiseSpeed?: number }
    local ec = Config.game.contracts.escort
    local tierCfg = ContractBoard.tier(offer.tier)
    local healthMult = (ec.traderHealth or 3.5) * (tierCfg.traderHealthMult or 1.0)
    ---@type { maxHealth: number, maxShield?: number, maxSpeed: number }
    local base = Config.game.npc.roles.trader
    self.convoyRng = self.convoyRng or RNG.Create((self.seed or 1) + 173)
    local start = self.npcs:dockingPoint(dock)
    local rawDx, rawDy, rawDz = to.position.x - start.x, to.position.y - start.y, to.position.z - start.z
    local rawDist = math.sqrt(rawDx * rawDx + rawDy * rawDy + rawDz * rawDz)
    local maxLeg = ec.maxDistance or 18.0
    if rawDist > maxLeg * 1.25 then
        -- Cap escort leg to a crisp safe jump-point distance along the route
        local scale = maxLeg / math.max(1e-4, rawDist)
        to = {
            position = Position(start.x + rawDx * scale, start.y + rawDy * scale, start.z + rawDz * scale),
        }
    end
    local record = self.npcs:spawn("trader", start, self.convoyRng:get64(), {
        maxHealth = base.maxHealth * healthMult,
        maxShield = (base.maxShield or 0) * healthMult,
    })
    if not record then return nil end
    -- Named for the contract while it runs; its own name again after
    -- (ContractBoard.releaseConvoy)
    record.plainLabel = record.label
    record.label = string.format("Convoy '%s'", offer.convoy)
    record.labelEntry.label = record.label
    -- Planned wave trigger points along the short route (2 or 3 structured waves)
    local waveCount = math.max(1, math.min(3, offer.ambushes or 2))
    local marks = waveCount == 1 and { 0.50 }
        or (waveCount == 2 and { 0.30, 0.72 } or { 0.24, 0.56, 0.86 })
    local dx, dy, dz = to.position.x - start.x, to.position.y - start.y, to.position.z - start.z
    local cruiseSpeed = ec.cruiseSpeed or math.max(0.45, base.maxSpeed)
    record.convoy = {
        contract = offer, total = math.sqrt(dx * dx + dy * dy + dz * dz),
        marks = marks, nextMark = 1, totalWaves = waveCount,
        hold = true, speed = cruiseSpeed, ambushers = {},
    }
    record.pilot:clearActions(record)
    record.pilot:pushAction(Actions.Convoy(to))
    return record
end

--- Each step: the escorted traders' pace (brisk cruise or the escort's speed
--- while close, waiting while not), planned enemy waves along the way, and
--- completion once the convoy reaches its safe warp point.
---@param _dt number
function Meridian:updateEscorts(_dt)
    ---@type { maxDistance?: number, traderHealth?: number, cruiseSpeed?: number, leash?: number, leashSeconds?: number }
    local ec = Config.game.contracts.escort
    for _, k in ipairs(ContractBoard.contracts) do
        local record = k.record
        local c = record and record.convoy
        if record and c and not k.over then
            ---@type string|nil
            local ended
            if record.dead or record.removed and not c.arrived then
                ended = "lost"
            elseif c.arrived then
                ended = "arrived"
            end
            if ended == "lost" then
                k.over = true
                ContractBoard:finish(k, false)
                Reputation:modify(Factions.Trader or "trader", -(k.standing or Config.game.contracts.standing))
                FeedbackCue.emit("escort_failed")
                Comms.emitEscortComms(self, k, "lost")
                Comms.emitContractEvent(self, k, "fail")
                self:alert("CONTRACT FAILED", string.format("'%s' was destroyed. The escort contract failed.", k.convoy), { 1.0, 0.4, 0.3 })
            elseif ended == "arrived" then
                ContractBoard:complete(k)
                FeedbackCue.emit("escort_complete")
                Comms.emitEscortComms(self, k, "arrived")
                self:alert("ESCORT COMPLETE", string.format("'%s' reached safe warp space. Hand the contract in at %s for %s.",
                    k.convoy, k.issuerLabel or "the station", PlayerWallet.format(k.reward)), { 0.45, 0.95, 0.6 })
            else
                -- Pace: brisk cruise speed (or matching escort if faster), while close
                local ship = self.playerShip
                local rb = ship and ship:get(PhysicsComponents.RigidBody)
                local body = rb and rb:getRigidBody()
                local speed = body and body:getSpeed() or 0
                local d = math.huge
                if body and not self.docked and not self.playerDead then
                    local p, q = body:getPos(), record.body:getPos()
                    d = math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2)
                end
                c.escortDist = d
                local leash = math.max(ec.leash or 18, speed * (ec.leashSeconds or 3.0))
                -- Ambushers still about hold it up
                local alive = 0
                for _, a in ipairs(c.ambushers) do
                    if not a.dead and not a.removed then alive = alive + 1 end
                end
                if c.ambushed and alive == 0 then
                    c.ambushed = false
                    local cleared = c.nextMark - 1
                    local totalW = c.totalWaves or #c.marks
                    FeedbackCue.emit("escort_wave_cleared")
                    Comms.emitEscortComms(self, k, "wave_clear", { wave = cleared, totalWaves = totalW })
                    self:notify(string.format("Wave %d/%d cleared! '%s' resuming course.", cleared, totalW, k.convoy),
                        { 0.45, 0.95, 0.6 })
                end
                c.hold = d > leash or alive > 0
                local cruiseSpeed = ec.cruiseSpeed or math.max(0.45, Config.game.npc.roles.trader.maxSpeed)
                c.speed = math.max(cruiseSpeed, speed)
                if not c.hold and not c.departedSaid then
                    c.departedSaid = true
                    Comms.emitEscortComms(self, k, "departure")
                end
                if not c.hold and c.waitingSaid then c.waitingSaid = nil end
                if c.hold and alive == 0 and d < math.huge and not c.waitingSaid and d > leash * 2.5 then
                    c.waitingSaid = true
                    Comms.emitEscortComms(self, k, "waiting")
                end
                -- Planned enemy waves at structured checkpoints along the route
                local mark = c.marks[c.nextMark]
                if mark and not c.ambushed and c.remaining and c.total > 0 and 1 - c.remaining / c.total >= mark then
                    local waveIdx = c.nextMark
                    local totalW = c.totalWaves or #c.marks
                    c.nextMark = c.nextMark + 1
                    c.ambushed = true
                    local q = record.body:getPos()
                    local tierCfg = ContractBoard.tier(k.tier)
                    ---@type { role: string, isBoss?: boolean, opts?: { maxHealth?: number, maxShield?: number } }[]
                    local waveSpecs = {}
                    local isBossWave = (waveIdx >= totalW)
                    ---@type string
                    local waveLabel
                    if waveIdx == 1 then
                        for _, roleName in ipairs(tierCfg.escortWave1 or { "pirateScout", "pirateScout" }) do
                            waveSpecs[#waveSpecs + 1] = { role = roleName }
                        end
                        waveLabel = string.format("Wave 1/%d: %s raiders intercepting '%s'.",
                            totalW, tierCfg.name or "Local", k.convoy)
                    elseif not isBossWave then
                        for _, roleName in ipairs(tierCfg.escortWaveMid or { "pirate", "pirate", "pirateScout" }) do
                            waveSpecs[#waveSpecs + 1] = { role = roleName }
                        end
                        waveLabel = string.format("Wave %d/%d: heavy raiders ambushing '%s'.", waveIdx, totalW, k.convoy)
                    else
                        local bossRole = tierCfg.escortBoss or "pirate"
                        local pBase = (Config.game.npc.roles[bossRole] or Config.game.npc.roles.pirate) --[[@as { maxHealth?: number, maxShield?: number, label?: string }]]
                        local bossScale = tierCfg.escortBossScale or 1.25
                        waveSpecs[#waveSpecs + 1] = {
                            role = bossRole,
                            isBoss = true,
                            opts = {
                                maxHealth = (pBase.maxHealth or 300) * bossScale,
                                maxShield = (pBase.maxShield or 150) * bossScale,
                            },
                        }
                        for _, roleName in ipairs(tierCfg.escortBossGuards or { "pirate", "pirateScout" }) do
                            waveSpecs[#waveSpecs + 1] = { role = roleName }
                        end
                        waveLabel = string.format("Wave %d/%d (boss): %s wing closing on '%s'.",
                            waveIdx, totalW, pBase.label or "heavy raider", k.convoy)
                    end
                    local bossRecord = nil
                    for _, spec in ipairs(waveSpecs) do
                        local pirate = self.npcs:spawn(spec.role, self.npcs:near(q, 2.4), self.convoyRng:get64(), spec.opts)
                        if pirate then
                            pirate.pilot:clearActions(pirate)
                            pirate.pilot:pushAction(Actions.Attack(record.entity))
                            c.ambushers[#c.ambushers + 1] = pirate
                            if spec.isBoss then bossRecord = pirate end
                        end
                    end
                    FeedbackCue.emit("escort_ambush")
                    Comms.emitEscortComms(self, k, "wave_start", { wave = waveIdx, totalWaves = totalW, position = q })
                    if isBossWave then
                        Comms.emitEscortComms(self, k, "wave_boss_taunt", {
                            wave = waveIdx, totalWaves = totalW, boss = bossRecord, position = q,
                        })
                    end
                    self:notify(waveLabel, { 1.0, 0.45, 0.3 })
                end
            end
        end
    end
end

--- The pirates come for a renowned hunter (Config.game.bounties.revenge,
--- from renown rank Config.game.fame.huntedFrom):
--- every few minutes in a dangerous enough system, a hunter -- a nemesis
--- if there is one -- and its escorts arrive close by and attack. Its kill
--- earns a voucher like a contract's.
---@param dt number
function Meridian:updateRevenge(dt)
    ---@type { distance: number, minHostility: number, interval: { min: number, max: number } }|nil
    local cfg = Config.game.bounties.revenge
    local level = require("Modules.NPC.Renown"):level()
    local from = Config.game.fame.huntedFrom
    if not cfg or level < from then return end
    if self.docked or self.playerDead or not self.npcs or not self.npcs.places or not self:isTravelGame() then return end
    local _, hostility = self:currentHostility()
    if (hostility or 0) < cfg.minHostility then return end
    self.bountyRng = self.bountyRng or RNG.Create((self.seed or 1) + 131)
    if not self.revengeTimer then
        self.revengeTimer = self.bountyRng:getUniformRange(cfg.interval.min, cfg.interval.max)
    end
    self.revengeTimer = self.revengeTimer - dt
    if self.revengeTimer > 0 then return end
    self.revengeTimer = self.bountyRng:getUniformRange(cfg.interval.min, cfg.interval.max)
    -- One hunt at a time
    for _, c in ipairs(BountyBoard.contracts) do
        if c.revenge and not c.record.dead and not c.record.removed then return end
    end
    local here = self:shipPosition()
    if not here then return end
    local nemesis = BountyBoard:topNemesis()
    local tierCount = #Config.game.bounties.tiers
    local tier = nemesis and nemesis.tier
        or math.min(tierCount, 2 + level - from)
    local callsign = nemesis and nemesis.callsign or BountyBoard:newCallsign()
    local dir = self.bountyRng:getDir3()
    local spot = { x = here.x + dir.x * cfg.distance, y = here.y + dir.y * cfg.distance * 0.3,
                   z = here.z + dir.z * cfg.distance }
    local record = self:spawnBountyTarget({ tier = tier, callsign = callsign, spot = spot })
    if not record then return end
    local tracked = BountyBoard:track(record, tier, callsign, nemesis)
    if tracked then BountyBoard.buildDossier(self, tracked) end
    -- Straight at the player, and its escorts with it
    record.pilot:clearActions(record)
    record.pilot:pushAction(Actions.Attack(self.playerShip))
    local t = BountyBoard.tier(tier)
    local shipClass = BountyBoard.shipClass(tier)
    self:alert("PURSUIT", nemesis
        and string.format("Your nemesis '%s' (%s · %s) is here for you.", callsign, t.name, shipClass)
        or string.format("The pirates have sent '%s' (%s · %s) after you.", callsign, t.name, shipClass),
        { 1.0, 0.4, 0.3 })
    if tracked then
        record._bountyTauntedEngage = true
        Comms.emitBountyTaunt(self, record, tracked, "engage")
    end
    ShipVoice.play(nemesis and "nemesis_inbound" or "bounty_hunters_inbound")
end

--- Each step: the law. Heat cools; with enough stars here, security
--- hunters come for the player every few minutes (Config.game.wanted).
---@param dt number
function Meridian:updateWanted(dt)
    Wanted.systemId = self.currentSystemId
    Wanted:update(dt)
    local cfg = Config.game.wanted
    local stars = Wanted:stars()
    if stars < cfg.huntersAt or self.docked or self.playerDead or not self.npcs or not self:isTravelGame() then
        self.hunterTimer = nil
        return
    end
    self.lawRng = self.lawRng or RNG.Create((self.seed or 1) + 191)
    -- The first wave soon after the stars are earned, the next ones later
    self.hunterTimer = (self.hunterTimer or cfg.hunterInterval[1] * 0.25) - dt
    if self.hunterTimer > 0 then return end
    self.hunterTimer = self.lawRng:getUniformRange(cfg.hunterInterval[1], cfg.hunterInterval[2])
    local here = self:shipPosition()
    if not here then return end
    local dir = self.lawRng:getDir3()
    local spot = { x = here.x + dir.x * 4.5, y = here.y + dir.y * 1.2, z = here.z + dir.z * 4.5 }
    local count = stars - cfg.huntersAt + 2
    local base = Config.game.npc.roles.security --[[@as NpcRoleStatsConfig]]
    for _ = 1, count do
        local hunter = self.npcs:spawn("security", self.npcs:near(spot, 1.0), self.lawRng:get64(), {
            maxHealth = (base.maxHealth or 500) * (1 + 0.25 * (stars - cfg.huntersAt)),
            label = "Security Hunter",
        })
        if hunter then
            hunter.pilot:clearActions(hunter)
            hunter.pilot:pushAction(Actions.Attack(self.playerShip))
        end
    end
    self:alert("SECURITY HUNTERS", string.format("Security hunters (%d) have found you.", count), { 1.0, 0.35, 0.3 })
    ShipVoice.play("security_inbound")
end

--- Each step: security ships close to the player scan the hold
--- (Config.game.smuggling): a few seconds in range, then hot goods and
--- contraband are confiscated, and it is a crime. Not while cloaked, docked
--- or already wanted (security shoots then).
---@param dt number
function Meridian:updateScans(dt)
    local cfg = Config.game.smuggling
    if self.docked or self.playerDead or not self.npcs or (self.cloak and self.cloak.active)
        or Wanted:stars() >= 1 or not self:isTravelGame() then
        self.scan = nil
        return
    end
    local here = self:shipPosition()
    if not here then return end
    local now = self.simTime or 0
    local cadenceMult, rangeMult = ContractBoard:activeSmuggleRisk()
    local playerCooldown = cfg.playerCooldown / cadenceMult
    local scanCooldown = cfg.scanCooldown / cadenceMult
    local scanRange = cfg.scanRange * rangeMult
    local scanTime = cfg.scanTime / cadenceMult
    -- Scanned lately (by any ship): not again for a while
    if self.lastScanAt and now - self.lastScanAt < playerCooldown then
        self.scan = nil
        return
    end
    -- The nearest security ship in range that may scan
    local scanner, best = nil, scanRange
    for _, record in ipairs(self.npcs.records) do
        if Factions.isLawful(record.faction) and not record.dead and not record.removed
            and not (record.pilot and record.pilot.docked)
            and (not record.scannedAt or now - record.scannedAt >= scanCooldown) then
            local q = record.body:getPos()
            local d = math.sqrt((here.x - q.x) ^ 2 + (here.y - q.y) ^ 2 + (here.z - q.z) ^ 2)
            if d <= best then scanner, best = record, d end
        end
    end
    if not scanner then
        if self.scan then self.scan = nil end
        return
    end
    if not self.scan or self.scan.record ~= scanner then
        self.scan = { record = scanner, t = 0 }
        -- (said once a minute at most, however often a scan is broken off)
        if not self.scanNoticeAt or now - self.scanNoticeAt > 60 then
            self.scanNoticeAt = now
            self:notify(string.format("%s is scanning your hold...", scanner.label), { 0.75, 0.85, 1.0 })
            ShipVoice.play("scan_detected")
        end
    end
    self.scan.t = self.scan.t + dt
    if self.scan.t < scanTime then return end
    scanner.scannedAt = now
    self.lastScanAt = now
    self.scan = nil
    local hold = PlayerCargo:get()
    -- A smuggler's hold hides what it can
    local found, concealed = StolenGoods.scan(hold, now, self:fitStat("hiddenCargo", 0))
    if #found == 0 then
        self:notify(#concealed > 0 and ("Scan clean. Your smuggler's hold kept " .. LootSystem.describe(concealed)
            .. " out of sight.") or "Scan clean.", { 0.6, 0.9, 1.0 })
        return
    end
    ---@type { id: integer, units: number }[]
    local taken = {}
    local contraband = false
    for _, f in ipairs(found) do
        -- Only the illegal units: the hot ones (contraband is all illegal)
        local units = f.contraband and hold:remove(f.itemId, f.units) or hold:removeHotFirst(f.itemId, f.units, now)
        if f.contraband then contraband = true end
        taken[#taken + 1] = { id = f.itemId, units = units }
    end
    ShipVoice.play("contraband_detected")
    Wanted:crime(contraband and "contraband" or "stolen")
    self:notify(string.format("Security found %s in your hold: confiscated, and you are wanted.",
        LootSystem.describe(taken)), { 1.0, 0.4, 0.3 })
end

--- Deterministic check for whether the current system spawns a pirate hideout
--- on its last station (`docks[#docks]`). Shared between station model
--- generation (`WorldAndScene`) and hideout marking (`markHideout`).
---@param stationCount integer
---@return boolean
function Meridian:systemHasHideout(stationCount)
    local cfg = Config.game.hideouts
    local system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    local _, hostility = self:currentHostility()
    if not system or (hostility or 0) < cfg.minHostility or (stationCount or 0) < 2 then
        return false
    end
    -- A clan's own system: its base is here
    local owner = require("Modules.NPC.Polities"):ownerOf(system.id)
    if owner and owner.kind == Factions.Pirate then return true end
    local seed = tonumber(tostring(system.seed or self.currentSystemId):match("%d+")) or 1
    local roll = (((seed % 2147483646) + 1) * 48271 % 2147483647) / 2147483647
    return roll < cfg.chance
end

--- A dangerous system's pirate hideout (Config.game.hideouts): one of its
--- stations, picked from the system's seed, so it is the same one every
--- visit. It passes for an ordinary station until revealed.
---@param docks StationDock[] this system's stations' docks
function Meridian:markHideout(docks)
    if not self:systemHasHideout(#docks) then return end
    local dock = docks[#docks]
    dock.faction = Factions.here(Factions.Pirate)
    dock.hideout = true
    -- Stormed and taken, it flies the player's flag
    if require("Modules.NPC.PirateLord").seized[dock.key] then dock.faction = require("Modules.NPC.Polities").PLAYER end
    -- No lawful imports: its goods come with the pirate merchants
    if dock.entity then dock.entity.isHideout = true end
    self.revealedHideouts = self.revealedHideouts or {}
    if self.revealedHideouts[dock.key] then self:revealHideout(dock, true) end
end

--- A hideout found out: named for what it is, from now on.
---@param dock StationDock
---@param quiet boolean|nil
function Meridian:revealHideout(dock, quiet)
    self.revealedHideouts = self.revealedHideouts or {}
    self.revealedHideouts[dock.key] = true
    local system = self.galaxy and self.galaxy.systems[self.currentSystemId]
    dock.label = StationNames.forHideout(system, dock.key)
    dock.revealed = true
    for _, entry in ipairs(self.labeledEntities or {}) do
        if entry.entity == dock.entity then
            entry.label = dock.label
            entry.color = { 1.0, 0.35, 0.3 }
        end
    end
    if not quiet then
        -- Found out, the clan's hold on the system weakens
        require("Modules.NPC.Polities"):onHideoutRevealed()
        self:notify("That station is a pirate hideout. They fence stolen goods, sell contraband and hire.",
            { 1.0, 0.55, 0.35 })
        ShipVoice.play("hideout_identified")
    end
end

--- Each step: a hidden hideout gives itself away to a player who comes
--- close, or whom the pirates have come to trust.
function Meridian:updateHideouts()
    local places = self.npcs and self.npcs.places
    local here = self:shipPosition()
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.hideout and not dock.revealed then
            local near = here and dock.position and here:distance(dock.position) <= Config.game.hideouts.revealRange
            if near or not Reputation:isHostile(dock.faction) then self:revealHideout(dock) end
        end
    end
end

--- A hideout job's mark (ContractBoard raid / hit): a trader going about its
--- business, or a security captain on patrol, with escorts.
---@param offer Contract
---@return NpcRecord|nil record
function Meridian:spawnMark(offer)
    local places = self.npcs and self.npcs.places
    if not places then return nil end
    self.lawRng = self.lawRng or RNG.Create((self.seed or 1) + 191)
    ---@type Position|table<string, number>|nil
    local spot
    if offer.kind == "raid" then
        ---@type StationDock[]
        local lawful = {}
        for _, d in ipairs(places.docks or {}) do
            if not d.hideout and not d.outpost then lawful[#lawful + 1] = d end
        end
        if #lawful == 0 then return nil end
        spot = self.npcs:dockingPoint(lawful[self.lawRng:getInt(1, #lawful)])
    else
        local gates = places.gates or {}
        if #gates == 0 then return nil end
        local g = gates[self.lawRng:getInt(1, #gates)]
        spot = self.npcs:near(g.position, (g.radius or 1) * 3 + 2)
    end
    local tierCfg = ContractBoard.tier(offer.tier)
    local role = offer.kind == "raid" and (tierCfg.raidMarkRole or "trader") or (tierCfg.hitMarkRole or "security")
    ---@type { maxHealth?: number, maxShield?: number, armor?: number, scale?: number }
    local base = Config.game.npc.roles[role] or Config.game.npc.roles[offer.kind == "raid" and "trader" or "security"]
    local hitBonus = offer.kind == "hit" and 1.5 or 1.0
    local hullMult = (tierCfg.markHullMult or 1.0) * hitBonus
    local shieldMult = (tierCfg.markShieldMult or 1.0) * hitBonus
    ---@type { maxHealth?: number, maxShield?: number, armor?: number, scale?: number, offenseTier?: integer }
    local overrides = {
        maxHealth = (base.maxHealth or 500) * hullMult,
        maxShield = (base.maxShield or 0) * shieldMult,
    }
    if (tierCfg.markArmor or 0) > 0 then
        overrides.armor = (base.armor or 0) + tierCfg.markArmor
    end
    if (tierCfg.markScale or 1.0) ~= 1.0 and base.scale then
        overrides.scale = base.scale * tierCfg.markScale
    end
    if offer.kind == "hit" and tierCfg.markOffenseTier then
        overrides.offenseTier = tierCfg.markOffenseTier
    end
    local record = self.npcs:spawn(role, spot, self.lawRng:get64(), overrides)
    if not record then return nil end
    record.label = offer.kind == "raid" and string.format("Trader '%s'", offer.markName) or offer.markName or "Mark"
    if record.labelEntry then record.labelEntry.label = record.label end
    record.markContract = offer
    local escortRoles = offer.kind == "raid" and tierCfg.raidEscortRoles or tierCfg.hitEscortRoles
    local escortCount = offer.escorts or (type(escortRoles) == "table" and #escortRoles or 0)
    local escortStatMult = tierCfg.markEscortStatMult or 1.0
    for i = 1, escortCount do
        local escortRole = (type(escortRoles) == "table" and (escortRoles[i] or escortRoles[#escortRoles]))
            or (offer.kind == "raid" and "mercenary" or "security")
        ---@type { maxHealth?: number, maxShield?: number }|nil
        local eBase = Config.game.npc.roles[escortRole]
        local eOverrides = (escortStatMult > 1.0 and eBase) and {
            maxHealth = (eBase.maxHealth or 400) * escortStatMult,
            maxShield = (eBase.maxShield or 0) * escortStatMult,
        } or nil
        local guard = self.npcs:spawn(escortRole, self.npcs:near(spot, 0.6), self.lawRng:get64(), eOverrides)
        if guard then self.npcs:assignGuard(guard, record) end
    end
    return record
end

--- Spawn pirate interceptors on jump-in for high-tier sealed cargo courier contracts.
---@param contract Contract
---@return integer spawned
function Meridian:spawnCourierInterceptors(contract)
    if not self.npcs or not self.npcs.spawn then return 0 end
    local here = self:shipPosition()
    if not here then return 0 end
    self.lawRng = self.lawRng or RNG.Create((self.seed or 1) + 191)
    local tierCfg = ContractBoard.tier(contract and contract.tier)
    local roles = (contract and type(contract.interceptorRoles) == "table" and #contract.interceptorRoles > 0)
        and contract.interceptorRoles
        or tierCfg.courierInterceptorRoles
    if type(roles) ~= "table" or #roles == 0 then return 0 end
    local dir = self.lawRng:getDir3()
    local spot = { x = here.x + dir.x * 4.0, y = here.y + dir.y * 0.8, z = here.z + dir.z * 4.0 }
    local spawned = 0
    for _, role in ipairs(roles) do
        local raider = self.npcs:spawn(role, self.npcs:near(spot, 0.9), self.lawRng:get64())
        if raider then
            spawned = spawned + 1
            if raider.pilot and self.playerShip then
                raider.pilot:clearActions(raider)
                raider.pilot:pushAction(Actions.Attack(self.playerShip))
            end
        end
    end
    if spawned > 0 and self.alert then
        self:alert("CARGO INTERCEPTORS",
            string.format("%d pirate interceptor%s detected after your sealed cargo!",
                spawned, spawned == 1 and "" or "s"), { 1.0, 0.45, 0.32 })
    end
    return spawned
end

--- Each step: the hideout jobs' marks -- destroyed (paid) or gone through a
--- gate (failed).
function Meridian:updateMarks()
    for _, k in ipairs(ContractBoard.contracts) do
        local r = k.record
        if ContractBoard.isMark(k.kind) and r and not k.over then
            if r.dead then
                ContractBoard:complete(k)
                self:alert("CONTRACT COMPLETE", string.format("%s done: '%s' is destroyed. Hand it in at %s for %s.",
                    ContractBoard.KIND_NAMES[k.kind], k.markName or "?", k.issuerLabel or "the hideout",
                    PlayerWallet.format(k.reward)), { 1.0, 0.6, 0.4 })
            elseif r.removed then
                k.over = true
                ContractBoard:finish(k, false)
                self:notify(string.format("'%s' got away: the %s is off.", k.markName or "?",
                    ContractBoard.KIND_NAMES[k.kind]:lower()), { 1.0, 0.45, 0.35 })
                ShipVoice.play("target_escaped")
            end
        end
    end
end

--- How tough a ship is: its hull and shields at full.
---@param entity Entity
---@return number
function Meridian:shipToughness(entity)
    if not entity or not entity:isValid() then return 0 end
    local health = entity:get(CoreComponents.Health)
    local defense = entity:get(ConstructComponents.Defense)
    return (health and health:getMaxHealth() or 0) + (defense and defense:getMaxShield() or 0)
end

--- What a hailed ship makes of the player: the player's ship (tougher with
--- each gun) against it and its escorts (armed ones count for more).
---@param record NpcRecord the NPC
---@return number threat 1 = an even match
function Meridian:threatTo(record)
    local cfg = Config.game.piracy
    local guns = #self:weaponMounts()
    local mine = self:shipToughness(self.playerShip) * (1 + cfg.gunWeight * guns)
    local theirs = self:shipToughness(record.entity) * (record.battery and cfg.armedWeight or 1)
    for _, guard in ipairs(record.guards or {}) do
        if not guard.dead and not guard.removed then
            theirs = theirs + self:shipToughness(guard.entity) * (guard.battery and cfg.armedWeight or 1)
        end
    end
    if guns == 0 then mine = mine * 0.1 end
    return mine / math.max(1, theirs)
end

--- Find the StationDock matching a targeted station entity, if any.
---@param entity Entity|nil
---@return StationDock|nil
function Meridian:dockOf(entity)
    if not entity or not self.npcs or not self.npcs.places then return nil end
    for _, dock in ipairs(self.npcs.places.docks or {}) do
        if dock.entity == entity then return dock end
    end
    return nil
end

--- H: hail the targeted ship or station for role- and standing-appropriate
--- comms (no crime). Shift+H (demandCargo = true): explicit piracy cargo demand.
---@param demandCargo boolean|nil
function Meridian:hailTarget(demandCargo)
    if demandCargo then
        self:demandCargo()
        return
    end
    local cfg = Config.game.piracy
    if not self:isTravelGame() or self.docked or self.playerDead or not self.npcs then return end
    if not self.target or not self.target:isValid() then
        self:notify("Hail: target a ship or station first.", { 0.8, 0.8, 0.8 })
        return
    end
    local here = self:shipPosition()
    if not here then return end

    -- Station hail
    local dock = self:dockOf(self.target)
    if dock then
        local pos = dock.position
        local d = pos and math.sqrt((here.x - pos.x) ^ 2 + (here.y - pos.y) ^ 2 + (here.z - pos.z) ^ 2) or math.huge
        local maxRange = cfg.hailRange + (dock.radius or 0)
        if d > maxRange then
            self:notify(string.format("Too far to hail %s: close to %s.", dock.label, SensorText.distance(Units.toM(cfg.hailRange))), { 0.8, 0.8, 0.8 })
            return
        end
        local bucketKey, useVoice, shortage = Comms.selectStationHail(self, dock)
        local tokens = Comms.context(self, {
            callsign = dock.label,
            station = dock.label,
            faction = dock.faction,
            position = pos,
            stationEntity = dock.entity,
            shortage = shortage,
        })
        local seed = tostring(dock.key or dock.label) .. ":" .. tostring(math.floor((self.simTime or 0) / 30))
        local voiceTag = Comms.voiceTag(dock.faction)
        local tpl = Comms.pick(
            CommsData.voicedBucket(voiceTag, "hail", bucketKey, nil, useVoice and "station" or nil),
            seed,
            "{callsign} Control: Transponder logged in {system}."
        )
        Comms.emit(self, "comms", Comms.format(tpl, tokens), {
            faction = dock.faction,
            senderKey = "hail:dock:" .. tostring(dock.key or dock.label),
            senderCooldown = 3.0,
            sfx = "ui_confirm",
            sfxGain = 0.35,
            sfxGap = 0.5,
        })
        return
    end

    -- Ship hail
    local record = self.npcs:recordOf(self.target)
    if not record or record.dead or record.removed or (record.pilot and record.pilot.docked) then
        self:notify("Hail: target a ship or station first.", { 0.8, 0.8, 0.8 })
        return
    end
    local there = record.body:getPos()
    local d = math.sqrt((here.x - there.x) ^ 2 + (here.y - there.y) ^ 2 + (here.z - there.z) ^ 2)
    if d > cfg.hailRange then
        self:notify(string.format("Too far to hail %s: close to %s.", record.label, SensorText.distance(Units.toM(cfg.hailRange))), { 0.8, 0.8, 0.8 })
        return
    end

    local contract = BountyBoard:contractOn(record)
    local bucketKey = "generic"
    if contract then
        bucketKey = contract.nemesis and "bounty_nemesis" or "bounty"
    elseif Factions.isLawful(record.faction) then
        if Wanted:stars() >= 1 then
            bucketKey = "security_wanted"
        elseif Reputation:isHostile(record.faction) then
            bucketKey = "security_hostile"
        elseif Reputation:isFriendly(record.faction) then
            bucketKey = "security_friendly"
        else
            bucketKey = "security_neutral"
        end
    elseif Factions.isPirate(record.faction) then
        if Reputation:isFriendly(record.faction) then
            bucketKey = "pirate_friendly"
        elseif Reputation:isHostile(record.faction) then
            bucketKey = "pirate_hostile"
        else
            bucketKey = "pirate_neutral"
        end
    elseif record.role == "mercenary" then
        bucketKey = "mercenary"
    elseif cfg.roles[record.role] then
        if Reputation:isHostile(record.faction) then
            bucketKey = "trader_hostile"
        elseif Reputation:isFriendly(record.faction) then
            bucketKey = "trader_friendly"
        else
            bucketKey = "trader_neutral"
        end
    end

    local tokens = Comms.context(self, {
        callsign = contract and contract.callsign or record.label,
        faction = record.faction,
        clanFaction = Factions.isPirate(record.faction) and record.faction or nil,
        position = there,
    })
    local seed = tostring(record.entity and record.entity.id or record.label) .. ":" .. tostring(math.floor((self.simTime or 0) / 20))
    local useShipVoice = bucketKey == "security_neutral"
        or bucketKey == "security_friendly"
        or bucketKey == "trader_neutral"
        or bucketKey == "trader_friendly"
        or bucketKey == "pirate_neutral"
        or bucketKey == "pirate_friendly"
        or bucketKey == "pirate_hostile"
    local tpl = Comms.pick(
        CommsData.voicedBucket(Comms.voiceTag(record.faction), "hail", bucketKey, nil, useShipVoice and "ship" or nil),
        seed,
        "{callsign}: Copy your hail. Transiting {system}."
    )
    Comms.emit(self, "comms", Comms.format(tpl, tokens), {
        faction = record.faction,
        senderKey = "hail:ship:" .. tostring(record.entity and record.entity.id or record.label),
        senderCooldown = 3.0,
        sfx = "ui_confirm",
        sfxGain = 0.35,
        sfxGap = 0.5,
    })
end

--- Shift+H: hail the targeted cargo ship and demand its cargo (Config.game.piracy).
--- It gives in (dumps part of its hold: stolen goods), runs for a gate, or
--- fights (its escorts first), by how outmatched it is. A demand of a lawful
--- ship is a crime, whatever it answers.
function Meridian:demandCargo()
    local cfg = Config.game.piracy
    if not self:isTravelGame() or self.docked or self.playerDead or not self.npcs then return end
    local record = self.target and self.target:isValid() and self.npcs:recordOf(self.target)
    if not record or record.dead or record.removed or (record.pilot and record.pilot.docked) then
        self:notify("Demand cargo: target a cargo ship first.", { 0.8, 0.8, 0.8 })
        return
    end
    if not cfg.roles[record.role] or record.convoy then
        self:notify(record.label .. " has no cargo for you.", { 0.8, 0.8, 0.8 })
        return
    end
    if record.hailed then
        self:notify(record.label .. " won't answer you again.", { 0.8, 0.8, 0.8 })
        return
    end
    local here = self:shipPosition()
    local there = record.body:getPos()
    local d = here and math.sqrt((here.x - there.x) ^ 2 + (here.y - there.y) ^ 2 + (here.z - there.z) ^ 2) or math.huge
    if d > cfg.hailRange then
        self:notify(string.format("Too far to hail %s: close to %s.", record.label, SensorText.distance(Units.toM(cfg.hailRange))), { 0.8, 0.8, 0.8 })
        return
    end
    record.hailed = true
    self.lawRng = self.lawRng or RNG.Create((self.seed or 1) + 191)
    local threat = self:threatTo(record)
    local comply = threat >= cfg.complyAt
    if not comply and threat >= cfg.fightBelow then
        comply = self.lawRng:getUniform() < (threat - cfg.fightBelow) / (cfg.complyAt - cfg.fightBelow)
    end
    -- The crime: reported whatever it answers (a pirate's merchant only
    -- minds for its own faction)
    if Wanted.isLawful(record.faction) then
        Wanted:crime("demand")
        Reputation:modify(record.faction, -0.05)
    else
        Reputation:modify(record.faction, -0.05)
    end
    if comply then
        require("Modules.NPC.Influence").plunder()
        ---@type table<integer, boolean>
        local leave = {}
        for _, name in ipairs(cfg.leave) do
            local def = Items:getByName(name)
            if def then leave[def.id] = true end
        end
        ---@type table<integer, integer>
        local byId = {}
        for _ = 1, cfg.rolls do
            local ok, rolled = pcall(LootData.roll, record.role, self.lawRng)
            for _, e in ipairs(ok and rolled or {}) do
                if not leave[e.id] then byId[e.id] = (byId[e.id] or 0) + e.units end
            end
        end
        ---@type { id: integer, units: integer }[]
        local contents = {}
        for id, units in pairs(byId) do
            units = math.max(1, math.floor(units * cfg.share))
            contents[#contents + 1] = { id = id, units = units }
        end
        table.sort(contents, function(a, b) return a.id < b.id end)
        if #contents == 0 then
            self:notify(string.format("%s: \"We're running empty! Take it up with the station.\"", record.label),
                { 0.9, 0.85, 0.6 })
            return
        end
        LootSystem:attach(self.world, self)
        local hot = Wanted.isLawful(record.faction)
        LootSystem:drop({ x = there.x, y = there.y - 0.3, z = there.z }, contents, hot)
        self:notify(string.format("%s gives in and dumps its cargo: %s%s.", record.label,
            LootSystem.describe(contents), hot and " (stolen: hot)" or ""), { 1.0, 0.75, 0.35 })
        return
    end
    -- It won't: its escorts (or its own guns) answer, else it runs
    ---@type NpcRecord[]
    local fighters = {}
    for _, guard in ipairs(record.guards or {}) do
        if not guard.dead and not guard.removed and guard.battery then fighters[#fighters + 1] = guard end
    end
    if record.battery then fighters[#fighters + 1] = record end
    if #fighters > 0 then
        for _, f in ipairs(fighters) do
            f.grudge = true
            if f.battery.hostileTeams then f.battery.hostileTeams[Factions.Player] = true end
            f.pilot:clearActions(f)
            f.pilot:pushAction(Actions.Attack(self.playerShip))
        end
        self:notify(string.format("%s refuses. Its escorts open fire.", record.label), { 1.0, 0.4, 0.3 })
    else
        local gates = self.npcs.places and self.npcs.places.gates or {}
        local best, bestD = nil, math.huge
        for _, gate in ipairs(gates) do
            local q = gate.position
            local gd = (there.x - q.x) ^ 2 + (there.y - q.y) ^ 2 + (there.z - q.z) ^ 2
            if gd < bestD then best, bestD = gate, gd end
        end
        if best then
            record.pilot:clearActions(record)
            record.pilot:pushAction(Actions.LeaveSystem(best))
        end
        self:notify(string.format("%s refuses and runs%s.", record.label,
            best and (" for the gate to " .. best.destination.name) or ""), { 1.0, 0.6, 0.35 })
    end
end

--- How far the ship's sensors identify a ship (Config.game.sensors; a
--- better sensor fit reaches further).
---@return number game units
function Meridian:sensorRange()
    return Config.game.sensors.range * self:fitStat("scanRange", 1)
end

--- The player's ship's position, or nil.
---@return Position|nil
function Meridian:shipPosition()
    local rbCmp = self.playerShip and self.playerShip:isValid() and self.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    return body and body:getPos() or nil
end

--- A few times a second: ships beyond sensor range lose their labels in
--- space (they are only signatures on the maps and the overview).
---@param dt number
function Meridian:updateSensors(dt)
    self.sensorTimer = (self.sensorTimer or 0) - dt
    if self.sensorTimer > 0 or not self.npcs then return end
    self.sensorTimer = 0.25
    -- What the sensors make of every ship: identified ones keep their label
    -- in space; signatures lose it (and a lock on one is dropped)
    ---@type table<integer|uint64, boolean>
    local identified = {}
    for _, entry in ipairs(self:mapNpcs()) do
        if not entry.signature and entry.entity then identified[entry.entity.id] = true end
    end
    for _, npc in ipairs(self.npcs:mapEntries()) do
        local entry = npc.record and npc.record.labelEntry
        if entry then
            local hidden = not identified[npc.entity.id]
            if hidden and not entry.hidden then
                if self.target and self:isTarget(npc.entity) then self:clearTarget() end
            end
            entry.hidden = hidden
            -- Contract priority: overwrite standard faction label for bounty/contract ships
            local bc = BountyBoard:contractOn(npc.record)
            if bc then
                local tc = BountyBoard.tierColor(bc.tier)
                -- (no "Bounty" in the name: a badge marks it, UI/BountyBadge)
                npc.record.label = string.format("'%s'", bc.callsign)
                entry.label = npc.record.label
                entry.color = { tc[1], tc[2], tc[3] }
            elseif npc.record.convoy and npc.record.convoy.contract then
                npc.record.label = string.format("Escort: '%s'", npc.record.convoy.contract.convoy or "Convoy")
                entry.label = npc.record.label
                entry.color = { 0.45, 0.95, 0.60 }
            end
        end
    end
    local void, escaped, followed = BountyBoard:voidGone(self)
    for _, k in ipairs(followed) do
        self:notify(string.format("'%s' fled to %s: follow it through the gate. The contract gives you %d more seconds.",
            k.callsign, k.systemName or "?", Config.game.bounties.chaseBonus or 0), { 1.0, 0.8, 0.35 })
    end
    for _, gone in ipairs(void) do
        self:notify(string.format("The bounty on '%s' is off: it is gone.", gone), { 0.75, 0.75, 0.75 })
    end
    for _, n in ipairs(escaped) do
        self:alert("NEMESIS", string.format("'%s' got away, and it will remember you: a %s (%s) nemesis now.", n.callsign,
            BountyBoard.tier(n.tier).name, BountyBoard.shipClass(n.tier)), { 1.0, 0.55, 0.3 })
        ShipVoice.play("target_escaped")
    end
end
end
