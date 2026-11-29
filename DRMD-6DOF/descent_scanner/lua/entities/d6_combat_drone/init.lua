AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

local wreckDuration = 0.92
local wreckGravity = Vector(0, 0, -670)

function ENT:Initialize()
    -- This is only the neutral mesh used by the procedural chassis renderer.
    -- The entity is NOT a CNPC_CScanner and has no inspection or flash attack.
    self:SetModel("models/combine_scanner.mdl")
    self:SetHullType(HULL_TINY)
    self:SetHullSizeNormal()
    self:PhysicsInitBox(Vector(-12, -12, -10), Vector(12, 12, 18))
    self:SetMoveType(MOVETYPE_VPHYSICS)
    self:SetSolid(SOLID_VPHYSICS)
    self:SetCollisionGroup(COLLISION_GROUP_NPC)
    self:CapabilitiesClear()
    self:CapabilitiesAdd(CAP_MOVE_FLY)
    self:SetNPCClass(CLASS_COMBINE)
    self:SetBloodColor(BLOOD_COLOR_MECH)
    self:SetMaxHealth(100)
    self:SetHealth(100)
    local physics = self:GetPhysicsObject()
    if IsValid(physics) then
        physics:SetMass(80)
        physics:EnableGravity(false)
        physics:Wake()
    end
    D6_Actors.Register(self)
end

-- The D6 role/legacy flight controller owns movement and attack decisions.
-- Returning false prevents CAI_BaseNPC::MaintainSchedule from competing with it.
function ENT:RunAI()
    return false
end

function ENT:BeginCombatDroneDestruction(now)
    local physics = self:GetPhysicsObject()
    local velocity = IsValid(physics) and physics:GetVelocity() or self:GetVelocity()
    local horizontal = Vector(velocity.x, velocity.y, 0)
    local forward = self:GetForward()
    local scale = math.Clamp(self:GetModelScale(), 1, 4)
    local radius = 8 * scale
    local angles = self:GetAngles()
    local direction = self:EntIndex() % 2 == 0 and 1 or -1
    self.D6DroneWreck = {
        started = now,
        last = now,
        velocity = horizontal:GetNormalized() * math.min(horizontal:Length(), 245)
            + forward * 48 + Vector(0, 0, math.Clamp(velocity.z, -100, 45)),
        hull = Vector(radius, radius, radius),
        angles = angles,
        tilted = Angle(angles.p + 42, angles.y + 46 * direction, angles.r - 123 * direction),
    }
    if IsValid(physics) then physics:EnableMotion(false) end
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    D6_ActorDestruction.Begin(self, now, wreckDuration)
    self:NextThink(now)
end

function ENT:Think()
    local wreck = self.D6DroneWreck
    if not wreck then return end
    local now = CurTime()
    if now >= self.D6DestructionEnds then self:Remove(); return end
    local dt = math.Clamp(now - wreck.last, 0, 0.05)
    wreck.last = now
    if not wreck.resting then
        local origin = self:GetPos()
        local result = util.TraceHull({start=origin, endpos=origin + wreck.velocity * dt + wreckGravity * (0.5 * dt * dt),
            mins=-wreck.hull, maxs=wreck.hull, mask=MASK_SOLID_BRUSHONLY, filter=self})
        if result.StartSolid or result.HitSky or not util.IsInWorld(result.HitPos) then
            wreck.resting = true
        else
            self:SetPos(result.HitPos)
            wreck.velocity = wreck.velocity + wreckGravity * dt
            if result.Hit then
                local normal = result.HitNormal
                wreck.resting = normal.z > 0.55
                wreck.velocity = (wreck.velocity - normal * math.min(0, wreck.velocity:Dot(normal))) * 0.44
                if not wreck.resting then self:SetPos(result.HitPos + normal * 0.3) end
            end
        end
    end
    self:SetAngles(LerpAngle(math.min((now - wreck.started) / 0.56, 1), wreck.angles, wreck.tilted))
    self:NextThink(now)
    return true
end

function ENT:OnTakeDamage(damage)
    if self.D6_Dead or self:IsMarkedForDeletion() then return 0 end
    local amount = damage:GetDamage()
    if amount <= 0 then return 0 end

    local health = math.max(0, self:Health() - math.max(1, math.floor(amount + 0.5)))
    self:SetHealth(health)
    -- Scripted AI owns health here. Keep the standard kill hook for mission
    -- encounters, pickups and workshop consumers. Mark dead before those hooks
    -- run because the destruction blast can overlap this chassis.
    if health == 0 then
        self.D6_Dead = true
        self:BeginCombatDroneDestruction(CurTime())
        hook.Run("OnNPCKilled", self, damage:GetAttacker(), damage:GetInflictor())
    end
    return amount
end

function ENT:OnRemove()
    self:StopSound("ambient/energy/zap_loop1.wav")
    if D6_Actors then D6_Actors.Unregister(self) end
end
