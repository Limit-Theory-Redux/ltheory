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
     smoothValueNoise3(base, q, salt)  0..1, smoother still (quintic: no grid shows)
     valueNoise1(x, row, salt)      0..1, smooth along a line, a line for each `row`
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

// The cell `c`'s eight corners blended by the weights `f` (0..1 along each axis).
float latticeBlend(ivec3 c, vec3 f, uint salt) {
    float a = mix(latticeValue(c, salt),                   latticeValue(c + ivec3(1, 0, 0), salt), f.x);
    float b = mix(latticeValue(c + ivec3(0, 1, 0), salt),  latticeValue(c + ivec3(1, 1, 0), salt), f.x);
    float d = mix(latticeValue(c + ivec3(0, 0, 1), salt),  latticeValue(c + ivec3(1, 0, 1), salt), f.x);
    float e = mix(latticeValue(c + ivec3(0, 1, 1), salt),  latticeValue(c + ivec3(1, 1, 1), salt), f.x);
    return mix(mix(a, b, f.y), mix(d, e, f.y), f.z);
}

float valueNoise1(float x, int row, uint salt) {
    float fl = floor(x);
    float f = x - fl;
    ivec3 c = ivec3(int(fl), row, 0);
    return mix(latticeValue(c, salt), latticeValue(c + ivec3(1, 0, 0), salt), f * f * (3.0 - 2.0 * f));
}

float valueNoise3(ivec3 base, vec3 q, uint salt) {
    vec3 fl = floor(q);
    vec3 f = q - fl;
    return latticeBlend(base + ivec3(fl), f * f * (3.0 - 2.0 * f), salt);
}

// As valueNoise3, smoothed with the quintic: its slope and curve both continuous across the
// cells, so no grid shows in soft media seen up close.
float smoothValueNoise3(ivec3 base, vec3 q, uint salt) {
    vec3 fl = floor(q);
    vec3 f = q - fl;
    return latticeBlend(base + ivec3(fl), f * f * f * (f * (f * 6.0 - 15.0) + 10.0), salt);
}

#endif
