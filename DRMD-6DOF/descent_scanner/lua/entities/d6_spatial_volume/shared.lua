ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Abaddon: область гравитации и сцепления"
ENT.Spawnable = false

function ENT:SetupDataTables()
    self:NetworkVar("Vector", 0, "FieldHalfExtents")
    self:NetworkVar("Int", 0, "FieldAxis")
    self:NetworkVar("Int", 1, "FieldPriority")
    self:NetworkVar("Float", 0, "FieldStrength")
    self:NetworkVar("Bool", 0, "AllowSurface")
end

function ENT:OnRemove()
    if D6_Spatial then D6_Spatial.Volumes[self] = nil end
end

-- The client must know the same volume as the server, even near its remote edges.
function ENT:UpdateTransmitState()
    return TRANSMIT_ALWAYS
end
