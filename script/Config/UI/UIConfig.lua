Config.ui.general = {
    defaultControl                   = "Background",
    controlBarHeight                 = 48,
    hudStyle                         = 1,
    sensorsDisplayed                 = false,
    cursorSmooth                     = "cursor/cursor1-small",
    cursorSimple                     = "cursor/simple_cursor",
    cursor                           = "cursor/simple_cursor",
    cursorStyle                      = 1,
    cursorX                          = 1,
    cursorY                          = 1,

    hudScale                         = 1.0,  -- the in-game UI's size (Settings > Interface > UI Scale)

    drawHud                          = true, -- HUD shown when a game starts (V toggles it in game)
    showIndicatorNames               = true, -- names at the HUD's marks of planets, stations and ships
    hudPopupTime                     = 5,    -- seconds a HUD popup stays after its news (Settings > HUD)
    hudPreset                        = "limited", -- the HUD preset: "off", "limited" or "full" (Settings > HUD)
    hudMissions                      = "on", -- the mission tracker: "on" or "off" (Settings > Interface)
    hudRadio                         = "all", -- radio calls: "all", "important" or "off" (Settings > Interface)
    tutorials                        = true, -- tutorial missions handed when first relevant (Settings > Interface)
    stationView                      = true, -- docking opens on a view of the station (Settings > Interface)
    devTools                         = false, -- developer tools in the map's and the pause menu (Settings > Interface)
    perfPanel                        = false, -- the performance panel in the bottom-right corner (Settings > Interface)
    lowFpsSlowdown                   = true, -- the world slows down at very low frame rates (Settings > Interface; Core/Util/SimPace)
    intro                            = true, -- the intro before the main menu (Settings > Interface; UI/Intro)

    rangeDistances = {3000.0, 6000.0, 10000.0}, -- maximum distances within which objects appear on tactical map

    -- Trackers
    showTrackers                     = true,
    maxTrackingRange                 = 500000,
    trackerBracketingRenderDistances = {
        Planet   = math.huge,
        Asteroid = 25000,
        Jumpgate = 50000,
        Station  = math.huge,
        Ship     = 25000,
        Colony   = 200000,
    },
    trackerObjectOcclusion           = 0.1
}
