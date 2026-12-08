-- The map's keyboard and mouse: the search, the filter's territory click, and `MapView:input`.

local MapActions = require("Input.ActionBindings.MapActions")

local DOUBLE_CLICK_SECONDS = 0.35

---Installs the input methods on the map class (after its helpers are exported).
---@param MapView table
return function(MapView)
    local VIEWS, sameTarget = MapView.VIEWS, MapView.sameTarget

    local MODE_KEYS = { "Mode1", "Mode2", "Mode3", "Mode4", "Mode5", "Mode6" }

    -- Keys that type into the search, and what they type.
    local TYPED = { [Button.KeyboardSpace] = " ", [Button.KeyboardMinus] = "-" }
    for c in ("ABCDEFGHIJKLMNOPQRSTUVWXYZ"):gmatch(".") do TYPED[Button["Keyboard" .. c]] = c:lower() end
    for n = 0, 9 do TYPED[Button["KeyboardKey" .. n]] = tostring(n) end

    ---Sets the search's text: the map keeps in front what matches it.
    ---@param query string
    function MapView:setSearch(query)
        if query == self.filter.query then return end
        self.filter.query = query
        self.stylesDirty = self.stylesDirty or "fade"
    end

    ---Starts typing into the search.
    function MapView:beginSearch()
        self.filter.searching = true
    end

    ---Stops typing; with `clear`, the search is emptied too.
    function MapView:endSearch(clear)
        self.filter.searching = false
        if clear and self.filter.query ~= "" then
            self.filter.query = ""
            self.stylesDirty = self.stylesDirty or "fade"
        end
    end

    ---Whether the map has the keyboard (the search is being typed into): Escape then ends the search.
    function MapView:capturesKeys()
        return self.isOpen and self.filter.searching
    end

    ---Reads the keys typed into the search: letters, digits, space and hyphen; Backspace deletes; Enter
    ---picks the most prominent system that matches and flies to it.
    function MapView:typeSearch()
        local f = self.filter
        local changed = false
        for button, ch in pairs(TYPED) do
            if Input:isPressed(button) and #f.query < 24 then
                f.query = f.query .. ch
                changed = true
            end
        end
        if Input:isPressed(Button.KeyboardBackspace) and #f.query > 0 then
            f.query = f.query:sub(1, -2)
            changed = true
        end
        if changed then self.stylesDirty = self.stylesDirty or "fade" end
        if Input:isPressed(Button.KeyboardEnter) then
            self:endSearch(false)
            local d, q = self.data, f.query:lower()
            if q ~= "" then
                for _, i in ipairs(self.labelOrder or {}) do
                    if d.names[i]:lower():find(q, 1, true) then
                        self:select({ system = i })
                        self:flyTo({ system = i })
                        break
                    end
                end
            end
        end
    end

    ---A click on empty space in a mode with territories: the faction whose space it is (the nearest system,
    ---near enough to claim it) becomes the filter; on no one's space the filter clears. Whether it was
    ---such a click.
    function MapView:clickTerritory(mx, my)
        local mode, d = self.modes[self.mode], self.data
        if not mode.territory or (self.sysAlpha or 1) > 0.5 or d.count == 0 then return false end
        local sc, best, bestD = self.screen, nil, math.huge
        for i = 1, d.count do
            local x = sc.x[i]
            if x then
                local dd = (x - mx) ^ 2 + (sc.y[i] - my) ^ 2
                if dd < bestD then best, bestD = i, dd end
            end
        end
        if not best then return false end
        local reach = self.camera:pixels(self.claimRadius or d.medianLink, sc.d[best])
        local c = bestD <= reach * reach and d:civ(best)
        if c and c.owner then
            if self.filter.key ~= c.owner then self:setFilter(c.owner) end
            self.selected = nil
            return true
        end
        if self.filter.key ~= nil then
            self:setFilter(self.filter.key)
            return true
        end
        return false
    end

    ---Whether the cursor is over the map's own controls.
    function MapView:overControls(mx, my)
        for _, b in ipairs(self.overlay.ui.buttons) do
            if mx >= b.x and mx <= b.x + b.w and my >= b.y and my <= b.y + b.h then return b end
        end
        return nil
    end

    ---Reads the player's input while the map is open.
    ---@param dt number Real seconds
    function MapView:input(dt)
        if not self.isOpen then return end
        for _, name in ipairs({ "Zoom", "MoveX", "MoveZ", "Drag", "Pan", "Select", "ToggleScale", "Overview", "Focus", "View", "PrevMode", "NextMode", "Flat" }) do
            MapActions[name]:update(dt)
        end
        for _, name in ipairs(MODE_KEYS) do MapActions[name]:update(dt) end
        -- While the search has the keys, they type; the mouse still works.
        local keys = not self.filter.searching
        if self.filter.searching then
            self:typeSearch()
        elseif Input:isPressed(Button.KeyboardSlash) then
            self:beginSearch()
            keys = false
        end
        if keys then
            for i, name in ipairs(MODE_KEYS) do
                if MapActions[name]:isPressed() then self:setMode(i) end
            end
        end
        local cam = self.camera
        local scroll = MapActions.Zoom:get()
        if math.abs(scroll) > 0.001 then
            cam:zoom(scroll, 0.25)
            -- Zooming out of a followed body lets it go once the view is wider than its neighbourhood.
        end
        local mx, my = MapActions.MoveX:get(), MapActions.MoveZ:get()
        if keys and (math.abs(mx) > 0.001 or math.abs(my) > 0.001) then
            self.follow = nil
            cam:pan(mx * 0.9 * dt, my * 0.9 * dt)
        end
        local mp = Input:mouse():position()
        local px, py = mp.x, mp.y
        if MapActions.Drag:isDown() then
            if self.dragging then cam:turn((px - self.lastX) * 0.006, self.flat and 0 or (py - self.lastY) * 0.006) end
            self.dragging = true
        elseif MapActions.Pan:isDown() then
            if self.dragging then
                self.follow = nil
                local h = math.max(cam.h, 1)
                cam:pan(-(px - self.lastX) / h * 1.1, (py - self.lastY) / h * 1.1)
            end
            self.dragging = true
        else
            self.dragging = false
        end
        self.lastX, self.lastY = px, py

        if keys then
            if MapActions.ToggleScale:isPressed() then self:toggleScale() end
            if MapActions.View:isPressed() then self:setView(self.view % #VIEWS + 1) end
            if MapActions.Flat:isPressed() then self:setFlat(not self.flat) end
            if MapActions.PrevMode:isPressed() then self:setMode((self.mode - 2) % #self.modes + 1) end
            if MapActions.NextMode:isPressed() then self:setMode(self.mode % #self.modes + 1) end
            if MapActions.Overview:isPressed() then self:overview() end
            if MapActions.Focus:isPressed() then self:flyTo(self.selected) end
        end

        if MapActions.Select:isPressed() then
            local button = self:overControls(px, py)
            if button then
                button.action()
            elseif not self.hovered and self:clickTerritory(px, py) then
                -- A click on a territory's space filters by its faction (or clears it).
                if self.filter.searching then self:endSearch(false) end
            else
                if self.filter.searching then self:endSearch(false) end
                local target = self.hovered
                local now = self.time
                if target and sameTarget(target, self.lastClick.target) and now - self.lastClick.time < DOUBLE_CLICK_SECONDS then
                    self:flyTo(target)
                end
                self:select(target)
                self.lastClick.time, self.lastClick.target = now, target
            end
        end
    end
end
