AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

function ENT:Initialize()
    self:SetModel("models/hunter/plates/plate025x025.mdl")
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    D6_Gates.Active[self] = true
end

function ENT:Think()
    if not self:GetAuthored() and (not IsValid(self:GetOwner()) or CurTime() >= self:GetEndsAt()) then
        self:Remove()
        return
    end
    self:NextThink(CurTime() + 0.25)
    return true
end

function ENT:OnRemove()
    D6_Gates.Active[self] = nil
    local other = self:GetLinkedGate()
    if IsValid(other) and other:GetLinkedGate() == self then
        other:SetLinkedGate(NULL)
        if self:GetAuthored() then other:Remove() end
    end
end
