#ifndef include_asteroid_instance
#define include_asteroid_instance

/* -- Instanced procedural asteroids' per-draw block (group 2) -----------------
   Written for each variant's draw of a belt (AsteroidBeltRenderer, `pass:alloc`)
   and read by both stages: vertex/wvp_instanced_asteroid places the rocks,
   fragment/material/asteroid_proc_instanced shades them. The first block of
   group 2.
     originRelEye  the belt's origin relative to the eye
     spinClock     x seconds into the spin cycle (AsteroidSpinSystem.clock)
     surfA..E      the variant's surface (AsteroidProcMesh.writeSurface)
     veinXform     the variant's mesh in its vein volume: xyz centre, w scale
     oreLooks      the ores' looks by AsteroidOre look index (Config.gen.asteroids.ore.looks,
                   AsteroidOre.writeLooks), three each: the ore mineral's colour (a vein's
                   bulk) and w 1 for a metal; the stain's colour and strength; the gangue
                   through the veins
----------------------------------------------------------------------------- */

#define AS_ORE_LOOKS 8

#group 2
layout(std140) uniform InstanceParams {
  vec3 originRelEye;
  vec4 spinClock;
  vec4 surfA;
  vec4 surfB;
  vec4 surfC;
  vec4 surfD;
  vec4 surfE;
  vec4 veinXform;
  vec4 oreLooks[24];
};

#endif
