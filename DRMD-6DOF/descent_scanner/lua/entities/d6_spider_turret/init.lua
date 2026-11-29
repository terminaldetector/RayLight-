AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
AddCSLuaFile("spider_effects.lua")
include("shared.lua")
include("spider_surface.lua")
include("spider_combat.lua")

function ENT:PlaySpiderAnimation(name, restart)
    local sequence = self:LookupSequence(name)
    if sequence < 0 then return 0 end
    local duration = self:SequenceDuration(sequence)
    if self.D6SpiderAnimation ~= name or restart then
        self:ResetSequence(sequence)
        self:SetPlaybackRate(1)
        self:SetCycle(0)
        self.D6SpiderAnimation = name
        self.D6SpiderAnimationUntil = CurTime() + duration
    end
    return duration
end

function ENT:UpdateSpiderAnimation(now)
    local current = self.D6SpiderAnimation
    local stillPlaying = now < (self.D6SpiderAnimationUntil or 0)
    if self:GetSpiderContactMode() == self.Falling then
        if current ~= "detach" or not stillPlaying then self:PlaySpiderAnimation("fall") end
        return
    end
    local corner = self.D6Transition
    if corner then
        local clip = corner.fraction < 0.16 and "transfer"
            or (corner.outside and "corner_outside" or "corner_inside")
        self:PlaySpiderAnimation(clip)
        return
    end
    if current == "recover" and stillPlaying then return end
    local combat = D6_SpiderCombat and D6_SpiderCombat.Animation and D6_SpiderCombat.Animation(self, now)
    local moving = self.D6Velocity and self.D6Velocity:LengthSqr() > 64
    if combat then
        self:PlaySpiderAnimation(combat)
    elseif moving then
        self:PlaySpiderAnimation("crawl")
    elseif current == "crawl" then
        self:PlaySpiderAnimation("halt")
    elseif current ~= "halt" or not stillPlaying then
        self:PlaySpiderAnimation("idle_attach")
    end
end

function ENT:Initialize()
    if self:GetSpiderForm() ~= 2 then self:SetSpiderForm(1) end
    local rig = self:GetSpiderRig()
    if not file.Exists(rig.model, "GAME") or not util.IsValidModel(rig.model) then
        ErrorNoHalt("[D6 Spider] compiled model missing: " .. rig.model .. "\n")
        self:Remove()
        return
    end
    self:SetModel(rig.model)
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_BBOX)
    local r = rig.radius
    self:SetCollisionBounds(Vector(-r, -r, -r), Vector(r, r, r))
    self:SetCollisionGroup(COLLISION_GROUP_NPC)
    self:CapabilitiesClear()
    self:SetNPCClass(CLASS_COMBINE)
    self:SetBloodColor(BLOOD_COLOR_MECH)
    self:SetMaxHealth(rig.health)
    self:SetHealth(rig.health)
    self:DrawShadow(true)
    if not self.D6Placement or not self:ApplySpiderPlacement(self.D6Placement) then
        self:Remove()
        return
    end
    self.D6Placement = nil
    self.D6LastThink = CurTime()
    self:PlaySpiderAnimation("idle_attach")
    if D6_SpiderCombat then D6_SpiderCombat.Initialize(self) end
end

function ENT:RunAI()
    return false
end

function ENT:Think()
    local now = CurTime()
    local dt = math.Clamp(now - (self.D6LastThink or now), 0, 0.05)
    self.D6LastThink = now
    if dt > 0 and not self.D6_Dead then
        if D6_SpiderCombat then D6_SpiderCombat.Think(self, now, dt) end
        if not IsValid(self) then return end
        self:StepSpiderMotion(now, dt)
        self:UpdateSpiderAnimation(now)
    end
    self:NextThink(now)
    return true
end

function ENT:OnTakeDamage(info)
    if D6_SpiderCombat and D6_SpiderCombat.OnTakeDamage then
        D6_SpiderCombat.OnTakeDamage(self, info)
    end
end

function ENT:OnRemove()
    if D6_SpiderCombat and D6_SpiderCombat.OnRemove then D6_SpiderCombat.OnRemove(self) end
end
