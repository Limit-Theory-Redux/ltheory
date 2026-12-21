--[[----------------------------------------------------------------------------
  headless-economy: shared headless LuaJIT bootstrap for Meridian economy tools.

  Builds on tools/lib/headless_env.lua (package.path, Class, Toml, Log, Math,
  Enums, WeaponEnums, CombatEnums, RNG, GameConfig) and adds the shared economy
  engine shims: Shared.Audio.Sfx, ComponentStub, SeedStub, ItemDefs/Items,
  ProductionDefs/Productions, and the core Economy components.

  Used by tools/economy-sim.lua and tools/bench-market-update.lua so both tools
  stay aligned with live-game modules without duplicating stubs.
----------------------------------------------------------------------------]]

local HeadlessEconomy = {}

---@class HeadlessEntity : Entity
---@field name string
---@field comps table<unknown, unknown>
---@field marketKey? string
---@field isHideout? boolean
---@field system? table<string, unknown>
---@field add fun(self: HeadlessEntity, component: unknown): unknown
---@field get fun(self: HeadlessEntity, cls: unknown): unknown
---@field isValid fun(self: HeadlessEntity): boolean

---@class HeadlessEconomyEnv
---@field repoRoot string
---@field HeadlessEnv table<string, unknown>
---@field ComponentStub unknown
---@field SeedStub unknown
---@field Items unknown
---@field Productions unknown
---@field StockComponent unknown
---@field ProductionComponent unknown
---@field WorkforceComponent unknown
---@field OrderBookComponent unknown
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
    local entity = { name = name or "Entity", comps = {} }
    function entity:add(component)
        self.comps[getmetatable(component)] = component
        return component
    end
    function entity:get(cls) return self.comps[cls] end
    function entity:isValid() return true end
    return entity --[[@as HeadlessEntity]]
end

--- Initialize the headless economy environment and return bootstrapped handles.
---@param opts? { repoRoot?: string, quietWarn?: boolean }
---@return HeadlessEconomyEnv env
function HeadlessEconomy.setup(opts)
    opts = opts or {}
    local repoRoot = opts.repoRoot or defaultRepoRoot()

    local HeadlessEnv = dofile(repoRoot .. "/tools/lib/headless_env.lua")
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
    local ComponentStub = package.loaded["Core.ECS.Component"]
    if not ComponentStub then
        ComponentStub = Class("Component", function() end)
        function ComponentStub:setComponentName(name) self.componentName = name end
        function ComponentStub:getComponentName() return self.componentName end
        package.loaded["Core.ECS.Component"] = ComponentStub
    end

    -- Seed component stub (used by PlayerFactories and stations).
    local CoreComponents = package.loaded["Modules.Core.Components"]
    local SeedStub = CoreComponents and CoreComponents.Seed
    if not SeedStub then
        SeedStub = Class("SeedComponent", function(self, seed) self.seed = seed end)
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
    local StockComponent = require("Modules.Economy.Components.StockComponent")
    local ProductionComponent = require("Modules.Economy.Components.ProductionComponent")
    local WorkforceComponent = require("Modules.Economy.Components.WorkforceComponent")
    local OrderBookComponent = require("Modules.Economy.Components.OrderBookComponent")

    package.loaded["Modules.Economy.Components"] = {
        Stock = StockComponent,
        Production = ProductionComponent,
        Workforce = WorkforceComponent,
        OrderBook = OrderBookComponent,
    }

    return {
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
end

return HeadlessEconomy
