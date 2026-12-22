local ActionBinding = require('Input.ActionBinding')
local Control = require('Input.Control')

--- Application-wide actions handled across game states (pause, HUD, screenshots, debug)
local AppActions = {
    ---@type ActionBinding
    Escape = ActionBinding({
        label = "Pause menu", group = "General", allowWhileTyping = true,
        keyboard = { Control.Single(Button.KeyboardEscape) },
    }),

    ---@type ActionBinding
    Pause = ActionBinding({
        label = "Pause", group = "General", allowWhileTyping = true,
        keyboard = { Control.Single(Button.KeyboardPause) },
    }),

    ---@type ActionBinding
    ToggleHUD = ActionBinding({
        label = "Toggle HUD", group = "General",
        keyboard = { Control.Single(Button.KeyboardF9) },
    }),

    ---@type ActionBinding
    Screenshot = ActionBinding({
        label = "Screenshot", group = "General", allowWhileTyping = true,
        keyboard = { Control.Single(Button.KeyboardF12) },
    }),

    --- Alt + Enter: a bare Enter is the UI's
    ---@type ActionBinding
    ToggleFullscreen = ActionBinding({
        label = "Fullscreen", group = "General", allowWhileTyping = true,
        keyboard = {
            Control.Combo(Button.KeyboardAltLeft, Button.KeyboardEnter),
            Control.Combo(Button.KeyboardAltRight, Button.KeyboardEnter),
        },
    }),

    --- Alt + Q or OS exit event
    ---@type ActionBinding
    Exit = ActionBinding({
        label = "Quit", group = "General", allowWhileTyping = true,
        keyboard = {
            Control.Combo(Button.KeyboardAltLeft, Button.KeyboardQ),
            Control.Combo(Button.KeyboardAltRight, Button.KeyboardQ),
            Control.Single(Button.SystemExit),
        },
    }),

    --- Physics debug view (collider wireframes)
    ---@type ActionBinding
    ToggleWireframe = ActionBinding({
        label = "Physics wireframes", group = "Debug",
        keyboard = { Control.Single(Button.KeyboardF11) },
    }),

    ---@type ActionBinding
    ToggleProfiler = ActionBinding({
        label = "Toggle profiler", group = "Debug", allowWhileTyping = true,
        keyboard = { Control.Single(Button.KeyboardF10) },
    }),

    --- Held: time runs faster
    ---@type ActionBinding
    TimeAccel = ActionBinding({
        label = "Time acceleration (hold)", group = "Debug", allowWhileTyping = true,
        keyboard = { Control.Single(Button.KeyboardF4) },
    }),

    ---@type ActionBinding
    ToggleMetrics = ActionBinding({
        label = "Toggle metrics", group = "Debug",
        keyboard = { Control.Single(Button.KeyboardF6) },
    }),
}

return AppActions
