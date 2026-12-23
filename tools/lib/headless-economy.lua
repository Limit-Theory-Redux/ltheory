--[[----------------------------------------------------------------------------
  headless-economy: shared headless LuaJIT bootstrap for Meridian economy tools.

  Builds on tools/lib/headless_env.lua (package.path, Class, Toml, Log, Math,
  Enums, WeaponEnums, CombatEnums, RNG, GameConfig) and adds the shared economy
  engine shims: Shared.Audio.Sfx, ComponentStub, SeedStub, ItemDefs/Items,
  ProductionDefs/Productions, and the core Economy components.

  Used by tools/economy-sim.lua and tools/benchmarks/bench-market-update.lua so both tools
  stay aligned with live-game modules without duplicating stubs.
----------------------------------------------------------------------------]]

---@class (exact) HeadlessEconomy
---@field makeEntity fun(name?: string): HeadlessEntity
---@field setup fun(opts?: { repoRoot?: string, quietWarn?: boolean }): HeadlessEconomyEnv
local HeadlessEconomy = {}

---@class (exact) HeadlessSeedComponent : Component
---@field seed integer
---@field getSeed fun(self: HeadlessSeedComponent): integer
---@overload fun(seed: integer): HeadlessSeedComponent

---@class (exact) HeadlessSystemOre
---@field def ItemDefinition
---@field weight? number

---@class (exact) HeadlessSystemRef
---@field id? integer
---@field index integer
---@field name? string
---@field hostility? integer
---@field ruleset? string
---@field home? boolean
---@field polityId? integer
---@field stations? HeadlessEntity[]
---@field links? HeadlessSystemRef[]
---@field ores? HeadlessSystemOre[]

---@class (exact) HeadlessEntity : Entity
---@field name string
---@field comps table<Component, Component>
---@field marketKey? string
---@field marketRefreshedAt? number
---@field isHideout? boolean
---@field system? HeadlessSystemRef

---@class (exact) HeadlessEconomyEnv
---@field repoRoot string
---@field HeadlessEnv HeadlessEnv
---@field ComponentStub Component
---@field SeedStub HeadlessSeedComponent
---@field Items Items
---@field Productions Productions
---@field StockComponent StockComponent
---@field ProductionComponent ProductionComponent
---@field WorkforceComponent WorkforceComponent
---@field OrderBookComponent OrderBookComponent
---@field makeEntity fun(name?: string): HeadlessEntity

--- Resolve the repository root from this module's path.
---@return string
local function defaultRepoRoot()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]lib[/\\]headless%-economy%.lua$") or "."
end

--- Create a lightweight stand-in ECS entity (a bag of components keyed by class).
---@param name? string
---@return HeadlessEntity
function HeadlessEconomy.makeEntity(name)
    local entityRaw = { name = name or "Entity", comps = {} }
    local entity = entityRaw --[[@as HeadlessEntity]]
    ---@generic T : Component
    ---@param component T
    ---@return T
    function entity:add(component)
        local key = getmetatable(component) --[[@as Component]]
        self.comps[key] = component
        return component
    end
    ---@generic T : Component
    ---@param cls T
    ---@return T|nil
    function entity:get(cls) return self.comps[cls] end
    ---@return boolean
    function entity:isValid() return true end
    return entity
end

--- Initialize the headless economy environment and return bootstrapped handles.
---@param opts? { repoRoot?: string, quietWarn?: boolean }
---@return HeadlessEconomyEnv env
function HeadlessEconomy.setup(opts)
    opts = opts or {}
    local repoRoot = opts.repoRoot or defaultRepoRoot()

    local toolsPath = repoRoot .. "/tools/?.lua"
    if not package.path:find(toolsPath, 1, true) then
        package.path = toolsPath .. ";" .. package.path
    end

    local HeadlessEnv = require("lib.headless_env")
    HeadlessEnv.setup({
        repoRoot = repoRoot,
        loadGameConfig = true,
        quietWarn = opts.quietWarn,
    })

    -- Audio stub: economy managers (e.g. MarketEvents) require Shared.Audio.Sfx
    -- which otherwise tries to bind engine audio cues and weapon mount classes.
    if not package.loaded["Shared.Audio.Sfx"] then
        package.loaded["Shared.Audio.Sfx"] = setmetatable({}, {
            __index = function() return function() end end,
        })
    end

    -- Minimal ECS Component stub: economy components only set/get a name and
    -- hold their own Lua fields.
    ---@type Component|nil
    local ComponentStub = package.loaded["Core.ECS.Component"]
    if not ComponentStub then
        ComponentStub = Class("Component", function() end) --[[@as Component]]
        ---@param name string
        function ComponentStub:setComponentName(name) self.componentName = name end
        function ComponentStub:getComponentName() return self.componentName end
        package.loaded["Core.ECS.Component"] = ComponentStub
    end

    -- Seed component stub (used by PlayerFactories and stations).
    ---@type { Seed?: HeadlessSeedComponent }|nil
    local CoreComponents = package.loaded["Modules.Core.Components"]
    ---@type HeadlessSeedComponent|nil
    local SeedStub = CoreComponents and CoreComponents.Seed
    if not SeedStub then
        SeedStub = Class("SeedComponent", function(self, seed) self.seed = seed end) --[[@as HeadlessSeedComponent]]
        function SeedStub:getSeed() return self.seed end
        function SeedStub:setComponentName() end
        package.loaded["Modules.Core.Components"] = { Seed = SeedStub }
    end

    -- Real game registries
    require("Shared.Definitions.ItemDefs")
    local Items = require("Shared.Registries.Items")
    require("Shared.Definitions.ProductionDefs")
    local Productions = require("Shared.Registries.Productions")

    -- Core economy components (avoiding engine-bound components in __init__.lua)
    local StockComponent = require("Modules.Economy.Components.StockComponent") --[[@as StockComponent]]
    local ProductionComponent = require("Modules.Economy.Components.ProductionComponent") --[[@as ProductionComponent]]
    local WorkforceComponent = require("Modules.Economy.Components.WorkforceComponent") --[[@as WorkforceComponent]]
    local OrderBookComponent = require("Modules.Economy.Components.OrderBookComponent") --[[@as OrderBookComponent]]

    package.loaded["Modules.Economy.Components"] = {
        Stock = StockComponent,
        Production = ProductionComponent,
        Workforce = WorkforceComponent,
        OrderBook = OrderBookComponent,
    }

    ---@type HeadlessEconomyEnv
    local result = {
        repoRoot = repoRoot,
        HeadlessEnv = HeadlessEnv,
        ComponentStub = ComponentStub,
        SeedStub = SeedStub,
        Items = Items,
        Productions = Productions,
        StockComponent = StockComponent,
        ProductionComponent = ProductionComponent,
        WorkforceComponent = WorkforceComponent,
        OrderBookComponent = OrderBookComponent,
        makeEntity = HeadlessEconomy.makeEntity,
    }
    return result
end

return HeadlessEconomy
