-- Design: doc/script/construction.md, "Hired ships"

---Where a ship parks beside a hull: numbers only, everything in one unit, directions along the world's axes.
---@class ParkingSpot
local ParkingSpot = {}

---The directions a spot is looked for in: the 26 to the faces, edges and corners of a cube.
local DIRECTIONS = {}
for x = -1, 1 do
    for y = -1, 1 do
        for z = -1, 1 do
            local l = math.sqrt(x * x + y * y + z * z)
            if l > 0 then DIRECTIONS[#DIRECTIONS + 1] = { x / l, y / l, z / l } end
        end
    end
end

-- How many distances from the hull are tried, each two ship radii (what a ship may stop short of its spot by)
-- farther out than the last.
local RINGS = 3

---@param a number[]
---@param b number[]
---@return number
local function dot(a, b)
    return a[1] * b[1] + a[2] * b[2] + a[3] * b[3]
end

---A place for a ship beside a hull, from the hull's centre. The straight way there from where the ship is only comes
---nearer the hull up to the spot itself, so wherever on it the ship stops, `gap` or more lies between the two. Of
---the free places the nearest, and there the one farthest from the ways in to the hull's ports. With none free, the
---best place that can be reached so.
---@param radius number The hull's
---@param ship number The ship's radius
---@param gap number Between the two hulls, and between the ship and a way in
---@param from number[] Where the ship comes from, from the hull's centre
---@param lanes number[][] The directions of the ways in to its ports
---@param isFree fun(x: number, y: number, z: number): boolean Whether nothing else is at a place, from the centre
---@return number x, number y, number z
function ParkingSpot.find(radius, ship, gap, from, lanes, isFree)
    local best, bestLane, bestRank
    for ring = 1, RINGS do
        local out = radius + ship + gap + 2 * ship * (ring - 1)
        for _, d in ipairs(DIRECTIONS) do
            local lane = -1
            for _, l in ipairs(lanes) do lane = math.max(lane, dot(d, l)) end
            local open = lane <= 0 or out * math.sqrt(math.max(0, 1 - lane * lane)) >= ship + gap
            -- Reached from outside first, then free, then off the ways in.
            local rank = (dot(from, d) >= out and 4 or 0) + (isFree(d[1] * out, d[2] * out, d[3] * out) and 2 or 0)
                + (open and 1 or 0)
            if not best or rank > bestRank or (rank == bestRank and best.ring == ring and lane < bestLane - 1e-6) then
                best, bestLane, bestRank = { d[1] * out, d[2] * out, d[3] * out, ring = ring }, lane, rank
            end
        end
        if bestRank == 7 then break end
    end
    return best[1], best[2], best[3]
end

return ParkingSpot
