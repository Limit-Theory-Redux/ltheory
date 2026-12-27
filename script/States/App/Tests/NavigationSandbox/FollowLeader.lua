-- A leader flies 15 km ahead and stops. Three followers start in their slots, one on each side of
-- it and one directly behind it, and hold them: each is on station when it holds its slot for
-- five seconds once the leader has stopped. The slots are given in the leader's axes: right, up,
-- forward. A follower doesn't avoid its leader, so the one behind must not swerve from it when
-- the leader brakes, and the leader doesn't dodge a follower behind it, so it isn't delayed by
-- it. None may touch it.
local NavigationSandbox = require("States.App.Tests.NavigationSandbox")

return NavigationSandbox.ScenarioApp {
    name = "FollowLeader",
    layoutScale = 0.2,
    timeLimit = 60,
    ships = {
        { start = { 0, 0, 0 }, target = { 0, 0, -15000 }, facing = { 0, 0, -1 } },
        {
            start = { 1500, 0, 0 },
            facing = { 0, 0, -1 },
            behaviour = { kind = "Follow", ship = 1, offsetM = { 1500, 0, 0 } },
        },
        {
            start = { -1500, 0, 0 },
            facing = { 0, 0, -1 },
            behaviour = { kind = "Follow", ship = 1, offsetM = { -1500, 0, 0 } },
        },
        {
            start = { 0, 0, 1500 },
            facing = { 0, 0, -1 },
            behaviour = { kind = "Follow", ship = 1, offsetM = { 0, 0, -1500 } },
        },
    },
}
