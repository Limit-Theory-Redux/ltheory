local ShipActions = require("Input.ActionBindings.ShipActions")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")

-- Design: doc/script/player.md ("The fleet": groups)

---The fleet's group keys, the classic way: a digit picks group 0-9 (`PlayerFleet:selectGroup`), the
---same digit again within `DOUBLE_TAP_S` picks every one of the player's ships in the system, and
---Ctrl+digit makes the ships picked now that group (`PlayerFleet:assignGroup`; with none picked it
---empties the group). Read in flight (`LimitTheoryRedux`) and on the map's Command tab (`MapInput`).
local FleetGroupKeys = {
    DOUBLE_TAP_S = 0.35,
    clock = 0,
    lastGroup = nil, ---@type integer|nil
    lastAt = -math.huge,
}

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
        if count == 0 then notice("Group %d emptied", n) else notice("Group %d: %s", n, ships(count)) end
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
    if #picked == 0 then notice("Group %d is empty (Ctrl+%d makes it the picked ships)", n, n)
    else notice("Group %d picked: %s", n, ships(#picked)) end
    return { kind = "pick", group = n, ships = picked }
end

---Reads the group keys for this frame: call it once a frame wherever the game reads input, with `act`
---false where the digits mean something else now (the keys still follow, so a key held over that is
---not pressed again). What a key did, or nil.
---@param dt number Real seconds
---@param act boolean|nil false: only follow the keys
---@return { kind: string, group: integer, ships: Entity[] }|nil
function FleetGroupKeys:update(dt, act)
    self.clock = self.clock + (dt or 0)
    local done
    for n = 0, 9 do
        local binding = self.BINDINGS[n]
        binding:update(dt)
        if act ~= false and not done and binding:isPressed() then done = self:press(n, self.ctrlDown()) end
    end
    return done
end

return FleetGroupKeys
