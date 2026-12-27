local Component = require("Core.ECS.Component")
local PlaceholderSpectra = require("Modules.Sensors.PlaceholderSpectra")
local SensorModel = require("Modules.Sensors.SensorModel")

---@class SensorSignatureArgs
---@field kind string a key of `SensorModel.kinds`
---@field label string
---@field radius number|nil metres; nil = the entity's bounding radius
---@field sizeTier integer|nil ships and wrecks: the hull's size tier (`ShipTierDefs`), which their icon shows
---@field shipKind string|nil ships: what kind it is, a `ShipKindDefs` key, as an L3 read shows it
---@field mw number|nil power draw, MW
---@field activity string|nil ships: idle (default), thrust, firing or cloak
---@field spectrum number[]|nil its spectrum at 10 km (`Spectrum`); nil = a stand-in by its power draw, heat and size
---@field name string|nil what an L3 read shows
---@field details string|nil a second L3 line
---@field contents string[]|nil what an L4 read shows
---@field shield number|nil its shields, 0 to 1, as an L3 read shows them; nil for none
---@field standing string|nil owned, friendly, neutral (default) or hostile; known once the object is classed (L2)

--- What sensors can pick up of an entity: the sensor model's three facts
--- (its spectrum, what it reflects of a scan, its size) and what a scan reads.
--- Holds a `SensorObject` without a position: each sensor sees it from its
--- own place (see SensorSystem). A thing without a spectrum of its own has a
--- stand-in (`PlaceholderSpectra`), which `step` keeps to what it does now.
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
    -- The strengths its stand-in spectrum was made with; none for a spectrum of its own
    self.standIn = not args.spectrum and {} or nil
end)

--- The signature as the sensor model reads it (without a position).
---@return SensorObject
function SensorSignatureComponent:getObject()
    return self.object
end

--- Moves it on by `dt`: a ship heats up or cools down with what it does, and
--- a stand-in spectrum follows.
---@param dt number seconds
function SensorSignatureComponent:step(dt)
    local object, was = self.object, self.standIn
    SensorModel.stepObjectHeat(object, dt)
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

---@param mw number
function SensorSignatureComponent:setPowerDraw(mw)
    self.object.mw = mw
end

---@return string
function SensorSignatureComponent:getActivity()
    return self.object.activity
end

---@param activity string idle, thrust, firing or cloak
function SensorSignatureComponent:setActivity(activity)
    self.object.activity = activity
end

---@return number how hot it runs, 0 to 1
function SensorSignatureComponent:getHeat()
    return self.object.hot or 0
end

return SensorSignatureComponent
