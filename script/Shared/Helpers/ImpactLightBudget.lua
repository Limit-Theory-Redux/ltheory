---How many impact lights a target shows at once. A large ship takes hits from many guns at once,
---and a light a hit lit its broad hull until it glared: a target keeps at most `MAX_LIGHTS` lit (a
---light lasts its duration), and each new one is dimmer by how many already burn on it.
local ImpactLightBudget = {}

local MAX_LIGHTS = 3

-- When each target's lights go out, by target entity id.
local lit = {}

---The intensity a new impact light on `targetId` gets (`intensity` dimmed by those already lit),
---or nil when the target has its fill; counts the new light in when it gets one.
---@param targetId integer|nil
---@param intensity number
---@param duration number Seconds the light lasts
---@param now number Seconds on any steady clock
---@return number|nil
function ImpactLightBudget.claim(targetId, intensity, duration, now)
    if not targetId then return intensity end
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
    lit = {}
end

return ImpactLightBudget
