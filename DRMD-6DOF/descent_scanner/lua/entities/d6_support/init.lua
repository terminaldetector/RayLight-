AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

function ENT:Initialize()
    local definition = D6_Supports and D6_Supports.Definitions[self.D6_SupportKind]
    local model = definition and definition.model
    local hasStudioModel = model and util.IsValidModel(model)
    self:SetModel(hasStudioModel and model or "models/hunter/misc/sphere025x025.mdl")
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    self:SetCollisionBounds(Vector(-28,-28,-28),Vector(28,28,28))
    self:DrawShadow(hasStudioModel == true)
end

function ENT:Think()
    local pilot, slot = self:GetOwner(), self.D6_SupportSlot
    local escorts = D6_Supports
    local record = escorts.Players[pilot]
    if not record or record.entities[slot] ~= self or not escorts.CanUse(pilot) then
        self:Remove()
        return
    end
    local now = CurTime()
    local dt = math.Clamp(now - (self.D6_LastThink or now), 0, 0.05)
    self.D6_LastThink = now
    if not escorts.StepBody(pilot,slot,self,dt,now) then return end
    escorts.DecideBody(pilot,slot,self,now)
    self:NextThink(now)
    return true
end
