include("shared.lua")
include("spider_effects.lua")

local function smooth(x) return x * x * (3 - 2 * x) end

local function perpendicular(direction, preferred)
    local projected = preferred - direction * preferred:Dot(direction)
    if projected:LengthSqr() < 0.001 then
        local alternate = math.abs(direction.x) < 0.8 and Vector(1, 0, 0) or Vector(0, 1, 0)
        projected = alternate - direction * alternate:Dot(direction)
    end
    return projected:GetNormalized()
end

local function poseBone(entity, bone, position, angles)
    if not bone then return end
    local matrix = entity:GetBoneMatrix(bone)
    if not matrix then return end
    matrix:SetTranslation(position)
    matrix:SetAngles(angles)
    entity:SetBoneMatrix(bone, matrix)
end

local function solveKnee(hip, ankle, restKnee, upper, lower, fallback)
    local travel = ankle - hip
    local distance = math.Clamp(travel:Length(), math.abs(upper - lower) + 0.1, upper + lower - 0.1)
    local axis = travel:GetNormalized()
    if axis:LengthSqr() < 0.01 then axis = fallback end
    local bend = perpendicular(axis, restKnee - hip)
    local along = (upper * upper + distance * distance - lower * lower) / (2 * distance)
    local elevation = math.sqrt(math.max(upper * upper - along * along, 0))
    return hip + axis * along + bend * elevation, hip + axis * distance
end

local function legAngle(direction, normal)
    local axis = direction:GetNormalized()
    return axis:AngleEx(perpendicular(axis, normal))
end

local function legBones(self, form)
    if self.D6SpiderBoneForm == form then return self.D6SpiderLegBones end
    local result = {}
    for index, leg in ipairs(self:GetSpiderRig().feet) do
        local bone = {}
        for _, piece in ipairs({ "hip", "knee", "ankle", "toe" }) do
            bone[piece] = self:LookupBone("leg_" .. leg.name .. "_" .. piece)
        end
        result[index] = bone
    end
    self.D6SpiderBoneForm = form
    self.D6SpiderLegBones = result
    return result
end

function ENT:PoseSpiderLegs()
    local normal = self:GetUp()
    local forward = self:GetForward()
    local rig = self:GetSpiderRig()
    local mode = self:GetSpiderContactMode()
    local death = D6_ActorDestruction
    if mode == self.Falling or death and death.Progress(self) or self:GetSequenceName(self:GetSequence()) == "destroy" then return end
    local bones = legBones(self, self:GetSpiderForm())
    local now = CurTime()

    for index, leg in ipairs(rig.feet) do
        local key = "SpiderFoot"
        local from = self["Get" .. key .. "From" .. index](self)
        local foot = self["Get" .. key .. "To" .. index](self)
        local footNormal = self["Get" .. key .. "Normal" .. index](self)
        local start = self["Get" .. key .. "Start" .. index](self)
        local duration = self["Get" .. key .. "Duration" .. index](self)

        if footNormal:LengthSqr() < 0.25 then
            footNormal = normal
            foot = self:LocalToWorld(leg.pad * 0.86 + Vector(0, 0, rig.lift * 0.5))
        elseif duration > 0 and now < start + duration then
            local amount = math.Clamp((now - start) / duration, 0, 1)
            if self["GetSpiderFootUsesVia" .. index](self) then
                local via = self["GetSpiderFootVia" .. index](self)
                if amount < 0.5 then
                    foot = LerpVector(smooth(amount * 2), from, via)
                else
                    foot = LerpVector(smooth(amount * 2 - 1), via, foot)
                end
            else
                local liftNormal = (normal + footNormal):GetNormalized()
                foot = LerpVector(smooth(amount), from, foot) + liftNormal * (rig.lift * math.sin(math.pi * amount))
            end
        end

        -- Authored body motion and the knee's bend direction compose with fixed world feet.
        local bone = bones[index]
        local hipMatrix = bone.hip and self:GetBoneMatrix(bone.hip)
        local kneeMatrix = bone.knee and self:GetBoneMatrix(bone.knee)
        local hip = hipMatrix and hipMatrix:GetTranslation() or self:LocalToWorld(leg.hip)
        local restKnee = kneeMatrix and kneeMatrix:GetTranslation() or self:LocalToWorld(leg.knee)
        local ankle = self:GetSpiderAnkle(index, foot, footNormal, forward, normal)
        local knee, reachableAnkle = solveKnee(hip, ankle, restKnee, leg.upper, leg.lower, normal)
        local toe = foot + footNormal * (leg.toe.z - leg.pad.z)
        toe = toe + reachableAnkle - ankle
        local soleAngle = legAngle(forward, footNormal)
        poseBone(self, bone.hip, hip, legAngle(knee - hip, normal))
        poseBone(self, bone.knee, knee, legAngle(reachableAnkle - knee, normal))
        poseBone(self, bone.ankle, reachableAnkle, soleAngle)
        poseBone(self, bone.toe, toe, soleAngle)
    end
end

function ENT:Initialize()
    self:AddCallback("BuildBonePositions", function(entity) entity:PoseSpiderLegs() end)
end

function ENT:Draw()
    local rig = self:GetSpiderRig()
    local reach = rig.reach + 28
    self:SetRenderBounds(Vector(-reach, -reach, -rig.height - rig.lift), Vector(reach, reach, rig.height))
    local death = D6_ActorDestruction
    local progress = death and death.Progress(self)
    if progress then
        death.DrawModel(self, progress)
    else
        self:DrawModel()
        if D6_SpiderEffects then D6_SpiderEffects.Draw(self) end
    end
end
