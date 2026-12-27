-- What the Command tab's modes (`Modules.Map.Command`) share: the player's assets in the system, and
-- what the sensor model (`SensorModel`) makes of them and of the ships round them. In play only the
-- ship the player flies carries a live sensor, so a sensor here is its hull's preset (`SensorModel.hulls`, by its size)
-- listening in open space, a ship's power draw what its modules draw now (`HullSignatures`), and its heat
-- what it does (its travel drive or weapons on: hot; speeding up or slowing down: warm), stepped the way
-- the model heats and cools a ship (`SensorModel.stepObjectHeat`).

local HullSignatures = require("Modules.Sensors.HullSignatures")
local PlaceholderSpectra = require("Modules.Sensors.PlaceholderSpectra")
local SensorModel = require("Modules.Sensors.SensorModel")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")

local CommandMarks = {}

-- The Command tab's accent: the tactical amber its chrome and the player's assets take.
CommandMarks.ACCENT = { 1.0, 0.72, 0.28 }
-- What is not the player's, stepped back.
CommandMarks.OTHER = { 0.5, 0.56, 0.66 }

---Metres to game units and back (`SensorSystem`'s scale).
function CommandMarks.toGame(metres) return metres * ScaleConfig.globalScale end
function CommandMarks.toMetres(units) return units / ScaleConfig.globalScale end

---Whether an entry is the player's: its ship, or an asset it owns.
function CommandMarks.isAsset(entry)
    return entry.kind == "player" or entry.own == true
end

---A distance in metres to read, as the game writes distances (`UniverseScaleConfig:formatDistance`).
function CommandMarks.metres(m)
    if m == math.huge then return "beyond the system" end
    return ScaleConfig:formatDistance(CommandMarks.toGame(m))
end

---An entity's size in metres (its bounding radius).
local function radiusOf(entry)
    return CommandMarks.toMetres(entry.radius or 0)
end

-- Ship classes by the hull preset their sensor is (`ShipDataComponent` class names).
local CLASS_HULL = {
    Fighter = "fighter", Interceptor = "fighter", Bomber = "fighter", Scout = "fighter", Drone = "fighter",
    Corvette = "frigate", Destroyer = "frigate",
    Battleship = "capital", Carrier = "capital", Cruiser = "capital", Dreadnought = "capital", Capital = "capital",
}

---The hull preset a body's sensor is taken from: a station's array is a capital's;
---a ship's by its class, else its type (`Enums.ShipType`), else its size.
---@return string
function CommandMarks.hullOf(entry)
    if entry.kind == "station" then return "capital" end
    local Constructs = require("Modules.Constructs.Components")
    local data = entry.entity and entry.entity:get(Constructs.ShipData)
    if data then
        local class = data:getClass()
        if class and CLASS_HULL[class] then return CLASS_HULL[class] end
        local t = data:getShipType()
        if t == Enums.ShipType.Fighter then return "fighter" end
        if t == Enums.ShipType.Capital then return "capital" end
        if class or t == Enums.ShipType.Basic then return "frigate" end
    end
    local r = radiusOf(entry)
    if r < 10 then return "fighter" end
    if r < 60 then return "frigate" end
    return "capital"
end

-- The sensor model's state of each hull (no objects: only its dials matter here).
local states = {}
local function stateOf(hull)
    local s = states[hull]
    if not s then
        s = SensorModel.newState(SensorModel.copyDials(SensorModel.hulls[hull]))
        states[hull] = s
    end
    return s
end

---The power an entry's modules draw now, MW.
local function drawOf(entry) return entry.entity and HullSignatures.drawOf(entry.entity) or 0 end

---The sensor model's object of an entry at `rel` (metres from the listener; nil: at the origin).
local function objectOf(entry, rel, hot)
    return {
        kind = entry.kind == "station" and "station" or "ship",
        label = entry.label or "",
        radius = math.max(1, radiusOf(entry)),
        mw = drawOf(entry),
        activity = "idle",
        hot = hot or 0,
        pos = rel or { x = 0, y = 0, z = 0 },
    }
end

-- The ship the ranges are told against: a frigate of 20 m drawing 50 MW, idle and cold (the sensor
-- model's reference).
local REFERENCE = { kind = "ship", label = "", radius = 20, mw = 50, activity = "idle", hot = 0,
    pos = { x = 0, y = 0, z = 0 } }

-- Each hull's ranges against the reference ship, made once.
local rangesOf = {}

---How far an entry's sensor hears, classes and identifies a frigate, in metres.
---@return SensorRanges
function CommandMarks.sensorRanges(entry)
    local hull = CommandMarks.hullOf(entry)
    local r = rangesOf[hull]
    if not r then
        r = SensorModel.ranges(stateOf(hull), REFERENCE)
        rangesOf[hull] = r
    end
    return r
end

---The best tier (0 to 3) any of `sensors` (entries) senses `entry` at, passively, in open space.
---@return integer tier, table|nil by the sensor that does
function CommandMarks.tierOf(entry, sensors, hot)
    local best, by = 0, nil
    local p = SystemMarks.where(entry.entity)
    if not p then return 0, nil end
    for _, s in ipairs(sensors) do
        local q = SystemMarks.where(s.entity)
        if q then
            local rel = {
                x = CommandMarks.toMetres(p.x - q.x), y = CommandMarks.toMetres(p.y - q.y),
                z = CommandMarks.toMetres(p.z - q.z),
            }
            local state = stateOf(CommandMarks.hullOf(s))
            local o = objectOf(entry, rel, hot)
            local tier = SensorModel.passiveTier(state, o, SensorModel.passive(state, o, nil, true)).tier
            if tier > best then best, by = tier, s end
        end
    end
    return best, by
end

-- Each ship's heat (0 to 1) and what it last did, by entity id: { hot, speed, at }.
local heat = {}

---What a ship does now, as the sensor model's activity: "thrust" or "firing" heat it up, "idle" cools.
---@return string activity, number warm 0 to 1: how hard
local function activityOf(entry, dt, rec)
    local entity = entry.entity
    local Constructs = require("Modules.Constructs.Components")
    local drive = entity:get(Constructs.TravelDrive)
    if drive and drive:isActive() then return "thrust", 1 end
    local weapons = entity:get(Constructs.WeaponControl)
    if weapons and (weapons:isTriggerHeld() or weapons:getFocusTarget() ~= nil) then return "firing", 1 end
    local rb = entry.rb
    if rb and dt > 0 then
        local v = rb:getVelocity()
        local speed = CommandMarks.toMetres(math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z))
        local accel = rec.speed and math.abs(speed - rec.speed) / dt or 0
        rec.speed = speed
        -- Speeding up or slowing down by more than 5 m/s every second: the engines burn.
        if accel > 5 then return "thrust", math.min(1, accel / 50) end
    end
    return "idle", 0
end

---Steps each ship's heat to now (call once a scan); returns the table of heat by entity id.
---@param view MapView
---@return table<integer, number>
function CommandMarks.stepHeat(view)
    local now = view.time or 0
    local out = {}
    for _, e in ipairs(view.entries or {}) do
        if (e.kind == "ship" or e.kind == "player") and SystemMarks.alive(e.entity) then
            local id = e.entity.id
            local rec = heat[id]
            if not rec then
                rec = { hot = 0, at = now }
                heat[id] = rec
            end
            local dt = math.min(5, now - rec.at)
            local activity, warm = activityOf(e, dt, rec)
            local o = { kind = "ship", activity = activity, hot = rec.hot }
            -- Cooling runs its full time; heating only as hard as the ship works.
            if dt > 0 then SensorModel.stepObjectHeat(o, dt * (activity == "idle" and 1 or warm)) end
            rec.hot, rec.at = o.hot, now
            out[id] = rec.hot
        end
    end
    return out
end

---How far a sensor that hears the whole axis (a frigate's) hears an entry's heat, in metres, at heat `hot`.
function CommandMarks.heatHeardWithin(entry, hot)
    local _, strength = PlaceholderSpectra.strengths(objectOf(entry, nil, hot))
    return SensorModel.heardAt(strength)
end

---How far any sensor hears an entry's power draw, in metres.
function CommandMarks.powerHeardWithin(entry)
    return SensorModel.hullHeardWithin(drawOf(entry))
end

---The player's assets among the entries (its ship first).
function CommandMarks.assets(view)
    local list = {}
    for _, e in ipairs(view.entries or {}) do
        if e.kind == "player" and SystemMarks.alive(e.entity) then table.insert(list, 1, e)
        elseif e.own and SystemMarks.alive(e.entity) then list[#list + 1] = e end
    end
    return list
end

---Forgets what was kept of the ships (a new system).
function CommandMarks.reset()
    heat = {}
end

---The asset row (`PlayerAssets`) of an entry, or nil.
function CommandMarks.rowOf(entry)
    if not entry.entity then return nil end
    local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
    return PlayerAssets:rowOf(entry.entity)
end

---A cache made once a body scan of `view`: `make(view)` runs again for a new scan or a new view.
---@param make fun(view: MapView): any
---@return fun(view: MapView): any
function CommandMarks.perScan(make)
    local cache = { view = nil, stamp = nil, value = nil }
    return function(view)
        if cache.view ~= view or cache.stamp ~= view.scanStamp then
            cache.view, cache.stamp = view, view.scanStamp
            cache.value = make(view)
        end
        return cache.value
    end
end

return CommandMarks
