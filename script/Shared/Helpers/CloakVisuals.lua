--- Per-entity cloak & post-jump arrival stealth visual state.
--- Feeds `drawUser[1]` on `Materials.Metal` and `Materials.DriveMetal` so
--- `material/metal.glsl` renders a sweeping nose-to-tail phase-dissolve wave,
--- Fresnel optical-camo ghosting, and scanline rim shimmer whenever a ship is
--- actively cloaked (mode 0, cyan-teal) or under post-jump arrival cover
--- (mode 1, warm silver-gold).
---@class (exact) CloakVisualState
---@field phase number 0 (solid) .. 1 (fully phased)
---@field mode number 0 = active cloak, 1 = post-jump arrival cover
---@field time number accumulated effect time

---@class (exact) CloakVisuals
---@field update fun(entity: Entity|nil, active: boolean, isArrival: boolean, dt: number)
---@field clear fun(entity?: Entity|nil)
---@field fillDrawUser fun(entity: Entity|nil, user: DrawUserBuffer)
local CloakVisuals = {}

---@type table<string, CloakVisualState>
local states = {}

local ENGAGE_RATE = 2.8   -- phase-in speed (per second)
local DISENGAGE_RATE = 3.4 -- phase-out speed (per second)

--- Update the smoothed cloak visual state for `entity` each frame.
---@param entity Entity|nil
---@param active boolean whether cloak or arrival cover is currently active
---@param isArrival boolean true when in post-jump arrival cover (not active cloak)
---@param dt number
function CloakVisuals.update(entity, active, isArrival, dt)
    if not entity or not entity:isValid() then return end
    local id = tostring(entity.id)
    local st = states[id]
    if not active and not st then return end
    if not st then
        st = { phase = 0, mode = isArrival and 1 or 0, time = 0 }
        states[id] = st
    end
    local target = active and 1 or 0
    local rate = active and ENGAGE_RATE or DISENGAGE_RATE
    local step = 1 - math.exp(-rate * (dt or 0))
    st.phase = st.phase + (target - st.phase) * step
    st.time = (st.time + (dt or 0)) % 1000
    if active then
        local targetMode = isArrival and 1 or 0
        st.mode = st.mode + (targetMode - st.mode) * math.min(1, (dt or 0) * 6)
    end
    if not active and st.phase < 0.002 then
        states[id] = nil
    end
end

--- Clear cloak visual state (e.g. on ship respawn / system unload).
---@param entity Entity|nil
function CloakVisuals.clear(entity)
    if not entity then
        states = {}
        return
    end
    states[tostring(entity.id)] = nil
end

--- Write `drawUser[1]` for `Materials.Metal` / `Materials.DriveMetal`.
---@param entity Entity|nil
---@param user DrawUserBuffer
function CloakVisuals.fillDrawUser(entity, user)
    local st = entity and states[tostring(entity.id)]
    if st and st.phase > 0.001 then
        user[1].x = st.phase
        user[1].y = st.time
        user[1].z = st.mode
        user[1].w = 0
    else
        user[1].x, user[1].y, user[1].z, user[1].w = 0, 0, 0, 0
    end
end

return CloakVisuals
