-- Checks every turret look in every form (`TurretLooks`): each is built once and shared, every weapon
-- type has its own look (laser colours one), its base ring stands where a turret is seated, its
-- muzzles are where its flashes burst, and its mesh is whole (unit normals, its emitters in the accent).
-- They are built ahead, in a task (`TurretLooks:warm`): the test waits for it, timing each frame's turn
-- of the scheduler, and checks they are built soon and no frame spends long on them.
-- Logs each check and ends with a failure exit code if any failed.

local Application = require("States.Application")
local TurretLooks = require("Shared.Generation.Hulls.TurretLooks")
local HullBuilder = require("Shared.Generation.Hulls.HullBuilder")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

---@class ConstructsTurretLooksTest: Application
local TurretLooksTest = Subclass("ConstructsTurretLooksTest", Application)

-- How far a look's extents may be from where they are meant to be, in the turret's space.
local SLACK = 0.03
-- The longest a frame's turn of the scheduler may take while the looks are built, in milliseconds: its
-- budget is 2, and a collection may fall in a turn; none may drop a frame at 60 a second. And within
-- how many frames they must all be built: about 2 s at the menu, long before any ship flies.
local FRAME_MS = 16
local FRAMES = 120
-- How far ahead its base ring reaches at most (a crystalline hexagon's corner): every look's muzzles
-- are further.
local RING_AHEAD = 0.95

function TurretLooksTest:check(ok, what, ...)
    local line = string.format(what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("ConstructsTurretLooksTest: FAILED: %s", line)
    end
end

---A mesh's extents ({x0, x1, y0, y1, z0, z1}), how many of its normals are not unit, and how many
---of its vertices are in the accent.
local function survey(mesh)
    local e = { math.huge, -math.huge, math.huge, -math.huge, math.huge, -math.huge }
    local bent, lit = 0, 0
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        e[1], e[2] = math.min(e[1], v.px), math.max(e[2], v.px)
        e[3], e[4] = math.min(e[3], v.py), math.max(e[4], v.py)
        e[5], e[6] = math.min(e[5], v.pz), math.max(e[6], v.pz)
        local n = v.nx * v.nx + v.ny * v.ny + v.nz * v.nz
        if math.abs(n - 1) > 1e-3 or n ~= n then bent = bent + 1 end
        if math.abs(v.uvy - HullBuilder.Tag.Inlay) < 1e-3 then lit = lit + 1 end
    end
    return e, bent, lit
end

function TurretLooksTest:onInit()
    self.passed, self.failed = 0, 0
    -- Each frame's turn of the scheduler, in milliseconds, while the looks are built.
    self.turns = {}
    local run = FrameScheduler.run
    self.restore = function() FrameScheduler.run = run end
    FrameScheduler.run = function(scheduler)
        local started = TimeStamp.Now()
        run(scheduler)
        self.turns[#self.turns + 1] = started:getElapsed() * 1000
    end
end

function TurretLooksTest:onPostRender(data)
    Application.onPostRender(self, data)
    if self.checked or not TurretLooks:warm():isDone() then return end
    self.checked = true
    self.restore()
    self:check(TurretLooks:warm():getError() == nil, "the looks are built ahead (%s)",
        tostring(TurretLooks:warm():getError() or "no error"))
    local turns = self.turns
    table.sort(turns)
    local sum = 0
    for _, ms in ipairs(turns) do sum = sum + ms end
    self:check(#turns <= FRAMES and turns[#turns] <= FRAME_MS,
        "they are built ahead soon, and no frame spends long building them (%d frames, %.2f ms median, %.2f ms longest, %.1f ms in all)",
        #turns, turns[math.floor((#turns + 1) / 2)], turns[#turns], sum)
    Log.Info("ConstructsTurretLooksTest: built ahead: %d frames, %.2f ms median, %.2f ms longest, %.1f ms in all",
        #turns, turns[math.floor((#turns + 1) / 2)], turns[#turns], sum)
    -- Built at once, as a ship spawning before they are all built ahead would have one (only ever at
    -- the start, before any ship flies): logged.
    local builds = {}
    for _, look in ipairs(TurretLooks:looks()) do
        local started = TimeStamp.Now()
        TurretLooks:build(look, "organic")
        builds[#builds + 1] = started:getElapsed() * 1000
    end
    table.sort(builds)
    Log.Info("ConstructsTurretLooksTest: built at once: %.2f ms median, %.2f ms longest",
        builds[math.floor((#builds + 1) / 2)], builds[#builds])
    self:checkLooks()
end

function TurretLooksTest:checkLooks()
    local RING, SEAT = TurretLooks.RING, TurretLooks.SEAT

    -- Each weapon type its look, the laser colours one.
    local looks, lasers = {}, {}
    for name, type in pairs(Enums.Weapon.Type) do
        local look = TurretLooks:lookOf({ id = type })
        looks[look] = true
        if name:match("^Laser") and name ~= "LaserBolt" then lasers[look] = true end
    end
    local count, laserLooks = 0, 0
    for _ in pairs(looks) do count = count + 1 end
    for _ in pairs(lasers) do laserLooks = laserLooks + 1 end
    self:check(count == #TurretLooks:looks() and laserLooks == 1,
        "every weapon type has a look, the laser colours one (%d looks of %d, %d for the lasers)",
        count, #TurretLooks:looks(), laserLooks)
    self:check(TurretLooks:lookOf({ id = Enums.Weapon.Type.Laser, baseWeaponId = Enums.Weapon.Type.Railgun }) == "rail",
        "a generated weapon looks like the weapon it was generated from")
    self:check(TurretLooks:formOf("Crystalline") == "crystalline" and TurretLooks:formOf("Alien") == "organic"
        and TurretLooks:formOf(nil) == "industrial" and TurretLooks:formOf("Legacy") == "industrial",
        "a hull style's turrets take its stations' form, industrial without one")

    local triangles = 0
    for _, look in ipairs(TurretLooks:looks()) do
        for _, form in ipairs(TurretLooks.FORMS) do
            local name = look .. " in " .. form
            local mesh = TurretLooks:mesh(look, form)
            triangles = triangles + mesh:getIndexCount() / 3
            self:check(rawequal(TurretLooks:mesh(look, form), mesh) and rawequal(TurretLooks.meshes[look .. "/" .. form], mesh),
                "%s is built ahead, once, and shared", name)
            local e, bent, lit = survey(mesh)
            local reach = TurretLooks:muzzleReach(look)
            self:check(math.abs(e[3] - (-SEAT - 0.18)) < SLACK,
                "%s stands on its base ring (its foot %.3f, the ring's %.3f)", name, e[3], -SEAT - 0.18)
            self:check(math.abs(-e[5] - reach) < SLACK and reach > RING_AHEAD,
                "%s's muzzles are where its flashes burst (%.3f ahead, %.3f)", name, -e[5], reach)
            self:check(e[1] >= -RING - SLACK and e[2] <= RING + SLACK and e[6] <= RING + SLACK,
                "%s keeps within its base ring behind and to the sides (x %.2f..%.2f, back %.2f)",
                name, e[1], e[2], e[6])
            self:check(bent == 0, "%s has unit normals (%d not)", name, bent)
            self:check(lit > 0 or look == "flak" or look == "autocannon" or look == "rockets" or look == "swarm",
                "%s shows its emitter in the accent (%d vertices)", name, lit)
            Log.Info("ConstructsTurretLooksTest: %s: %d triangles, reach %.2f, height %.2f, lit %d", name,
                mesh:getIndexCount() / 3, -e[5], e[4] - e[3], lit)
        end
    end
    -- A turret on a darker hull gets a darkened mesh of its own (`TurretLoadoutGenerator:meshAt`): the
    -- shared look stays as it was.
    local shared = TurretLooks:mesh("laser", "industrial")
    local before = shared:getVertex(0).uvx
    local darkened = require("Modules.Constructs.Managers.Generators.TurretLoadoutGenerator"):meshAt("laser",
        "industrial", 0.5)
    self:check(not rawequal(darkened, shared) and shared:getVertex(0).uvx == before
        and math.abs(darkened:getVertex(0).uvx - before * 0.5) < 1e-6,
        "a turret on a darker hull is darkened, the shared look is not (%.3f, was %.3f; the turret's %.3f)",
        shared:getVertex(0).uvx, before, darkened:getVertex(0).uvx)
    Log.Info("ConstructsTurretLooksTest: %d meshes, %d triangles in all", #TurretLooks:looks() * #TurretLooks.FORMS,
        triangles)

    Log.Info("ConstructsTurretLooksTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return TurretLooksTest
