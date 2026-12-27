-- Checks that generated rockets, guided missiles and torpedoes go off at a ship and not kilometres before it, and
-- where a missile that came near a hull strikes it (`HullSide.platesAt`). Logs each failed check and ends with a
-- failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Constructs/MissileFuseTest
local Application = require("States.Application")
local HullSide = require("Shared.Helpers.HullSide")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local WeaponGenerator = require("Shared.Content.WeaponGenerator")

---@class MissileFuseTest: Application
local MissileFuseTest = Subclass("MissileFuseTest", Application)

local Weapon = Enums.Weapon
local MOST_M = 100

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function MissileFuseTest:check(ok, message, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("MissileFuseTest: FAILED: " .. message, ...)
    end
end

function MissileFuseTest:fuses()
    local kinds = {
        { "rocket", Weapon.Variant.Rocket, Weapon.Type.MissileRocket },
        { "guided missile", Weapon.Variant.Guided, Weapon.Type.MissileRocket },
        { "torpedo", Weapon.Variant.Torpedo, Weapon.Type.MissileTorpedo },
    }
    for _, kind in ipairs(kinds) do
        for seed = 1, 5 do
            local args = {
                universeSeed = 1, contentSeed = seed, family = Weapon.Family.Missile, variant = kind[2],
                baseWeaponId = kind[3], mountSizeClass = Weapon.MountSizeClass.L,
                launcherFamilyId = Weapon.LauncherFamily.Missile,
            }
            local fuse = WeaponGenerator:generate(args).effect.guidance.proximityRadius
            self:check(fuse > 0 and fuse <= metres(MOST_M), "a %s goes off %.0f m from its target", kind[1],
                ScaleConfig:toRealMeters(fuse, "starSystem"))
            args.proximityRadius = metres(300)
            self:check(WeaponGenerator:generate(args).effect.guidance.proximityRadius == metres(300),
                "a %s asked for with a fuse of its own has it", kind[1])
        end
    end
end

---A ball of a hull, 60 m in radius, and missiles that went off round it.
function MissileFuseTest:plates()
    local world, hull, other = Physics.Create(), RigidBody.CreateSphere(), RigidBody.CreateSphere()
    local middle, radius = Position(3, 1, -2), metres(60)
    for body, at in pairs({ [hull] = middle, [other] = Position(3, 1, -2 - metres(400)) }) do
        body:setKinematic(true)
        body:setPos(at)
        body:setScale(radius)
        world:addRigidBody(body)
    end
    -- Rays find a body once the world has stepped with it.
    world:update(1 / 60)
    local function off(x, y, z) return Position(middle.x + metres(x), middle.y + metres(y), middle.z + metres(z)) end
    local function gap(a, b) return ScaleConfig:toRealMeters(a:distance(b), "starSystem") end
    local onward = HullSide.platesAt(world, hull, radius, off(30, 0, -74), Vec3f(0, 0, 2))
    self:check(gap(onward, off(30, 0, -52)) < 2, "one that flies at the hull strikes it ahead")
    local past = HullSide.platesAt(world, hull, radius, off(80, 0, 0), Vec3f(0, 0, 2))
    self:check(gap(past, off(60, 0, 0)) < 2, "one that flies past strikes the side it passed")
    local still = HullSide.platesAt(world, hull, radius, off(0, 80, 0), Vec3f(0, 0, 0))
    self:check(gap(still, off(0, 60, 0)) < 2, "one that stands beside it strikes the nearest side")
    local away = off(0, 0, -800)
    self:check(gap(HullSide.platesAt(world, hull, radius, away, Vec3f(0, 0, 2)), away) < 0.01,
        "one with another hull in between goes off where it is")
    world:removeRigidBody(hull)
    world:removeRigidBody(other)
end

function MissileFuseTest:onInit()
    self.passed, self.failed = 0, 0
    self:fuses()
    self:plates()
    Log.Info("MissileFuseTest: %d passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return MissileFuseTest
