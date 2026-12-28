---A battery's guns as the engine reads them (`AimField.PlaceGuns`, `AimField.AimGuns`): a `GunRow` for each turret,
---in the battery's order, kept as long as the battery. What a gun and its weapon are is written once; only its turn,
---its target and that one's track are written anew.
local GunRows = {}

local ffi = require("ffi")
local RowArray, BatteryArray = ffi.typeof("GunRow[?]"), ffi.typeof("GunBattery[?]")

-- The places in a row's `inp` and `out`, from 0: the field's `AIM_*` and `OUT_*`
-- (engine/lib/phx/src/physics/aim_field.rs).
GunRows.IN = {
    TRACK = 4, SHOT_SPEED = 13, HORIZON = 14, RANGE = 15, TURN_FLOOR = 16, TURN_LIMIT = 17, DAMPING = 18,
    SPREAD = 19, JITTER = 20, LOCAL_ROT = 21, YAW_MIN = 25, YAW_MAX = 26, PITCH_MIN = 27, PITCH_MAX = 28,
    YAW = 29, PITCH = 30, TRAVERSE = 31, TOLERANCE = 32,
}
GunRows.OUT = {
    POINT = 0, LOCAL = 3, NORMAL = 6, TRIANGLE = 9, ON_SURFACE = 10, TIME = 11, AIM = 12, OFFSET = 15, ANGLES = 18,
    YAW = 20, PITCH = 21, DESIRED_YAW = 22, DESIRED_PITCH = 23, RAW_YAW = 24, RAW_PITCH = 25, AIM_ERROR = 26,
    WITHIN_LIMITS = 27, READY = 28,
}
local IN = GunRows.IN
local IN_YAW, IN_PITCH = IN.YAW, IN.PITCH
local EMPTY = {}

---Room for `count` batteries of one call.
---@param count integer
---@return ffi.cdata*
function GunRows.batteries(count)
    return BatteryArray(count)
end

---The rows of `state`'s guns, made at the first call: `rows[i - 1]` is `state.turrets[i]`'s.
---@param state table The battery
---@return ffi.cdata* rows
function GunRows.of(state)
    local rows = state.gunRows
    if rows then return rows end
    local turrets = state.turrets or EMPTY
    rows = RowArray(math.max(#turrets, 1))
    for i, mount in ipairs(turrets) do
        local row, turret = rows[i - 1], mount.component
        row.body, row.parent = mount.body, mount.parentBody
        local place = mount.bodyLocalPosition or mount.localPosition
        if place then row.place[0], row.place[1], row.place[2] = place.x, place.y, place.z end
        local q, inp = turret:getLocalRotation(), row.inp
        inp[IN.LOCAL_ROT], inp[IN.LOCAL_ROT + 1] = q.x, q.y
        inp[IN.LOCAL_ROT + 2], inp[IN.LOCAL_ROT + 3] = q.z, q.w
        inp[IN.YAW_MIN], inp[IN.YAW_MAX] = turret.yawMin, turret.yawMax
        inp[IN.PITCH_MIN], inp[IN.PITCH_MAX] = turret.pitchMin, turret.pitchMax
    end
    state.gunRows = rows
    return rows
end

---Writes what a gun's weapon and tracking give its aim.
---@param row ffi.cdata*
---@param turret table
---@param weapon table
---@param config table Its merged tracking config (`WeaponTrackingSystem`)
function GunRows.setWeapon(row, turret, weapon, config)
    local inp, accuracy = row.inp, weapon.accuracy or EMPTY
    inp[IN.SHOT_SPEED], inp[IN.HORIZON], inp[IN.RANGE] = weapon.effect.speed or 0, config.predictionHorizon,
        weapon.range or 0
    inp[IN.TURN_FLOOR], inp[IN.TURN_LIMIT] = config.turnRateFloor, config.turnRateLimit
    inp[IN.DAMPING] = config.predictionDamping
    inp[IN.SPREAD], inp[IN.JITTER] = accuracy.spread or 0, accuracy.trackingJitter or 0
    inp[IN.TRAVERSE] = config.traverseRate or turret.traverseRate
    inp[IN.TOLERANCE] = config.aimTolerance or 0.01
end

---A battery's entry in a call that moves its guns with its ship (`AimField.PlaceGuns`): each as its turret's
---component is turned.
---@param entry ffi.cdata*
---@param state table The battery
---@param ship RigidBody|nil
function GunRows.place(entry, state, ship)
    local rows, turrets = GunRows.of(state), state.turrets
    local n = #turrets
    for i = 1, n do
        local turret, inp = turrets[i].component, rows[i - 1].inp
        inp[IN_YAW], inp[IN_PITCH] = turret.yaw, turret.pitch
    end
    entry.ship, entry.guns, entry.count = ship, rows, n
end

return GunRows
