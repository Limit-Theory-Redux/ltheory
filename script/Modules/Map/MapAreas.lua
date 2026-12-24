-- The map's areas (doc/script/map.md, "Areas"): the soft clouds a mode fills volumes of the player's
-- system with (`MapMode` areas), from the mode's puffs to the renderer's texture and draws.

local Registry = require("Core.ECS.Registry")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")

-- An area is never smaller on screen than this, pixels from its middle to its edge: an ore field is a
-- speck in its system, and its area is what tells of it from afar.
local MIN_REACH_PX = 13
-- What the shader compares for a puff without a key.
local NO_KEY = 0

return function(MapView)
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

    ---Uploads the areas' puffs, when they aren't the ones uploaded last.
    ---@param list table[]
    function MapView:writeAreas(list)
        local written, same = self.areasWritten or {}, true
        self.areasWritten = written
        local total = 0
        for i, area in ipairs(list) do
            same = same and written[i] == area.puffs
            area.first = total
            total = total + #area.puffs
        end
        if total == 0 or (same and #written == #list) then return end
        for i = 1, math.max(#written, #list) do written[i] = list[i] and list[i].puffs end
        -- A number for each key: what the shader compares.
        local keys, count = {}, 0
        self.areaKeys = keys
        local buf, f = self:renderer():areaBuffer(total), 0
        for _, area in ipairs(list) do
            for n, puff in ipairs(area.puffs) do
                local key = puff.key
                if key ~= nil and not keys[key] then
                    count = count + 1
                    keys[key] = count
                end
                local c = puff.color
                buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = puff.x, puff.y, puff.z, puff.r
                buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = c[1], c[2], c[3], puff.strength or 1
                buf[f + 8], buf[f + 9] = key ~= nil and keys[key] or NO_KEY, puff.detail or 0
                buf[f + 10], buf[f + 11] = n * 0.61803 % 1, puff.px or 0
                f = f + 12
            end
        end
        self:renderer():writeAreas()
    end

    ---Draws the mode's areas for this frame, while the system shows. Call outside a pass.
    ---@param w integer
    ---@param h integer
    ---@param strength number
    function MapView:drawAreas(w, h, strength)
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
            if x and #area.puffs > 0 then
                x, y, z = cx + (x - o.x) * k - eye[1], cy + (y - o.y) * k * hs - eye[2], cz + (z - o.z) * k - eye[3]
                local perPx = math.sqrt(x * x + y * y + z * z) / cpx
                count = count + 1
                local d = draws[count] or { origin = {} }
                draws[count] = d
                d.first, d.count = area.first, #area.puffs
                d.origin[1], d.origin[2], d.origin[3] = x, y, z
                d.scale = math.max(k, MIN_REACH_PX * perPx / area.reach)
                -- Up close the rocks themselves show (`MapRocks`).
                local rocks = field and self.rocksShown and self.rocksShown[field.id] or 0
                d.strength = strength * (area.strength or 1) * (1 - 0.6 * rocks)
            end
        end
        local key = self.filter.key
        self.areasDrawn = count
        -- A filter nothing here answers to: every puff steps back.
        self:renderer():drawAreas(cam.view, cam.proj, w, h, draws, count,
            key ~= nil and (self.areaKeys and self.areaKeys[key] or 1e6) or nil, hs)
    end
end
