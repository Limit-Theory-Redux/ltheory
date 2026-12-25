#ifndef include_material_id
#define include_material_id

// What a surface is made of, as the G-buffer holds it (include/deferred).
const float Material_SIZE       = 8.0;

const float Material_Diffuse = 0.0 / Material_SIZE;  // rock, ore: a dielectric
const float Material_Metal   = 1.0 / Material_SIZE;  // bare metal: a conductor, reflecting in its own colour
const float Material_Ice     = 2.0 / Material_SIZE;
const float Material_NoShade = 3.0 / Material_SIZE;  // lit by itself: its albedo is its light
const float Material_Paint   = 4.0 / Material_SIZE;  // paint over metal: a dielectric coat

#endif
