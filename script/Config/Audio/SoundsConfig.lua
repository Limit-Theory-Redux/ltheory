local SFXObject = require("Types.SFXObject")

Config.audio.sounds = {
    click = SFXObject:create {
        name = "UI Click",
        path = "click.wav",
        volume = 0.0,
        isLooping = false
    },
}
