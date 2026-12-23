--- What can be done with an item, for its right-click menu (ContextMenu):
--- the same list wherever it is clicked, varied by where it is.
---
---   "storage"  in the station's storage: salvage, move to the ship, sell
---   "hold"     in the ship's hold: salvage, move to storage, sell (docked);
---              jettison (in space)
---   "link"     an [Item] name: on the market only
---
--- Each acts on the menu's quantity (all of it, unless another is typed).
local ContextMenu = require("UI.HmGui.Views.Gameplay.ContextMenu")
local ItemSalvage = require("Modules.Economy.Managers.ItemSalvage")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
local LootSystem = require("Modules.Economy.Systems.LootSystem")
local PhysicsComponents = require("Modules.Physics.Components")
local Sfx = require("Shared.Audio.Sfx")

---@class (exact) ItemActions
---@field list fun(item: ItemDefinition, where: "storage"|"hold"|"link"): ContextMenuAction[]
---@field open fun(item: ItemDefinition, where: "storage"|"hold"|"link", units?: integer|nil)
local ItemActions = {}

---@return Entity|nil station, string|nil key
local function dockedAt()
    local dock = Meridian and Meridian.docked
    if not dock then return nil, nil end
    local station = dock.entity
    if not (station and station:isValid() and dock.key) then return nil, nil end
    return station, dock.key
end

--- Put what is in the hold into space behind the ship, in a canister.
---@param item ItemDefinition
---@param units integer
local function jettison(item, units)
    local game = Meridian
    if not (game and not game.docked and not game.jump and game.playerShip and game.playerShip:isValid()) then
        if game then game:notify("Undock to jettison cargo into space.", { 1.0, 0.72, 0.32 }) end
        return
    end
    local rbCmp = game.playerShip:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    local pos = body and body:getPos()
    if not (body and pos) then return end
    local removed = PlayerCargo:remove(item.id, units)
    if removed <= 0 then return end
    -- Behind and below the ship, with a delay before it is drawn back in
    local drop = { x = pos.x, y = pos.y - 0.08, z = pos.z }
    local rot = body:getRot()
    if rot then
        local fwd, up = rot:getForward(), rot:getUp()
        drop.x = pos.x - fwd.x * 0.08 - up.x * 0.03
        drop.y = pos.y - fwd.y * 0.08 - up.y * 0.03
        drop.z = pos.z - fwd.z * 0.08 - up.z * 0.03
    end
    LootSystem:attach(game.world, game)
    LootSystem:drop(drop, { { id = item.id, units = removed } }, false, 6.0)
    Sfx.play("ui_click", 0.6)
    game:notify("Jettisoned: " .. (removed > 1 and string.format("%s ×%d", item.displayName, removed)
        or item.displayName), { 0.85, 0.78, 0.45 })
end

--- Break `units` down for parts; what does not fit in `store` goes to `overflow`.
---@param store StockComponent
---@param overflow StockComponent|nil
---@param item ItemDefinition
---@param units integer
local function salvage(store, overflow, item, units)
    local parts = ItemSalvage.salvage(store, item, units, overflow)
    if not parts then return end
    Sfx.play("ui_click", 0.6)
    Meridian:notify(string.format("Salvaged %s ×%d: %s", item.displayName, units, ItemSalvage.describe(parts)),
        { 0.55, 0.85, 0.80 })
end

--- The list for one item in one place.
---@param item ItemDefinition
---@param where "storage"|"hold"|"link"
---@return ContextMenuAction[]
function ItemActions.list(item, where)
    local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
    local station, key = dockedAt()
    local storage = key and PlayerFactories:hangar(key) or nil
    local hold = PlayerCargo:get()
    ---@type ContextMenuAction[]
    local actions = {}
    ---@param label string
    ---@param enabled boolean
    ---@param run fun(qty: integer)
    local function add(label, enabled, run)
        actions[#actions + 1] = { label = label, enabled = enabled, run = run }
    end

    if where == "storage" or where == "hold" then
        local from = where == "storage" and storage or hold
        local to = where == "storage" and hold or storage
        local overflow = where == "hold" and storage or nil
        if from then
            add(station and "Salvage for parts" or "Salvage for parts (docked)",
                station ~= nil and ItemSalvage.can(item),
                function(n) salvage(from, overflow, item, n) end)
        end
        if where == "hold" and not station then
            add("Jettison", true, function(n) jettison(item, n) end)
        end
        if from and to then
            add(where == "storage" and "Move to the ship" or "Move to storage", true,
                function(n) S.move(item, from, to, n, where == "storage" and "to the ship" or "to storage") end)
        end
        local quote = station and MarketSystem:quote(station, item.id)
        if station and where == "storage" then
            add("Sell", quote ~= nil and (quote.bid or quote.last) ~= nil,
                function(n) S.sellNow(station, item.id, n) end)
        end
    end
    add(station and "View on Market" or "View on Market (docked)", station ~= nil, function()
        Sfx.play("ui_click", 0.7)
        require("UI.HmGui.Components.Hud.ItemTooltip").openOnMarket(item)
    end)
    return actions
end

--- Open an item's menu at the cursor.
---@param item ItemDefinition
---@param where "storage"|"hold"|"link"
---@param units integer|nil how many there are (asks how many to act on)
function ItemActions.open(item, where, units)
    local store = function()
        if where == "hold" then return PlayerCargo:get() end
        local _, key = dockedAt()
        return key and PlayerFactories:hangar(key) or nil
    end
    ContextMenu.open(item.displayName or "Item", function() return ItemActions.list(item, where) end, {
        qty = where ~= "link" and units or nil,
        info = { kind = "item", id = item.id, name = item.displayName or "Item" },
        -- Gone once there is none left where it was
        alive = where ~= "link" and function()
            local s = store()
            return s ~= nil and s:count(item.id) > 0
        end or nil,
    })
end

return ItemActions
