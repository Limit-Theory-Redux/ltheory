-- Input bindings of the Discovery testbed (States/App/Tests/Testbeds/Discovery): F4 loses a ship by
-- the player's (its distress call), R moves the player's ship next to the nearest thing it has heard
-- of but not mapped, facing it. The game's own keys stay free: H scans, M the map, Y the Missions
-- panel, F6 and F9 save and load.
local ActionBinding = require("Input.ActionBinding")
local Control = require("Input.Control")

return {
    Lose = ActionBinding({
        label = "Lose a ship nearby", group = "Discovery Testbed",
        keyboard = { Control.Single(Button.KeyboardF4) },
    }),
    Jump = ActionBinding({
        label = "Move to the nearest unmapped find", group = "Discovery Testbed",
        keyboard = { Control.Single(Button.KeyboardR) },
    }),
}
