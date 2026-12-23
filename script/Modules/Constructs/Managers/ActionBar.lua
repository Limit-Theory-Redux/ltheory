--- The action bar: the number keys 1..`slots` (Config.game.actionBar), each
--- holding one thing the ship can do on command -- an active fitting in a
--- module ("m:<slot>"), auxiliary ("a:<slot>") or keystone ("k:<slot>") slot,
--- the hull itself ("h:1"),
--- or a tool on a weapon mount ("w:<mountId>"), such as the mining laser.
---
--- Each ship keeps its own bar (`ship.actionBar`, slot -> ref, on the
--- PlayerFleet record), because a fit belongs to its ship. The player
--- arranges it by dragging one slot onto another (`move`); what is newly
--- fitted goes into the first free slot (`sync`), and what is no longer
--- fitted leaves it.
---@class (exact) ActionBar
---@field slots fun(): integer
---@field mountRef fun(mountId: string): string
---@field refs fun(loadout: LoadoutComponent): string[]
---@field fitting fun(loadout: LoadoutComponent, ref: string): FittingDefinition|nil
---@field parse fun(ref: string): string|nil, integer|string|nil
---@field of fun(ship: PlayerShip): table<integer, string>
---@field sync fun(ship: PlayerShip, refs: string[]): boolean
---@field move fun(ship: PlayerShip, from: integer, to: integer): boolean
---@field slotOf fun(ship: PlayerShip, ref: string): integer|nil
local ActionBar = {}

---@return integer
function ActionBar.slots()
    return (Config.game.actionBar and Config.game.actionBar.slots) or 8
end

--- A mount's ref.
---@param mountId string
---@return string
function ActionBar.mountRef(mountId)
    return "w:" .. tostring(mountId)
end

local BYTE_COLON = string.byte(":")
local BYTE_W = string.byte("w")
local BYTE_0 = string.byte("0")
local BYTE_9 = string.byte("9")
--- The slots an active fitting can sit in, by the ref's first letter
---@type table<integer, string>
local SLOT_KIND = {
    [string.byte("m")] = "module",
    [string.byte("a")] = "auxiliary",
    [string.byte("k")] = "keystone",
    [string.byte("h")] = "hull",
}

--- What a ref points at: "module", "auxiliary", "keystone" or "hull" and the slot, or
--- "mount" and the mountId.
---@param ref string
---@return string|nil kind, integer|string|nil where
function ActionBar.parse(ref)
    if type(ref) ~= "string" then return nil end
    local len = #ref
    if len < 3 or string.byte(ref, 2) ~= BYTE_COLON then return nil end
    local prefix = string.byte(ref, 1)
    local slotKind = SLOT_KIND[prefix]
    if slotKind then
        if len == 3 then
            local digit = string.byte(ref, 3)
            if digit >= BYTE_0 and digit <= BYTE_9 then
                return slotKind, digit - BYTE_0
            end
        end
        local n = tonumber(string.sub(ref, 3))
        return slotKind, n and math.floor(n) or nil
    end
    if prefix == BYTE_W then
        return "mount", string.sub(ref, 3)
    end
    return nil
end

--- What a ref points at, or nil when nothing is fitted there.
---@param loadout LoadoutComponent
---@param ref string
---@return FittingDefinition|nil
function ActionBar.fitting(loadout, ref)
    local kind, where = ActionBar.parse(ref)
    if kind == "mount" and type(where) == "string" then return loadout:getWeapon(where) end
    if type(where) ~= "number" then return nil end
    if kind == "module" then return loadout:getModule(where) end
    if kind == "auxiliary" then return loadout:getAuxiliary(where) end
    if kind == "keystone" then return loadout:getKeystone(where) end
    if kind == "hull" then return loadout.trait end
    return nil
end

--- What a fit can do on command, in bar order: tools on mounts, then active
--- modules, auxiliaries and keystones by slot.
---@param loadout LoadoutComponent
---@return string[] refs
function ActionBar.refs(loadout)
    ---@type string[]
    local refs = {}
    ---@type string[]
    local mounts = {}
    for id in pairs(loadout.weapons or {}) do mounts[#mounts + 1] = id end
    table.sort(mounts)
    for _, id in ipairs(mounts) do
        local def = loadout:getWeapon(id)
        if def and def.tool then refs[#refs + 1] = ActionBar.mountRef(id) end
    end
    ---@param prefix string
    ---@param slots integer
    local function addActive(prefix, slots)
        for slot = 1, slots do
            local ref = prefix .. ":" .. slot
            local def = ActionBar.fitting(loadout, ref)
            if def and def:isActive() then refs[#refs + 1] = ref end
        end
    end
    addActive("m", loadout:getModuleSlots())
    addActive("a", loadout:getAuxiliarySlots())
    addActive("k", loadout:getKeystoneSlots())
    addActive("h", 1)
    return refs
end

--- The ship's bar, made on first use.
---@param ship PlayerShip
---@return table<integer, string>
function ActionBar.of(ship)
    ship.actionBar = ship.actionBar or {}
    return ship.actionBar
end

--- Bring the bar in line with what the ship can do: refs no longer there
--- leave their slots; new ones take the first free slot, in the order given.
--- Everything else stays where the player put it.
---@param ship PlayerShip
---@param refs string[] what the ship can do now, in a sensible order
---@return boolean changed
function ActionBar.sync(ship, refs)
    local bar = ActionBar.of(ship)
    ---@type table<string, boolean>
    local present = {}
    ---@type table<string, boolean>
    local onBar = {}
    for _, ref in ipairs(refs) do present[ref] = true end
    local changed = false
    for slot, ref in pairs(bar) do
        if not present[ref] or slot > ActionBar.slots() then
            bar[slot] = nil
            changed = true
        else
            onBar[ref] = true
        end
    end
    for _, ref in ipairs(refs) do
        if not onBar[ref] then
            for slot = 1, ActionBar.slots() do
                if bar[slot] == nil then
                    bar[slot] = ref
                    onBar[ref] = true
                    changed = true
                    break
                end
            end
        end
    end
    return changed
end

--- Drag slot `from` onto slot `to`: they swap (onto an empty slot, it moves).
---@param ship PlayerShip
---@param from integer
---@param to integer
---@return boolean moved
function ActionBar.move(ship, from, to)
    local bar = ActionBar.of(ship)
    local n = ActionBar.slots()
    if from == to or from < 1 or to < 1 or from > n or to > n or bar[from] == nil then return false end
    bar[from], bar[to] = bar[to], bar[from]
    return true
end

--- The slot a ref is in, or nil.
---@param ship PlayerShip
---@param ref string
---@return integer|nil
function ActionBar.slotOf(ship, ref)
    for slot, r in pairs(ActionBar.of(ship)) do
        if r == ref then return slot end
    end
    return nil
end

return ActionBar
