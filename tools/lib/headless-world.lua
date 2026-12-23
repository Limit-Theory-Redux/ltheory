--[[----------------------------------------------------------------------------
  headless-world: shared headless LuaJIT world, renderer, audio, and physics
  shims for Meridian domain tests.

  Builds on tools/lib/headless_env.lua and installs reusable no-op shims for
  renderer, camera, audio, naming, and positioning modules, plus lightweight
  PhysicsComponents, PhysicalEntity, RigidBody, and mock physics world helpers.
----------------------------------------------------------------------------]]

local ffi = require("ffi")

local HeadlessWorld = {}

---@class (exact) HeadlessWorldOpts
---@field repoRoot? string
---@field loadGameConfig? boolean
---@field quietWarn? boolean
---@field stubPhysics? boolean

---@class (exact) HeadlessRigidBody
---@field _pos Position
---@field _rot Quat
---@field _vel Vec3f
---@field _angVel Vec3f
---@field _scale number
---@field _radius number
---@field _mass number
---@field _kinematic boolean
---@field _collidable boolean
---@field setKinematic fun(self: HeadlessRigidBody, v: boolean)
---@field setCollidable fun(self: HeadlessRigidBody, v: boolean)
---@field setPos fun(self: HeadlessRigidBody, p: { x: number, y: number, z: number })
---@field getPos fun(self: HeadlessRigidBody): Position
---@field setRot fun(self: HeadlessRigidBody, r: Quat)
---@field getRot fun(self: HeadlessRigidBody): Quat
---@field setScale fun(self: HeadlessRigidBody, s: number)
---@field getScale fun(self: HeadlessRigidBody): number
---@field setVelocity fun(self: HeadlessRigidBody, v: { x: number, y: number, z: number })
---@field getVelocity fun(self: HeadlessRigidBody): Vec3f
---@field setVelocityA fun(self: HeadlessRigidBody, v: { x: number, y: number, z: number })
---@field getVelocityA fun(self: HeadlessRigidBody): Vec3f
---@field getAngularVelocity fun(self: HeadlessRigidBody): Vec3f
---@field setMass fun(self: HeadlessRigidBody, m: number)
---@field getMass fun(self: HeadlessRigidBody): number
---@field getBoundingRadius fun(self: HeadlessRigidBody): number
---@field distanceTo fun(self: HeadlessRigidBody, other: HeadlessRigidBody): number
---@field toWorldScaled fun(self: HeadlessRigidBody, p: { x: number, y: number, z: number }): Position
---@field toWorld fun(self: HeadlessRigidBody, p: { x: number, y: number, z: number }): Position
---@field applyForce fun(self: HeadlessRigidBody, f: Vec3f)
---@field applyTorque fun(self: HeadlessRigidBody, t: Vec3f)
---@field setSleepThreshold fun(self: HeadlessRigidBody, lin: number, ang: number)

---@class (exact) HeadlessPhysicsWorld
---@field bodies table<HeadlessRigidBody, boolean>
---@field hitTargetBody? HeadlessRigidBody
---@field addRigidBody fun(self: HeadlessPhysicsWorld, rb: HeadlessRigidBody)
---@field removeRigidBody fun(self: HeadlessPhysicsWorld, rb: HeadlessRigidBody)
---@field rayCast fun(self: HeadlessPhysicsWorld, ray?: table<string, number>): { body: HeadlessRigidBody|nil, posx: number, posy: number, posz: number, normx: number, normy: number, normz: number, t: number }

---@class (exact) HeadlessWorldEnv
---@field repoRoot string
---@field HeadlessEnv table<string, unknown>
---@field PhysicsComponents table<string, unknown>
---@field PhysicalEntity fun(name: string, seed: integer, ...: unknown): Entity
---@field makeRigidBody fun(pos?: { x: number, y: number, z: number }, radius?: number): HeadlessRigidBody
---@field makeMockPhysicsWorld fun(): HeadlessPhysicsWorld
---@field getEngineTime fun(): number
---@field setEngineTime fun(t: number)

---@return string
local function defaultRepoRoot()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]lib[/\\]headless%-world%.lua$") or "."
end

--- Ensure `typedef struct RigidBody` is declared in LuaJIT FFI without erroring
--- if another harness already declared it.
function HeadlessWorld.ensureRigidBodyCdef()
    pcall(ffi.cdef, "typedef struct RigidBody { int id; } RigidBody;")
end

--- Create a lightweight headless RigidBody stand-in.
---@param pos? { x: number, y: number, z: number }
---@param radius? number
---@return HeadlessRigidBody
function HeadlessWorld.makeRigidBody(pos, radius)
    local p0 = pos and Position(pos.x, pos.y, pos.z) or Position(0, 0, 0)
    local fallbackQuat = {
        x = 0, y = 0, z = 0, w = 1,
        getAxisX = function() return Vec3f(1, 0, 0) end,
        getAxisY = function() return Vec3f(0, 1, 0) end,
        getAxisZ = function() return Vec3f(0, 0, 1) end,
        getRight = function() return Vec3f(1, 0, 0) end,
        getUp = function() return Vec3f(0, 1, 0) end,
        getForward = function() return Vec3f(0, 0, 1) end,
        ---@param _ Quat
        ---@param v Vec3f
        ---@return Vec3f
        mulV = function(_, v) return Vec3f(v.x, v.y, v.z) end,
    }
    local q0 = rawget(_G, "Quat") and Quat.Identity() or (fallbackQuat --[[@as Quat]])
    ---@type HeadlessRigidBody
    local rb = {
        _pos = p0,
        _rot = q0,
        _vel = Vec3f(0, 0, 0),
        _angVel = Vec3f(0, 0, 0),
        _scale = 1.0,
        _radius = radius or 0.1,
        _mass = 1.0,
        _kinematic = true,
        _collidable = true,
        setKinematic = function(self, v) self._kinematic = v end,
        setCollidable = function(self, v) self._collidable = v end,
        ---@param self HeadlessRigidBody
        ---@param p { x: number, y: number, z: number }
        setPos = function(self, p) self._pos = Position(p.x, p.y, p.z) end,
        getPos = function(self) return Position(self._pos.x, self._pos.y, self._pos.z) end,
        setRot = function(self, r) self._rot = r end,
        getRot = function(self) return self._rot end,
        setScale = function(self, s) self._scale = s end,
        getScale = function(self) return self._scale end,
        ---@param self HeadlessRigidBody
        ---@param v { x: number, y: number, z: number }
        setVelocity = function(self, v) self._vel = Vec3f(v.x, v.y, v.z) end,
        getVelocity = function(self) return self._vel end,
        setVelocityA = function(self, v) self._angVel = Vec3f(v.x, v.y, v.z) end,
        getVelocityA = function(self) return self._angVel end,
        getAngularVelocity = function(self) return self._angVel end,
        setMass = function(self, m) self._mass = m end,
        getMass = function(self) return self._mass end,
        getBoundingRadius = function(self) return self._radius * self._scale end,
        ---@param self HeadlessRigidBody
        ---@param other HeadlessRigidBody
        ---@return number
        distanceTo = function(self, other)
            local a = self._pos
            local b = other._pos
            local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
            return math.sqrt(dx * dx + dy * dy + dz * dz)
        end,
        ---@param self HeadlessRigidBody
        ---@param p { x: number, y: number, z: number }
        ---@return Position
        toWorldScaled = function(self, p)
            return Position(
                self._pos.x + p.x * self._scale,
                self._pos.y + p.y * self._scale,
                self._pos.z + p.z * self._scale
            )
        end,
        ---@param self HeadlessRigidBody
        ---@param p { x: number, y: number, z: number }
        ---@return Position
        toWorld = function(self, p)
            return Position(
                self._pos.x + p.x,
                self._pos.y + p.y,
                self._pos.z + p.z
            )
        end,
        applyForce = function() end,
        applyTorque = function() end,
        setSleepThreshold = function() end,
    }
    return rb
end

--- Create a lightweight mock Physics world for headless tests.
---@return HeadlessPhysicsWorld
function HeadlessWorld.makeMockPhysicsWorld()
    ---@type HeadlessPhysicsWorld
    local world = {
        bodies = {},
        ---@param self HeadlessPhysicsWorld
        ---@param rb HeadlessRigidBody
        addRigidBody = function(self, rb) self.bodies[rb] = true end,
        ---@param self HeadlessPhysicsWorld
        ---@param rb HeadlessRigidBody
        removeRigidBody = function(self, rb) self.bodies[rb] = nil end,
        ---@param self HeadlessPhysicsWorld
        ---@return table<string, number|HeadlessRigidBody|nil>
        rayCast = function(self)
            ---@type HeadlessRigidBody|nil
            local hitBody = self.hitTargetBody
            return {
                body = hitBody,
                posx = 0, posy = 0, posz = 0,
                normx = 0, normy = 1, normz = 0,
                t = 1,
            }
        end,
    }
    return world
end

---@type number
local engineTime = 0

--- Install shared world, renderer, camera, audio, and physics shims.
---@param opts? HeadlessWorldOpts
---@return HeadlessWorldEnv
function HeadlessWorld.setup(opts)
    opts = opts or {}
    local repoRoot = opts.repoRoot or defaultRepoRoot()

    local toolsPath = repoRoot .. "/tools/?.lua"
    if not package.path:find(toolsPath, 1, true) then
        package.path = toolsPath .. ";" .. package.path
    end

    local HeadlessEnv = require("lib.headless_env")
    HeadlessEnv.setup({
        repoRoot = repoRoot,
        loadGameConfig = opts.loadGameConfig ~= false,
        quietWarn = opts.quietWarn ~= false,
    })

    HeadlessWorld.ensureRigidBodyCdef()

    -- Common globals expected by gameplay modules
    HeadlessEnv.setGlobal("insert", table.insert)
    HeadlessEnv.setGlobal("remove", table.remove)
    rawset(table, "unpack", table.unpack or rawget(_G, "unpack"))

    engineTime = 0
    HeadlessEnv.setGlobal("Engine", {
        getTime = function() return engineTime end,
    })

    HeadlessEnv.setGlobal("BlendMode", {
        Disabled = 0,
        Additive = 1,
        Alpha = 2,
        PreMultAlpha = 3,
    })

    rawset(Enums, "Registry", {
        EntityDestroyMode = {
            DestroyChildren = 1,
            ReparentChildren = 2,
        },
    })

    HeadlessEnv.setGlobal("Profiler", {
        Begin = function() end,
        End = function() end,
    })

    HeadlessEnv.setGlobal("NpcFlight", {
        Create = function()
            return {
                clear = function() end,
                forget = function() end,
                clearObstacles = function() end,
                addObstacle = function() end,
                steer = function() end,
                getVelX = function() return 0 end,
                getVelY = function() return 0 end,
                getVelZ = function() return 0 end,
            }
        end,
    })

    ---@class (exact) HeadlessMockContactIndex
    ---@field clear fun()
    ---@field add fun(self: HeadlessMockContactIndex, idx: integer, x: number, y: number, z: number)
    ---@field query fun(self: HeadlessMockContactIndex, x: number, y: number, z: number, radius: number): integer
    ---@field getFound fun(self: HeadlessMockContactIndex, k: integer): integer|nil

    HeadlessEnv.setGlobal("ContactIndex", {
        Create = function()
            local entries = {} ---@type { idx: integer, x: number, y: number, z: number }[]
            local found = {} ---@type integer[]
            return {
                clear = function()
                    entries = {}
                    found = {}
                end,
                ---@param _ HeadlessMockContactIndex
                ---@param idx integer
                ---@param x number
                ---@param y number
                ---@param z number
                add = function(_, idx, x, y, z)
                    entries[#entries + 1] = { idx = idx, x = x, y = y, z = z }
                end,
                ---@param _ HeadlessMockContactIndex
                ---@param x number
                ---@param y number
                ---@param z number
                ---@param radius number
                ---@return integer
                query = function(_, x, y, z, radius)
                    local r2 = radius * radius
                    found = {}
                    for _, e in ipairs(entries) do
                        local dx, dy, dz = e.x - x, e.y - y, e.z - z
                        if dx * dx + dy * dy + dz * dz <= r2 then
                            found[#found + 1] = e.idx
                        end
                    end
                    return #found
                end,
                ---@param _ HeadlessMockContactIndex
                ---@param k integer
                ---@return integer|nil
                getFound = function(_, k)
                    return found[k + 1]
                end,
            }
        end,
    })

    -- Ensure RNG instances also expose reseed/rewind no-ops used by GalaxyGenerator
    local origCreateRNG = RNG.Create
    rawset(RNG, "Create", function(seed)
        local r = origCreateRNG(seed)
        if not rawget(r, "reseed") then
            rawset(r, "reseed", function() end)
        end
        if not rawget(r, "rewind") then
            rawset(r, "rewind", function() end)
        end
        return r
    end)

    -- Ensure a minimal Quat global exists even if headless-combat was not loaded first
    if not rawget(_G, "Quat") then
        ---@class (exact) HeadlessMockQuat
        ---@field x number
        ---@field y number
        ---@field z number
        ---@field w number
        ---@field mulV fun(self: HeadlessMockQuat, v: { x: number, y: number, z: number }): Vec3f
        ---@field getAxisX fun(): Vec3f
        ---@field getAxisY fun(): Vec3f
        ---@field getAxisZ fun(): Vec3f
        ---@field getForward fun(): Vec3f
        ---@field getUp fun(): Vec3f
        ---@field getRight fun(): Vec3f
        ---@field inverse fun(): HeadlessMockQuat

        local function makeIdentityQuat()
            return {
                x = 0, y = 0, z = 0, w = 1,
                ---@param _ HeadlessMockQuat
                ---@param v { x: number, y: number, z: number }
                ---@return Vec3f
                mulV = function(_, v) return Vec3f(v.x, v.y, v.z) end,
                getAxisX = function() return Vec3f(1, 0, 0) end,
                getAxisY = function() return Vec3f(0, 1, 0) end,
                getAxisZ = function() return Vec3f(0, 0, 1) end,
                getForward = function() return Vec3f(0, 0, 1) end,
                getUp = function() return Vec3f(0, 1, 0) end,
                getRight = function() return Vec3f(1, 0, 0) end,
                inverse = function() return makeIdentityQuat() end,
            }
        end
        HeadlessEnv.setGlobal("Quat", {
            Identity = makeIdentityQuat,
            FromLookUp = makeIdentityQuat,
            FromAxisAngle = makeIdentityQuat,
            FromEuler = makeIdentityQuat,
        })
    end

    HeadlessEnv.setGlobal("RigidBody", {
        CreateBox = function() return HeadlessWorld.makeRigidBody(Position(0, 0, 0), 0.01) end,
        CreateSphere = function() return HeadlessWorld.makeRigidBody(Position(0, 0, 0), 0.01) end,
        CreateBoxFromMesh = function() return HeadlessWorld.makeRigidBody(Position(0, 0, 0), 0.01) end,
        CreateHullFromMesh = function() return HeadlessWorld.makeRigidBody(Position(0, 0, 0), 0.01) end,
    })

    -- No-op renderer, camera, audio, naming, and universe position shims
    HeadlessEnv.setPreload("Modules.Rendering.Components", function()
        local Component = require("Core.ECS.Component")
        local Effect = Subclass("StubEffectComponent", Component, function(self, fn)
            self:setComponentName("Effect")
            self.fn = fn
        end)
        local LightEffect = Subclass("StubLightEffectComponent", Component, function(self)
            self:setComponentName("LightEffect")
        end)
        local PointLight = Subclass("StubPointLightComponent", Component, function(self, r, g, b, intensity)
            self:setComponentName("PointLight")
            self.r = r or 1
            self.g = g or 1
            self.b = b or 1
            self.intensity = intensity or 1
        end)
        ---@param intensity number
        function PointLight:setIntensity(intensity) self.intensity = intensity end
        function PointLight:getIntensity() return self.intensity end

        ---@class (exact) StubRenderComponent : Component
        ---@field meshes table<string, number|string|boolean>[]|nil
        ---@field visible? boolean
        local Render = Subclass("StubRenderComponent", Component, function(self, meshes)
            self:setComponentName("Render")
            self.meshes = meshes or {}
        end)
        ---@param meshes table<string, number|string|boolean>[]|nil
        function Render:setMeshes(meshes) self.meshes = meshes end
        function Render:getMeshes() return self.meshes end
        ---@param visible boolean
        function Render:setVisible(visible) self.visible = visible end

        return {
            Effect = Effect,
            LightEffect = LightEffect,
            PointLight = PointLight,
            Render = Render,
        }
    end)

    HeadlessEnv.setPreload("Render.Pipelines", function()
        return {
            Alpha = 1,
            Additive = 2,
            Opaque = 3,
            get = function() return nil end,
        }
    end)

    HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
        return {
            getEye = function() return Position(0, 0, 0) end,
            getActiveCameraEntity = function() return nil end,
        }
    end)

    HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraImpulse", function()
        return {
            emit = function() end,
        }
    end)

    HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
        return setmetatable({}, {
            __index = function()
                return function() end
            end,
        })
    end)

    HeadlessEnv.setPreload("Shared.Audio.ShipVoice", function()
        return setmetatable({}, {
            __index = function()
                return function() end
            end,
        })
    end)

    HeadlessEnv.setPreload("Input.ActionBindings.ShipActions", function()
        return setmetatable({}, {
            __index = function()
                return {
                    get = function() return 0 end,
                    isPressed = function() return false end,
                    isDown = function() return false end,
                }
            end,
        })
    end)

    HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.AckAlertsPanel", function()
        return setmetatable({}, {
            __index = function()
                return function() end
            end,
        })
    end)

    local nameCount = 0
    HeadlessEnv.setPreload("Core.ECS.Words", function()
        return {
            getCoolName = function()
                nameCount = nameCount + 1
                return "System " .. tostring(nameCount)
            end,
        }
    end)

    HeadlessEnv.setPreload("Modules.CelestialObjects.Managers.UniverseManager.PositionCalculator", function()
        return {
            ---@param rng HeadlessRNG
            ---@param _ table<string, number|string|boolean>|nil
            ---@param radius number
            ---@return { x: number, y: number, z: number }
            universePosition = function(rng, _, radius)
                local d = rng:getDir3()
                local r = radius * (rng:getUniform() ^ (1 / 3))
                return { x = d.x * r, y = d.y * r, z = d.z * r }
            end,
        }
    end)

    if opts.stubPhysics then
        HeadlessEnv.setPreload("Modules.Physics.Components", function()
            local Component = require("Core.ECS.Component")
            local Transform = Subclass("StubTransformComponent", Component, function(self)
                self:setComponentName("Transform")
                self.pos = Position(0, 0, 0)
                self.rot = Quat.Identity()
                self.scale = 1.0
            end)
            ---@param p Position
            function Transform:setPos(p) self.pos = p end
            function Transform:getPos() return self.pos end
            ---@param r Quat
            function Transform:setRot(r) self.rot = r end
            function Transform:getRot() return self.rot end
            ---@param s number
            function Transform:setScale(s) self.scale = s end
            function Transform:getScale() return self.scale end

            local Mass = Subclass("StubMassComponent", Component, function(self, m)
                self:setComponentName("Mass")
                self.mass = m or 1.0
            end)
            local Density = Subclass("StubDensityComponent", Component, function(self, d)
                self:setComponentName("Density")
                self.density = d or 1.0
            end)
            ---@class (exact) StubRigidBodyComponent : Component
            ---@field rigidBody RigidBody|nil
            local RigidBodyComp = Subclass("StubRigidBodyComponent", Component, function(self, rb)
                self:setComponentName("PhysicsRigidBody")
                self.rigidBody = rb
            end)
            ---@param rb RigidBody
            function RigidBodyComp:setRigidBody(rb) self.rigidBody = rb end
            function RigidBodyComp:getRigidBody() return self.rigidBody end
            function RigidBodyComp:getPos()
                return self.rigidBody and self.rigidBody:getPos() or Position(0, 0, 0)
            end
            function RigidBodyComp:getRadius()
                return self.rigidBody and self.rigidBody:getBoundingRadius() or 0
            end

            return {
                Density = Density,
                Mass = Mass,
                RigidBody = RigidBodyComp,
                Transform = Transform,
            }
        end)

        HeadlessEnv.setPreload("Modules.PhysicalEntity", function()
            local Entity = require("Core.ECS.Entity")
            local Core = require("Modules.Core.Components")
            local Physics = require("Modules.Physics.Components")
            ---@param name string
            ---@param seed integer
            ---@param ... unknown
            ---@return Entity
            return function(name, seed, ...)
                return Entity.Create(
                    name,
                    Core.Seed(seed),
                    Physics.Transform(),
                    Physics.Mass(),
                    ...
                )
            end
        end)
    end

    local PhysicsComponents = require("Modules.Physics.Components")
    local PhysicalEntity = require("Modules.PhysicalEntity")

    return {
        repoRoot = repoRoot,
        HeadlessEnv = HeadlessEnv,
        PhysicsComponents = PhysicsComponents,
        PhysicalEntity = PhysicalEntity,
        makeRigidBody = HeadlessWorld.makeRigidBody,
        makeMockPhysicsWorld = HeadlessWorld.makeMockPhysicsWorld,
        getEngineTime = function() return engineTime end,
        setEngineTime = function(t) engineTime = t end,
    }
end

return HeadlessWorld
