---How many impact lights a target shows at once. A large ship takes hits from many guns at once,
---and a light a hit lit its broad hull until it glared: a target keeps at most `MAX_LIGHTS` lit (a
---light lasts its duration), and each new one is dimmer by how many already burn on it. What a hit throws
---off flies on after its light: at most `MAX_BURSTS` of a target's do. When a target has its fill, a hit
---markedly heavier than the lightest one takes that one's place, so that a torpedo is seen to strike under
---the fire of lighter guns; one as heavy or heavier is never cut short.
local ImpactLightBudget = {}

local MAX_LIGHTS, MAX_BURSTS = 3, 4

-- How many times a hit's damage another's has to be to take its place: hits of like guns differ a little.
local HEAVIER = 1.5
-- How long a burst whose place was taken still fades, seconds.
local BURST_LEAVES_S = 0.15

---@class ImpactPlace A light or a burst of a target's
---@field ends number When it is over
---@field weight number The hit's damage
---@field effect LightEffectComponent|nil What shows it

-- Each target's lights, by target entity id.
---@type table<integer, ImpactPlace[]>
local lit = {}
-- Each target's bursts, the same way.
---@type table<integer, ImpactPlace[]>
local flying = {}
-- How often, in seconds, the targets whose lights are all out are forgotten, and when next.
local SWEEP_S = 2
local nextSweep = 0

---Forgets the targets whose lights have all gone out.
---@param byTarget table<integer, ImpactPlace[]>
---@param now number
local function sweep(byTarget, now)
    for targetId, places in pairs(byTarget) do
        local burning = false
        for i = 1, #places do
            if places[i].ends > now then burning = true break end
        end
        if not burning then byTarget[targetId] = nil end
    end
end

---Counts one in for `duration` seconds, in the place of the lightest one if the target has its fill.
---@param byTarget table<integer, ImpactPlace[]>
---@param targetId integer
---@param most integer
---@param duration number
---@param now number
---@param weight number|nil
---@return ImpactPlace|nil place nil when there are `most` already and none is light enough
---@return integer|nil count how many there are now
---@return ImpactPlace|nil taken the one whose place it took
local function count(byTarget, targetId, most, duration, now, weight)
    if now >= nextSweep then
        sweep(lit, now)
        sweep(flying, now)
        nextSweep = now + SWEEP_S
    end
    local places = byTarget[targetId]
    if places then
        for i = #places, 1, -1 do
            if places[i].ends <= now then table.remove(places, i) end
        end
    else
        places = {}
        byTarget[targetId] = places
    end
    weight = weight or 0
    local taken
    if #places >= most then
        local lightest = 1
        for i = 2, #places do
            if places[i].weight < places[lightest].weight then lightest = i end
        end
        if weight <= places[lightest].weight * HEAVIER then return nil end
        taken = table.remove(places, lightest)
    end
    local place = { ends = now + duration, weight = weight }
    places[#places + 1] = place
    return place, #places, taken
end

---The share of its light a new impact light on `targetId` gives (1, less by those already lit), or nil when
---the target has its fill of lights not much lighter; counts the new light in when it gets one, and puts out
---the one whose place it takes.
---@param targetId integer|nil
---@param duration number Seconds the light lasts
---@param now number Seconds on any steady clock
---@param weight number|nil The hit's damage (nil: the lightest)
---@return number|nil share
---@return ImpactPlace|nil place For the effect that shows it (`effect`), to be put out by
function ImpactLightBudget.claim(targetId, duration, now, weight)
    if not targetId then return 1 end
    local place, burning, taken = count(lit, targetId, MAX_LIGHTS, duration or 0.2, now, weight)
    if taken and taken.effect then taken.effect.lightS = 0 end
    return place and 1 / math.sqrt(burning), place
end

---Whether what a new hit on `targetId` throws off may fly on for `duration` seconds; counts it in if so, and
---has the one whose place it takes fade.
---@param targetId integer|nil
---@param duration number
---@param now number
---@param weight number|nil The hit's damage (nil: the lightest)
---@return boolean
---@return ImpactPlace|nil place For the effect that shows it (`effect`), to be faded by
function ImpactLightBudget.claimBurst(targetId, duration, now, weight)
    if not targetId then return true end
    local place, _, taken = count(flying, targetId, MAX_BURSTS, duration, now, weight)
    if taken and taken.effect then taken.effect:endWithin(BURST_LEAVES_S) end
    return place ~= nil, place
end

---Forgets every target (a new fight, a new world).
function ImpactLightBudget.reset()
    lit, flying, nextSweep = {}, {}, 0
end

return ImpactLightBudget
