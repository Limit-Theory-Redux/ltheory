# People

The `People` module (`script/Modules/People`): the NPCs who man ships (and, later, stations), who
decide for them, and what they live through. Every AI ship is manned; none decides for itself.

The deep parts of their lives are switched on their own in `Config.game.people`, all off by default:
`provisions` (crews eat, below), `morale` (what happens to people moves their morale and opinions and
is remembered: "What happens to people") and `wages` (crews are paid a share of their post's earnings
and spend their savings at settlements: "Employment and independents"). Off, people still have posts,
roles, command, careers and traits.

## A person

A person is an entity (`NpcEntity`) of its own, apart from any ship:

- `PersonComponent`: their name, the year they were born and the system they come from (where known), their traits (values by trait id, `TraitDefs`) and their morale
  (0 to 1). A captain's caution weighs danger in the job planner (`JobPlanner`) and makes an owner
  hire before risking its own ships (`ProjectMethods`); aggression, caution, discipline and morale
  shift how a captain fights (`CombatTacticsSystem`).
- `CareerComponent`: who employs them (an entity with an account, such as a faction's leader; none
  for a self-employed owner), the posts they held (`history`), their experience by activity
  ("trade", "mining", "patrol", "raid", "war") and what they were paid.
- `MemoryComponent`: the events they lived through that count, and an opinion (-1 to 1) of each
  person, faction or other entity an event was about.
- A wallet (`PlayerBankAccount`), and a `FactionMembershipComponent` when they belong to a faction.

The player is one of them ([player.md](player.md#the-player)): `PeopleManager:embody` puts a person on their entity,
and another when they die and [go on as someone else](player.md#when-your-ship-is-lost).

## Posts, roles and command

A **post** is anything people serve on: a ship now, a station later. Its `CrewComponent` lists its
members and their roles and names its commander; each member's `AssignmentComponent` names the post
and the role. `PeopleManager` keeps the two in step (`assign`, `unassign`, `promote`).

Roles are data (`Shared/Definitions/CrewRoleDefs.lua`): a name, whether the role commands, a rank
(who takes over when command falls vacant) and a share of the post's earnings. A ship kind lists the
roles aboard (`ShipKindDefs.crew`): a hauler a captain, a mate and a hand; a fighter a captain alone.

The **commander decides**. The component types registered with
`PeopleManager:registerCommandComponent` live on the commander, not on the post: the economy's AI
(`EconomyAgentComponent`) is one, so `EconomyAgentSystem` runs the people who command ships, each
choosing jobs for the ship they command. When command passes (`setCommander`: a promotion, the
commander leaving or dying, later a mutiny), those components move to the new commander, and the
crew learn of it. Code that wants a ship's AI asks `PeopleManager:commandOf(ship, componentType)`.
Navigation orders, dockings and a ship's fight controller (`CombatAgentComponent`) stay on the ship:
they are how it is flown, not who decides.

A captain can lead a **fleet** as well as their ship: an admiral ([factions.md](factions.md#admirals)) holds the
fleet's command (`AdmiralComponent`) on their own person and gives its other captains orders. Who that is follows
from their career: experience of "war" counts the ships theirs destroyed.

## Employment and independents

- A **faction's ship** is owned by the faction's leader, whose account it trades from. Its crew are
  the leader's employees: each is paid their role's share of what the ship earns
  (`PeopleManager:reportEarnings`, which also adds experience). When a faction buys a ship
  (`SpawnerSystem`), it first hires people it has on its books but on no post, such as the crew of a
  lost ship, and makes new ones only for the roles left.
- An **independent** ship is owned by its captain (`PeopleManager:manIndependent`): it trades from
  the captain's wallet, and the captain employs and pays the rest of the crew. An independent has no
  faction: it is neutral to the factions, hostile to marauders, and its weapons' team is
  `FactionManager.INDEPENDENT_TEAM`. Star systems plan a few (`EconomyDefaults.independents`). One in an armed ship may
  take [service with a realm](careers.md#in-a-realms-service) at war.

## What happens to people

Events are data (`Shared/Definitions/LifeEventDefs.lua`): each moves a person's morale and their
opinion of the event's subject, and the ones that count are remembered.
`PeopleManager:experience` reports one; `CrewSystem` reports what the world does to them:

- a ship or station destroyed: each of its people may die (`Config.game.people.deathChance`); the others lose it
  (`ShipLost`, toward their employer) and are free for a new post with the same employer, which picks the best for
  it ([careers.md](careers.md));
- a ship taken over ([surrender](surrender.md)): its crew stay aboard and work for the new owner (`Captured`);
- a hit on a ship: everyone aboard is `Attacked`, toward the attacker's faction (or the attacker);
- a vacant command: the highest rank aboard takes it.

Pay (`Paid`, toward the employer), finished jobs (`JobDone`, toward the commander), hiring and
promotion are reported where they happen. Low morale makes a captain break off a fight sooner
(`CombatTacticsSystem`), and a badly demoralised crew member who dislikes their employer walks off
(`ProvisionsSystem`, under Provisions). Nothing reads the remembered events yet.

Crew are paid their role's share of what their post earns (`PeopleManager:shareOf`, while
`Config.game.people.wages` is on). Hired in a lawless system they ask hazard pay on top: up to `hazardPay`
of that share more, by the system's lawlessness when it was agreed ([law](law.md)). They keep it until they
change employer. An owner's far ships pay the same.

### Deeds

A captain who was saved from an attack (`ShipSaved`), or gave up goods to a raider or a victor, remembers who it was,
with the Morale setting off too: `MemoryComponent.deeds`, the last few, saved with them. Nothing else moves by it.

When the two are near each other again (20 km), five minutes later at the earliest, the captain says so by radio
([radio](radio.md)), once for each deed (`ReunionSystem`): thanks to one who saved them, a warning to the ships around
about one who robbed them. The player is called by name. It is the same among other captains, and the player hears it
in range. One who greets the player as a friend tells them of a signal they haven't heard of, else of the best paid
work on the job board, which is offered as a mission.

A deed is a person's: a player who goes on as someone else isn't known for what the last one did.

Only captains with a deed left to tell of are looked at, every few seconds.

## Provisions

Off by default (`Config.game.people.provisions = false`): crews then need no food, and stations
keep no larder of rations for them. With it on:

Every crewed post carries stores of rations (`ProvisionsComponent`) and its crew eats from them as
time passes (`ProvisionsSystem`: a ration a member an hour, six hours' worth when full). A post docked
with its stores under half restocks: from the station's market first, else from the station's galley,
which always has rations at three times their start price. The post's owner pays: food is an operating
cost, and the crew's wages stay their own. A post that runs out is short until it restocks; its crew
goes hungry but nobody dies. Colonies grow rations from water ice (hydroponics), so the galley's price
is a ceiling the chain undercuts. Under a quarter of full stores a crew eats half rations: each hour
of it lowers its morale and its opinion of its employer (`Hungry`, `Starving` with the stores empty),
and at a station a badly demoralised member who dislikes their employer walks off (`WalkedOff`); the
commander stays, so a ship goes short-handed, never abandoned. Never a dead crew or a dead economy. Crews spend their own savings on living at the system's settlements (`CrewSystem`).
