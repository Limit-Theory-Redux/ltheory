# Gates as one body

A jump gate is one massive form round the mouth a ship flies through, in its faction's
[language](hull-skin.md). `GateBodies` builds it about its axis, z, its front toward −z; `GateHull`
finishes it with its mouth, the slots of its emitters and its far level.

## Families

| Family | Form |
|---|---|
| Halo | one heavy ring round the mouth, housings clamped over it |
| Crown | blades out of a ring, forward round the way in and back behind the mouth |
| Iris | crescents sweeping round the mouth, each closing in on the next |
| Frame | a frame of straight beams, a tower at each corner, buttresses behind |
| Gallery | rings one behind another with spars along them: a barrel to fly down |

`Config/Gen/Rulesets/Gates/GateBodies` holds the rules: `likes` (how much a form likes a family), each
family's settings, and what every gate has (its control tower, its plant, its beacons).

## Size and state

`size` (1 to 3) sets how large its detail is against the mouth. `state` changes the same design:
`building` leaves part of it open in scaffolding, `damaged` breaks an arc or two, `derelict` breaks more
and puts its lights out, `closed` shutters the mouth. Nothing stands nearer the axis than the mouth, but
the emitters' tips and a closed gate's shutters.

The rings of light before a gate take the same form (`HoloGuide`).

## Test and look

- `HullBodyTest`: every family in every form, and every style's gate in every state, is finite, within its
  triangle bounds and clear through its mouth.
- `LTHEORY_GATE_BODY=<Family>` builds every gate as one family.
- `Testbeds/ShipGenerators` with `LTHEORY_GALLERY_GATES=<size>` shows a style's gates in every state.
