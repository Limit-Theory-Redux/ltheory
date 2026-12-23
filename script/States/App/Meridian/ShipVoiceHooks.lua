-- Meridian domain controller: ShipVoiceHooks
-- Attached onto the Meridian state table by script/States/App/Meridian.lua.
--
-- Monitors continuous ship-state edge transitions (shields, hull, capacitor,
-- warp drive, autopilot, hostile contacts, weapon range) and dispatches the
-- matching ship AI voice clips via `Shared.Audio.ShipVoice`.

---@param MeridianClass Meridian
---@param D MeridianDeps
return function(MeridianClass, D)
    -- Declared here so the methods below extend the class
    ---@class (exact) Meridian
    local Meridian = MeridianClass
    local ShipVoice = D.ShipVoice
    local FeedbackCue = D.FeedbackCue
    local CoreComponentsAll = D.CoreComponentsAll
    local PhysicsComponents = D.PhysicsComponents
    local ConstructComponents = D.ConstructComponents
    local AutoPilotSystem = D.AutoPilotSystem
    local WeaponSystem = D.WeaponSystem
    local Factions = D.Factions
    local Units = require("Shared.Units")

    local HOSTILE_SCAN_INTERVAL = 0.8
    local SYSTEM_ENTRY_GRACE    = 3.0

    ---@param battery WeaponBattery|nil
    ---@return number
    local function maxWeaponRange(battery)
        if not battery or not battery.turrets then return 0 end
        local best = 0
        for _, mount in ipairs(battery.turrets) do
            if mount.component then
                local ok, spec = pcall(WeaponSystem.resolveWeapon, WeaponSystem, mount.component)
                if ok and spec and spec.range and spec.range > best then
                    best = spec.range
                end
            end
        end
        return best
    end

    --- Reset the tracked edge-detection state (e.g. on ship respawn, system
    --- jump, game load, or returning to main menu).
    ---@param clearAudio boolean|nil also stop/clear active speech
    function Meridian:resetShipVoiceState(clearAudio)
        self.voiceState = nil
        if clearAudio then
            ShipVoice.reset(true)
        end
    end

    --- Announce the security tier of the current star system after a jump.
    function Meridian:announceSystemSecurity()
        local _, hostility = self:currentHostility()
        local h = tonumber(hostility) or 1
        if h >= 4 then
            ShipVoice.play("enter_lawless")
        elseif h == 3 then
            ShipVoice.play("enter_contested")
        else
            ShipVoice.play("enter_secure")
        end
    end

    --- Per-sim-tick observer for continuous player ship state transitions.
    ---@param dt number
    function Meridian:updateShipVoice(dt)
        if not self:isTravelGame() then return end
        local ship = self.playerShip
        if not ship or not ship:isValid() or self.docked or self.jump or self.playerDead then
            if self.voiceState then
                self.voiceState.dockedOrDead = true
            end
            return
        end

        local defense = ship:get(ConstructComponents.Defense)
        local health = ship:get(CoreComponentsAll.Health)
        local drive = ship:get(ConstructComponents.TravelDrive)
        local driveState = drive and drive:getState() or "idle"
        local apActive = AutoPilotSystem:isActive(ship)

        local maxShield = defense and defense:getMaxShield() or 0
        local curShield = defense and defense:getCurrentShield() or 0
        local shieldFrac = maxShield > 0 and (curShield / maxShield) or 1.0

        local maxHull = health and health:getMaxHealth() or 1
        local curHull = health and health:getCurrentHealth() or maxHull
        local hullFrac = maxHull > 0 and (curHull / maxHull) or 1.0

        local capFrac = 1.0
        local hasCap = false
        if self.playerBattery and self.playerBattery.getCapacitorSummary then
            local cap = self.playerBattery:getCapacitorSummary()
            if cap and (cap.maxCharge or 0) > 0 then
                hasCap = true
                capFrac = (cap.charge or 0) / cap.maxCharge
            end
        end

        local st = self.voiceState
        -- Snapshot baseline on first tick or after ship change / undock / system jump
        if not st or st.ship ~= ship or st.dockedOrDead or st.systemId ~= self.currentSystemId then
            self.voiceState = {
                ship = ship,
                systemId = self.currentSystemId,
                dockedOrDead = false,
                shieldFrac = shieldFrac,
                curShield = curShield,
                shieldDepleted = maxShield > 0 and curShield <= 0.01,
                hullFrac = hullFrac,
                capFrac = capFrac,
                capWasReady = capFrac > 0.20,
                driveState = driveState,
                apActive = apActive,
                hostileCount = 0,
                hostileScanTimer = SYSTEM_ENTRY_GRACE,
                outOfRangeActive = false,
            }
            return
        end

        -- 1. Shields: low -> depleted -> online
        if maxShield > 0 then
            if curShield <= 0.01 and st.curShield > 0.01 then
                st.shieldDepleted = true
                FeedbackCue.emit("shield_break")
                ShipVoice.play("shield_depleted", { skipCue = true })
            elseif shieldFrac <= 0.25 and st.shieldFrac > 0.25 and curShield > 0.01 then
                ShipVoice.play("shield_low")
            elseif st.shieldDepleted and shieldFrac >= 0.25 then
                st.shieldDepleted = false
                ShipVoice.play("shield_online")
            end
        end
        st.shieldFrac = shieldFrac
        st.curShield = curShield

        -- 2. Hull: compromised -> critical (hull_failure fires directly in enterDeath)
        if hullFrac <= 0.25 and st.hullFrac > 0.25 and curHull > 0 then
            FeedbackCue.emit("hull_critical")
            ShipVoice.play("hull_critical", { skipCue = true })
        elseif hullFrac <= 0.85 and st.hullFrac > 0.85 and hullFrac > 0.25 then
            ShipVoice.play("hull_damaged")
        end
        st.hullFrac = hullFrac

        -- 3. Capacitor depleted
        if hasCap then
            if capFrac > 0.20 then
                st.capWasReady = true
            elseif st.capWasReady and capFrac <= 0.08 then
                st.capWasReady = false
                ShipVoice.play("capacitor_low")
            end
        end
        st.capFrac = capFrac

        -- 4. Warp / Travel Drive transitions; under autopilot the drive is its
        -- business, so only the sound effects play (no voice)
        local quietDrive = apActive or st.apActive
        if driveState ~= st.driveState then
            if driveState == "charging" then
                FeedbackCue.emit("warp_charge")
                if not quietDrive then ShipVoice.play("warp_drive_charging", { skipCue = true }) end
            elseif driveState == "active" then
                FeedbackCue.emit("warp_engage")
                if not quietDrive then ShipVoice.play("warp_drive_active", { skipCue = true }) end
            elseif st.driveState == "active" and (driveState == "decelerating" or driveState == "idle") then
                FeedbackCue.emit("warp_disengage")
                if not quietDrive then ShipVoice.play("warp_drive_disengaged", { skipCue = true }) end
            end
            st.driveState = driveState
        end

        -- 5. Autopilot engaged / disengaged. Suppress voice for short local
        -- hops (< 1000 km, no warp) so quick approaches stay quiet.
        if apActive and driveState == "active" then
            st.apUsedWarp = true
        end
        if apActive ~= st.apActive then
            if apActive then
                local ap = ship:get(ConstructComponents.AutoPilot)
                local dist = ap and ap.distance or 0
                if dist <= 0 and ap then
                    local shipPos = self:shipPosition()
                    local tEnt = ap:getTargetEntity()
                    local tPos = ap:getTargetPos()
                    if not tPos and tEnt and tEnt:isValid() then
                        local trb = tEnt:get(PhysicsComponents.RigidBody)
                        tPos = trb and trb:getRigidBody() and trb:getRigidBody():getPos()
                    end
                    if shipPos and tPos then
                        local dx, dy, dz = tPos.x - shipPos.x, tPos.y - shipPos.y, tPos.z - shipPos.z
                        dist = math.sqrt(dx * dx + dy * dy + dz * dz)
                    end
                end
                st.apLongNav = dist >= Units.km(1000)
                st.apUsedWarp = false
                if st.apLongNav then
                    ShipVoice.play("autopilot_engaged")
                end
            elseif AutoPilotSystem:takeArrival(ship) then
                if not self.arrivalAction and (st.apLongNav or st.apUsedWarp) then
                    ShipVoice.play("destination_reached")
                end
                st.apLongNav = false
                st.apUsedWarp = false
            else
                if st.apLongNav or st.apUsedWarp then
                    ShipVoice.play("autopilot_disengaged")
                end
                st.apLongNav = false
                st.apUsedWarp = false
            end
            st.apActive = apActive
        end

        -- 6. Target out of weapon range while actively trying to engage
        local tryingFire = self.target and self.target:isValid()
            and (self.attacking or (self.playerBattery and self.playerBattery.manualTrigger))
        if tryingFire then
            local range = maxWeaponRange(self.playerBattery)
            if range > 0 then
                local shipRb = ship:get(PhysicsComponents.RigidBody)
                local tgtRb = self.target:get(PhysicsComponents.RigidBody)
                local p = shipRb and shipRb:getRigidBody() and shipRb:getRigidBody():getPos()
                local q = tgtRb and tgtRb:getRigidBody() and tgtRb:getRigidBody():getPos()
                if p and q then
                    local dx, dy, dz = p.x - q.x, p.y - q.y, p.z - q.z
                    local over = (dx * dx + dy * dy + dz * dz) > (range * range)
                    if over and not st.outOfRangeActive then
                        ShipVoice.play("out_of_range")
                    end
                    st.outOfRangeActive = over
                end
            end
        else
            st.outOfRangeActive = false
        end

        -- 7. Hostile contacts entering sensor identification range
        st.hostileScanTimer = st.hostileScanTimer - (dt or 0)
        if st.hostileScanTimer <= 0 then
            st.hostileScanTimer = HOSTILE_SCAN_INTERVAL
            local count = 0
            if self.npcs then
                for _, npc in ipairs(self:mapNpcs()) do
                    if not npc.signature and npc.faction and npc.entity and npc.entity:isValid()
                        and Factions.isHostile(npc.faction, Factions.Player) then
                        count = count + 1
                    end
                end
            end
            if count > 0 and st.hostileCount == 0 then
                ShipVoice.play("hostiles_detected")
            end
            st.hostileCount = count
        end
    end
end
