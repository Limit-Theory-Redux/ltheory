local self = {
    Escape            = Button.KeyboardEscape,
    SystemMap         = Button.KeyboardTab,
    ToggleSound       = Button.KeyboardF8,
    ToggleProfiler    = Button.KeyboardF10,
    ToggleFullscreen  = Button.KeyboardEnter,  -- with Alt held (Application:handleAppInput)
    Screenshot        = Button.KeyboardF12,
    TimeAccel         = Button.KeyboardF4,     -- held: time runs faster (H is Hail)
    ToggleMetrics     = Button.KeyboardF6,     -- K is the Career tab
    ToggleLights      = Button.KeyboardL,
    AutoNav           = Button.KeyboardM,      -- TODO: move to ShipBindings.lua
    Pause             = Button.KeyboardPause,  -- P is the Holdings tab
    ToggleHUD         = Button.KeyboardF9,
    ToggleSensors     = Button.KeyboardZ,      -- TODO: move to ShipBindings.lua
    ToggleWireframe   = Button.KeyboardF11,    -- the physics debug view (collider wireframes)
    CameraFirstPerson = Button.KeyboardF1,
    CameraChase       = Button.KeyboardF2,
    CameraOrbit       = Button.KeyboardF3,
    Exit              = Button.SystemExit, -- Modifier.Ctrl + Button.W or Modifier.Alt + Button.Q
}

return self
