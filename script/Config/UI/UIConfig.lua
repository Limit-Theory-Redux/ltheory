Config.ui.general = {
    defaultControl                   = "Background",
    controlBarHeight                 = 48,
    hudStyle                         = 1,
    sensorsDisplayed                 = false,
    cursorStyle                      = 1,    -- Enums.CursorStyles: the game's own cursors, or the system's
    cursorX                          = 1,
    cursorY                          = 1,

    hudScale                         = 1.0,  -- the in-game UI's size (Settings > Interface > UI Scale)

    drawHud                          = true, -- HUD shown when a game starts (V toggles it in game)

    -- The overview (R): the categories it lists, comma separated, and the
    -- column it sorts by (distance, name or type)
    overviewFilters                  = "celestial,station,gate,ship,asteroid,salvage,resource",
    overviewSort                     = "distance",
    overviewSortDescending           = false,
    overviewFilterOrder              = "celestial,station,gate,ship,asteroid,salvage,resource", -- the filter buttons, as dragged
    showIndicatorNames               = true, -- names next to ships, stations, gates and celestials in the view
    hudPopupTime                     = 5,    -- seconds a HUD popup stays after its news (Settings > HUD)
    hudFade                          = true, -- the HUD dims when idle, then hides (Settings > HUD)
    holdToConfirm                    = 0.6,  -- seconds a hold-to-confirm takes (a jump, undocking, dismissing, selling a hull)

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
