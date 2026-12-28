-- Comms: what ships and stations say over the radio. Design: doc/script/radio.md
local Comms = {
    Voice = require("Modules.Comms.Managers.RadioVoice"),
    Radio = require("Modules.Comms.Systems.RadioSystem"),
    Dockmasters = require("Modules.Comms.Managers.Dockmasters"),
    Reunions = require("Modules.Comms.Systems.ReunionSystem"),
}

---Forgets every call and whom they were to be about, for a new world.
function Comms.clear()
    Comms.Radio:clear()
    Comms.Dockmasters.clear()
    Comms.Reunions:clear()
end

return Comms
