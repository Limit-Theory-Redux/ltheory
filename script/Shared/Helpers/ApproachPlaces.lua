-- The places of ships that fly to one entity, beside the stand-off point each would stop at. Without
-- one they all stop at the point on their line to it, and ships coming in from about the same side
-- meet there. A place is chosen once and stays the ship's: the caller keeps it while the ship's order
-- runs.
-- Design: doc/script/nav/navigation.md

---A place beside the stand-off point: an offset from it, in game units.
---@class ApproachPlace
---@field target EntityId The entity flown to
---@field x number
---@field y number
---@field z number
---@field step number Game units this ship keeps between its place and others

---@class ApproachMember
---@field id EntityId The ship
---@field position Position The ship's position
---@field step number Game units the ship keeps from the other places
---@field place ApproachPlace|nil The place it holds

local NavConfig = require("Config.Navigation.NavConfig")

local ApproachPlaces = {}

-- A distance short of the step by no more than this share still keeps it (rounding).
local STEP_SLACK = 1e-6

---The mean direction from `at` to the members, not of unit length.
---@param members ApproachMember[]
---@param at Position
local function meanApproach(members, at)
    local mx, my, mz = 0, 0, 0
    for _, member in ipairs(members) do
        local p = member.position
        local dx, dy, dz = p.x - at.x, p.y - at.y, p.z - at.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        if d > 0 then mx, my, mz = mx + dx / d, my + dy / d, mz + dz / d end
    end
    return mx, my, mz
end

---Two unit vectors across the direction `m`: the first level (across up), the second across both.
---Nil when `m` has no direction.
---@return number[]|nil axes `{ ax, ay, az, bx, by, bz }`
local function axesAcross(mx, my, mz)
    -- The direction crossed with up, or with x when it is along up.
    local up = NavConfig.systemUp
    local ax, ay, az = my * up.z - mz * up.y, mz * up.x - mx * up.z, mx * up.y - my * up.x
    if ax * ax + ay * ay + az * az < 1e-6 * (mx * mx + my * my + mz * mz) then ax, ay, az = 0, mz, -my end
    local al = math.sqrt(ax * ax + ay * ay + az * az)
    if al <= 0 then return nil end
    ax, ay, az = ax / al, ay / al, az / al
    local bx, by, bz = my * az - mz * ay, mz * ax - mx * az, mx * ay - my * ax
    local bl = math.sqrt(bx * bx + by * by + bz * bz)
    return { ax, ay, az, bx / bl, by / bl, bz / bl }
end

---The place `u` steps along the first axis and `v` along the second.
local function placeAt(target, axes, u, v, step)
    u, v = u * step, v * step
    return { target = target, x = axes[1] * u + axes[4] * v, y = axes[2] * u + axes[5] * v,
        z = axes[3] * u + axes[6] * v, step = step }
end

---Ships that all need a place, with none held: a grid across their mean approach, filled in the order
---they lie across it, so none crosses another's path to reach its own. The grid is as wide as the
---largest step, so a large ship doesn't overlap a small neighbour.
---@param members ApproachMember[]
---@param at Position
---@param target EntityId
local function fillGrid(members, at, target)
    local axes = axesAcross(meanApproach(members, at))
    if not axes then return end
    local sorted = {}
    for i, member in ipairs(members) do
        local p = member.position
        local dx, dy, dz = p.x - at.x, p.y - at.y, p.z - at.z
        sorted[i] = { member = member, a = dx * axes[1] + dy * axes[2] + dz * axes[3],
            b = dx * axes[4] + dy * axes[5] + dz * axes[6] }
    end
    local function by(key)
        return function(x, y)
            if x[key] ~= y[key] then return x[key] < y[key] end
            return x.member.id < y.member.id
        end
    end
    table.sort(sorted, by("a"))
    local n = #sorted
    local columns = math.ceil(math.sqrt(n))
    local rows = math.ceil(n / columns)
    local byUp = by("b")
    local widest = 0
    for _, member in ipairs(members) do widest = math.max(widest, member.step) end
    for c = 1, columns do
        local column = {}
        for k = (c - 1) * rows + 1, math.min(c * rows, n) do column[#column + 1] = sorted[k] end
        table.sort(column, byUp)
        for r, entry in ipairs(column) do
            local place = placeAt(target, axes, c - (columns + 1) / 2, r - (#column + 1) / 2, widest)
            place.step = entry.member.step
            entry.member.place = place
        end
    end
end

---Whether `place` is at least a step from every held place.
local function isFree(members, place)
    for _, member in ipairs(members) do
        local held = member.place
        if held then
            local apart = math.max(place.step, held.step) * (1 - STEP_SLACK)
            local dx, dy, dz = place.x - held.x, place.y - held.y, place.z - held.z
            if dx * dx + dy * dy + dz * dz < apart * apart then return false end
        end
    end
    return true
end

---A ship that joins ships with places: the free point of a grid across its own approach nearest the
---centre, and of those the one most away from where the others come in from.
---@param members ApproachMember[]
---@param joiner ApproachMember
---@param at Position
---@param target EntityId
---@param hx number Mean approach of the ships that hold a place
---@param hy number
---@param hz number
local function join(members, joiner, at, target, hx, hy, hz)
    local axes = axesAcross(meanApproach({ joiner }, at))
    if not axes then return end
    -- The points are the widest step apart, so each held place rules out only a few and one is free
    -- within as many points as there are ships, however unlike their sizes.
    local widest = joiner.step
    for _, member in ipairs(members) do
        if member.place then widest = math.max(widest, member.place.step) end
    end
    local reach = #members
    local best, bestNear, bestSide = nil, math.huge, -math.huge
    for u = -reach, reach do
        for v = -reach, reach do
            local near = u * u + v * v
            if near <= bestNear then
                local place = placeAt(target, axes, u, v, widest)
                place.step = joiner.step
                local side = -(place.x * hx + place.y * hy + place.z * hz)
                if (near < bestNear or side > bestSide) and isFree(members, place) then
                    best, bestNear, bestSide = place, near, side
                end
            end
        end
    end
    joiner.place = best
end

---The place from the stand-off point, in game units.
---@param place ApproachPlace
---@return number x
---@return number y
---@return number z
function ApproachPlaces.offset(place)
    return place.x, place.y, place.z
end

---Gives each member without a place one, and leaves the held places as they are. A ship that comes
---alone takes the centre, the stand-off point itself. Ships ordered together whose directions cancel
---out get none, and stop on their own lines.
---@param members ApproachMember[] Ships that fly to `target`, in a fixed order
---@param at Position The target's position
---@param target EntityId
function ApproachPlaces.assign(members, at, target)
    local holders = {}
    for _, member in ipairs(members) do
        if member.place then holders[#holders + 1] = member end
    end
    if #holders == #members then return end
    if #holders == 0 then
        if #members == 1 then
            members[1].place = { target = target, x = 0, y = 0, z = 0, step = members[1].step }
            return
        end
        return fillGrid(members, at, target)
    end
    local hx, hy, hz = meanApproach(holders, at)
    for _, member in ipairs(members) do
        if not member.place then join(members, member, at, target, hx, hy, hz) end
    end
end

return ApproachPlaces
