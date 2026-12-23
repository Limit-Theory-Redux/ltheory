--[[----------------------------------------------------------------------------
  test-weapon-light-and-debris-glare: headless regression test verifying:
    1. PointLightSystem clamps zero and negative point-light radii to
       UNBOUNDED_REACH (Units.km(2) = 0.2 game units) while preserving
       positive radii, for both single-source and multi-source lights.
    2. All ProjectileDefs, LaserProfileDefs, and inherited BeamDefs specify
       positive finite lightRadius (Units.km(2)) and firingLight.radius
       (Units.km(1.2)).
    3. DebrisImpact.strike passes targetId = ship.id to ImpactEffectEntity so
       debris strikes on the camera-followed ship trigger ImpactGlare.isOwn
       attenuation, while strikes on other ships (or ships without an id)
       remain unattenuated.

  Usage:
      luajit tools/tests/test-weapon-light-and-debris-glare.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-weapon%-light%-and%-debris%-glare%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

-- Shared headless engine shims
local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

---@param r? number
---@param g? number
---@param b? number
---@param a? number
local function makeColor(r, g, b, a)
    local c = { r = r or 1, g = g or 1, b = b or 1, a = a or 1 }
    function c:toVec3()
        return { x = self.r, y = self.g, z = self.b }
    end
    return c
end

HeadlessEnv.setGlobal("Color", setmetatable({
    ---@param c table<integer|string, number>
    ---@param a? number
    ---@return { r: number, g: number, b: number, a: number }
    from = function(c, a)
        if type(c) == "table" and c.r ~= nil then
            return makeColor(c.r, c.g, c.b, a or c.a or 1)
        elseif type(c) == "table" then
            return makeColor(c[1] or 1, c[2] or 1, c[3] or 1, a or c[4] or 1)
        end
        return makeColor(1, 1, 1, a or 1)
    end,
}, {
    __call = function(_, r, g, b, a)
        return makeColor(r, g, b, a)
    end,
}))

-- Load real weapon/projectile/laser/beam definitions
local Units = require("Shared.Units")
require("Shared.Definitions.WeaponDefs")
local ProjectileRegistry = require("Shared.Registries.ProjectileRegistry")
local LaserProfileRegistry = require("Shared.Registries.LaserProfileRegistry")
local BeamRegistry = require("Shared.Registries.BeamRegistry")

-- Mock ECS / rendering / camera dependencies for PointLightSystem & ImpactEffectEntity
local COMP = {
    Seed = "Seed",
    Health = "Health",
    Defense = "Defense",
    RigidBody = "RigidBody",
    Transform = "Transform",
    PointLight = "PointLight",
    LightEffect = "LightEffect",
    Render = "Render",
}

---@class (exact) TestMockComponentKey
---@alias TestMockCompKey PointLightComponent|Component|TestMockComponentKey|string

---@class (exact) TestMockPointLight
---@field _compType TestMockCompKey
---@field enabled boolean
---@field _color { r: number, g: number, b: number, a: number }
---@field _radius number
---@field _intensity number
---@field isEnabled fun(self: TestMockPointLight): boolean
---@field getColor fun(self: TestMockPointLight): { r: number, g: number, b: number, a: number }
---@field getRadius fun(self: TestMockPointLight): number
---@field getIntensity fun(self: TestMockPointLight): number
---@field setIntensity fun(self: TestMockPointLight, v: number)
---@field getSources? fun(): { pos: Position, radius: number, intensity: number, color: { r: number, g: number, b: number, a: number } }[]

---@class (exact) TestMockEntity
---@field id integer
---@field name? string
---@field _components? table<TestMockCompKey, TestMockPointLight>
---@field isValid fun(): boolean
---@field get fun(self: TestMockEntity, key: TestMockCompKey): TestMockPointLight|nil

---@class (exact) TestRegistryEntry
---@field entity TestMockEntity
---@field component TestMockPointLight

---@type table<TestMockCompKey, TestRegistryEntry[]>
local registryEntries = {}
---@type TestMockEntity[]
local createdEntities = {}

HeadlessEnv.setPreload("Core.ECS.Registry", function()
    return {
        DESTROY_MODE = { DESTROY_CHILDREN = 1 },
        view = function(_, compType)
            local list = registryEntries[compType] or {}
            local i = 0
            return function()
                i = i + 1
                local entry = list[i]
                if entry then
                    return entry.entity, entry.component
                end
            end
        end,
        destroyEntity = function() end,
    }
end)

local nextEntityId = 100
HeadlessEnv.setPreload("Core.ECS.Entity", function()
    return {
        Create = function(name, ...)
            nextEntityId = nextEntityId + 1
            ---@type table<TestMockCompKey, TestMockPointLight>
            local comps = {}
            for i = 1, select("#", ...) do
                local c = select(i, ...) --[[@as TestMockPointLight]]
                if type(c) == "table" and c._compType then
                    comps[c._compType] = c
                end
            end
            local entity = {
                id = nextEntityId,
                name = name,
                _components = comps,
                isValid = function() return true end,
                get = function(self, key) return self._components[key] end,
            }
            createdEntities[#createdEntities + 1] = entity
            return entity
        end,
    }
end)

HeadlessEnv.setPreload("Modules.Core.Components", function()
    return {
        Health = COMP.Health,
        Seed = function(seed) return { _compType = COMP.Seed, seed = seed } end,
    }
end)

HeadlessEnv.setPreload("Modules.Constructs.Components", function()
    return { Defense = COMP.Defense }
end)

HeadlessEnv.setPreload("Modules.Physics.Components", function()
    return {
        RigidBody = COMP.RigidBody,
        Transform = setmetatable({}, {
            __call = function()
                local pos = Position(0, 0, 0)
                return {
                    _compType = COMP.Transform,
                    getPos = function() return pos end,
                    setPos = function(_, p) pos = p end,
                }
            end,
        }),
    }
end)
-- Allow Transform table itself as component lookup key
local PhysicsComponents = require("Modules.Physics.Components")
COMP.Transform = PhysicsComponents.Transform

HeadlessEnv.setPreload("Modules.Rendering.Components", function()
    local PointLightKey = {}
    setmetatable(PointLightKey, {
        __call = function(_, color, radius, intensity)
            return {
                _compType = PointLightKey,
                enabled = true,
                _color = color,
                _radius = radius,
                _intensity = intensity,
                isEnabled = function(self) return self.enabled end,
                getColor = function(self) return self._color end,
                getRadius = function(self) return self._radius end,
                getIntensity = function(self) return self._intensity end,
                setIntensity = function(self, v) self._intensity = v end,
            }
        end,
    })
    local LightEffectKey = {}
    setmetatable(LightEffectKey, {
        __call = function(_, duration, fadeOutDuration, kind)
            return {
                _compType = LightEffectKey,
                duration = duration,
                remaining = duration,
                fadeOutDuration = fadeOutDuration,
                kind = kind,
            }
        end,
    })
    local RenderKey = {}
    setmetatable(RenderKey, {
        __call = function(_, fn)
            return { _compType = RenderKey, render = fn }
        end,
    })
    return {
        PointLight = PointLightKey,
        LightEffect = LightEffectKey,
        Render = RenderKey,
    }
end)
local RenderingComponents = require("Modules.Rendering.Components")

local mockFollowed = nil
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraManager", function()
    return {
        getFollowed = function() return mockFollowed end,
        getEye = function() return Position(0, 0, 0) end,
        getFov = function() return 70 end,
    }
end)

local publishedLights = nil
HeadlessEnv.setPreload("Modules.Rendering.Managers.LightManager", function()
    return {
        getSourceLights = function() return {} end,
        setPointLights = function(_, lights) publishedLights = lights end,
        getPointLights = function() return publishedLights or {} end,
        isDiagnosticsEnabled = function() return false end,
    }
end)

HeadlessEnv.setPreload("Render.Pipelines", function()
    return { Additive = "Additive", get = function() return nil end }
end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { play = function() end }
end)
HeadlessEnv.setPreload("Modules.Cameras.Managers.CameraImpulse", function()
    return { emit = function() end }
end)

local mockMeridian = { playerShip = nil --[[@as unknown]] }
HeadlessEnv.setGlobal("Meridian", mockMeridian)

local PointLightSystem = require("Modules.Rendering.Systems.PointLightSystem")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")
local DebrisImpact = require("Shared.Helpers.DebrisImpact")

-- Assertion helpers
local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

---@param a number
---@param b number
---@param eps? number
---@return boolean
local function approx(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-6)
end

-- ---------------------------------------------------------------------------
-- 1. PointLightSystem zero/negative radius fallback to UNBOUNDED_REACH (2 km)
-- ---------------------------------------------------------------------------
do
    local expectedFallback = Units.km(2)
    check(approx(expectedFallback, 0.2),
        string.format("Units.km(2) must equal 0.2 game units, got %.6f", expectedFallback))
    check(approx(PointLightSystem.UNBOUNDED_REACH, expectedFallback),
        string.format("PointLightSystem.UNBOUNDED_REACH expected %.4f, got %s",
            expectedFallback, tostring(PointLightSystem.UNBOUNDED_REACH)))

    ---@param id integer
    ---@param pos Position
    ---@param radius number
    ---@param intensity number
    ---@param sources? { pos: Position, radius: number, intensity: number, color: { r: number, g: number, b: number, a: number } }[]
    ---@return TestRegistryEntry
    local function makeLightEntity(id, pos, radius, intensity, sources)
        local transform = PhysicsComponents.Transform()
        transform:setPos(pos)
        local lightCmp = RenderingComponents.PointLight(Color(1, 0.5, 0.2, 1), radius, intensity)
        if sources then
            lightCmp.getSources = function() return sources end
        end
        local entity = {
            id = id,
            isValid = function() return true end,
            get = function(_, key)
                if key == PhysicsComponents.Transform then return transform end
                if key == RenderingComponents.PointLight then return lightCmp end
                return nil
            end,
        }
        return { entity = entity --[[@as TestMockEntity]], component = lightCmp --[[@as TestMockPointLight]] }
    end

    local pointLightKey = RenderingComponents.PointLight --[[@as Component]]
    registryEntries[pointLightKey] = {
        makeLightEntity(1, Position(1, 0, 0), 0.0, 0.5),
        makeLightEntity(2, Position(2, 0, 0), -1.0, 0.5),
        makeLightEntity(3, Position(3, 0, 0), 0.75, 0.5),
        makeLightEntity(4, Position(4, 0, 0), 0.0, 0.5, {
            { pos = Position(4, 1, 0), radius = 0.0, intensity = 0.4, color = Color(1, 1, 1, 1) },
            { pos = Position(4, 2, 0), radius = 0.45, intensity = 0.4, color = Color(1, 1, 1, 1) },
        }),
    }

    local lights = PointLightSystem:collect()
    check(#lights == 5, string.format("expected 5 collected lights, got %d", #lights))
    check(approx(lights[1].radius, expectedFallback),
        string.format("zero-radius light clamped to %.4f, got %.4f", expectedFallback, lights[1].radius))
    check(approx(lights[2].radius, expectedFallback),
        string.format("negative-radius light clamped to %.4f, got %.4f", expectedFallback, lights[2].radius))
    check(approx(lights[3].radius, 0.75),
        string.format("positive-radius light preserved at 0.75, got %.4f", lights[3].radius))
    check(approx(lights[4].radius, expectedFallback),
        string.format("multi-source zero-radius light clamped to %.4f, got %.4f", expectedFallback, lights[4].radius))
    check(approx(lights[5].radius, 0.45),
        string.format("multi-source positive-radius light preserved at 0.45, got %.4f", lights[5].radius))
end

-- ---------------------------------------------------------------------------
-- 2. ProjectileDefs, LaserProfileDefs, and BeamDefs finite light radii
-- ---------------------------------------------------------------------------
do
    local expectedLightRadius = Units.km(2)
    local expectedFiringRadius = Units.km(1.2)

    local projectiles = {
        { name = "Plasma", id = Enums.Weapon.Projectile.Plasma },
        { name = "LaserBolt", id = Enums.Weapon.Projectile.LaserBolt },
        { name = "Flak", id = Enums.Weapon.Projectile.Flak },
        { name = "RailSlug", id = Enums.Weapon.Projectile.RailSlug },
    }
    for _, entry in ipairs(projectiles) do
        local def = assert(ProjectileRegistry:get(entry.id), "missing projectile " .. entry.name)
        check(def.visual.lightRadius > 0 and approx(def.visual.lightRadius, expectedLightRadius),
            string.format("Projectile %s lightRadius expected %.4f, got %s",
                entry.name, expectedLightRadius, tostring(def.visual.lightRadius)))
        check(def.visual.firingLight.radius > 0 and approx(def.visual.firingLight.radius, expectedFiringRadius),
            string.format("Projectile %s firingLight.radius expected %.4f, got %s",
                entry.name, expectedFiringRadius, tostring(def.visual.firingLight.radius)))
    end

    local profiles = {
        { name = "Red", id = Enums.Weapon.LaserProfile.Red },
        { name = "Green", id = Enums.Weapon.LaserProfile.Green },
        { name = "Blue", id = Enums.Weapon.LaserProfile.Blue },
        { name = "Violet", id = Enums.Weapon.LaserProfile.Violet },
    }
    for _, entry in ipairs(profiles) do
        local def = assert(LaserProfileRegistry:get(entry.id), "missing laser profile " .. entry.name)
        check(def.presentation.lightRadius > 0 and approx(def.presentation.lightRadius, expectedLightRadius),
            string.format("LaserProfile %s lightRadius expected %.4f, got %s",
                entry.name, expectedLightRadius, tostring(def.presentation.lightRadius)))
        check(def.presentation.firingLight.radius > 0 and approx(def.presentation.firingLight.radius, expectedFiringRadius),
            string.format("LaserProfile %s firingLight.radius expected %.4f, got %s",
                entry.name, expectedFiringRadius, tostring(def.presentation.firingLight.radius)))
    end

    local beamLaser = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser), "missing Beam.Laser")
    check(beamLaser.visual.lightRadius > 0 and approx(beamLaser.visual.lightRadius, expectedLightRadius),
        string.format("Beam.Laser visual.lightRadius expected %.4f, got %s",
            expectedLightRadius, tostring(beamLaser.visual.lightRadius)))
    check(beamLaser.visual.firingLight.radius > 0 and approx(beamLaser.visual.firingLight.radius, expectedFiringRadius),
        string.format("Beam.Laser visual.firingLight.radius expected %.4f, got %s",
            expectedFiringRadius, tostring(beamLaser.visual.firingLight.radius)))
end

-- ---------------------------------------------------------------------------
-- 3. DebrisImpact.strike -> ImpactEffectEntity -> ImpactGlare.isOwn attenuation
-- ---------------------------------------------------------------------------
do
    ---@class (exact) TestDebrisShip : Entity
    ---@field id integer|nil
    ---@field get fun(_: unknown, cmp: unknown): unknown

    ---@param id integer|nil
    ---@return TestDebrisShip
    local function makeShip(id)
        local hp = 500
        return {
            id = id,
            get = function(_, cmp)
                if cmp == COMP.Defense then
                    return { applyDamage = function(_, dmg) return dmg * 0.5, dmg * 0.5 end }
                elseif cmp == COMP.Health then
                    return {
                        isDestroyed = function() return false end,
                        getCurrentHealth = function() return hp end,
                        setCurrentHealth = function(_, v) hp = v end,
                    }
                end
                return nil
            end,
        }
    end

    local playerShip = makeShip(42)
    local npcShip = makeShip(99)
    local idlessShip = makeShip(nil)
    mockMeridian.playerShip = playerShip
    mockFollowed = playerShip

    local spark = { color = { 1.0, 0.7, 0.3 }, intensity = 4.0, radius = 0.25, duration = 0.3 }
    local damage = 40
    local expectedBaseIntensity = spark.intensity * math.min(2, 0.5 + damage / 40)

    local pointLightKey = RenderingComponents.PointLight --[[@as Component]]
    -- 3a: Followed player ship gets ImpactGlare.isOwn attenuation
    createdEntities = {}
    DebrisImpact.strike(playerShip, damage, Position(1, 2, 3), spark)
    check(#createdEntities == 1, "DebrisImpact.strike spawns one ImpactEffectEntity for playerShip")
    local playerLight = assert(createdEntities[1]:get(pointLightKey))
    check(approx(playerLight:getRadius(), spark.radius * ImpactGlare.OWN_REACH),
        string.format("followed ship debris radius expected %.4f, got %.4f",
            spark.radius * ImpactGlare.OWN_REACH, playerLight:getRadius()))
    check(approx(playerLight:getIntensity(), expectedBaseIntensity * ImpactGlare.OWN_LIGHT),
        string.format("followed ship debris intensity expected %.4f, got %.4f",
            expectedBaseIntensity * ImpactGlare.OWN_LIGHT, playerLight:getIntensity()))

    -- 3b: Non-followed NPC ship stays at full unattenuated brightness and radius
    createdEntities = {}
    DebrisImpact.strike(npcShip, damage, Position(1, 2, 3), spark)
    check(#createdEntities == 1, "DebrisImpact.strike spawns one ImpactEffectEntity for npcShip")
    local npcLight = assert(createdEntities[1]:get(pointLightKey))
    check(approx(npcLight:getRadius(), spark.radius),
        string.format("other ship debris radius expected %.4f, got %.4f",
            spark.radius, npcLight:getRadius()))
    check(approx(npcLight:getIntensity(), expectedBaseIntensity),
        string.format("other ship debris intensity expected %.4f, got %.4f",
            expectedBaseIntensity, npcLight:getIntensity()))

    -- 3c: Ship table without id does not error and stays unattenuated
    createdEntities = {}
    DebrisImpact.strike(idlessShip, damage, Position(1, 2, 3), spark)
    check(#createdEntities == 1, "DebrisImpact.strike spawns one ImpactEffectEntity for id-less ship")
    local idlessLight = assert(createdEntities[1]:get(pointLightKey))
    check(approx(idlessLight:getRadius(), spark.radius),
        string.format("id-less ship debris radius expected %.4f, got %.4f",
            spark.radius, idlessLight:getRadius()))
    check(approx(idlessLight:getIntensity(), expectedBaseIntensity),
        string.format("id-less ship debris intensity expected %.4f, got %.4f",
            expectedBaseIntensity, idlessLight:getIntensity()))
end

print(string.format("test-weapon-light-and-debris-glare: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
