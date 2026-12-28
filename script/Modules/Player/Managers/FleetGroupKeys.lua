local ShipActions = require("Input.ActionBindings.ShipActions")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")

-- Design: doc/script/player.md ("The fleet": groups)

---The fleet's group keys, the classic way: a digit picks group 0-9 (`PlayerFleet:selectGroup`), the
---same digit again within `DOUBLE_TAP_S` picks every one of the player's ships in the system, and
---Ctrl+digit makes the ships picked now that group (`PlayerFleet:assignGroup`; with none picked it
---empties the group). Read in flight (`LimitTheoryRedux`) and on the map's Command tab (`MapInput`).
---
---In flight, holding the digit `HOLD_S` opens the order wheel (`FleetOrderWheel`) for the ships it
---picked: the mouse steers it, and letting go of the digit gives the order it points at to those ships
---only (`PlayerFleet:command`). For the admiral of a realm's fleet the digit of an empty group opens the fleet's
---wheel instead (`PlayerCommission:fleetSlots`). A tap only picks. The gamepad's wheel button (`SquadScramble`)
---opens it for the ships picked now, the right stick points; `SquadAttackTarget` sends them at the player's target.
local FleetGroupKeys = {
    DOUBLE_TAP_S = 0.35,
    HOLD_S = 0.25,
    clock = 0,
    lastGroup = nil, ---@type integer|nil
    lastAt = -math.huge,
    -- The key held toward the wheel: a group's number, or "pad" for the gamepad's button; and how long.
    holding = nil, ---@type integer|string|nil
    heldFor = 0,
    -- What the open wheel orders: a group, "all", "picked", or "fleet" for the fleet the player leads.
    wheelGroup = nil, ---@type integer|string|nil
    wheel = nil, ---@type table|nil the order wheel (FleetOrderWheel), set by the flight view
    -- Whether each key was down last time `update` read it, by binding: a press is a key going down
    -- here, whoever else updates the binding in between.
    wasDown = {},
}

---Whether `binding` went down since the last `update` read it (it is read here, once a call).
---@param binding ActionBinding
---@return boolean
function FleetGroupKeys:pressed(binding)
    local down = binding:isDown()
    local was = self.wasDown[binding]
    self.wasDown[binding] = down
    return down and not was
end

-- The binding of each group, by its number.
FleetGroupKeys.BINDINGS = {}
for n = 0, 9 do FleetGroupKeys.BINDINGS[n] = ShipActions["FleetGroup" .. n] end

---@param format string
local function notice(format, ...)
    require("UI.HmGui.Views.Gameplay.InGame"):noticef(format, ...)
end

local function ships(n)
    return n == 1 and "1 ship" or string.format("%d ships", n)
end

---What group `n` is called: "Group 2", with its wing's name when it has one (`PlayerWings`).
---@param n integer
---@return string
local function groupName(n)
    local name = require("Modules.Player.Managers.PlayerWings"):ownName(n)
    return name and string.format("Group %d, %s", n, name) or string.format("Group %d", n)
end

---Whether a Ctrl key is held.
---@return boolean
function FleetGroupKeys.ctrlDown()
    return Input:isKeyboardCtrlDown()
end

---What a group key does: with `ctrl` the picked ships become group `n`; else group `n` is picked, or
---every own ship when the same key came within `DOUBLE_TAP_S`. Tells the player what it did.
---@param n integer 0 to 9
---@param ctrl boolean
---@return { kind: string, group: integer, ships: Entity[] }
function FleetGroupKeys:press(n, ctrl)
    if ctrl then
        local picked = PlayerFleet:selected()
        local count = PlayerFleet:assignGroup(n, picked)
        if count > 0 then PlayerFleet.selection.group = n end
        self.lastGroup = nil
        if count == 0 then notice("%s emptied", groupName(n)) else notice("%s: %s", groupName(n), ships(count)) end
        return { kind = "assign", group = n, ships = PlayerFleet:group(n) }
    end
    local again = self.lastGroup == n and self.clock - self.lastAt <= self.DOUBLE_TAP_S
    self.lastGroup, self.lastAt = n, self.clock
    if again then
        self.lastGroup = nil
        local all = PlayerFleet:selectAll()
        notice("All ships: %s", ships(#all))
        return { kind = "all", group = n, ships = all }
    end
    local picked = PlayerFleet:selectGroup(n)
    if #picked == 0 then notice("%s is empty (Ctrl+%d makes it the picked ships)", groupName(n), n)
    else notice("%s picked: %s", groupName(n), ships(#picked)) end
    return { kind = "pick", group = n, ships = picked }
end

---The order wheel the digits open (the flight view's `FleetOrderWheel`).
---@param wheel table
function FleetGroupKeys:setWheel(wheel)
    self.wheel = wheel
end

---Closes the wheel with no order and forgets the held key (the view went away, the map opened).
function FleetGroupKeys:cancelWheel()
    if self.wheel then self.wheel:cancel() end
    self.holding, self.heldFor, self.wheelGroup, self.tried = nil, 0, nil, false
end

---What the open wheel's ships are called in the answer: "Group 2", "All ships", or nothing.
---@return string|nil
local function wheelLabel(group)
    if type(group) == "number" then return groupName(group) end
    if group == "all" then return "All ships" end
    return nil
end

---Opens the order wheel for the ships picked now (`group`: what they are), if there are any; else the wheel of the
---fleet the player leads, if they lead one.
---@param group integer|string
---@return boolean opened
function FleetGroupKeys:openWheel(group)
    local wheel = self.wheel
    local ships = PlayerFleet:selected()
    if not wheel then return false end
    if #ships == 0 then
        local name, count, slots = require("Modules.Player.Managers.PlayerCommission"):fleetSlots()
        if not name then return false end
        self.wheelGroup = "fleet"
        wheel:open(name, count, slots)
        return true
    end
    self.wheelGroup = group
    wheel:open(wheelLabel(group) or "Picked ships", #ships, PlayerFleet:orderSlots(ships))
    return true
end

---Lets go of the wheel: the order it points at goes to the ships picked when it opened (still picked:
---a pick can't change while the key is held). What the order did, or nil.
---@return { kind: string, group: integer|string, ships: Entity[], result: table }|nil
function FleetGroupKeys:letGoWheel()
    local wheel, group = self.wheel, self.wheelGroup
    self.wheelGroup = nil
    if not wheel or not wheel.isOpen then return nil end
    local kind, slot = wheel:letGo()
    if not kind then
        if slot and slot.hint then notice("%s: %s", slot.name, slot.hint) end
        return nil
    end
    if group == "fleet" then
        local taken = require("Modules.Player.Managers.PlayerCommission"):directFleet(kind)
        return { kind = kind, group = group, ships = {}, result = { taken = taken } }
    end
    local ships = PlayerFleet:selected()
    local result = PlayerFleet:command(ships, kind, nil, wheelLabel(group))
    return { kind = kind, group = group, ships = ships, result = result }
end

---The mouse's movement this frame in 1080p pixels (the wheel's units).
---@return number dx, number dy
local function mouseDelta()
    local delta = Input:mouse():delta()
    local s = Window:height() / 1080
    return delta.x / s, delta.y / s
end

---Reads the group keys for this frame: call it once a frame wherever the game reads input, with `act`
---false where the digits mean something else now (the keys still follow, so a key held over that is
---not pressed again). `wheel` true where a held digit may open the order wheel (in flight). `dx`, `dy`
---the mouse's movement for the wheel (1080p pixels; read from the mouse when nil). What a key did
---(a pick, or the order the wheel gave), or nil.
---@param dt number Real seconds
---@param act boolean|nil false: only follow the keys
---@param wheel boolean|nil true: a held digit opens the order wheel
---@param dx number|nil
---@param dy number|nil
---@return table|nil
function FleetGroupKeys:update(dt, act, wheel, dx, dy)
    self.clock = self.clock + (dt or 0)
    local done
    for n = 0, 9 do
        local binding = self.BINDINGS[n]
        binding:update(dt)
        if self:pressed(binding) and act ~= false and not done then
            local ctrl = self.ctrlDown()
            done = self:press(n, ctrl)
            if not ctrl and wheel and not self.holding then
                self.holding, self.heldFor, self.tried = n, 0, false
                if done.kind == "all" then self.wheelGroupNext = "all" else self.wheelGroupNext = n end
            end
        end
    end
    local pad, attack = ShipActions.SquadScramble, ShipActions.SquadAttackTarget
    pad:update(dt)
    attack:update(dt)
    local padPressed, attackPressed = self:pressed(pad), self:pressed(attack)
    if act ~= false and wheel and attackPressed and not done then
        local ships = PlayerFleet:selected()
        if #ships == 0 then notice("No ships picked (a digit picks a group)")
        else done = { kind = "attack", ships = ships, result = PlayerFleet:command(ships, "attack") } end
    end
    if act ~= false and wheel and not self.holding and padPressed then
        self.holding, self.heldFor, self.wheelGroupNext = "pad", 0, "picked"
        if self.wheel and not self:openWheel("picked") then notice("No ships picked (a digit picks a group)") end
    end
    if not self.holding then return done end
    if act == false or not wheel then
        self:cancelWheel()
        return done
    end
    local key = self.holding == "pad" and pad or self.BINDINGS[self.holding]
    local open = self.wheel and self.wheel.isOpen
    if key:isDown() then
        self.heldFor = self.heldFor + (dt or 0)
        if not open and not self.tried and self.holding ~= "pad" and self.heldFor >= self.HOLD_S then
            self.tried = true -- a key that opened no wheel isn't tried again until the next press
            open = self:openWheel(self.wheelGroupNext)
        end
        if open then
            if self.holding == "pad" then
                local GamepadCursorActions = require("Input.ActionBindings.GamepadCursorActions")
                GamepadCursorActions.MoveX:update(dt)
                GamepadCursorActions.MoveY:update(dt)
                self.wheel:point(GamepadCursorActions.MoveX:get(), GamepadCursorActions.MoveY:get())
            else
                if not dx then dx, dy = mouseDelta() end
                self.wheel:steer(dx, dy or 0)
            end
        end
        return done
    end
    -- Let go: the wheel's order, if it opened; a tap only picked.
    self.holding, self.heldFor = nil, 0
    if open then done = self:letGoWheel() or done end
    return done
end

return FleetGroupKeys
