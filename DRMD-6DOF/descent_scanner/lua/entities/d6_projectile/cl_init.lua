include("shared.lua")

function ENT:Initialize()
    self:SetRenderBounds(Vector(-190, -190, -190), Vector(190, 190, 190))
end

function ENT:DrawTranslucent()
    if not D6_Art or not D6_Art.DrawProjectile(self) then self:DrawModel() end
end
