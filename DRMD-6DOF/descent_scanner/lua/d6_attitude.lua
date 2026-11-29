if not SERVER then return end

D6_Attitude = {}
local A = D6_Attitude
local up = Vector(0, 0, 1)
local fallback = Vector(0, 1, 0)
local rad = math.rad
local pi = math.pi

local function tangent(vector, normal)
    return vector - normal * vector:Dot(normal)
end

local function perpendicular(normal, preferred)
    local direction = tangent(preferred, normal)
    if direction:LengthSqr() < 0.00001 then
        direction = tangent(math.abs(normal.z) < 0.8 and up or fallback, normal)
    end
    return direction:GetNormalized()
end

local function rotate(vector, axis, angle)
    local sine, cosine = math.sin(angle), math.cos(angle)
    return vector*cosine + axis:Cross(vector)*sine + axis*(axis:Dot(vector)*(1-cosine))
end

local function shortestArc(forward, top, desired)
    local dot = math.Clamp(forward:Dot(desired), -1, 1)
    if dot > 0.999999 then return nil, 0 end
    local axis = forward:Cross(desired)
    if axis:LengthSqr() < 0.0000001 then axis = top else axis:Normalize() end
    return axis, math.acos(dot)
end

-- Carry the existing up axis through the pole. At an exact reversal keep
-- that up axis fixed and turn forward and sideways together.
function A.AimFrame(direction, previousAngle)
    local previous = previousAngle or angle_zero
    if direction:LengthSqr() < 0.00001 then return previous end
    local forward, top, desired = previous:Forward(), previous:Up(), direction:GetNormalized()
    local axis, distance = shortestArc(forward, top, desired)
    if axis then top = rotate(top, axis, distance) end
    return desired:AngleEx(perpendicular(desired,top))
end

local function turn(forward, top, desired, rate, response, dt)
    local axis, distance = shortestArc(forward, top, desired)
    if not axis then return forward, top end
    local step = math.min(distance*(1-math.exp(-response*dt)), rad(rate)*dt)
    return rotate(forward, axis, step):GetNormalized(), rotate(top, axis, step):GetNormalized(), axis, step
end

local function signedAngle(from, to, axis)
    return math.atan2(axis:Dot(from:Cross(to)), from:Dot(to))
end

local function smoother(t)
    t = math.Clamp(t, 0, 1)
    return t*t*(3-2*t)
end

local timings = {barrel=0.82, split_s=1.06, immelmann=1.15, banked_dodge=0.36}

local function pitchFor(kind, fraction)
    if kind == "split_s" then return -pi * smoother((fraction-.28)/.72) end
    if kind == "immelmann" then return pi * smoother(fraction/.74) end
    return 0
end

local function motion(maneuver, fraction, desired)
    local kind = maneuver.kind
    if kind == "banked_dodge" then return desired end
    if kind == "barrel" then
        local phase = fraction * 2*pi
        local envelope = math.sin(fraction*pi)^2
        local side = maneuver.right * (math.cos(phase)*maneuver.sign)
        local lift = maneuver.travelUp * math.sin(phase)
        return desired + (side+lift)*(maneuver.speed*.56*envelope)
    end
    local direction = rotate(maneuver.travel, maneuver.right, pitchFor(kind,fraction))
    return direction * maneuver.speed
end

local function blocked(npc, radius, from, to)
    local bound = Vector(radius,radius,radius)
    local trace = util.TraceHull({start=from,endpos=to,mins=-bound,maxs=bound,mask=MASK_NPCSOLID,
        filter=function(ent) return ent~=npc and not ent.D6_IsProjectile end})
    return trace.Hit or trace.StartSolid or trace.AllSolid
end

local function unavailable(npc, now)
    local burst = npc.D6_BossBurst
    return (npc.D6_BraceUntil or 0) > now or (burst and burst.expires > now) or IsValid(npc.D6_RouteGate)
end

function A.Cancel(npc)
    npc.D6_Maneuver = nil
end

function A.StartManeuver(npc, kind, now, hint)
    if not timings[kind] or npc.D6_Maneuver or unavailable(npc,now) then return false end
    if kind ~= "banked_dodge" and npc.D6_Maneuvers and not npc.D6_Maneuvers[kind] then return false end
    local physics = npc:GetPhysicsObject()
    if not IsValid(physics) then return false end
    local actual = physics:GetVelocity()
    local speed = actual:Length()
    if kind ~= "banked_dodge" and speed < 100 then return false end
    local angle = npc:GetAngles()
    local forward, top = angle:Forward(), angle:Up()
    local travel = speed > 10 and actual/speed or forward
    local travelFrame = A.AimFrame(travel, angle)
    local travelUp, side = travelFrame:Up(), travelFrame:Right()
    local sign = npc:EntIndex()%2 == 0 and 1 or -1
    if hint and math.abs(hint:Dot(side)) > 20 then sign = hint:Dot(side) > 0 and 1 or -1 end
    -- A roll can expose any side of the hull; enclose the current world bounds.
    local lo, hi = D6_Swarm.Bounds(npc, 12)
    local radius = Vector(math.max(-lo.x,hi.x),math.max(-lo.y,hi.y),math.max(-lo.z,hi.z)):Length()
    local maneuver = {kind=kind, began=now, duration=timings[kind], sign=sign,
        forward=forward, top=top, travel=travel, travelUp=travelUp,
        right=side, speed=math.Clamp(speed,130,820), radius=radius}
    if kind ~= "banked_dodge" then
        local position = npc:WorldSpaceCenter()
        local baseline = kind == "barrel" and (hint or actual) or actual
        for sample=1, 6 do
            local nextPosition = position + motion(maneuver,(sample-.5)/6,baseline)*(maneuver.duration/6)
            if blocked(npc,radius,position,nextPosition) then return false end
            position = nextPosition
        end
    end
    npc.D6_Maneuver = maneuver
    npc.D6_LastManeuver = kind
    return true
end

local function activeManeuver(npc, now)
    local maneuver = npc.D6_Maneuver
    if not maneuver then return end
    if unavailable(npc,now) or now >= maneuver.began+maneuver.duration then
        A.Cancel(npc)
        return
    end
    return maneuver, math.Clamp((now-maneuver.began)/maneuver.duration, 0, 1)
end

function A.ManeuverVelocity(npc, desired, now)
    local maneuver, fraction = activeManeuver(npc,now)
    if not maneuver or not desired or maneuver.kind == "banked_dodge" then return desired end
    local velocity = motion(maneuver,fraction,desired)
    local center = npc:WorldSpaceCenter()
    if blocked(npc,maneuver.radius,center,center+velocity*0.12) then
        A.Cancel(npc)
        return desired
    end
    return velocity
end

local function stuntFrame(maneuver, fraction)
    local forward, top, roll = maneuver.forward, maneuver.top, 0
    if maneuver.kind == "barrel" then
        roll = 2*pi*smoother(fraction)
    elseif maneuver.kind == "split_s" then
        roll = pi*smoother(fraction/.28)
    end
    top = rotate(top, forward, roll*maneuver.sign)
    local pitch = pitchFor(maneuver.kind, fraction)
    forward, top = rotate(forward,maneuver.right,pitch), rotate(top,maneuver.right,pitch)
    if maneuver.kind == "immelmann" then
        top = rotate(top,forward,pi*smoother((fraction-.74)/.26)*maneuver.sign)
    end
    return forward, top
end

local function desiredForward(npc, actual, desired, point, aimWeight, previous)
    local motion = desired and LerpVector(.48,actual,desired) or actual
    local travel = motion:LengthSqr() > 42^2 and motion:GetNormalized()
    local target = point and (point-npc:WorldSpaceCenter()):GetNormalized()
    if target and target:LengthSqr() < .001 then target = nil end
    if travel and target then
        local blend = travel*(1-aimWeight)+target*aimWeight
        return blend:LengthSqr() > .04 and blend:GetNormalized() or (aimWeight >= .5 and target or travel)
    end
    return target or travel or previous
end

local function bankTarget(npc, profile, actual, desired, forward, reference, maneuver, fraction, dt)
    local right = forward:Cross(reference):GetNormalized()
    local previous = npc.D6_AttitudeVelocity or actual
    local realTurn = (actual-previous):Dot(right)/math.max(dt, .004)
    local anticipation = desired and (desired-actual):Dot(right)*2.4 or 0
    local bank = math.Clamp((realTurn*.025 + anticipation*.1)*(profile.bankGain or 1),
        -(profile.bankMax or 50),profile.bankMax or 50)
    if maneuver then bank = bank + maneuver.sign*56*math.sin(pi*fraction) end
    return bank
end

function A.Step(npc, physics, dt, profile, desired, aimPoint, aimWeight)
    if dt <= 0 then return end
    local attitude = npc:GetAngles()
    local forward, top = attitude:Forward(), attitude:Up()
    local actual = physics:GetVelocity()
    local now = CurTime()
    local maneuver, fraction = activeManeuver(npc,now)
    if maneuver and maneuver.kind ~= "banked_dodge" then
        forward, top = stuntFrame(maneuver,fraction)
        npc.D6_AttitudeReference=top
    else
        local target = desiredForward(npc,actual,desired,aimPoint,aimWeight or .45,forward)
        local inertia = math.Clamp(profile.angInertia or .88, .35, .995)
        local response = 1.3 + (profile.angPower or 220)/36*math.sqrt((1-inertia)/.12)
        local rate = profile.angMax or 400
        local carried = perpendicular(forward,npc.D6_AttitudeReference or top)
        local turnAxis, turnAngle
        forward, top, turnAxis, turnAngle = turn(forward,top,target,rate,response,dt)
        if turnAxis then carried=rotate(carried,turnAxis,turnAngle) end
        local pole = math.abs(forward:Dot(up))
        local level = math.Clamp((.95-pole)/.18,0,1)
        local levelAngle = signedAngle(carried,perpendicular(forward,up),forward)
        local reference = rotate(carried,forward,levelAngle*(1-math.exp(-dt*3*level)))
        npc.D6_AttitudeReference=reference
        local bank = bankTarget(npc,profile,actual,desired,forward,reference,maneuver,fraction,dt)
        local wanted = rotate(reference,forward,rad(bank))
        local misalignment = signedAngle(top,wanted,forward)
        local authority = profile.rollMul or 1
        local correction = math.Clamp(misalignment*(1-math.exp(-dt*response*authority)),
            -rad(rate)*dt*authority,rad(rate)*dt*authority)
        top=rotate(top,forward,correction)
    end
    npc.D6_AttitudeVelocity=actual
    local angle=forward:AngleEx(perpendicular(forward,top))
    npc.D6_BodyAng=angle
    npc:SetAngles(angle)
    physics:AddAngleVelocity(-physics:GetAngleVelocity()*math.Clamp((profile.angSpinSup or .2)*dt*60,0,1))
end

function A.OnPortal(npc, angle)
    A.Cancel(npc)
    npc.D6_AttitudeVelocity=nil
    npc.D6_AttitudeReference=angle:Up()
    npc.D6_ClassicAimFrame=nil
    npc.D6_BodyAng=angle
end
