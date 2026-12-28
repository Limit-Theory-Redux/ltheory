-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class BattlePiece
BattlePiece = {}

-- Has a piece composed and computed in the background: always the same one for the same arguments.
--
-- `last` is the family of the piece before, and this one is of another; `without` names a part that isn't made.
-- Both can be empty. Its sounds take about a megabyte a second of music, and go with it: what plays plays on.
--
-- With `is_hurried` several threads work on it, for a loading screen; else a single one does,
-- beside the game.
--
-- In a run nobody listens to (`LTHEORY_MUTE`, `LTHEORY_BACKGROUND`, no output device) it is never ready.
---@param seed integer
---@param last string
---@param without string
---@param isHurried boolean
---@return BattlePiece
function BattlePiece.Compose(seed, last, without, isHurried) end

-- Whether all of its parts are there.
---@return boolean
function BattlePiece:isReady() end

-- What it feels like, in a word; empty until it is ready.
---@return string
function BattlePiece:getFamily() end

-- The length of a bar in seconds; 0 until it is ready.
---@return number
function BattlePiece:getBar() end

-- A part of it by its name: "Ground", "Drive", "Bass", "Motion", "Chords", "Tune", "Crown" and "Danger" are equally
-- long and loop; "Strike", a blow that opens or closes the piece, is played once.
--
-- Nothing if the part isn't there, or not yet.
---@param part string
---@return Sound?
function BattlePiece:getSound(part) end
