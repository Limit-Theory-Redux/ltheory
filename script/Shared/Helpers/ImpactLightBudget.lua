---How many impact lights a target shows at once. A large ship takes hits from many guns at once,
---and a light a hit lit its broad hull until it glared: a target keeps at most `MAX_LIGHTS` lit (a
---light lasts its duration), and each new one is dimmer by how many already burn on it.
local ImpactLightBudget = {}

local MAX_LIGHTS = 3

-- When each target's lights go out, by target entity id.
local lit = {}
-- How often, in seconds, the targets whose lights are all out are forgotten, and when next.
local SWEEP_S = 2
local nextSweep = 0

---Forgets the targets whose lights have all gone out.
---@param now number
local function sweep(now)
    for targetId, ends in pairs(lit) do
        local burning = false
        for i = 1, #ends do
            if ends[i] > now then burning = true break end
        end
        if not burning then lit[targetId] = nil end
    end
end

---The intensity a new impact light on `targetId` gets (`intensity` dimmed by those already lit),
---or nil when the target has its fill; counts the new light in when it gets one.
---@param targetId integer|nil
---@param intensity number
---@param duration number Seconds the light lasts
---@param now number Seconds on any steady clock
---@return number|nil
function ImpactLightBudget.claim(targetId, intensity, duration, now)
    if not targetId then return intensity end
    if now >= nextSweep then
        sweep(now)
        nextSweep = now + SWEEP_S
    end
    local ends = lit[targetId]
    if ends then
        for i = #ends, 1, -1 do
            if ends[i] <= now then table.remove(ends, i) end
        end
    else
        ends = {}
        lit[targetId] = ends
    end
    if #ends >= MAX_LIGHTS then return nil end
    ends[#ends + 1] = now + (duration or 0.2)
    return intensity / math.sqrt(#ends)
end

---Forgets every target (a new fight, a new world).
function ImpactLightBudget.reset()
    lit, nextSweep = {}, 0
end

return ImpactLightBudget
