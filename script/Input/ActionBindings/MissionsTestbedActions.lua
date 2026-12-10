-- Input bindings of the Missions testbed (States/App/Tests/Testbeds/Missions): F4 loses a laden
-- ship by the player's, F7 examines the nearest wreck, Page Up tracks (or takes) the best open
-- contract, R moves the player's ship to the tracked mission's mark. The game's own keys stay free:
-- F6 and F9 save and load, Y opens the Missions panel.
local ActionBinding = require("Input.ActionBinding")
local Control = require("Input.Control")

return {
    Lose = ActionBinding({
        label = "Lose a laden ship nearby", group = "Missions Testbed",
        keyboard = { Control.Single(Button.KeyboardF4) },
    }),
    Examine = ActionBinding({
        label = "Examine the nearest wreck", group = "Missions Testbed",
        keyboard = { Control.Single(Button.KeyboardF7) },
    }),
    Contract = ActionBinding({
        label = "Track or take the best contract", group = "Missions Testbed",
        keyboard = { Control.Single(Button.KeyboardPageUp) },
    }),
    Jump = ActionBinding({
        label = "Move to the tracked mark", group = "Missions Testbed",
        keyboard = { Control.Single(Button.KeyboardR) },
    }),
}
