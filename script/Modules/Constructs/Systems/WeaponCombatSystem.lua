---Weapons in the game loop: runs every armed ship's WeaponBattery each frame.
---
---The game state owns one per game (`game.weaponCombat`) and calls it around
---the physics step:
---  preUpdate(dt)   before the physics step: refresh the target candidates
---                  (every live entity with a Targetable component and a rigid
---                  body), spread each battery's mounts over its contacts,
---                  move the turrets with their ships
---  update(dt)      right after the physics step, per battery:
---                  AIWeaponSystem -> WeaponTrackingSystem -> WeaponSystem
---  postUpdate(dt)  in the post-sim step, per battery:
---                  ProjectileSystem -> BeamSystem -> expired effect lights
---  clear()         when the scene goes: every battery's beams, projectiles
---                  and lights, and the projectile render entity (the
---                  deaths under way go with the scene's wrecks)
---
---A battery engages the Targetable contacts within its engagement range,
---except its own ship and the contacts the hostility rule spares (by default
---those of its own team; see `setHostility`). Ships without a
---Targetable component (the player's ship, for now) are never shot at.
---Batteries whose ship was destroyed are dropped on the next preUpdate.
---A contact that dies goes through its death where it was (DestructionSystem,
---sized by its class in Config.weapons.deathExplosion); ExplosionEffectSystem
---ages its explosions and removes them when they are done, so the game loop
---must run it.
---Nothing runs while the game is paused (dt = 0).
local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local AIWeaponSystem = require("Modules.Constructs.Systems.AIWeaponSystem")
local WeaponTrackingSystem = require("Modules.Constructs.Systems.WeaponTrackingSystem")
local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
local GunRows = require("Modules.Constructs.Systems.GunRows")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local BeamSystem = require("Modules.Constructs.Systems.BeamSystem")
local DestructionSystem = require("Modules.Salvage.Systems.DestructionSystem")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FieldMark = require("Shared.Helpers.FieldMark")
local CloakedTargets = require("Modules.Constructs.Managers.CloakedTargets")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
local ShipPower = require("Modules.Fitting.ShipPower")
local clearTable = require("table.clear")

-- A position a call reads and nobody keeps.
local scratchPos = Position()

-- The sections' clock and heap: read only while subscribers are profiled, which can start after this file
-- loads.
local function clock()
    return SubscriberProfile:clock()
end

---@class WeaponCombatSystem
---@field world Physics
---@field batteries WeaponBattery[]
---@overload fun(world: Physics): WeaponCombatSystem
local WeaponCombatSystem = Class("WeaponCombatSystem", function(self, world)
    assert(world, "the weapon combat system needs the physics world")
    self.world = world
    self.batteries = {}
    self.batteryCount = 0 -- for unique capacitor owner keys
    -- Entity id -> target candidate record. Records (and their entity handles)
    -- live as long as their contact, so the weapon systems can compare them
    -- across frames.
    self.targets = {}
    -- The live contacts in id order, kept from frame to frame (`refreshTargets`).
    self.live = {}
    -- Every ship's team this frame by its entity id (false: none), the contacts' and the batteries'
    -- own ships' (the player's has no Targetable): what a mount's line of fire must not cross.
    self.shipTeams = {}
    self.frame = 0
    -- The batteries whose turn it is this frame, and their entries in the engine's calls (`GunRows`).
    self.turns = {}
    self.entries, self.entryRoom = GunRows.batteries(64), 64
end)

---Run a battery from now on. Gives it the physics world and a capacitor
---owner key of its own.
---@param battery WeaponBattery
---@return WeaponBattery
function WeaponCombatSystem:addBattery(battery)
    self.batteryCount = self.batteryCount + 1
    battery.world = battery.world or self.world
    battery.capacitorOwnerKey = battery.capacitorOwnerKey
        or string.format("%s#%d", battery.name or "battery", self.batteryCount)
    table.insert(self.batteries, battery)
    return battery
end

---Stop running a battery and remove what it spawned (not its ship).
---@param battery WeaponBattery
function WeaponCombatSystem:removeBattery(battery)
    for index = #self.batteries, 1, -1 do
        if self.batteries[index] == battery then
            table.remove(self.batteries, index)
            battery:destroy()
            return
        end
    end
end

---Takes a battery out of the run without destroying it (its ship is dormant); `resumeBattery` puts it
---back. Returns whether it was running.
---@param battery WeaponBattery
---@return boolean
function WeaponCombatSystem:suspendBattery(battery)
    for index = #self.batteries, 1, -1 do
        if self.batteries[index] == battery then
            table.remove(self.batteries, index)
            battery:clearBeams()
            battery:clearProjectiles()
            battery.control:setTriggerHeld(false)
            return true
        end
    end
    return false
end

---@param battery WeaponBattery
function WeaponCombatSystem:resumeBattery(battery)
    for _, running in ipairs(self.batteries) do
        if running == battery then return end
    end
    table.insert(self.batteries, battery)
end

---@return WeaponBattery[]
function WeaponCombatSystem:getBatteries()
    return self.batteries
end

local MUNITION = Enums.Target.SizeClass.Munition

---A contact row's body as weapons key it, or nil when it can't be targeted now: the row is read after the
---last physics step, so its entity is asked again (gone, destroyed or off its body since). A body row's
---rigid body; a missile's (a "field" row's) mark (`FieldMark`), the one its record holds (`held`) while
---its row stays.
---@param row ContactRow
---@param held RigidBody|FieldMark|nil
---@return RigidBody|FieldMark|nil body
local function liveBody(row, held)
    local entity = row.entity
    if not row.enabled or not entity:isValid() then return nil end
    local health = row.health
    if health and health:isDestroyed() then return nil end
    if row.source == "body" then
        local bodyComponent = entity:get(PhysicsComponents.RigidBody)
        return bodyComponent and bodyComponent:getRigidBody()
    elseif row.source == "field" then
        if FieldMark.is(held) then return held:isCurrent() and held or nil end
        local fieldBody = entity:get(PhysicsComponents.FieldBody)
        return fieldBody and fieldBody:isCurrent() and FieldMark(fieldBody) or nil
    end
    -- A virtual ship (out of the scene) is no target.
    return nil
end

---@param record table
---@param dt number
local function updateRecord(record, frame, dt)
    local targetable, health = record.targetable, record.health
    if not health then
        -- A contact given its health after it was first seen.
        health = record.entity:get(CoreComponents.Health)
        record.health = health
    end
    -- The record's position is its own, moved each frame: `position` holds where it was till then.
    local now, position, velocity = record.body:getPos(scratchPos), record.position, record.velocity
    if position and dt > 0 then
        velocity.x = (now.x - position.x) / dt
        velocity.y = (now.y - position.y) / dt
        velocity.z = (now.z - position.z) / dt
    else
        velocity.x, velocity.y, velocity.z = 0, 0, 0
    end
    if not position then
        position = Position()
        record.position = position
    end
    position.x, position.y, position.z = now.x, now.y, now.z
    record.team = targetable:getTeam()
    record.sizeClass = targetable:getSizeClass()
    local maxHealth = health and health:getMaxHealth() or 0
    -- Weakened contacts are attractive finishes (WeaponSystem:chooseBestTarget)
    record.healthFraction = maxHealth > 0 and health:getCurrentHealth() / maxHealth or 1.0
    record.frame = frame
end

local function byId(a, b) return a.id < b.id end

---The live contacts this frame, as stable candidate records, in id order: the contact index's
---(`ContactIndex`) with a body, and its missiles in flight. The list is the system's own and changes
---every frame: read it, don't keep it.
---@param dt number
---@return table[]
function WeaponCombatSystem:refreshTargets(dt)
    self.frame = self.frame + 1
    local frame = self.frame
    local live, targets = self.live, self.targets
    local rows, count = ContactIndex:all()
    -- The contacts known brought up to date, and the new ones (and ones back from a drop) added.
    local added = false
    for i = 1, count do
        local row = rows[i]
        local record = targets[row.id]
        local body = liveBody(row, record and record.body)
        if body then
            if record and record.body == body and record.frame == frame - 1 then
                updateRecord(record, frame, dt)
            else
                local entity = row.entity
                local targetable = entity:get(ConstructComponents.Targetable)
                record = {
                    id = row.id,
                    entity = entity,
                    targetable = targetable,
                    health = row.health,
                    body = body,
                    enabled = true,
                    team = targetable:getTeam(),
                    sizeClass = targetable:getSizeClass(),
                    label = targetable:getTeam() .. ":" .. targetable:getSizeClass(),
                    armed = entity:get(ConstructComponents.WeaponControl) ~= nil,
                    velocity = Vec3f(),
                }
                targets[row.id] = record
                updateRecord(record, frame, 0)
                record.exploded = nil -- alive (again): it explodes when it dies
                record.added = true
                added = true
            end
        end
    end
    -- The contacts gone (or on another body) dropped; the new ones joined, in id order.
    local kept = 0
    for i = 1, #live do
        local record = live[i]
        live[i] = nil
        if record.frame == frame and targets[record.id] == record then
            kept = kept + 1
            live[kept] = record
        elseif targets[record.id] == record then
            targets[record.id] = nil
        end
    end
    if added then
        for _, record in pairs(targets) do
            if record.added then
                record.added = nil
                kept = kept + 1
                live[kept] = record
            end
        end
        table.sort(live, byId)
    end
    return live
end

---Whether a battery of team `own` engages a contact of team `other`. By default every other team is
---an enemy and a battery without a team engages everything; a game with factions replaces this with
---`WeaponCombatSystem.setHostility`.
---@param own string|nil
---@param other string|nil
---@return boolean
local function differentTeams(own, other)
    return own == nil or other ~= own
end

-- How often a battery chooses its candidates and targets again, and over how many groups of
-- batteries the choosing is spread.
local ASSIGN_PERIOD_S, ASSIGN_STAGGER = 0.2, 6

local isHostile, isTarget = differentTeams, differentTeams
-- Each rule's answer for each pair of teams this frame: there are few teams and many pairs of ships, and
-- a rule may be costly (a faction rule reads relations). Cleared each frame, as relations change.
local hostileMemo, targetMemo = {}, {}

---Replaces the rules between teams (nil restores the default: other teams).
---@param hostile (fun(own: string|nil, other: string|nil): boolean)|nil Whether two are enemies: a
---battery holds its fire while a ship that is none is in its line
---@param target (fun(own: string|nil, other: string|nil): boolean)|nil Whom a battery picks as its
---target; `hostile` when nil
function WeaponCombatSystem.setHostility(hostile, target)
    isHostile = hostile or differentTeams
    isTarget = target or isHostile
    hostileMemo, targetMemo = {}, {}
end

-- The contacts a ship's battery engages whatever their team: those it defends itself against.
---@type (fun(shipId: integer): table<integer, boolean>|nil)|nil
local attackersOf = nil

---Sets the rule for single ships: the ids of the contacts a ship's battery picks as targets besides its
---team's enemies (nil: none).
---@param attackers (fun(shipId: integer): table<integer, boolean>|nil)|nil
function WeaponCombatSystem.setDefence(attackers)
    attackersOf = attackers
end

---Forgets the frame's answers (each team's row stays, for the next frame's).
---@param memo table
local function forget(memo)
    for _, row in pairs(memo) do clearTable(row) end
end

---@param memo table
---@param rule fun(own: string|nil, other: string|nil): boolean
---@param own string|nil
---@param other string|nil
---@return boolean
local function remembered(memo, rule, own, other)
    local row = memo[own or false]
    if not row then
        row = {}
        memo[own or false] = row
    end
    local key = other or false
    local value = row[key]
    if value == nil then
        value = rule(own, other) and true or false
        row[key] = value
    end
    return value
end

---@param own string|nil
---@param other string|nil
---@return boolean
local function hostileTeams(own, other)
    return remembered(hostileMemo, isHostile, own, other)
end

---@param own string|nil
---@param other string|nil
---@return boolean
local function targetTeams(own, other)
    return remembered(targetMemo, isTarget, own, other)
end

-- Cells a grid axis wraps after: more than a search spans, so cells far apart that share a key only cost their
-- contacts a distance test each.
local WRAP = 131072

---@param ix integer
---@param iy integer
---@param iz integer
---@return number
local function cellKey(ix, iy, iz)
    return ((ix % WRAP + 1) * WRAP + (iy % WRAP)) * WRAP + (iz % WRAP)
end

-- The grid's cells by key, and the lists they are made of, filled anew each time.
local grid, gridLists = {}, {}

---Puts the live targets into the cells of a grid of `size` game units.
---@param live table[]
---@param size number
local function buildGrid(live, size)
    clearTable(grid)
    local used = 0
    for i = 1, #live do
        local record = live[i]
        local p = record.position
        local key = cellKey(math.floor(p.x / size), math.floor(p.y / size), math.floor(p.z / size))
        local cell = grid[key]
        if not cell then
            used = used + 1
            cell = gridLists[used]
            if cell then clearTable(cell) else cell = {} gridLists[used] = cell end
            grid[key] = cell
        end
        cell[#cell + 1] = record
    end
    -- The lists left over keep no contact that is gone.
    for i = used + 1, #gridLists do
        if #gridLists[i] > 0 then clearTable(gridLists[i]) end
    end
end

---Whether a battery engages missiles in flight: under AI, with a mount whose role weighs them above 0.
---(Guns aimed by hand leave them out: the player's aim assist and target picking see ships, not missiles.)
---@param battery WeaponBattery
---@return boolean
local function engagesMunitions(battery)
    if not battery.control:isActive() then return false end
    local priorities = Config.weapons.targetPriorityByRole
    for _, role in pairs(battery.weaponRoleByMount or {}) do
        local weights = priorities[role]
        if weights and (weights[MUNITION] or 0) > 0 then return true end
    end
    return false
end

---Whether a battery takes a contact as an enemy: a team its own engages, or one its ship defends itself against.
---One held to armed contacts (a raider's hold-up) leaves the unarmed alone, but the one it is given.
---@param battery WeaponBattery
---@param record table A live target's
---@param attackers table<integer, boolean>|nil
---@param armedOnly boolean
---@param heldUp integer|nil
---@return boolean
local function isFoe(battery, record, attackers, armedOnly, heldUp)
    return (targetTeams(battery.team, record.team) and (record.armed or not armedOnly or record.id == heldUp))
        or (attackers ~= nil and attackers[record.id] == true)
end

---The contacts one battery may engage: the hostile live targets, and those its ship defends itself
---against (`setDefence`), within its engagement range, looked
---up in the grid's cells (of `size`, at least that range) round its ship; none that a cloak hides from
---it (`CloakedTargets`). Missiles in flight only for a battery that engages them (`engagesMunitions`).
---@param battery WeaponBattery
---@param size number
local function selectCandidates(battery, size)
    local candidates = battery.targetCandidates
    for index = #candidates, 1, -1 do
        candidates[index] = nil
    end
    local origin = battery.shipBody:getPos(scratchPos)
    local x, y, z = origin.x, origin.y, origin.z
    local rangeSquared = battery.engagementRange * battery.engagementRange
    local shipId = battery.ship.id
    local attackers = attackersOf and attackersOf(battery.defendsWith or shipId)
    local armedOnly, heldUp = battery.control:isArmedOnly(), battery.control:getHeldUp()
    -- Whether it takes missiles, found on the first one met.
    local munitions = nil
    local spared = battery.control:getSpared()
    local cx, cy, cz = math.floor(x / size) - 1, math.floor(y / size) - 1, math.floor(z / size) - 1
    -- JIT note: one loop over the 27 cells, z first, then y and x: three nested ones of three rounds each make
    -- many more traces.
    for i = 0, 26 do
        local cell = grid[cellKey(cx + math.floor(i / 9), cy + math.floor(i / 3) % 3, cz + i % 3)]
        for k = 1, cell and #cell or 0 do
            local record = cell[k]
            local at = record.position
            local dx, dy, dz = at.x - x, at.y - y, at.z - z
            local d2 = dx * dx + dy * dy + dz * dz
            if d2 <= rangeSquared then
                local take = record.id ~= shipId and record.id ~= spared
                    and isFoe(battery, record, attackers, armedOnly, heldUp)
                    and not CloakedTargets.hides(record.id, shipId, math.sqrt(d2))
                if take and record.sizeClass == MUNITION then
                    if munitions == nil then munitions = engagesMunitions(battery) end
                    take = munitions
                end
                if take then candidates[#candidates + 1] = record end
            end
        end
    end
end

---Whether a target the battery's mounts are on has left the live targets this frame.
---@param battery WeaponBattery
---@return boolean
function WeaponCombatSystem:holdsLostTarget(battery)
    local byMount, records = battery.mountTargetByMount, battery.mountTargetEntities
    if not byMount or not records then return false end
    for _, body in pairs(byMount) do
        local record = records[body]
        if not record or record.frame ~= self.frame then return true end
    end
    return false
end

---Before the physics step: target candidates and per-mount targets. (The turrets are put on their
---ships after the step, `update`, which is what aiming and drawing read; target choice reads the
---mounts where the last step left them.)
---@param dt number
function WeaponCombatSystem:preUpdate(dt)
    if dt <= 0 or #self.batteries == 0 then
        return
    end
    for index = #self.batteries, 1, -1 do
        local battery = self.batteries[index]
        if not battery:isValid() then
            Log.Warn("WeaponCombatSystem: the ship of %s is gone, dropping its battery", battery.name)
            table.remove(self.batteries, index)
            battery:destroy()
        end
    end
    local t, kb = clock()
    local live = self:refreshTargets(dt)
    SubscriberProfile:mark("weapons: refresh targets", t, kb)
    forget(hostileMemo)
    forget(targetMemo)
    local teams = self.shipTeams
    clearTable(teams)
    for _, record in ipairs(live) do teams[record.id] = record.team or false end
    -- A ship that is a contact goes by its contact's team (what the batteries target it as); the
    -- others (the player's) by their battery's.
    for _, battery in ipairs(self.batteries) do
        if teams[battery.ship.id] == nil then teams[battery.ship.id] = battery.team or false end
        battery.shipTeams, battery.isHostileTeam = teams, hostileTeams
    end
    -- The live targets in a grid of the longest engagement range, built when a battery chooses.
    local built, size = false, 0
    for _, battery in ipairs(self.batteries) do size = math.max(size, battery.engagementRange) end
    size = math.max(size, 1e-6)
    for index, battery in ipairs(self.batteries) do
        -- Candidates and targets are chosen again every `ASSIGN_PERIOD_S`, the batteries staggered
        -- over it, and at once when a target it holds is gone; tracking and firing go on every frame
        -- on the targets chosen (their records' positions are fresh each frame).
        battery.assignIn = (battery.assignIn or (index % ASSIGN_STAGGER) * ASSIGN_PERIOD_S / ASSIGN_STAGGER) - dt
        if battery.assignIn <= 0 or self:holdsLostTarget(battery) then
            battery.assignIn = ASSIGN_PERIOD_S
            t, kb = clock()
            if not built then buildGrid(live, size) built = true end
            selectCandidates(battery, size)
            SubscriberProfile:mark("weapons: candidates", t, kb) t, kb = clock()
            battery:assignTargets()
            SubscriberProfile:mark("weapons: assign", t, kb)
        end
    end
end

-- How many frames apart a battery's weapons think (target, aim, fire); see `update`.
local WEAPON_STRIDE = 2
-- Within this many metres of the camera a battery's turrets follow its ship every frame.
local TURRET_SEEN_M = 50e3

---Right after the physics step: the turrets onto where their ship moved, target choice and
---trigger, aim, firing. (Turrets are out of the physics world: without this a fast ship's turrets
---trail it by the step's move.)
---@param dt number
function WeaponCombatSystem:update(dt)
    if dt <= 0 then
        return
    end
    -- Each battery thinks (target, aim, fire) every `WEAPON_STRIDE` frames, the batteries taking
    -- turns, with the time and the frames since its last turn: cooldowns keep the time they ran
    -- over, and a Sequence may fire a turret for each frame of the turn (`WeaponSystem`), so the fire
    -- rate is the weapons', and the cost is spread. Its turrets follow its ship every frame.
    -- All of them go through a step before the next one starts, and the engine moves and aims every turret in one
    -- call: no battery's firing changes what another aims at (its shots and beams strike in `postUpdate`).
    self.weaponFrame = (self.weaponFrame or 0) + 1
    WeaponTrackingSystem:advance(dt)
    local eye = CameraManager:getEye()
    local seenRange = ScaleConfig:toGameUnits(TURRET_SEEN_M, "starSystem")
    local batteries, turns = self.batteries, self.turns
    clearTable(turns)
    if #batteries > self.entryRoom then
        self.entryRoom = 2 * #batteries
        self.entries = GunRows.batteries(self.entryRoom)
    end
    local entries, moved, aimed = self.entries, 0, 0
    local t, kb = clock()
    for index, battery in ipairs(batteries) do
        -- A battery aimed by hand (the player's) thinks every frame: its aim follows the cursor.
        local turn = battery.everyFrame or (self.weaponFrame + index) % WEAPON_STRIDE == 0
        -- Turrets follow their ship every frame where they can be seen, else on the battery's turns
        -- (where its shots leave from them).
        local body = battery.shipBody
        local seen = not eye
        if eye and body then
            local p = body:getPos(scratchPos)
            local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
            seen = dx * dx + dy * dy + dz * dz < seenRange * seenRange
        end
        if seen or turn then
            GunRows.place(entries[moved], battery, battery.shipBodyComponent:getRigidBody())
            moved = moved + 1
        end
        battery.weaponDt = (battery.weaponDt or 0) + dt
        battery.weaponFrames = (battery.weaponFrames or 0) + 1
        if turn then
            battery.turnDt, battery.weaponDt = battery.weaponDt, 0
            battery.turnFrames, battery.weaponFrames = battery.weaponFrames, 0
            turns[#turns + 1] = battery
        end
    end
    AimField.PlaceGuns(entries, moved)
    SubscriberProfile:mark("weapons: turret sync", t, kb) t, kb = clock()
    for _, battery in ipairs(turns) do AIWeaponSystem:update(battery, battery.turnDt) end
    SubscriberProfile:mark("weapons: AI", t, kb) t, kb = clock()
    for _, battery in ipairs(turns) do
        if WeaponTrackingSystem:prepare(battery, battery.turnDt, entries[aimed]) then aimed = aimed + 1 end
    end
    AimField.AimGuns(entries, aimed)
    SubscriberProfile:mark("weapons: tracking", t, kb)
    for _, battery in ipairs(turns) do
        t, kb = clock()
        WeaponTrackingSystem:update(battery, battery.turnDt)
        SubscriberProfile:mark("weapons: tracking", t, kb) t, kb = clock()
        local recharges = battery:isRecharging()
        WeaponSystem:update(battery, battery.turnDt)
        ShipPower.report(battery.ship, "capacitor", recharges and 1 or 0)
        SubscriberProfile:mark("weapons: firing", t, kb)
    end
    t, kb = clock()
    self:explodeDestroyedTargets()
    SubscriberProfile:mark("weapons: explosions", t, kb)
end

---Post-sim step: shots in flight (one batch for all batteries), beams, expired effect lights.
---@param dt number
function WeaponCombatSystem:postUpdate(dt)
    if dt <= 0 then
        return
    end
    local t, kb = clock()
    ProjectileSystem:refreshContacts(dt)
    ProjectileSystem:step(dt)
    SubscriberProfile:mark("weapons: shot step", t, kb)
    for _, battery in ipairs(self.batteries) do
        -- (Most have nothing in flight.)
        if #battery.projectiles > 0 then
            t, kb = clock()
            ProjectileSystem:update(battery, dt)
            SubscriberProfile:mark("weapons: projectiles", t, kb)
        end
        if #battery.beams > 0 then
            t, kb = clock()
            BeamSystem:update(battery, dt)
            SubscriberProfile:mark("weapons: beams", t, kb)
        end
        if #battery.lightEffects > 0 then
            t, kb = clock()
            battery:pruneLightEffects()
            SubscriberProfile:mark("weapons: prune lights", t, kb)
        end
    end
    self:explodeDestroyedTargets()
end

---Every contact that died since the last check starts its death (`DestructionSystem`: its last
---seconds of secondary explosions, then the final blast and how it ends), where it is now (its body
---is still there: whoever owns the contact removes it later, after its death). Each contact dies once.
function WeaponCombatSystem:explodeDestroyedTargets()
    local dead
    for _, record in ipairs(self.live) do
        local health = record.health
        if health and health:isDestroyed() and not record.exploded and record.entity:isValid() then
            record.exploded = true
            dead = dead or {}
            dead[#dead + 1] = record
        end
    end
    if not dead then
        return
    end
    -- Same seeds in the same order on every run (pairs has no fixed order)
    table.sort(dead, byId)
    for _, record in ipairs(dead) do
        if Config.weapons.deathExplosion[record.sizeClass] then
            DestructionSystem:begin(record.entity, record.sizeClass)
        end
    end
end

---Remove every battery (with its beams, projectiles and lights, not its ship)
---and the projectile render entity. The system can be used again afterwards.
function WeaponCombatSystem:clear()
    for index = #self.batteries, 1, -1 do
        self.batteries[index]:destroy()
        self.batteries[index] = nil
    end
    self.targets = {}
    self.live = {}
    self.shipTeams = {}
    WeaponTrackingSystem:clear()
end

return WeaponCombatSystem
