--- Shared LuaLS type contracts for HmGui and UI helpers.
--- Pure annotation module; defines no runtime globals.

--- An RGB color tuple with components in [0, 1].
---@alias UIRgbColor { [1]: number, [2]: number, [3]: number }

--- A stroke dash pattern: `{ dashLength, gapLength, offset? }`.
---@alias UIDashPattern { [1]: number, [2]: number, [3]?: number }

--- A 2D point tuple `{ x, y }`.
---@alias UIPoint2D { [1]: number, [2]: number }

--- A row-major 3x3 rotation matrix (9 numbers).
---@alias UIRotationMatrix3x3 number[]

--- A ship-relative orthonormal basis used for sensor holograms and projections.
---@alias UISensorFrame { forward: SensorVec, right: SensorVec, up: SensorVec }

--- Sort state shared by StationFrame column headers and row sorters.
---@class (exact) UISortState
---@field key string
---@field asc boolean

--- Column header descriptor for `StationFrame.columns`: `{ width, label, align?, sortKey? }`.
---@alias UIStationColumnDef { [1]: number, [2]: string, [3]?: AlignHorizontal, [4]?: string }

--- Options for `StationFrame.panel`.
---@class (exact) UIStationPanelOpts
---@field fill? Color
---@field accent? boolean
---@field pad? number
---@field padY? number
---@field spacing? number

--- Options for `StationFrame.activeShip`.
---@class (exact) UIStationActiveShipOpts
---@field station? Entity
---@field selected? integer
---@field onPick? fun(itemId: integer)
---@field rows? integer

--- Options for `StationFrame.button`.
---@class (exact) UIStationButtonOpts
---@field plain? boolean the label holds a name: no link in it, which would take the click
---@field kind? "primary"|"outline"|"on"|"danger"
---@field width? number
---@field height? number
---@field size? number
---@field pad? number
---@field font? string
---@field enabled? boolean
---@field hold? boolean
---@field popupHold? boolean
---@field key? string
---@field keyHeld? number

--- Single metadata fact shown in the docked station header.
---@class (exact) UIStationHeaderFact
---@field label string
---@field value string
---@field color? Color

--- Arguments for the docked station header bar.
---@class (exact) UIStationHeaderArgs
---@field title? string
---@field facts? UIStationHeaderFact[]
---@field onSetHome? fun()
---@field isHome? boolean
---@field undockKey? string
---@field undockHeld? number
---@field onUndock? fun()

--- Single tab entry in the docked station tab strip.
---@class (exact) UIStationTabEntry
---@field id string
---@field label string
---@field divider? boolean

--- Action button shown on the right side of the docked station tab strip.
---@class (exact) UIStationTabAction
---@field label string
---@field enabled? boolean
---@field key? string
---@field callback? fun()

--- Arguments for the docked station tab strip.
---@class (exact) UIStationTabStripArgs
---@field tabs? UIStationTabEntry[]
---@field active? string
---@field onTab? fun(id: string)
---@field actions? UIStationTabAction[]

--- A row returned by `StockComponent:list()` / `PlayerCargo:list()`.
---@alias UIStockRow { item: ItemDefinition, units: integer }

return {}
