-- What the Loadout screen's pick (`LoadoutPick`) would come to: the module that goes into the slot picked, or
-- comes out of it, what that costs here and why it can't be done (`PlayerRefit`), the ship's summary after it
-- for the tiles, and the ship's other numbers it changes, for the card. The ship itself is left as it is.

local FittingComponents = require("Modules.Fitting.Components")
local ShipFit = require("Modules.Fitting.ShipFit")
local Economy = require("Modules.Economy.Components")
local PlayerRefit = require("Modules.Player.Managers.PlayerRefit")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")

local LoadoutPlan = {}

---@class LoadoutChange
---@field label string
---@field was string
---@field now string
---@field better boolean

---@class LoadoutPlan
---@field design ModuleDesign|nil What goes into the slot; nil: its module comes out
---@field price integer|nil What the design costs
---@field yours boolean Whether the design is a laser the player found
---@field quote RefitQuote|nil Nil while the design fits no slot of the ship
---@field why string|nil Why it can't be done, as the player reads it
---@field after PlayerShipSummary|nil The ship after it; nil while nothing is about to change
---@field changes LoadoutChange[]

---@param stats FittedStats
---@return number units A second its mining lasers take on a vein
local function oreRate(stats)
    local laser = stats.lasers > 0 and Economy.MiningLaser.modelOf(stats.laserModel)
    return laser and stats.lasers * laser.rate or 0
end

---@param value number
---@return string
local function tonnes(value) return Style.mass(value) end

---@param name string A stat `LoadoutLook.stat` knows
---@return fun(value: number): string
local function like(name)
    return function(value)
        local _, text = LoadoutLook.stat(name, value)
        return text
    end
end

---@param unit string
---@return fun(value: number): string
local function with(unit)
    return function(value) return LoadoutLook.number(value) .. unit end
end

---@param built FittedStats
---@return boolean Whether the ship's weapons draw on its modules (`ShipFit`)
local function hasPool(built) return built.charge > 0 end

---@class LoadoutMeasure
---@field label string
---@field of fun(stats: FittedStats): number|nil Nil without what it measures
---@field text fun(value: number): string
---@field fewer boolean|nil Whether less of it is better
---@field needs (fun(built: FittedStats): boolean)|nil Which ships have it; nil: all

-- What a ship's modules give it besides its power, its mass and how it picks up speed and turns, in the order
-- the card tells it.
---@type LoadoutMeasure[]
local MEASURES = {
    { label = "Boost", of = function(s) return s.boost end, text = like("boost") },
    { label = "Shield", of = function(s) return s.maxShield end, text = LoadoutLook.number },
    { label = "Shield regen", of = function(s) return s.shieldRegen end, text = with("/s") },
    { label = "Armor", of = function(s) return s.maxArmor end, text = LoadoutLook.number },
    { label = "Weapon charge", of = function(s) return s.charge end, text = LoadoutLook.number, needs = hasPool },
    { label = "Recharge", of = function(s) return s.recharge end, text = with("/s"), needs = hasPool },
    { label = "Cooling", of = function(s) return s.cooling end, text = with("/s") },
    { label = "Hold", of = function(s) return s.hold end, text = tonnes },
    { label = "Sensitivity", of = function(s) return s.sensor.sensitivity end, text = LoadoutLook.number },
    { label = "Resolution", of = function(s) return s.sensor.resolution end, text = with("°"), fewer = true },
    { label = "Active power", of = function(s) return s.sensor.power end, text = LoadoutLook.number },
    { label = "Scan", of = function(s) return s.scanTime end, text = with(" s"), fewer = true },
    { label = "Comms reach", of = function(s) return s.comms end, text = like("range") },
    { label = "Drones", of = function(s) return s.droneBay and s.droneBay.capacity or 0 end,
        text = LoadoutLook.number },
    { label = "Drone rebuild", of = function(s) return s.droneBay and s.droneBay.rebuildS end, text = with(" s"),
        fewer = true },
    { label = "Ore a second", of = oreRate, text = LoadoutLook.number },
}

---The numbers of `MEASURES`, and the top speed, that the ship has before and after and that differ enough to read.
---@param built FittedStats
---@param was FittedStats
---@param now FittedStats
---@param before PlayerShipSummary
---@param after PlayerShipSummary
---@return LoadoutChange[]
local function changesOf(built, was, now, before, after)
    local list = {}
    local function compare(label, a, b, text, fewer)
        if not (a and b) then return end
        local from, to = text(a), text(b)
        if from == to then return end
        list[#list + 1] = { label = label, was = from, now = to, better = (b > a) ~= (fewer == true) }
    end
    compare("Top speed", before.maxSpeed, after.maxSpeed, with(" m/s"))
    for _, measure in ipairs(MEASURES) do
        if not measure.needs or measure.needs(built) then
            compare(measure.label, measure.of(was), measure.of(now), measure.text, measure.fewer)
        end
    end
    return list
end

---@param station Entity
---@param ship Entity
---@param s PlayerShipSummary
---@param id string|nil The slot picked
---@param design ModuleDesign|nil
---@param tried boolean Whether the change is about to be made, and its effect to be shown
---@return LoadoutPlan|nil
local function planFor(station, ship, s, id, design, tried)
    local quote = id and PlayerRefit.quote(station, ship, id, design)
    local yours = design ~= nil and PlayerRefit.foundOf(design) ~= nil
    if not quote then
        if not design then return nil end
        return { design = design, price = PlayerRefit.priceOf(station, design), yours = yours, changes = {},
            why = "No slot of this ship takes it" }
    end
    local plan = { design = design, price = design and quote.price or nil, yours = yours, quote = quote,
        changes = {}, why = PlayerRefit.blocker(station, ship, quote) }
    local trial = tried and ShipFit.try(ship, id, design and PlayerRefit.moduleOf(design) or nil)
    if trial then
        plan.after = PlayerShipInfo:tried(s, trial)
        local slots = ship:get(FittingComponents.Slots)
        plan.changes = changesOf(slots:getBuilt(), slots:getStats(), trial.stats, s, plan.after)
    end
    return plan
end

---What the pick would come to for `ship` at `station`. With nothing about to change, what the module in the
---slot picked would bring; nil for an empty slot, a weapon mount, or without a station.
---@param station Entity|nil
---@param ship Entity
---@param s PlayerShipSummary The ship's
---@param state LoadoutPick
---@return LoadoutPlan|nil
function LoadoutPlan.of(station, ship, s, state)
    if not station then return nil end
    local design = state.offer and PlayerRefit.designOf(state.offer) or nil
    local id = state.selected
    if design and not (state.lit and state.lit[id or ""]) then id = nil end
    local tried = design ~= nil or state.takeOut == true
    local key = string.format("loadout.plan:%s:%s:%s:%s:%s", station.id, ship.id, tostring(id),
        tostring(state.offer), tostring(tried))
    return Cache.get(key, planFor, station, ship, s, id, design, tried)
end

return LoadoutPlan
