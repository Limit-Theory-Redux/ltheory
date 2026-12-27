local Component = require("Core.ECS.Component")
local PlaceholderSpectra = require("Modules.Sensors.PlaceholderSpectra")
local SensorModel = require("Modules.Sensors.SensorModel")
local StarLight = require("Modules.Sensors.StarLight")

-- Seconds between two looks at what a hull's modules do.
local LOOK_EVERY = 1
-- Hulls signed together take their looks at different times: each this share of the interval after the last.
local PHASE = 0.618034
local fittedCount = 0

---@class SensorSignatureArgs
---@field kind string a key of `SensorModel.kinds`
---@field label string
---@field radius number|nil metres; nil = the entity's bounding radius
---@field sizeTier integer|nil ships and wrecks: the hull's size tier (`ShipTierDefs`), which their icon shows
---@field shipKind string|nil ships: what kind it is, a `ShipKindDefs` key, as an L3 read shows it
---@field fitted FittedSignature|nil a ship or a station with modules: its power draw, its activity and its spectrum
---are theirs
---@field lights BodyLight[]|nil with `fitted`: the light it is in; nil = the stars' where it is
---@field lookEvery number|nil with `fitted`: seconds between two looks at what its modules do (default 1)
---@field steady boolean|nil its heat stays what it is, whatever it does
---@field mw number|nil without `fitted`: power draw, MW
---@field activity string|nil without `fitted`, ships: idle (default), thrust, firing or cloak
---@field spectrum number[]|nil its spectrum at 10 km (`Spectrum`); nil = a stand-in by its power draw, heat and size
---@field name string|nil what an L3 read shows
---@field details string|nil a second L3 line
---@field contents string[]|nil what an L4 read shows
---@field shield number|nil its shields, 0 to 1, as an L3 read shows them; nil for none
---@field standing string|nil owned, friendly, neutral (default) or hostile; known once the object is classed (L2)

--- What sensors can pick up of an entity: the sensor model's three facts
--- (its spectrum, what it reflects of a scan, its size) and what a scan reads.
--- Holds a `SensorObject` without a position: each sensor sees it from its
--- own place (see SensorSystem). `step` keeps the spectrum to what it does now:
--- a ship's or a station's by its modules (`FittedSignature`), looked at once in
--- a while, and a stand-in (`PlaceholderSpectra`) for a thing without a spectrum
--- of its own.
---@class SensorSignatureComponent: Component
---@overload fun(args: SensorSignatureArgs): SensorSignatureComponent
local SensorSignatureComponent = Subclass("SensorSignatureComponent", Component, function(self, args)
    self:setComponentName("SensorSignature")
    self.object = {
        kind = args.kind,
        label = args.label,
        radius = args.radius,
        sizeTier = args.sizeTier,
        shipKind = args.shipKind,
        mw = args.mw,
        activity = args.activity or "idle",
        hot = 0,
        spectrum = args.spectrum,
        name = args.name,
        details = args.details,
        contents = args.contents,
        shield = args.shield,
        standing = args.standing or "neutral",
    }
    self.fitted, self.lights, self.lookEvery = args.fitted, args.lights, args.lookEvery or LOOK_EVERY
    self.steady = args.steady == true
    -- The strengths its stand-in spectrum was made with; none for a spectrum of its own
    self.standIn = not (args.spectrum or args.fitted) and {} or nil
end)

--- The signature as the sensor model reads it (without a position).
---@return SensorObject
function SensorSignatureComponent:getObject()
    return self.object
end

--- Gives it other modules, which it looks at at its next step.
---@param fitted FittedSignature
function SensorSignatureComponent:setFitted(fitted)
    self.fitted, self.untilLook, self.standIn = fitted, nil, nil
end

--- Looks at what its modules do now, at once the first time and then every
--- `lookEvery` seconds.
---@param dt number seconds
---@param pos Position|nil where it is; nil: in no star's light
function SensorSignatureComponent:stepFitted(dt, pos)
    if not self.untilLook then
        fittedCount = fittedCount + 1
        self.untilLook = self.lookEvery * (fittedCount * PHASE % 1)
    else
        self.untilLook = self.untilLook - dt
        if self.untilLook > 0 then return end
        self.untilLook = self.lookEvery
    end
    self.fitted:update(self.object, self.lights or pos and StarLight.at(pos) or {})
end

--- Moves it on by `dt`: a ship heats up or cools down with what it does, and
--- its spectrum follows what its modules, or its stand-in, do.
---@param dt number seconds
---@param pos Position|nil where it is
function SensorSignatureComponent:step(dt, pos)
    local object, was = self.object, self.standIn
    if not self.steady then SensorModel.stepObjectHeat(object, dt) end
    if self.fitted then return self:stepFitted(dt, pos) end
    if not was then return end
    local power, heat, light = PlaceholderSpectra.strengths(object)
    if power ~= was.power or heat ~= was.heat or light ~= was.light then
        was.power, was.heat, was.light = power, heat, light
        object.spectrum = PlaceholderSpectra.row(power, heat, light, object.spectrum)
    end
end

---@return string
function SensorSignatureComponent:getLabel()
    return self.object.label
end

---@return number|nil metres; nil until it is known
function SensorSignatureComponent:getRadius()
    return self.object.radius
end

---@param radius number metres
function SensorSignatureComponent:setRadius(radius)
    self.object.radius = radius
end

---@return number
function SensorSignatureComponent:getPowerDraw()
    return self.object.mw or 0
end

---@return string
function SensorSignatureComponent:getActivity()
    return self.object.activity
end

--- Whether its heat stays what it is, whatever it does.
---@param steady boolean
function SensorSignatureComponent:setSteady(steady)
    self.steady = steady
end

---@return number how hot it runs, 0 to 1
function SensorSignatureComponent:getHeat()
    return self.object.hot or 0
end

return SensorSignatureComponent
