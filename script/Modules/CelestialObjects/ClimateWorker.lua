-- Worker script of a world's climate map (`ClimateMap`, doc/script/climate.md): its seasons, winds and
-- rain solved off the main thread (`PlanetClimate` sends it), its cubes' texels written to a file.
--
-- Task: { inputs (`ClimateInputs`), summary (`ClimateSummary`), land and elevation (each cell's share of
--         land and its land's mean height, m: `ClimateMap.landFace`), n (cells a face's side),
--         substellar (a locked world's substellar direction, or nil), path (where the texels go) }.
-- The file: the climate cube's texels, then the wind cube's (`ClimateMap.texels`). The result:
-- { sweeps (the seasons' solve's), bytes (the file's size) }.
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;' .. package.path

require('Init')

local WorkerFunction = require("Core.Util.WorkerFunction")
local ClimateMap = require("Modules.CelestialObjects.ClimateMap")
local ffi = require("ffi")

Run = WorkerFunction.Create(function(task)
    local map = ClimateMap.solve(task.inputs, task.summary, task.land, task.n, task.substellar, task.elevation)
    local climate, wind, bytes = ClimateMap.texels(map)
    local file = assert(io.open(task.path, "wb"))
    file:write(ffi.string(climate, bytes))
    file:write(ffi.string(wind, bytes))
    file:close()
    return { sweeps = map.iterations, bytes = 2 * bytes }
end)
