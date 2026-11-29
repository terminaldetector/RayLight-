AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

local trace = CreateConVar("d6_hopper_trace", "0", FCVAR_NONE, "Log Hopper phase, landing plan and projectile launch")
local tactics = CreateConVar("d6_hopper_tactics", "1", FCVAR_ARCHIVE, "Lead visible targets with ground rounds and plan alternate supported landing sites", 0, 1)
local health = 1800
local windupTime = 0.32
local fireInterval = 1.28
local targetRange = 5400
local jumpRange = 1850
local projectileSpeed = 1050
local landHeight = 260
local landDamage = 85
local floorGap = 2
local standTolerance = 24
local up = Vector(0, 0, 1)
local feet = {Vector(506, 646, 0), Vector(506, -646, 0), Vector(-506, 646, 0), Vector(-506, -646, 0)}
local phases = {[0] = "ground", [1] = "windup", [2] = "jump", [3] = "destroyed"}

local function positionText(pos)
    return string.format("%.1f %.1f %.1f", pos.x, pos.y, pos.z)
end

function ENT:HopperLog(message)
    if trace:GetBool() then
        print(string.format("[D6 Hopper %d @ %.2f] %s", self:EntIndex(), CurTime(), message))
    end
end

function ENT:SetCombatPhase(phase, now, duration)
    self:SetHopperPhase(phase)
    self:SetHopperPhaseStart(now)
    self:SetHopperPhaseDuration(duration or 0)
    self:HopperLog(string.format("phase=%s duration=%.2f", phases[phase], duration or 0))
end

function ENT:PlayHopperClip(name, now, duration, nextClip)
    self.D6HopperClip = name
    self.D6HopperClipNext = nextClip
    self.D6HopperClipUntil = nextClip and now + duration or nil
    local sequence = self:LookupSequence(name)
    if sequence < 0 then
        self.D6HopperMissingClips = self.D6HopperMissingClips or {}
        if not self.D6HopperMissingClips[name] then
            self.D6HopperMissingClips[name] = true
            ErrorNoHalt("[D6 Hopper] missing animation sequence '" .. name .. "'\n")
        end
        return
    end
    self:ResetSequence(sequence)
    self:SetCycle(0)
    self:SetPlaybackRate(duration and math.Clamp(self:SequenceDuration(sequence) / duration, 0.1, 4) or 1)
end

function ENT:AdvanceHopperClip(now)
    if not self.D6HopperClipUntil or now < self.D6HopperClipUntil then return end
    local nextClip = self.D6HopperClipNext
    if nextClip == "recover" then
        self:PlayHopperClip(nextClip, now, 0.24, "ground_idle")
    else
        self:PlayHopperClip(nextClip, now)
    end
end

local function withinWorld(origin, mins, maxs)
    return util.IsInWorld(origin) and util.IsInWorld(origin + maxs) and
        util.IsInWorld(origin + Vector(mins.x, mins.y, maxs.z))
end

function ENT:TraceHopperSpace(from, to, yaw)
    local mins, maxs = self:HopperBounds(yaw)
    if not withinWorld(to, mins, maxs) then return false end
    local result = util.TraceHull({
        start = from, endpos = to, mins = mins, maxs = maxs, mask = MASK_NPCSOLID,
        filter = function(ent)
            -- Pilots evade the impact area rather than stopping the moving hull.
            return ent ~= self and not ent:IsPlayer() and not ent.D6_IsProjectile
        end,
    })
    return not (result.Hit or result.StartSolid or result.AllSolid)
end

local function groundTrace(point, filter, rise, drop)
    local result = util.TraceLine({
        start = point + up * rise, endpos = point - up * drop,
        mask = MASK_NPCSOLID_BRUSHONLY, filter = filter,
    })
    if result.Hit and not result.StartSolid and not result.HitSky and result.HitNormal.z >= 0.85 then
        return result.HitPos
    end
end

-- Also called by the spawn factory before Spawn(), using its proposed yaw.
function ENT:FindGroundAt(point, yaw)
    yaw = yaw or self:GetAngles().y
    local floor = groundTrace(point, self, 96, 2340)
    if not floor then return end
    local placement = floor + up * floorGap
    if not self:TraceHopperSpace(placement, placement, yaw) then return end
    local angles = Angle(0, yaw, 0)
    for _, offset in ipairs(feet) do
        local foot = placement + angles:Forward() * offset.x + angles:Right() * offset.y
        local support = groundTrace(foot, self, 44, standTolerance + floorGap)
        if not support or math.abs(support.z - floor.z) > standTolerance then return end
    end
    return placement
end

function ENT:Initialize()
    if not file.Exists(self.HopperModel, "GAME") or not util.IsValidModel(self.HopperModel) then
        ErrorNoHalt("[D6 Hopper] compiled model missing: " .. self.HopperModel .. "\n")
        self:Remove()
        return
    end
    self:SetAngles(Angle(0, self:GetAngles().y, 0))
    local ground = self:FindGroundAt(self:GetPos())
    if not ground then
        self:HopperLog("spawn rejected: no supported footprint")
        self:Remove()
        return
    end

    self:SetPos(ground)
    self:SetModel(self.HopperModel)
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_OBB)
    self:SetCollisionBounds(self.HopperBodyMins, self.HopperBodyMaxs)
    self:EnableCustomCollisions()
    self:SetCollisionGroup(COLLISION_GROUP_NPC)
    self:CapabilitiesClear()
    self:SetNPCClass(CLASS_COMBINE)
    self:SetBloodColor(BLOOD_COLOR_MECH)
    self:SetMaxHealth(health)
    self:SetHealth(health)
    self:SetHopperIntegrity(1)

    local now = CurTime()
    self.D6HopperNextScan = now
    self.D6HopperNextJump = now + 1.18
    self.D6HopperNextFire = now + 0.52
    self.D6HopperCycle = 0
    self.D6HopperShots = 0
    self:SetCombatPhase(self.HopperGround, now)
    self:PlayHopperClip("ground_idle", now)
end

function ENT:RunAI()
    return false
end

function ENT:ObservePilot(now)
    if now < self.D6HopperNextScan then return end
    self.D6HopperNextScan = now + 0.10
    local origin = self:LocalToWorld(Vector(0, 0, 645))
    local best,bestPilot,point
    local distance=targetRange^2
    for _, ply in ipairs(player.GetAll()) do
        local body=D6_EnemyAI.PlayerBody(ply)
        if D6_EnemyAI.CanAttack(self,body) then
            local spot=body:WorldSpaceCenter()
            local range = origin:DistToSqr(spot)
            if range<distance and D6_EnemyAI.Clear(self,origin,spot,body) then
                best,bestPilot,point,distance=body,ply,spot,range
            end
        end
    end
    if best then
        self.D6HopperObservation={pilot=bestPilot,target=best,point=point,
            velocity=best.D6Velocity or best:GetVelocity(),time=now}
    end
end

function ENT:FaceHopperPoint(point)
    local direction = point - self:GetPos()
    if direction.x * direction.x + direction.y * direction.y < 1 then return true end
    local yaw = direction:Angle().y
    local grounded = self:FindGroundAt(self:GetPos(), yaw)
    if not grounded or grounded:DistToSqr(self:GetPos()) > 9 then return false end
    self:SetAngles(Angle(0, yaw, 0))
    return true
end

local function arcPoint(plan, progress)
    return LerpVector(progress, plan.from, plan.to) + up * (4 * plan.height * progress * (1 - progress))
end

local function clearArc(boss, plan)
    local previous = plan.from
    for index = 1, 16 do
        local nextPoint = arcPoint(plan, index / 16)
        if not boss:TraceHopperSpace(previous, nextPoint, plan.yaw) then return false end
        previous = nextPoint
    end
    return true
end

function ENT:BuildHopperPlan(observation)
    local from = self:GetPos()
    local yaw = self:GetAngles().y
    local serial = self.D6HopperCycle + self:EntIndex() * 13
    local offset = Vector(util.SharedRandom("d6_hopper_leap_x", -145, 145, serial),
        util.SharedRandom("d6_hopper_leap_y", -145, 145, serial), 0)
    local delta = observation.point + offset - from
    local tactical = tactics:GetBool()
    -- Only observations supplied by the sight controller can influence this
    -- decision. The plan, including its direction, is locked for the whole leap.
    if tactical and observation.velocity then
        local travel = Vector(observation.velocity.x, observation.velocity.y, 0)
        delta = delta + travel:GetNormalized() * math.min(travel:Length() * .32, 235)
    end
    delta.z = 0
    if delta:LengthSqr() > jumpRange * jumpRange then delta = delta:GetNormalized() * jumpRange end
    local options = {delta}
    if tactical and delta:LengthSqr() > 400^2 then
        local side = Vector(-delta.y, delta.x, 0) * (self.D6HopperCycle % 2 == 0 and .32 or -.32)
        options[#options+1] = delta*.87 + side
        options[#options+1] = delta*.87 - side
    end
    options[#options+1], options[#options+2] = delta*.72, delta*.42
    for _, displacement in ipairs(options) do
        local to = self:FindGroundAt(from + displacement, yaw)
        if to and math.abs(to.z - from.z) <= 120 then
            local distance = (to - from):Length()
            -- Granada fixes the landing point at takeoff. The 3D clearance
            -- above that path is tuned for Source rather than read from sprite pixels.
            local baseApex = 490 + math.min(145, distance * 0.075)
            local plan = {from = from, to = to, yaw = yaw, height = baseApex * 1.12,
                duration = math.Clamp(1.03 + distance / 6600, 1.03, 1.32)}
            if clearArc(self, plan) then return plan end
            plan.height = baseApex
            if clearArc(self, plan) then return plan end
        end
    end
end

function ENT:TryWindup(now, observation)
    self:FaceHopperPoint(observation.point)
    local plan = self:BuildHopperPlan(observation)
    if not plan then
        self.D6HopperNextJump = now + 0.52
        return false
    end
    self.D6HopperCycle = self.D6HopperCycle + 1
    self.D6HopperPlan = plan
    local interval = util.SharedRandom("d6_hopper_interval", 2.79, 3.09, self.D6HopperCycle + self:EntIndex() * 13)
    self.D6HopperNextJump = now + interval
    self:SetHopperLandingPoint(plan.to)
    self:SetCombatPhase(self.HopperWindup, now, windupTime)
    self:PlayHopperClip("windup", now, windupTime)
    self:EmitSound("ambient/machines/thumper_startup1.wav", 87, 106, 0.55)
    self:HopperLog(string.format("cycle=%d from=(%s) landing=(%s) apex=%.1f flight=%.2f",
        self.D6HopperCycle, positionText(plan.from), positionText(plan.to), plan.height, plan.duration))
    if trace:GetBool() then debugoverlay.Line(plan.from, plan.to, windupTime + plan.duration, Color(235, 116, 48), true) end
    return true
end

function ENT:TryGroundFire(now, observation)
    local target=observation.target
    if not D6_EnemyAI.CanAttack(self,target) then return false end
    if not self:FaceHopperPoint(observation.point) then return false end
    local attachment = self:LookupAttachment("muzzle")
    local socket = attachment > 0 and self:GetAttachment(attachment)
    if not socket then
        if not self.D6HopperMissingMuzzle then
            self.D6HopperMissingMuzzle = true
            ErrorNoHalt("[D6 Hopper] compiled model has no muzzle attachment\n")
        end
        return false
    end
    local delta = observation.point - socket.Pos
    if delta:LengthSqr() < 64 or delta:Dot(self:GetForward()) <= 0 then return false end

    if not D6_EnemyAI.CanSee(self,target,socket.Pos)
        or not D6_EnemyAI.Clear(self,socket.Pos,observation.point,target,6) then return false end
    if tactics:GetBool() and observation.velocity then
        local velocity = observation.velocity
        local lead = velocity * math.min(delta:Length() / projectileSpeed, 0.42)
        if lead:LengthSqr() > 245^2 then lead = lead:GetNormalized() * 245 end
        local projected = observation.point + lead
        local predicted = projected - socket.Pos
        -- Use the original sighted line when the projected 3D lane is closed.
        if lead:LengthSqr() >= 1 and predicted:Dot(self:GetForward()) > 8
            and util.IsInWorld(projected) and D6_EnemyAI.Clear(self, socket.Pos, projected, target, 6) then
            delta = predicted
        end
    end
    local direction = delta:GetNormalized()
    local clearance = Vector(12, 12, 12)
    local muzzle = util.TraceHull({
        start = self:LocalToWorld(Vector(0, 0, 645)), endpos = socket.Pos + direction * 16,
        mins = -clearance, maxs = clearance, mask = MASK_SOLID, filter = self,
    })
    if muzzle.Hit or muzzle.StartSolid or muzzle.AllSolid then return false end

    local round = ents.Create("d6_hopper_round")
    if not IsValid(round) then return false end
    round:SetOwner(self)
    round:SetPos(socket.Pos)
    round:Spawn()
    if not IsValid(round) then return false end
    if not round.Launch then
        round:Remove()
        return false
    end
    if not round:Launch(direction * projectileSpeed) then
        if IsValid(round) then round:Remove() end
        return false
    end

    self:PlayHopperClip("ground_fire", now, 0.24, "ground_idle")
    self.D6HopperShots = self.D6HopperShots + 1
    if D6_Wep and D6_Wep.MuzzleFX then D6_Wep.MuzzleFX(socket.Pos, direction, "hopper_core") end
    self:HopperLog(string.format("launch=%d position=(%s)", self.D6HopperShots, positionText(socket.Pos)))
    return true
end

function ENT:ApplyHopperLanding(position)
    local hitCount = 0
    for _, ply in ipairs(player.GetAll()) do
        local body=D6_EnemyAI.PlayerBody(ply)
        if D6_EnemyAI.CanAttack(self,body) then
            local center=body:WorldSpaceCenter()
            local offset = center - position
            if offset.z >= -24 and offset.z <= landHeight and
                offset.x * offset.x + offset.y * offset.y <= self.HopperLandingRadius ^ 2 then
                if D6_EnemyAI.Clear(self,position+up*100,center,body) and D6_Wep and D6_Wep.DirectDamage then
                    D6_Wep.DirectDamage(self,self,body,landDamage,DMG_CRUSH,(offset+up*100):GetNormalized()*2800)
                    hitCount = hitCount + 1
                end
            end
        end
    end
    self:HopperLog("landing damage targets=" .. hitCount)
end

function ENT:HopperLand(now, placement, damaging)
    self:SetPos(placement)
    -- Clear the committed plan first: damage callbacks cannot cause a second impact.
    self.D6HopperPlan = nil
    self.D6HopperAbortAt = nil
    self:SetHopperLandingPoint(vector_origin)
    self:SetCombatPhase(self.HopperGround, now)
    self:PlayHopperClip("land", now, 0.26, "recover")
    self.D6HopperNextFire = math.max(self.D6HopperNextFire, now + 0.50)
    self:EmitSound("npc/dog/dog_footstep4.wav", 100, 78, 0.7)
    if damaging then self:ApplyHopperLanding(placement) end
end

function ENT:StepHopperAbort(now)
    local plan = self.D6HopperPlan
    local from = self:GetPos()
    local target = self:FindGroundAt(from, plan.yaw)
    if target and target.z <= from.z + 3 and self:TraceHopperSpace(from, target, plan.yaw) then
        if from:DistToSqr(target) <= 12 * 12 then
            self:HopperLand(now, target, false)
        else
            -- Controlled vertical withdrawal at the last safe XY; no retargeting.
            local distance = math.min(from.z - target.z, 1250 * engine.TickInterval())
            self:SetPos(from - up * distance)
        end
    elseif now >= self.D6HopperAbortAt then
        self:HopperLog("flight aborted: no safe landing below the last clear position")
        self:Remove()
    end
end

function ENT:StepHopperJump(now)
    local plan = self.D6HopperPlan
    if self.D6HopperAbortAt then
        self:StepHopperAbort(now)
        return
    end
    local progress = math.Clamp((now - plan.started) / plan.duration, 0, 1)
    local spot = arcPoint(plan, progress)
    if not self:TraceHopperSpace(self:GetPos(), spot, plan.yaw) then
        self.D6HopperAbortAt = now + 1.20
        self:HopperLog("flight interrupted by occupied space")
        return
    end
    if progress < 1 then
        self:SetPos(spot)
        return
    end
    local supported = self:FindGroundAt(plan.to, plan.yaw)
    if not supported or supported:DistToSqr(plan.to) > 9 then
        self.D6HopperAbortAt = now + 1.20
        self:HopperLog("flight interrupted by lost landing support")
        return
    end
    self:HopperLand(now, supported, true)
end

function ENT:Think()
    local now = CurTime()
    local phase = self:GetHopperPhase()
    self:AdvanceHopperClip(now)
    if phase == self.HopperDestroyed then
        if now >= self:GetHopperPhaseStart() + self:GetHopperPhaseDuration() then
            self:Remove()
            return
        end
    elseif phase == self.HopperWindup then
        if now >= self:GetHopperPhaseStart() + self:GetHopperPhaseDuration() then
            local plan = self.D6HopperPlan
            plan.started = now
            self:SetCombatPhase(self.HopperJump, now, plan.duration)
            self:PlayHopperClip("takeoff", now, 0.18, "jump_loop")
        end
    elseif phase == self.HopperJump then
        self:StepHopperJump(now)
    else
        self:ObservePilot(now)
        local observation = self.D6HopperObservation
        if observation and D6_EnemyAI.CanAttack(self,observation.target) and now - observation.time <= 0.60
            and self.D6HopperClip == "ground_idle" then
            local windup = now >= self.D6HopperNextJump and self:TryWindup(now, observation)
            if not windup and now >= self.D6HopperNextFire then
                local fired = self:TryGroundFire(now, observation)
                self.D6HopperNextFire = now + (fired and fireInterval or 0.35)
            end
        end
    end
    if not IsValid(self) or self:IsMarkedForDeletion() then return end
    self:NextThink(now + (phase == self.HopperJump and 0 or 0.02))
    return true
end

function ENT:OnTakeDamage(damage)
    if self.D6_Dead or self:IsMarkedForDeletion() or self:GetHopperPhase() ~= self.HopperGround then return 0 end
    local amount = damage:GetDamage()
    if amount <= 0 then return 0 end

    -- Trace damage has an explicit contact. The D6 direct/splash helpers may
    -- leave it at zero after they have arbitrated their own shot or blast.
    local contact = damage:GetDamagePosition()
    if contact ~= vector_origin and damage:IsDamageType(DMG_BULLET) then
        local localPoint = contact - self:GetPos()
        local lo, hi = self.HopperCoreMins, self.HopperCoreMaxs
        local slack = 18
        if localPoint.x < lo.x - slack or localPoint.x > hi.x + slack or
            localPoint.y < lo.y - slack or localPoint.y > hi.y + slack or
            localPoint.z < lo.z - slack or localPoint.z > hi.z + slack then return 0 end
    end

    local remaining = math.max(0, self:Health() - math.max(1, math.floor(amount + 0.5)))
    self:SetHealth(remaining)
    self:SetHopperIntegrity(remaining / self:GetMaxHealth())
    local now = CurTime()
    if remaining == 0 then
        self.D6_Dead = true
        self.D6HopperPlan, self.D6HopperObservation = nil, nil
        self:SetSolid(SOLID_NONE)
        local sequence = self:LookupSequence("destroy")
        local duration = sequence >= 0 and self:SequenceDuration(sequence) or 0
        duration = duration > 0 and duration or 0.75
        self:SetCombatPhase(self.HopperDestroyed, now, duration)
        self:PlayHopperClip("destroy", now)
        D6_ActorDestruction.Begin(self, now, duration)
        hook.Run("OnNPCKilled", self, damage:GetAttacker(), damage:GetInflictor())
    elseif self.D6HopperClip == "ground_idle" then
        self:PlayHopperClip("hit", now, 0.18, "ground_idle")
    end
    return amount
end
