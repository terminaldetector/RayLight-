include("shared.lua")

local ring = {}
local ringSegments = 32
local floorOffset = Vector(0, 0, 2)
for index = 0, ringSegments do
    local angle = index * math.pi * 2 / ringSegments
    ring[index] = Vector(math.cos(angle), math.sin(angle), 0)
end

function ENT:Draw()
    local death = D6_ActorDestruction
    local progress = death and death.Progress(self)
    if progress then death.DrawModel(self, progress) else self:DrawModel() end
end

function ENT:Think()
    local active = self:GetHopperPhase() == self.HopperWindup or self:GetHopperPhase() == self.HopperJump
    if not active and not self.D6HopperExpandedRenderBounds then return end
    local mins, maxs = self:GetModelBounds()
    if active then
        -- Keep the floor marker visible when the camera aims past the boss.
        local plan = self:WorldToLocal(self:GetHopperLandingPoint())
        local range = self.HopperLandingRadius
        mins = Vector(math.min(mins.x, plan.x - range), math.min(mins.y, plan.y - range), math.min(mins.z, plan.z))
        maxs = Vector(math.max(maxs.x, plan.x + range), math.max(maxs.y, plan.y + range), math.max(maxs.z, plan.z + 4))
    end
    self:SetRenderBounds(mins, maxs)
    self.D6HopperExpandedRenderBounds = active
end

function ENT:DrawTranslucent()
    if self:GetHopperPhase() ~= self.HopperWindup and self:GetHopperPhase() ~= self.HopperJump then return end
    local center = self:GetHopperLandingPoint() + floorOffset
    local color = self:GetHopperPhase() == self.HopperWindup and Color(255, 176, 74, 200) or Color(255, 105, 54, 155)
    for index = 1, ringSegments do
        render.DrawLine(center + ring[index - 1] * self.HopperLandingRadius,
            center + ring[index] * self.HopperLandingRadius, color, true)
    end
end
