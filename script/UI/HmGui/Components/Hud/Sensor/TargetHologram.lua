local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local RenderComp = require("Modules.Rendering.Components").Render
local Hologram = require("Render.Hologram")
local HologramStyle = require("UI.HmGui.Styles.HologramStyle")

-- The target panel's hologram (Render/Hologram), after the HUD modes mock: a
-- ship side on, nose up, until a full scan (T4) reads how it lies, when it
-- turns to show that relative to your ship; a station from the front right,
-- a little from above. Its colour is its hull's (HologramStyle); a wreck's and
-- a memory's are grey.
local TargetHologram = {
    views = {
        ship = { view = "side", faceGain = 0.45, edgeGain = 0.7, edgeAngle = 40 },
        station = { view = "quarter", faceGain = 0.4, edgeGain = 0.75, edgeAngle = 40 },
    },
    turnRate = 2, -- how quickly it turns to how it lies (and back), per second
    flash = 0.3,  -- a hit's flash, seconds
    meshLists = setmetatable({}, { __mode = "k" }),
}

--- The meshes of a sensor object's entity; nil when it has none (an object
--- only gets a mesh once it's close enough to see, or it's gone).
function TargetHologram.meshesOf(o)
    local entity = o.entity
    if not entity or not entity:isValid() then return nil end
    local rend = entity:get(RenderComp)
    local list = rend and rend:getMeshes()
    if not list or #list == 0 then return nil end
    local meshes = TargetHologram.meshLists[list]
    if not meshes then
        meshes = {}
        for i, entry in ipairs(list) do meshes[i] = entry.mesh end
        TargetHologram.meshLists[list] = meshes
    end
    return meshes
end

--- How an object lies relative to the ship whose axes `frame` holds: a 3x3
--- rotation, row-major, from its axes (right, up, back) to the ship's; nil
--- without a rigid body.
function TargetHologram.attitudeOf(o, frame)
    local rbCmp = frame and o.entity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return nil end
    local q = rb:getRot()
    local theirs = { q:getRight(), q:getUp(), q:getForward() }
    local ours = { frame.right, frame.up, frame.forward }
    local m = {}
    for i = 1, 3 do
        for j = 1, 3 do
            -- the third axis is the back, minus the forward: on one side only, it flips the sign
            local sign = (i == 3) ~= (j == 3) and -1 or 1
            local a, b = ours[i], theirs[j]
            m[(i - 1) * 3 + j] = sign * (a.x * b.x + a.y * b.y + a.z * b.z)
        end
    end
    return m
end

--- The rotation `m` (3x3, row-major) only `t` of the way from none (through
--- quaternions: lerped from none and normalized); nil for none.
function TargetHologram.partway(m, t)
    if not m or t <= 0.001 then return nil end
    if t >= 0.999 then return m end
    local w, x, y, z
    local trace = m[1] + m[5] + m[9]
    if trace > 0 then
        local k = math.sqrt(trace + 1) * 2
        w, x, y, z = 0.25 * k, (m[8] - m[6]) / k, (m[3] - m[7]) / k, (m[4] - m[2]) / k
    elseif m[1] > m[5] and m[1] > m[9] then
        local k = math.sqrt(1 + m[1] - m[5] - m[9]) * 2
        w, x, y, z = (m[8] - m[6]) / k, 0.25 * k, (m[2] + m[4]) / k, (m[3] + m[7]) / k
    elseif m[5] > m[9] then
        local k = math.sqrt(1 + m[5] - m[1] - m[9]) * 2
        w, x, y, z = (m[3] - m[7]) / k, (m[2] + m[4]) / k, 0.25 * k, (m[6] + m[8]) / k
    else
        local k = math.sqrt(1 + m[9] - m[1] - m[5]) * 2
        w, x, y, z = (m[4] - m[2]) / k, (m[3] + m[7]) / k, (m[6] + m[8]) / k, 0.25 * k
    end
    if w < 0 then w, x, y, z = -w, -x, -y, -z end
    w, x, y, z = 1 + (w - 1) * t, x * t, y * t, z * t
    local len = math.sqrt(w * w + x * x + y * y + z * z)
    w, x, y, z = w / len, x / len, y / len, z / len
    return {
        1 - 2 * (y * y + z * z), 2 * (x * y - w * z), 2 * (x * z + w * y),
        2 * (x * y + w * z), 1 - 2 * (x * x + z * z), 2 * (y * z - w * x),
        2 * (x * z - w * y), 2 * (y * z + w * x), 1 - 2 * (x * x + y * y),
    }
end

--- The view a target's hologram takes: a station's or a ship's (a wreck's
--- too); nil for anything else.
local function viewOf(o)
    if o.kind == "station" then return TargetHologram.views.station end
    if o.kind == "ship" or o.kind == "wreck" then return TargetHologram.views.ship end
    return nil
end

--- The hologram's state on `hud` for target `o`: a new one (keeping the
--- Hologram) when the target changed. Returns it and the seconds since it
--- last drew.
local function stateOf(hud, o, clock)
    local state = hud.targetHolo
    if not state or state.object ~= o then
        state = { object = o, holo = state and state.holo or Hologram.Create(), turned = 0, at = clock,
            hitAt = -math.huge }
        hud.targetHolo = state
    end
    local dt = math.max(0, clock - state.at)
    state.at = clock
    return state, dt
end

--- A sensor object's hull now, 0 to 1: full without a Health; nil once its
--- entity is gone.
---@param o SensorObject
---@return number|nil
function TargetHologram.hullOf(o)
    local entity = o.entity
    if not entity or not entity:isValid() then return nil end
    local health = entity:get(CoreComponents.Health)
    return health and health:getCurrentHealth() / math.max(1e-6, health:getMaxHealth()) or 1
end

--- The target's hull now (0 to 1, full without a Health); a drop since the
--- last frame is a hit.
local function noteHull(state, o, clock)
    local hull = TargetHologram.hullOf(o) or 1
    if state.hull and hull < state.hull - 1e-4 then state.hitAt = clock end
    state.hull = hull
    return hull
end

--- A ship side on until a full scan reads how it lies, then turning to show
--- it; while what it knows is old, as it lay when last seen.
local function turnShip(view, state, o, look, dt)
    if look.read >= 4 and not look.stale then state.attitude = TargetHologram.attitudeOf(o, look.frame) end
    local want, step = look.read >= 4 and state.attitude and 1 or 0, dt * TargetHologram.turnRate
    state.turned = want > state.turned and math.min(want, state.turned + step) or math.max(want, state.turned - step)
    local eased = state.turned * state.turned * (3 - 2 * state.turned)
    view.rotation = TargetHologram.partway(state.attitude, eased)
end

--- The hologram's colours (its hull's; grey for a wreck or a memory), a
--- hit's flash, and its brightness: dimmer while what's known is old.
local function dress(view, state, o, look, hull)
    local band = (look.ghost or o.kind == "wreck") and HologramStyle.bands.grey or HologramStyle.band(hull)
    local hit = math.max(0, 1 - (look.clock - state.hitAt) / TargetHologram.flash) ^ 2 * 0.8
    view.rim, view.fill = band.rim, band.fill
    view.flash, view.burst = hit, hit * 0.7
    view.brightness = look.ghost and 0.5 or look.stale and 0.7 or look.read >= 4 and 1 or 0.9
end

--- Draws the target `o`'s hologram over the panel centred on cx, cy with
--- radius r (window pixels; `s` window pixels per HUD pixel). `hud` keeps the
--- hologram and how far it has turned. Returns false when there is nothing
--- to draw (not a ship or a station, or no mesh yet): the panel then shows a
--- stand-in. `look.frame` holds your ship's axes (`picture.frame`).
---@param hud table the component that keeps the hologram's state (`hud.targetHolo`)
---@param o SensorObject
---@param look { ghost: boolean, stale: boolean, read: integer, clock: number, frame: table|nil, alpha: number|nil }
function TargetHologram.draw(hud, o, cx, cy, r, s, look)
    local view = viewOf(o)
    local meshes = view and TargetHologram.meshesOf(o)
    if not meshes then return false end

    local state, dt = stateOf(hud, o, look.clock)
    local hull = noteHull(state, o, look.clock)
    if view == TargetHologram.views.ship then turnShip(view, state, o, look, dt) end
    dress(view, state, o, look, hull)
    view.time, view.pixelScale = look.clock, s
    if not state.holo:draw(meshes, 2 * r, view) then return false end
    Gui:image(state.holo:texture())
    if look.alpha and look.alpha < 1 then Gui:setImageColor(Color(1, 1, 1, look.alpha)) end
    Gui:setFixedSize(2 * r, 2 * r)
    Gui:setPosition(cx - r, cy - r)
    return true
end

--- The shield ring round the target panel (HologramStyle's Field + Arc), at
--- `alpha` (default 1).
function TargetHologram.ring(cx, cy, r, shield, s, alpha)
    HologramStyle.shieldRing(cx, cy, r, shield, s, alpha)
end

return TargetHologram
