# Notes for working in this repo

- Distances: one game unit is 10 km, not a metre. Write distances with
  `script/Shared/Units.lua` (`Units.km(...)`, `Units.m(...)`), never as bare
  numbers. See CONTRIBUTING.md, "Units".
- Engine 64-bit integers (seeds, entity ids) are LuaJIT cdata (`uint64`): no
  `math.floor`/`math.sin` on them without `tonumber`.
- Checks before pushing: `python3 tools/ci/lua_check.py --mode all`,
  `python3 tools/ci/config_check.py`, `python3 tools/ci/resource_check.py`,
  `luajit tools/code-check.lua`, `luajit tools/ci/test_save_file.lua`,
  `luajit tools/data-check.lua`, and after a save layout change
  `python3 tools/ci/save_schema.py --update` with a `SaveGame.SCHEMA` bump.
