-- What a ship or a station gives off and reflects, from what is in it. This is
-- the one place where that is added up into a spectrum at 10 km (`addUp`):
--
-- - each module, and each production line of a station, by the power it works on
--   now, from the reactor or from the capacitor, in its own shape (`ModuleSpectra`);
-- - the glow of its hull, by the heat they give off (`ShipHeat`, `HullGlow`);
-- - what its sensor shouts while it scans;
-- - the light its hull reflects, of each star by how far off it is;
-- - less what its cloaks hide of all that (`CloakMask`).
--
-- `update` looks at what the modules do now, and only adds up again when a part
-- has changed by enough to matter (`STEP`).

local ShipHeat = require("Modules.Fitting.ShipHeat")
local BodySpectra = require("Modules.Sensors.BodySpectra")
local CloakMask = require("Modules.Sensors.CloakMask")
local HullGlow = require("Modules.Sensors.HullGlow")
local ModuleSpectra = require("Modules.Sensors.ModuleSpectra")
local PlaceholderSpectra = require("Modules.Sensors.PlaceholderSpectra")
local SensorKinds = require("Modules.Sensors.SensorKinds")
local SensorSurroundings = require("Modules.Sensors.SensorSurroundings")
local Spectrum = require("Modules.Sensors.Spectrum")

-- How far a part's strength moves, as a share of it, before the spectrum follows: far less than a sensor
-- can tell.
local STEP = 0.01
-- An engine that works no harder than this only idles, to who looks on.
local THRUST_LEVEL = 0.1

---@class FittedSignature
---@field private slots SlotsComponent
---@field private power ShipPower
---@field private production ProductionComponent|nil
---@field private shapes table<string|table, { of: table, shape: number[]|nil }> By slot id or production line
---@field private parts number[][] The shapes last added up
---@field private strengths number[] How much of each
---@field private count integer How many parts there are now
---@field private changed boolean Whether a part has changed since the last sum
---@field private hidden CloakStretch[] What its cloaks hide of the axis
---@field private hides integer How many of its parts they hide: the first ones, all but what its sensor shouts
---@overload fun(slots: SlotsComponent, production: ProductionComponent|nil): FittedSignature
local FittedSignature = Class("FittedSignature", function(self, slots, production)
    self.slots = slots
    self.power = assert(slots:getPower(), "a fitted signature needs modules with power")
    self.production = production
    self.shapes, self.parts, self.strengths = {}, {}, {}
    self.count, self.changed = 0, false
    self.hidden, self.hides = {}, 0
end)

---Counts one part in: `strength` of a shape.
---@param shape number[]
---@param strength number
function FittedSignature:part(shape, strength)
    local i = self.count + 1
    self.count = i
    if self.parts[i] == shape and math.abs(strength - self.strengths[i]) <= STEP * self.strengths[i] then return end
    self.parts[i], self.strengths[i], self.changed = shape, strength, true
end

---The shape of a module, made when it is first asked for.
---@param key string|table Its slot's id, or its production line
---@param module { type: string, maker: string, revision: number, serial: integer }
---@return number[]|nil
function FittedSignature:shapeOf(key, module)
    local kept = self.shapes[key]
    if not kept or kept.of ~= module then
        kept = { of = module, shape = ModuleSpectra.of(module) }
        self.shapes[key] = kept
    end
    return kept.shape
end

-- What a production line's module is to its shape: its type stands for the maker, its line for the serial.
---@param line ProductionLine
---@param serial integer
local function lineModule(line, serial)
    return { type = "production", maker = line.module.name, revision = 1, serial = serial }
end

---Counts in what the modules work on now.
---@return number mw All of it
---@return table<string, number> levels How hard the hardest working module of a type works, 0 to 1
function FittedSignature:addModules()
    local mw, levels = 0, {}
    for _, slot in ipairs(self.slots:getSlots()) do
        local module = self.slots:getModule(slot.id)
        local shape = module and self:shapeOf(slot.id, module)
        if shape then
            local use = self.power:useOf(slot.id)
            mw = mw + use
            levels[module.type] = math.max(levels[module.type] or 0, self.power:levelOf(slot.id))
            self:part(shape, ModuleSpectra.strength(use))
        end
    end
    return mw, levels
end

---What a production line draws now.
---@param line ProductionLine
---@return number mw
local function lineDraw(line)
    return (line.running and line.module.power.full or line.module.power.idle) * line.size
end

---What a station's production draws and gives off now.
---@param production ProductionComponent|nil
---@return number mw
---@return number heat
function FittedSignature.productionDraw(production)
    local mw, heat = 0, 0
    for _, line in ipairs(production and production:getLines() or {}) do
        local draw = lineDraw(line)
        mw, heat = mw + draw, heat + ShipHeat.ofDraw(line.module, draw)
    end
    return mw, heat
end

---Counts in what the station's production draws now.
---@return number mw
---@return number heat
function FittedSignature:addProduction()
    local mw, heat = 0, 0
    for i, line in ipairs(self.production and self.production:getLines() or {}) do
        local kept = self.shapes[line]
        local draw = lineDraw(line)
        mw, heat = mw + draw, heat + ShipHeat.ofDraw(line.module, draw)
        self:part(self:shapeOf(line, kept and kept.of or lineModule(line, i)), ModuleSpectra.strength(draw))
    end
    return mw, heat
end

---Counts in the hull's glow, which follows its heat with a short delay.
---@param object SensorObject its `hot` is brought up to date
---@param heat number what everything in the hull gives off now
---@param elapsed number|nil seconds since the last look; nil: it is as hot as its heat makes it
function FittedSignature:addGlow(object, heat, elapsed)
    local radius = object.radius or 0
    local level = HullGlow.levelOf(heat, radius)
    object.hot = elapsed and HullGlow.follow(object.hot or 0, level, elapsed) or level
    self:part(HullGlow.shape(object.hot), HullGlow.strength(object.hot, radius))
end

---Counts in the light the hull reflects.
---@param object SensorObject
---@param lights BodyLight[]
function FittedSignature:addLight(object, lights)
    local reflects = SensorKinds[object.kind].reflects
    for _, light in ipairs(lights) do
        self:part(Spectrum.thermal(light.kelvin), BodySpectra.strength(object.radius or 0, reflects * light.flux))
    end
end

---Takes in what the cloaks hide now of the parts counted so far, and whether that muffles the echo of a scan or
---a pulse.
---@param object SensorObject
function FittedSignature:addCloaks(object)
    local hidden = CloakMask.of(self.slots)
    self.hides = self.count
    object.muffled = CloakMask.covers(hidden, SensorSurroundings.ping)
    if CloakMask.same(hidden, self.hidden) then return end
    self.hidden, self.changed = hidden, true
end

---What a ship does, to who looks on, by what its modules do.
---@param levels table<string, number>
---@return string activity idle, thrust, firing or cloak
local function activityOf(levels)
    if (levels.cloak or 0) > 0 then return "cloak" end
    if (levels.capacitor or 0) > 0 then return "firing" end
    return (levels.engine or 0) > THRUST_LEVEL and "thrust" or "idle"
end

---Brings `object` up to what its modules do now: the power they work on, how hot it runs, a ship's activity, and its
---spectrum.
---@param object SensorObject
---@param lights BodyLight[] The light it is in (`StarLight.at`)
---@param elapsed number|nil Seconds since the last update, for its glow to follow in; nil: it is there at once
---@return boolean changed Whether the spectrum was added up again
function FittedSignature:update(object, lights, elapsed)
    local before = self.count
    self.count = 0
    local mw, levels = self:addModules()
    local lineMw, lineHeat = self:addProduction()
    object.mw = mw + lineMw
    if object.kind == "ship" then object.activity = activityOf(levels) end
    self:addGlow(object, ShipHeat.of(self.slots) + lineHeat, elapsed)
    self:addLight(object, lights)
    self:addCloaks(object)
    -- Sent out on purpose, so no cloak hides it.
    if (object.shout or 0) > 0 then
        self:part(PlaceholderSpectra.POWER, PlaceholderSpectra.powerStrength(object.shout))
    end
    if not self.changed and self.count == before then return false end
    self:addUp(object)
    return true
end

---Adds the parts up into the object's spectrum, and silences what the cloaks hide.
---@param object SensorObject
function FittedSignature:addUp(object)
    local row = object.spectrum or Spectrum.new()
    Spectrum.clear(row)
    for i = 1, self.hides do Spectrum.add(row, self.parts[i], self.strengths[i]) end
    CloakMask.hide(row, self.hidden)
    for i = self.hides + 1, self.count do Spectrum.add(row, self.parts[i], self.strengths[i]) end
    object.spectrum, self.changed = row, false
end

return FittedSignature
