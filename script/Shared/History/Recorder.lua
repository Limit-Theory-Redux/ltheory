-- Design: doc/script/history.md

---Records a history as it runs (`CivModel`), for a timelapse: a snapshot every `every` years of who
---controls each system, its rival (the strongest other faction present, 0 for none) and whether it is
---contested, the capitals, each system's stations, the wars on and each living sworn faction's liege
---(faction id -> liege id), with the number of events up to then. Plain data, cheap (a few array
---copies a snapshot), so it runs with the history at generation.
---@class HistoryRecorder
local Recorder = {}

---@param model CivModel
---@return table frame
function Recorder.snapshot(model)
    local owners, capitals, stations, rivals, contested = {}, {}, {}, {}, {}
    for i, s in ipairs(model.systems) do
        owners[i], capitals[i], stations[i] = s.owner or 0, s.capital, s.stations
        rivals[i], contested[i] = s.rival or 0, s.contested
    end
    local wars = {}
    for key in pairs(model.activeWars) do wars[#wars + 1] = key end
    table.sort(wars)
    local lieges = {}
    for _, f in ipairs(model.factions) do
        if f.alive and f.liege then lieges[f.id] = f.liege end
    end
    return { year = model.year, owners = owners, capitals = capitals, stations = stations, rivals = rivals,
        contested = contested, wars = wars, lieges = lieges, events = #model.events }
end

---Runs the model `years` more years, a snapshot after every `every` (and one before), and returns them.
---Into `frames` when given, each as it is taken: a caller running the history over frames (a task) can
---play the frames while the rest are made.
---@param model CivModel
---@param years number
---@param every number
---@param snapshot (fun(model: CivModel): table)|nil A frame of the caller's own instead of `Recorder.snapshot`
---@param frames table[]|nil
---@return table[] frames
function Recorder.run(model, years, every, snapshot, frames)
    snapshot = snapshot or Recorder.snapshot
    frames = frames or {}
    frames[#frames + 1] = snapshot(model)
    local target = model.year + years
    while model.year < target do
        model:run(math.min(every, target - model.year), 1)
        frames[#frames + 1] = snapshot(model)
    end
    return frames
end

return Recorder
