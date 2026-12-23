local Action = require("Modules.NPC.Actions.Action")
local Actions = require("Modules.NPC.Actions")

--- A pirate's run home with its plunder: what came through the wreck of a
--- hauler it shot down (Meridian:onNpcDestroyed, Config.game.manifests),
--- flown to the system's hideout and handed to the fence, who sells it on at
--- `hideouts.fenceRate` and puts the money towards the parts the pirates'
--- rebuilds want (Attrition:fund). It hunts nothing on the way: shoot it
--- down first and the plunder is in its wreck instead.
---@class (exact) NpcPillage: NpcAction
---@field dock StationDock the hideout
---@field pushed boolean|nil
local Pillage = Subclass("NpcPillage", Action, function(self, dock)
    self.dock = dock -- the hideout's place
end)

function Pillage:getName() return "Hauling plunder" end

--- Docked at the hideout: the plunder goes to the fence, the money into the
--- pirates' parts fund.
---@class (exact) NpcUnloadPlunder: NpcAction
---@field dock StationDock the hideout
local UnloadPlunder = Subclass("NpcUnloadPlunder", Action, function(self, dock) self.dock = dock end)
function UnloadPlunder:getName() return "Unloading plunder" end
---@param npc NpcRecord
---@param _ctx NpcSystem
---@param _dt number
function UnloadPlunder:onUpdate(npc, _ctx, _dt)
    local dock = self.dock
    if dock and dock.entity:isValid() and npc.pilot.docked == dock and npc.plunder then
        local Manifests = require("Modules.Economy.Managers.Manifests")
        local Attrition = require("Modules.Economy.Managers.Attrition")
        local proceeds = Manifests.worth(npc.plunder) * Config.game.hideouts.fenceRate
        Attrition:fund(dock.entity, proceeds)
        Log.Debug("NPC: %s fenced plunder for %d at %s", npc.label, proceeds, dock.label or "a hideout")
        npc.plunder = nil
    end
    self:finish(npc)
end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function Pillage:onUpdate(npc, ctx, _dt)
    if not self.pushed then
        self.pushed = true
        -- In reverse: dock, a moment to unload, unload, out again
        npc.pilot:pushAction(Actions.Undock())
        npc.pilot:pushAction(UnloadPlunder(self.dock))
        npc.pilot:pushAction(Actions.Wait(ctx.rng:getUniformRange(4, 8), "Unloading plunder"))
        npc.pilot:pushAction(Actions.DockAt(self.dock))
        return
    end
    self:finish(npc)
end

return Pillage
