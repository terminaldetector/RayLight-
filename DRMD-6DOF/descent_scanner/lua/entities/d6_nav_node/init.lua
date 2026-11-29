include("shared.lua")

function ENT:KeyValue(key, value)
    if key == "surface_route" then self.D6SurfaceRoute = value
    elseif key == "surface_order" then self.D6SurfaceOrder = tonumber(value)
    elseif key == "surface_normal" then self.D6SurfaceNormal = Vector(value) end
end

function ENT:Initialize()
    self:SetModel("models/editor/axis_helper.mdl")
    self:SetSolid(SOLID_NONE)
    self:SetNoDraw(true)
    self:DrawShadow(false)

    local kvs = self:GetKeyValues()
    local radius = tonumber(kvs["radius"])   or 64
    local group  = kvs["patrol_group"]       or ""

    D6_NavRegisterNode(self:EntIndex(), self:GetPos(), radius, group)
    if self.D6SurfaceRoute and self.D6SurfaceRoute ~= "" then
        D6_NavMarkSurface(self:EntIndex(),self.D6SurfaceRoute,self.D6SurfaceOrder or 1,self.D6SurfaceNormal or vector_up)
    end
end

function ENT:OnRemove()
    D6_NavUnregisterNode(self:EntIndex())
end
