-- AUTO GENERATED. DO NOT MODIFY!
-- LodMesh ---------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct LodMesh {} LodMesh;
    ]]

    return 1, 'LodMesh'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local LodMesh

    do -- C Definitions
        ffi.cdef [[
            void     LodMesh_Free       (LodMesh*);
            LodMesh* LodMesh_Create     ();
            LodMesh* LodMesh_FromMesh   (Mesh const* mesh, float lod1Dist, float lod1Ratio, float lod2Dist, float lod2Ratio);
            LodMesh* LodMesh_Clone      (LodMesh const*);
            void     LodMesh_Add        (LodMesh*, Mesh* mesh, float distanceMin, float distanceMax);
            Mesh*    LodMesh_Get        (LodMesh*, float distanceSquared);
            uint32   LodMesh_LevelCount (LodMesh const*);
        ]]
    end

    do -- Global Symbol Table
        LodMesh = {
            Create     = function()
                local _instance = libphx.LodMesh_Create()
                return Core.ManagedObject(_instance, libphx.LodMesh_Free)
            end,
            FromMesh   = function(mesh, lod1Dist, lod1Ratio, lod2Dist, lod2Ratio)
                local _instance = libphx.LodMesh_FromMesh(mesh, lod1Dist, lod1Ratio, lod2Dist, lod2Ratio)
                return Core.ManagedObject(_instance, libphx.LodMesh_Free)
            end,
        }

        if onDef_LodMesh then onDef_LodMesh(LodMesh, mt) end
        LodMesh = setmetatable(LodMesh, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('LodMesh')
        local mt = {
            __index = {
                clone      = function(self)
                    local _instance = libphx.LodMesh_Clone(self)
                    return Core.ManagedObject(_instance, libphx.LodMesh_Free)
                end,
                add        = function(self, mesh, distanceMin, distanceMax)
                    ffi.gc(mesh, nil)
                    libphx.LodMesh_Add(self, mesh, distanceMin, distanceMax)
                end,
                get        = function(self, distanceSquared)
                    local _instance = libphx.LodMesh_Get(self, distanceSquared)
                    return Core.ManagedObject(_instance, libphx.Mesh_Free)
                end,
                levelCount = libphx.LodMesh_LevelCount,
            },
        }

        if onDef_LodMesh_t then onDef_LodMesh_t(t, mt) end
        LodMesh_t = ffi.metatype(t, mt)
    end

    return LodMesh
end

return Loader
