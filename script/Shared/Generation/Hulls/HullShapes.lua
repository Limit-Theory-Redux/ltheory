-- The cross-sections a hull is lofted from: the bevelled slab of an extrusion. Points are {x, y},
-- anticlockwise seen from +z.
-- Design: doc/script/ship-generators.md

---@class HullShapes
---@overload fun(self: HullShapes): HullShapes class internal
---@overload fun(): HullShapes class external
local HullShapes = Class("HullShapes", function() end)

---A circle of `count` points of radius `r` (x) and `r * aspect` (y), turned by `phase`: with few
---points, a prism (3 a triangle, 4 a box, 6 a hexagon).
---@return number[][]
function HullShapes:circle(count, r, aspect, phase)
    local points = {}
    for i = 0, count - 1 do
        local a = (phase or 0) + 2 * math.pi * i / count
        points[#points + 1] = { r * math.cos(a), r * (aspect or 1) * math.sin(a) }
    end
    return points
end

---A slab `halfWidth` by `halfHeight` with its edges rounded by `bevel` (0 square, 1 an ellipse): the
---cross-section of a flat extrusion, as a superellipse of `count` points.
---@return number[][]
function HullShapes:slab(count, halfWidth, halfHeight, bevel)
    local p = 2 + (1 - math.max(0, math.min(1, bevel or 0.4))) * 8
    local points = {}
    for i = 0, count - 1 do
        local a = 2 * math.pi * i / count
        local c, s = math.cos(a), math.sin(a)
        local x = halfWidth * (c >= 0 and 1 or -1) * math.abs(c) ^ (2 / p)
        local y = halfHeight * (s >= 0 and 1 or -1) * math.abs(s) ^ (2 / p)
        points[#points + 1] = { x, y }
    end
    return points
end

-- Each form's unit section (`formSection`), made on first use.
local formSections = {}

---The section a hull style's form builds its round parts in (a turret's tubes, a mount's pad), radius 1
---at its corners: an industrial octagon, a crystalline hexagon, an ancient round or a grown hull's
---lobe (three lobes round it). Each mirrors across its y axis. Industrial for an unknown form.
---Shared: not to be changed.
---@param form string|nil "industrial", "crystalline", "ancient" or "organic"
---@return number[][]
function HullShapes:formSection(form)
    if form ~= "crystalline" and form ~= "ancient" and form ~= "organic" then form = "industrial" end
    local section = formSections[form]
    if section then return section end
    if form == "crystalline" then
        section = self:circle(6, 1, 1, math.pi / 2)
    elseif form == "ancient" then
        section = self:circle(16, 1, 1, 0)
    elseif form == "organic" then
        section = {}
        for i = 0, 11 do
            local a = i / 12 * math.pi * 2
            -- Its lobes reach 1, as the other forms' corners do; one points forward (+y) and the other two
            -- mirror each other across it, so a section mirrors left to right, as a port and a
            -- starboard pad must.
            local r = (1 - 0.08 * math.sin(3 * a)) / 1.08
            section[#section + 1] = { math.cos(a) * r, math.sin(a) * r }
        end
    else
        section = self:circle(8, 1, 1, math.pi / 8)
    end
    formSections[form] = section
    return section
end

return HullShapes()
