-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Directory
---@field Open fun(path: string): Directory?
---@field Change fun(cwd: string): boolean
---@field Create fun(path: string): boolean
---@field GetCurrent fun(): string?
---@field GetPrefPath fun(org: string, app: string): string?
---@field Remove fun(path: string): boolean
Directory = {}

---@param path string
---@return Directory?
function Directory.Open(path) end

---@return string?
function Directory:getNext() end

---@param cwd string
---@return boolean
function Directory.Change(cwd) end

---@param path string
---@return boolean
function Directory.Create(path) end

---@return string?
function Directory.GetCurrent() end

---@param org string
---@param app string
---@return string?
function Directory.GetPrefPath(org, app) end

---@param path string
---@return boolean
function Directory.Remove(path) end
