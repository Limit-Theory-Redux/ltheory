# Security

`ThreatSystem` keeps danger where incidents happen: a threat value per station, and hotspots in the
lanes and fields between stations, where traders and miners are caught, with the attackers seen
there. The security projects (`SecurityProjectSystem`, [projects](projects.md)) post the jobs that
answer it: a defense or a sweep at a hotspot, a patrol round a threatened station, an escort for a
laden ship through danger, a bounty on an attacker. Captains weigh the danger along a job's way, and
each faction keeps a defense fleet out of a share of its earnings. All the steps below are done.

Security should follow where the danger is, answer it by what is known about it, and be something a
faction plans for, because its ships and stations are expensive.

## Danger

Danger is kept where incidents happen, not only at stations. `ThreatSystem` keeps **hotspots**:

- An incident (a hit on a ship, a raid, a ship destroyed) adds danger to the hotspot within
  `hotspotRadius` of it, or starts one there. A hotspot's danger halves every `halfLifeS`; it goes
  when its danger falls below a floor.
- A hotspot remembers its **attackers**: who struck, where and when they were last seen (an attack
  shows its attacker; a sensor contact would too).
- A station's threat is kept beside them, as before (incidents near it), so station patrols keep working.
- Every job that flies somewhere can read the danger along its way (the hotspots its legs pass), so
  a captain weighs it (below).

## Security jobs

The job board posts, by what is known:

| Job | When | What the ship does | Pay |
|---|---|---|---|
| **Defense** | an attacker seen within `defenseWindowS` | flies at once to it and engages it | high, short |
| **Sweep** | a hotspot's danger over `sweepDanger`, no attacker seen now | searches the hotspot (a pattern round it), engages hostiles found | by danger |
| **Patrol** | a station's threat over `minThreat` | guards the station in a wing (as today) | by threat |
| **Escort** | a laden ship's route crosses a hotspot | flies with it to its destination | by cargo value and danger |

Each is paid by the faction whose assets the danger touches (the victims' faction; a station's own
account for its patrol), within what it can afford.

## Captains weigh danger

A trade, mining or salvage job whose legs cross hotspots carries their danger: a captain's planner
lowers its score by the danger times the captain's caution (bolder captains, and armed ships, mind
it less), so traffic avoids dangerous fields until they are swept, and a station that needs goods
through danger pays more for them (its freight fee).

## Faction defense

A faction protects its assets with a fleet of its own, sized by what it can pay:

- **Budget**: a share of the faction's earnings (its stations' and ships') goes to defense upkeep: what it
  expects to lose at its stations' lawlessness (`Lawlessness.defenseFor`, 1 % to 10 %). It starts from its
  history's and closes a tenth of the gap each fleet interval, so fighters are hired as raids go on and let
  go as they stop. Each fighter costs its upkeep a second.
- **Standing fleet**: ships stationed at its most valuable stations (by what they hold and earn),
  guarding them without being hired.
- **Patrol fleet**: ships flying the lanes and fields its traffic uses most, sweeping hotspots.
- The faction buys fighters for the fleet while the budget allows, and stops replacing losses when
  it no longer does. Hired security jobs fill the gaps the fleet leaves.
- **Battle group**: a budget that pays for one keeps a capital ship with its escorts and fighters
  at the faction's naval base, as one wing under its admiral ([projects](projects.md#battle-groups),
  [factions](factions.md#in-peace)).

## Steps

1. Hotspots in `ThreatSystem` (incidents, danger, decay, attackers; `getHotspots`, `dangerAlong`), listed
   in the economy sim's summary. Done.
2. Defense and Sweep jobs on the board (`getSweeps`), planned (`JobPlanner.Kind.Sweep`, the hotspot a
   place among the rocks) and flown as a patrol round the hotspot or the attacker's last sighting,
   paid at the end by the owner of the ship the hotspot hurt last (a faction's leader holds its
   treasury). Done: in a 2 h economy sim the faction's fighters fly defense and sweep jobs.
3. Danger in the planner's scoring of trade, mining and salvage: a job's score over 1 plus the danger
   of the hotspots within `hotspotRadius` of its legs times the captain's caution (`dangerCaution`,
   `armedDangerCaution` for an armed ship), scaled by the captain's caution trait (a quarter of it
   for the boldest, one and three quarters for the most cautious). Done.
4. Faction defense budget (`SpawnerSystem:defenseFleetOf`: `defenseShare` of the faction's earnings
   over `fighterUpkeepPerHour`, upkeep booked as `defense`), fighters bought first; a standing guard
   job at each faction's most earning station for its own fighters (`guardPayout`, no hired ship
   called for); the patrol fleet is its fighters taking the sweeps. Done.
5. Escort jobs (an Escort project from `SecurityProjectSystem`, `HireEscort`): an unarmed ship flying cargo to its buyer through
   `escortDanger` or more (`ThreatSystem:dangerAlong`) posts one escort, paid by its owner out of the
   cargo's value (`escortShare` per unit of danger, at most `escortMax` and `escortBudgetShare` of
   the balance). Armed ships of a faction not hostile to it take it (a `Sweep` record with Defense 2,
   the ward a place among the rocks); the escort follows its ward (`CombatTask.Escort`), engages
   hostiles within `guardRange` of it and drives raiders off, and is paid when the ward reaches its
   buyer. Done.
