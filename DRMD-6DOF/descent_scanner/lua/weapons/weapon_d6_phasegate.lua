if SERVER then AddCSLuaFile() end

SWEP.Base = "weapon_base"
SWEP.PrintName = "Фазовая пушка"
SWEP.Instructions = "ЛКМ / ПКМ — поставить два портала на прочной поверхности. R — закрыть пару."
SWEP.Category = "Half-Life: Abaddon / Оружие"
SWEP.ScriptedEntityType = "d6_weapon"
SWEP.Spawnable = true
SWEP.AdminOnly = false
SWEP.Slot = 4
SWEP.SlotPos = 14
SWEP.ViewModel = "models/weapons/v_physics.mdl"
SWEP.WorldModel = "models/weapons/w_physics.mdl"
SWEP.HoldType = "physgun"
SWEP.DrawAmmo = false
SWEP.DrawCrosshair = false
SWEP.Primary = {ClipSize = -1, DefaultClip = -1, Automatic = false, Ammo = "none"}
SWEP.Secondary = {ClipSize = -1, DefaultClip = -1, Automatic = false, Ammo = "none"}

function SWEP:Initialize() self:SetHoldType(self.HoldType) end

local function openGate(wep, polarity)
    local owner = wep:GetOwner()
    if not IsValid(owner) or not owner:Alive() or owner:InVehicle() then return end
    if not (owner.D6On and D6_Session.IsArena()) and not D6_Campaign.IsEnabled() then return end
    if not D6_Gates.Place(owner, wep, polarity) then
        wep:SetNextPrimaryFire(CurTime() + 0.23)
        wep:SetNextSecondaryFire(CurTime() + 0.23)
        owner:EmitSound("buttons/button10.wav", 62, 98)
        return
    end
    local ready = CurTime() + 0.48
    wep:SetNextPrimaryFire(ready)
    wep:SetNextSecondaryFire(ready)
end

function SWEP:PrimaryAttack()
    if SERVER then openGate(self, 1) end
end

function SWEP:SecondaryAttack()
    if SERVER then openGate(self, 2) end
end

function SWEP:Reload()
    local owner = self:GetOwner()
    if SERVER and IsValid(owner) and owner:KeyPressed(IN_RELOAD) then
        D6_Gates.RemovePair(owner)
    end
end

if CLIENT then
    local colors = {Color(95, 226, 214), Color(255, 166, 94)}
    function SWEP:DrawHUD()
        local owner = self:GetOwner()
        if not IsValid(owner) or owner:GetNWBool("D6On") then return end
        local x, y = ScrW()/2, ScrH()/2
        surface.SetDrawColor(255, 255, 255, 230)
        surface.DrawRect(x-1, y-1, 3, 3)
        for i, color in ipairs(colors) do
            local placed = IsValid(self:GetNWEntity("D6_PhaseGate" .. i))
            local side = i == 1 and -1 or 1
            surface.SetDrawColor(color.r, color.g, color.b, placed and 255 or 100)
            for step = -8, 8 do
                local a = step * math.pi/24
                surface.DrawRect(x + side*math.cos(a)*13, y + math.sin(a)*16, placed and 3 or 1, 2)
            end
        end
    end
end

function SWEP:DrawWorldModel()
    if D6_Art then D6_Art.DrawWorldWeapon(self) else self:DrawModel() end
end
