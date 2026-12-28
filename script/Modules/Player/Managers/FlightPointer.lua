local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ShipActions = require("Input.ActionBindings.ShipActions")
local GamepadCursorActions = require("Input.ActionBindings.GamepadCursorActions")
local PlayerAim = require("Modules.Player.Managers.PlayerAim")
local FlightObjects = require("Modules.Player.Managers.FlightObjects")
local LockPick = require("Modules.Player.Managers.LockPick")
local MapStyle = require("Modules.Map.MapStyle")
local DrawEx = require("UI.DrawEx")

---The cursor in flight, free of the steering (`PlayerController:freeCursor`): right click (the
---gamepad's Select) frees it where the aim marker was; the ship holds its heading and the trigger
---rests. Then:
---- **Pointing**: the object under the pointer (`FlightObjects`: anything in the view) gets a thin bracket, its
---  name and its distance.
---- **Left click** (the gamepad's South): on a HUD panel that takes clicks (`spot`: the mission
---  tracker, the assets, the exploration strip) it does what the panel's key does; on a ship or
---  station it targets it (`PlayerAim:pick`), its details on the target panel; on any other object it
---  selects it (`select`).
---- **Right click**: on an object, its menu (autopilot to it, dock, fly or order an own ship); elsewhere, and on
---  a world that fills the view, the cursor steers again, from the screen's middle, the ship not turning.
---- **Esc** steers again too (`close`). The gamepad's right stick moves the pointer.
---The selected object keeps its bracket while flying, until it is deselected or gone, or the player has a
---target: one thing is picked at a time.
---While it is free, a faint frame round the screen's edge says so, and the HUD draws its own pointer.
---@class FlightPointer
---@overload fun(self: FlightPointer): FlightPointer class internal
---@overload fun(): FlightPointer class external
local FlightPointer = Class("FlightPointer", function(self)
    self:clear()
end)

-- From this share of the window's height on, an object's radius fills the view: no bracket goes round it, and
-- a right click on it steers again.
local FILLS_VIEW = 0.45
-- How fast the gamepad's right stick moves the pointer: screen heights a second, at full tilt.
local STICK_SPEED = 0.9
local STICK_DEAD = 0.15
-- The look, in 1080p pixels: the pointer's arms and dot, the bracket's least half and arms, the
-- frame's inset, and the menu's rows.
local POINTER = { arm = 7, gap = 3, dot = 1.5 }
local BRACKET = { min = 16, arm = 7 }
local FRAME_INSET = 6
-- How clearly the selected object's bracket shows, beside one under the pointer (1).
local SELECTED_ALPHA = 0.6
local MENU = { w = 230, row = 26, head = 28 }

local WHITE = { 1, 1, 1 }
local SHADOW = { 0, 0, 0 }

function FlightPointer:clear()
    -- The HUD panels that take clicks: drawn this frame (`spot`), and the last frame's, which this
    -- frame's clicks are on (`draw` turns one into the other).
    self.drawing, self.spots = self.drawing or {}, self.spots or {}
    ---@type FlightObject|nil the object under the pointer
    self.hover = nil
    ---@type FlightObject|nil the object the player selected (`select`)
    self.selected = nil
    ---@type string|nil where a walk of the lock into depth began (`LockPick.choose`)
    self.walkedFrom = nil
    ---@type string|nil the key of the object the autopilot was last sent to from here
    self.pointKey = nil
    ---@type table|nil the spot under the pointer
    self.hoverSpot = nil
    ---@type table|nil { x, y, entity, name, items } the menu a right click opened
    self.menu = nil
    ---@type table|nil a pointer put by hand (a test's), in place of the mouse's
    self.forced = nil
end

---A HUD panel that takes clicks while the cursor is free: `x`, `y`, `w`, `h` window pixels, and what
---a click does (`name` "missions", "assets" or "scan": the game's own actions, `update`'s `actions`).
---Call each frame the panel is drawn.
---@param x number
---@param y number
---@param w number
---@param h number
---@param name string
function FlightPointer:spot(x, y, w, h, name)
    local list = self.drawing
    list[#list + 1] = { x = x, y = y, w = w, h = h, name = name }
end

---The spot of the last frame named `name`, or nil.
---@param name string
---@return table|nil
function FlightPointer:spotNamed(name)
    for _, s in ipairs(self.spots) do
        if s.name == name then return s end
    end
    return nil
end

---Puts the pointer at `x`, `y` (window pixels) in place of the mouse's, or (nil) gives it back.
---@param x number|nil
---@param y number|nil
function FlightPointer:pointTo(x, y)
    self.forced = x and { x = x, y = y } or nil
end

---Where the pointer is: window pixels.
---@return number x, number y
function FlightPointer:position()
    if self.forced then return self.forced.x, self.forced.y end
    local mp = Input:mouse():position()
    return mp.x, mp.y
end

---Whether `object` is as large as the view (`FILLS_VIEW`).
local function fillsView(object)
    return object.half > FILLS_VIEW * Window:height()
end

---Selects `object`, or (nil) nothing. The target, if the player has one, is let go.
---@param object FlightObject|nil
function FlightPointer:select(object)
    self.selected = object
    if object then PlayerAim:clearTarget() end
end

---Picks `object` as a click on it does: the ship's target if it can be one, else the selection.
---@param object FlightObject
function FlightPointer:pick(object)
    if object.target and PlayerAim:pick(object.entity) then
        self.selected = nil
    else
        self:select(object)
    end
end

---Locks onto what the player looks at, whatever its kind: the thing at the middle of the view, or at the
---pointer while it is free. Asked again, the one behind it; with nothing there, what is locked stays.
---@param player PlayerController
function FlightPointer:lockAhead(player)
    local x, y = Window:width() / 2, Window:height() / 2
    if player:isCursorFree() then x, y = self:position() end
    local cone = math.rad(Config.game.playerAim.lockConeDeg)
    local picked = PlayerAim:getPicked()
    local current = picked and "entity:" .. tostring(picked.id) or self.selected and self.selected.key
    local found
    found, self.walkedFrom = LockPick.choose(FlightObjects.near(player:getShip(), x, y, cone), cone, current,
        self.walkedFrom)
    if found then self:pick(found.object) end
end

---The spot under `x`, `y` (the last frame's), the one drawn last when they overlap.
local function spotAt(spots, x, y)
    for i = #spots, 1, -1 do
        local s = spots[i]
        if x >= s.x and x <= s.x + s.w and y >= s.y and y <= s.y + s.h then return s end
    end
    return nil
end

---Whether the autopilot flies to `object` now.
---@param object FlightObject
---@param pilot MapPilot
---@return boolean
function FlightPointer:fliesTo(object, pilot)
    if not pilot.active() then return false end
    if object.place then return pilot.placeKey() == object.place.key end
    local going = pilot.target()
    if object.entity then return going ~= nil and going.id == object.entity.id end
    -- To a point the autopilot has no name for: the last one it was sent to from here.
    return not going and not pilot.placeKey() and self.pointKey == object.key
end

---Flies to `object` with the autopilot: beside a place, to an entity, else to the point it is at.
---@param object FlightObject
---@param pilot MapPilot
function FlightPointer:flyTo(object, pilot)
    self.pointKey = object.key
    if object.place then return pilot.engagePlace(object.place) end
    if object.entity then return pilot.engage(object.entity) end
    local p = object.where()
    if p then pilot.engagePoint(p) end
end

---What an object's menu offers: rows of a label and what choosing it does.
---@param object FlightObject
---@param actions table `update`'s
---@return table[] { label, fn, off = why it can't be chosen now, or nil }
function FlightPointer:itemsFor(object, actions)
    local items = {}
    local entity, pilot = object.entity, actions.pilot
    if pilot then
        if self:fliesTo(object, pilot) then
            items[#items + 1] = { "Cancel autopilot", pilot.cancel }
        else
            items[#items + 1] = { entity and actions.isGate and actions.isGate(entity) and "Jump through it"
                or "Autopilot to it", function() self:flyTo(object, pilot) end }
        end
    end
    if entity and actions.dockable and actions.dockable(entity) then
        items[#items + 1] = { "Dock", actions.dock }
    end
    if object.target then
        local picked = PlayerAim:getPicked()
        if not (picked and picked.id == entity.id) then
            items[#items + 1] = { "Target", function() self:pick(object) end }
        end
    elseif self.selected and self.selected.key == object.key then
        items[#items + 1] = { "Deselect", function() self:select(nil) end }
    else
        items[#items + 1] = { "Select", function() self:select(object) end }
    end
    -- One of the player's own ships: to fly it, and its standing orders, those it can carry out and has not now.
    if entity and actions.flyRow then items[#items + 1] = actions.flyRow(entity) end
    for _, o in ipairs(entity and actions.ordersFor and actions.ordersFor(entity) or {}) do items[#items + 1] = o end
    return items
end

---The menu's box: x, y, w, h, row height and head height, in window pixels.
local function menuBox(menu, sw, sh)
    local k = sh / 1080
    local w, row, head = MENU.w * k, MENU.row * k, MENU.head * k
    local h = head + #menu.items * row + 6 * k
    local x = math.min(menu.x + 6 * k, sw - w - 8 * k)
    local y = math.min(menu.y + 6 * k, sh - h - 8 * k)
    return x, y, w, h, row, head
end

---The menu's row under `x`, `y`, or nil.
function FlightPointer:menuRowAt(x, y)
    local menu = self.menu
    if not menu then return nil end
    local mx, my, w, _, row, head = menuBox(menu, Window:width(), Window:height())
    if x < mx or x > mx + w or y < my + head then return nil end
    local i = math.floor((y - my - head) / row) + 1
    return menu.items[i] and i or nil
end

---The middle of the menu's row `i`, in window pixels, or nil.
---@param i integer
---@return number|nil x
---@return number|nil y
function FlightPointer:menuRowPlace(i)
    local menu = self.menu
    if not (menu and menu.items[i]) then return nil end
    local mx, my, w, _, row, head = menuBox(menu, Window:width(), Window:height())
    return mx + w / 2, my + head + (i - 0.5) * row
end

---Opens an object's menu at the pointer (none when it offers nothing).
---@param object FlightObject
---@param x number
---@param y number
---@param actions table `update`'s
function FlightPointer:openMenu(object, x, y, actions)
    local items = self:itemsFor(object, actions)
    self.menu = #items > 0 and { x = x, y = y, entity = object.entity, name = object.name, items = items } or nil
end

---A press of a pointer's button at `x`, `y`: "primary" (left click) or "secondary" (right click).
---@param player PlayerController
---@param button "primary"|"secondary"
---@param x number
---@param y number
---@param actions table `update`'s
function FlightPointer:press(player, button, x, y, actions)
    local ship = player:getShip()
    if button == "primary" then
        local row = self:menuRowAt(x, y)
        if row then
            if self.menu.items[row].off then return end
            local fn = self.menu.items[row][2]
            self.menu = nil
            fn()
            return
        end
        if self.menu then
            self.menu = nil
            return
        end
        local s = spotAt(self.spots, x, y)
        if s then
            local fn = actions[s.name]
            if fn then fn() end
            return
        end
        local object = FlightObjects.at(ship, x, y)
        if object then self:pick(object) end
        return
    end
    -- Secondary: an object's menu, or (over nothing, or a world that fills the view) back to steering.
    if self.menu and self:menuRowAt(x, y) then return end
    local object = FlightObjects.at(ship, x, y)
    if object and not fillsView(object) then
        self:openMenu(object, x, y, actions)
    else
        self:close(player)
    end
end

---The cursor steers again (`PlayerController:captureCursor`), the menu closed.
---@param player PlayerController
function FlightPointer:close(player)
    self.menu, self.hover, self.hoverSpot = nil, nil, nil
    player:captureCursor()
end

---The gamepad's right stick, beyond its dead zone.
local function stick()
    local function axis(binding)
        local pad = binding.deviceBindings and binding.deviceBindings.gamepad
        local v = pad and binding:readDeviceBindings(pad) or 0
        return math.abs(v) > STICK_DEAD and v or 0
    end
    return axis(ShipActions.Yaw), -axis(ShipActions.Pitch)
end

---Reads the player's pointing for the frame, in flight (not in a map, not docked): the toggle and
---the clicks, the gamepad's stick, what is under the pointer, and whether the selection still stands.
---@param player PlayerController
---@param actions table What the game does: `pilot` (`MapPilot`), `missions`, `assets`, `scan`
---(functions), `isGate(entity)`, `dockable(entity)`, `dock()`, `ordersFor(entity)`, `flyRow(entity)` (menu rows)
---@param dt number Real seconds
function FlightPointer:update(player, actions, dt)
    local free = player:isCursorFree()
    if self.selected and (PlayerAim:getPicked() or not self.selected.where()) then self.selected = nil end
    if free and (player.inputBlocked or not player:isPiloting() or not player:steersByCursor()) then
        self:close(player)
        return
    end
    GamepadCursorActions.Confirm:update(dt)
    if not free then
        self.menu, self.hover, self.hoverSpot = nil, nil, nil
        if ShipActions.FreeCursor:isPressed() then player:freeCursor() end
        return
    end
    -- The gamepad's stick moves the pointer (the system cursor with it).
    local x, y = self:position()
    local sx, sy = stick()
    if sx ~= 0 or sy ~= 0 then
        local step = STICK_SPEED * Window:height() * dt
        x = Math.Clamp(x + sx * step, 0, Window:width())
        y = Math.Clamp(y + sy * step, 0, Window:height())
        if self.forced then self:pointTo(x, y) else Window:setCursorPosition(Vec2f(x, y)) end
    end
    self.hoverSpot = spotAt(self.spots, x, y)
    self.hover = not self.hoverSpot and not self:menuRowAt(x, y) and FlightObjects.at(player:getShip(), x, y) or nil
    if Input:isPressed(Button.MouseLeft) or GamepadCursorActions.Confirm:isPressed() then
        self:press(player, "primary", x, y, actions)
    elseif ShipActions.FreeCursor:isPressed() then
        self:press(player, "secondary", x, y, actions)
    end
end

local function nameIn(named, object)
    if object and object.entity then named[object.entity.id] = true end
end

---The entities whose names `draw` shows: the one under the pointer, the selected one and the menu's. The HUD's
---marks leave their own words at these out, so a name shows once.
---@param player PlayerController
---@return table<integer, boolean> named by entity id
function FlightPointer:named(player)
    local free, named = player:isCursorFree(), {}
    nameIn(named, self.selected)
    if free then nameIn(named, self.menu or self.hover) end
    return named
end

-- Drawing --------------------------------------------------------------------------------------------

local function line(x0, y0, x1, y1, alpha, width)
    DrawEx.SimpleLine(x0, y0, x1, y1, MapStyle.color(SHADOW, 0.35 * alpha), width + 2)
    DrawEx.SimpleLine(x0, y0, x1, y1, MapStyle.color(WHITE, alpha), width)
end

---An object's name and distance, its top left at `x`, `y`, kept within a `w` x `h` window.
local function drawName(object, x, y, k, w, h, alpha)
    x, y = Math.Clamp(x, 8 * k, w - 200 * k), Math.Clamp(y, 8 * k, h - 40 * k)
    MapStyle.text(object.name:upper(), 11, x, y, 260 * k, 14 * k, WHITE, 0.9 * alpha, MapStyle.Font.Semibold)
    MapStyle.text(ScaleConfig:formatDistance(object.distance), 10, x, y + 14 * k, 260 * k, 14 * k, WHITE, 0.6 * alpha,
        MapStyle.Font.Number)
end

---The bracket round an object: four thin corners, its name and distance by them, within a `w` x `h` window.
---@param object FlightObject
---@param k number
---@param w number
---@param h number
---@param alpha number
local function drawBracket(object, k, w, h, alpha)
    local half, arm = math.max(object.half, BRACKET.min * k), BRACKET.arm * k
    for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local cx, cy = object.x + c[1] * half, object.y + c[2] * half
        line(cx, cy, cx, cy - c[2] * arm, 0.85 * alpha, 1)
        line(cx, cy, cx - c[1] * arm, cy, 0.85 * alpha, 1)
    end
    -- A signal's own mark has its name.
    if object.kind ~= "signal" then drawName(object, object.x + half + 6 * k, object.y - half, k, w, h, alpha) end
end

---The pointer: a small cross with a gap and a dot.
local function drawPointer(x, y, k)
    local g, a = POINTER.gap * k, (POINTER.gap + POINTER.arm) * k
    line(x - a, y, x - g, y, 0.95, 1)
    line(x + g, y, x + a, y, 0.95, 1)
    line(x, y - a, x, y - g, 0.95, 1)
    line(x, y + g, x, y + a, 0.95, 1)
    DrawEx.SimpleRect(x - POINTER.dot * k * 0.5, y - POINTER.dot * k * 0.5, POINTER.dot * k, POINTER.dot * k,
        MapStyle.color(WHITE, 1))
end

---Ends the frame's HUD (call once a frame, after the panels' `spot`s): its spots become the ones
---clicks are on, and while `shown` and the cursor is free, draws its look on a `w` x `h` window over
---the HUD: the edge's frame, the panel and the object under the pointer, the menu and the pointer. The
---selected object's bracket shows whether or not it is free.
---@param player PlayerController
---@param w number
---@param h number
---@param shown boolean
function FlightPointer:draw(player, w, h, shown)
    local done = self.spots
    for i = #done, 1, -1 do done[i] = nil end
    self.spots, self.drawing = self.drawing, done
    if not (shown and player) then return end
    local k, free = h / 1080, player:isCursorFree()
    local selected, hover = self.selected, free and not self.menu and self.hover or nil
    if not (free or selected) then return end
    MapStyle.setWindow(w, h)
    if selected and not (hover and hover.key == selected.key) and FlightObjects.onScreen(selected) then
        -- One that fills the view has no bracket: its name stands by the view's middle.
        if fillsView(selected) then
            drawName(selected, w / 2 + 18 * k, h / 2 + 18 * k, k, w, h, SELECTED_ALPHA)
        else
            drawBracket(selected, k, w, h, SELECTED_ALPHA)
        end
    end
    if not free then return end
    -- The frame: a faint line round the screen, inset a little.
    local i = FRAME_INSET * k
    local frame = MapStyle.color(WHITE, 0.18)
    DrawEx.SimpleLine(i, i, w - i, i, frame, 1)
    DrawEx.SimpleLine(w - i, i, w - i, h - i, frame, 1)
    DrawEx.SimpleLine(w - i, h - i, i, h - i, frame, 1)
    DrawEx.SimpleLine(i, h - i, i, i, frame, 1)
    local s = self.hoverSpot
    if s then DrawEx.SimpleBorder(1, s.x - 2, s.y - 2, s.w + 4, s.h + 4, MapStyle.color(WHITE, 0.55)) end
    if hover and fillsView(hover) then
        local x, y = self:position()
        drawName(hover, x + 18 * k, y - 6 * k, k, w, h, 1)
    elseif hover then
        drawBracket(hover, k, w, h, 1)
    end
    local menu = self.menu
    if menu then
        local C, F = MapStyle.Color, MapStyle.Font
        local mx, my, mw, mh, row, head = menuBox(menu, w, h)
        MapStyle.panel(mx, my, mw, mh)
        MapStyle.text(menu.name:upper(), 11, mx + 12 * k, my, mw - 24 * k, head, C.Ink3, 1, F.Semibold)
        local px, py = self:position()
        local over = self:menuRowAt(px, py)
        for r, item in ipairs(menu.items) do
            local ry = my + head + (r - 1) * row
            local lit = r == over and not item.off
            if lit then DrawEx.SimpleRect(mx + 1, ry, mw - 2, row, MapStyle.color(C.Raise)) end
            MapStyle.text(item[1], 13, mx + 12 * k, ry, mw - 24 * k, row, item.off and C.Ink3 or lit and C.Cyan or C.Ink,
                1, F.Medium)
            if item.off then
                MapStyle.text(item.off, 11, mx + 12 * k, ry, mw - 24 * k, row, C.Ink3, 1, F.Regular, 1)
            end
        end
    end
    local px, py = self:position()
    drawPointer(px, py, k)
end

return FlightPointer()
