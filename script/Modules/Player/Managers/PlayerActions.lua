local WorldEvents = require("Shared.Helpers.WorldEvents")
local ControlsHelp = require("Input.ControlsHelp")

---What the player can do right now, or is doing, as one short line: a thing, one value of it, and one key
---with one verb. Every system says it the same way, so the player learns to read it once: the HUD's action
---line (`Hud/Aim/ActionLine.lua`) draws whatever `current` gives.
---
---A source is a table with `action(self, ship)`, which gives its action or nil, and nothing while it has
---nothing the player should decide or know now. The first one under way (`busy`) shows, else the first
---one offered, in the sources' order. Another system joins with `addSource`.
---
---A key's hint goes once the player has done that action `learnedAfter` times (`PlayerUsed`, by the
---action's `id`); the thing and its value stay. The counts are saved with the player.
---@class PlayerActions
---@overload fun(self: PlayerActions): PlayerActions class internal
---@overload fun(): PlayerActions class external
local PlayerActions = Class("PlayerActions", function(self)
    self.learnedAfter = 5
    ---@type table<string, integer> How often the player has done each action, by its id
    self.used = {}
    ---@type PlayerActionSource[]|nil
    self.sources = nil
    WorldEvents:subscribe("PlayerUsed", function(event)
        self.used[event.action] = (self.used[event.action] or 0) + 1
    end)
end)

---@class PlayerAction
---@field id string What is done, as `PlayerUsed` names it; the hint is learned by it
---@field text string|nil The thing, in a few words ("Iron Ore"); nil for one that is only a hint
---@field value string|nil The one value of it that matters now ("400", "70%")
---@field binding ActionBinding|nil Its key
---@field verb string|nil What the key does, or what to do ("mine", "fly closer to scan")
---@field hold boolean|nil The key is held, not pressed
---@field heldVerb string|nil What the key does when it is held instead of pressed, if that is something else
---@field keep boolean|nil The hint always shows, however often it was used
---@field progress number|nil How far it has come, 0..1
---@field warn boolean|nil It can't go on, or was refused: the text says why
---@field busy boolean|nil Under way, so it goes before what is only offered

---@class PlayerActionSource
---@field action fun(self: PlayerActionSource, ship: Entity): PlayerAction|nil

---@class HudActionFeed What the action line shows
---@field id string
---@field text string|nil
---@field value string|nil
---@field key string|nil The key's name, while its hint shows
---@field verb string|nil What it does, while its hint shows
---@field hold boolean
---@field heldVerb string|nil What it does when held instead, while its hint shows
---@field progress number|nil
---@field warn boolean

---@return PlayerActionSource[]
local function sourcesOf(self)
    if not self.sources then
        self.sources = {
            require("Modules.Player.Systems.PlayerDockingSystem"),
            require("Modules.Player.Managers.PlayerCalls"),
            require("Modules.Travel.Systems.WormholeDriveSystem"),
            require("Modules.Travel.Systems.GateEntrySystem"),
            require("Modules.Player.Systems.PlayerSalvageSystem"),
            require("Modules.Player.Managers.ShipSwitch"),
            require("Modules.Player.Managers.PlayerScan"),
            require("Modules.Player.Managers.MiningGuide"),
        }
    end
    return self.sources
end

---Adds a source, after those there are.
---@param source PlayerActionSource
function PlayerActions:addSource(source)
    local sources = sourcesOf(self)
    sources[#sources + 1] = source
end

---Whether the player has done an action often enough to know its key.
---@param id string
---@return boolean
function PlayerActions:knows(id)
    return (self.used[id] or 0) >= self.learnedAfter
end

---Forgets what the player has learned (the game ended).
function PlayerActions:clear()
    self.used = {}
end

---@param self PlayerActions
---@param action PlayerAction
---@return HudActionFeed|nil Nil for one that was only a hint the player knows
local function feedOf(self, action)
    local hint = action.verb and (action.keep or not self:knows(action.id))
    if not hint and not action.text then return nil end
    local key = hint and action.binding and ControlsHelp.keysOf(action.binding) or ""
    return {
        id = action.id, text = action.text, value = action.value,
        key = key ~= "" and key or nil, verb = hint and action.verb or nil,
        hold = action.hold == true, heldVerb = hint and action.heldVerb or nil,
        progress = action.progress, warn = action.warn == true,
    }
end

---What the action line shows for the player's ship; nil for nothing.
---@param ship Entity|nil
---@return HudActionFeed|nil
function PlayerActions:current(ship)
    if not ship then return nil end
    local offered
    for _, source in ipairs(sourcesOf(self)) do
        local action = source:action(ship)
        local feed = action and feedOf(self, action)
        if feed and action.busy then return feed end
        offered = offered or feed
    end
    return offered
end

return PlayerActions()
