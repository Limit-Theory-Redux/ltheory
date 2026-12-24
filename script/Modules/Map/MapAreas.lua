-- The map's areas (doc/script/map.md, "Areas"): the see-through zones a mode fills volumes of the player's
-- system with (`MapMode` areas), from the mode's zones to the renderer's texture and draws.

local Registry = require("Core.ECS.Registry")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")

-- An area is never smaller on screen than this, pixels from its middle to its edge: an ore field is a
-- speck in its system, and its area is what tells of it from afar.
local MIN_REACH_PX = 13
-- What the shader compares for a zone without a key.
local NO_KEY = 0
-- An area fades as the eye comes into it, from the second to the first of these times its size.
local INSIDE, OUTSIDE = 1, 1.8

return function(MapView)
    local smoothstep = MapView.smoothstep

    ---The mode's areas, made once a body scan or a mode change.
    ---@return table[]
    function MapView:modeAreas()
        local list = self.areaList or {}
        self.areaList = list
        if self.areaStamp == self.scanStamp and self.areaMode == self.mode then return list end
        self.areaStamp, self.areaMode = self.scanStamp, self.mode
        for i = #list, 1, -1 do list[i] = nil end
        local mode = self.modes[self.mode]
        if mode.areas then
            mode.areas(self, function(area) list[#list + 1] = area end)
            self:writeAreas(list)
        end
        return list
    end

    ---Uploads the areas' zones, when they aren't the ones uploaded last.
    ---@param list table[]
    function MapView:writeAreas(list)
        local written, same = self.areasWritten or {}, true
        self.areasWritten = written
        local total = 0
        for i, area in ipairs(list) do
            same = same and written[i] == area.zones
            area.first = total
            total = total + #area.zones
        end
        if total == 0 or (same and #written == #list) then return end
        for i = 1, math.max(#written, #list) do written[i] = list[i] and list[i].zones end
        -- A number for each key: what the shader compares.
        local keys, count = {}, 0
        self.areaKeys = keys
        local buf, f = self:renderer():areaBuffer(total), 0
        for _, area in ipairs(list) do
            local band = area.shape == "band"
            for _, z in ipairs(area.zones) do
                local key = z.key
                if key ~= nil and not keys[key] then
                    count = count + 1
                    keys[key] = count
                end
                if band then
                    buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = z.from, z.to, z.radius, 0
                    buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = z.halfWidth, z.halfHeight, z.tilt, 0
                else
                    buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = z.x, z.y, z.z, 1
                    buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = z.rx, z.ry, z.rz, 0
                end
                buf[f + 8], buf[f + 9], buf[f + 10] = z.color[1], z.color[2], z.color[3]
                buf[f + 11] = key ~= nil and keys[key] or NO_KEY
                buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = z.fill[1], z.fill[2], z.edge, z.soft or 0
                buf[f + 16], buf[f + 17] = z.ends and z.ends[1] or 0, z.ends and z.ends[2] or 0
                buf[f + 18], buf[f + 19] = z.round or 0, 0
                f = f + 20
            end
        end
        self:renderer():writeAreas()
    end

    ---How far the eye is out of a zone, in the zone's sizes (1: at its surface).
    ---@param area table
    ---@param z table A zone
    ---@param x number The eye from the area's origin, game units
    local function outOf(area, z, x, y, zz)
        if area.shape == "band" then
            -- As the band's rocks are laid out (`AsteroidFieldSystem.bandFrame`).
            local up = y * math.cos(z.tilt) + zz * math.sin(z.tilt)
            local out = math.sqrt(math.max(x * x + y * y + zz * zz - up * up, 0)) - z.radius
            return math.sqrt((out / z.halfWidth) ^ 2 + (up / z.halfHeight) ^ 2)
        end
        return math.sqrt(((x - z.x) / z.rx) ^ 2 + ((y - z.y) / z.ry) ^ 2 + ((zz - z.z) / z.rz) ^ 2)
    end

    ---Lists the frame's draws of the mode's areas (`areaDrawList`, the first `areasDrawn` of it), while the
    ---system shows. Call outside a pass.
    ---@param strength number
    function MapView:areaDraws(strength)
        local list = self.sysAlpha > 0.001 and self:modeAreas() or {}
        local draws = self.areaDrawList or {}
        self.areaDrawList = draws
        local cam, o, k = self.camera, self.originPos, self.sysScale
        local cx, cy, cz = self:systemCenter()
        local hs = math.max(self.heightScale, self:worldAlpha())
        local eye, cpx = cam.eye, cam.h * 0.5 * cam.focal
        local count = 0
        for _, area in ipairs(list) do
            local x, y, z
            local field = area.field
            if field then
                if Registry:hasEntity(field) then x, y, z = AsteroidFieldSystem.originOf(field) end
            else
                x, y, z = area.at.x, area.at.y, area.at.z
            end
            if x and #area.zones > 0 then
                x, y, z = cx + (x - o.x) * k - eye[1], cy + (y - o.y) * k * hs - eye[2], cz + (z - o.z) * k - eye[3]
                local perPx = math.sqrt(x * x + y * y + z * z) / cpx
                count = count + 1
                local d = draws[count] or { origin = {} }
                draws[count] = d
                d.shape, d.first, d.count = area.shape, area.first, #area.zones
                d.origin[1], d.origin[2], d.origin[3] = x, y, z
                d.scale = math.max(k, MIN_REACH_PX * perPx / area.reach)
                -- Up close the rocks themselves show (`MapRocks`).
                local rocks = field and self.rocksShown and self.rocksShown[field.id] or 0
                -- From inside there is no outline to see, only its fill over everything.
                local s = 1 / d.scale
                local out = outOf(area, area.zones[1], -x * s, -y * s / math.max(hs, 0.2), -z * s)
                d.strength = strength * (area.strength or 1) * (1 - 0.6 * rocks) * smoothstep(INSIDE, OUTSIDE, out)
            end
        end
        local key = self.filter.key
        self.areasDrawn = count
        -- A filter nothing here answers to: every zone steps back.
        self.areaKeyDrawn = key ~= nil and (self.areaKeys and self.areaKeys[key] or 1e6) or nil
    end
end
