-- Manual LuaLS type definitions for script-level helper types and globals not
-- covered by Globals.lua (DrawBlockData, Collision, Gen).
-- Kept in meta_manual/ so luajit_ffi_gen never overwrites them.

---@meta

---@class DrawBlockData
---@field mWorld table<integer, number>
---@field mWorldIT table<integer, number>
---@field drawUser table<integer, number>

---@class Collision
---@overload fun(): Collision
Collision = {}

---@class GenPrimitive
---@field Billboard fun(x0: number, y0: number, x1: number, y1: number): Mesh
---@field IcoSphere fun(subdivisions: integer, radius?: number): Mesh
---@field Box fun(sx?: number, sy?: number, sz?: number): Mesh

---@class GenGlobal
---@field Primitive GenPrimitive
---@field [string] any
Gen = {}
