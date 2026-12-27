local ActionBinding = require('Input.ActionBinding')
local Control = require('Input.Control')

--- Photo mode and the cinematic camera (PhotoModeSystem, CinematicDirector).
--- The free-fly keys of photo mode are the free camera's (CameraActions), its
--- flying speed among them (Ctrl + wheel). Its panel has a slider or a switch
--- for each of these, and more.
local PhotoActions = {
    ---@type ActionBinding
    Toggle = ActionBinding({
        label = "Photo mode", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardO) },
    }),

    ---@type ActionBinding
    Cinematic = ActionBinding({
        label = "Cinematic camera", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardU) },
    }),

    ---@type ActionBinding
    NextShot = ActionBinding({
        label = "Next shot (cinematic camera)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardTab) },
    }),

    ---@type ActionBinding
    Fov = ActionBinding({
        label = "Field of view (photo mode)", group = "Photo",
        mouse = { Control.MouseWheel() },
    }),

    ---@type ActionBinding
    Exposure = ActionBinding({
        label = "Exposure up / down (photo mode)", group = "Photo",
        keyboard = { Control.Pair(Button.KeyboardKey2, Button.KeyboardKey1) },
    }),

    ---@type ActionBinding
    Aperture = ActionBinding({
        label = "Depth of field stronger / weaker (photo mode)", group = "Photo",
        keyboard = { Control.Pair(Button.KeyboardKey4, Button.KeyboardKey3) },
    }),

    ---@type ActionBinding
    FocusPick = ActionBinding({
        label = "Focus on what is under the cursor (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardF) },
        mouse = { Control.Single(Button.MouseMiddle) },
    }),

    ---@type ActionBinding
    DepthOfField = ActionBinding({
        label = "Depth of field on / off (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardG) },
    }),

    ---@type ActionBinding
    Vignette = ActionBinding({
        label = "Vignette: next strength (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardX) },
    }),

    ---@type ActionBinding
    Grain = ActionBinding({
        label = "Film grain: next strength (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardN) },
    }),

    ---@type ActionBinding
    Letterbox = ActionBinding({
        label = "Frame: next aspect ratio (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardL) },
    }),

    ---@type ActionBinding
    Grade = ActionBinding({
        label = "Colour look: next (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardC) },
    }),

    ---@type ActionBinding
    GradeBack = ActionBinding({
        label = "Colour look: previous (photo mode)", group = "Photo",
        keyboard = {
            Control.Combo(Button.KeyboardShiftLeft, Button.KeyboardC),
            Control.Combo(Button.KeyboardShiftRight, Button.KeyboardC),
        },
    }),

    ---@type ActionBinding
    Time = ActionBinding({
        label = "Time: frozen, slow motion, live (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardT) },
    }),

    ---@type ActionBinding
    ShowShip = ActionBinding({
        label = "Show / hide your ship (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardJ) },
    }),

    ---@type ActionBinding
    Reset = ActionBinding({
        label = "Level the roll and reset the field of view (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardR) },
    }),

    ---@type ActionBinding
    HidePanel = ActionBinding({
        label = "Hide / show the photo panel (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardZ) },
    }),

    ---@type ActionBinding
    HiResShot = ActionBinding({
        label = "Hi-res screenshot (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardEnter) },
    }),

    ---@type ActionBinding
    ContractShot = ActionBinding({
        label = "Picture for a photo contract, no file (photo mode)", group = "Photo",
        keyboard = { Control.Single(Button.KeyboardV) },
    }),
}

return PhotoActions
