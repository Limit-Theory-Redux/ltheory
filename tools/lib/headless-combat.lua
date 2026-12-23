--[[----------------------------------------------------------------------------
  headless-combat: shared headless LuaJIT combat, vector math, and ship/game
  builder library for Meridian domain tests.

  Builds on tools/lib/headless_env.lua and tools/lib/headless-world.lua to
  provide full vector/quat math (`Vec3f`, `Vec3d`, `Position`, `Quat`), `ffi`
  `RigidBody` stubs, `ShotField` and `Intercept` shims, real definitions and
  registries (`ConstructComponents`, `CoreComponents`, `Hulls`, `Fittings`,
  `WeaponRegistry`), plus reusable `makeMockShip` and `makeMockGame` builders.
----------------------------------------------------------------------------]]

local HeadlessCombat = {}

---@class (exact) HeadlessVec3
---@field __index? HeadlessVec3
---@field x number
---@field y number
---@field z number
---@field length fun(self: HeadlessVec3): number
---@field lengthSquared fun(self: HeadlessVec3): number
---@field normalize fun(self: HeadlessVec3): HeadlessVec3
---@field dot fun(self: HeadlessVec3, o: HeadlessVec3): number
---@field cross fun(self: HeadlessVec3, o: HeadlessVec3): HeadlessVec3

---@class (exact) HeadlessQuat
---@field __index? HeadlessQuat
---@field x number
---@field y number
---@field z number
---@field w number
---@field mulV fun(self: HeadlessQuat, v: HeadlessVec3): Vec3f
---@field getForward fun(self: HeadlessQuat): Vec3f
---@field getUp fun(self: HeadlessQuat): Vec3f
---@field getRight fun(self: HeadlessQuat): Vec3f
---@field inverse fun(self: HeadlessQuat): HeadlessQuat

---@class (exact) HeadlessCombatOpts
---@field repoRoot? string
---@field quietWarn? boolean
---@field stubPhysics? boolean

---@class (exact) MockShipOpts
---@field name? string
---@field pos? { x: number, y: number, z: number }
---@field radius? number
---@field health? number
---@field shield? number
---@field shieldRegen? number
---@field armor? number
---@field team? string
---@field sizeClass? string
---@field hullName? string
---@field hullClass? string
---@field moduleSlots? integer
---@field baseCargoMass? number
---@field flownByPlayer? boolean
---@field mounts? { mountId: string, sizeClass: string, weaponId?: string|integer }[]

---@class (exact) MockGameOpts
---@field seed? integer
---@field simTime? number
---@field currentSystemId? integer
---@field playerShip? Entity
---@field world? HeadlessPhysicsWorld

---@class (exact) MockGameMessage
---@field kind string
---@field title? string
---@field text string
---@field color? number[]

---@class (exact) HeadlessMockGame
---@field seed integer
---@field simTime number
---@field currentSystemId integer
---@field playerShip Entity|nil
---@field target Entity|nil
---@field world HeadlessPhysicsWorld
---@field rng HeadlessRNG
---@field docked boolean
---@field jump? table<string, number|string|boolean>
---@field playerDead boolean
---@field debugGod boolean
---@field starEntity Entity|nil
---@field messages MockGameMessage[]
---@field logMessage fun(self: HeadlessMockGame, text: string, color?: number[])
---@field notify fun(self: HeadlessMockGame, text: string, color?: number[])
---@field alert fun(self: HeadlessMockGame, title: string, text: string, color?: number[])
---@field shipPosition fun(self: HeadlessMockGame): Position|nil

---@class (exact) HeadlessEntityFactory
---@field Create fun(name: string, ...: Component): Entity

---@class (exact) HeadlessPhysicsComponents
---@field Density DensityComponent
---@field Mass MassComponent
---@field RigidBody RigidBodyComponent
---@field Transform TransformComponent

---@class (exact) HeadlessCombatEnv
---@field repoRoot string
---@field HeadlessEnv table<string, unknown>
---@field World HeadlessWorldEnv
---@field Registry Registry
---@field Entity HeadlessEntityFactory
---@field CoreComponents table<string, unknown>
---@field PhysicsComponents HeadlessPhysicsComponents
---@field ConstructComponents table<string, unknown>
---@field EconomyComponents table<string, unknown>
---@field Items table<string, unknown>
---@field Hulls table<string, unknown>
---@field Fittings table<string, unknown>
---@field WeaponRegistry table<string, unknown>
---@field makeRigidBody fun(pos?: { x: number, y: number, z: number }, radius?: number): HeadlessRigidBody
---@field makeMockPhysicsWorld fun(): HeadlessPhysicsWorld
---@field makeMockShip fun(opts?: MockShipOpts): Entity
---@field makeMockGame fun(opts?: MockGameOpts): HeadlessMockGame

---@return string
local function defaultRepoRoot()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]lib[/\\]headless%-combat%.lua$") or "."
end

---@class (exact) HeadlessVec3
local VecMT = {}
VecMT.__index = VecMT

---@return number
function VecMT:length()
    return math.sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
end

---@return number
function VecMT:lengthSquared()
    return self.x * self.x + self.y * self.y + self.z * self.z
end

---@return HeadlessVec3
function VecMT:normalize()
    local l = self:length()
    if l < 1e-9 then return setmetatable({ x = 0, y = 0, z = 1 }, VecMT) --[[@as HeadlessVec3]] end
    return setmetatable({ x = self.x / l, y = self.y / l, z = self.z / l }, VecMT) --[[@as HeadlessVec3]]
end

---@param o HeadlessVec3
---@return number
function VecMT:dot(o)
    return self.x * o.x + self.y * o.y + self.z * o.z
end

---@param o HeadlessVec3
---@return HeadlessVec3
function VecMT:cross(o)
    return setmetatable({
        x = self.y * o.z - self.z * o.y,
        y = self.z * o.x - self.x * o.z,
        z = self.x * o.y - self.y * o.x,
    }, VecMT) --[[@as HeadlessVec3]]
end

---@param o HeadlessVec3
---@return HeadlessVec3
function VecMT:__add(o)
    return setmetatable({ x = self.x + o.x, y = self.y + o.y, z = self.z + o.z }, VecMT) --[[@as HeadlessVec3]]
end

---@param o HeadlessVec3
---@return HeadlessVec3
function VecMT:__sub(o)
    return setmetatable({ x = self.x - o.x, y = self.y - o.y, z = self.z - o.z }, VecMT) --[[@as HeadlessVec3]]
end

---@param s number
---@return HeadlessVec3
function VecMT:__mul(s)
    return setmetatable({ x = self.x * s, y = self.y * s, z = self.z * s }, VecMT) --[[@as HeadlessVec3]]
end

---@return HeadlessVec3
function VecMT:__unm()
    return setmetatable({ x = -self.x, y = -self.y, z = -self.z }, VecMT) --[[@as HeadlessVec3]]
end

---@class (exact) HeadlessQuat
local QuatMT = {}
QuatMT.__index = QuatMT

---@param o HeadlessQuat
---@return HeadlessQuat
function QuatMT:__mul(o)
    return setmetatable({
        x = self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
        y = self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
        z = self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
        w = self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
    }, QuatMT) --[[@as HeadlessQuat]]
end

---@param v HeadlessVec3
---@return Vec3f
function QuatMT:mulV(v) return Vec3f(v.x, v.y, v.z) end
function QuatMT:getForward() return Vec3f(0, 0, 1) end
function QuatMT:getUp() return Vec3f(0, 1, 0) end
function QuatMT:getRight() return Vec3f(1, 0, 0) end
---@return HeadlessQuat
function QuatMT:inverse()
    return setmetatable({ x = -self.x, y = -self.y, z = -self.z, w = self.w }, QuatMT) --[[@as HeadlessQuat]]
end

--- Create a vector with full headless math metamethods.
---@param x? number
---@param y? number
---@param z? number
---@return HeadlessVec3
local function makeVec3(x, y, z)
    return setmetatable({ x = x or 0, y = y or 0, z = z or 0 }, VecMT) --[[@as HeadlessVec3]]
end

--- Initialize the headless combat environment and return shared handles/builders.
---@param opts? HeadlessCombatOpts
---@return HeadlessCombatEnv
function HeadlessCombat.setup(opts)
    opts = opts or {}
    local repoRoot = opts.repoRoot or defaultRepoRoot()

    local toolsPath = repoRoot .. "/tools/?.lua"
    if not package.path:find(toolsPath, 1, true) then
        package.path = toolsPath .. ";" .. package.path
    end

    local HeadlessEnv = require("lib.headless_env")
    local HeadlessWorld = require("lib.headless-world")

    local worldEnv = HeadlessWorld.setup({
        repoRoot = repoRoot,
        loadGameConfig = true,
        quietWarn = opts.quietWarn ~= false,
        stubPhysics = opts.stubPhysics,
    })

    -- Upgrade vector, Position, Quat, and Color globals to full math-capable shims
    HeadlessEnv.setGlobal("Vec3f", makeVec3)
    HeadlessEnv.setGlobal("Vec3d", makeVec3)
    HeadlessEnv.setGlobal("Position", setmetatable({
        New = makeVec3,
    }, {
        __call = function(_, x, y, z) return makeVec3(x, y, z) end,
    }))

    HeadlessEnv.setGlobal("Quat", {
        Identity = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
        FromLookUp = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
        FromAxisAngle = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
        FromEuler = function() return setmetatable({ x = 0, y = 0, z = 0, w = 1 }, QuatMT) end,
    })

    HeadlessEnv.setGlobal("Color", setmetatable({
        ---@param c table<string|number, number>
        ---@return { r: number, g: number, b: number, a: number }
        from = function(c)
            if type(c) == "table" then
                return { r = c.r or c[1] or 1, g = c.g or c[2] or 1, b = c.b or c[3] or 1, a = c.a or c[4] or 1 }
            end
            return { r = 1, g = 1, b = 1, a = 1 }
        end,
    }, {
        __call = function(_, r, g, b, a)
            return { r = r or 1, g = g or 1, b = b or 1, a = a or 1 }
        end,
    }))

    HeadlessEnv.setGlobal("ShotField", {
        Create = function()
            local nextSlot = 0
            return {
                add = function() nextSlot = nextSlot + 1; return nextSlot end,
                remove = function() end,
                clear = function() end,
                clearContacts = function() end,
                addContact = function() end,
                setGuidance = function() end,
                step = function() return 0 end,
                getPos = function() end,
                getVelocity = function() end,
                getFlown = function() return 0 end,
                setPos = function() end,
            }
        end,
    })

    HeadlessEnv.setGlobal("Intercept", {
        ---@param ... number|table<integer, number>
        StepTrack = function(...)
            local n = select("#", ...)
            local out = select(n - 1, ...) --[[@as table<integer, number>]]
            local cx = select(11, ...) --[[@as number]]
            local cy = select(12, ...) --[[@as number]]
            local cz = select(13, ...) --[[@as number]]
            local mx = select(14, ...) --[[@as number]]
            local my = select(15, ...) --[[@as number]]
            local mz = select(16, ...) --[[@as number]]
            out[0], out[1], out[2] = cx, cy, cz
            out[3], out[4], out[5] = mx, my, mz
            out[6], out[7], out[8] = 0, 0, 0
            out[9] = 1.0
        end,
        ---@param ... number|table<integer, number>
        ---@return boolean
        Solve = function(...)
            local n = select("#", ...)
            local out = select(n - 1, ...) --[[@as table<integer, number>]]
            local sx = select(1, ...) --[[@as number]]
            local sy = select(2, ...) --[[@as number]]
            local sz = select(3, ...) --[[@as number]]
            local tx = select(7, ...) --[[@as number]]
            local ty = select(8, ...) --[[@as number]]
            local tz = select(9, ...) --[[@as number]]
            local speed = select(16, ...) --[[@as number]]
            local dx, dy, dz = tx - sx, ty - sy, tz - sz
            local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
            local t = (speed and speed > 0) and (dist / speed) or 0
            out[0] = t
            out[1], out[2], out[3] = tx, ty, tz
            out[4] = t
            return true
        end,
    })

    -- Additional combat effect/model stubs
    HeadlessEnv.setPreload("Modules.Constructs.Effects.Pulse", function()
        return {
            new = function() return {} end,
            Render = function() end,
        }
    end)
    HeadlessEnv.setPreload("Shared.Gen.Models.WeaponModels", function()
        return { getTurretMeshes = function() return {}, nil end }
    end)
    HeadlessEnv.setPreload("Modules.Constructs.Entities.PointLightEffectEntity", function()
        return function()
            return { isValid = function() return true end }
        end
    end)
    HeadlessEnv.setPreload("Modules.Constructs.Entities.ExplosionEffectEntity", function()
        return function()
            return { isValid = function() return true end }
        end
    end)
    HeadlessEnv.setPreload("Modules.Constructs.Systems.CombatLog", function()
        return {
            report = function() end,
            reportHazard = function() end,
            getLastCause = function() return nil end,
            getLastAttacker = function() return nil end,
        }
    end)

    -- Real ECS, components, definitions, and registries
    local Registry = require("Core.ECS.Registry")
    local Entity = require("Core.ECS.Entity") --[[@as HeadlessEntityFactory]]
    local CoreComponents = require("Modules.Core.Components")
    local PhysicsComponents = worldEnv.PhysicsComponents --[[@as HeadlessPhysicsComponents]]
    local ConstructComponents = require("Modules.Constructs.Components")
    local EconomyComponents = require("Modules.Economy.Components")

    rawset(Config, "weapons", Config.weapons or {})
    require("Config.Weapons.WeaponConfig")
    require("Shared.Definitions.WeaponDefs")
    require("Shared.Definitions.ItemDefs")
    require("Shared.Definitions.HullDefs")
    require("Shared.Definitions.FittingDefs")

    local Items = require("Shared.Registries.Items")
    local Hulls = require("Shared.Registries.Hulls")
    local Fittings = require("Shared.Registries.Fittings")
    local WeaponRegistry = require("Shared.Registries.WeaponRegistry")

    ---@param shipOpts? MockShipOpts
    ---@return Entity
    local function makeMockShip(shipOpts)
        shipOpts = shipOpts or {}
        local hull = shipOpts.hullName and Hulls:getByName(shipOpts.hullName) or nil
        local hullClass = shipOpts.hullClass or (hull and hull.class) or "S"
        local moduleSlots = shipOpts.moduleSlots or (hull and hull.moduleSlots) or 3
        local auxiliarySlots = (hull and hull.auxiliarySlots) or 1
        local keystoneSlots = (hull and hull.keystoneSlots) or (hullClass == "C" and 1 or 0)
        local baseCargoMass = shipOpts.baseCargoMass or (hull and hull.cargoCapacity) or 100

        local loadout = ConstructComponents.Loadout(moduleSlots, auxiliarySlots, keystoneSlots)
        loadout.hullClass = hullClass
        loadout.baseCargoMass = baseCargoMass
        if shipOpts.flownByPlayer ~= nil then
            loadout.flownByPlayer = shipOpts.flownByPlayer
        end

        local defense = ConstructComponents.Defense(
            shipOpts.health or 300,
            shipOpts.shield or 200,
            shipOpts.armor or 20,
            shipOpts.shieldRegen or 5
        )
        local health = CoreComponents.Health(shipOpts.health or 300)
        local flight = ConstructComponents.ShipFlightControl()
        local targetable = ConstructComponents.Targetable(
            shipOpts.team or "player",
            shipOpts.sizeClass or "small"
        )
        local transform = PhysicsComponents.Transform()
        local pos = shipOpts.pos and Position(shipOpts.pos.x, shipOpts.pos.y, shipOpts.pos.z) or Position(0, 0, 0)
        transform:setPos(pos)

        local rb = HeadlessWorld.makeRigidBody(pos, shipOpts.radius or 0.05)
        local rbComp = PhysicsComponents.RigidBody(rb --[[@as RigidBody]])

        local ship = Entity.Create(
            shipOpts.name or "MockShip",
            transform,
            rbComp,
            health,
            defense,
            loadout,
            flight,
            targetable
        )

        if shipOpts.mounts then
            ---@class (exact) HeadlessMockTurretComponent
            ---@field mountId string
            ---@field mountSizeClass string|integer|nil
            ---@field weaponId string|integer|nil
            ---@field weaponRef table<string, unknown>|nil
            ---@field getMountId fun(self: HeadlessMockTurretComponent): string

            ---@type { mountId: string, component: HeadlessMockTurretComponent }[]
            local handles = {}
            for _, m in ipairs(shipOpts.mounts) do
                local mountId = m.mountId
                ---@type HeadlessMockTurretComponent
                local turretComp = {
                    mountId = mountId,
                    mountSizeClass = m.sizeClass,
                    weaponId = m.weaponId,
                    weaponRef = nil,
                    ---@param self HeadlessMockTurretComponent
                    ---@return string
                    getMountId = function(self) return self.mountId end,
                }
                handles[#handles + 1] = {
                    mountId = mountId,
                    component = turretComp,
                }
            end
            ship.turretHandles = handles --[[@as WeaponMount[] ]]
        end

        return ship
    end

    ---@param gameOpts? MockGameOpts
    ---@return HeadlessMockGame
    local function makeMockGame(gameOpts)
        gameOpts = gameOpts or {}
        local world = gameOpts.world or HeadlessWorld.makeMockPhysicsWorld()
        local seed = gameOpts.seed or 42
        ---@type HeadlessMockGame
        local game = {
            seed = seed,
            simTime = gameOpts.simTime or 0,
            currentSystemId = gameOpts.currentSystemId or 1,
            playerShip = gameOpts.playerShip,
            target = nil,
            world = world,
            rng = HeadlessEnv.createRNG(seed),
            docked = false,
            playerDead = false,
            debugGod = false,
            starEntity = nil,
            messages = {},
            logMessage = function(self, text, color)
                self.messages[#self.messages + 1] = { kind = "log", text = text, color = color }
            end,
            notify = function(self, text, color)
                self.messages[#self.messages + 1] = { kind = "notify", text = text, color = color }
            end,
            alert = function(self, title, text, color)
                self.messages[#self.messages + 1] = { kind = "alert", title = title, text = text, color = color }
            end,
            shipPosition = function(self)
                if not self.playerShip or not self.playerShip:isValid() then return nil end
                local rbComp = self.playerShip:get(PhysicsComponents.RigidBody)
                local rb = rbComp and rbComp:getRigidBody()
                if rb then return rb:getPos() end
                local tr = self.playerShip:get(PhysicsComponents.Transform)
                return tr and tr:getPos() or nil
            end,
        }
        return game
    end

    return ({
        repoRoot = repoRoot,
        HeadlessEnv = HeadlessEnv,
        World = worldEnv,
        Registry = Registry,
        Entity = Entity,
        CoreComponents = CoreComponents,
        PhysicsComponents = PhysicsComponents,
        ConstructComponents = ConstructComponents,
        EconomyComponents = EconomyComponents,
        Items = Items,
        Hulls = Hulls,
        Fittings = Fittings,
        WeaponRegistry = WeaponRegistry,
        makeRigidBody = HeadlessWorld.makeRigidBody,
        makeMockPhysicsWorld = HeadlessWorld.makeMockPhysicsWorld,
        makeMockShip = makeMockShip,
        makeMockGame = makeMockGame,
    } --[[@as HeadlessCombatEnv]])
end

return HeadlessCombat
