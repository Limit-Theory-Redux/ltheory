local Component = require("Core.ECS.Component")
local SimClock = require("Shared.Helpers.SimClock")

---What is left of a lost ship: the kind and hull design it was (to build its hulk again), or the
---debris field it broke into, its name, what it yields to salvage (scrap from its hull and the cargo
---it carried) and how much more damage it takes before it breaks up. Its place and drift are its
---`VirtualBodyComponent`; `WreckSystem` keeps it.
---@class WreckComponent: Component
---@field kind string A key of `ShipKindDefs`
---@field seed integer Its hull design
---@field generation table|nil Its hull's generation (`ShipGenerator`; nil for its type's legacy hull)
---@field hull integer|nil Its hull size (`Enums.ShipHulls`)
---@field name string
---@field scrap number Units of scrap left in its hull
---@field maxScrap number Units of scrap its hull had
---@field field Entity|nil The debris field it broke into (`DebrisFieldSystem`), nil for a whole hulk
---@field cargo table<integer, integer> Item id -> units left in its hold
---@field modules table<string, ModuleRecord|false>|nil Its ship's modules, their health as it was lost, by slot id
---@field integrity number
---@field maxIntegrity number
---@field brokeSeed integer|nil What its hull broke up by, for one that did: its field is made again from it
---@field seen boolean Whether the player's ship had it in contact: they remember it from another system
---@overload fun(self: WreckComponent, spec: table): WreckComponent subclass internal
---@overload fun(spec: table): WreckComponent subclass external
local WreckComponent = Subclass("WreckComponent", Component, function(self, spec)
    self:setComponentName("Wreck")

    self.kind = spec.kind
    self.seed = spec.seed
    self.generation = spec.generation
    self.hull = spec.hull
    -- When its hull's fires go out (`SimClock`), nil for none.
    self.burnUntil = spec.burnUntil
    self.name = spec.name
    self.scrap = spec.scrap or 0
    self.maxScrap = self.scrap
    self.field = spec.field
    self.brokeSeed = spec.brokeSeed
    self.cargo = spec.cargo or {}
    self.modules = spec.modules
    -- What its hold had of an item before salvage first took some (for the share left).
    self.cargoHad = {}
    self.maxIntegrity = spec.integrity or 100
    -- When it was lost (`SimClock`), for how far its fires have cooled.
    self.lostAt = spec.lostAt or SimClock:now()
    self.integrity = self.maxIntegrity
    self.seen = false
end)

---@return string
function WreckComponent:getKind()
    return self.kind
end

---@return integer
function WreckComponent:getSeed()
    return self.seed
end

---@return number|nil When its hull's fires go out (`SimClock`), nil for none
function WreckComponent:getBurnUntil()
    return self.burnUntil
end

---@return number Seconds (`SimClock`) when it was lost
function WreckComponent:getLostAt()
    return self.lostAt
end

---@param lostAt number Seconds (`SimClock`)
function WreckComponent:setLostAt(lostAt)
    self.lostAt = lostAt
end

---@return boolean Whether the player's ship had it in contact
function WreckComponent:isSeen()
    return self.seen
end

function WreckComponent:setSeen()
    self.seen = true
end

---@return table|nil
function WreckComponent:getGeneration()
    return self.generation
end

---@return integer|nil
function WreckComponent:getHull()
    return self.hull
end

---@return number Its radius in game units, as its ship was built (`SpawnerSystem.scaleOf`)
function WreckComponent:getScale()
    return require("Modules.Spawning.Systems.SpawnerSystem").scaleOf(self, self.seed)
end

---@return string
function WreckComponent:getName()
    return self.name
end

---@return number
function WreckComponent:getScrap()
    return self.scrap
end

---@param scrap number
function WreckComponent:setScrap(scrap)
    self.scrap = math.max(0, scrap)
end

---@return table<integer, integer>
function WreckComponent:getCargo()
    return self.cargo
end

---@return table<string, ModuleRecord|false>|nil Its ship's modules as they were when it was lost, by slot id;
---nil when nothing is known of them
function WreckComponent:getModules()
    return self.modules
end

---@return Entity|nil The debris field it broke into
function WreckComponent:getField()
    return self.field
end

---@param field Entity Made again from `getBrokeSeed`
function WreckComponent:setField(field)
    self.field = field
end

---@return integer|nil What its hull broke up by, nil for a whole one
function WreckComponent:getBrokeSeed()
    return self.brokeSeed
end

---@return number Share of its salvage left (scrap and cargo, by units), 0..1
function WreckComponent:getShareLeft()
    local left, had = self.scrap, self.maxScrap
    for itemId, quantity in pairs(self.cargo) do
        left = left + quantity
        had = had + (self.cargoHad[itemId] or quantity)
    end
    return had > 0 and left / had or 0
end

---@return integer The scrap item's id (what its hull yields)
local function scrapId()
    return require("Shared.Registries.Items").Waste.Scrap.id
end

---Takes up to `quantity` units of an item out of it: scrap from its hull, or its cargo.
---@param itemId integer
---@param quantity integer
---@return integer taken
function WreckComponent:take(itemId, quantity)
    if quantity <= 0 then return 0 end
    if itemId == scrapId() then
        local taken = math.min(quantity, math.floor(self.scrap))
        self.scrap = self.scrap - taken
        return taken
    end
    local held = self.cargo[itemId] or 0
    local taken = math.min(quantity, held)
    if taken > 0 then
        self.cargoHad[itemId] = self.cargoHad[itemId] or held
        self.cargo[itemId] = held - taken
    end
    return taken
end

---@param itemId integer
---@return integer Units of the item left in it
function WreckComponent:countOf(itemId)
    if itemId == scrapId() then return math.floor(self.scrap) end
    return self.cargo[itemId] or 0
end

---@return number
function WreckComponent:getIntegrity()
    return self.integrity
end

---@param integrity number
function WreckComponent:setIntegrity(integrity)
    self.integrity = math.max(0, math.min(self.maxIntegrity, integrity))
end

---@return number
function WreckComponent:getMaxIntegrity()
    return self.maxIntegrity
end

---Whether nothing is left to salvage.
---@return boolean
function WreckComponent:isEmpty()
    if self.scrap > 0 then return false end
    for _, quantity in pairs(self.cargo) do
        if quantity > 0 then return false end
    end
    return true
end

return WreckComponent
