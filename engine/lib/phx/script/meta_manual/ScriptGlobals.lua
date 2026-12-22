-- Manual LuaLS type definitions for script-level helper types and globals not
-- covered by Globals.lua (DrawBlockData, Collision).
-- Kept in meta_manual/ so luajit_ffi_gen never overwrites them.

---@meta

---@class (exact) DrawBlockData
---@field mWorld table<integer, number>
---@field mWorldIT table<integer, number>
---@field drawUser table<integer, number>

---@class (exact) Collision
---@overload fun(): Collision
Collision = {}
