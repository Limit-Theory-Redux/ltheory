local Entity = require('Legacy.GameObjects.Entity')
local SocketType = require('Legacy.GameObjects.Entities.Ship.SocketType')
local Material = require('Legacy.GameObjects.Material')
-- The mesh generators this file uses.
local Gen = {
    ShipBasic = require("Shared.Generation.Meshes.ShipBasic"),
    ShipCapital = require("Shared.Generation.Meshes.ShipCapital"),
    ShipFighter = require("Shared.Generation.Meshes.ShipFighter"),
}


local mesh
local material
local rng = RNG.FromTime()

local Thruster = Subclass("Thruster", Entity, function(self, parentShip)
    if not mesh then
        local parentHullSize = parentShip:getHull()
        if parentHullSize == Enums.ShipHulls.Solo then
            mesh = Gen.ShipFighter.EngineSingle(rng)
        elseif parentHullSize == Enums.ShipHulls.VeryLarge then
            mesh = Gen.ShipBasic.EngineSingle(rng, parentHullSize)
        else
            mesh = Gen.ShipCapital.EngineSingle(rng)
        end
        mesh:computeNormals()
        mesh:computeAO(0.1)
    end

    if not material then
        material = Material.Create(
            'material/metal',
            Cache.Texture('metal/02_d_gray'),
            Cache.Texture('metal/02_n'),
            Cache.Texture('metal/02_s'))
    end

    self:addRigidBody(true, mesh)
    self:addVisibleMesh(mesh, material)

    self.parentShip = parentShip
    self.activation = 0
    self.activationT = 0
    self.boost = 0
    self.boostT = 0

    --Log.Debug("Register: Thruster type = %s, handler = %s", OldEvent.Update, self.update)
    self:register(OldEvent.Update, self.update)
end)

function Thruster:getSocketType()
    return SocketType.Thruster
end

function Thruster:update(state)
    local t = 1.0 - exp(-4.0 * state.dt)
    self.activation = Math.Lerp(self.activation, self.activationT, t)
    self.boost = Math.Lerp(self.boost, self.boostT, t)

    -- Add local lighting based on ship's thruster activation
    if GameState.render.thrusterLights and self.parentShip:hasLight() then
        self.parentShip:setLight((0.2 + (1.9 * self.boost)) * abs(self.activation) * 2,
            (0.8 + (0.3 * self.boost)) * abs(self.activation) * 2,
            (3.0 - (2.4 * self.boost)) * abs(self.activation) * 2)
    end
end

return Thruster
