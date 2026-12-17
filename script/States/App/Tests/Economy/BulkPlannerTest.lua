-- Checks how the captains' planner (`JobPlanner`) treats big ships, from hand-made snapshots: a big ship
-- takes no job at a station without a large berth that takes it (a trade at either end, a sale, the
-- station it parks at), a small one is not held back by berths, a big ship's job counts the time the
-- station's drones take to move its cargo, and a big ship takes only bulk jobs (more than a light
-- hold), while selling what it carries is always open to it. Logs each failed check and ends with a
-- failure exit code.

local Application = require("States.Application")
local JobPlanner  = require("Shared.Economy.JobPlanner")

---@class BulkPlannerTest: Application
local BulkPlannerTest = Subclass("BulkPlannerTest", Application)

local L, Kind, Flag = JobPlanner.Layout, JobPlanner.Kind, JobPlanner.Flag
-- The item traded, its mass, and the ships' sizes (radius, metres) and holds (mass).
local ITEM, MASS = 7, 7
local SMALL_M, BIG_M, SMALL_HOLD, BIG_HOLD = 40, 300, 600, 20000
local BIG_SHIP_M, BERTH_RATE, LIGHT_HOLD = 100, 60, 600
-- Station ids, and how far apart they lie (game units).
local A, B, C, GAP = 101, 102, 103, 4000

function BulkPlannerTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("BulkPlannerTest: FAILED: %s%s", what, detail and (" (" .. detail .. ")") or "")
    end
end

local function push(flat, layout, fields)
    local base = #flat
    for name, offset in pairs(layout) do
        if name ~= "Stride" then flat[base + offset + 1] = fields[name] or 0 end
    end
end

---A snapshot of stations A, B and C in a row, each with free ports and, when `berths` names it, a
---large berth for ships up to 550 m; trades of `quantity` from A to B and from A to C, the second
---paying a little less (the item's mass `opts.mass`, `MASS` by default); and one agent.
local function snapshot(agent, opts)
    local s = { params = { now = 0, dockOverheadS = 40, minProfit = 30, bigShipM = BIG_SHIP_M,
        berthRate = BERTH_RATE, bulkMinMass = LIGHT_HOLD, bulkFill = 0.3 } }
    s.stations = {}
    for i, id in ipairs({ A, B, C }) do
        local berth = opts.berths[id] and 550 or 0
        push(s.stations, L.Station, { Id = id, X = (i - 1) * GAP, Y = 0, Z = 0, Safe = 1, Arrival = 1, Radius = 1,
            Ports = 4, Berths = berth, FreeBerth = opts.held and opts.held[id] and 0 or berth })
    end
    s.trades = {}
    for _, t in ipairs(opts.trades or {}) do
        push(s.trades, L.Trade, { Source = t.from, Destination = t.to, Item = ITEM, Buy = 10, Sell = t.sell,
            Supply = t.quantity, Demand = t.quantity })
    end
    s.bids = {}
    for _, bid in ipairs(opts.bids or {}) do
        push(s.bids, L.Bid, { Station = bid.station, Item = ITEM, Price = bid.price, Demand = bid.demand })
    end
    s.itemMasses = {}
    push(s.itemMasses, L.ItemMass, { Item = ITEM, Mass = opts.mass or MASS })
    s.cargo = {}
    if opts.carrying then push(s.cargo, L.Cargo, { Agent = 1, Item = ITEM, Count = opts.carrying }) end
    s.agents = {}
    push(s.agents, L.Agent, { Id = 1, X = 0, Y = 50, Z = 0, MaxSpeed = 100, Drag = 0.1, FreeMass = agent.free or agent.hold,
        Balance = 1e7, Flags = Flag.Hold + (opts.inSpace and Flag.InSpace or 0), Caution = 0.5,
        Size = agent.size, Hold = agent.hold })
    return s
end

---The job the planner gives the snapshot's agent: its fields by name.
local function jobOf(s)
    local r, R = JobPlanner.planAll(s), L.Result
    return { kind = r[R.Kind + 1], destination = r[R.Destination + 1], source = r[R.Source + 1],
        quantity = r[R.Quantity + 1], score = r[R.Score + 1] }
end

local small = { size = SMALL_M, hold = SMALL_HOLD }
local big = { size = BIG_M, hold = BIG_HOLD }

function BulkPlannerTest:caseBerths()
    -- Both trades are bulk; the better one ends at B, which has no berth.
    local trades = { { from = A, to = B, quantity = 2000, sell = 30 }, { from = A, to = C, quantity = 2000, sell = 28 } }
    local job = jobOf(snapshot(big, { berths = { [A] = true, [C] = true }, trades = trades }))
    self:check(job.kind == Kind.Trade and job.destination == C, "a big ship trades only between stations with berths",
        string.format("kind %d to %d", job.kind, job.destination))
    job = jobOf(snapshot(big, { berths = { [B] = true, [C] = true }, trades = trades }))
    self:check(job.kind ~= Kind.Trade, "a big ship takes no trade from a station without a berth",
        string.format("kind %d", job.kind))
    job = jobOf(snapshot(small, { berths = {}, trades = trades }))
    self:check(job.kind == Kind.Trade and job.destination == B, "berths don't hold a small ship back",
        string.format("kind %d to %d", job.kind, job.destination))

    -- A sale of what it carries: the best bid is at B (no berth).
    local bids = { { station = B, price = 40, demand = 100 }, { station = C, price = 35, demand = 100 } }
    job = jobOf(snapshot(big, { berths = { [C] = true }, bids = bids, carrying = 50 }))
    self:check(job.kind == Kind.Sale and job.destination == C, "a big ship sells only where a berth takes it",
        string.format("kind %d to %d", job.kind, job.destination))

    -- Parking: A is nearest, but its berth is held.
    job = jobOf(snapshot(big, { berths = { [A] = true, [C] = true }, held = { [A] = true }, inSpace = true }))
    self:check(job.kind == Kind.Park and job.destination == C, "a big ship parks only at a free berth",
        string.format("kind %d at %d", job.kind, job.destination))
    job = jobOf(snapshot(big, { berths = {}, inSpace = true }))
    self:check(job.kind == Kind.None, "a big ship with no berth anywhere doesn't park", string.format("kind %d", job.kind))
end

function BulkPlannerTest:caseHandling()
    -- The same trade for a small ship with no hold limit and a big one: the big one's score counts the
    -- drones' time at both ends.
    local trades = { { from = A, to = B, quantity = 200, sell = 30 } }
    local berths = { [A] = true, [B] = true }
    local free = jobOf(snapshot({ size = SMALL_M, hold = -1 }, { berths = berths, trades = trades }))
    local slow = jobOf(snapshot(big, { berths = berths, trades = trades }))
    local profit = 200 * 20
    local handled = 2 * 200 * MASS / BERTH_RATE
    local expected = profit / (profit / free.score + handled)
    self:check(slow.kind == Kind.Trade and math.abs(slow.score - expected) < 1e-6 * expected,
        "a big ship's trade counts the drones' time at both ends",
        string.format("score %.4f, expected %.4f", slow.score, expected))
end

function BulkPlannerTest:caseBulk()
    local berths = { [A] = true, [B] = true, [C] = true }
    -- 50 units of mass 7 (350): a light hold's job.
    local job = jobOf(snapshot(big, { berths = berths, trades = { { from = A, to = B, quantity = 50, sell = 30 } } }))
    self:check(job.kind ~= Kind.Trade, "a big ship leaves a light hold's trade to the haulers", string.format("kind %d", job.kind))
    job = jobOf(snapshot(small, { berths = berths, trades = { { from = A, to = B, quantity = 50, sell = 30 } } }))
    self:check(job.kind == Kind.Trade, "a small ship takes it", string.format("kind %d", job.kind))
    -- 100 units of mass 6: exactly a light hold, which a hauler carries in one trip.
    job = jobOf(snapshot(big, { berths = berths, mass = 6, trades = { { from = A, to = B, quantity = 100, sell = 30 } } }))
    self:check(job.kind ~= Kind.Trade, "a big ship leaves a load of exactly a light hold to the haulers",
        string.format("kind %d", job.kind))
    -- 200 units (1400): more than a light hold carries.
    job = jobOf(snapshot(big, { berths = berths, trades = { { from = A, to = B, quantity = 200, sell = 30 } } }))
    self:check(job.kind == Kind.Trade and job.quantity == 200, "a big ship takes a bulk trade",
        string.format("kind %d, %d units", job.kind, job.quantity))
    -- Out in space with only a light hold's trade on the board, it parks; with a bulk one too, it takes that.
    job = jobOf(snapshot(big, { berths = berths, inSpace = true,
        trades = { { from = A, to = B, quantity = 50, sell = 30 } } }))
    self:check(job.kind == Kind.Park, "a big ship with no bulk work parks", string.format("kind %d", job.kind))
    job = jobOf(snapshot(big, { berths = berths, inSpace = true,
        trades = { { from = A, to = B, quantity = 50, sell = 30 }, { from = A, to = C, quantity = 200, sell = 25 } } }))
    self:check(job.kind == Kind.Trade and job.destination == C, "a big ship takes the bulk job when there is one",
        string.format("kind %d to %d", job.kind, job.destination))
    -- A sale of a little cargo is always open to it.
    job = jobOf(snapshot(big, { berths = berths, carrying = 5, bids = { { station = B, price = 40, demand = 100 } } }))
    self:check(job.kind == Kind.Sale and job.quantity == 5, "a big ship sells a little cargo it carries",
        string.format("kind %d, %d units", job.kind, job.quantity))
    -- A hold nearly full: the bulk bar is the share of its free room it can still fill.
    job = jobOf(snapshot({ size = BIG_M, hold = BIG_HOLD, free = 400 }, { berths = berths,
        trades = { { from = A, to = B, quantity = 60, sell = 30 } } }))
    self:check(job.kind == Kind.Trade, "a big ship with little room left takes a trade that fills it",
        string.format("kind %d", job.kind))
end

function BulkPlannerTest:onInit()
    self.passed, self.failed = 0, 0
    self:caseBerths()
    self:caseHandling()
    self:caseBulk()
    Log.Info("BulkPlannerTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return BulkPlannerTest
