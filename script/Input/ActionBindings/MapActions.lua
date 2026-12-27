local ActionBinding = require('Input.ActionBinding')
local Control = require('Input.Control')

--- Actions for 2D and 3D system map interaction
local MapActions = {
    ---@type ActionBinding
    Select = ActionBinding({
        label = "Select", group = "Map",
        mouse = { Control.Single(Button.MouseLeft) },
    }),

    ---@type ActionBinding
    Pan = ActionBinding({
        label = "Pan (hold)", group = "Map",
        mouse = { Control.Single(Button.MouseMiddle) },
    }),

    ---@type ActionBinding
    Drag = ActionBinding({
        label = "Turn and tilt (hold; pans the 2D map)", group = "Map",
        mouse = { Control.Single(Button.MouseRight) },
    }),

    ---@type ActionBinding
    Zoom = ActionBinding({
        label = "Zoom", group = "Map",
        mouse = { Control.MouseWheel() },
    }),

    -- Movement for 3D map
    ---@type ActionBinding
    MoveX = ActionBinding({
        label = "Move right / left (3D map)", group = "Map",
        keyboard = { Control.Pair(Button.KeyboardD, Button.KeyboardA) },
    }),

    ---@type ActionBinding
    MoveZ = ActionBinding({
        label = "Move forward / back (3D map)", group = "Map",
        keyboard = { Control.Pair(Button.KeyboardW, Button.KeyboardS) },
    }),

    -- The galaxy and system map (Modules/Map)
    ---@type ActionBinding
    ToggleScale = ActionBinding({
        label = "Fly between the system and the galaxy", group = "Map",
        keyboard = { Control.Single(Button.KeyboardTab) },
    }),

    ---@type ActionBinding
    Overview = ActionBinding({
        label = "The whole galaxy", group = "Map",
        keyboard = { Control.Single(Button.KeyboardHome) },
    }),

    ---@type ActionBinding
    Focus = ActionBinding({
        label = "Fly to the selection, or your ship", group = "Map",
        keyboard = { Control.Single(Button.KeyboardF) },
    }),

    ---@type ActionBinding
    PrevMode = ActionBinding({
        label = "Menu: previous tab", group = "Map",
        keyboard = { Control.Single(Button.KeyboardQ) },
    }),

    ---@type ActionBinding
    NextMode = ActionBinding({
        label = "Menu: next tab", group = "Map",
        keyboard = { Control.Single(Button.KeyboardE) },
    }),

    ---@type ActionBinding
    Flat = ActionBinding({
        label = "Map: 2D or 3D", group = "Map",
        keyboard = { Control.Single(Button.KeyboardX) },
    }),

    ---@type ActionBinding
    View = ActionBinding({
        label = "Map view: hologram, overlay, rendered", group = "Map",
        keyboard = { Control.Single(Button.KeyboardR) },
    }),

    ---@type ActionBinding
    NextTrouble = ActionBinding({
        label = "Command: next that needs you, or is idle", group = "Map",
        keyboard = { Control.Single(Button.KeyboardSpace) },
    }),

    ---@type ActionBinding
    Mode1 = ActionBinding({ label = "Map mode: Physical", group = "Map", keyboard = { Control.Single(Button.KeyboardKey1) } }),
    ---@type ActionBinding
    Mode2 = ActionBinding({ label = "Map mode: Factions", group = "Map", keyboard = { Control.Single(Button.KeyboardKey2) } }),
    ---@type ActionBinding
    Mode3 = ActionBinding({ label = "Map mode: Economy", group = "Map", keyboard = { Control.Single(Button.KeyboardKey3) } }),
    ---@type ActionBinding
    Mode4 = ActionBinding({ label = "Map mode: Security", group = "Map", keyboard = { Control.Single(Button.KeyboardKey4) } }),
    ---@type ActionBinding
    Mode5 = ActionBinding({ label = "Map mode: Resources", group = "Map", keyboard = { Control.Single(Button.KeyboardKey5) } }),
    ---@type ActionBinding
    Mode6 = ActionBinding({ label = "Map mode: History", group = "Map", keyboard = { Control.Single(Button.KeyboardKey6) } }),
    ---@type ActionBinding
    Mode7 = ActionBinding({ label = "Map mode: Exploration", group = "Map", keyboard = { Control.Single(Button.KeyboardKey7) } }),
    ---@type ActionBinding
    Mode8 = ActionBinding({ label = "Map mode: Stars", group = "Map", keyboard = { Control.Single(Button.KeyboardKey8) } }),
    ---@type ActionBinding
    Mode9 = ActionBinding({ label = "Map mode: Realms", group = "Map", keyboard = { Control.Single(Button.KeyboardKey9) } }),

    ---@type ActionBinding
    RotateYaw = ActionBinding({
        hidden = true, -- not used by the game yet
        mouse = { Control.Combo(Button.MouseRight, Control.MouseDX()) },
    }),

    ---@type ActionBinding
    RotatePitch = ActionBinding({
        hidden = true, -- not used by the game yet
        mouse = { Control.Combo(Button.MouseRight, Control.MouseDY()) },
    }),
}

return MapActions
