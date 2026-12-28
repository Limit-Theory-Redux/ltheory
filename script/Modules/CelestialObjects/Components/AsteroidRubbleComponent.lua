local Component = require("Core.ECS.Component")

---@class AsteroidRubbleRock
---@field key integer its lattice cell (relative to its pocket's) x 4 + its number in it
---@field fx number its centre relative to its field's origin (rest or where it drifted to)
---@field fy number
---@field fz number
---@field radius number
---@field variant integer the shape (index into the debris' shapes)
---@field rot Quat its turn (at spin time 0, or where it was left)
---@field ax number its spin axis (unit)
---@field ay number
---@field az number
---@field rate number its spin (rad/s; 0 once a body moved it)
---@field jitter number its tint (-1..1)
---@field body AsteroidRubbleBody|nil the physics body moving it, while it has one
---@field hitAt number when it last hit the ship (simulated seconds)
---@field ix integer its lattice cell
---@field iy integer
---@field iz integer

---@class AsteroidRubbleBody
---@field body RigidBody
---@field rock AsteroidRubbleRock|nil

---The rocks round the player's ship in a rubble pocket, as AsteroidRubbleSystem
---keeps them: the pocket and field they are in, the rocks seen (with the ones a
---physics body moves), the pool of bodies, where rocks drifted to and which
---broke up, and the GPU data they are drawn from. Data only.
---@class AsteroidRubbleComponent: Component
---@overload fun(self: AsteroidRubbleComponent): AsteroidRubbleComponent subclass internal
---@overload fun(): AsteroidRubbleComponent subclass external
local AsteroidRubbleComponent = Subclass("AsteroidRubbleComponent", Component, function(self)
    self:setComponentName("AsteroidRubble")
    self.field = nil       ---@type Entity|nil the belt or ring of the pocket
    self.pocket = nil      ---@type AsteroidPocket|nil the pocket the ship is in
    self.rocks = {}        ---@type AsteroidRubbleRock[] the rocks seen round the ship
    self.live = {}         ---@type table<integer, AsteroidRubbleRock> the same, by key
    self.big = {}          ---@type table[] the big rocks nearest the ship (`AsteroidFieldSystem:nearestRocks`)
    self.bigCount = 0
    self.bigAt = -math.huge -- when they are looked for again (simulated seconds)
    -- Those that hit the ship, and when they last did
    self.bigHits = setmetatable({}, { __mode = "k" }) ---@type table<table, { radius: number, hitAt: number }>
    self.dirty = false     -- the rocks seen changed: the data texture and draw lists are rebuilt
    self.cellX, self.cellY, self.cellZ = nil, nil, nil -- the ship's lattice cell at the last rebuild
    self.anchor = { 0, 0, 0 } -- field-relative point the drawn centres are relative to
    self.pool = {}         ---@type AsteroidRubbleBody[]
    self.cells = nil       -- the cube of lattice cells kept round the ship (half its width, in cells)
    self.seen = 0          -- the sphere the rocks are drawn in (units; inside that cube)
    self.drifted = {}      ---@type table<integer, AsteroidRubbleRock> rocks a body moved, kept where they were left
    self.driftedCount = 0
    self.driftOrder = {}   ---@type integer[] the drifted rocks' keys, oldest first
    self.gone = {}         ---@type table<integer, boolean> rocks broken up
    self.time = 0          -- simulated seconds
    self.visible = 1       -- 0..1: how much of the layer shows (it hides when the ship flies fast)
    self.dataTex = nil     ---@type Tex2D|nil
    self.dataCap = 0
    self.bytes = nil       ---@type ffi.cdata*|nil the data texture's bytes
    self.data = nil        ---@type ffi.cdata*|nil the same as floats (20 a rock)
    self.lists = {}        ---@type table<integer, ffi.cdata*> per shape: uint32 rock indices
    self.listN = {}        ---@type table<integer, integer>
    self.hits = 0          -- impacts so far (for the testbed's log)
    self.damage = 0        -- damage dealt so far
end)

return AsteroidRubbleComponent
