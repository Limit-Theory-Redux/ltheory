# Peaceful sovereignty: influence, relief, equity

Design for winning systems without a war fleet. The military siege stays as
the path by force; this replaces the flat Economic Takeover (the 80–300k
charter buyout in `PlayerFaction:economicTakeover`), which is removed.

Three layers, built in order, each feeding the one before:

1. **Influence shares**: every system is a contest between factions, and
   most of what the player already does moves it.
2. **Relief appeals**: crises the economy sim already produces become a
   galaxy-wide board of big influence swings.
3. **Station equity**: buy into NPC stations (or fund their growth) for
   dividends, perks and a heavy weight in their system's contest.

Pacing target: a focused peaceful player wins a contested border system in
**2–4 hours**; a realm's core takes much longer. Nothing requires flying to
a particular place at a particular time.

## As built

The sections below are the design as agreed. Where the build differs, this
list wins; every number lives in `Config.game.polities`,
`Config.game.influence`, `Config.game.relief` and `Config.game.equity`.

- **Shares** (`Modules/NPC/Polities.lua`): `influence(sys, id, amount,
  shelter)` takes a `shelter` instead of a `why`: the sheltered holder's
  share is left alone. The player's share is sheltered from owner regen,
  support, noise and guild drift, so it shrinks only by `decay` and raids.
  The reason goes to `gain(sys, amount, why)`, the player's entry point,
  which applies `resist`, spills, and keeps the per-system ledger.
- **Flip:** a rival must lead by `flipMargin = 0.12` for `flipRounds = 3`;
  `raid = 0.06`. The polity sim (`tools/polity-sim.lua`) gives about one
  NPC flip an hour with realms holding about two thirds.
- **Resist:** `1 - 0.18 × (4 - jumps from capital)`, min 0.3; clan systems
  0.8.
- **Gains** are 2.5× the table below (contract 0.03, bounty 0.01 a tier,
  trade 0.005 per 10k, outpost 0.004 a minute, chart 0.0075, intel 0.01,
  hideout 0.06). At 5 contracts an hour a claim opens in a median 5.4 h, at
  8 in 3.8 h.
- **Claim:** the player's share must lead for `claimRounds = 2`; fee
  `30k + tariffs/h × 1.5 × (1 - lead)`; capitals cannot be claimed.
- **Tariffs:** tax and broker fee × `1 + 2.0 × taken` (max ×3), where
  `taken` is the share the player took from that polity, keeping 0.9 of it
  each round. Embargo below standing −0.15. A market's polity is its
  system's owner.
- **Relief** (`Modules/Economy/Managers/Relief.lua`, the *Relief* station
  tab, diamonds on the galaxy map): shortage, rebuild and blockade. The
  *station destroyed* crisis waits for station destruction. Shortages are
  detected from ledgers off-screen only; rebuilds from the live system's
  Attrition orders (they lapse when you leave). Base gain 0.15 × severity.
  A convoy finishes an appeal like goods in person but earns 60% credit.
- **Equity** (`Modules/Economy/Managers/StationEquity.lua`, the *Equity*
  station tab): worth = (what a station keeps + what it holds) at base
  prices × 0.08, giving 1.5–8k a share. Dividends 2% of worth an hour.
  A capital sells at most 49 shares. Investing pays 0.6 × the materials of
  an expansion as labour and starts it through Demand (live) or the ledger
  (off-screen). A majority waives fees only while the owner isn't hostile.

---

## 1. Influence shares

### Model

`SystemHold` changes from `{ owner, control }` to shares:

```lua
---@class SystemHold
---@field shares table<string, number> polity id -> share, summing to 1
---@field owner string the polity with the largest share (never the guild)
---@field since integer|nil the round it changed hands
```

Who holds shares in a system:

- **Realms and clans**: as today; the owner is whoever holds most.
- **The merchants' guild** (`guild`): gains from trade traffic, never owns
  a system. It is a swing bloc. While the guild holds a share, it counts
  toward whoever it favours, which is the faction with the best standing
  with the guild (see the claim rule below).
- **The player** (`player_polity`): holds a share from day one, before
  founding. Before founding it is *goodwill*. It counts on the map and in
  the contest, but nothing can be claimed with it. Founding turns goodwill
  into claims: on the day you found, you already have a footprint.

`controlOf(systemId)` becomes `shareOf(systemId, ownerId)`, and every
caller is moved over (no compatibility shim). Hostility comes from the
owner's share and from the **margin** over the runner-up. A wide lead is
Secure or Lawless; a close race is Contested.

| Owner kind | Owner share | Margin over 2nd | Level |
|---|---|---|---|
| realm | ≥ 0.70 | any | Secure (1) |
| realm | ≥ 0.40 | ≥ 0.15 | Guarded (2) |
| realm | otherwise | | Contested (3) |
| clan | ≥ 0.40 | ≥ 0.15 | Lawless (4) |
| clan | otherwise | | Contested (3) |
| player | ≥ 0.40 | ≥ 0.15 | Guarded (2), Secure later via garrisons |

Thresholds go into `Config.game.polities.levels`.

### Applying a change

Every gain and loss goes through one function:

```lua
--- Move `amount` of share to `polityId` in a system, taken from the others
--- in proportion to what they hold (a loss gives back the same way).
function Polities:influence(systemId, polityId, amount, why)
```

This keeps the shares summing to 1, and a gain always comes out of everyone
else, the owner most of all. `why` feeds the news feed and the per-system
ledger in the UI ("+1.2% contract, +0.4% trade").

**Spill:** a gain in a system also gives `spill = 0.25` of itself to each
adjacent system, so a sphere grows outward. Losses don't spill.

### Inputs: what moves the player's share

All amounts are in `Config.game.influence`. They are multiplied by
`resist(systemId)`, which is 1 on the fringe and falls toward a realm's
capital (`realmTarget`-style: `1 - 0.12 * (4 - jumps from capital)`,
min 0.35). Cores are hard; borders are soft.

| Input | Hook | Base gain |
|---|---|---|
| Station contract done | `ContractBoard:finish(success)` | +0.012 (procurement against a real shortage ×1.5) |
| Bounty paid out | `BountyBoard` voucher cashed in the system | +0.004 × tier |
| Trade | `MarketSystem` fill: per 10k cr of volume | +0.002, ×2 for goods the station `stationWants` |
| Your outposts | each `PlayerFaction` tariff tick (60 s) per outpost in the system | +0.0015, × NPC docking traffic factor |
| Charting | signal or anomaly fully resolved; site revealed | +0.003 |
| Intel sold | salvage lead or chart sold at a local station | +0.004 |
| Hideout revealed | `Polities:onHideoutRevealed` | +0.03 to you, and a hit to the clan as today |
| Kills | `onPlayerKill` | as today, but as a share move: pirates killed shift share to the realm, security killed shift it to the clans |

The guild's share grows from NPC trader traffic in the off-screen economy
(`GalaxyEconomy` hauler runs); about +0.002 per round per active hauler
route, decaying toward 0.1. A player trading heavily in a system also
raises the guild's share a little (+25% of the player's trade gain). That's
the price of being a merchant power, and it's why the guild is worth
courting.

**Decay:** the player's share drifts back toward 0 by `decay = 0.04` of
itself per border-war round in systems where the player did nothing that
round. A system you stop working in fades slowly; a few contracts an hour
keeps it.

### The border war, on shares

`Polities:tick` keeps its shape, but each step moves shares through
`influence`:

- **Regen:** each realm moves `regen * (realmTarget - share)` toward its
  target in its own systems. Clans do the same toward `clanTarget`.
- **Pressure:** neighbours' shares push, as `raid`, `patrol` and `support`
  do today, but as share moves from one polity to another, not a single
  number falling.
- **Campaigns:** raids and purges take `hit` of share from the target's
  owner and give it to the striker.
- **Flip:** a system changes hands when another faction's share passes the
  owner's by `flipMargin = 0.05` for two rounds in a row. This replaces
  `flipBelow`. The capital floor stays (a capital's owner never drops
  below 0.5).
- **The player** is a polity like the others in raids and purges once
  founded (unchanged), and the regen does **not** pull the player's share
  toward a target. It only grows from what you do.

The system being played still sits out the round and is decided when it is
left.

Tuning in the headless sim (`tools/economy-sim.lua` and the polity tick
alone): keep about one NPC flip per hour, realms holding about two thirds,
as today. Then add a scripted "peaceful player" (N contracts and M trades
per hour in a border system) and tune `influence` gains until the claim
opens in 2–4 hours.

### Claiming a system

The claim is a decision, made from anywhere. When **your share is the
largest in a system** (guild included, at the margin `flipMargin`) for
**two border rounds**, and you have founded your faction:

- **Inbox notice:** "Kessa's council will accept your charter." It goes to
  the news feed, the message log and an Offers section on the Factions tab.
- **Claim button:** on the galaxy map's system card and the Factions tab,
  CLAIM, with its fee. It's there for as long as your lead holds.

The fee: `claimBase + tariffs per hour × 1.5 × (1 - lead)`, where lead is
your margin over the runner-up. A narrow lead costs more, a dominant one
less. Roughly 30–90k for a border system.

Claiming:

- makes you the owner;
- costs standing with the previous owner of `0.25 × its share` (on today's
  scale: −0.18 at a typical 0.7);
- gives a `grace` of rounds before the old owner's raids may target it.

If the lead lapses before you claim, the notice lapses with it.

No outpost is required. Outposts are a large share input, so in practice
most claims will have one.

### Counterplay

- **Embargo and tariffs:** a polity whose share you've taken from in the
  last N rounds raises your market sales tax at its stations: `salesTax ×
  (1 + 2 × share taken in the last 10 rounds)`, capped at ×3. At standing
  below `embargoBelow` (hostile), its stations won't trade with you at all,
  anywhere in its space. Shown on the market screen ("Dominion tariff
  +40%").
- **Standing hit on claim:** above.
- **Military response:** unchanged. A system you took peacefully is still
  a border system to its neighbours, and they raid it in the border war.
  Holding it means keeping up your share, or garrisons.
- **No overextension costs for now.** Decay is the only pull-back.

### UI

- **Galaxy map:** each system's ring shows its shares as arcs. A new map
  mode, *Influence*, shades systems by your share and marks the claimable
  ones.
- **Factions tab (Your Faction):** an Influence ledger listing the systems
  where you hold the most, each with its shares bar, trend arrow, the top
  three inputs this hour, and CLAIM when it's available. Before founding,
  the same list as *Goodwill*.
- **System card (HUD):** a thin shares bar under the owner line.

### Save

`Polities:snapshot` stores the shares per system. Goodwill is the player
polity's shares before founding, so there's nothing extra to store.

---

## 2. Relief appeals

### Crises

Checked each galaxy economy interval for every station (the live system
from its entities, the rest from `GalaxyEconomy` ledgers):

| Crisis | Detected from | Relief |
|---|---|---|
| **Essentials shortage** | a population basket good (food, water, medical, consumer metals) below `0.25 × target` for `≥ 2` intervals | deliver N t of it |
| **Rebuild after losses** | `Attrition:ordersAt(station)` with ≥ 2 open orders, or one capital-role order | deliver the parts it wants |
| **Pirate blockade** | the clan share in the system rose by ≥ 0.1 in 3 rounds, or ≥ 2 haulers pillaged there (`Manifests`) in an hour | clear N raiders there, or escort a relief convoy in |
| **Station destroyed** | a station lost (when station destruction lands) | fund reconstruction: materials plus credits |

At most `maxAppeals = 6` open across the galaxy, the most severe first, each
with a deadline (`45–90 min`). They clear by themselves if the economy
recovers.

### The appeals board

A galaxy-wide board (no travel needed to see it): a *Relief* tab on the
galaxy map's side panel and a section on the station Contracts tab. Each
appeal shows the system, the crisis, its severity, the jumps from you, the
reward and who else is racing.

Ways to meet one:

- **In person:** haul the goods there, or clear the raiders. Gives the full
  influence, and the goods sell at the station's crisis price.
- **Fund a convoy:** pay `1.6 × goods value + 400 cr per jump`. An NPC relief
  convoy is dispatched from the nearest system with stock and arrives after
  its travel time. It can be raided on the way (it runs through the hauler
  flow in `GalaxyEconomy`, with a pillage chance by hostility), and is
  partly refunded if lost. It earns 60% of the influence.

**Partial relief** counts in proportion to what was delivered.

**Rivals race:** each crisis also draws a response from its owner and from
the guild, as share moves over its deadline. If you meet it first, you take
what would have gone to them. If you're too late, they take it.

### Rewards

- **Influence:** `+0.06` base × severity (1–2) × `resist`, which spills as
  normal. That's about five contracts' worth, so two or three relief runs
  are a big step toward a claim.
- **Gratitude:** the station keeps a `grateful` mark for 24 game hours. Your
  share there doesn't decay, and your contracts there earn +50%.
- Standing with the owner (+) for relieving its people, even as you take
  share from it. Rivals think you a benefactor until you claim.

---

## 3. Station equity

### Shares in a station

Every NPC station (live or ledger) has 100 shares. Its owner polity holds
them at first.

- **Price per share:** `(station output value per hour × 40 + stock value) /
  100`, with a premium that rises as you own more (`+1%` per share held).
  Ordinary stations cost roughly 2–8k a share.
- **Buy** at the station, on a new *Equity* section in the station's
  Industry tab. **Buy remotely** from the Factions tab for any station
  you've docked at once (MarketIntel already knows them).
- **Sell** back at the current price less 10%.

### Investment

Fund an upgrade at a station: a new production line, or `+25%` capacity on
one. The cost is the materials plus labour. New shares are minted for the
investor in proportion to the station's value afterwards. Your money grows
the economy (more output, more demand) instead of only moving ownership.
The upgrade is built through the existing expansion path in `Demand`, so it
takes time and needs its materials delivered (which makes more contracts).

### What a stake gives

| Stake | Gives |
|---|---|
| Any | **Dividends:** your share of the station's profit each galaxy economy interval |
| Any | **Influence:** `+0.002 × stake%/10` per round to your share in the system (a 30% stake ≈ an outpost) |
| > 50% (**majority**) | **Tariffs:** counts as your outpost for `systemTariffPerMin` |
| > 50% | **No market fees:** no sales tax or broker fee for you there |
| > 50% | **Your colours:** its label, docking and security are yours; its guards defend it as your garrison |
| > 50% | **Big influence weight:** `+0.02` per round to your share in the system, often enough on its own to tip a close race |

### Counterplay

- A polity doesn't sell **majority** control of a station in its
  **capital**.
- Buying beyond 25% of a polity's station counts as share taken, for the
  embargo and tariff rule above.
- If the system flips to a third party, your stake stays and keeps paying,
  but the majority perks of colours and no fees only apply while the system
  isn't hostile to you.

### Save

Store the stakes per station key, for live and ledger stations alike, plus
the investments under way.

---

## Build order

1. **Shares in `Polities`:** the model, `influence()`, hostility from
   shares, the border war ported, and the headless sim retuned to today's
   flip rate. No player inputs yet.
2. **Player inputs and claim:** the hooks in the table, decay, spill,
   goodwill, the claim notice and button, removal of Economic Takeover.
   Pacing tuned with the scripted peaceful player.
3. **Influence UI:** map arcs and the Influence mode, the Factions tab
   ledger, the HUD shares bar.
4. **Embargo and tariffs** counterplay.
5. **Relief appeals:** crisis detection, the board, in-person relief, then
   funded convoys.
6. **Station equity:** share buying and selling, dividends, majority perks,
   then investment.

Each step ships playable on its own, with lint, a headless sim run and a
probe capture of the new screens.
