local Registry         = require("Core.ECS.Registry")
local ShipActions      = require("Input.ActionBindings.ShipActions")
local PlayerAim        = require("Modules.Player.Managers.PlayerAim")
local FlightPointer    = require("Modules.Player.Managers.FlightPointer")
local PlayerMining     = require("Modules.Player.Managers.PlayerMining")
local NameComponent    = require("Modules.Core.Components.NameComponent")
local Salvage          = require("Modules.Salvage.Components")
local SensorComponents = require("Modules.Sensors.Components")
local SensorModel      = require("Modules.Sensors.SensorModel")
local HullClasses      = require("Shared.Economy.HullClasses")
local ScanReads        = require("Modules.Sensors.Managers.ScanReads")
local ScaleConfig      = require("Config.Gen.UniverseScaleConfig")
local WorldEvents      = require("Shared.Helpers.WorldEvents")

---The player's scan of a ship or a wreck: while its key is held, the ship's sensor aims its scan at the
---target (`SensorComponent:setScanning`), which reads who it is from afar and its cargo and log from close
---by (`ScanReads`). The target is the one the player picked, else the wreck they selected; pressing the key
---with the free cursor on a ship or a wreck picks that one first. A press with nothing to scan is the ore's
---(`PlayerScanView`).
---
---What a scan reads is kept with the thing. One read in full is read again while it is within reach of a
---full scan, so its cargo is as it was when the player last came by.
---
---A wreck gives nothing off for a sensor to go by, so the one the player selected gets a signature while it
---is selected.
---@class PlayerScan
---@overload fun(self: PlayerScan): PlayerScan class internal
---@overload fun(): PlayerScan class external
local PlayerScan = Class("PlayerScan", function(self)
    self:clear()
end)

-- Seconds of play between two reads of the cargo of a thing known in full.
local REREAD_S = 1

---Forgets the scan under way (the game ended).
function PlayerScan:clear()
    -- Whether the key is down, whether that press is the scan's, and whether the scan runs by it.
    self.pressed, self.down, self.holding = false, false, false
    ---@type Entity|nil The wreck that has a signature
    self.wreck = nil
    self.rereadIn = 0
end

---What the ship's sensor targets: the target the player picked, else the wreck they selected.
---@return Entity|nil
function PlayerScan:target()
    local picked = PlayerAim:getPicked()
    if picked then return picked end
    local selected = FlightPointer.selected
    local wreck = selected and selected.kind == "wreck" and selected.entity
    return wreck and Registry:hasEntity(wreck) and wreck or nil
end

---The sensor's state and what its scan has read of its target, a thing a scan can read; nil without one.
---@param ship Entity|nil
---@return SensorState|nil state
---@return integer read The best tier read (0 for none)
function PlayerScan:scanned(ship)
    local sensor = ship and ship:get(SensorComponents.Sensor)
    local target = sensor and sensor:getTarget()
    if not target or not ScanReads.reads(target.entity) then return nil, 0 end
    local state = sensor:getState()
    return state, state.reads[target] or 0
end

---The tier a scan would read of the target from here, once it is in view (0 for none).
---@param ship Entity
---@return integer
function PlayerScan:reach(ship)
    local sensor = ship:get(SensorComponents.Sensor)
    local reading = sensor:getReadings()[sensor:getTarget()]
    return reading and reading.tier >= 1 and SensorModel.scanEcho(sensor:getState(), reading.passive).level or 0
end

---Whether the scan key is the ship scan's now: a scan can read something new of the target, or one runs.
---@param ship Entity|nil
---@return boolean
function PlayerScan:hasTarget(ship)
    if self.holding then return true end
    local state, read = self:scanned(ship)
    return state ~= nil and read < ScanReads.Full and self:reach(ship) > read
end

---Gives the selected wreck a signature, and takes it from the one before.
---@param target Entity|nil
function PlayerScan:signWreck(target)
    local data = target and target:get(Salvage.Wreck)
    local wreck = data and target or nil
    if self.wreck and (not wreck or wreck.id ~= self.wreck.id) then
        if Registry:hasEntity(self.wreck) and self.wreck:get(SensorComponents.SensorSignature) then
            self.wreck:remove(SensorComponents.SensorSignature)
        end
        self.wreck = nil
    end
    if not wreck or self.wreck then return end
    self.wreck = wreck
    if wreck:get(SensorComponents.SensorSignature) then return end
    local name = wreck:get(NameComponent)
    wreck:add(SensorComponents.SensorSignature({ kind = "wreck", label = "Wreck", name = name and name:getName(),
        sizeTier = HullClasses:tierOf(data:getKind()), radius = data:getScale() / ScaleConfig.globalScale }))
end

---Keeps what the sensor's scan has read of the target.
---@param ship Entity
---@param dt number
function PlayerScan:learn(ship, dt)
    self.rereadIn = self.rereadIn - dt
    local state, read = self:scanned(ship)
    if not state or read < ScanReads.Who then return end
    local target = state.target.entity
    local record = target:get(SensorComponents.ScanRecord)
    if read > (record and record:getLevel() or 0) then
        ScanReads.keep(target, read)
        self.rereadIn = REREAD_S
        WorldEvents:report("Scanned", { by = ship, entity = target, level = read })
        WorldEvents:report("PlayerUsed", { action = "scanShip" })
    elseif read >= ScanReads.Full and self.rereadIn <= 0 then
        self.rereadIn = REREAD_S
        if self:reach(ship) >= ScanReads.Full then ScanReads.keep(target, read) end
    end
end

---Whether a press of the key is the scan's: with something to read of the target, or with the free cursor on a
---thing it can read, which is picked; out of reach of the target too, unless a rock ahead has ore to show.
---@param ship Entity|nil
---@return boolean
function PlayerScan:takesPress(ship)
    if not ship then return false end
    local hover = FlightPointer.hover
    if hover and ScanReads.reads(hover.entity) then
        FlightPointer:pick(hover)
        return true
    end
    if self:hasTarget(ship) then return true end
    local target = self:target()
    if not ScanReads.reads(target) then return false end
    local record = target:get(SensorComponents.ScanRecord)
    return (record and record:getLevel() or 0) < ScanReads.Full and not PlayerMining:rockAhead(ship)
end

---Follows the scan key and the scan. Call each frame.
---@param ship Entity|nil
---@param pressed boolean The key is held, and the ship's
---@param dt number Simulated seconds
---@return boolean ore Whether the key was pressed just now with nothing to scan
function PlayerScan:update(ship, pressed, dt)
    local began = pressed and not self.pressed
    if began then self.down = self:takesPress(ship) end
    self.pressed, self.down = pressed, pressed and self.down
    self:follow(ship, self.down, dt)
    return began and not self.down
end

---@param ship Entity|nil
---@param down boolean The key is held for the scan
---@param dt number Simulated seconds
function PlayerScan:follow(ship, down, dt)
    self:signWreck(self:target())
    local sensor = ship and ship:get(SensorComponents.Sensor)
    if not sensor then
        self.holding = false
        return
    end
    -- A hold goes on until the key is let go; the scan rests while there is nothing left to read.
    self.holding = down and self:hasTarget(ship)
    local _, read = self:scanned(ship)
    sensor:setScanning(self.holding and read < ScanReads.Full)
    self:learn(ship, dt)
end

---What the action line shows of the scan: that the target can be scanned, how far the scan has come, or why
---it reads nothing.
---@param ship Entity
---@return PlayerAction|nil
function PlayerScan:action(ship)
    local state, read = self:scanned(ship)
    if not state or read >= ScanReads.Full then return nil end
    local inReach = self:reach(ship) > read
    if not self.down then
        if not inReach then return nil end
        return { id = "scanShip", binding = ShipActions.ScanView, verb = "scan", hold = true }
    end
    if not inReach then
        local closer = read >= ScanReads.Who and "Fly closer to scan its cargo" or "Too far to scan"
        return { id = "scanShip", text = closer, warn = true, busy = self.holding }
    end
    if not state.inView then
        return { id = "scanShip", text = "Keep it ahead to scan it", warn = true, busy = self.holding }
    end
    local progress = state.progress[state.target] or 0
    return { id = "scanShip", text = "Scanning", value = string.format("%d%%", math.floor(progress * 100)),
        progress = progress, busy = true }
end

return PlayerScan()
