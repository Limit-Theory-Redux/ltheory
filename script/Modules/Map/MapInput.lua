-- The map's keyboard and mouse: the search, the filter's territory click, the right-click menu and `MapView:input`.
-- On the Command tab the digits are the fleet's group keys (`FleetGroupKeys`; Shift+digit the command
-- modes), and a click, a shift click or a box dragged over empty space picks the player's ships.

local MapActions = require("Input.ActionBindings.MapActions")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local ShipActions = require("Input.ActionBindings.ShipActions")
local TravelComponents = require("Modules.Travel.Components")
local DevTools = require("Shared.Tools.DevTools")
local MapStyle = require("Modules.Map.MapStyle")
local MapScroll = require("Modules.Map.MapScroll")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")
local AssetsRenderSystem = require("Modules.UI.Systems.AssetsRenderSystem")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerWings = require("Modules.Player.Managers.PlayerWings")
local CommandList = require("Modules.Player.Managers.CommandList")
local FleetGroupKeys = require("Modules.Player.Managers.FleetGroupKeys")
local ShipSwitch = require("Modules.Player.Managers.ShipSwitch")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")

local DOUBLE_CLICK_SECONDS = 0.35
-- A left drag over empty space longer than this (pixels at scale 1) is a box, not a click.
local BOX_MIN_PX = 6
-- A right button held still for this long (seconds) opens the menu where a click gives the picked ships an order.
local HOLD_SECONDS = 0.35

---Installs the input methods on the map class (after its helpers are exported).
---@param MapView table
return function(MapView)
    local VIEWS, sameTarget = MapView.VIEWS, MapView.sameTarget

    local MODE_KEYS = { "Mode1", "Mode2", "Mode3", "Mode4", "Mode5", "Mode6", "Mode7", "Mode8", "Mode9" }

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
        if self.typing then self:endTyping() end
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

    ---Whether the map has the keyboard: the search or Command's list is being typed into, ships are dragged or added
    ---to a wing. Escape then ends that (`letGoKeys`).
    function MapView:capturesKeys()
        return self.isOpen and (self.filter.searching or self.typing ~= nil or self.drag ~= nil or self.adding ~= nil)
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
                    if d:known(i) and d.names[i]:lower():find(q, 1, true) then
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

    ---Whether the cursor is over the map's own controls (the one drawn last, on top, when they overlap).
    function MapView:overControls(mx, my)
        local buttons = self.overlay.ui.buttons
        for i = #buttons, 1, -1 do
            local b = buttons[i]
            if mx >= b.x and mx <= b.x + b.w and my >= b.y and my <= b.y + b.h then return b end
        end
        return nil
    end

    ---What the menu offers for the selection: rows of a label, what choosing it does and the binding
    ---whose key does the same (the autopilot's and the travel drive's when the map flies the ship). One with `off`, why
    ---it can't be done now, is greyed and does nothing.
    ---@return { [1]: string, [2]: fun(), [3]: ActionBinding, hint: string|nil, off: string|nil }[]
    function MapView:menuItems()
        local items, pilot = {}, self.pilot
        local entity = self:pilotTarget()
        if pilot and self:pilotPoint() then
            items[#items + 1] = { "Autopilot to it", function() self:runPilotAction() end, GeneralActions.AutoPilotToggle }
        end
        if pilot and self:courseTo() then
            items[#items + 1] = { self:pilotAction() == "cancel" and "Cancel autopilot" or "Autopilot to it",
                function() self:runPilotAction() end, GeneralActions.AutoPilotToggle }
        end
        if pilot and self:pilotPlace() then
            items[#items + 1] = { self:pilotAction() == "cancel" and "Cancel autopilot" or "Autopilot to it",
                function() self:runPilotAction() end, GeneralActions.AutoPilotToggle }
        elseif pilot and entity then
            local isShip = entity.id == (self.playerShip and self.playerShip.id)
            if isShip then
                local state, canToggle = pilot.drive()
                if state and canToggle then
                    items[#items + 1] = { state == "idle" and "Engage travel drive" or "Stop travel drive", pilot.toggleDrive, ShipActions.TravelDrive }
                end
            end
            local action = self:pilotAction()
            if action then
                local route = self.selected.system and self:selectedRoute()
                local engage = self:pilotJumps() and (self.selected.system
                    and (route and #route > 2 and string.format("Jump there: %d jumps", #route - 1) or "Jump there through its gate")
                    or "Jump through it") or "Autopilot to it"
                items[#items + 1] = { action == "engage" and engage or "Cancel autopilot",
                    function() self:runPilotAction() end, GeneralActions.AutoPilotToggle }
            end
        end
        local wormhole = self:wormholeAction()
        if wormhole then
            items[#items + 1] = { wormhole == "stop" and "Break off the wormhole" or "Open a wormhole there",
                function() self:runWormholeAction() end }
        end
        local sel = self.selected and self.selected.entry
        local fleet = self:menuShips()
        local command = self.modeSet == "command"
        local asset = not fleet and sel and sel.own and sel.kind == "ship" and PlayerAssets:rowOf(sel.entity)
        -- Command: what the picked ships can do with the thing, when it is none of them.
        if command and sel then
            for i, item in ipairs(self:sendRows(self:sendable(sel), sel)) do table.insert(items, i, item) end
        end
        local ships = fleet or asset and { asset.entity }
        if asset then items[#items + 1] = ShipSwitch:row(asset.entity) end
        if ships and command then self:wingRows(items, ships) end
        if ships then self:orderRows(items, ships) end
        -- Command: the active plane to the selection's height.
        if self:planeShown() and sel then
            items[#items + 1] = { "Set the plane to its height", function() self:planeAt(sel) end }
        end
        if self.selected then
            items[#items + 1] = { "Fly the view to it", function() self:flyTo(self.selected) end, MapActions.Focus }
        end
        if command and sel and sel.own and sel.entity then self:pinRow(items, CommandList.assetKey(sel.entity)) end
        if DevTools.enabled() then self:devMenuItems(items, entity) end
        return items
    end

    ---The orders of ships of the player's, as menu rows: of one its standing orders, those it can carry out and has
    ---not now; of several the orders for all of them that can carry them out; then the direct orders.
    ---@param items table[] Added to
    ---@param ships Entity[]
    function MapView:orderRows(items, ships)
        local asset = #ships == 1 and PlayerAssets:rowOf(ships[1])
        if #ships > 1 then
            for _, o in ipairs(PlayerAssets.ordersFor({ miner = true, armed = true })) do
                local able = {}
                for _, ship in ipairs(ships) do
                    local row = PlayerAssets:rowOf(ship)
                    for _, own in ipairs(row and PlayerAssets.ordersFor(row) or {}) do
                        if own[1] == o[1] and own[3] then able[#able + 1] = ship end
                    end
                end
                if #able > 0 then
                    local name = AssetsRenderSystem.OrderNames[o[1]] or o[2]
                    items[#items + 1] = { string.format("Orders, %d ships: %s", #able, name:sub(1, 1) .. name:sub(2):lower()),
                        function() for _, ship in ipairs(able) do PlayerAssets:setOrders(ship, o[1]) end end }
                end
            end
        elseif asset then
            for _, o in ipairs(PlayerAssets.ordersFor(asset)) do
                if o[3] and o[1] ~= asset.orders then
                    local name = AssetsRenderSystem.OrderNames[o[1]] or o[2]
                    items[#items + 1] = { "Orders: " .. name:sub(1, 1) .. name:sub(2):lower(),
                        function() PlayerAssets:setOrders(asset.entity, o[1]) end }
                end
            end
        end
        -- The direct orders.
        local suffix = #ships > 1 and string.format(" (%d ships)", #ships) or ""
        items[#items + 1] = { "Follow me" .. suffix, function() PlayerFleet:command(ships, "follow") end }
        items[#items + 1] = { "Hold position" .. suffix, function() PlayerFleet:command(ships, "hold") end }
        local target = PlayerFleet:targetFor("attack")
        if target then
            local note = PlayerFleet:passNote("attack", target)
            local ends = suffix .. (note and " (" .. note .. ")" or "")
            items[#items + 1] = { "Attack your target" .. ends,
                function() PlayerFleet:command(ships, "attack") end }
            items[#items + 1] = { "Assault it and its defenders" .. ends,
                function() PlayerFleet:command(ships, "assault") end }
        end
        items[#items + 1] = { "Guard" .. suffix, function() PlayerFleet:command(ships, "guard") end }
        items[#items + 1] = { "Dock" .. suffix, function() PlayerFleet:command(ships, "dock") end }
        -- To each system linked to this one: to the gate, then on as a record in transit (`FarAssets`).
        for _, system in ipairs(PlayerFleet:jumpTargets()) do
            items[#items + 1] = { "Jump to " .. system.name .. suffix,
                function() PlayerFleet:command(ships, "jump", system.id) end }
        end
        local any = false
        for _, ship in ipairs(ships) do any = any or PlayerFleet:commandOf(ship) ~= nil end
        if any then
            items[#items + 1] = { "Resume standing orders" .. suffix, function() PlayerFleet:command(ships, "resume") end }
        end
    end

    ---The picked ships (`PlayerFleet:selected`) the menu is for: two or more, the selection one of them.
    ---@return Entity[]|nil
    function MapView:menuShips()
        local sel = self.selected and self.selected.entry
        if not (sel and sel.own and sel.kind == "ship" and PlayerFleet:isPicked(sel.entity)) then return nil end
        local fleet = PlayerFleet:selected()
        return #fleet > 1 and fleet or nil
    end

    ---What a group key did on the Command tab: the map selects the first ship picked, and a key pressed
    ---twice (every ship) flies the view there.
    ---@param did { kind: string, ships: Entity[] }
    function MapView:afterGroupKey(did)
        local first = did.ships[1]
        CommandList.changed = true
        if did.kind == "assign" then return end
        local n = PlayerFleet.selection.group
        if first then
            self:selectEntity(first, true)
        elseif n and PlayerWings.made[n] then
            self.selected = nil
        else
            return
        end
        if n and did.kind ~= "all" then self:setPick({ kind = "wing", key = CommandList.wingKey(n), wing = n }) end
        if did.kind == "all" and self.selected then self:flyTo(self.selected) end
    end

    ---The player's own ships whose marks lie in the box from (`x1`, `y1`) to (`x2`, `y2`), in pixels.
    ---@return Entity[]
    function MapView:shipsInBox(x1, y1, x2, y2)
        local lx, hx, ly, hy = math.min(x1, x2), math.max(x1, x2), math.min(y1, y2), math.max(y1, y2)
        local list, cam = {}, self.camera
        for _, e in ipairs(self.entries) do
            if e.own and e.kind == "ship" and (e.shown or 1) > 0.2 and e.mx then
                local x, y = cam:project(e.mx, e.my, e.mz)
                if x and x >= lx and x <= hx and y >= ly and y <= hy then list[#list + 1] = e.entity end
            end
        end
        return list
    end

    ---A click on the Command tab on one of the player's ships picks it alone; a shift click adds it to the
    ---picked ships or takes it out. (A click on empty space is a box too small to count: `endBox`.)
    ---@param target table
    ---@param shift boolean
    function MapView:pickClick(target, shift)
        local e = target.entry
        local ship = e and e.own and e.kind == "ship" and e.entity or nil
        if not ship then return end
        if self.adding then return self:addToWing({ ship }) end
        if shift then PlayerFleet:togglePicked(ship) else PlayerFleet:select({ ship }) end
    end

    ---Ends a box drag: the ships in it are picked (with Shift, added to those picked); a box too small
    ---to count is the click it started as.
    ---@param box { x: number, y: number, x2: number, y2: number, add: boolean, click: boolean|nil } `click`: the click selected a body
    function MapView:endBox(box)
        local moved = math.abs(box.x2 - box.x) + math.abs(box.y2 - box.y)
        if moved < BOX_MIN_PX * MapStyle.scale then
            if not box.add and not box.click then PlayerFleet:select({}) end
            return
        end
        local ships = self:shipsInBox(box.x, box.y, box.x2, box.y2)
        if box.add then
            for _, ship in ipairs(PlayerFleet:selected()) do ships[#ships + 1] = ship end
        end
        local picked = PlayerFleet:select(ships)
        if picked[1] then self:selectEntity(picked[1], true) end
    end

    ---The developer tools' rows for the selection (`DevTools`): teleporting next to a body or ship, or
    ---to a discovery mark's place, and for a gate (one selected, or the one to a selected system)
    ---teleporting in front of it and jumping through it. They have no key, and are greyed while they can't be done.
    ---@param items table The menu's rows, added to
    ---@param entity Entity|nil `pilotTarget()`
    function MapView:devMenuItems(items, entity)
        local point, off = self:pilotPoint(), DevTools:blocker()
        ---@param label string
        ---@param action fun()
        local function row(label, action) items[#items + 1] = { "Dev: " .. label, action, off = off } end
        if entity and entity:get(TravelComponents.Gate) then
            row("Teleport to the gate", function() DevTools:teleportToGate(entity) end)
            row("Jump through the gate", function() DevTools:jumpThrough(entity) end)
        elseif entity and entity.id ~= (self.playerShip and self.playerShip.id) then
            row("Teleport here", function() DevTools:teleportTo(entity) end)
        elseif point then
            row("Teleport here", function() DevTools:teleportToPoint(point) end)
        end
        -- Any other galaxy system: there at once, without a gate.
        local s = self.selected
        if s and s.system and s.system ~= self.here then
            local id = s.system
            row("Jump there (no gate)", function() DevTools:jumpTo(id) end)
        end
    end

    ---Opens the menu at the cursor for what is under it (selected with it), or closes it over nothing.
    function MapView:openMenu(target, x, y)
        if not target then
            self.menu = nil
            return
        end
        self:select(target)
        ScreenEvents:report("click")
        self.menu = { x = x, y = y, target = target }
    end

    ---The cursor is over a control of the map or of a screen; a panel's ground isn't one.
    ---@param button table|nil
    local function hover(button)
        if button and not button.ground then ScreenEvents:hover(button.x * 8192 + button.y) end
    end

    ---Does what a control does when it is clicked.
    ---@param button table
    local function press(button)
        if not button.ground then ScreenEvents:report("click") end
        button.action()
    end

    ---Reads the player's input while the map is open.
    ---@param dt number Real seconds
    function MapView:input(dt)
        if not self.isOpen then return end
        for _, name in ipairs({ "Zoom", "MoveX", "MoveZ", "Drag", "Pan", "Select", "ToggleScale", "Overview", "Focus", "View", "PrevMode", "NextMode", "Flat", "NextTrouble" }) do
            MapActions[name]:update(dt)
        end
        for _, name in ipairs(MODE_KEYS) do MapActions[name]:update(dt) end
        -- On a tab of the game menu other than the map, its screen has the clicks; Q and E step the tabs.
        local GameMenu = require("Modules.Map.GameMenu")
        local kb = Input:keyboard()
        local shift = kb:isDown(KeyboardButton.ShiftLeft) or kb:isDown(KeyboardButton.ShiftRight)
        local command = self.modeSet == "command"
        if not GameMenu.onMap() then
            FleetGroupKeys:update(dt, false)
            self.menu, self.dragging, self.rightClick, self.box = nil, false, nil, nil
            self.drag, self.press = nil, nil
            if MapActions.PrevMode:isPressed() then GameMenu.step(-1) end
            if MapActions.NextMode:isPressed() then GameMenu.step(1) end
            local at = Input:mouse():position()
            local button = self:overControls(at.x, at.y)
            hover(button)
            if button and MapActions.Select:isPressed() then press(button) end
            -- The wheel scrolls a screen's rows that do not all fit.
            local wheel = MapActions.Zoom:get()
            if math.abs(wheel) > 0.001 then
                local mp = Input:mouse():position()
                local steps = math.max(1, math.floor(math.abs(wheel) + 0.5))
                MapScroll.wheel(mp.x, mp.y, wheel > 0 and -steps or steps)
            end
            return
        end
        -- Ships are added to a wing while its card is open.
        if self.adding and (self:listPick() or {}).wing ~= self.adding then self.adding = nil end
        -- While the search has the keys, they type; the mouse still works.
        local keys = not self.filter.searching and not self.typing
        if self.typing then
            self:typeIntoList()
        elseif self.filter.searching then
            self:typeSearch()
        elseif Input:isPressed(Button.KeyboardSlash) then
            self:beginSearch()
            keys = false
        end
        -- The digits: the views, or on the Command tab the fleet's groups and with Shift the command modes.
        if keys and (not command or shift) then
            for i, name in ipairs(MODE_KEYS) do
                if MapActions[name]:isPressed() then self:setMode(i) end
            end
        end
        local did = FleetGroupKeys:update(dt, keys and command and not shift)
        if did then self:afterGroupKey(did) end
        local cam = self.camera
        local scroll = MapActions.Zoom:get()
        -- The wheel over a panel whose rows do not all fit scrolls them, not the map.
        if math.abs(scroll) > 0.001 then
            local mp = Input:mouse():position()
            local steps = math.max(1, math.floor(math.abs(scroll) + 0.5))
            if MapScroll.wheel(mp.x, mp.y, scroll > 0 and -steps or steps) then scroll = 0 end
        end
        if math.abs(scroll) > 0.001 and shift and self:planeShown() then
            -- Shift + wheel: the active plane up and down (with Ctrl, finer).
            local fine = kb:isDown(KeyboardButton.ControlLeft) or kb:isDown(KeyboardButton.ControlRight)
            self:stepPlane(scroll > 0 and 1 or -1, fine)
        elseif math.abs(scroll) > 0.001 then
            local mp = Input:mouse():position()
            self:wheelZoom(scroll, mp.x, mp.y)
        end
        local mx, my = MapActions.MoveX:get(), MapActions.MoveZ:get()
        if keys and (math.abs(mx) > 0.001 or math.abs(my) > 0.001) then
            self:panView(mx * 0.9 * dt, my * 0.9 * dt)
        end
        local mp = Input:mouse():position()
        local px, py = mp.x, mp.y
        hover(self:overControls(px, py))
        if MapActions.Drag:isDown() then
            -- The 2D map and the tactical camera only turn round the vertical, but for the close look.
            local tilt = (py - self.lastY) * 0.006
            if self.dragging then
                if self.cameraMode == "tactical" then self:tiltClose(tilt) end
                cam:turn((px - self.lastX) * 0.006, (self.flat or self.cameraMode == "tactical") and 0 or tilt)
            end
            self.dragging = true
        elseif MapActions.Pan:isDown() then
            if self.dragging then
                local h = math.max(cam.h, 1)
                self:panView(-(px - self.lastX) / h * 1.1, (py - self.lastY) / h * 1.1)
            end
            self.dragging = true
        else
            self.dragging = false
        end
        -- A right click that does not turn the view opens the menu of what is under the cursor. With ships picked it
        -- gives them the order for it (over a free spot: to go there), and held it opens the menu.
        if MapActions.Drag:isPressed() then self.rightClick = { x = px, y = py, moved = 0, seconds = 0 } end
        local rc = self.rightClick
        if rc then
            rc.seconds = rc.seconds + dt
            rc.moved = math.max(rc.moved, math.abs(px - rc.x) + math.abs(py - rc.y))
            if MapActions.Drag:isReleased() then
                local button = command and self:overControls(px, py)
                -- A body that fills the view is a free spot to send ships to, as it is for a box.
                local on = self.hovered and self.hovered.entry
                local isOrder = #self:quickOrders(on) > 0
                local isFree = not self.hovered or self.hovered.surface and not isOrder
                if rc.moved >= 5 * MapStyle.scale then
                    -- It turned the view.
                elseif button and button.list then
                    self:openListMenu(button.row, px, py)
                elseif not button and rc.seconds < HOLD_SECONDS and (isOrder or isFree and self:moveSpot(px, py)) then
                    -- With a menu open it only closes that.
                    if self.menu then
                        self.menu = nil
                    elseif isOrder then
                        self:orderShipsTo(on)
                    else
                        self:moveShipsTo(px, py)
                    end
                elseif self.hovered or button or not self:openSpotMenu(px, py) then
                    self:openMenu(self.hovered, px, py)
                end
                self.rightClick = nil
            end
        end
        self.lastX, self.lastY = px, py

        if keys then
            if MapActions.ToggleScale:isPressed() then self:toggleScale() end
            if MapActions.View:isPressed() then self:nextView() end
            if MapActions.Flat:isPressed() then self:cycleCamera() end
            if MapActions.PrevMode:isPressed() then GameMenu.step(-1) end
            if MapActions.NextMode:isPressed() then GameMenu.step(1) end
            if MapActions.Overview:isPressed() then self:overview() end
            if MapActions.Focus:isPressed() then self:flyTo(self:focusTarget()) end
            if command and MapActions.NextTrouble:isPressed() then self:nextTrouble() end
        end

        -- A box dragged over empty space on the Command tab: it follows the cursor, and picks on release.
        local box = self.box
        if box then
            box.x2, box.y2 = px, py
            if not MapActions.Select:isDown() then
                self.box = nil
                self:endBox(box)
            end
        end

        -- Ships and wings held on Command's list or on the map: let go they are clicked, moved they are dragged.
        self:updateDrag(px, py)

        if MapActions.Select:isPressed() then
            local button = self:overControls(px, py)
            local menu = self.menu
            local ctrl = kb:isDown(KeyboardButton.ControlLeft) or kb:isDown(KeyboardButton.ControlRight)
            -- A click closes the menu: on one of its rows (or another control) it also does that.
            self.menu = nil
            -- A body that fills the view is no empty space, but a box may start on it.
            local surface = self.hovered and self.hovered.surface
            if command and not button and not menu and (not self.hovered or surface) then
                self.box = { x = px, y = py, x2 = px, y2 = py, add = shift, click = surface }
            end
            -- A click anywhere else keeps the name typed so far.
            if self.typing and (self.typing.kind == "wing" or not button) then self:endTyping() end
            if button and button.row and not menu then
                ScreenEvents:report("click")
                self:pressRow(button.row, ctrl, shift, px, py)
            elseif button then
                press(button)
            elseif menu then
                -- Only closes it.
            elseif not self.hovered and self:clickTerritory(px, py) then
                -- A click on a territory's space filters by its faction (or clears it).
                if self.filter.searching then self:endSearch(false) end
            else
                if self.filter.searching then self:endSearch(false) end
                local target = self.hovered
                local now = self.time
                local again = target and sameTarget(target, self.lastClick.target)
                    and now - self.lastClick.time < DOUBLE_CLICK_SECONDS
                if target and again then
                    self:flyTo(target)
                end
                self:select(target)
                if target then ScreenEvents:report("pick") end
                -- With Ctrl the view also moves to it (after `select`, which would cut that flight short).
                if ctrl and not again and target and target.entry then self:centerOn(target.entry) end
                local e = command and target and target.entry
                if e and e.own and e.kind == "ship" and not self.adding then
                    -- Held and moved it drags, with the other picked ships when it is one of them.
                    local ships = PlayerFleet:isPicked(e.entity) and not shift and PlayerFleet:selected() or { e.entity }
                    local name = #ships > 1 and string.format("%d ships", #ships) or e.label
                    self:pressOn(px, py, ships, name, nil, function() self:pickClick(target, shift) end)
                elseif command and target then
                    self:pickClick(target, shift)
                end
                self.lastClick.time, self.lastClick.target = now, target
            end
        end
    end
end
