-- What the station families (`StationBodies`, the files beside this one) build with: beam sections, rows, docks,
-- gun plinths, towers. A body is built z up, about its middle, its radius about 1.
-- Design: doc/script/station-bodies.md

local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local HullCommon = require("Shared.Generation.Hulls.HullCommon")
local HullSkin = require("Shared.Generation.Hulls.HullSkin")

local Fitted = HullBuilder.Fitted
local max, min = math.max, math.min

---@class BodyParts
local BodyParts = {}

-- Sections of beams, in -1..1.
BodyParts.HEX = { { 1, 0 }, { 0.62, 1 }, { -0.62, 1 }, { -1, 0 }, { -0.62, -1 }, { 0.62, -1 } }
BodyParts.BLADE = { { 1, 0 }, { 0.55, 0.8 }, { 0.2, 1 }, { -0.2, 1 }, { -0.55, 0.8 }, { -1, 0 }, { -0.55, -0.8 },
    { -0.2, -1 },
    { 0.2, -1 }, { 0.55, -0.8 } }
BodyParts.SLAB = { { 1, 0.45 }, { 0.78, 1 }, { -0.78, 1 }, { -1, 0.45 }, { -1, -0.45 }, { -0.78, -1 }, { 0.78, -1 },
    { 1, -0.45 } }
BodyParts.BLOCK = { { 1, 0.35 }, { 0.7, 1 }, { -0.7, 1 }, { -1, 0.35 }, { -1, -0.35 }, { -0.7, -1 }, { 0.7, -1 },
    { 1, -0.35 } }
BodyParts.FLAT = { { 1, 0 }, { 0.45, 1 }, { -0.45, 1 }, { -1, 0 }, { -0.45, -1 }, { 0.45, -1 } }

BodyParts.ROUND = {}
for i = 0, 11 do BodyParts.ROUND[i + 1] = { math.cos(i * math.pi / 6), math.sin(i * math.pi / 6) } end
BodyParts.BOX = { { 1, 1 }, { -1, 1 }, { -1, -1 }, { 1, -1 } }

local X, Y, Z = { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, 1 }
BodyParts.X, BodyParts.Y, BodyParts.Z = X, Y, Z

---`t` clamped to 0..1 and eased at both ends.
local function smooth(t)
    t = max(0, min(1, t))
    return t * t * (3 - 2 * t)
end

---A row (`HullSkinRow`) of `kind`, `w` of its face wide.
---@return HullSkinRow
local function row(w, kind, o)
    local r = { w = w, kind = kind }
    for k, v in pairs(o or {}) do r[k] = v end
    return r
end

---What a body's build works with.
---@class StationBody
---@field skin HullSkin
---@field d table<string, any> The family's settings, drawn
---@field m number A metre in the body's units
---@field main integer Its broad plating's tone
---@field mouth number[] Half sizes {w, h, d} of a docking mouth
---@field bays HullSkinRow[] A row for each module the station runs
---@field docks table[] Where a dock may be, best first
---@field move table<string, any> What moves on it, its settings drawn (`Movers`)
---@field plant table|nil The plant of its kind (`Plants`), its settings drawn: a family that has one leaves out its own
---@field plantAt table|nil Where the family has its plant stand: {o, d}, else it hangs under the body
---@field plantUnder number|nil How low (z) a hung plant starts at the highest: what turns there is over it

---Where a level path `at(t)` ({x, y, z}) is at `t`, its unit heading there and the side to its left.
local function along(at, t)
    local d = HullSkin.unit(HullSkin.sub(at(min(t + 0.01, 1)), at(max(t - 0.01, 0))))
    return at(t), d, { -d[2], d[1], 0 }
end

---A plated face, one plate across.
local function plates(body, len, tone) return { row(1, "plate", { tone = tone or body.main, length = len,
    across = 1 }) } end

---Where a docking mouth may be: at `o` looking along `d` (level, else there is none), no larger than the body there
---takes (`w`, `h` half sizes). Both in the frame the body is built in.
local function dock(body, o, d, w, h)
    local q = body.mouth
    local s, builder = min(1, w / q[1], h / q[2]), body.skin.builder
    o, d = { builder:toWorld(o[1], o[2], o[3]) }, builder:dirToWorld(d)
    if math.abs(d[3]) > 0.05 then return end
    body.docks[#body.docks + 1] = { o = o, d = d, w = q[1] * s, h = q[2] * s, deep = min(q[3], 0.06) }
end

-- What a station is armed with (`ArmamentRecipes.Station`): a pair of mounts each, one either side.
local Weapon = Enums.Weapon
local MOUNTS = {
    line = { id = "station_line", size = Weapon.MountSizeClass.M, role = Weapon.MountRole.Line },
    pdUp = { id = "station_pd_up", size = Weapon.MountSizeClass.SM, role = Weapon.MountRole.PointDefense },
    pdDown = { id = "station_pd_down", size = Weapon.MountSizeClass.SM, role = Weapon.MountRole.PointDefense,
        band = Weapon.MountSurfaceBand.Bottom },
    heavyTop = { id = "station_heavy_top", size = Weapon.MountSizeClass.L, role = Weapon.MountRole.Heavy },
    heavyBottom = { id = "station_heavy_bottom", size = Weapon.MountSizeClass.L, role = Weapon.MountRole.Heavy },
}

---A pair of mounts of `what` (a key of `MOUNTS`), at `o` and mirrored in x, facing `n` (along an axis): each on a
---plinth of its own, `rise` high from inside the hull, whose top is flat.
local function mounts(body, what, o, n, rise)
    local skin, m, pad = body.skin, MOUNTS[what], what:find("heavy") and 0.016 or 0.011
    for _, s in ipairs({ -1, 1 }) do
        local x, y = n[1] ~= 0 and Y or X, n[1] ~= 0 and Z or Y
        local foot = { s * o[1], o[2], o[3] }
        skin:beam(function(t)
            local a = rise * t
            local w = pad * (1.5 - 0.3 * t)
            return { o = { foot[1] + s * n[1] * a, foot[2], foot[3] + n[3] * a }, x = x, y = y, w = w, h = w }
        end, 0, 1, BodyParts.BLOCK, { { row(1, "plain", { tone = body.main }) } }, { k = 1, cap = true, straight = true,
            capTone = Fitted.Dark })
    end
    if skin.plainOnly then return end
    HullCommon:socketPair(skin.builder, { pairId = m.id, surfaceBand = m.band, mountSizeClass = m.size,
        mountRole = m.role, facing = n[3] ~= 0 and { 1, 0, 0 } or nil }, o[1] + n[1] * rise, o[2], o[3] + n[3] * rise,
            n,
        pad)
end

---A tower of decks standing at `x`, `y` from `z0` to `z1`, half sizes `w` across and `h` deep at its foot, `slim` of
---them left at its top: plated edges, windows down its faces.
local function tower(body, x, y, z0, z1, w, h, slim, section)
    local main = body.main
    body.skin:beam(function(t)
        local s = 1 - (1 - slim) * smooth(t)
        return { o = { x, y, z0 + (z1 - z0) * t }, x = X, y = Y, w = w * s, h = h * s }
    end, 0, 1, section or BodyParts.BLADE, { plates(body, 90),
        { row(1, "plate", { tone = main, length = 80, across = 1 }), row(0.7, "windows", { across = 2 }) },
        { row(1, "windows", { across = 3 }), row(0.3, "line"), row(1, "windows", { across = 3 }) } },
        { k = 16, cap = true })
end

---Two prongs reaching out from `o` along `d` (level), `w` either side of the berth between them.
local function prongs(body, o, d, w, long, high)
    local x = { -d[2], d[1], 0 }
    for _, q in ipairs({ -1, 1 }) do
        body.skin:beam(function(t)
            return { o = { o[1] + d[1] * long * t + x[1] * q * w, o[2] + d[2] * long * t + x[2] * q * w, o[3] }, x = x,
                y = Z, w = w * 0.27 * (1 - 0.45 * t), h = high * (1 - 0.4 * t) }
        end, 0, 1, BodyParts.SLAB, { plates(body, 70), { row(1, "plate", { tone = body.main, length = 60, across = 1 }),
            row(0.35, "line", { tone = Fitted.Window }),
            row(1, "plate", { tone = body.main, length = 60, across = 1 }) }, plates(body, 70),
            { row(1, "windows", { across = 1 }) } }, { k = 8, cap = true })
    end
end

---The rows of a hull's side: decks of windows, `across` of them, and on a station that makes things its cargo doors.
---@return HullSkinRow[]
local function side(body, across)
    for _, bay in ipairs(body.bays) do
        if bay.kind == "doors" then
            return { row(0.5, "windows", { across = 1 }), row(1.3, "doors", bay), row(0.3, "plate", { length = 80 }) }
        end
    end
    return { row(1, "windows", { across = across }) }
end

BodyParts.side = side
BodyParts.smooth, BodyParts.row, BodyParts.along, BodyParts.plates = smooth, row, along, plates
BodyParts.dock, BodyParts.mounts, BodyParts.tower, BodyParts.prongs = dock, mounts, tower, prongs

return BodyParts
