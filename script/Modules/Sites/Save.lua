local SaveSchema = require("Core.Save.SaveSchema")
local Sites = require("Modules.Sites.Components")

-- What the Sites module saves: nothing of its own. A site's pieces are made again from its signal's
-- site spec and its record in the atlas (`Atlas`, in the discovery section), which keeps what was
-- salvaged or taken. Rules: doc/script/savegame.md

SaveSchema.transient(Sites.SitePiece, { entity = true, reason = "made again from its site's record" })

return true
