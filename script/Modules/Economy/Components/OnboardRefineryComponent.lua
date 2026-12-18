local Component = require("Core.ECS.Component")

---@class OnboardBatch
---@field ore integer The ore's item id
---@field oreCount integer Units of ore it takes from the hold
---@field output integer The material's item id
---@field outCount integer Units of material it makes
---@field doneAt number When it is done, on the economy's clock (`MarketplaceSystem:now`)

---A ship's on-board refinery (an industry ship's): it refines ore in its hold into a material in
---batches (`OnboardRecipes`), `lines` at a time, each batch a timed conversion of the whole load: the
---ore stays in the hold until the batch is done, then becomes the material at once
---(`OnboardRefining`). While its ship mines it takes ore from other miners (`feeding`): the job board
---lists it as a buyer of that ore at `feedPrice`, for `feedRoom` more units.
---@class OnboardRefineryComponent: Component
---@field lines integer Batch lines that run side by side
---@field batch OnboardBatch|nil The batch under way
---@field feeding integer|nil The ore it takes from other miners now; nil while it takes none
---@field feedPrice number What it pays a unit of that ore
---@field feedRoom integer Units of it it still takes
---@overload fun(self: OnboardRefineryComponent, lines: integer|nil): OnboardRefineryComponent subclass internal
---@overload fun(lines: integer|nil): OnboardRefineryComponent subclass external
local OnboardRefineryComponent = Subclass("OnboardRefineryComponent", Component, function(self, lines)
    self:setComponentName("EconomyOnboardRefinery")
    self.lines = math.max(1, lines or 1)
    self.batch = nil
    self.feeding = nil
    self.feedPrice = 0
    self.feedRoom = 0
end)

---@return integer
function OnboardRefineryComponent:getLines()
    return self.lines
end

---@return OnboardBatch|nil
function OnboardRefineryComponent:getBatch()
    return self.batch
end

---@return integer|nil ore The ore it takes from other miners now
function OnboardRefineryComponent:getFeeding()
    return self.feeding
end

return OnboardRefineryComponent
