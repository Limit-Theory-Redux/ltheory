local ActionBinding = require('Input.ActionBinding')
local Control = require('Input.Control')

--- Actions of the power panel (`PowerPanel`): pick a module of the ship it shows, and switch it
local PowerPanelActions = {
    ---@type ActionBinding
    Next = ActionBinding({
        label = "Next module", group = "Power panel",
        keyboard = { Control.Single(Button.KeyboardDown) },
    }),

    ---@type ActionBinding
    Prev = ActionBinding({
        label = "Previous module", group = "Power panel",
        keyboard = { Control.Single(Button.KeyboardUp) },
    }),

    ---@type ActionBinding
    Switch = ActionBinding({
        label = "Switch the module off or on", group = "Power panel",
        keyboard = { Control.Single(Button.KeyboardP) },
    }),
}

return PowerPanelActions
