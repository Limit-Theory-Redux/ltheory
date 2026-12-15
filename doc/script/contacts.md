# Contacts and the contact index

A *contact* is whatever a fight must notice: a ship, a station, a drone, anything that can be
sensed, chosen as a target, or hit. A contact is an entity with a `Targetable` component and a
position.

## The contact index

`ContactIndex` (`Modules/Constructs/Systems/ContactIndex.lua`) holds one row for each contact.
The systems that look for targets, pick enemies or feed shots ask the index; none of them scans
the registry on its own.

A row holds:

- the entity, its id and its `Health`;
- its `Targetable`'s team and size class, and whether the target is on;
- its position, its velocity and its radius;
- `source`, the provider its position came from.

The index reads the rows again on the first question after a change. A change is either a physics
step (`Physics.StepsTaken`) or a `Targetable` added or removed (`Registry:changesOf`). Every
reader between two steps sees the same rows, and a step's rows are read only once, however many
systems ask. A list or row the index has handed out stays as it was when the index reads again;
readers do not change them.

A `Targetable` turned on or off, or given another team, is seen after the next step. A system that
moves a contact outside a physics step, and needs the move seen at once, calls `invalidate`.

### Position providers

A row's position comes from the first provider the entity has:

1. `body`: its `RigidBody`'s physics body, for a construct in the scene.
2. `virtual`: its `VirtualBodyComponent`, for a ship kept as data ([Presence](presence.md)).
3. `field`: its `FieldBodyComponent`, for an entity that stands for an item in a field (a shot in a
   `ShotField`). The row takes the item's position and velocity, and its radius from the component.

An entity with a `Targetable` and none of these providers is no contact. Each reader keeps its own filter
on top. For example, the shot field takes only contacts with a body, and a captain in the scene
passes over virtual ships.

### Field handles

A field keeps its items in slots and reuses a slot once its item is removed. So a slot alone can name
the wrong item later. Each slot therefore has a generation, counted up whenever its item is removed,
and a handle is the slot together with that generation. `ShotField:getGeneration(slot)` gives the
generation for a new handle, and `isCurrent(slot, generation)` tells whether the handle still names
an item in flight.

A `FieldBodyComponent` holds the field and a handle. Once the handle is stale, the component reads
nothing and the entity is no contact; whoever made the entity destroys it.

### Questions

- `all()`: every row, in the registry's order.
- `get(id)`: one entity's row.
- `visit(x, y, z, range, fn)`: calls `fn(row, d2)` for every row nearer than `range`, in no set order.
- `within(from, range, accept, max)`: the rows `accept` takes, nearest first, at most `max`.
- `nearest(from, range, accept)`: the nearest row `accept` takes, and its distance.

`within` and `nearest` break ties by id, so the same rows always give the same answer, whatever the
registry's order.

A uniform grid answers the range questions. It visits only the cells the range covers; a range that
covers more cells than there are rows scans the rows instead. The grid's keys wrap, so the grid
needs no bounds. Two far cells that share a key only cost each other a distance test.

## Readers

- `ProjectileSystem:refreshContacts`: the shot field's contacts, and the contacts beams sweep.
- `CombatAgentSystem`: the nearest ship a rule accepts, and the enemy a captain picks.
- `DroneSystem`: the hostiles near a carrier.
- `AIWeaponSystem`: a battery's candidates when neither its state nor a coordinator gives any.
- `FlightPointer`: the ship or station under the pointer.

`SensorSystem` scans `SensorSignature` on its own.

`ContactIndexTest` checks the rows and the answers against a plain scan of the registry in a running
game. It also counts the reads per physics step, and checks that an entity on a field handle is a
contact until the handle goes stale. `shot_field.rs` tests the handles themselves.
