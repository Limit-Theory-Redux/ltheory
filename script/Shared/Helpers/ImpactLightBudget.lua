---How many impact lights a target shows at once. A large ship takes hits from many guns at once,
---and a light a hit lit its broad hull until it glared: a target keeps at most `MAX_LIGHTS` lit (a
---light lasts its duration), and each new one is dimmer by how many already burn on it. What a hit throws
---off flies on after its light: at most `MAX_BURSTS` of a target's do.
local ImpactLightBudget = {}

local MAX_LIGHTS, MAX_BURSTS = 3, 4

-- When each target's lights go out, by target entity id.
local lit = {}
-- When each target's bursts are over, the same way.
local flying = {}
-- How often, in seconds, the targets whose lights are all out are forgotten, and when next.
local SWEEP_S = 2
local nextSweep = 0

---Forgets the targets whose lights have all gone out.
---@param byTarget table<integer, number[]>
---@param now number
local function sweep(byTarget, now)
    for targetId, ends in pairs(byTarget) do
        local burning = false
        for i = 1, #ends do
            if ends[i] > now then burning = true break end
        end
        if not burning then byTarget[targetId] = nil end
    end
end

---Counts one in for `duration` seconds.
---@param byTarget table<integer, number[]>
---@param targetId integer
---@param most integer
---@param duration number
---@param now number
---@return integer|nil count how many there are now, nil when there are `most` already
local function count(byTarget, targetId, most, duration, now)
    if now >= nextSweep then
        sweep(lit, now)
        sweep(flying, now)
        nextSweep = now + SWEEP_S
    end
    local ends = byTarget[targetId]
    if ends then
        for i = #ends, 1, -1 do
            if ends[i] <= now then table.remove(ends, i) end
        end
    else
        ends = {}
        byTarget[targetId] = ends
    end
    if #ends >= most then return nil end
    ends[#ends + 1] = now + duration
    return #ends
end

---The share of its light a new impact light on `targetId` gives (1, less by those already lit), or nil when
---the target has its fill; counts the new light in when it gets one.
---@param targetId integer|nil
---@param duration number Seconds the light lasts
---@param now number Seconds on any steady clock
---@return number|nil
function ImpactLightBudget.claim(targetId, duration, now)
    if not targetId then return 1 end
    local burning = count(lit, targetId, MAX_LIGHTS, duration or 0.2, now)
    return burning and 1 / math.sqrt(burning)
end

---Whether what a new hit on `targetId` throws off may fly on for `duration` seconds; counts it in if so.
---@param targetId integer|nil
---@param duration number
---@param now number
---@return boolean
function ImpactLightBudget.claimBurst(targetId, duration, now)
    return not targetId or count(flying, targetId, MAX_BURSTS, duration, now) ~= nil
end

---Forgets every target (a new fight, a new world).
function ImpactLightBudget.reset()
    lit, flying, nextSweep = {}, {}, 0
end

return ImpactLightBudget
