---What a station's dockmaster says to the player over the radio (`Dockmasters`), by the kind of call, worded as
---`RadioLines` are. The kinds are heard anywhere in the system (`hail`), wait while a fight is on (`calm`) and up
---to `staleS` seconds for it to end. Beside `RadioLines`' names a line can name:
---
---  {who}     the dockmaster
---  {why}     why the station wants what it wants, a sentence looked up as the call is made
---  {ore}     the ore of the mission's field
---  {pirate}  the pirate of the mission, and {victim} the last ship it robbed
---  {place}   a station or building site that waits for {metal}, which begins as the ore just sold; where a front is
---  {attacker}, {defender}  who fights at a front, and {system} the system it is in

local INTRO = { "Dockmaster {who} here.", "This is {who}, dockmaster.", "{who} here, I run the docks." }

---@param parts table[] What follows the dockmaster's name
---@param ... string The names each call of the kind comes with, beside the dockmaster's
---@return RadioCallKind
local function call(parts, ...)
    table.insert(parts, 1, INTRO)
    local given = { who = true }
    for _, name in ipairs({ ... }) do given[name] = true end
    return { channel = "hail", priority = 2, calm = true, staleS = 90, parts = parts, given = given }
end

---@type table<string, RadioCallKind>
return {
    guideFly = call({ { "{why}" },
        { "There is an ore field near you. Fly out and take a look.",
            "The ore field near you is a good start." } }, "why"),
    guideScan = call { { "Scan the system before you go on.", "Run a scan. You'll want to know what is around you." },
        { "Wrecks and ruins still give off signals.", "Some old things out there still send." } },
    guideFind = call { {
        "There is a faint old call near an ore field.", "Something old is calling near an ore field." },
        { "Go and see what is left of it.", "It may still hold something useful." } },
    guideMine = call({ { "{why}" },
        { "Bring us {ore}, and we'll buy it.", "Bring us what {ore} you can mine." } }, "why", "ore"),
    guideDock = call { { "Bring in what you have.", "A berth is free for you." },
        { "We pay our market price.", "You'll find our prices in Commodities." } },
    guideFight = call({
        { "A pirate lies in wait near here: {pirate}.", "We know where a pirate hides: {pirate}." },
        { { "It robbed {victim}.", weight = 1000 }, "It flies alone." },
        { "There is a bounty on it.", "Whoever shoots it down is paid." },
    }, "pirate"),
    guideSold = call { { "Good ore.", "That is good ore, thank you." },
        { { "{place} waits for {metal}, and that begins with ore like yours.", weight = 1000 },
            "Come back whenever you have more." } },
    frontHere = call({ { "{attacker} attacks {defender} here.", "{defender} is under attack by {attacker}." },
        { "The fleets meet near {place}.", "It is all happening near {place}." },
        { "You can watch from a distance." } }, "attacker", "defender", "place"),
    frontFar = call({ { "There is war in the {system} system.", "They are fighting in the {system} system." },
        { "{attacker} attacks {defender} there." },
        { "You can watch from a distance." } }, "attacker", "defender", "system"),
    frontChoice = call({ { "You are close enough to see them.", "That is the front you see there." },
        { "Shoot at one side and it will hunt you.", "Pick a side and you make an enemy." },
        { "Watching costs you nothing.", "Nobody minds if you only watch." } }),
}
