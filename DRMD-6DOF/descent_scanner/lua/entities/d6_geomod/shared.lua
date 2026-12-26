ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Abaddon GeoMod"
ENT.Spawnable = false
ENT.DisableDuplicator = true
ENT.PhysgunDisabled = true
ENT.RenderGroup = RENDERGROUP_BOTH

function ENT:SetupDataTables()
    self:NetworkVar("Vector", 0, "GeoSize")
    self:NetworkVar("Int", 0, "GeoFinish")
    self:NetworkVar("Int", 1, "GeoScars")
end

function ENT:CanTool() return false end
function ENT:CanProperty() return false end
function ENT:GravGunPickupAllowed() return false end
