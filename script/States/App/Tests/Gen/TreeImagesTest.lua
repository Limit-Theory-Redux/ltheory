-- The trees planets' are drawn with (`TreeImages`), grown and drawn from all sides:
-- - each kind is grown the same twice, with branches (but a fern) and sprays, all of it inside its ball, its foot on
--   the ground;
-- - each of its views shows it (its coverage), none past its view's edge;
-- - a spray's picture covers a fair share of its square.
-- LTHEORY_TREES=<directory> saves the pictures there.
local Application = require('States.Application')
local TreeGrowth  = require('Modules.CelestialObjects.TreeGrowth')
local TreeImages  = require('Modules.CelestialObjects.TreeImages')

---@class TreeImagesTest: Application
local TreeImagesTest = Subclass('TreeImagesTest', Application)

-- As include/tree_images.
local VIEWS, FRAME, SPRAY, SPRAY_ROW = 8, 128, 512, 2048
-- The share of a view a tree covers: a slim one's least, the fullest one's most.
local LEAST, MOST = 0.03, 0.75

function TreeImagesTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function TreeImagesTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("TreeImagesTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("TreeImagesTest: FAILED: %s", text)
    end
end

---The mean coverage of the rectangle at `x`, `y` of the pictures, and the most within `edge` texels of its border.
local function coverage(look, x, y, side, edge)
    local bytes = Renderer:readSync(look:view(), x, y, side, side, TexFormat.RGBA32F)
    bytes:rewind()
    local sum, atEdge = 0, 0
    for j = 0, side - 1 do
        for i = 0, side - 1 do
            local _, _, _, c = bytes:readF32(), bytes:readF32(), bytes:readF32(), bytes:readF32()
            sum = sum + c
            if i < edge or j < edge or i >= side - edge or j >= side - edge then atEdge = math.max(atEdge, c) end
        end
    end
    return sum / (side * side), atEdge
end

function TreeImagesTest:run()
    for k, kind in ipairs(TreeGrowth.KINDS) do
        local tree, again = TreeGrowth.grow(k), TreeGrowth.grow(k)
        local same = #tree.branches == #again.branches and #tree.sprays == #again.sprays
        local outside, lowest = 0, math.huge
        for i, s in ipairs(tree.sprays) do
            local t = again.sprays[i]
            same = same and t.x == s.x and t.ay == s.ay and t.length == s.length
            local x, y, z = s.x + s.ax * s.length, s.y + s.ay * s.length - 0.5, s.z + s.az * s.length
            if math.sqrt(x * x + y * y + z * z) > tree.radius then outside = outside + 1 end
        end
        for _, b in ipairs(tree.branches) do lowest = math.min(lowest, b.ay) end
        self:check(same and #tree.sprays > 0 and outside == 0 and (kind.fronds or lowest == 0),
            "a %s has %d branches and %d sprays, in a ball of %.2f",
            kind.name, #tree.branches, #tree.sprays, tree.radius)
    end

    TreeImages.finish()
    local look, form = TreeImages.pictures()
    for k, kind in ipairs(TreeGrowth.KINDS) do
        local least, most, atEdge = 1, 0, 0
        local x0, y0 = ((k - 1) % 4) * VIEWS * FRAME, math.floor((k - 1) / 4) * VIEWS * FRAME
        for v = 0, VIEWS * VIEWS - 1 do
            local mean, edge = coverage(look, x0 + v % VIEWS * FRAME, y0 + math.floor(v / VIEWS) * FRAME, FRAME, 2)
            least, most, atEdge = math.min(least, mean), math.max(most, mean), math.max(atEdge, edge)
        end
        self:check(least > LEAST and most < MOST and atEdge == 0, "a %s covers %.3f to %.3f of its views (edge %.2f)",
            kind.name, least, most, atEdge)
    end
    for s = 0, 7 do
        local mean = coverage(look, s * SPRAY, SPRAY_ROW, SPRAY, 0)
        self:check(mean > 0.12 and mean < 0.8, "spray %d covers %.2f of its picture", s, mean)
    end
    local dir = os.getenv("LTHEORY_TREES")
    if dir then
        look:save(dir .. "/look.png")
        form:save(dir .. "/form.png")
    end
end

function TreeImagesTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame ~= 3 then return end
    self:run()
    Log.Info("TreeImagesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return TreeImagesTest
