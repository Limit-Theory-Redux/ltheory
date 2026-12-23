Config.org                       = 'Meridian'
Config.app                       = 'Meridian'

Config.orgInfo                   = {
    repository = "",
    discord = "",
    wiki = "",
    blog = "",
    reddit = ""
}

Config.gameTitle                 = "Meridian"

Config.userInitFilename          = "user"
Config.userInitFiletype          = ".ini"

Config.timeToResetToSplashscreen = 60

Config.paths                     = {
    files         = Directory.GetPrefPath(Config.org, Config.app), -- base directory using environment-agnostic path
    soundAmbiance = "./res/sound/system/audio/music/",
    soundEffects  = "./res/sound/system/audio/fx/",
    soundVoice    = "./res/sound/system/audio/voice/",
    enums         = "./script/Enums/",
    types         = "./script/Types/"
}

-- Initialize SubConfigTables
---@class (exact) ConfigAudio
Config.audio                     = {}
---@class (exact) ConfigDebug
Config.debug                     = {}
---@class (exact) ConfigEcon
Config.econ                      = {}
---@class (exact) ConfigGen
Config.gen                       = {}
---@class (exact) ConfigGame
Config.game                      = {}
---@class (exact) ConfigRender
Config.render                    = {}
---@class (exact) ConfigUI
Config.ui                        = {}
---@class (exact) ConfigWeapons
Config.weapons                   = {}

function Config.getCurrentTimestamp()
    local utc = os.date("!*t")
    if type(utc) == "table" then
        return os.time(utc)
    end
    return os.time()
end
