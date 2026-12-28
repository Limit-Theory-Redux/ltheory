local Component = require("Core.ECS.Component")

---@class AsteroidDebrisTier
---@field name string
---@field cell number the cube's width (game units)
---@field buckets integer boxes per axis the cube is culled in
---@field perBucket integer slots per box and shape variant
---@field near number how far its finer mesh is drawn (units)
---@field lods integer[] near and far LOD (1 = finest)
---@field slots integer slots per shape variant (buckets^3 x perBucket)
---@field radius number[] its rocks' radius range (units)
---@field power number radius^power skews them small
---@field baseDensity number how much of the field's density it draws
---@field density number that, thinned by the camera's speed, this frame
---@field camFrac number[] the camera's place in its cube (0..1), this frame
---@field camCell number[] the camera's cell (whole, mod `wrap`), this frame
---@field wrap number the cell numbers' wrap
---@field nearList ffi.cdata* uint32 slots drawn with the finer mesh, this frame
---@field nearN integer
---@field farList ffi.cdata* uint32 slots drawn with the coarser mesh
---@field farN integer
---@field shadowList ffi.cdata*|nil uint32 slots cast into a shadow cascade (qualities that cast)
---@field take integer slots drawn per box, this frame
---@field ox number[] box centres relative to the camera per axis (0-based), this frame
---@field oy number[]
---@field oz number[]

---@class AsteroidDebrisVariant
---@field spec table its AsteroidProcMesh spec (surface)
---@field meshes Mesh[] per tier: { near, far }
---@field lodMesh LodMesh its LODs

---The small rocks, gravel and motes round the camera in an asteroid field, as
---AsteroidDebrisSystem keeps them: what it draws this frame (the field round
---the camera, its shapes, the big rocks nearby) and the GPU-side layout of
---each rock tier. Data only; the system fills it and draws it.
---@class AsteroidDebrisComponent: Component
---@overload fun(self: AsteroidDebrisComponent): AsteroidDebrisComponent subclass internal
---@overload fun(): AsteroidDebrisComponent subclass external
local AsteroidDebrisComponent = Subclass("AsteroidDebrisComponent", Component, function(self)
    self:setComponentName("AsteroidDebris")
    self.quality = nil      ---@type string|nil the quality the tiers were built for (nil: off)
    self.tiers = {}         ---@type AsteroidDebrisTier[]
    self.variants = {}      ---@type AsteroidDebrisVariant[] the field's small shapes
    self.paletteOf = nil    ---@type table|nil the variant set the shapes came from
    self.fields = {}        ---@type AsteroidDustField[] the fields round the camera (camera-relative), this frame
    self.halos = {}         ---@type AsteroidNearRock[] the big rocks near the camera
    self.pockets = {}       ---@type AsteroidPocketNear[] the rubble pockets near the camera (camera-relative), this frame
    self.pocketCount = 0
    self.haloCount = 0
    self.lane = nil         ---@type table|nil the lane of the dense field round the camera (`DenseFieldSpec.lane`)
    self.laneFrom = { 0, 0, 0 } -- where it begins: the field's middle (camera-relative)
    self.laneLength = 0
    self.laneGap = math.huge -- how far the camera is from its edge (below 0: in it)
    self.haloAge = math.huge -- seconds since the big rocks were picked
    self.motes = nil        ---@type Mesh|nil
    self.moteCell = { 0, 0, 0 }
    self.moteFrac = { 0, 0, 0 }
    self.moteWrap = 1
    self.moteColor = { 0.5, 0.48, 0.45 }
    self.moteShare = 1      -- how much of the motes shows, by the ship's speed (0..1)
    self.streak = { 0, 0, 0 } -- the motes' streak (camera-relative), this frame
    self.lastEye = { 0, 0, 0, false } -- the camera last frame (x, y, z, whether set)
    self.speed = 0          -- the camera's speed (units/s), smoothed
    self.clear = { 0, 0, 0, 0 } -- the player's ship (camera-relative) and its clear radius
    self.rubbleRadius = 0   -- the sphere round the ship the rubble draws its rocks in (units; 0: none)
    self.active = false     -- whether anything is drawn this frame
end)

return AsteroidDebrisComponent
