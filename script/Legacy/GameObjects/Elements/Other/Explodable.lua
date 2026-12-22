local Entity = require('Legacy.GameObjects.Entity')

local function explode(self, source)
    if self:getOwner() then self:getOwner():removeAsset(self) end

    self:clearActions()
    self.explodable = false
    --Log.Debug("%s exploded! self.explodable = %s, hasExplo = %s, isExplo = %s",
    --self:getName(), self.explodable, self:hasExplodable(), self:isExplodable())
end

function Entity:addExplodable()
    assert(not self.explodable)
    self.explodable = true
    --Log.Debug("Explodable: %s: self.explodable = %s, self:hasExplodable() = %s",
    --self:getName(), self.explodable, self:hasExplodable())

    self:register(OldEvent.Destroyed, explode)
end

function Entity:hasExplodable()
    if self == nil or self.explodable == nil then
        return false
    else
        return true
    end
end

function Entity:isExplodable()
    if self == nil or self.explodable == nil then
        return false
    else
        return self.explodable
    end
end
