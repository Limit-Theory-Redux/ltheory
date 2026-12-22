-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Math
---@field Bezier3 fun(x: number, y1: number, y2: number, y3: number): number
---@field Bezier4 fun(x: number, y1: number, y2: number, y3: number, y4: number): number
---@field Clamp fun(x: number, a: number, b: number): number
---@field Clamp01 fun(x: number): number
---@field ClampSafe fun(x: number, a: number, b: number): number
---@field ClampUnit fun(x: number): number
---@field ExpMap fun(x: number, p: number): number
---@field ExpMapSigned fun(x: number, p: number): number
---@field ExpMap1 fun(x: number): number
---@field ExpMap1Signed fun(x: number): number
---@field ExpMap2 fun(x: number): number
---@field ExpMap2Signed fun(x: number): number
---@field PowSigned fun(x: number, p: number): number
---@field Round fun(x: number): number
---@field Lerp fun(a: number, b: number, t: number): number
---@field Sign fun(x: number): number
Math = {}

---@param x number
---@param y1 number
---@param y2 number
---@param y3 number
---@return number
function Math.Bezier3(x, y1, y2, y3) end

---@param x number
---@param y1 number
---@param y2 number
---@param y3 number
---@param y4 number
---@return number
function Math.Bezier4(x, y1, y2, y3, y4) end

---@param x number
---@param a number
---@param b number
---@return number
function Math.Clamp(x, a, b) end

---@param x number
---@return number
function Math.Clamp01(x) end

---@param x number
---@param a number
---@param b number
---@return number
function Math.ClampSafe(x, a, b) end

---@param x number
---@return number
function Math.ClampUnit(x) end

---@param x number
---@param p number
---@return number
function Math.ExpMap(x, p) end

---@param x number
---@param p number
---@return number
function Math.ExpMapSigned(x, p) end

---@param x number
---@return number
function Math.ExpMap1(x) end

---@param x number
---@return number
function Math.ExpMap1Signed(x) end

---@param x number
---@return number
function Math.ExpMap2(x) end

---@param x number
---@return number
function Math.ExpMap2Signed(x) end

---@param x number
---@param p number
---@return number
function Math.PowSigned(x, p) end

---@param x number
---@return number
function Math.Round(x) end

---@param a number
---@param b number
---@param t number
---@return number
function Math.Lerp(a, b, t) end

---@param x number
---@return number
function Math.Sign(x) end
