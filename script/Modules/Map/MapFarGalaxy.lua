-- The galaxy from afar (doc/script/map.md, "The galaxy from afar"): zoomed out past the overview, the map's marks
-- step back and the galaxy shows as it looks from there (`Render/GalaxyPicture`); zoomed in again they return.
-- What the player can do in the map is the same throughout.

local GalaxyPicture = require("Modules.Map.Render.GalaxyPicture")
local MapStyle = require("Modules.Map.MapStyle")

-- By the view's distance in the galaxy's radii (the overview is at 1.7): where the picture is made, before it shows;
-- over what it comes in, over what the names and the links go, and over what the rest of the map's marks do.
local MADE_FROM = 1.75
local PICTURE_FROM, PICTURE_TO = 1.9, 3.7
local NAMES_FROM, NAMES_TO = 1.8, 3.2
local MARKS_FROM, MARKS_TO = 2.5, 4.6
-- How much of the territory's floor goes: the realms still tint the picture.
local FLOOR_GOES = 0.88
-- The dark spot behind the player's system's ring, pixels (`MapOverlay:drawReticles`).
local MARK_SPOT = 24

return function(MapView)
    local smoothstep = MapView.smoothstep

    ---Makes the picture once the view is far enough out, and looks at it as the camera does. Before the UI pass.
    ---@param dt number Real seconds
    ---@param w integer
    ---@param h integer
    function MapView:updateFarGalaxy(dt, w, h)
        local d, far = self.data, self.farGalaxy
        if not far then
            far = { picture = 0, names = 0, marks = 0 }
            self.farGalaxy = far
        end
        far.picture, far.names, far.marks = 0, 0, 0
        local away = d.count > 1 and self.camera.dist / d.radius or 0
        if away < MADE_FROM then return end
        far.image = far.image or GalaxyPicture(d.graph)
        far.image:advance(dt)
        -- Nothing steps back before there is a picture to show.
        local shown = far.image.shown
        far.picture = shown * smoothstep(PICTURE_FROM, PICTURE_TO, away)
        far.names = shown * smoothstep(NAMES_FROM, NAMES_TO, away)
        far.marks = shown * smoothstep(MARKS_FROM, MARKS_TO, away)
        if far.picture > 0 then far.image:march(self.camera, w, h, d.planeY, self.heightScale) end
    end

    ---How much of a galaxy label is left there: all of the player's own system's, the selected and the hovered one's.
    ---@param label table One of the overlay's
    ---@return number
    function MapView:farNameAlpha(label)
        local far = self.farGalaxy
        if not far or far.names == 0 or label.kind == "body" then return 1 end
        if label.kind == "system" then
            local i, selected, hovered = label.ref, self.selected, self.hovered
            local pointedAt = (selected and selected.system == i) or (hovered and hovered.system == i)
            if i == self.here or pointedAt then return 1 end
        end
        return 1 - far.names
    end

    ---Draws the map's frame into the open pass, and the galaxy from afar over it.
    ---@param frame MapFrame
    function MapView:drawWithFarGalaxy(frame)
        local far = self.farGalaxy
        if far and far.names > 0 then
            local marks = 1 - far.marks
            frame.linkFade = math.max(frame.linkFade, far.names)
            frame.hazeAlpha = frame.hazeAlpha * (1 - far.picture)
            frame.galaxyAlpha = frame.galaxyAlpha * marks
            frame.volumeAlpha = frame.volumeAlpha * marks
            frame.territoryAlpha = frame.territoryAlpha * (1 - FLOOR_GOES * far.marks)
            frame.grids[1][5] = frame.grids[1][5] * marks
        end
        self.mapRenderer:draw(frame)
        if not (far and far.image and self.camera.dist >= MADE_FROM * self.data.radius) then return end
        local w, h = self.camera.w, self.camera.h
        local x, y
        if self.here then x, y = self:systemScreen(self.here) end
        far.image:draw(far.picture, x and x / w, y and y / h, MARK_SPOT * MapStyle.scale / h)
    end
end
