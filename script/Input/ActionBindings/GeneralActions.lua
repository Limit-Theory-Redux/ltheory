local ActionBinding = require('Input.ActionBinding')
local Control = require('Input.Control')

--- General actions shared across game states (camera cycling, map, autopilot, debug)
local GeneralActions = {
    ---@type ActionBinding
    CycleCamera = ActionBinding({
        label = "Cycle camera", group = "Camera",
        keyboard = { Control.Single(Button.KeyboardC) },
        gamepad = { Control.Single(Button.GamepadSelect) },
    }),

    ---@type ActionBinding
    CycleMapMode = ActionBinding({
        label = "Menu: Map (open / close)", group = "Map",
        keyboard = { Control.Single(Button.KeyboardM) },
    }),

    ---@type ActionBinding
    AutoPilotToggle = ActionBinding({
        label = "Autopilot to selection / cancel", group = "Map",
        keyboard = { Control.Single(Button.KeyboardN) },
    }),

    --- The HUD modes key: hold for the quick switcher's wheel, tap for the mode before
    ---@type ActionBinding
    HudModes = ActionBinding({
        label = "HUD modes: hold for the wheel, tap for the mode before", group = "General",
        keyboard = { Control.Single(Button.KeyboardX) },
    }),

    ---@type ActionBinding
    ShipMenu = ActionBinding({
        label = "Menu: Ship (cargo, loadout, condition)", group = "Map",
        keyboard = { Control.Single(Button.KeyboardI) },
    }),

    ---@type ActionBinding
    Codex = ActionBinding({
        label = "Menu: Universe (news, and what you have found)", group = "Map",
        keyboard = { Control.Single(Button.KeyboardL) },
    }),

    ---@type ActionBinding
    Missions = ActionBinding({
        label = "Menu: Missions", group = "Map",
        keyboard = { Control.Single(Button.KeyboardY) },
    }),

    ---@type ActionBinding
    Assets = ActionBinding({
        label = "Menu: Command (your assets, sensors, threats, logistics)", group = "Map",
        keyboard = { Control.Single(Button.KeyboardK) },
    }),

    --- The next look (Config.render.looks): Realistic, Limit Theory Redux, Limit Theory. In photo mode it
    --- switches photo mode's look. Not F7: the Weapon and Missions testbeds' scenarios use it.
    ---@type ActionBinding
    CycleLook = ActionBinding({
        label = "Look: next (Realistic, Limit Theory Redux, Limit Theory)", group = "General",
        keyboard = { Control.Single(Button.KeyboardPeriod) },
    }),

    ---@type ActionBinding
    ReloadShaders = ActionBinding({
        label = "Reload shaders", group = "Debug",
        keyboard = { Control.Single(Button.KeyboardF5) },
    }),

    --- Render info overlay (Application): Ctrl+Shift+F3, either Ctrl and either Shift
    ---@type ActionBinding
    RenderInfoOverlay = ActionBinding({
        label = "Render info", group = "Debug",
        keyboard = {
            Control.Combo(Button.KeyboardControlLeft, Button.KeyboardShiftLeft, Button.KeyboardF3),
            Control.Combo(Button.KeyboardControlLeft, Button.KeyboardShiftRight, Button.KeyboardF3),
            Control.Combo(Button.KeyboardControlRight, Button.KeyboardShiftLeft, Button.KeyboardF3),
            Control.Combo(Button.KeyboardControlRight, Button.KeyboardShiftRight, Button.KeyboardF3),
        },
    }),

    --- Hides the HUD and shows it again. Not V: holding V salvages a wreck.
    ---@type ActionBinding
    ToggleHUD = ActionBinding({
        label = "Toggle HUD", group = "General",
        keyboard = { Control.Single(Button.KeyboardBackslash) },
    }),

    ---@type ActionBinding
    QuickSave = ActionBinding({
        label = "Quicksave", group = "Game",
        keyboard = { Control.Single(Button.KeyboardF6) },
    }),

    ---@type ActionBinding
    QuickLoad = ActionBinding({
        label = "Quickload", group = "Game",
        keyboard = { Control.Single(Button.KeyboardF9) },
    }),

    ---@type ActionBinding
    Regenerate = ActionBinding({
        label = "Regenerate system", group = "Debug",
        keyboard = { Control.Single(Button.KeyboardB) },
    }),
}

return GeneralActions
