AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

function ENT:KeyValue(key, value)
    key = string.lower(key)
    if key == "target" then self.D6GravityTarget = value
    elseif key == "gravity_axes" then
        local axes = {}
        for value in string.gmatch(value, "%d+") do
            local axis = tonumber(value)
            if axis <= 7 then axes[#axes + 1] = axis end
        end
        if #axes > 0 then self.D6_GravityAxes = axes end
    elseif key == "onaxischange" then self:StoreOutput("OnAxisChange", value) end
end

function ENT:Initialize()
    self:SetModel("models/props_lab/reciever01b.mdl")
    self:SetMoveType(MOVETYPE_NONE)
    self:PhysicsInit(SOLID_VPHYSICS)
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_VPHYSICS)
    local body = self:GetPhysicsObject()
    if IsValid(body) then body:EnableMotion(false) end
    self:SetUseType(SIMPLE_USE)
    if self.D6GravityTarget then
        timer.Simple(0, function()
            if not IsValid(self) then return end
            for _, entity in ipairs(ents.FindByName(self.D6GravityTarget)) do
                if entity:GetClass() == "d6_spatial_volume" then self:SetControlVolume(entity); return end
            end
        end)
    end
end

function ENT:AdvanceGravity(activator)
    local volume = self:GetControlVolume()
    if not IsValid(volume) or CurTime() < (self.D6NextGravityChange or 0) then return false end
    local axes = self.D6_GravityAxes or {1, 2, 3, 4, 5, 6, 7, 0}
    local current = volume:GetFieldAxis()
    local nextIndex = 1
    for index, axis in ipairs(axes) do
        if current == axis then nextIndex = index % #axes + 1; break end
    end
    volume:SetFieldAxis(axes[nextIndex])
    self.D6NextGravityChange = CurTime() + 0.75
    self:EmitSound("buttons/button14.wav", 68, 108)
    self:TriggerOutput("OnAxisChange", activator, tostring(axes[nextIndex]))
    return true
end

function ENT:Use(activator)
    if IsValid(activator) and activator:IsPlayer() then self:AdvanceGravity(activator) end
end

function ENT:OnTakeDamage(info)
    local attacker = info:GetAttacker()
    if IsValid(attacker) and attacker:IsPlayer()
        and (info:IsBulletDamage() or info:IsDamageType(DMG_ENERGYBEAM) or info:IsDamageType(DMG_PLASMA)) then
        self:AdvanceGravity(attacker)
    end
end

function ENT:AcceptInput(name, activator)
    if string.lower(name) == "cycle" then return self:AdvanceGravity(activator) end
end
