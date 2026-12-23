local Action = require("Modules.NPC.Actions.Action")

--- Do a sequence of actions over and over (Legacy Actions/Repeat): each time
--- it comes back on top, it pushes a fresh copy of the sequence. Legacy
--- cloned the actions; here `make` builds them anew. Ends when `make`
--- returns nothing (or is popped by a job).
---@class (exact) NpcRepeat: NpcAction
---@field make fun(npc: NpcRecord, ctx: NpcSystem): NpcAction[]|nil the next round's actions, in the order they run
---@field name string
---@field scan? number
---@overload fun(self: NpcRepeat, make: fun(npc: NpcRecord, ctx: NpcSystem): (NpcAction[]|nil), name?: string): NpcRepeat
---@overload fun(make: fun(npc: NpcRecord, ctx: NpcSystem): (NpcAction[]|nil), name?: string): NpcRepeat
local Repeat = Subclass("NpcRepeat", Action, function(self, make, name)
    self.make = make -- fun(npc, ctx): NpcAction[]|nil, in the order they run
    self.name = name or "Working"
end)

function Repeat:getName() return self.name end

---@param npc NpcRecord
---@param ctx NpcSystem
---@param _dt number
function Repeat:onUpdate(npc, ctx, _dt)
    local actions = self.make(npc, ctx)
    if not actions or #actions == 0 then
        self:finish(npc)
        return
    end
    for i = #actions, 1, -1 do
        npc.pilot:pushAction(actions[i])
    end
end

return Repeat
