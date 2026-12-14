local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local PhysicsComponents = require("Modules.Physics.Components")
local CoreComponents = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ShipActions = require("Input.ActionBindings.ShipActions")
local GamepadCursorActions = require("Input.ActionBindings.GamepadCursorActions")
local PlayerAim = require("Modules.Player.Managers.PlayerAim")
local MapStyle = require("Modules.Map.MapStyle")
local DrawEx = require("UI.DrawEx")

---The cursor in flight, free of the steering (`PlayerController:freeCursor`): right click (the
---gamepad's Select) frees it where the aim marker was; the ship holds its heading and the trigger
---rests. Then:
---- **Pointing**: the ship or station under the pointer gets a thin bracket and its name.
---- **Left click** (the gamepad's South): on a HUD panel that takes clicks (`spot`: the mission
---  tracker, the assets, the exploration strip) it does what the panel's key does; on a ship or
---  station it targets it (`PlayerAim:pick`), its details on the target panel.
---- **Right click**: on a ship or station, its menu (autopilot to it, dock, an own ship's orders);
---  elsewhere the cursor steers again, from the screen's middle, the ship not turning.
---- **Esc** steers again too (`close`). The gamepad's right stick moves the pointer.
---While it is free, a faint frame round the screen's edge says so, and the HUD draws its own pointer.
---@class FlightPointer
---@overload fun(self: FlightPointer): FlightPointer class internal
---@overload fun(): FlightPointer class external
local FlightPointer = Class("FlightPointer", function(self)
    self:clear()
end)

-- How near the pointer a thing is taken as under it, at the least (window pixels at 1080p): a far ship
-- is a speck.
local PICK_PX = 18
-- How fast the gamepad's right stick moves the pointer: screen heights a second, at full tilt.
local STICK_SPEED = 0.9
local STICK_DEAD = 0.15
-- The look, in 1080p pixels: the pointer's arms and dot, the bracket's least half and arms, the
-- frame's inset, and the menu's rows.
local POINTER = { arm = 7, gap = 3, dot = 1.5 }
local BRACKET = { min = 16, arm = 7 }
local FRAME_INSET = 6
local MENU = { w = 230, row = 26, head = 28 }

local WHITE = { 1, 1, 1 }
local SHADOW = { 0, 0, 0 }

function FlightPointer:clear()
    -- The HUD panels that take clicks: drawn this frame (`spot`), and the last frame's, which this
    -- frame's clicks are on (`draw` turns one into the other).
    self.drawing, self.spots = self.drawing or {}, self.spots or {}
    ---@type table|nil { entity, x, y, half, name } the ship or station under the pointer
    self.hover = nil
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

local function bodyOf(entity)
    local rb = entity and entity:isValid() and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

local function nameOf(entity)
    local name = entity:get(CoreComponents.Name)
    return name and name:getName() or "Contact"
end

---Window pixels an angle off the view's axis spans, near the middle of the screen.
local function pixelsOf(angle)
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    return math.tan(angle) / tanHalf * Window:height() * 0.5
end

local projector = {}

---The ship or station under the pointer at `x`, `y`: of those whose disc on screen (at least
---`PICK_PX` across) holds it, the nearest the pointer, the nearer one on a tie. Nil over nothing.
---@param ship Entity the player's (never picked)
---@param x number
---@param y number
---@return table|nil { entity, x, y, half, name }
function FlightPointer:thingAt(ship, x, y)
    local eye = CameraManager:getEye()
    if not eye then return nil end
    ScreenProjection.active(projector)
    local range = ScaleConfig:toGameUnits(Config.game.playerAim.pickRangeM, "starSystem")
    local least = PICK_PX * Window:height() / 1080
    local best, bestD
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        if entity.id ~= ship.id and targetable:isEnabled() then
            local body = bodyOf(entity)
            local p = body and body:getPos()
            local distance = p and eye:distance(p)
            if distance and distance <= range and distance > 0 then
                local sx, sy = ScreenProjection.toScreen(projector, p)
                if sx then
                    local half = math.max(least, pixelsOf(math.atan(body:getBoundingRadius() / distance)))
                    local d = math.sqrt((sx - x) ^ 2 + (sy - y) ^ 2)
                    if d <= half and (not best or d / half < bestD or (d / half == bestD and distance < best.distance)) then
                        best = { entity = entity, x = sx, y = sy, half = half, name = nameOf(entity), distance = distance }
                        bestD = d / half
                    end
                end
            end
        end
    end
    return best
end

---The spot under `x`, `y` (the last frame's), the one drawn last when they overlap.
local function spotAt(spots, x, y)
    for i = #spots, 1, -1 do
        local s = spots[i]
        if x >= s.x and x <= s.x + s.w and y >= s.y and y <= s.y + s.h then return s end
    end
    return nil
end

---What a thing's menu offers: rows of a label and what choosing it does.
---@param entity Entity
---@param actions table `update`'s
---@return table[] { label, fn }
function FlightPointer:itemsFor(entity, actions)
    local items = {}
    local pilot = actions.pilot
    if pilot then
        local going = pilot.active() and pilot.target()
        if going and going.id == entity.id then
            items[#items + 1] = { "Cancel autopilot", pilot.cancel }
        else
            items[#items + 1] = { actions.isGate and actions.isGate(entity) and "Jump through it" or "Autopilot to it",
                function() pilot.engage(entity) end }
        end
    end
    if actions.dockable and actions.dockable(entity) then
        items[#items + 1] = { "Dock", actions.dock }
    end
    if PlayerAim:getPicked() ~= entity then
        items[#items + 1] = { "Target", function() PlayerAim:pick(entity) end }
    end
    -- One of the player's own ships: its standing orders, those it can carry out and has not now.
    for _, o in ipairs(actions.ordersFor and actions.ordersFor(entity) or {}) do items[#items + 1] = o end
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

---Opens `thing`'s menu at the pointer (none when it offers nothing).
function FlightPointer:openMenu(thing, x, y, actions)
    local items = self:itemsFor(thing.entity, actions)
    self.menu = #items > 0 and { x = x, y = y, entity = thing.entity, name = thing.name, items = items } or nil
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
        local thing = self:thingAt(ship, x, y)
        if thing then PlayerAim:pick(thing.entity) end
        return
    end
    -- Secondary: a thing's menu, or (over nothing, or the menu) back to steering.
    if self.menu and self:menuRowAt(x, y) then return end
    local thing = self:thingAt(ship, x, y)
    if thing then
        self:openMenu(thing, x, y, actions)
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
---the clicks, the gamepad's stick, what is under the pointer.
---@param player PlayerController
---@param actions table What the game does: `pilot` (`MapPilot`), `missions`, `assets`, `scan`
---(functions), `isGate(entity)`, `dockable(entity)`, `dock()`, `ordersFor(entity)` (menu rows)
---@param dt number Real seconds
function FlightPointer:update(player, actions, dt)
    local free = player:isCursorFree()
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
    self.hover = not self.hoverSpot and not self:menuRowAt(x, y) and self:thingAt(player:getShip(), x, y) or nil
    if Input:isPressed(Button.MouseLeft) or GamepadCursorActions.Confirm:isPressed() then
        self:press(player, "primary", x, y, actions)
    elseif ShipActions.FreeCursor:isPressed() then
        self:press(player, "secondary", x, y, actions)
    end
end

-- Drawing --------------------------------------------------------------------------------------------

local function line(x0, y0, x1, y1, alpha, width)
    DrawEx.SimpleLine(x0, y0, x1, y1, MapStyle.color(SHADOW, 0.35 * alpha), width + 2)
    DrawEx.SimpleLine(x0, y0, x1, y1, MapStyle.color(WHITE, alpha), width)
end

---The bracket round a thing under the pointer: four thin corners, its name and distance by them.
local function drawBracket(thing, k)
    local half, arm = math.max(thing.half, BRACKET.min * k), BRACKET.arm * k
    for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
        local cx, cy = thing.x + c[1] * half, thing.y + c[2] * half
        line(cx, cy, cx, cy - c[2] * arm, 0.85, 1)
        line(cx, cy, cx - c[1] * arm, cy, 0.85, 1)
    end
    local tx, ty = thing.x + half + 6 * k, thing.y - half
    MapStyle.text(thing.name:upper(), 11, tx, ty, 260 * k, 14 * k, WHITE, 0.9, MapStyle.Font.Semibold)
    MapStyle.text(ScaleConfig:formatDistance(thing.distance), 10, tx, ty + 14 * k, 260 * k, 14 * k, WHITE, 0.6,
        MapStyle.Font.Number)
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
---the HUD: the edge's frame, the panel and the thing under the pointer, the menu and the pointer.
---@param player PlayerController
---@param w number
---@param h number
---@param shown boolean
function FlightPointer:draw(player, w, h, shown)
    local done = self.spots
    for i = #done, 1, -1 do done[i] = nil end
    self.spots, self.drawing = self.drawing, done
    if not (shown and player and player:isCursorFree()) then return end
    local k = h / 1080
    MapStyle.setWindow(w, h)
    -- The frame: a faint line round the screen, inset a little.
    local i = FRAME_INSET * k
    local frame = MapStyle.color(WHITE, 0.18)
    DrawEx.SimpleLine(i, i, w - i, i, frame, 1)
    DrawEx.SimpleLine(w - i, i, w - i, h - i, frame, 1)
    DrawEx.SimpleLine(w - i, h - i, i, h - i, frame, 1)
    DrawEx.SimpleLine(i, h - i, i, i, frame, 1)
    local s = self.hoverSpot
    if s then DrawEx.SimpleBorder(1, s.x - 2, s.y - 2, s.w + 4, s.h + 4, MapStyle.color(WHITE, 0.55)) end
    if self.hover and not self.menu then drawBracket(self.hover, k) end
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
            if r == over then DrawEx.SimpleRect(mx + 1, ry, mw - 2, row, MapStyle.color(C.Raise)) end
            MapStyle.text(item[1], 13, mx + 12 * k, ry, mw - 24 * k, row, r == over and C.Cyan or C.Ink, 1, F.Medium)
        end
    end
    local px, py = self:position()
    drawPointer(px, py, k)
end

return FlightPointer()
