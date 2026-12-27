-- Comms: what ships and stations say over the radio. Design: doc/script/radio.md
return {
    Voice = require("Modules.Comms.Managers.RadioVoice"),
    Radio = require("Modules.Comms.Systems.RadioSystem"),
    Dockmasters = require("Modules.Comms.Managers.Dockmasters"),
}
