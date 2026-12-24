local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local RenderComp = require("Modules.Rendering.Components").Render
local Materials = require("Shared.Registries.Materials")
local RockScanLook = require("Shared.Rendering.RockScanLook")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local PlayerProspecting = require("Modules.Player.Managers.PlayerProspecting")

---The player's scan view: its key turns it on and off. While it is on, the rock ahead of the ship within
---its laser's reach shows where its ore is (`RockScanLook`), once the player has scanned it: a scanner's
---projection over it, its veins showing through, brighter where the laser takes more
---(`MiningSystem:veinShare`). A rock that isn't scanned looks as always until it is.
---@class PlayerScanView
---@field on boolean
---@field rock Entity|nil The rock that shows it
---@field strength number How far it does, 0..1
---@overload fun(self: PlayerScanView): PlayerScanView class internal
---@overload fun(): PlayerScanView class external
local PlayerScanView = Class("PlayerScanView", function(self)
    self:clear()
end)

---Turns it off at once (the game ended).
function PlayerScanView:clear()
    self.on, self.rock, self.strength = false, nil, 0
    RockScanLook.show(nil)
end

---Turns it on or off: call when its key is pressed.
function PlayerScanView:toggle()
    self.on = not self.on
    if self.on then require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "scanView" }) end
end

---Whether the player knows a rock well enough for it.
---@param rock Entity
---@return boolean
local function isScanned(rock)
    local known = PlayerProspecting:known(rock)
    return known ~= nil and known.level >= RockKnowledge.Level.Scanned
end

---@param rock Entity
local function prepare(rock)
    local render, yield = rock:get(RenderComp), rock:get(Economy.Yield)
    local meshes = render and yield and render:getMeshes()
    for _, part in ipairs(meshes or {}) do
        if part.material.type == Materials.AsteroidProc then RockScanLook.write(part.material, yield:getSpots()) end
    end
end

---Follows the rock ahead of the ship, and fades the view over it. Call each frame.
---@param ship Entity|nil
---@param dt number Seconds
function PlayerScanView:update(ship, dt)
    if self.rock and not Registry:hasEntity(self.rock) then
        self.rock, self.strength = nil, 0
        RockScanLook.show(nil)
    end
    local ahead = self.on and ship and PlayerMining:rockAhead(ship) or nil
    if ahead and not isScanned(ahead) then ahead = nil end
    if ahead and ahead ~= self.rock then
        prepare(ahead)
        self.rock, self.strength = ahead, 0
    end
    if not self.rock then return end
    local cfg = Config.render.rockScan
    self.strength = math.max(0, math.min(1, self.strength + (ahead and dt / cfg.onS or -dt / cfg.offS)))
    if self.strength == 0 and not ahead then self.rock = nil end
    RockScanLook.show(self.rock, self.strength)
end

return PlayerScanView()
