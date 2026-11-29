include("shared.lua")

function ENT:Draw()
    -- D6_Art installs its variant renderer through RenderOverride.
    -- Keep a visible neutral model until the variant arrives over the network.
    local death = D6_ActorDestruction
    local progress = death and death.Progress(self)
    if progress then death.DrawModel(self, progress) else self:DrawModel() end
end
