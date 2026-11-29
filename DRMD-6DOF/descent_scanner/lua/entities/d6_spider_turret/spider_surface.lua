local WORLD_UP = Vector(0, 0, 1)
local WORLD_FORWARD = Vector(1, 0, 0)
local GRAVITY = Vector(0, 0, -600)
local EPSILON = 0.001
local PLANE_AGREEMENT = 0.92

local function tangent(direction, normal)
    return direction - normal * direction:Dot(normal)
end

local function forwardOnPlane(direction, normal)
    local projected = tangent(direction, normal)
    if projected:LengthSqr() < EPSILON then
        projected = tangent(math.abs(normal.z) < 0.8 and WORLD_UP or WORLD_FORWARD, normal)
    end
    return projected:GetNormalized()
end

local function transport(direction, oldNormal, newNormal)
    -- Carry the pilot's tangent frame without including the body's steering yaw.
    local axis = oldNormal:Cross(newNormal)
    local cosine = oldNormal:Dot(newNormal)
    if cosine < -0.999 then return forwardOnPlane(direction, newNormal) end
    return forwardOnPlane(direction + axis:Cross(direction)
        + axis:Cross(axis:Cross(direction)) / (1 + cosine), newNormal)
end

local function pose(pos, normal, forward)
    return { pos = pos, normal = normal, forward = forwardOnPlane(forward, normal) }
end

local function worldContact(trace)
    return trace.HitWorld and not trace.HitSky and not trace.StartSolid and not trace.AllSolid
end

local function line(self, start, finish)
    return util.TraceLine({ start = start, endpos = finish, filter = self, mask = MASK_SOLID_BRUSHONLY })
end

local function sweep(self, start, finish)
    local r = self:GetSpiderRig().radius
    local bound = Vector(r, r, r)
    local pilot = self:GetSpiderPilot()
    return util.TraceHull({
        start = start, endpos = finish, mins = -bound, maxs = bound,
        filter = IsValid(pilot) and { self, pilot } or self, mask = MASK_SOLID
    })
end

local function clear(trace)
    return not trace.Hit and not trace.StartSolid and not trace.AllSolid
end

local function planeAt(self, point, normal, margin)
    local tr = line(self, point + normal * margin, point - normal * margin)
    if worldContact(tr) and tr.HitNormal:Dot(normal) > PLANE_AGREEMENT then
        return { point = tr.HitPos, normal = tr.HitNormal }
    end
end

local function canReach(self, p, index, foot)
    local leg = self:GetSpiderRig().feet[index]
    local hip = p.pos + self:SpiderWorldOffset(leg.hip, p.forward, p.normal)
    local ankle = self:GetSpiderAnkle(index, foot.pos, foot.normal, p.forward, p.normal)
    local reach = leg.upper + leg.lower - 2
    return hip:DistToSqr(ankle) <= reach * reach
end

local function footprint(self, p, index, lead)
    local leg = self:GetSpiderRig().feet[index]
    local localPoint = leg.hip + (leg.pad - leg.hip) * 0.81
    localPoint.z = leg.pad.z
    return p.pos + self:SpiderWorldOffset(localPoint, p.forward, p.normal) + lead
end

local function findFoot(self, p, index, plane, lead)
    local target = footprint(self, p, index, lead)
    local offset = (target - plane.point):Dot(plane.normal)
    target = target - plane.normal * offset
    if plane.other then
        local away = tangent(plane.other, plane.normal):GetNormalized() * plane.side
        local distance = (target - plane.point):Dot(away)
        local inset = plane.inset or 10
        if distance < inset then target = target + away * (inset - distance) end
    end
    local hit = planeAt(self, target, plane.normal, 12)
    if not hit then return end
    local foot = { pos = hit.point, normal = hit.normal }
    if not canReach(self, p, index, foot) then return end
    return foot
end

local function bestFoot(self, p, index, planes, lead)
    local best, bestScore
    local desired = footprint(self, p, index, lead)
    for _, plane in ipairs(planes) do
        local foot = findFoot(self, p, index, plane, lead)
        if foot then
            local score = foot.pos:DistToSqr(desired) + 80 * (1 - p.normal:Dot(foot.normal))
            if not bestScore or score < bestScore then best, bestScore = foot, score end
        end
    end
    return best
end

local function minimum(self)
    return #self:GetSpiderRig().feet / 2
end

local function planted(self, p, feet, now)
    local count, mask, left, right = 0, 0, false, false
    for index, leg in ipairs(self:GetSpiderRig().feet) do
        local foot = feet[index]
        if foot and (not foot.finish or now >= foot.finish) and canReach(self, p, index, foot) then
            count = count + 1
            mask = bit.bor(mask, bit.lshift(1, index - 1))
            if leg.side > 0 then left = true else right = true end
        end
    end
    return count, mask, left and right
end

local function buildAnchors(self, p, planes)
    local feet = {}
    for index = 1, #self:GetSpiderRig().feet do
        feet[index] = bestFoot(self, p, index, planes, vector_origin)
    end
    local count, _, bothSides = planted(self, p, feet, 0)
    if count < minimum(self) or not bothSides then return end
    return feet
end

local function publishFoot(self, index, from, to, normal, now, duration, via)
    self["SetSpiderFootFrom" .. index](self, from)
    self["SetSpiderFootTo" .. index](self, to)
    self["SetSpiderFootNormal" .. index](self, normal)
    self["SetSpiderFootVia" .. index](self, via or vector_origin)
    self["SetSpiderFootUsesVia" .. index](self, via ~= nil)
    self["SetSpiderFootStart" .. index](self, now)
    self["SetSpiderFootDuration" .. index](self, duration)
end

local function publishContacts(self, p, now)
    local count, mask = planted(self, p, self.D6Feet, now)
    self:SetSpiderFootMask(mask)
    self:SetSpiderSupportCount(count)
end

local function setPose(self, p, relativeForward)
    self:SetPos(p.pos)
    self:SetAngles(p.forward:AngleEx(p.normal))
    self:SetSurfaceNormal(p.normal)
    self:SetSurfaceForward(p.forward)
    self:SetSpiderFrameForward(relativeForward)
end

local function placement(self, point, normal, forward)
    local face = planeAt(self, point, normal, 8)
    if not face then return end
    local p = pose(face.point + face.normal * self:GetSpiderRig().height, face.normal, forward)
    if not clear(sweep(self, p.pos, p.pos)) then return end
    local feet = buildAnchors(self, p, { face })
    if feet then return { pose = p, feet = feet } end
end

function ENT:TryPlace(point, normal, forward)
    if not isvector(point) or not isvector(normal) or normal:LengthSqr() < 0.5 then return false end
    self.D6Placement = placement(self, point, normal:GetNormalized(), forward or WORLD_FORWARD)
    return self.D6Placement ~= nil
end

function ENT:ApplySpiderPlacement(plan)
    local p = plan.pose
    if not clear(sweep(self, p.pos, p.pos)) then return false end
    local recovering = self:GetSpiderContactMode() == self.Falling
    self.D6Feet = plan.feet
    self.D6Transition = nil
    self.D6Velocity = vector_origin
    self:SetSpiderContactMode(self.Attached)
    self:SetSpiderGrounded(true)
    local cameraForward = self:GetSpiderFrameForward()
    if cameraForward:LengthSqr() < EPSILON then
        cameraForward = p.forward
    else
        cameraForward = transport(cameraForward, self:GetSurfaceNormal(), p.normal)
    end
    setPose(self, p, cameraForward)
    if self:GetSpiderAimDirection():LengthSqr() < EPSILON then self:SetSpiderAimDirection(p.forward) end
    local now = CurTime()
    for index, leg in ipairs(self:GetSpiderRig().feet) do
        local foot = self.D6Feet[index]
        local fallback = p.pos + self:SpiderWorldOffset(leg.pad, p.forward, p.normal)
        local position = foot and foot.pos or fallback
        publishFoot(self, index, position, position, foot and foot.normal or p.normal, now, 0)
    end
    publishContacts(self, p, now)
    if recovering then self:PlaySpiderAnimation("recover", true) end
    return true
end

function ENT:SetDesiredMotion(direction, speedMultiplier)
    local length = isvector(direction) and direction:Length() or 0
    local strength = length < math.huge and math.Clamp(length, 0, 1) or 0
    self.D6DesiredMotion = strength > EPSILON and direction:GetNormalized() or vector_origin
    self.D6MotionStrength = strength * math.Clamp(tonumber(speedMultiplier) or 1, 0, 1)
    self.D6MotionTime = CurTime()
end

function ENT:SetAimDirection(direction)
    if isvector(direction) and direction:LengthSqr() > EPSILON and direction:LengthSqr() < math.huge then
        self:SetSpiderAimDirection(direction:GetNormalized())
    end
end

local function bodyForward(self, p, motion, dt)
    local desired = motion
    if desired:LengthSqr() < EPSILON then desired = tangent(self:GetSpiderAimDirection(), p.normal) end
    if desired:LengthSqr() < EPSILON then return p.forward end
    desired = desired:GetNormalized()
    local angle = math.atan2(p.normal:Dot(p.forward:Cross(desired)), p.forward:Dot(desired))
    local step = math.Clamp(angle, -dt * 3, dt * 3)
    return (p.forward * math.cos(step) + p.normal:Cross(p.forward) * math.sin(step)):GetNormalized()
end

local function footSweep(self, from, to, oldNormal, newNormal, lift, corner)
    local raisedFrom = from + oldNormal * lift
    local raisedTo = to + newNormal * lift
    if clear(line(self, from + oldNormal, raisedFrom))
        and clear(line(self, raisedFrom, raisedTo))
        and clear(line(self, raisedTo, to + newNormal)) then return true end
    if not corner or not corner.outside or oldNormal:Dot(newNormal) > PLANE_AGREEMENT then return false end

    -- A recessed wall can sit under a lip. Route the lifted foot around the
    -- outside of that lip instead of cutting through it on a straight chord.
    local roof, wall = corner.start.normal, corner.finish.normal
    local edgeTangent = roof:Cross(wall):GetNormalized()
    local lateralOffset = ((from + to) * 0.5 - corner.edge):Dot(edgeTangent)
    local depth = math.min((from - corner.edge):Dot(roof), (to - corner.edge):Dot(roof))
    local outside = corner.edge + edgeTangent * lateralOffset + wall * (lift + 26)
    for _, height in ipairs({ lift * 0.55, lift, depth * 0.18, depth * 0.4 }) do
        local via = outside + roof * height
        if clear(line(self, from + oldNormal, via)) and clear(line(self, via, to + newNormal)) then
            return true, via
        end
    end
    return false
end

local function stepFeet(self, current, nextPose, planes, lead, now, corner)
    local rig = self:GetSpiderRig()
    local options = {}
    local count, mask = planted(self, current, self.D6Feet, now)
    local available = count - minimum(self)
    for index = 1, #rig.feet do
        local previous = self.D6Feet[index]
        if not previous or not previous.finish or previous.finish <= now then
            local candidate
            if corner and corner.outside and corner.fraction > 0.56 then
                candidate = findFoot(self, nextPose, index, corner.planes[2], lead)
            end
            candidate = candidate or bestFoot(self, nextPose, index, planes, lead)
            local prior = previous and previous.pos or footprint(self, current, index, vector_origin)
            if candidate then
                local distance = prior:Distance(candidate.pos)
                local supported = bit.band(mask, bit.lshift(1, index - 1)) ~= 0
                local urgent = not previous or not canReach(self, nextPose, index, previous)
                local oldNormal = previous and previous.normal or current.normal
                if urgent or distance >= rig.step then
                    local allowed, via = footSweep(self, prior, candidate.pos, oldNormal, candidate.normal, rig.lift, corner)
                    if allowed then
                        options[#options + 1] = {
                            index = index, foot = candidate, from = prior, via = via,
                            weight = distance + (urgent and 1000 or 0), supported = supported
                        }
                    end
                end
            end
        end
    end
    table.sort(options, function(a, b) return a.weight > b.weight end)
    for _, option in ipairs(options) do
        if not option.supported or available > 0 then
            local index, foot = option.index, option.foot
            local previous = self.D6Feet[index]
            foot.finish = now + rig.swing
            self.D6Feet[index] = foot
            local _, _, bothSides = planted(self, current, self.D6Feet, now)
            if option.supported and not bothSides then
                self.D6Feet[index] = previous
            else
                publishFoot(self, index, option.from, foot.pos, foot.normal, now, rig.swing, option.via)
                if option.supported then available = available - 1 end
            end
        end
    end
end

local function planPose(plan, fraction)
    local normal = LerpVector(fraction, plan.start.normal, plan.finish.normal):GetNormalized()
    local position
    if plan.outside then
        if fraction < 0.26 then
            normal = plan.start.normal
            position = LerpVector(fraction / 0.26, plan.start.pos, plan.edge + plan.start.normal * plan.height)
        elseif fraction < 0.72 then
            local arc = (fraction - 0.26) / 0.46
            normal = LerpVector(arc, plan.start.normal, plan.finish.normal):GetNormalized()
            position = plan.edge + normal * plan.height
        else
            normal = plan.finish.normal
            position = LerpVector((fraction - 0.72) / 0.28, plan.edge + plan.finish.normal * plan.height, plan.finish.pos)
        end
    elseif fraction < 0.25 then
        position = LerpVector(fraction / 0.25, plan.start.pos, plan.elbow)
    else
        position = LerpVector((fraction - 0.25) / 0.75, plan.elbow, plan.finish.pos)
    end
    return pose(position, normal, transport(plan.start.forward, plan.start.normal, normal))
end

local function transition(self, current, newPlane, edge, outside)
    local old = current.normal
    local new = newPlane.normal
    local limit = old:Dot(new)
    if limit < -0.25 or limit > 0.52 then return end
    local rig = self:GetSpiderRig()
    local sign = outside and -1 or 1
    local walk = tangent(old, new):GetNormalized() * sign
    local wallEdge = edge - new * (edge - newPlane.point):Dot(new)
    local landing = wallEdge + walk * (rig.reach * 0.65 + 22)
    local p = pose(landing + new * rig.height, new, transport(current.forward, old, new))
    local wallInset = outside and math.max(10, (wallEdge - newPlane.point):Dot(old)) or nil
    local planes = {
        { point = edge, normal = old, other = new, side = sign },
        { point = wallEdge, normal = new, other = old, side = sign, inset = wallInset }
    }
    local face = planeAt(self, landing, new, 10)
    if not face or not buildAnchors(self, p, { planes[2] }) then return end
    local plan = {
        start = current, finish = p, edge = edge, outside = outside, height = rig.height,
        elbow = edge + old * rig.height + new * rig.height,
        planes = planes, fraction = 0, elapsed = 0
    }
    -- Test the complete turn with the same body hull and contact reach used during travel.
    local previous = current.pos
    for sample = 1, 12 do
        local waypoint = planPose(plan, sample / 12)
        if not clear(sweep(self, previous, waypoint.pos)) or not buildAnchors(self, waypoint, planes) then return end
        previous = waypoint.pos
    end
    self.D6Transition = plan
    self:SetSpiderContactMode(self.Transferring)
    return true
end

local function insideCorner(self, p, direction)
    local h = self:GetSpiderRig().height
    local tr = line(self, p.pos, p.pos + direction * (h + 21))
    if not worldContact(tr) or tr.HitNormal:Dot(direction) > -0.65 then return end
    local across = tangent(tr.HitNormal, p.normal)
    local divisor = across:Dot(tr.HitNormal)
    if divisor < 0.3 then return end
    local base = p.pos - p.normal * h
    local edge = base + across * ((tr.HitPos - base):Dot(tr.HitNormal) / divisor)
    return transition(self, p, { point = tr.HitPos, normal = tr.HitNormal }, edge, false)
end

local function outsideCorner(self, p, direction)
    local rig = self:GetSpiderRig()
    local base = p.pos - p.normal * rig.height
    local high, low = rig.radius, 0
    if planeAt(self, base + direction * high, p.normal, 7) then return end
    for _ = 1, 7 do
        local middle = (high + low) * 0.5
        if planeAt(self, base + direction * middle, p.normal, 7) then low = middle else high = middle end
    end
    local edge = base + direction * high
    local candidate = edge - p.normal * (rig.radius + 8)
    local tr = line(self, candidate + direction * 24, candidate - direction * (rig.radius + 12))
    if not worldContact(tr) or tr.HitNormal:Dot(direction) < 0.65 then return end
    return transition(self, p, { point = tr.HitPos, normal = tr.HitNormal }, edge, true)
end

function ENT:DetachSurface(velocity)
    if not self:GetSpiderGrounded() then return end
    self.D6DetachedAt = CurTime()
    self.D6Velocity = velocity or self.D6Velocity or vector_origin
    self.D6Transition = nil
    self.D6Feet = {}
    self:SetSpiderContactMode(self.Falling)
    self:SetSpiderGrounded(false)
    self:SetSpiderFootMask(0)
    self:SetSpiderSupportCount(0)
    self:PlaySpiderAnimation("detach", true)
end

local function falling(self, p, now, dt)
    local velocity = (self.D6Velocity or vector_origin) + GRAVITY * dt
    local tr = sweep(self, p.pos, p.pos + velocity * dt)
    if clear(tr) then
        self:SetPos(tr.HitPos)
        self.D6Velocity = velocity
        return
    end
    if tr.StartSolid or tr.AllSolid then return end
    self:SetPos(tr.HitPos)
    self.D6Velocity = tangent(velocity, tr.HitNormal) * 0.8
    if not worldContact(tr) or now - self.D6DetachedAt < 0.13 then return end
    local h = self:GetSpiderRig().height
    local hit = line(self, tr.HitPos, tr.HitPos - tr.HitNormal * (h + 8))
    if not worldContact(hit) then return end
    local forward = transport(p.forward, p.normal, hit.HitNormal)
    local plan = placement(self, hit.HitPos, hit.HitNormal, forward)
    if plan and clear(sweep(self, tr.HitPos + hit.HitNormal, plan.pose.pos)) then
        self:ApplySpiderPlacement(plan)
    end
end

local function advanceTransition(self, current, now, dt)
    local plan = self.D6Transition
    plan.elapsed = plan.elapsed + dt
    local fraction = math.min(plan.fraction + dt / 0.86, 1)
    local nextPose = planPose(plan, fraction)
    stepFeet(self, current, nextPose, plan.planes, vector_origin, now, plan)
    local count, _, bothSides = planted(self, nextPose, self.D6Feet, now)
    if count >= minimum(self) and bothSides and clear(sweep(self, current.pos, nextPose.pos)) then
        local cameraForward = transport(self:GetSpiderFrameForward(), current.normal, nextPose.normal)
        setPose(self, nextPose, cameraForward)
        local velocity = (nextPose.pos - current.pos) / dt
        local speed = math.min(velocity:Length(), self:GetSpiderRig().speed)
        self.D6Velocity = velocity:GetNormalized() * speed
        plan.fraction = fraction
        current = nextPose
    else
        self.D6Velocity = vector_origin
    end
    if plan.fraction >= 1 then
        local countOnNew, sides = 0, {}
        for index, foot in pairs(self.D6Feet) do
            if foot.normal:Dot(current.normal) > PLANE_AGREEMENT and (not foot.finish or now >= foot.finish)
                and canReach(self, current, index, foot) then
                countOnNew = countOnNew + 1
                sides[self:GetSpiderRig().feet[index].side] = true
            end
        end
        if countOnNew >= minimum(self) and sides[-1] and sides[1] then
            self.D6Transition = nil
            self:SetSpiderContactMode(self.Attached)
        else
            stepFeet(self, current, current, { plan.planes[2] }, vector_origin, now, plan)
        end
    end
    if self.D6Transition and plan.elapsed > 3.5 then
        local fallback = placement(self, current.pos - plan.start.normal * plan.height, plan.start.normal, plan.start.forward)
        if not fallback or not clear(sweep(self, current.pos, fallback.pose.pos)) or not self:ApplySpiderPlacement(fallback) then
            self:DetachSurface()
            return
        end
        current = fallback.pose
    end
    publishContacts(self, current, now)
end

function ENT:StepSpiderMotion(now, dt)
    local current = pose(self:GetPos(), self:GetSurfaceNormal(), self:GetSurfaceForward())
    if not self:GetSpiderGrounded() then
        falling(self, current, now, dt)
        return
    end
    if self.D6Transition then
        advanceTransition(self, current, now, dt)
        return
    end
    local rig = self:GetSpiderRig()
    local face = planeAt(self, current.pos - current.normal * rig.height, current.normal, 9)
    if not face then
        self:DetachSurface()
        return
    end
    local direction = now - (self.D6MotionTime or 0) <= 0.3 and self.D6DesiredMotion or vector_origin
    local movement = tangent(direction, current.normal)
    local speed = movement:Length() > 0.05 and (self.D6MotionStrength or 0) * rig.speed or 0
    movement = movement:GetNormalized()
    if speed > 0 and (insideCorner(self, current, movement) or outsideCorner(self, current, movement)) then return end
    local faceForward = bodyForward(self, current, movement, dt)
    local attempted = current.pos + movement * (speed * dt)
    local candidateFace = planeAt(self, attempted - current.normal * rig.height, current.normal, 9)
    local nextPose = current
    if candidateFace then
        nextPose = pose(candidateFace.point + candidateFace.normal * rig.height,
            candidateFace.normal, transport(faceForward, current.normal, candidateFace.normal))
    end
    local lead = movement * (speed > 0 and rig.step * 1.2 or 0)
    stepFeet(self, current, nextPose, { face }, lead, now)
    local count, _, bothSides = planted(self, nextPose, self.D6Feet, now)
    if count >= minimum(self) and bothSides and clear(sweep(self, current.pos, nextPose.pos)) then
        local cameraForward = transport(self:GetSpiderFrameForward(), current.normal, nextPose.normal)
        setPose(self, nextPose, cameraForward)
        self.D6Velocity = (nextPose.pos - current.pos) / dt
        current = nextPose
    else
        self.D6Velocity = vector_origin
    end
    publishContacts(self, current, now)
end
