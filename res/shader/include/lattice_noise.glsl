#ifndef include_lattice_noise
#define include_lattice_noise

/* -- Lattice value noise ---------------------------------------------------------
   3D value noise on an integer lattice that can sit far from the origin: the
   cell the point is in is `base` plus floor(q), so a caller keeps `q` small
   (a fraction of a cell round the eye, say) and the lattice offset exact.
   `salt` picks an independent field.

   Usage: #include lattice_noise
     latticeValue(cell, salt)       0..1, one value per cell
     valueNoise3(base, q, salt)     0..1, smooth between the cells
----------------------------------------------------------------------------- */

// One integer hash of the cell's combined key.
float latticeValue(ivec3 c, uint salt) {
    uint x = (uint(c.x) * 73856093u) ^ (uint(c.y) * 19349663u) ^ (uint(c.z) * 83492791u) ^ salt;
    x ^= x >> 16u;
    x *= 0x7feb352du;
    x ^= x >> 15u;
    x *= 0x846ca68bu;
    x ^= x >> 16u;
    return float(x >> 8u) * (1.0 / 16777216.0);
}

float valueNoise3(ivec3 base, vec3 q, uint salt) {
    vec3 fl = floor(q);
    vec3 f = q - fl;
    f = f * f * (3.0 - 2.0 * f);
    ivec3 c = base + ivec3(fl);
    float a = mix(latticeValue(c, salt),                   latticeValue(c + ivec3(1, 0, 0), salt), f.x);
    float b = mix(latticeValue(c + ivec3(0, 1, 0), salt),  latticeValue(c + ivec3(1, 1, 0), salt), f.x);
    float d = mix(latticeValue(c + ivec3(0, 0, 1), salt),  latticeValue(c + ivec3(1, 0, 1), salt), f.x);
    float e = mix(latticeValue(c + ivec3(0, 1, 1), salt),  latticeValue(c + ivec3(1, 1, 1), salt), f.x);
    return mix(mix(a, b, f.y), mix(d, e, f.y), f.z);
}

#endif
