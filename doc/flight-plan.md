# Flight plan: the new pilot's roadmap

A roadmap of tasks that walks a new pilot through every trade, paying credits
and items along the way and ending with a choice of a second hull.

- Data: `Config.game.flightPlan` (chapters, tasks, rewards, graduation hulls).
- Logic: `script/Modules/Progression/FlightPlan.lua` (progress, claims, save).
- UI: `script/UI/HmGui/Views/Gameplay/FlightPlanView.lua`, shown in the drawer
  (B, "Plan"), on the docked screen ("Flight Plan" tab) and as a HUD tracker
  under the system name.

## Rules

- Chapter 1 (First Light) is open from the start; claiming its reward opens
  the other five, which can be done in any order.
- Each task counts an event the game reports with `FlightPlan:note(event, n)`;
  "Reach Skilled" is polled once a second.
- Every reward is claimed with a button. Credits can be claimed anywhere;
  items go to the storage of the station the pilot is docked at.
- A chapter's reward is claimable once all its tasks are claimed. With every
  chapter claimed the pilot picks one hull (Griffin, Scarab or Phoenix) and
  its kit, delivered to that station's storage to fit out from the Hangar.
- Once a hull is taken the plan is over: the tracker and station tab go away.

## Events

| Event | Reported from |
|---|---|
| `mine`, `moon` | `Meridian:updateMining` (units mined; `moon` for a moon's surface) |
| `gas`, `solar`, `salvage` | `SystemSurveyLog:recordResource` |
| `sellOre`, `trade` | `StationTabs/Shared.sellNow` via `FlightPlan:sold` (buys noted by `buyNow`) |
| `home` | `Meridian:setHomeStation` |
| `reprocess`, `factoryRun` | `PlayerFactories:reprocess`, a finished run |
| `unlock` | `PlayerBlueprints:buyLicense` |
| `signal` | `SignalTracker:identify` |
| `fitGun` | Fitting tab, a non-tool weapon fitted |
| `killPirate`, `loot` | `Meridian:onNpcDestroyed`, `Meridian:updateLoot` |
| `bounty`, `voucher` | `BountyBoard:claim`, `BountyBoard:cash` |
| `courier`, `procure` (any contract kind) | `ContractBoard:finish` |
| `jump` | `Meridian:finishJump` |
| `decode` | `DataResearch.decode` |
| `anomaly` | `UnstableAnomalies:discover` |
| `relief` | `Relief:deliver`, `Relief:fund` |
