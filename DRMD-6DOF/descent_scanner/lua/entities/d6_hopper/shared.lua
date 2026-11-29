ENT.Type = "ai"
ENT.Base = "base_ai"
ENT.PrintName = "Hopper V1"
ENT.Category = "Half-Life: Abaddon"
ENT.Spawnable = false
ENT.AdminOnly = true
ENT.AutomaticFrameAdvance = true
ENT.RenderGroup = RENDERGROUP_BOTH

ENT.HopperModel = "models/drmd/hopper_v1.mdl"
ENT.HopperGround, ENT.HopperWindup, ENT.HopperJump, ENT.HopperDestroyed = 0, 1, 2, 3

-- Derived from the widest rigid poses and the 1090.75 SU jump-loop peak.
ENT.HopperClearance = Vector(680, 825, 1105)
ENT.HopperBodyMins = Vector(-340, -340, 315)
ENT.HopperBodyMaxs = Vector(340, 340, 1000)
ENT.HopperCoreMins = Vector(-278, -278, 385)
ENT.HopperCoreMaxs = Vector(278, 278, 905)
ENT.HopperLandingRadius = 880

function ENT:SetupDataTables()
    self:NetworkVar("Int", 0, "HopperPhase")
    self:NetworkVar("Float", 0, "HopperPhaseStart")
    self:NetworkVar("Float", 1, "HopperPhaseDuration")
    self:NetworkVar("Float", 2, "HopperIntegrity")
    self:NetworkVar("Vector", 0, "HopperLandingPoint")
end

function ENT:HopperBounds(yaw)
    local half = self.HopperClearance
    local angle = math.rad(yaw or self:GetAngles().y)
    local c, s = math.abs(math.cos(angle)), math.abs(math.sin(angle))
    local x, y = c * half.x + s * half.y, s * half.x + c * half.y
    return Vector(-x, -y, 0), Vector(x, y, half.z)
end

local function projectileMask(mask)
    return mask == MASK_SHOT_HULL or bit.band(mask, CONTENTS_HITBOX) ~= 0
end

function ENT:TestCollision(start, delta, isBox, extents, mask)
    if self:GetHopperPhase() == self.HopperDestroyed then return false end
    if not projectileMask(mask) then return true end
    if delta:LengthSqr() < 0.000001 then return false end

    -- Body collision stays solid for movement, but shot traces resolve the center.
    -- Use a yaw-independent box so symmetric hull padding is world aligned too.
    local padded = isBox and extents or vector_origin
    local hit, normal = util.IntersectRayWithOBB(start, delta, self:GetPos(), angle_zero,
        self.HopperCoreMins - padded, self.HopperCoreMaxs + padded)
    if not hit then return false end
    local fraction = (hit - start):Dot(delta) / delta:LengthSqr()
    if fraction < 0 or fraction >= 1 then return false end
    return {HitPos = hit, Normal = normal, Fraction = fraction}
end
