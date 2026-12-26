---@alias EconomyAgentState integer An `Enums.EconomyAgentState` value

-- Where an agent is in its job. `Idle` looks for a job; `Waiting` sits until a time, docked or not,
-- and then looks again.
Enums.EconomyAgentState = {
    Idle = 1,
    Waiting = 2,
    DockingToBuy = 3,  -- flying to and docking at the station it buys from
    Buying = 4,        -- docked there, trading before it leaves
    FlyingToMine = 5,  -- flying to the asteroid it mines
    Mining = 6,        -- at the asteroid, filling its hold
    DockingToSell = 7, -- flying to and docking at the station it sells to
    Selling = 8,       -- docked there, trading before it leaves
    Undocking = 9,     -- leaving a port
    Fighting = 10,     -- on a security or raid job, flown by CombatAgentSystem
    FlyingToSalvage = 11, -- flying to the wreck it salvages
    Salvaging = 12,    -- at the wreck, cutting scrap into its hold
    Commanded = 13,    -- flying its owner's direct order (`AgentCommands`), not thinking of work
    FlyingToHandOver = 14, -- flying to an industry ship to hand it the ore it mined
    FlyingToSearch = 15, -- flying to a place over an ore field to look for ore from
    Searching = 16,    -- there, listening to its prospect pulse
    FlyingHome = 17,   -- a raider flying to where it waits beside its home, whose ports are taken
}
