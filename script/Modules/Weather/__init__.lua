-- Space weather: ion storms between the stations, which slow and push travel, blind sensors and
-- the HUD, light up the fog and raise the risk and prices of the routes they lie on.
-- Settings: Config.game.weather (Config/General/WeatherConfig.lua).
return {
    Components = require("Modules.Weather.Components"),
    System = require("Modules.Weather.Systems.WeatherSystem"),
}
