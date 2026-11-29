ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Abaddon: панель гравитации"
ENT.Spawnable = false

function ENT:SetupDataTables()
    self:NetworkVar("Entity", 0, "ControlVolume")
end
