local ActionBinding = require('Input.ActionBinding')
local Control = require('Input.Control')

local ShipActions = {
    ---@type ActionBinding
    ThrustX = ActionBinding({
        label = "Strafe right / left", group = "Flight",
        keyboard = { Control.Pair(Button.KeyboardD, Button.KeyboardA) },
        gamepad = { Control.GamepadAxis(Button.GamepadLeftStickX) },
    }),

    ---@type ActionBinding
    ThrustZ = ActionBinding({
        label = "Speed up / down (Hold to thrust: thrust)", group = "Flight",
        keyboard = { Control.Pair(Button.KeyboardW, Button.KeyboardS) },
        gamepad = { Control.GamepadAxis(Button.GamepadLeftStickY) },
    }),

    -- Sets the held speed to zero (Throttle setting: Hold speed).
    ---@type ActionBinding
    FullStop = ActionBinding({
        label = "Stop (set speed to 0)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardBackquote) },
    }),

    -- Flips the Throttle setting in flight.
    ---@type ActionBinding
    ThrottleMode = ActionBinding({
        label = "Throttle: hold speed / hold to thrust", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardComma) },
    }),

    ---@type ActionBinding
    ThrustY = ActionBinding({
        label = "Up / down", group = "Flight",
        keyboard = { Control.Pair(Button.KeyboardSpace, Button.KeyboardControlLeft) },
        gamepad = { Control.Pair(Button.GamepadDPadUp, Button.GamepadDPadDown) },
    }),

    ---@type ActionBinding
    Roll = ActionBinding({
        label = "Roll right / left", group = "Flight",
        keyboard = { Control.Pair(Button.KeyboardE, Button.KeyboardQ) },
        gamepad = { Control.Pair(Button.GamepadRightTrigger2, Button.GamepadLeftTrigger2) },
    }),

    ---@type ActionBinding
    Yaw = ActionBinding({
        label = "Steer left / right", group = "Flight",
        mouse = { Control.MouseX() },
        gamepad = { Control.GamepadAxis(Button.GamepadRightStickX) },
    }),

    ---@type ActionBinding
    Pitch = ActionBinding({
        label = "Steer up / down", group = "Flight",
        mouse = { Control.MouseY():invert() },
        gamepad = { Control.GamepadAxis(Button.GamepadRightStickY):invert() },
    }),

    ---@type ActionBinding
    Boost = ActionBinding({
        label = "Boost", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardShiftLeft), Control.Single(Button.KeyboardShiftRight) },
        gamepad = { Control.GamepadAxis(Button.GamepadLeftTrigger) },
    }),

    ---@type ActionBinding
    Fire = ActionBinding({
        label = "Fire", group = "Flight",
        mouse = { Control.Single(Button.MouseLeft) },
        gamepad = { Control.GamepadAxis(Button.GamepadRightTrigger) },
    }),

    -- Picks the contact nearest the reticle; again, the next one there (`PlayerAim`).
    -- Right click frees the cursor from steering, to point at things and use the HUD; again (over
    -- nothing) it steers again. Over a thing, it opens that thing's menu (`FlightPointer`).
    ---@type ActionBinding
    FreeCursor = ActionBinding({
        label = "Free the cursor (again: fly)", group = "Flight",
        mouse = { Control.Single(Button.MouseRight) },
        gamepad = { Control.Single(Button.GamepadSelect) },
    }),

    -- Locks what is at the middle of the view, or at the free cursor (`FlightPointer:lockAhead`).
    ---@type ActionBinding
    LockAhead = ActionBinding({
        label = "Lock what you look at (again: the one behind)", group = "Flight",
        mouse = { Control.Single(Button.MouseMiddle) },
        gamepad = { Control.Single(Button.GamepadWest) },
    }),

    ---@type ActionBinding
    LockTarget = ActionBinding({
        label = "Target nearest the reticle (again: next)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardTab) },
    }),

    -- The same step on a controller, whose button for it locks when pressed.
    ---@type ActionBinding
    StepTarget = ActionBinding({
        label = "Target nearest the reticle (hold)", group = "Flight",
        gamepad = { Control.Single(Button.GamepadWest) },
    }),

    ---@type ActionBinding
    ClearTarget = ActionBinding({
        label = "Clear target", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardBackspace) },
        gamepad = { Control.Single(Button.GamepadEast) },
    }),

    ---@type ActionBinding
    NearestTarget = ActionBinding({
        hidden = true, -- not used by the game yet
        keyboard = { Control.Single(Button.KeyboardN), },
        gamepad = { Control.Single(Button.GamepadWest) },
    }),

    ---@type ActionBinding
    Dock = ActionBinding({
        -- Not in Settings > Controls, so it can't be rebound: the action line names its key
        -- (`PlayerDockingSystem`).
        hidden = true,
        keyboard = { Control.Single(Button.KeyboardF) },
        gamepad = { Control.Single(Button.GamepadNorth) },
    }),

    ---@type ActionBinding
    Undock = ActionBinding({
        -- Not in Settings > Controls, so it can't be rebound: the action line names its key
        -- (`PlayerDockingSystem`).
        hidden = true,
        keyboard = { Control.Single(Button.KeyboardJ) },
        gamepad = { Control.Single(Button.GamepadSouth) },
    }),

    -- Held with another of the player's ships as the target, the player goes over to it (`ShipSwitch`). The dock key:
    -- with a station in reach, it is the station's.
    ---@type ActionBinding
    FlyShip = ActionBinding({
        hidden = true,
        keyboard = { Control.Single(Button.KeyboardF) },
        gamepad = { Control.Single(Button.GamepadNorth) },
    }),

    -- Says over the radio what the HUD's line offers (`PlayerCalls`): answers a call for help. The undock
    -- key: with the ship in a port, it is the port's.
    ---@type ActionBinding
    Answer = ActionBinding({
        hidden = true,
        keyboard = { Control.Single(Button.KeyboardJ) },
        gamepad = { Control.Single(Button.GamepadSouth) },
    }),

    ---@type ActionBinding
    Salvage = ActionBinding({
        label = "Salvage wreck (hold)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardV) },
        gamepad = { Control.Single(Button.GamepadRightThumb) },
    }),

    ---@type ActionBinding
    Mine = ActionBinding({
        label = "Mine the rock ahead", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardR) },
        gamepad = { Control.Single(Button.GamepadDPadRight) },
    }),

    ---@type ActionBinding
    Prospect = ActionBinding({
        label = "Prospect the rocks round you", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardG) },
        gamepad = { Control.Single(Button.GamepadDPadLeft) },
    }),

    ---@type ActionBinding
    ScanView = ActionBinding({
        label = "Scan the target (hold), or show the rock's ore (on / off)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardZ) },
    }),

    ---@type ActionBinding
    SystemScan = ActionBinding({
        label = "System scan", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardH) },
    }),

    -- Switches the ship's cloaks on or off (`CloakSystem`).
    ---@type ActionBinding
    Cloak = ActionBinding({
        label = "Cloak (on / off)", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardSemicolon) },
    }),

    ---@type ActionBinding
    TravelDrive = ActionBinding({
        label = "Travel drive", group = "Flight",
        keyboard = { Control.Single(Button.KeyboardT) },
        gamepad = { Control.Single(Button.GamepadLeftThumb) },
    }),

    -- While the travel drive runs the wheel is its throttle, not the chase camera's zoom: flying the
    -- drive by hand needs its speed at hand, and Ctrl and Shift (the usual modifiers) are flight keys.
    ---@type ActionBinding
    DriveSpeed = ActionBinding({
        label = "Travel drive speed (while it runs)", group = "Flight",
        mouse = { Control.MouseWheel() },
        keyboard = { Control.Pair(Button.KeyboardPageUp, Button.KeyboardPageDown) },
    }),

    -- While the player steers (the drive idle) the wheel picks the weapon group the trigger fires
    -- (`PlayerWeaponGroups`): down the next, up the one before. With the cursor freed it zooms the
    -- chase camera instead.
    ---@type ActionBinding
    WeaponGroup = ActionBinding({
        label = "Weapon group: next / before (while steering)", group = "Flight",
        mouse = { Control.MouseWheel() },
    }),

    -- The picked ships attack the player's target (`FleetGroupKeys`). Unbound by default: the gamepad's
    -- Select frees the cursor.
    ---@type ActionBinding
    SquadAttackTarget = ActionBinding({
        label = "Picked ships: attack your target", group = "Fleet",
    }),

    -- Hold for the order wheel of the picked ships, the right stick points (`FleetGroupKeys`).
    ---@type ActionBinding
    SquadScramble = ActionBinding({
        label = "Order wheel for the picked ships (hold)", group = "Fleet",
        gamepad = { Control.Single(Button.GamepadMode) },
    }),
    -- The fleet's groups (`FleetGroupKeys`): a digit picks group 0-9, twice every own ship; Ctrl+digit makes
    -- the picked ships that group; held in flight, the group's order wheel. In flight and on the map's
    -- Command tab.
    ---@type ActionBinding
    FleetGroup1 = ActionBinding({
        label = "Fleet group 1: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey1) },
    }),

    ---@type ActionBinding
    FleetGroup2 = ActionBinding({
        label = "Fleet group 2: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey2) },
    }),

    ---@type ActionBinding
    FleetGroup3 = ActionBinding({
        label = "Fleet group 3: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey3) },
    }),

    ---@type ActionBinding
    FleetGroup4 = ActionBinding({
        label = "Fleet group 4: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey4) },
    }),

    ---@type ActionBinding
    FleetGroup5 = ActionBinding({
        label = "Fleet group 5: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey5) },
    }),

    ---@type ActionBinding
    FleetGroup6 = ActionBinding({
        label = "Fleet group 6: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey6) },
    }),

    ---@type ActionBinding
    FleetGroup7 = ActionBinding({
        label = "Fleet group 7: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey7) },
    }),

    ---@type ActionBinding
    FleetGroup8 = ActionBinding({
        label = "Fleet group 8: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey8) },
    }),

    ---@type ActionBinding
    FleetGroup9 = ActionBinding({
        label = "Fleet group 9: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey9) },
    }),

    ---@type ActionBinding
    FleetGroup0 = ActionBinding({
        label = "Fleet group 0: pick, hold for orders (Ctrl: make it the picked ships)", group = "Fleet",
        keyboard = { Control.Single(Button.KeyboardKey0) },
    }),
}

-- Invert Vertical Look (GameState.input.invertPitch) is applied by PlayerController
-- every frame, so it covers mouse and gamepad and changes without a restart.

return ShipActions
