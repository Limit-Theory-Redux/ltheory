-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Matrix
---@field Identity fun(): Matrix
---@field LookAt fun(pos: Vec3f, at: Vec3f, up: Vec3f): Matrix
---@field LookUp fun(pos: Vec3f, look: Vec3f, up: Vec3f): Matrix
---@field Perspective fun(degreesFovy: number, aspect: number, n: number, f: number): Matrix
---@field RotationX fun(rads: number): Matrix
---@field RotationY fun(rads: number): Matrix
---@field RotationZ fun(rads: number): Matrix
---@field Scaling fun(sx: number, sy: number, sz: number): Matrix
---@field SRT fun(sx: number, sy: number, sz: number, ry: number, rp: number, rr: number, tx: number, ty: number, tz: number): Matrix
---@field Translation fun(tx: number, ty: number, tz: number): Matrix
---@field YawPitchRoll fun(yaw: number, pitch: number, roll: number): Matrix
---@field FromBasis fun(x: Vec3f, y: Vec3f, z: Vec3f): Matrix
---@field FromPosRot fun(pos: Vec3f, rot: Quat): Matrix
---@field FromPosRotScale fun(pos: Vec3f, rot: Quat, scale: number): Matrix
---@field FromPosBasis fun(pos: Vec3f, x: Vec3f, y: Vec3f, z: Vec3f): Matrix
---@field FromQuat fun(q: Quat): Matrix
Matrix = {}

---@return Matrix
function Matrix:clone() end

---@param other Matrix
---@return boolean
function Matrix:equal(other) end

---@param other Matrix
---@return boolean
function Matrix:approximatelyEqual(other) end

---@return Matrix
function Matrix:inverse() end

---@return Matrix
function Matrix:inverseTranspose() end

---@param other Matrix
---@return Matrix
function Matrix:sum(other) end

---@return Matrix
function Matrix:transpose() end

function Matrix:iInverse() end

---@param scale number
function Matrix:iScale(scale) end

function Matrix:iTranspose() end

---@return Matrix
function Matrix.Identity() end

---@param pos Vec3f
---@param at Vec3f
---@param up Vec3f
---@return Matrix
function Matrix.LookAt(pos, at, up) end

---@param pos Vec3f
---@param look Vec3f
---@param up Vec3f
---@return Matrix
function Matrix.LookUp(pos, look, up) end

---@param degreesFovy number
---@param aspect number
---@param n number
---@param f number
---@return Matrix
function Matrix.Perspective(degreesFovy, aspect, n, f) end

---@param other Matrix
---@return Matrix
function Matrix:product(other) end

-- In-place product: `self = self * other` without allocating a new
-- Matrix. Used by the `_into` out-param matrix writers so the Lua
-- side can reuse a persistent scratch matrix per entity.
---@param other Matrix
function Matrix:iProduct(other) end

---@param rads number
---@return Matrix
function Matrix.RotationX(rads) end

---@param rads number
---@return Matrix
function Matrix.RotationY(rads) end

---@param rads number
---@return Matrix
function Matrix.RotationZ(rads) end

---@param sx number
---@param sy number
---@param sz number
---@return Matrix
function Matrix.Scaling(sx, sy, sz) end

---@param sx number
---@param sy number
---@param sz number
---@param ry number
---@param rp number
---@param rr number
---@param tx number
---@param ty number
---@param tz number
---@return Matrix
function Matrix.SRT(sx, sy, sz, ry, rp, rr, tx, ty, tz) end

---@param tx number
---@param ty number
---@param tz number
---@return Matrix
function Matrix.Translation(tx, ty, tz) end

---@param yaw number
---@param pitch number
---@param roll number
---@return Matrix
function Matrix.YawPitchRoll(yaw, pitch, roll) end

---@param x Vec3f
---@param y Vec3f
---@param z Vec3f
---@return Matrix
function Matrix.FromBasis(x, y, z) end

---@param pos Vec3f
---@param rot Quat
---@return Matrix
function Matrix.FromPosRot(pos, rot) end

---@param pos Vec3f
---@param rot Quat
---@param scale number
---@return Matrix
function Matrix.FromPosRotScale(pos, rot, scale) end

---@param pos Vec3f
---@param x Vec3f
---@param y Vec3f
---@param z Vec3f
---@return Matrix
function Matrix.FromPosBasis(pos, x, y, z) end

---@param q Quat
---@return Matrix
function Matrix.FromQuat(q) end

---@return Quat
function Matrix:toQuat() end

function Matrix:print() end

---@return string
function Matrix:toString() end
