D6_SpiderCombat = D6_SpiderCombat or {}
local C = D6_SpiderCombat

local center = {socket = "muzzle", yaw = "turret_yaw", pitch = "turret_pitch"}
local left = {socket = "muzzle_l", yaw = "turret_l_yaw", pitch = "turret_l_pitch"}
local right = {socket = "muzzle_r", yaw = "turret_r_yaw", pitch = "turret_r_pitch"}
local profiles = {
    [1] = {mounts = {center}, range = 1120, approach = 460, yaw = 105, pitch = 75, slew = 280,
        charge = 0.27, shots = 2, interval = 0.14, cooldown = 0.94, speed = 1630,
        damage = 18, color = Color(90, 244, 99), sound = "ambient/energy/zap9.wav"},
    [2] = {mounts = {left, right}, range = 1780, approach = 960, yaw = 120, pitch = 72, slew = 200,
        charge = 0.42, shots = 4, interval = 0.13, cooldown = 1.32, speed = 2080,
        damage = 12, color = Color(70, 207, 255), sound = "weapons/ar2/fire1.wav"},
}
local chargePrefix = "D6_SpiderCharge_"
local bodyClass = "d6_spider_turret"

local function occupied(ent)
    local owner = ent:GetOwner()
    return IsValid(ent:GetSpiderPilot()) or (IsValid(owner) and owner:IsPlayer())
end

local function hostile(ent, target, pilot)
    if not IsValid(target) or target == ent or target == pilot or target == ent:GetOwner()
        or target:Health() <= 0 or target.D6_Dead then return false end
    if target:GetClass() == bodyClass then
        return occupied(target) ~= occupied(ent)
    end
    if target:IsPlayer() then
        return not occupied(ent) and target:Alive() and not target:IsFlagSet(FL_NOTARGET)
            and not IsValid(target:GetNW2Entity("D6_PilotedSpider")) and ent:Disposition(target) ~= D_LI
    end
    if IsValid(pilot) and D6_Supports then return D6_Supports.IsHostile(pilot, target) end
    if occupied(ent) or not target:IsNPC() then return false end
    local disposition = ent:Disposition(target)
    return disposition == D_HT or (disposition ~= D_LI and target:Disposition(ent) == D_HT)
end

function C.Muzzle(ent, name)
    local id = ent:LookupAttachment(name or "muzzle")
    if id and id > 0 then return ent:GetAttachment(id) end
end

local function stopCycle(ent, mount)
    if mount.fireAt then ent:SetNW2Float(chargePrefix .. mount.spec.socket, 0) end
    mount.fireAt, mount.remaining = nil, 0
end

local function refreshFaction(ent, state, now)
    local pilot, allied = ent:GetSpiderPilot(), occupied(ent)
    if state.pilot == pilot and state.allied == allied then return pilot end
    state.pilot, state.allied, state.nextSeek, state.fireUntil = pilot, allied, 0, 0
    for index, mount in ipairs(state.mounts) do
        stopCycle(ent, mount)
        mount.target = nil
        mount.ready = now + (index - 1) * 0.19
    end
    local disposition = allied and D_LI or D_HT
    ent:AddRelationship(allied and "player D_LI 99" or "player D_HT 99")
    for _, ply in ipairs(player.GetAll()) do ent:AddEntityRelationship(ply, disposition, 99) end
    return pilot
end

function C.Initialize(ent)
    local profile = profiles[ent:GetSpiderForm()] or profiles[1]
    local state = {profile = profile, mounts = {}}
    for _, spec in ipairs(profile.mounts) do
        state.mounts[#state.mounts + 1] = {
            spec = spec, yawBone = ent:LookupBone(spec.yaw), pitchBone = ent:LookupBone(spec.pitch),
            yaw = 0, pitch = 0, remaining = 0,
        }
    end
    ent.D6SpiderCombat = state
    if D6_Actors and not D6_Actors.IsCombat(ent) then D6_Actors.Register(ent) end
    refreshFaction(ent, state, CurTime())
end

function C.SetPilotInput(ent, pilot, worldPoint, wantsFire)
    if not IsValid(ent) or not IsValid(pilot) or pilot ~= ent:GetSpiderPilot() or not pilot:Alive()
        or not isvector(worldPoint) or not (worldPoint:LengthSqr() < math.huge) then return false end
    local state = ent.D6SpiderCombat
    if not state then return false end
    state.input = {pilot = pilot, point = worldPoint, fire = wantsFire == true, updated = CurTime()}
    return true
end

function C.ClearPilotInput(ent)
    local state = IsValid(ent) and ent.D6SpiderCombat
    if not state then return end
    state.input = nil
    for _, mount in ipairs(state.mounts) do stopCycle(ent, mount) end
end

local function clipDuration(ent, name)
    local sequence = ent:LookupSequence(name)
    return sequence >= 0 and ent:SequenceDuration(sequence) or 0
end

function C.Animation(ent, now)
    local state = ent.D6SpiderCombat
    if not state then return end
    if now < state.fireUntil then return "fire" end
    for _, mount in ipairs(state.mounts) do
        if mount.fireAt then return "aim" end
    end
end

function C.OnTakeDamage(ent, info)
    if ent.D6_Dead or ent:IsMarkedForDeletion() then return end
    local attacker = info:GetAttacker()
    if IsValid(attacker) then
        if attacker == ent or attacker == ent:GetOwner() then return end
        if attacker:IsPlayer() and occupied(ent) then return end
        if attacker:GetClass() == bodyClass and occupied(attacker) == occupied(ent) then return end
        if attacker:IsNPC() and not occupied(ent) and ent:Disposition(attacker) == D_LI then return end
    end
    local damage = info:GetDamage()
    if damage <= 0 then return end
    local health = math.max(0, ent:Health() - math.max(1, math.floor(damage + 0.5)))
    ent:SetHealth(health)
    if health == 0 then
        ent.D6_Dead = true
        C.ClearPilotInput(ent)
        local pilot = ent:GetSpiderPilot()
        if IsValid(pilot) and D6_SpiderMode then D6_SpiderMode.Exit(pilot, true) end
        ent:SetSpiderPilot(NULL)
        ent:SetSolid(SOLID_NONE)
        if ent.PlaySpiderAnimation then ent:PlaySpiderAnimation("destroy") end
        local delay = clipDuration(ent, "destroy")
        hook.Run("OnNPCKilled", ent, attacker, info:GetInflictor())
        if IsValid(ent) then
            timer.Simple(delay, function()
                if IsValid(ent) then ent:Remove() end
            end)
        end
    end
end

local function poseMount(ent, mount, profile, point, dt)
    if not mount.yawBone or not mount.pitchBone then return end
    local socket = C.Muzzle(ent, mount.spec.socket)
    if not socket then return end
    local muzzle = ent:WorldToLocal(socket.Pos)
    local ray = ent:WorldToLocal(point) - muzzle
    if ray:LengthSqr() < 1 then return end
    -- Correct against the actual attachment so the authored aim/recoil clips
    -- and a rolling wall-mounted chassis do not displace the weapon's aim.
    local desired = ray:Angle()
    local actual = (ent:WorldToLocal(socket.Pos + socket.Ang:Forward()) - muzzle):Angle()
    local yaw = mount.yaw + math.AngleDifference(desired.y, actual.y)
    local pitch = mount.pitch + math.AngleDifference(desired.p, actual.p)
    local step = profile.slew * dt
    local newYaw = math.ApproachAngle(mount.yaw, math.Clamp(yaw, -profile.yaw, profile.yaw), step)
    local newPitch = math.ApproachAngle(mount.pitch, math.Clamp(pitch, -profile.pitch, profile.pitch), step)
    if math.abs(newYaw - mount.yaw) > 0.05 then
        ent:ManipulateBoneAngles(mount.yawBone, Angle(0, newYaw, 0))
        mount.yaw = newYaw
    end
    if math.abs(newPitch - mount.pitch) > 0.05 then
        ent:ManipulateBoneAngles(mount.pitchBone, Angle(newPitch, 0, 0))
        mount.pitch = newPitch
    end
end

local function clearTrace(ent, from, to, target, radius)
    local extents = radius and Vector(radius, radius, radius)
    local trace = D6_Wep.CombatTrace({
        start = from, endpos = to, mask = MASK_SHOT, mins = extents and -extents, maxs = extents,
        filter = function(candidate) return candidate ~= ent and not candidate.D6_IsProjectile end,
    })
    return not trace.StartSolid and not trace.AllSolid and (not trace.Hit or trace.Entity == target)
end

local function chooseTargets(ent, state, now)
    if now < state.nextSeek then return end
    state.nextSeek = now + 0.15
    local candidates = {}
    for _, target in ipairs(ents.FindInSphere(ent:GetPos(), state.profile.range)) do
        if hostile(ent, target) then candidates[#candidates + 1] = target end
    end
    local used = {}
    local limit = state.profile.range ^ 2
    for _, mount in ipairs(state.mounts) do
        if (mount.fireAt or mount.remaining > 0) and hostile(ent, mount.target) then
            used[mount.target] = true
        end
    end
    for _, mount in ipairs(state.mounts) do
        if (mount.fireAt or mount.remaining > 0) and hostile(ent, mount.target) then continue end
        local socket = C.Muzzle(ent, mount.spec.socket)
        local origin = socket and socket.Pos or ent:GetPos()
        local best, score = nil, math.huge
        for _, target in ipairs(candidates) do
            local point = target:WorldSpaceCenter()
            local distance = origin:DistToSqr(point)
            local value = distance + (used[target] and limit or 0)
            if distance < limit and value < score and clearTrace(ent, origin, point, target) then
                best, score = target, value
            end
        end
        mount.target = best
        if best then used[best] = true end
    end
end

local function launch(ent, mount, profile, socket, direction, pilot, now)
    local color = profile.color
    local projectile = D6_Wep.FireProjectile({
        owner = ent, pos = socket.Pos, dir = direction, speed = profile.speed, inherit = 0,
        dmgClass = "energy", swept = true, physRadius = 3, life = 1.25, artScale = 0.72,
        color = color, projectileTint = true, muzzleFX = true,
        trails = {{col = color, sw = 8, life = 0.16}},
        onHit = function(round, target)
            if not IsValid(ent) or not hostile(ent, target, pilot) then return end
            local attacker = IsValid(pilot) and pilot or ent
            D6_Wep.DirectDamage(attacker, round, target, profile.damage, D6_Wep.DmgClass("energy").dmgType, direction * 300)
        end,
    })
    if not IsValid(projectile) then return false end
    projectile.D6_WeaponClass = bodyClass
    projectile.D6_SpiderMount = mount.spec.socket
    projectile.D6_SpiderPilot = IsValid(pilot) and pilot or nil
    projectile.D6_SpiderLaunchPos = socket.Pos
    projectile.D6_SpiderLaunchAt = now
    local state = ent.D6SpiderCombat
    if now >= state.fireUntil then state.fireUntil = now + clipDuration(ent, "fire") end
    if IsValid(pilot) and D6_Supports and D6_Supports.OnPrimaryShot then D6_Supports.OnPrimaryShot(pilot) end
    ent:EmitSound(profile.sound, 74, profile == profiles[1] and 117 or 103, 0.55)
    return true
end

local function stepMount(ent, mount, profile, point, target, requested, pilot, now)
    if not point or not requested then
        stopCycle(ent, mount)
        return
    end
    if now < mount.ready or (mount.fireAt and now < mount.fireAt) then return end
    local socket = C.Muzzle(ent, mount.spec.socket)
    local direction = socket and (point - socket.Pos):GetNormalized()
    if not socket or direction:Dot(socket.Ang:Forward()) < 0.985
        or not clearTrace(ent, ent:GetPos(), socket.Pos + direction * 5, nil, 3)
        or (target and (socket.Pos:DistToSqr(point) > profile.range ^ 2 or not clearTrace(ent, socket.Pos, point, target))) then
        -- The authored windup briefly sweeps the barrel. Keep tracking through
        -- the cue, and abort if alignment or clearance never settles.
        if not mount.fireAt or now >= mount.fireAt + 0.20 then stopCycle(ent, mount) end
        return
    end
    if not mount.fireAt and mount.remaining == 0 then
        mount.fireAt = now + profile.charge
        ent:SetNW2Float(chargePrefix .. mount.spec.socket, mount.fireAt)
        ent:EmitSound("buttons/button17.wav", 66, profile == profiles[1] and 118 or 91, 0.5)
        return
    end
    if mount.fireAt then
        ent:SetNW2Float(chargePrefix .. mount.spec.socket, 0)
        mount.fireAt, mount.remaining = nil, profile.shots
    end
    if launch(ent, mount, profile, socket, direction, pilot, now) then mount.remaining = mount.remaining - 1
    else mount.remaining = 0 end
    mount.ready = now + (mount.remaining > 0 and profile.interval or profile.cooldown)
end

function C.Think(ent, now, dt)
    local state = ent.D6SpiderCombat
    if not state or not D6_Wep or ent.D6_Dead or ent:Health() <= 0 then return end
    local pilot = refreshFaction(ent, state, now)
    local profile = state.profile
    local controlled = IsValid(pilot)
    local input = state.input
    local manual = controlled and pilot:Alive() and input and input.pilot == pilot and now - input.updated <= 0.20
    if not state.allied then
        chooseTargets(ent, state, now)
        local primary
        for _, mount in ipairs(state.mounts) do
            if hostile(ent, mount.target) then primary = mount.target; break end
        end
        local direction = IsValid(primary) and (primary:WorldSpaceCenter() - ent:GetPos()) or vector_origin
        if direction:LengthSqr() > 1 then ent:SetAimDirection(direction:GetNormalized()) end
        local advance = direction:LengthSqr() > profile.approach ^ 2
        ent:SetDesiredMotion(advance and direction:GetNormalized() or vector_origin, profile == profiles[1] and 0.9 or 0.55)
    end

    for _, mount in ipairs(state.mounts) do
        local target = not state.allied and hostile(ent, mount.target) and mount.target or nil
        mount.aimPoint = manual and input.point or (target and target:WorldSpaceCenter())
        mount.aimTarget = target
        if mount.aimPoint then poseMount(ent, mount, profile, mount.aimPoint, dt) end
        local requested = ent:GetSpiderGrounded() and ((manual and input.fire) or mount.aimTarget ~= nil)
        stepMount(ent, mount, profile, mount.aimPoint, mount.aimTarget, requested, pilot, now)
    end
end
