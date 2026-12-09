-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class Sound
Sound = {}

-- Loads a sound file. Sounds longer than 10 seconds are streamed from the
-- file while they play, so it has to stay in place; shorter ones are decoded
-- into memory.
--
-- Logs an error and returns nothing if the file cannot be read.
---@param path string
---@param isLooping boolean
---@return Sound?
function Sound.Load(path, isLooping) end

-- Length of the sound in seconds.
---@return number
function Sound:getDuration() end

---@return string
function Sound:getPath() end

-- Whether the sound is streamed from its file instead of held in memory.
---@return boolean
function Sound:isStreaming() end
