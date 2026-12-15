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
        label = "Open / switch map (2D, 3D, galaxy)", group = "Map",
        keyboard = { Control.Single(Button.KeyboardM) },
    }),

    ---@type ActionBinding
    AutoPilotToggle = ActionBinding({
        label = "Autopilot / set course (map)", group = "Map",
        keyboard = { Control.Single(Button.KeyboardN) },
    }),

    ---@type ActionBinding
    OrbitTarget = ActionBinding({
        label = "Toggle orbit locked target", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardO) },
    }),

    ---@type ActionBinding
    OrbitHold = ActionBinding({
        label = "Hold to orbit locked target (optimal weapon range)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardV) },
    }),

    --- Hang where you are over the body whose gravity well you are in:
    --- its pull cancelled, moving with it (GravityWellSystem).
    ---@type ActionBinding
    HoldPosition = ActionBinding({
        label = "Hold position in a gravity well (hover / station-keep)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardBackspace) },
    }),

    --- The jump drive, on the galaxy map: to the selected system, or cancel.
    ---@type ActionBinding
    Jump = ActionBinding({
        label = "Jump drive to the selected system (galaxy map)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardJ) },
    }),

    --- What is in reach: dock or undock, jump through a gate, enter an
    --- unstable anomaly (Meridian:interaction; its prompt is on the thing).
    ---@type ActionBinding
    Interact = ActionBinding({
        label = "Interact: dock / undock, jump through a gate, enter an anomaly", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardF) },
    }),


    ---@type ActionBinding
    Hail = ActionBinding({
        label = "Hail the target: demand its cargo", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardH) },
    }),

    ---@type ActionBinding
    Cloak = ActionBinding({
        label = "Cloak on / off", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardX) },
    }),

    ---@type ActionBinding
    SensorScan = ActionBinding({
        label = "Scan the selected signal or locked target (again: stop)", group = "Sensors",
        keyboard = { Control.Single(Button.KeyboardG) },
    }),

    ---@type ActionBinding
    SensorPulse = ActionBinding({
        label = "Sensor pulse: narrows every signal; pulse again from elsewhere to triangulate", group = "Sensors",
        keyboard = { Control.Single(Button.KeyboardZ) },
    }),

    ---@type ActionBinding

    --- Save into the quicksave slot.
    ---@type ActionBinding
    QuickSave = ActionBinding({
        label = "Quicksave", group = "General",
        keyboard = { Control.Single(Button.KeyboardF4) },
    }),

    --- Load the quicksave.
    ---@type ActionBinding
    QuickLoad = ActionBinding({
        label = "Quickload", group = "General",
        keyboard = {
            Control.Combo(Button.KeyboardControlLeft, Button.KeyboardF4),
            Control.Combo(Button.KeyboardControlRight, Button.KeyboardF4),
        },
    }),

    --- Lock the nearest hostile ship; again, the next nearest. (Shift: the
    --- next signal; Ctrl: the next rock in the mining laser's reach.)
    ---@type ActionBinding
    TargetNearest = ActionBinding({
        label = "Target nearest hostile (again: next); Shift: next signal; Ctrl: next rock in mining reach", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardTab) },
    }),

    --- The overview: what is in the system, nearest first. Always on screen
    --- in brief; expanded, the cursor is free for it and the mouse does not
    --- steer.
    ---@type ActionBinding
    Overview = ActionBinding({
        label = "Overview: expand / shrink", group = "Map",
        keyboard = { Control.Single(Button.KeyboardR) },
    }),

    --- The action bar's slots: whatever is in a slot (an active module, the
    --- mining laser) is used on its key (Meridian:useAction)
    ---@type ActionBinding
    Module1 = ActionBinding({
        label = "Action bar slot 1", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey1) },
    }),

    ---@type ActionBinding
    Module2 = ActionBinding({
        label = "Action bar slot 2", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey2) },
    }),

    ---@type ActionBinding
    Module3 = ActionBinding({
        label = "Action bar slot 3", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey3) },
    }),

    ---@type ActionBinding
    Module4 = ActionBinding({
        label = "Action bar slot 4", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey4) },
    }),

    ---@type ActionBinding
    Module5 = ActionBinding({
        label = "Action bar slot 5", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey5) },
    }),

    ---@type ActionBinding
    Module6 = ActionBinding({
        label = "Action bar slot 6", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey6) },
    }),

    ---@type ActionBinding
    Module7 = ActionBinding({
        label = "Action bar slot 7", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey7) },
    }),

    ---@type ActionBinding
    Module8 = ActionBinding({
        label = "Action bar slot 8", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardKey8) },
    }),

    --- The drawer's tabs: each opens the drawer on its tab and closes it
    --- again; while it is open the cursor is free
    --- (UI/HmGui/Views/Gameplay/WindowsPanel.lua)
    ---@type ActionBinding
    Inventory = ActionBinding({
        label = "Inventory (credits, hold)", group = "General",
        keyboard = { Control.Single(Button.KeyboardI) },
    }),

    ---@type ActionBinding
    Ship = ActionBinding({
        label = "Ship (status, fit)", group = "General",
        keyboard = { Control.Single(Button.KeyboardU) },
    }),

    ---@type ActionBinding
    Standings = ActionBinding({
        label = "Standings (factions)", group = "General",
        keyboard = { Control.Single(Button.KeyboardY) },
    }),

    ---@type ActionBinding
    Career = ActionBinding({
        label = "Career (professions)", group = "General",
        keyboard = { Control.Single(Button.KeyboardK) },
    }),

    ---@type ActionBinding
    Holdings = ActionBinding({
        label = "Holdings (fleet, outposts, forces)", group = "General",
        keyboard = { Control.Single(Button.KeyboardP) },
    }),

    ---@type ActionBinding
    FlightPlan = ActionBinding({
        label = "Flight plan (new pilot's roadmap)", group = "General",
        keyboard = { Control.Single(Button.KeyboardB) },
    }),

    ---@type ActionBinding
    MessageLog = ActionBinding({
        label = "Message log", group = "General",
        keyboard = { Control.Single(Button.KeyboardL) },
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

    ---@type ActionBinding
    Regenerate = ActionBinding({
        label = "Regenerate system", group = "Debug",
        keyboard = { Control.Single(Button.KeyboardB) },
    }),
}

return GeneralActions
