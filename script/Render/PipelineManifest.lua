-- The pipelines the scene's passes have drawn with, kept across runs: their shaders' names, their
-- state and the pass, one a line in the user's files (`pipelines.txt`). A run learns the ones it
-- draws (`record`), and the next has them made ahead of their first draw (`load`, then
-- `RenderCoreSystem:warm`): a pipeline drawn for the first time otherwise waits on its shaders'
-- compile (an effect, a ship of a new style, a weapon's first shot). The game ships the ones its
-- own runs drew (`res/pipelines.txt`, the user's file of a run through the game copied there), so
-- a first run is warm too; the user's file adds what it has learned since.
--
-- Beside them, in a list of its own (`pipelines_late.txt`, `res/pipelines_late.txt`), those a frame of
-- any other pass had to wait for (a bake, a light, a shadow): with what the pass draws to
-- (`Renderer:takeLatePipeline`) in place of the scene pass's name.

local Pipelines = require("Render.Pipelines")

local PipelineManifest = {}

-- The state fields kept (`Pipelines.get`'s), in their order on a line.
local FIELDS = { "blend", "cull", "depthTest", "depthWrite", "depthFunc", "topology", "vertex" }
-- Seconds between saves of what was learned.
local SAVE_EVERY = 2

local known = {}
-- The lists: each one's file (the user's, and the one the game ships with in `res`), and its lines.
local scene = { file = 'pipelines.txt', lines = {}, dirty = false }
local late = { file = 'pipelines_late.txt', lines = {}, dirty = false }
local savedAt = -math.huge

local function path(book)
    return (Config.paths and Config.paths.files or './') .. book.file
end

local function encode(v)
    if v == nil then return "-" end
    if v == true then return "T" end
    if v == false then return "F" end
    return tostring(tonumber(v))
end

local function decode(s)
    if s == "-" then return nil end
    if s == "T" then return true end
    if s == "F" then return false end
    return tonumber(s)
end

---@param book table
---@param line string
local function add(book, line)
    if known[line] then return end
    known[line] = true
    book.lines[#book.lines + 1] = line
    book.dirty = true
end

---Learns that the pass `where` drew with `shader` in `state` (once per kind).
---@param where string "opaque", "additive" or "alpha"
---@param shader Shader
---@param state PipelineState
function PipelineManifest.record(where, shader, state)
    local names = Cache.ShaderNames(shader)
    if not names then return end
    local parts = { where, names[1], names[2] }
    for _, field in ipairs(FIELDS) do parts[#parts + 1] = encode(state[field]) end
    add(scene, table.concat(parts, "\t"))
end

---Learns a pipeline a frame had to wait for (once per kind), unless its shader is none of `Cache.Shader`'s.
---@param pipeline string As `Renderer:takeLatePipeline` gives it: the state in the order of `FIELDS`
function PipelineManifest.recordLate(pipeline)
    local shader, targets, state = pipeline:match("^(%d+)\t(%S+)\t(.+)$")
    local names = shader and Cache.ShaderNamesOf(tonumber(shader))
    if names then add(late, table.concat({ targets, names[1], names[2], state }, "\t")) end
end

-- Whether a shader's source is in this build's files, by kind ("vertex" or "fragment"), known once.
local present = {}
local function hasShader(kind, name)
    local key = kind .. "/" .. name
    if present[key] == nil then
        local f = io.open('./res/shader/' .. key .. '.glsl', "r")
        present[key] = f ~= nil
        if f then f:close() end
    end
    return present[key]
end

---Reads the list in `file` into `list` (each new kind once); with `own`, its lines are the user's
---(written back by `saveIfDue`), else the shipped list's. A line whose shaders this build lacks (one
---another build learned) or that tests the scene's depth another way is dropped, and is not written back.
local function read(book, file, list, own)
    local f = io.open(file, "r")
    if not f then return end
    for line in f:lines() do
        local parts = {}
        for part in line:gmatch("[^\t]+") do parts[#parts + 1] = part end
        if #parts == 3 + #FIELDS and not known[line]
            and hasShader("vertex", parts[2]) and hasShader("fragment", parts[3]) then
            local state = {}
            for i, field in ipairs(FIELDS) do state[field] = decode(parts[3 + i]) end
            if book == late or not state.depthTest or state.depthFunc == Pipelines.SceneDepthFunc then
                known[line] = true
                if own then book.lines[#book.lines + 1] = line end
                list[#list + 1] = { where = parts[1], vs = parts[2], fs = parts[3], state = state }
            end
        end
    end
    f:close()
end

---@param book table
local function load(book)
    local list = {}
    read(book, './res/' .. book.file, list, false)
    read(book, path(book), list, true)
    return list
end

---What the game ships with and what earlier runs learned: each { where, vs, fs, state }; those of the
---scene's passes, and those frames waited for, whose `where` is what they draw to.
---@return { where: string, vs: string, fs: string, state: PipelineState }[] scene
---@return { where: string, vs: string, fs: string, state: PipelineState }[] late
function PipelineManifest.load()
    return load(scene), load(late)
end

---Writes what was learned, when there is something new and the last save is `SAVE_EVERY` ago.
---@param now number Seconds
function PipelineManifest.saveIfDue(now)
    if now - savedAt < SAVE_EVERY then return end
    for _, book in ipairs { scene, late } do
        if book.dirty then
            savedAt = now
            local file = io.open(path(book), "w")
            if file then
                file:write(table.concat(book.lines, "\n"), "\n")
                file:close()
                book.dirty = false
            end
        end
    end
end

return PipelineManifest
