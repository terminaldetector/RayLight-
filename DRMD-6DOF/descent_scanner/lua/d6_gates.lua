D6_Gates = {width = 48, height = 58, lifetime = 75, cost = 18}
local G = D6_Gates
local pi = math.pi
G.Active = {}
for _, gate in ipairs(ents.FindByClass("d6_phase_gate")) do G.Active[gate] = true end
local function reach(extents, axis)
    return math.abs(axis.x)*extents.x + math.abs(axis.y)*extents.y + math.abs(axis.z)*extents.z
end

local function fits(gate, u, v, hull)
    local right, up = gate:GetRight(), gate:GetUp()
    for x = -1, 1, 2 do
        for y = -1, 1, 2 do
            for z = -1, 1, 2 do
                local corner = Vector(x*hull.x, y*hull.y, z*hull.z)
                if ((u + corner:Dot(right)) / G.width)^2 + ((v + corner:Dot(up)) / G.height)^2 > 1 then return false end
            end
        end
    end
    return true
end

function G.Intersection(from, to, origin, angles, clearance, padding)
    local normal = angles:Forward()
    local a = (from - origin):Dot(normal) - clearance
    local b = (to - origin):Dot(normal) - clearance
    if a <= 0 or b > 0 then return end
    local fraction = a / (a - b)
    local hit = LerpVector(fraction, from, to) - origin
    local u = hit:Dot(angles:Right())
    local v = hit:Dot(angles:Up())
    if padding >= G.width or padding >= G.height then return end
    if (u / (G.width - padding))^2 + (v / (G.height - padding))^2 > 1 then return end
    return fraction, u, v
end

function G.Rotate(direction, entry, exit)
    return exit:Forward() * -direction:Dot(entry:Forward())
        + exit:Right() * -direction:Dot(entry:Right())
        + exit:Up() * direction:Dot(entry:Up())
end

function G.MapPoint(pos, entry, exit)
    return exit:GetPos() + G.Rotate(pos - entry:GetPos(), entry:GetAngles(), exit:GetAngles())
end

function G.RotateAngles(angle, entryAngles, exitAngles)
    return G.Rotate(angle:Forward(), entryAngles, exitAngles):AngleEx(G.Rotate(angle:Up(), entryAngles, exitAngles))
end

function G.MapAngles(angle, entry, exit)
    return G.RotateAngles(angle, entry:GetAngles(), exit:GetAngles())
end

-- Walkers are upright even when the gate is tilted. A shot at eye level
-- should accept a standing player, whose hull centre is below the reticle.
-- Ease that offset toward the centre until the whole hull fits at both ends.
local function walkThrough(entry, exit, from, to, hull, clearance)
    local normal = entry:GetForward()
    local distance = (from - entry:GetPos()):Dot(normal)
    if normal.z > .98 and distance <= clearance and distance >= clearance - 5
        and (to-from):Dot(normal) < .001 then
        -- A player walking over a floor gate stays on the BSP plane.
        from = from + normal*(clearance - distance + .01)
    end
    local t, u, v = G.Intersection(from, to, entry:GetPos(), entry:GetAngles(),
        clearance, math.min(hull.x, hull.y))
    if not t then return end
    for step = 4, 0, -1 do
        local x, y = u * step/4, v * step/4
        if fits(entry,x,y,hull) and fits(exit,-x,y,hull) then return t, x, y end
    end
end

local function findCrossing(from, to, hull, maxFraction, ignored, skin, walking)
    local best, linked, uHit, vHit
    for entry in pairs(G.Active) do
        if not IsValid(entry) or entry == ignored or (CLIENT and entry:IsDormant()) then continue end
        local exit = entry:GetLinkedGate()
        if not IsValid(exit) or (CLIENT and exit:IsDormant()) then continue end
        local normal = entry:GetForward()
        local clearance = reach(hull, normal) + (skin or 3)
        local t, u, v
        if walking then
            t, u, v = walkThrough(entry, exit, from, to, hull, clearance)
        else
            t, u, v = G.Intersection(from, to, entry:GetPos(), entry:GetAngles(), clearance, 0)
            if t and (not fits(entry,u,v,hull) or not fits(exit,-u,v,hull)) then t = nil end
        end
        if t and t <= maxFraction then
            if t < maxFraction or (best and entry:EntIndex() < best:EntIndex()) or (not best and maxFraction == 1) then
                best, linked, uHit, vHit, maxFraction = entry, exit, u, v, t
            end
        end
    end
    return best, linked, uHit, vHit, maxFraction
end

local function exitPoint(exit, u, v, hull, skin)
    local normal = exit:GetForward()
    return exit:GetPos() + normal*(reach(hull,normal) + (skin or 7)) - exit:GetRight()*u + exit:GetUp()*v
end

local function blocked(point, hull, filter, mask)
    if not util.IsInWorld(point) then return true end
    local tr = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start=point,endpos=point,mins=-hull,maxs=hull,filter=filter,mask=mask})
    return tr.StartSolid or tr.AllSolid or tr.Hit
end

function G.FinishPlayerMove(ply, move, dt, velocity)
    if dt > 0 then
        local mins, maxs = D6_Spatial.PlayerHull(ply)
        local from = move:GetOrigin()
        local trace = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start=from, endpos=from+velocity*dt,
            mins=mins,maxs=maxs,filter=ply,mask=MASK_PLAYERSOLID})
        move:SetOrigin(trace.HitPos)
    end
    move:SetVelocity(velocity)
end

function G.MovePlayer(ply, move, cmd, dt, velocity, walking)
    if not next(G.Active) then return false end
    local command = cmd:CommandNumber()
    if SERVER and command > 0 and command == ply.D6_GateCommand then return false end
    local mins, maxs = D6_Spatial.PlayerHull(ply)
    local centerOffset, hull = (mins+maxs)*.5, (maxs-mins)*.5
    local from = move:GetOrigin() + centerOffset
    velocity = velocity or ply.D6Vel
    local to = from + velocity*dt
    local entry, exit, u, v, fraction = findCrossing(from, to, hull, 1, nil, nil, walking)
    if not entry then return false end
    local path = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start=from,endpos=LerpVector(fraction,from,to),
        mins=-hull,maxs=hull,filter=ply,mask=MASK_PLAYERSOLID})
    local dest = exitPoint(exit,u,v,hull)
    if path.Hit or path.StartSolid or blocked(dest,hull,ply,MASK_PLAYERSOLID) then return false end
    local old, new = entry:GetAngles(), exit:GetAngles()
    local aim = not walking and SERVER and ply.D6AngSynced or cmd:GetViewAngles()
    local angle = G.RotateAngles(aim, old, new)
    local fullVelocity = G.Rotate(velocity, old, new)
    if walking then
        -- Source's walking camera stays upright. Do not initialize the
        -- scanner's separate prediction / roll state on foot.
        angle = angle:Forward():Angle()
        angle.p = math.Clamp(math.NormalizeAngle(angle.p), -89, 89)
        ply:SetGroundEntity(NULL)
        cmd:SetViewAngles(angle)
        if SERVER then ply:SetEyeAngles(angle) end
    end
    move:SetOrigin(dest - centerOffset)
    if move.SetAngles then move:SetAngles(angle) end
    if SERVER then
        if not walking then
            D6_Mobility.Release(ply)
            if D6_Spatial and D6_Spatial.ReleaseSurface then D6_Spatial.ReleaseSurface(ply,false) end
            ply.D6Vel = fullVelocity
            ply.D6ThrustCur = G.Rotate(ply.D6ThrustCur or vector_origin, old, new)
            if ply.D6DashOn and ply.D6DashDir then ply.D6DashDir = G.Rotate(ply.D6DashDir,old,new) end
            cmd:SetViewAngles(angle)
            G.SetPlayerView(ply, angle, command)
        end
        ply.D6_GateCommand = command
        D6_Wep.MotionFX(from, dest, 2)
        exit:EmitSound("ambient/energy/weld2.wav", 65, 107)
    elseif not walking and command > 0 and IsFirstTimePredicted() and G.PlayerViewPredicted then
        -- Re-simulate position on replay. Only the first pass can change the local camera.
        G.PlayerViewPredicted(ply, command, angle, old, new)
    end
    return true, 1 - fraction, fullVelocity
end

local playerExits = setmetatable({}, {__mode="k"})
function G.HasPendingMove(ply) return playerExits[ply]~=nil end
function G.MoveFlightPlayer(ply, move, cmd, dt, velocity)
    local crossed, remaining, fullVelocity = G.MovePlayer(ply, move, cmd, dt, velocity)
    playerExits[ply] = crossed and {duration=dt*remaining, velocity=fullVelocity} or nil
    return crossed
end

hook.Add("SetupMove", "D6_GateWalk", function(ply, move, cmd)
    if not next(G.Active) or ply.D6On or ply:GetNWBool("D6On") or not ply:Alive()
        or ply:InVehicle() or ply:IsFrozen() or ply:GetMoveType() ~= MOVETYPE_WALK
        or not D6_Campaign.IsEnabled() then return end
    local dt = engine.TickInterval()
    local crossed, remaining, velocity = G.MovePlayer(ply, move, cmd, dt, move:GetVelocity(), true)
    if crossed then playerExits[ply] = {duration=dt*remaining, velocity=velocity} end
end)

hook.Add("Move", "D6_GateFlightExit", function(ply, move)
    local exit = playerExits[ply]
    if not exit then return end
    playerExits[ply] = nil
    G.FinishPlayerMove(ply, move, exit.duration, exit.velocity)
    return true
end)

if CLIENT then
    hook.Add("SetupMove", "D6_GatePredictFlight", function(ply, move, cmd)
        if ply ~= LocalPlayer() or not ply:GetNWBool("D6On") or not ply:Alive() or ply:InVehicle()
            or ply:GetMoveType() ~= MOVETYPE_WALK or D6_Spatial.OwnsMove(ply) then return end
        G.MoveFlightPlayer(ply, move, cmd, engine.TickInterval(), move:GetVelocity())
    end)
    include("d6_gate_view.lua")
    return
end
AddCSLuaFile("d6_gate_view.lua")
util.AddNetworkString("D6_GateView")

local pairsByOwner = {}
function G.RemovePair(ply)
    local gates = pairsByOwner[ply]
    if not gates then return end
    for _, gate in pairs(gates) do
        if IsValid(gate) then gate:Remove() end
    end
    pairsByOwner[ply] = nil
end
hook.Add("PlayerDeath", "D6_RemoveGates", G.RemovePair)
hook.Add("PlayerDisconnected", "D6_RemoveGates", G.RemovePair)
cvars.AddChangeCallback("d6_profile", function()
    for _, ply in ipairs(player.GetAll()) do G.RemovePair(ply) end
end, "D6_GateProfile")
cvars.AddChangeCallback("d6_campaign_enabled", function(_, _, value)
    if tonumber(value) == 0 and not D6_Session.IsArena() then
        for _, ply in ipairs(player.GetAll()) do G.RemovePair(ply) end
    end
end, "D6_GateCampaign")

concommand.Add("d6_portal", function(ply)
    if IsValid(ply) and ply:Alive() and ply:HasWeapon("weapon_d6_phasegate") then
        ply:SelectWeapon("weapon_d6_phasegate")
    end
end)

function G.FindSurface(ply)
    local origin = ply:GetShootPos()
    local direction = D6_Wep.ShootAng(ply):Forward()
    local trace = util.TraceLine({start = origin, endpos = origin + direction * 2600, filter = ply, mask = MASK_SOLID})
    if not trace.HitWorld or trace.HitSky then return end
    local normal = trace.HitNormal
    local angles = normal:Angle()
    if math.abs(normal.z) > .95 then
        local forward = D6_Wep.AimAng(ply):Forward()
        local tangent = forward - normal * forward:Dot(normal)
        if tangent:LengthSqr() > .001 then angles = normal:AngleEx(tangent:GetNormalized()) end
    end
    for i = 0, 11 do
        local phi = i*pi/6
        local rim = trace.HitPos + angles:Right() * (math.cos(phi)*G.width)
            + angles:Up() * (math.sin(phi)*G.height)
        local sample = util.TraceLine({
            start = rim + normal*5, endpos = rim - normal*5, mask = MASK_SOLID_BRUSHONLY,
        })
        if not sample.HitWorld or sample.HitSky or sample.StartSolid or sample.HitNormal:Dot(normal) < 0.97 then return end
    end
    local center = trace.HitPos + normal*22
    local free = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start=center, endpos=center, mins=Vector(-12,-12,-12),
        maxs=Vector(12,12,12), filter=ply, mask=MASK_PLAYERSOLID})
    if free.Hit or free.StartSolid then return end
    return trace.HitPos + normal*1.4, angles
end

function G.Place(ply, wep, index)
    local pos, ang = G.FindSurface(ply)
    if not pos then return false end

    local gates = pairsByOwner[ply] or {}
    local other = gates[3 - index]
    if IsValid(other) and other:GetPos():DistToSqr(pos) < (G.width * 2)^2 then return false end

    local gate = ents.Create("d6_phase_gate")
    if not IsValid(gate) then return false end
    -- Only scanners have a regenerating energy reservoir.
    if ply.D6On and not D6_Energy.TryConsume(ply, "weapons", G.cost) then gate:Remove(); return false end

    if IsValid(gates[index]) then gates[index]:Remove() end
    gate:SetPos(pos)
    gate:SetAngles(ang)
    gate:SetPolarity(index)
    gate:SetEndsAt(CurTime() + G.lifetime)
    gate:Spawn()
    gate:SetOwner(ply)
    wep:SetNWEntity("D6_PhaseGate" .. index, gate)
    gates[index] = gate
    pairsByOwner[ply] = gates
    if IsValid(other) then
        gate:SetLinkedGate(other)
        other:SetLinkedGate(gate)
    end

    D6_Wep.MarkShot(wep, D6_Wep.Muzzle(ply, {fwd = 24, rgt = 0, up = -4}, wep:GetClass()), 0.45)
    gate:EmitSound("ambient/energy/zap1.wav", 68, index == 1 and 104 or 88)
    return true
end

-- Map-owned gates share transfer and visibility with the player's phase weapon.
function G.CreateAuthoredPair(posA, angA, posB, angB)
    if posA:DistToSqr(posB) < (2*G.width)^2 then return end
    local first, second = ents.Create("d6_phase_gate"), ents.Create("d6_phase_gate")
    if not IsValid(first) or not IsValid(second) then
        if IsValid(first) then first:Remove() end
        if IsValid(second) then second:Remove() end
        return
    end
    for index, gate in ipairs({first, second}) do
        gate:SetPos(index == 1 and posA or posB)
        gate:SetAngles(index == 1 and angA or angB)
        gate:SetPolarity(index)
        gate:SetAuthored(true)
        gate:Spawn()
    end
    first:SetLinkedGate(second)
    second:SetLinkedGate(first)
    return first, second
end

function G.SetPlayerView(ply, angle, command)
    ply.D6AngSynced = angle
    ply:SetEyeAngles(angle)
    ply:SetAngles(angle)
    ply.D6_GateSequence = ((ply.D6_GateSequence or 0) + 1) % 65536
    ply.D6_GateViewPending = not ply:IsBot() or nil
    net.Start("D6_GateView")
    net.WriteAngle(angle)
    net.WriteUInt(ply.D6_GateSequence, 16)
    net.WriteUInt(command or 0, 32)
    net.Send(ply)
end

function G.MoveShot(ent, from, to, radius, velocity, maxFraction)
    if not next(G.Active) then return end
    local hull = Vector(radius,radius,radius)
    local entry, exit, u, v, fraction = findCrossing(from,to,hull,maxFraction)
    if not entry then return end
    local dest = exitPoint(exit,u,v,hull)
    if blocked(dest,hull,ent,MASK_SHOT) then return end
    return dest, G.Rotate(velocity,entry:GetAngles(),exit:GetAngles()), fraction
end

-- A portal reveals a target only if the line passes through its ellipse and
-- BOTH world segments are clear. Map the target back to find the aiming ray.
function G.VisibleAim(from, target, filter)
    local aim, shortest
    for entry in pairs(G.Active) do
        local exit = entry:GetLinkedGate()
        if not IsValid(exit) or (target-exit:GetPos()):Dot(exit:GetForward()) <= 0 then continue end
        local virtual = G.MapPoint(target,exit,entry)
        local t, u, v = G.Intersection(from,virtual,entry:GetPos(),entry:GetAngles(),0,0)
        if not t then continue end
        local hit = LerpVector(t,from,virtual)
        local beyond = exitPoint(exit,u,v,vector_origin,.25)
        local length = from:Distance(hit) + beyond:Distance(target)
        if shortest and length >= shortest then continue end
        if not util.TraceLine({start=from,endpos=hit,mask=MASK_SHOT,filter=filter}).Hit
            and not util.TraceLine({start=beyond,endpos=target,mask=MASK_SHOT,filter=filter}).Hit then
            aim, shortest = hit, length
        end
    end
    return aim, shortest
end

-- Preserve the energy and total range of a ray and keep its visible pieces
-- separate, so no beam connects two unrelated points of the map.
function G.TraceBeam(from, direction, range, filter, intercept)
    local segments = {}
    direction = direction:GetNormalized()
    for hop = 0, 4 do
        local to = from + direction*range
        local tr = D6_Wep.CombatTrace({start=from,endpos=to,filter=filter,mask=MASK_SHOT})
        local entry, exit, u, v, fraction
        if hop < 4 and not tr.StartSolid then entry, exit, u, v, fraction = findCrossing(from,to,vector_origin,tr.Fraction,nil,0) end
        local dest = entry and exitPoint(exit,u,v,vector_origin,.25)
        if dest and blocked(dest,vector_origin,filter,MASK_SHOT) then dest = nil end
        if intercept and not tr.StartSolid then
            local hit = intercept(from, to, dest and fraction or tr.Fraction)
            if hit then
                segments[#segments+1] = {from,hit.HitPos}
                return hit, direction, segments, range*(1-hit.Fraction)
            end
        end
        if not dest then
            segments[#segments+1] = {from,tr.HitPos}
            return tr, direction, segments, range*(1-tr.Fraction)
        end
        segments[#segments+1] = {from,LerpVector(fraction,from,to)}
        direction = G.Rotate(direction,entry:GetAngles(),exit:GetAngles())
        from, range = dest, range*(1-fraction)
    end
end

hook.Add("SetupPlayerVisibility","D6_GateExitPVS",function(ply, viewEntity)
    local observer = IsValid(viewEntity) and viewEntity:EyePos() or ply:EyePos()
    for entry in pairs(G.Active) do
        local exit = entry:GetLinkedGate()
        if not IsValid(exit) or entry:GetPos():DistToSqr(observer)>2400^2 or not entry:TestPVS(ply) then continue end
        if (observer-entry:GetPos()):Dot(entry:GetForward()) <= 0 then continue end
        AddOriginToPVS(exit:GetPos()+exit:GetForward()*24)
    end
end)

-- Only compact registered chassis have a transport envelope. The larger
-- elites and surface walkers require a clearance policy of their own.
local flightRadii = {mg=30,laser=30,interceptor=28,support=30,manhack_fast=24}
local function bodyRadius(ent)
    local r = (ent:OBBMaxs()-ent:OBBMins()):Length()*.5
    if ent:GetClass() == "prop_physics" then return r end
    if ent:GetClass() ~= "d6_combat_drone" or ent.D6_Dead then return end
    local radius = flightRadii[ent:GetNW2String("D6_ArtVariant","")]
    if radius then return math.max(r,radius) end
end

-- A directed edge costs the approach and the flight from the OTHER end.
-- Both segments must admit this hull. The pass waypoint is retired by the
-- same VPhysics transfer which moved the actor, never by distance alone.
function G.FlightRoute(actor, from, goal)
    if not next(G.Active) then return end
    local r = bodyRadius(actor)
    if not r or r >= G.width then return end
    local hull = Vector(r,r,r)
    local function clear(a,b)
        local tr = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start=a,endpos=b,mins=-hull,maxs=hull,filter=actor,mask=MASK_NPCSOLID})
        return not tr.Hit and not tr.StartSolid
    end
    local best = clear(from,goal) and from:Distance(goal) or math.huge
    local path
    for entry in pairs(G.Active) do
        local exit = entry:GetLinkedGate()
        if not IsValid(exit) or not fits(entry,0,0,hull) or not fits(exit,0,0,hull) then continue end
        local near = entry:GetPos()+entry:GetForward()*(reach(hull,entry:GetForward())+10)
        local far = exitPoint(exit,0,0,hull)
        local cost = from:Distance(near) + far:Distance(goal) + 16
        if cost < best and (from-near):Dot(entry:GetForward())>=0 and (goal-far):Dot(exit:GetForward())>=0
            and clear(from,near) and clear(far,goal) then
            best = cost
            path = {{pos=near+entry:GetForward()*45,radius=20},
                {pos=entry:GetPos()-entry:GetForward()*15,gate=entry,exit=exit},
                {pos=goal,radius=32}}
        end
    end
    return path
end

-- VPhysics integrates free props. Inspect the segment it actually travelled
-- on its last tick and transfer only small, unconstrained single bodies.
local observedProps = setmetatable({}, {__mode="k"})
hook.Add("Tick","D6_GateRigidBodies",function()
    if not next(G.Active) then return end
    local tick = engine.TickCount()
    for entry in pairs(G.Active) do
        if not IsValid(entry:GetLinkedGate()) then continue end
        for _, ent in ipairs(ents.FindInSphere(entry:GetPos(),256)) do
            local class = ent:GetClass()
            if (class ~= "prop_physics" and class ~= "d6_combat_drone") or ent:GetPhysicsObjectCount() ~= 1 then continue end
            local body = ent:GetPhysicsObject()
            if not IsValid(body) or not body:IsMotionEnabled() or body:IsAsleep() then continue end
            local state = observedProps[ent]
            if state and state.tick == tick then continue end
            local center = ent:WorldSpaceCenter()
            local current = {center=center,velocity=body:GetVelocity(),spin=body:GetAngleVelocity(),tick=tick}
            observedProps[ent] = current
            if not state or state.tick ~= tick-1 or ent:IsPlayerHolding() then continue end
            -- A rotation-independent enclosing box preserves clearance at both ends.
            local r = bodyRadius(ent)
            if not r or r >= G.width then continue end
            local hull = Vector(r,r,r)
            local gate, exit, u, v, frac = findCrossing(state.center,center,hull,1)
            if not gate or constraint.HasConstraints(ent) then continue end
            local dest = exitPoint(exit,u,v,hull)
            if blocked(dest,hull,ent,MASK_SOLID) then continue end
            local old, new = gate:GetAngles(), exit:GetAngles()
            local remainder = G.Rotate((center-state.center)*(1-frac),old,new)
            local sweep = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start=dest,endpos=dest+remainder,mins=-hull,maxs=hull,
                filter=ent,mask=MASK_SOLID})
            dest = sweep.HitPos
            local offset = G.Rotate(center-ent:GetPos(),old,new)
            local angle = G.MapAngles(ent:GetAngles(),gate,exit)
            -- Source stores the angular velocity of a rigid body in body-local
            -- space. Rotating the body conserves its local spin components.
            body:SetAngles(angle)
            body:SetPos(dest-offset)
            body:SetVelocity(G.Rotate(state.velocity,old,new))
            if class == "d6_combat_drone" then
                if D6_Attitude then D6_Attitude.OnPortal(ent,angle) end
                for _, key in ipairs({"D6_Vel","D6_DesiredVel","D6_ThrustCur"}) do
                    if ent[key] then ent[key] = G.Rotate(ent[key],old,new) end
                end
                if ent.D6_RouteGate == gate then
                    ent.D6_PathIdx = (ent.D6_PathIdx or 1)+1
                    ent.D6_RouteGate = nil
                end
                hook.Run("D6_DroneCrossedGate",ent)
            end
            body:AddAngleVelocity(state.spin-body:GetAngleVelocity())
            body:Wake()
            current.center = dest
        end
    end
end)
