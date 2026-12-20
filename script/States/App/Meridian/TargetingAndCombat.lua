-- Meridian domain controller: TargetingAndCombat
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class Meridian
    local Meridian = MeridianClass
    local CoreComponents = D.CoreComponents
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local SystemOverview = D.SystemOverview
    local Reputation = D.Reputation
    local Factions = D.Factions
    local UniverseScaleConfig = D.UniverseScaleConfig

------------------------------------------------------------------------------
-- Targeting: the ship the player has locked, and whether to attack it
------------------------------------------------------------------------------

--- Lock a ship. The player's turrets put every mount that can reach it on
--- it, instead of spreading over whatever is near -- if it is a ship they
--- would engage anyway (one whose faction is hostile). A ship that is not
--- hostile is only marked and followed on the HUD: shooting it is Attack.
---@param entity Entity
---@param name string|nil
---@param faction string|nil the ship's faction (Attack's warning needs it)
function Meridian:lockTarget(entity, name, faction)
    if not entity or not entity:isValid() then return end
    if SystemOverview.same(entity, self.playerShip) then return end
    if not self:addTarget({ entity = entity, kind = "ship", name = name or "target", faction = faction }) then
        return
    end
    self.target = entity
    self.targetName = name or "target"
    self.targetFaction = faction
    -- The scan follows the lock
    require("Modules.Sensors.SignalTracker"):onLock()
    -- A new lock is not an attack on it, even if the last one was
    self.attacking = false
    self:logMessage(string.format("Target locked: %s.", self.targetName), { 1.0, 0.85, 0.35 })
end

--- Lock a ship and open fire on it, hostile or not. Shooting a ship whose
--- faction is not hostile costs standing with that faction, hit by hit
--- (Reputation), and enough of it turns the whole faction against the
--- player -- which the player is asked to confirm before it can happen
--- (see `updateTargeting`).
---@param entity Entity
---@param name string|nil
---@param faction string|nil the ship's faction
function Meridian:attackTarget(entity, name, faction)
    if not entity or not entity:isValid() then return end
    self:lockTarget(entity, name, faction)
    if not SystemOverview.same(self.target, entity) then return end
    self.attacking = true
    local entry = self:findTarget(entity)
    if entry then entry.attack = true end
    local who = faction and Factions.name(faction) or "its faction"
    self:notify(string.format("Attacking %s: every hit costs standing with %s", self.targetName, who),
        { 1.0, 0.45, 0.35 })
end

--- Let go of the active ship target.
function Meridian:clearTarget()
    if self.target then
        self:releaseTarget(self.target)
    end
    self.target, self.targetName, self.targetFaction, self.attacking = nil, nil, nil, false
end

--- Whether an entity is among the targets.
---@param entity Entity|nil
---@return boolean
function Meridian:isTarget(entity)
    return self:findTarget(entity) ~= nil
end

------------------------------------------------------------------------------
-- The target list (TargetsPanel): what the player has targeted, ships and
-- rocks, only ever by their own choice (the overview's Target, Tab). One
-- ship is the active target -- the guns' focus, `self.target` -- and one
-- rock the mining laser's, `self.rockTarget`. A target goes when it is
-- cleared (its X, or Clear target), destroyed or mined out, and they all go
-- on docking or jumping.
------------------------------------------------------------------------------

---@class TargetListEntry
---@field entity Entity
---@field kind "ship"|"rock"|"salvage"
---@field name? string
---@field faction? string
---@field rock? MineableRockInfo
---@field hulk? table<string, unknown>
---@field attack? boolean

---@return TargetListEntry[]
function Meridian:targetList()
    self.targets = self.targets or {}
    return self.targets
end

---@param entity Entity|nil
---@return TargetListEntry|nil entry, integer|nil index
function Meridian:findTarget(entity)
    if not entity then return nil end
    for i, t in ipairs(self:targetList()) do
        if SystemOverview.same(t.entity, entity) then return t, i end
    end
    return nil
end

--- Add a target (or refresh it). With the list full, the oldest that is not
--- active makes room. Returns the entry.
---@param entry TargetListEntry
---@return TargetListEntry|nil
function Meridian:addTarget(entry)
    if not entry.entity or not entry.entity:isValid() then return nil end
    local list = self:targetList()
    local existing = self:findTarget(entry.entity)
    if existing then
        local dst = existing --[[@as table<string, any>]]
        for k, v in pairs(entry --[[@as table<string, any>]]) do dst[k] = v end
        return existing
    end
    local max = self:maxTargets()
    if #list >= max then
        for i, t in ipairs(list) do
            if not self:isActiveTarget(t) then
                table.remove(list, i)
                break
            end
        end
        if #list >= max then
            self:notify("The target list is full.", { 1.0, 0.7, 0.3 })
            return nil
        end
    end
    list[#list + 1] = entry
    return entry
end

--- How many targets the ship can hold: more for a ship with more mounts
--- (Config.game.targeting) -- a bigger, better-armed hull tracks more, and
--- its guns spread over them.
---@return integer
function Meridian:maxTargets()
    local cfg = Config.game.targeting or {}
    local mounts = 0
    local loadout = self.playerShip and self.playerShip:isValid()
        and self.playerShip:get(ConstructComponents.Loadout)
    if loadout then
        for _ in pairs(loadout.weapons or {}) do mounts = mounts + 1 end
    end
    local n = (cfg.base or 1) + (cfg.perMount or 1) * mounts
    return math.max(cfg.min or 2, math.min(cfg.cap or 8, math.floor(n)))
end

--- Whether a target entry is the active ship target or the mining target.
---@param entry TargetListEntry
---@return boolean
function Meridian:isActiveTarget(entry)
    if entry.kind == "rock" then
        return self.rockTarget ~= nil and SystemOverview.same(self.rockTarget.entity, entry.entity)
    end
    return SystemOverview.same(self.target, entry.entity)
end

--- Make a target the active one of its kind.
---@param entry TargetListEntry
function Meridian:activateTarget(entry)
    if not entry or not entry.entity:isValid() then return end
    if entry.kind == "rock" then
        self.rockTarget = entry.rock or self:rockInfoFor(entry.entity)
    elseif not SystemOverview.same(self.target, entry.entity) then
        self.target, self.targetName, self.targetFaction = entry.entity, entry.name, entry.faction
        self.attacking = false
    end
end

--- Clear a target (its X). Clearing the rock being mined stops the laser;
--- clearing the active ship stops the attack on it.
---@param entity Entity
---@param quiet boolean|nil say nothing
function Meridian:releaseTarget(entity, quiet)
    local entry, index = self:findTarget(entity)
    if index then table.remove(self:targetList(), index) end
    if SystemOverview.same(self.target, entity) then
        self.target, self.targetName, self.targetFaction, self.attacking = nil, nil, nil, false
    end
    if self.rockTarget and SystemOverview.same(self.rockTarget.entity, entity) then
        self.rockTarget = nil
    end
    local job = self.miningJob
    if job and job.rock and SystemOverview.same(job.rock.entity, entity) then
        self:stopMining()
    end
    if entry and not quiet then
        self:logMessage(string.format("Target cleared: %s.", entry.name or "target"), { 0.75, 0.8, 0.85 })
    end
end

--- Stop shooting at a target the player chose to attack (it stays a target).
---@param entry TargetListEntry
function Meridian:holdFire(entry)
    entry.attack = false
    if SystemOverview.same(self.target, entry.entity) then self.attacking = false end
    self:notify(string.format("Holding fire on %s.", entry.name or "the target"), { 0.75, 0.8, 0.85 })
end

--- Every target gone (docking, a jump, a new scene).
function Meridian:clearAllTargets()
    self.targets = {}
    self.rockTarget = nil
    self.target, self.targetName, self.targetFaction, self.attacking = nil, nil, nil, false
end

--- Each frame: targets that have gone (destroyed, mined out) leave the list.
function Meridian:pruneTargets()
    local list = self:targetList()
    if #list == 0 then return end
    if self.docked or self.jump then
        self:clearAllTargets()
        return
    end
    -- A smaller ship (a change of hull, a gun taken out) holds fewer
    local max = self:maxTargets()
    for i = #list, 1, -1 do
        if #list <= max then break end
        if not self:isActiveTarget(list[i]) then table.remove(list, i) end
    end
    for i = #list, 1, -1 do
        local t = list[i]
        local gone = not t.entity:isValid()
        local minedOut = not gone and t.kind == "rock" and t.rock and t.rock.rock and t.rock.rock.yield < 1
        if gone or minedOut then
            table.remove(list, i)
            if self.rockTarget and SystemOverview.same(self.rockTarget.entity, t.entity) then
                self.rockTarget = nil
            end
            if minedOut then
                self:notify(string.format("Target cleared: %s, mined out", t.name or "rock"), { 0.75, 0.8, 0.85 })
            end
        end
    end
end

--- Lock the nearest hostile ship (Tab). Pressed again with one locked, the
--- next nearest after it, round to the nearest again: a way through every
--- hostile in the system without the mouse.
function Meridian:targetNearestHostile()
    if not self.playerShip or not self.playerShip:isValid() or not self.npcs then return end
    local rbCmp = self.playerShip:get(PhysicsComponents.RigidBody)
    local here = rbCmp and rbCmp:getRigidBody() and rbCmp:getRigidBody():getPos()
    if not here then return end
    ---@type { npc: table<string, any>, d: number }[]
    local hostiles = {}
    -- Only what the sensors have identified (a signature is not a target yet)
    for _, npc in ipairs(self:mapNpcs()) do
        if not npc.signature and npc.faction and npc.entity:isValid() and Factions.isHostile(npc.faction, Factions.Player) then
            local body = npc.entity:get(PhysicsComponents.RigidBody)
            local pos = body and body:getRigidBody() and body:getRigidBody():getPos()
            if pos then
                local dx, dy, dz = pos.x - here.x, pos.y - here.y, pos.z - here.z
                hostiles[#hostiles + 1] = { npc = npc, d = dx * dx + dy * dy + dz * dz }
            end
        end
    end
    if #hostiles == 0 then
        self:notify("No hostile ship within sensor range.", { 0.75, 0.8, 0.85 })
        return
    end
    table.sort(hostiles, function(a, b) return a.d < b.d end)
    local pick = 1
    for i, h in ipairs(hostiles) do
        if SystemOverview.same(self.target, h.npc.entity) then
            pick = i % #hostiles + 1
            break
        end
    end
    local npc = hostiles[pick].npc
    self:lockTarget(npc.entity, npc.label, npc.faction)
end

--- Whether attacking a ship of this faction could turn the faction hostile
--- soon: the next kill, and a few hits besides, would take the standing
--- past the hostile line. A kill is the big step (Config.game.reputation
--- .killPenalty against 0.01 a hit), so the question has to be asked before
--- the ship dies, not when the line is already crossed.
---@param faction string|nil
---@return boolean
function Meridian:attackRisksHostility(faction)
    if not faction or Reputation:isHostile(faction) then return false end
    local cfg = Config.game.reputation
    local margin = cfg.killPenalty + (cfg.hostilityWarningHits or 3) * cfg.damagePenalty
    return Reputation:get(faction) - margin < Config.game.dispoHostileThreshold
end

--- Ask before an attack turns a faction hostile. The turrets hold fire on
--- the target until the player answers: Keep attacking accepts that faction
--- turning (it is not asked about again this game), Hold fire stops the
--- attack and keeps the lock.
function Meridian:askHostilityConfirmation()
    local faction, name = self.targetFaction, self.targetName or "the target"
    if not faction then return end
    local factionName = Factions.name(faction)
    -- The stations belong to one faction (Config.game.docking.owner): only
    -- turning that one closes them
    local docking = Config.game.docking and Config.game.docking.owner
    local consequence = docking ~= nil and faction == Factions.here(docking)
        and "their ships will attack you on sight, and the stations will refuse you docking."
        or "their ships will attack you on sight."
    self.confirmation = {
        kind = "hostility",
        faction = faction,
        title = string.format("Turn %s hostile?", factionName),
        lines = {
            string.format("Keep attacking %s, and %s will turn hostile:", name, factionName),
            consequence,
            string.format("Standing now %+.2f; hostile below %+.2f.",
                Reputation:get(faction), Config.game.dispoHostileThreshold),
            "Your guns hold fire on it until you choose.",
        },
        confirm = "Keep attacking",
        cancel = "Hold fire",
        onConfirm = function()
            if faction then self.hostilityAccepted[faction] = true end
            self:notify(string.format("Attacking %s: %s will turn hostile.", name, factionName),
                { 1.0, 0.45, 0.35 })
        end,
        onCancel = function()
            self.attacking = false
            self:notify(string.format("Holding fire on %s.", name), { 0.75, 0.8, 0.85 })
        end,
    }
end

--- The player answered the confirmation on screen.
---@param confirmed boolean
function Meridian:answerConfirmation(confirmed)
    local confirmation = self.confirmation
    if not confirmation then return end
    self.confirmation = nil
    local run = confirmed and confirmation.onConfirm or confirmation.onCancel
    if run then run() end
end

--- Whether a confirmation is on the screen now. An attack's waits through
--- a map or the pause menu and is only asked in flight; one about an action
--- (`anywhere`) shows docked too, and closes a map when it is asked.
---@return boolean
function Meridian:confirmationShowing()
    local c = self.confirmation
    if c == nil or self.playerShip == nil or self.pauseMenuOpen then return false end
    if c.anywhere then return true end
    return not self.docked and (self.mapMode or 0) == 0
end

--- A standing change an action makes: by `delta`, or straight to hostile.
---@class StandingChange
---@field faction string
---@field delta number|nil
---@field hostile boolean|nil

--- The factions an action would turn hostile: those not hostile now whose
--- standing after the changes is past the hostile line.
---@param changes StandingChange[]
---@return string[]
function Meridian:wouldTurnHostile(changes)
    ---@type string[]
    local out = {}
    for _, c in ipairs(changes) do
        if c.faction and not Reputation:isHostile(c.faction) then
            local after = c.hostile and -math.huge or (Reputation:get(c.faction) + (c.delta or 0))
            if after < Config.game.dispoHostileThreshold then out[#out + 1] = c.faction end
        end
    end
    return out
end

--- Do something that costs standing, asking first when it would turn a
--- faction hostile: Confirm runs it, Cancel drops it. With no faction
--- turning it runs at once. A faction the player chose to turn is not asked
--- about again when its ships are attacked.
---@param action string what the player is doing, as a phrase ("Claiming Rodole")
---@param changes StandingChange[]
---@param run fun()
function Meridian:confirmStandingCost(action, changes, run)
    local turning = self:wouldTurnHostile(changes)
    if #turning == 0 then
        run()
        return
    end
    local FactionRanks = require("Modules.NPC.FactionRanks")
    ---@type string[]
    local names = {}
    for i, f in ipairs(turning) do names[i] = Factions.name(f) end
    local lines = {
        string.format("%s will turn %s hostile:", action, table.concat(names, ", ")),
        "their ships attack you on sight and their stations refuse you docking,",
        "so their contracts, bounty vouchers and gear are closed to you.",
    }
    for _, f in ipairs(turning) do
        local rank = FactionRanks:rankOf(f)
        local owed = #FactionRanks:owed(f)
        if rank > 0 then
            lines[#lines + 1] = string.format("%s: standing %+.2f, rank %d (%s)%s.", Factions.name(f),
                Reputation:get(f), rank, FactionRanks:title(f, rank) or "?",
                owed > 0 and string.format(", %d gear item%s not yet collected", owed, owed == 1 and "" or "s") or "")
        else
            lines[#lines + 1] = string.format("%s: standing %+.2f.", Factions.name(f), Reputation:get(f))
        end
    end
    lines[#lines + 1] = string.format("Hostile below %+.2f.", Config.game.dispoHostileThreshold)
    self.confirmation = {
        kind = "standing",
        anywhere = true,
        title = #turning == 1 and string.format("Turn %s hostile?", names[1]) or "Turn factions hostile?",
        lines = lines,
        confirm = "Go ahead",
        cancel = "Cancel",
        onConfirm = function()
            self.hostilityAccepted = self.hostilityAccepted or {}
            for _, f in ipairs(turning) do self.hostilityAccepted[f] = true end
            run()
        end,
    }
end

--- Each frame: drop a target that has gone, and tell the turrets about the
--- one that has not. The battery is rebuilt with the ship (an undock, a
--- jump, a change of ship), so this is set every frame rather than once.
function Meridian:updateTargeting()
    require("HitProbe").tick(self, 1 / 60)
    self:pruneTargets()
    if self.target and (not self.target:isValid() or self.docked or self.jump) then
        local name = self.targetName
        local destroyed = not self.target:isValid()
        self.target, self.targetName, self.targetFaction, self.attacking = nil, nil, nil, false
        if destroyed and name then
            self:notify(string.format("Target destroyed: %s", (name:gsub("^BOUNTY: ", ""))), { 0.75, 0.8, 0.85 })
        end
    end

    -- Before an attack can turn a faction hostile, hold fire and ask
    local firing = self.attacking and self.target ~= nil
    self.hostilityAccepted = self.hostilityAccepted or {}
    local faction = self.targetFaction
    if firing and faction and not self.hostilityAccepted[faction]
            and self:attackRisksHostility(faction) then
        firing = false
        if not self.confirmation then self:askHostilityConfirmation() end
    end
    -- A question about an attack that is no longer going on is withdrawn
    local asking = self.confirmation
    if asking and asking.kind == "hostility"
            and (not self.attacking or not self.target or asking.faction ~= faction) then
        self.confirmation = nil
    end

    local battery = self.playerBattery
    if battery then
        battery.focusTargetEntity = self.target
        battery.attackEntity = firing and self.target or nil
        -- The guns spread over every ship target they may shoot: hostile
        -- ones, and the others the player chose to attack (once any question
        -- of turning their faction hostile is answered). The active target
        -- comes first, so with more mounts than targets it gets the spare.
        ---@type Entity[]
        local engaged = {}
        local extra = battery.attackEntities
        for i = #extra, 1, -1 do extra[i] = nil end
        if self.target and (firing or self:isHostileFaction(self.targetFaction)) then
            engaged[1] = self.target
        end
        for _, t in ipairs(self:targetList()) do
            if t.kind == "ship" and t.entity:isValid() and not SystemOverview.same(t.entity, self.target) then
                if self:isHostileFaction(t.faction) then
                    engaged[#engaged + 1] = t.entity
                elseif t.attack and t.faction and (self.hostilityAccepted[t.faction]
                        or not self:attackRisksHostility(t.faction)) then
                    engaged[#engaged + 1] = t.entity
                    extra[#extra + 1] = t.entity
                end
            end
        end
        local focus = battery.mountFocus
        for k in pairs(focus) do focus[k] = nil end
        if #engaged > 1 then
            for i, mountId in ipairs(battery.mountIds or {}) do
                focus[mountId] = engaged[(i - 1) % #engaged + 1]
            end
        end
    end
end

---@param faction string|nil
---@return boolean
function Meridian:isHostileFaction(faction)
    return faction ~= nil and Factions.isHostile(faction, Factions.Player) == true
end

--- What the HUD says about the target: its name, how far, and how much
--- shield and hull it has left.
---@return string|nil text
---@return number[]|nil color
function Meridian:targetReadout()
    local target, ship = self.target, self.playerShip
    if not target or not target:isValid() or not ship then return nil end
    ---@param entity Entity
    ---@return Position|nil, number
    local function place(entity)
        local rbCmp = entity:get(PhysicsComponents.RigidBody)
        local body = rbCmp and rbCmp:getRigidBody()
        return body and body:getPos(), body and body:getBoundingRadius() or 0
    end
    local here = place(ship)
    local there, radius = place(target)
    local parts = { (self.attacking and "ATTACKING  " or "TARGET  ") .. (self.targetName or "") }
    if here and there then
        local dx, dy, dz = there.x - here.x, there.y - here.y, there.z - here.z
        local d = math.max(0, math.sqrt(dx * dx + dy * dy + dz * dz) - radius)
        parts[#parts + 1] = UniverseScaleConfig:formatDistance(d)
    end
    local defense = target:get(ConstructComponents.Defense)
    if defense and defense:getMaxShield() > 0 then
        parts[#parts + 1] = string.format("shield %d%%",
            math.floor(100 * defense:getCurrentShield() / defense:getMaxShield() + 0.5))
    end
    local health = target:get(CoreComponents.Health)
    if health and health:getMaxHealth() > 0 then
        parts[#parts + 1] = string.format("hull %d%%",
            math.floor(100 * health:getCurrentHealth() / health:getMaxHealth() + 0.5))
    end
    return table.concat(parts, "  ·  "),
        self.attacking and { 1.0, 0.45, 0.35 } or { 1.0, 0.85, 0.35 }
end

end
