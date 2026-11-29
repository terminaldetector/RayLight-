D6_Spatial = D6_Spatial or {Volumes = {}, FieldBodies = {}}
local S = D6_Spatial
local EPSILON = 0.001
local WORLD_UP, WORLD_FORWARD = Vector(0, 0, 1), Vector(1, 0, 0)
local WORLD_GRAVITY = Vector(0, 0, -600)

S.Axes = {
    Vector(0, 0, -1), Vector(0, 0, 1), Vector(1, 0, 0), Vector(-1, 0, 0),
    Vector(0, 1, 0), Vector(0, -1, 0), Vector()
}
S.AxisLabels = {[0]="OFF", "-Z", "+Z", "+X", "-X", "+Y", "-Y", "0 G"}

function S.Tangent(direction, normal)
    return direction - normal * direction:Dot(normal)
end

function S.ForwardOnPlane(direction, normal)
    local projected = S.Tangent(direction, normal)
    if projected:LengthSqr() < EPSILON then
        projected = S.Tangent(math.abs(normal.z) < 0.8 and WORLD_UP or WORLD_FORWARD, normal)
    end
    return projected:GetNormalized()
end

local function rotateBetweenPlanes(direction, oldNormal, newNormal)
    local axis, cosine = oldNormal:Cross(newNormal), oldNormal:Dot(newNormal)
    if cosine < -0.999 then
        axis = S.ForwardOnPlane(WORLD_FORWARD, oldNormal)
        return axis * (2 * direction:Dot(axis)) - direction
    end
    return direction + axis:Cross(direction) + axis:Cross(axis:Cross(direction)) / (1 + cosine)
end

function S.Transport(direction, oldNormal, newNormal)
    return S.ForwardOnPlane(rotateBetweenPlanes(direction, oldNormal, newNormal), newNormal)
end

function S.TransportView(angle, oldNormal, newNormal)
    local forward = rotateBetweenPlanes(angle:Forward(), oldNormal, newNormal)
    local up = rotateBetweenPlanes(angle:Up(), oldNormal, newNormal)
    return forward:AngleEx(up)
end

function S.Clearance(normal, half)
    return math.abs(normal.x) * half.x + math.abs(normal.y) * half.y + math.abs(normal.z) * half.z
end

local function volumeAt(position, filter)
    local best, priority, id
    for volume in pairs(S.Volumes) do
        if IsValid(volume) and filter(volume) then
            local point, half = volume:WorldToLocal(position), volume:GetFieldHalfExtents()
            if math.abs(point.x) <= half.x and math.abs(point.y) <= half.y and math.abs(point.z) <= half.z then
                local rank, index = volume:GetFieldPriority(), volume:EntIndex()
                if not best or rank > priority or (rank == priority and index < id) then
                    best, priority, id = volume, rank, index
                end
            end
        end
    end
    return best
end

local function hasField(volume) return volume:GetFieldAxis() > 0 end
local function hasSurface(volume) return volume:GetAllowSurface() end

function S.SurfaceAt(position)
    return volumeAt(position, hasSurface)
end

function S.GravityAt(position)
    local volume = volumeAt(position, hasField)
    if not volume then return WORLD_GRAVITY end
    local axis = S.Axes[volume:GetFieldAxis()]
    if not axis then return WORLD_GRAVITY end
    -- Directions are defined in the volume's local frame.
    local angle = volume:GetAngles()
    local direction = angle:Forward()*axis.x - angle:Right()*axis.y + angle:Up()*axis.z
    return direction * volume:GetFieldStrength(), volume
end

function S.SurfaceActive(ply)
    return ply:GetNW2Bool("D6_SurfaceActive") and ply:GetNWBool("D6On")
end

function S.OwnsMove(ply)
    return S.SurfaceActive(ply) or ply.D6SurfaceStep ~= nil
end

function S.SurfaceNormal(ply)
    if not S.SurfaceActive(ply) then
        if CLIENT then
            ply.D6SurfacePredictedNormal = nil
            ply.D6SurfacePrediction = nil
        end
        return
    end
    return CLIENT and ply.D6SurfacePredictedNormal or ply:GetNW2Vector("D6_SurfaceNormal", WORLD_UP)
end

function S.PlayerHull(ply)
    local mins, maxs = ply:GetHull()
    if ply:Crouching() then mins, maxs = ply:GetHullDuck() end
    -- Source's player shadow scales with the model. GetHull returns nominal bounds.
    local scale = ply:GetModelScale()
    return mins * scale, maxs * scale
end

function S.SetScannerHull(ply, enabled)
    local original = ply.D6SpatialOriginalHull
    if enabled then
        if original then return end
        local mins, maxs = ply:GetHull()
        local duckMins, duckMaxs = ply:GetHullDuck()
        ply.D6SpatialOriginalHull = {mins=mins, maxs=maxs, duckMins=duckMins, duckMaxs=duckMaxs,
            view=ply:GetViewOffset(), duckView=ply:GetViewOffsetDucked()}
        local compactMins, compactMaxs, view = Vector(-14, -14, 0), Vector(14, 14, 30), Vector(0, 0, 18)
        ply:SetHull(compactMins, compactMaxs)
        ply:SetHullDuck(compactMins, compactMaxs)
        ply:SetViewOffset(view)
        ply:SetViewOffsetDucked(view)
    elseif original then
        ply:SetHull(original.mins, original.maxs)
        ply:SetHullDuck(original.duckMins, original.duckMaxs)
        ply:SetViewOffset(original.view)
        ply:SetViewOffsetDucked(original.duckView)
        ply.D6SpatialOriginalHull = nil
    end
end

local function hull(ply)
    local mins, maxs = S.PlayerHull(ply)
    return {mins = mins, maxs = maxs, offset = (maxs + mins) * 0.5, half = (maxs - mins) * 0.5}
end

local function sweep(ply, bounds, first, last)
    return util.TraceHull({start=first-bounds.offset, endpos=last-bounds.offset, filter=ply,
        mins=bounds.mins, maxs=bounds.maxs, mask=MASK_PLAYERSOLID})
end

local function worldSurface(trace)
    return trace.HitWorld and not trace.HitSky and not trace.StartSolid and not trace.AllSolid
end

local function contact(ply, point, normal, range)
    local trace = util.TraceLine({start=point, endpos=point-normal*range, filter=ply, mask=MASK_SOLID_BRUSHONLY})
    if worldSurface(trace) and trace.HitNormal:Dot(normal) >= 0.92 then return trace.HitPos end
end

local function clear(trace)
    return not trace.Hit and not trace.StartSolid and not trace.AllSolid
end

local function bodyOnPlane(ply, point, normal, clearance, margin)
    local anchor = contact(ply, point, normal, clearance + margin)
    if anchor then return anchor + normal * clearance end
end

local function settlePlane(ply, bounds, point, normal, clearance, margin)
    local goal = bodyOnPlane(ply, point, normal, clearance, margin)
    if not goal then return end
    -- Preserve an already checked clearance across trim on the adjacent faces.
    -- Pulling toward the nominal plane between movement and the player shadow
    -- creates a normal-axis sawtooth along shallow trim.
    if (point - goal):Dot(normal) >= 0 and clear(sweep(ply, bounds, point, point)) then return point end
    if clear(sweep(ply, bounds, point, goal)) then return goal end
end

-- Move the existing axis-aligned scanner hull with the same trace solver on both realms.
-- Contact normal is authoritative on the server; prediction never performs portal effects.
local function surfaceStep(ply, bounds, center, normal, velocity, dt)
    local clearance = S.Clearance(normal, bounds.half) + 2
    local start = settlePlane(ply, bounds, center, normal, clearance, 14)
    if not start then return end
    local desired = start + velocity * dt
    local trace = sweep(ply, bounds, start, desired)
    if clear(trace) then
        local goal = settlePlane(ply, bounds, desired, normal, clearance, 14)
        if goal and clear(sweep(ply, bounds, start, goal)) and S.SurfaceAt(goal) then return goal, normal end
        -- An exposed edge without another confirmed standable face releases adhesion.
        return
    end
    local nextNormal = trace.HitNormal
    local direction = velocity:GetNormalized()
    local concave = worldSurface(trace) and math.abs(normal:Dot(nextNormal)) < 0.62 and direction:Dot(nextNormal) < -0.63
    if concave then
        local pivot = trace.HitPos + bounds.offset + nextNormal * 2.2
        local newClearance = S.Clearance(nextNormal, bounds.half) + 2
        local nextPosition = settlePlane(ply, bounds, pivot, nextNormal, newClearance, 14)
        if nextPosition and S.SurfaceAt(nextPosition) and clear(sweep(ply, bounds, start, nextPosition)) then
            return nextPosition, nextNormal, S.Transport(direction, normal, nextNormal)*velocity:Length()
        end
    end
    local slide = S.Tangent(velocity, nextNormal)
    local tangent = S.Tangent(slide, normal)
    local goal = start + tangent * dt
    if bodyOnPlane(ply, goal, normal, clearance, 14) and S.SurfaceAt(goal)
        and clear(sweep(ply, bounds, start, goal)) then return goal, normal, tangent end
    return start, normal, vector_origin
end

function S.ReleaseSurface(ply, push)
    if not IsValid(ply) then return end
    if CLIENT then
        ply.D6SurfacePredictedNormal = nil
        ply.D6SurfacePrediction = nil
        return
    end
    if not ply:GetNW2Bool("D6_SurfaceActive") then return end
    local normal = ply:GetNW2Vector("D6_SurfaceNormal", WORLD_UP)
    ply:SetNW2Bool("D6_SurfaceActive", false)
    if push then ply.D6Vel = (ply.D6Vel or vector_origin) + normal * 145 end
end

local surfaceSpeed = 335

if SERVER then
    function S.ToggleSurface(ply)
        if not IsValid(ply) or not ply.D6On or not ply:Alive() or ply:InVehicle() or ply:GetMoveType() ~= MOVETYPE_WALK then return end
        if S.SurfaceActive(ply) then S.ReleaseSurface(ply, true); return true end
        if ply.D6DashOn then return end
        local bounds = hull(ply)
        local center = ply:GetPos() + bounds.offset
        if not S.SurfaceAt(center) then return end
        local angles = D6_Wep.AimAng(ply)
        local trace = util.TraceLine({start=center, endpos=center+angles:Forward()*105, filter=ply, mask=MASK_SOLID_BRUSHONLY})
        if not worldSurface(trace) then return end
        local normal = trace.HitNormal
        local clearance = S.Clearance(normal, bounds.half) + 2
        local goal = trace.HitPos + normal * clearance
        if center:DistToSqr(goal) > 30^2 or not S.SurfaceAt(goal)
            or not clear(sweep(ply, bounds, center, goal)) then return end
        D6_Mobility.Release(ply, nil, false)
        ply.D6ThrustCur = Vector()
        ply.D6Vel = S.Tangent(ply.D6Vel or vector_origin, normal)
        ply:SetNW2Vector("D6_SurfaceNormal", normal)
        ply:SetNW2Bool("D6_SurfaceActive", true)
        return true
    end

    concommand.Add("d6_surface_toggle", function(ply)
        if IsValid(ply) and not S.ToggleSurface(ply) then
            ply:ChatPrint("[Abaddon] Для сцепления подлетите к поверхности в зоне Wall Walk и наведитесь на неё.")
        end
    end)
end

hook.Add("SetupMove", "D6_SurfacePlan", function(ply, move, cmd)
    ply.D6SurfaceStep = nil
    local authority = S.SurfaceActive(ply) and ply:GetNW2Vector("D6_SurfaceNormal", WORLD_UP)
    if not authority or not ply:Alive() or ply:GetMoveType() ~= MOVETYPE_WALK or ply:InVehicle() then return end
    local bounds = hull(ply)
    local center = move:GetOrigin() + bounds.offset
    local normal, commandNumber, prediction = authority
    if CLIENT then
        commandNumber = cmd:CommandNumber()
        ply.D6SurfacePrediction = ply.D6SurfacePrediction or {}
        prediction = ply.D6SurfacePrediction
        local previous = prediction[(commandNumber-1) % 64]
        if previous and previous.command == commandNumber-1 and previous.authority:Dot(authority) > 0.998
            and previous.position:DistToSqr(center) < 6^2 then normal = previous.normal end
        prediction[commandNumber % 64] = nil
    end
    local dt = engine.TickInterval()
    local input = D6_Mobility.Steering(cmd)
    local forward = S.ForwardOnPlane(cmd:GetViewAngles():Forward(), normal)
    local tangent = forward * input.x + forward:Cross(normal) * input.y
    local velocity = tangent:GetNormalized() * (surfaceSpeed * math.min(tangent:Length(), 1))
    local goal, nextNormal, nextVelocity
    if S.SurfaceAt(center) and not cmd:KeyDown(IN_JUMP) then
        goal, nextNormal, nextVelocity = surfaceStep(ply, bounds, center, normal, velocity, dt)
    end
    if not goal then
        if SERVER then
            ply.D6Vel = velocity
            S.ReleaseSurface(ply, true)
        end
        return
    end
    local crossed, fraction, exitVelocity = D6_Gates.MovePlayer(ply, move, cmd, dt, (goal-center)/dt)
    if crossed then
        ply.D6SurfaceStep = {velocity=exitVelocity, duration=dt*fraction}
        return
    end
    if SERVER then
        local view = cmd:GetViewAngles()
        view = Angle(view.p, view.y, (ply.D6AngSynced or view).r)
        ply.D6AngSynced = view
        ply.D6Vel = nextVelocity or velocity
        if nextNormal:Dot(normal) < 0.998 then
            view = S.TransportView(view, normal, nextNormal)
            ply:SetNW2Vector("D6_SurfaceNormal", nextNormal)
            ply.D6AngSynced = view
            cmd:SetViewAngles(view)
        end
    elseif commandNumber > 0 then
        prediction[commandNumber % 64] = {command=commandNumber, authority=authority, position=goal, normal=nextNormal}
        if IsFirstTimePredicted() then ply.D6SurfacePredictedNormal = nextNormal end
    end
    ply.D6SurfaceStep = {origin=goal-bounds.offset, velocity=nextVelocity or velocity}
end)

hook.Add("Move", "D6_SurfaceMove", function(ply, move)
    local step = ply.D6SurfaceStep
    if not step then return end
    ply.D6SurfaceStep = nil
    if step.duration then
        D6_Gates.FinishPlayerMove(ply, move, step.duration, step.velocity)
    else
        move:SetOrigin(step.origin)
        move:SetVelocity(step.velocity)
    end
    return true
end)

if CLIENT then return end

local managed = S.FieldBodies
local nextScan = 0

local function fieldBody(ent)
    if not IsValid(ent) or ent:GetMoveType() ~= MOVETYPE_VPHYSICS or ent:IsPlayerHolding()
        or ent.D6_BeingHeld or ent.D6_IsProjectile or ent.D6_RailNoBoom or ent.D6_MechCarrier or ent.IsAirMine
        or constraint.HasConstraints(ent) then return end
    local class = ent:GetClass()
    if class ~= "prop_physics" and class ~= "prop_physics_multiplayer" and not ent.D6_SpatialPhysics then return end
    local body = ent:GetPhysicsObject()
    if IsValid(body) and body:IsMotionEnabled() then return body end
end

local function stopField(ent, body)
    managed[ent] = nil
    if IsValid(body) and not (IsValid(ent) and (ent.D6_BeingHeld or ent.D6_RailNoBoom)) then body:EnableGravity(true) end
end

hook.Add("Tick", "D6_SpatialPhysics", function()
    local now = CurTime()
    if now >= nextScan then
        nextScan = now + 0.15
        for volume in pairs(S.Volumes) do
            if IsValid(volume) and hasField(volume) then
                local point, half = volume:GetPos(), volume:GetFieldHalfExtents()
                local radius = half:Length()
                local bound = Vector(radius, radius, radius)
                for _, ent in ipairs(ents.FindInBox(point-bound, point+bound)) do
                    if not managed[ent] then
                        local body = fieldBody(ent)
                        if body and body:IsGravityEnabled() then
                            local _, field = S.GravityAt(ent:WorldSpaceCenter())
                            if field then
                                managed[ent] = body
                                body:EnableGravity(false)
                                body:Wake()
                            end
                        end
                    end
                end
            end
        end
    end
    for ent, body in pairs(managed) do
        if fieldBody(ent) ~= body then
            stopField(ent, body)
        else
            local gravity, volume = S.GravityAt(ent:WorldSpaceCenter())
            if volume then
                body:ApplyForceCenter(gravity * (body:GetMass() * engine.TickInterval()))
            else
                stopField(ent, body)
            end
        end
    end
end)

function S.RestorePropGravity(ent)
    if not managed[ent] then return end
    stopField(ent, managed[ent])
end

hook.Add("PreCleanupMap", "D6_SpatialReset", function()
    for ent, body in pairs(managed) do stopField(ent, body) end
    for _, ply in ipairs(player.GetAll()) do S.ReleaseSurface(ply, false) end
end)

function S.SpawnKit(center, half, panelPosition, panelAngle, axis, priority, surface)
    local volume, panel = ents.Create("d6_spatial_volume"), ents.Create("d6_gravity_panel")
    if not IsValid(volume) or not IsValid(panel) then
        if IsValid(volume) then volume:Remove() end
        if IsValid(panel) then panel:Remove() end
        return
    end
    volume:SetPos(center)
    volume:ConfigureField(half, axis, priority, surface)
    volume:Spawn()
    panel:SetPos(panelPosition)
    panel:SetAngles(panelAngle)
    panel:Spawn()
    panel:SetControlVolume(volume)
    return volume, panel
end
