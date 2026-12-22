---@class (exact) Camera
---@field x number
---@field y number
---@field sx number
---@field sy number
---@field pos Position
---@field rot Quat
---@field posT Position
---@field rotT Quat
---@field posOffset Position
---@field rotOffset Quat
---@field zNear number
---@field zFar number
---@field mView Matrix
---@field mProj Matrix
---@field mViewInv Matrix
---@field mProjInv Matrix
---@field starDir Vec3f
---@field get fun(): Camera
---@overload fun(): Camera
local Camera = Class("Camera", function(self)
    self.x         = 0
    self.y         = 0
    self.sx        = 1
    self.sy        = 1
    self.pos       = Position()
    self.rot       = Quat.Identity()
    self.posT      = Position()
    self.rotT      = Quat.Identity()
    self.posOffset = Position()
    self.rotOffset = Quat.Identity()
    self.zNear     = GameState.render.zNear
    self.zFar      = GameState.render.zFar
    self.mView     = Matrix.Identity()
    self.mProj     = Matrix.Identity()
    self.mViewInv  = Matrix.Identity()
    self.mProjInv  = Matrix.Identity()
    self.starDir   = Vec3f(0, 1, 0)
end)

---@type Camera[]
local stack = {}

---Set the star (primary light) direction used by the Camera UBO
---@param dir Vec3f Star direction vector
function Camera:setStarDir(dir)
    self.starDir = dir
end

---Get the current star direction
---@return Vec3f dir Current star direction
function Camera:getStarDir()
    return self.starDir
end

function Camera:beginDraw()
    self:push()
    self:refreshMatrices()

    local sd = self.starDir
    Renderer:updateCameraUbo(
        self.mView, self.mProj,
        0.0, 0.0, 0.0,
        sd.x, sd.y, sd.z
    )
end

function Camera:endDraw()
    self:pop()
end

---@param pos Position
---@param rot Quat
function Camera:lerpFrom(pos, rot)
    self.posOffset = pos + self.posT:inverse()
    self.rotOffset = rot * self.rotT:inverse()
end

function Camera:cancelLerp()
    self.posOffset = Position.Identity()
    self.rotOffset = Quat.Identity()
end

---@param dt number
function Camera:lerp(dt)
    ---@type number
    local f = 1.0 - exp(-10.0 * dt)
    self.posOffset:ilerp(Position.Identity(), f)
    self.rotOffset:iLerp(Quat.Identity(), f)
end

-- Fundamental Transformations -------------------------------------------------
-- NOTE : These are all for *positions* not *directions*
-- NOTE : 'window' means the OpenGL window
-- NOTE : 'screen' means the camera widget, which may be offset and resized within the window

---@param wnd Vec2f
---@return Vec2f
function Camera:windowToScreen(wnd)
    local ss = Vec2f()
    ss.x = wnd.x - self.x
    ss.y = wnd.y - self.y
    return ss
end

---@param ss Vec2f
---@return Vec3f
function Camera:screenToNDC(ss)
    local ndc = Vec3f()
    ndc.x = 2.0 * ss.x / self.sx - 1.0
    ndc.y = -(2.0 * ss.y / self.sy - 1.0)
    ndc.z = -1.0
    return ndc
end

-- BUG : ndc.z = 1 gives NaNs when zNear == 0.1 and zFar == 1e7. Expect 0.1
-- BUG : ndc.z = 1 gives 9,586,980 when zNear == 10 and zFar == 1e7. Expect 10,000,000
---@param ndc Vec3f
---@return Vec3f
function Camera:ndcToView(ndc)
    local vs4 = self.mProjInv:mulVec(Vec4f(ndc.x, ndc.y, ndc.z, 1.0))
    local vs  = vs4:divs(vs4.w):toVec3f()
    return vs
end

---@param vs Vec3f
---@return Position
function Camera:viewToWorld(vs)
    local ws = self.mViewInv:mulPoint(vs) + self.pos
    return ws
end

---@param ws Position
---@return Vec3f
function Camera:worldToView(ws)
    local vs = self.mView:mulPoint(ws:relativeTo(self.pos))
    return vs
end

---@param vs Vec3f
---@return Vec3f, number
function Camera:viewToNDC(vs)
    local ndc4 = self.mProj:mulVec(Vec4f(vs.x, vs.y, vs.z, 1.0))
    local ndc  = ndc4:divs(ndc4.w):toVec3f()
    return ndc, Math.Sign(ndc4.w)
end

---@param ndc Vec3f
---@return Vec2f
function Camera:ndcToScreen(ndc)
    local ss = Vec2f()
    ss.x = self.sx * (ndc.x + 1.0) / 2.0
    ss.y = self.sy * (-ndc.y + 1.0) / 2.0
    return ss
end

---@param ss Vec2f
---@return Vec2f
function Camera:screenToWindow(ss)
    local wnd = Vec2f()
    wnd.x = ss.x + self.x
    wnd.y = ss.y + self.y
    return wnd
end

--------------------------------------------------------------------------------

-- Helper Transformations ------------------------------------------------------
-- NOTE : These are all for *positions* not *directions*

---@class (exact) LegacyScreenRectEntity
---@field getBoundingBoxLocal fun(self: LegacyScreenRectEntity): Box3f
---@field toWorld fun(self: LegacyScreenRectEntity, p: Vec3f): Position

-- OPTIMIZE : Creating a table is maybe not so great
---@param entity LegacyScreenRectEntity
---@return number, number, number, number
function Camera:entityToScreenRect(entity)
    local box = entity:getBoundingBoxLocal()
    local points = {
        Vec3f(box.lowerx, box.lowery, box.lowerz),
        Vec3f(box.upperx, box.lowery, box.lowerz),
        Vec3f(box.lowerx, box.uppery, box.lowerz),
        Vec3f(box.upperx, box.uppery, box.lowerz),
        Vec3f(box.lowerx, box.lowery, box.upperz),
        Vec3f(box.upperx, box.lowery, box.upperz),
        Vec3f(box.lowerx, box.uppery, box.upperz),
        Vec3f(box.upperx, box.uppery, box.upperz),
    }

    ---@type number, number, number, number
    local xMin, yMin, xMax, yMax = math.huge, math.huge, -math.huge, -math.huge
    for i = 1, #points do
        local ws   = entity:toWorld(points[i])
        local vs   = self:worldToView(ws)
        local ndc  = self:viewToNDC(vs)
        local ss   = self:ndcToScreen(ndc)

        if ss.x < xMin then xMin = ss.x end
        if ss.y < yMin then yMin = ss.y end
        if ss.x > xMax then xMax = ss.x end
        if ss.y > yMax then yMax = ss.y end
    end

    return xMin, yMin, xMax - xMin, yMax - yMin
end

---@param ndc Vec3f
---@param length number
---@return Ray
function Camera:ndcToRay(ndc, length)
    ndc.z = 0.9
    local vs = self:ndcToView(ndc)
    local ws = self:viewToWorld(vs)

    -- NOTE : Calculate dir in View Space to avoid catastrophic cancellation
    ndc.z = 0.99
    local vs_p1 = self:ndcToView(ndc)
    local vs_dir = vs_p1 - vs

    -- NOTE: We now need to test inputs to normalize() to prevent near-zero inputs
    ---@type Vec3f
    local dir = self.mViewInv:mulDir(vs_dir)
    if dir:length() >= 0.00000001 then
        dir = dir:normalize()
    end

    return Ray(ws.x, ws.y, ws.z, dir.x, dir.y, dir.z, 0, length)
end

---@param length number
---@return Ray
function Camera:mouseToRay(length)
    local mp  = Input:mouse():position()
    local ss  = self:windowToScreen(mp)
    local ndc = self:screenToNDC(ss)
    local ray = self:ndcToRay(ndc, length)
    return ray
end

-- NOTE : NDC.z is +/- 1, indicating in front or behind the near plane.
---@param ws Position
---@return Vec3f
function Camera:worldToNDC(ws)
    local vs     = self:worldToView(ws)
    local ndc, w = self:viewToNDC(vs)
    ndc.z        = w
    return ndc
end

--------------------------------------------------------------------------------

function Camera:refreshMatrices()
    self.pos = self.posOffset + self.posT
    self.rot = self.rotOffset * self.rotT

    -- View matrix has the "position" at (0,0,0), as all world matrices are offset by self.pos.
    self.mViewInv = Matrix.FromPosRot(Vec3f.Identity(), self.rot)
    self.mView = self.mViewInv:inverse()

    self.mProj = Matrix.Perspective(
        GameState.render.fov,
        self.sx / self.sy,
        self.zNear,
        self.zFar)
    self.mProjInv = self.mProj:inverse()
end

---@param x number
---@param y number
---@param sx number
---@param sy number
function Camera:setViewport(x, y, sx, sy)
    self.x = x
    self.y = y
    self.sx = sx
    self.sy = sy
end

---@return Camera
function Camera.get()
    return stack[#stack]
end

function Camera:pop()
    stack[#stack] = nil
end

function Camera:push()
    stack[#stack + 1] = self
end

function Camera:warp() end

return Camera
