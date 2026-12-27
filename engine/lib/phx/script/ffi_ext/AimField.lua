local ffi = require('ffi')
local libphx = require('libphx').lib

-- The guns of many batteries in one call (physics/gun_batteries.rs declares the same structs and says what is what).
-- `inp` and `out` are laid out as `AimField:aim` has them (`AIM_*`, `OUT_*`, physics/aim_field.rs).
ffi.cdef [[
    typedef struct GunRow {
        RigidBody*           body;
        RigidBody const*     parent;
        RigidBody const*     target;
        TargetSurface const* surface;
        uint64_t             pointSeed;
        double               place[3];
        double               inp[34];
        double               out[29];
        double               distance;
        uint32_t             pointOnly, kind;
    } GunRow;

    typedef struct GunBattery {
        RigidBody const* ship;
        GunRow*          guns;
        AimField*        field;
        uint64_t         seed, step;
        double           time, amplitude, frequency, minFacing, dt;
        uint32_t         count, _pad;
    } GunBattery;

    void Guns_Place(GunBattery*, uint32_t);
    void Guns_Aim(GunBattery*, uint32_t);
]]

function onDef_AimField(t, mt)
    ---Moves the guns of `count` batteries (`GunBattery`, from 0) with their ships, each turned as its row says.
    ---@param batteries ffi.cdata*
    ---@param count integer
    t.PlaceGuns = function(batteries, count) libphx.Guns_Place(batteries, count) end

    ---Aims every gun of `count` batteries that has a target, and turns its body: what `aim` (or `point`) does for one.
    ---Each battery has a field of its own. The caller holds what the rows point to until the call returns.
    ---@param batteries ffi.cdata*
    ---@param count integer
    t.AimGuns = function(batteries, count) libphx.Guns_Aim(batteries, count) end
end
