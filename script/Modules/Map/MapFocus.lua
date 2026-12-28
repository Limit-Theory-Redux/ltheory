-- What the map's view looks at (doc/script/map.md, "Scale" and "Controls"): the body or ship it goes
-- along with, and what the wheel closes on.
--
-- Following: the focus moves with the followed thing, wherever that is on the screen; a flight to it
-- (`MapView:flyTo`) puts it in the middle, and zooming in draws it there. Selecting a body or ship
-- follows it from where the view is, and `MapView:centerOn` also brings it to the middle; panning lets
-- it go.
--
-- The wheel closes on the selection; with nothing selected on the mark under the cursor, else on the
-- point under the cursor, and those keep their place on the screen (`MapCamera:hold`). Zooming out keeps
-- following. During a flight the wheel only changes how close the flight ends. On Command the wheel closes on the
-- selection only while the view is focused on it, else always on what is under the cursor.

-- How far off the point under the cursor may be, in the camera's distances, to be taken from the plane:
-- nearer or farther (a grazing look at it), the point is as far as the focus.
local NEAR_PLANE, FAR_PLANE = 0.25, 4
-- A followed thing this near the middle, in the camera's distances (a pixel or two on the screen), is what the view is
-- focused on.
local FOCUSED = 0.002

return function(MapView)
    local same, posOf = MapView.same, MapView.posOf

    ---Whether the view goes along with an entry once it is selected: a body, ship or field, but not the
    ---star (the system's still middle) or a discovery mark.
    ---@param e table|nil
    ---@return boolean
    local function canFollow(e)
        return e ~= nil and e.kind ~= "star" and not e.mark
    end

    ---The entry of the player's ship, or nil.
    ---@return table|nil
    function MapView:playerEntry()
        for _, e in ipairs(self.entries) do
            if e.kind == "player" then return e end
        end
    end

    ---What F flies to: the selection, else what is under the cursor, else the player's ship.
    ---@return table|nil target
    function MapView:focusTarget()
        if self.selected or self.hovered then return self.selected or self.hovered end
        local ship = self:playerEntry()
        return ship and { entry = ship }
    end

    ---Goes along with an entry: in the middle of the view (at the end of a flight, when one is under
    ---way), or with `keepView` from where the view is now.
    ---@param e table
    ---@param keepView boolean|nil
    function MapView:followEntry(e, keepView)
        local cam = self.camera
        if keepView then
            -- Already followed: a flight to it goes on.
            if self.follow and same(self.follow.entity, e.entity) then return end
            if cam.flight then
                cam.flight, cam.distTarget = nil, cam.dist
            end
        elseif not cam.flight then
            local f = cam.focus
            f[1], f[2], f[3] = self:toMap(posOf(e))
        end
        -- From where it is now: a ring goes along with its planet tens of units a frame.
        local x, y, z = self:toMap(posOf(e))
        self.follow, self.followAt = e, { id = e.entity.id, x, y, z }
    end

    ---Moves the view's focus to an entry at the zoom it has (no nearer than its closest), and goes
    ---along with it if it is something to follow.
    ---@param e table a map entry
    function MapView:centerOn(e)
        local x, y, z = self:toMap(posOf(e))
        self.camera:moveTo(x, y, z, self:closestTo(e))
        if canFollow(e) then self:followEntry(e) else self:letGo() end
    end

    ---Stops going along with anything; the view stays where it is.
    function MapView:letGo()
        self.follow, self.followAt = nil, nil
    end

    ---Stops going along with a rock but stays with its belt or ring, which moves with its planet; lets go
    ---of anything else. Whether the view still goes along with a field.
    ---@return boolean
    function MapView:stayWithField()
        local e = self.follow
        if not (e and e.field) then
            self:letGo()
            return false
        end
        if e.kind ~= "point" then
            local p = posOf(e)
            self.follow = self:fieldPoint(e.field, p.x, p.y, p.z)
            if self.followAt then self.followAt.id = self.follow.entity.id end
        end
        return true
    end

    ---Follows a newly selected target when it is something to follow, else lets go.
    ---@param target table|nil
    function MapView:followSelected(target)
        local e = target and target.entry
        if canFollow(e) then
            self:followEntry(e, true)
        elseif target then
            self:letGo()
        else
            self:stayWithField()
        end
    end

    ---Pans the view (`MapCamera:pan`), which lets go of what it followed.
    function MapView:panView(right, forward)
        self.toPlane = not self:stayWithField()
        self.camera:pan(right, forward)
    end

    ---Moves the follow, and what the wheel closes on, to the fresh entries of their entities; one that
    ---is gone is let go (call after a scan).
    ---@param entries table[]
    function MapView:refreshFocus(entries)
        local function fresh(old)
            -- A rock, or a point of a field, is none of the scan's.
            if old.field then return old end
            for _, e in ipairs(entries) do
                if same(e.entity, old.entity) then return e end
            end
        end
        if self.follow then self.follow = fresh(self.follow) end
        local a = self.camera.anchor
        if a and a.entry then
            local s = self.selected and self.selected.entry
            if s and same(s.entity, a.entry.entity) then
                -- As the selection was read again (`refreshSelection`): a discovery mark is none of the scan's.
                a.entry = s
            elseif a.pull or not a.entry.mark then
                a.entry = fresh(a.entry)
            end
            if not a.entry then self.camera.anchor = nil end
        end
    end

    ---Moves the focus along with what it follows, and what the wheel closes on to where it is now (call
    ---each frame before the camera updates).
    function MapView:trackFocus()
        local cam = self.camera
        local e = self.follow
        if e then
            local x, y, z = self:toMap(posOf(e))
            local fl, f, at = cam.flight, cam.focus, self.followAt
            local id = e.entity and e.entity.id
            if fl then
                fl.to[1], fl.to[2], fl.to[3] = x, y, z
            elseif at and at.id == id then
                local ox, oy, oz = f[1] - at[1], f[2] - at[2], f[3] - at[3]
                -- In the middle it stays exactly there: small errors do not add up.
                if ox * ox + oy * oy + oz * oz < (cam.dist * 1e-5) ^ 2 then ox, oy, oz = 0, 0, 0 end
                f[1], f[2], f[3] = x + ox, y + oy, z + oz
            end
            at = at or {}
            at.id, at[1], at[2], at[3] = id, x, y, z
            self.followAt = at
        else
            self.followAt = nil
        end
        local a = cam.anchor
        if a and a.entry then a.x, a.y, a.z = self:toMap(posOf(a.entry)) end
    end

    ---How far an entry is from the eye, in the map's frame.
    ---@param e table
    ---@return number
    function MapView:eyeTo(e)
        local x, y, z = self:toMap(posOf(e))
        local eye = self.camera.eye
        return math.sqrt((x - eye[1]) ^ 2 + (y - eye[2]) ^ 2 + (z - eye[3]) ^ 2)
    end

    ---The distance of the view against how far its eye is from an entry: how much closer the zoom may
    ---go than the entry in the middle would let it.
    ---@param e table
    ---@return number
    function MapView:nearness(e)
        return math.min(2, self.camera.dist / math.max(self:eyeTo(e), 1e-30))
    end

    ---Whether the view is focused on an entry: it goes along with it, and has it in the middle or is drawing it there.
    ---@param e table|nil
    ---@return boolean
    function MapView:isFocusedOn(e)
        local cam, f = self.camera, self.follow
        if not (e and f and same(f.entity, e.entity)) then return false end
        local a = cam.anchor
        if a and a.pull and a.entry and same(a.entry.entity, e.entity) then return true end
        -- Where it was when the focus last moved along with it (`trackFocus`): a fast ship is past that by now.
        local was = self.followAt
        local x, y, z
        if was and e.entity and was.id == e.entity.id then
            x, y, z = was[1], was[2], was[3]
        else
            x, y, z = self:toMap(posOf(e))
        end
        local at, near = cam.focus, cam.dist * FOCUSED
        return (x - at[1]) ^ 2 + (y - at[2]) ^ 2 + (z - at[3]) ^ 2 <= near * near
    end

    ---The selection the wheel closes on: a body, ship or mark, or a galaxy system while the galaxy shows. On Command
    ---only one the view is focused on; else the wheel is the cursor's, as ships picked stay selected there.
    ---A body, ship or mark gives way to another system pointed at in the galaxy, and stays out of the way
    ---(`zoomedAway`) while the view closes in there.
    ---@return table|nil target
    function MapView:zoomSelection()
        local s = self.selected
        if not s then return nil end
        if self.modeSet == "command" and not self:isFocusedOn(s.entry) then return nil end
        if s.entry then
            local system = self.hovered and self.hovered.system
            if system then
                self.zoomedAway = system ~= self:localSystem()
            elseif self:bodiesAlpha() < 0.5 then
                self.zoomedAway = nil
            end
            return not self.zoomedAway and s or nil
        end
        return s.system and self:systemAlpha() < 0.5 and s or nil
    end

    ---The point under a pixel: where its ray meets the plane (the active plane or the ecliptic in the
    ---system, the galaxy's middle plane outside), or on the ray as far off as the focus.
    ---@param px number
    ---@param py number
    ---@return number x, number y, number z
    function MapView:pointUnder(px, py)
        local cam = self.camera
        local eye = cam.eye
        local dx, dy, dz = cam:ray(px, py)
        local planeY = self.data.planeY or 0
        if self:planeShown() then
            planeY = self:planeMapY()
        elseif self:bodiesAlpha() > 0.5 then
            local _, cy = self:systemCenter()
            planeY = cy
        end
        local t = math.abs(dy) > 1e-9 and (planeY - eye[2]) / dy or 0
        if t < cam.dist * NEAR_PLANE or t > cam.dist * FAR_PLANE then t = cam.dist end
        return eye[1] + dx * t, eye[2] + dy * t, eye[3] + dz * t
    end

    ---Zooms by the wheel's `steps` (positive in) with the cursor at a pixel.
    ---@param steps number
    ---@param px number
    ---@param py number
    function MapView:wheelZoom(steps, px, py)
        local cam = self.camera
        cam:zoom(steps, 0.25)
        if cam:flying() then return end
        local selection = self:zoomSelection()
        local target = selection or self.hovered
        -- Close to the player's ships, a body behind them is only what lies past the point under the cursor.
        if not selection and target and target.surface and self:closeAlpha() > 0 then target = nil end
        -- A belt or ring in front of a body's disc is nearer than the body.
        local front = target and target.surface and not selection and self:bandUnder(px, py)
        if front and self:eyeTo(front) < self:eyeTo(target.entry) then target = nil end
        local e = target and target.entry
        if not selection and steps < 0 and self.follow and self.follow.kind ~= "point"
            and (self.modeSet ~= "command" or self:isFocusedOn(self.follow)) then
            -- Out: whatever the cursor is on, the view stays with what it follows.
            local x, y, z = self:toMap(posOf(self.follow))
            return cam:hold(x, y, z, false, self.follow)
        end
        if selection then
            -- Panned away from, it is followed again.
            if canFollow(e) then self:followEntry(e, true) end
        else
            -- Over a belt or ring the view goes along with it: its planet would carry it off.
            local band = e and e.field and self:fieldPoint(e.field, posOf(e).x, posOf(e).y, posOf(e).z)
            if not target then
                band = self:bandUnder(px, py)
                e = band
            end
            if band then
                self:followEntry(band, true)
            elseif not (e and self.follow and same(self.follow.entity, e.entity)) then
                self:letGo()
            end
        end
        local x, y, z
        if e then
            x, y, z = self:toMap(posOf(e))
        elseif target then
            x, y, z = self:systemPos(target.system)
        else
            x, y, z = self:pointUnder(px, py)
        end
        cam:hold(x, y, z, selection ~= nil, e)
    end
end
