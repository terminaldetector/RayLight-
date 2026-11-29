ENT.Type = "ai"
ENT.Base = "base_ai"
ENT.PrintName = "Abaddon Spider Turret"
ENT.Spawnable = false
ENT.AutomaticFrameAdvance = true
ENT.RenderGroup = RENDERGROUP_BOTH

ENT.Attached = 1
ENT.Transferring = 2
ENT.Falling = 3

local function leg(name, x, y, hip, knee, ankle, toe, pad)
    local function mirror(v) return Vector(v.x * x, v.y * y, v.z) end
    return {
        name = name, side = y, hip = mirror(hip), knee = mirror(knee),
        ankle = mirror(ankle), toe = mirror(toe), pad = mirror(pad),
        upper = hip:Distance(knee), lower = knee:Distance(ankle)
    }
end

local function endLegs(dims)
    local names = { "fl", "fr", "rl", "rr" }
    local feet = {}
    for index, name in ipairs(names) do
        feet[index] = leg(name, index <= 2 and 1 or -1, index % 2 == 1 and 1 or -1, unpack(dims))
    end
    return feet
end

local compact = endLegs({
    Vector(15, 19, -1), Vector(35, 43, 3), Vector(62, 60, -37),
    Vector(65, 63, -39), Vector(65, 63, -43)
})
local heavy = endLegs({
    Vector(25, 22, -2), Vector(63, 56, -5), Vector(91, 83, -43),
    Vector(98, 88, -46), Vector(98, 88, -52)
})
for index, name in ipairs({ "ml", "mr" }) do
    heavy[#heavy + 1] = leg(name, 1, index == 1 and 1 or -1,
        Vector(0, 29, 0), Vector(0, 84, -6), Vector(0, 105, -43),
        Vector(0, 109, -46), Vector(0, 109, -52))
end

local rigs = {
    [1] = { model = "models/drmd/spider_compact.mdl", height = 43, radius = 23,
        speed = 140, reach = 65, step = 14, swing = 0.14, lift = 12, health = 420, feet = compact },
    [2] = { model = "models/drmd/spider_heavy.mdl", height = 52, radius = 31,
        speed = 112, reach = 98, step = 18, swing = 0.18, lift = 17, health = 720, feet = heavy }
}

function ENT:GetSpiderRig()
    return rigs[self:GetSpiderForm()] or rigs[1]
end

function ENT:SetupDataTables()
    self:NetworkVar("Int", 0, "SpiderForm")
    self:NetworkVar("Int", 1, "SpiderContactMode")
    self:NetworkVar("Int", 2, "SpiderFootMask")
    self:NetworkVar("Int", 3, "SpiderSupportCount")
    self:NetworkVar("Bool", 0, "SpiderGrounded")
    self:NetworkVar("Entity", 0, "SpiderPilot")
    self:NetworkVar("Vector", 0, "SurfaceNormal")
    self:NetworkVar("Vector", 1, "SurfaceForward")
    self:NetworkVar("Vector", 2, "SpiderFrameForward")
    self:NetworkVar("Vector", 3, "SpiderAimDirection")
    for i = 1, 6 do
        self:NetworkVar("Vector", 3 + i, "SpiderFootFrom" .. i)
        self:NetworkVar("Vector", 9 + i, "SpiderFootTo" .. i)
        self:NetworkVar("Vector", 15 + i, "SpiderFootNormal" .. i)
        self:NetworkVar("Vector", 21 + i, "SpiderFootVia" .. i)
        self:NetworkVar("Bool", i, "SpiderFootUsesVia" .. i)
        self:NetworkVar("Float", i - 1, "SpiderFootStart" .. i)
        self:NetworkVar("Float", 5 + i, "SpiderFootDuration" .. i)
    end
end

function ENT:GetMuzzleTransform(name)
    local id = self:LookupAttachment(name or "muzzle")
    local attachment = id and id > 0 and self:GetAttachment(id)
    if not attachment then return nil end
    return attachment.Pos, attachment.Ang
end

function ENT:SpiderWorldOffset(localPoint, forward, normal)
    return forward * localPoint.x + normal:Cross(forward) * localPoint.y + normal * localPoint.z
end

function ENT:GetSpiderAnkle(index, foot, footNormal, forward, normal)
    local legRig = self:GetSpiderRig().feet[index]
    local delta = legRig.pad - legRig.ankle
    local tangent = self:SpiderWorldOffset(Vector(delta.x, delta.y, 0), forward, normal)
    tangent = tangent - footNormal * tangent:Dot(footNormal)
    return foot - tangent - footNormal * delta.z
end
