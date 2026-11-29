D6_ActorDestruction = {}
local destruction = D6_ActorDestruction
local startKey, endKey = "D6_DestructionStarted", "D6_DestructionEnds"

if SERVER then
    AddCSLuaFile()

    function destruction.Begin(ent, now, duration)
        ent.D6DestructionEnds = now + duration
        ent:SetNWFloat(startKey, now)
        ent:SetNWFloat(endKey, ent.D6DestructionEnds)
    end

    return
end

local glowPath = "sprites/light_glow02_add"
local smokePath = "particle/particle_smokegrenade"
local glow = Material(glowPath)
local hasSmoke = not Material(smokePath):IsError()
local drone = {size=22, speed=160, sparks=8, smoke=3, tint=Color(113, 211, 255)}
local compact = {size=40, speed=210, sparks=12, smoke=4, tint=Color(135, 238, 98)}
local heavy = {size=64, speed=255, sparks=16, smoke=5, tint=Color(86, 200, 255)}
local hopper = {size=232, speed=410, sparks=24, smoke=7, tint=Color(255, 105, 42)}
local hopperCore = Vector(0, 0, 645)

function destruction.Progress(ent)
    local started = ent:GetNWFloat(startKey, -1)
    local expires = ent:GetNWFloat(endKey, -1)
    if started < 0 or expires <= started then return end
    return math.Clamp((CurTime() - started) / (expires - started), 0, 1)
end

function destruction.Opacity(progress)
    local decay = math.Clamp((progress - 0.60) / 0.40, 0, 1)
    return 1 - decay * decay
end

local function burst(origin, profile, strength)
    local emitter = ParticleEmitter(origin)
    if not emitter then return end
    for i = 1, math.floor(profile.sparks * strength) do
        local direction = VectorRand():GetNormalized()
        local particle = emitter:Add(glowPath, origin + direction * math.Rand(0, profile.size * 0.18))
        if particle then
            particle:SetVelocity(direction * math.Rand(profile.speed * 0.6, profile.speed))
            particle:SetGravity(Vector(0, 0, -360))
            particle:SetAirResistance(70)
            particle:SetDieTime(math.Rand(0.16, 0.50))
            particle:SetStartAlpha(230)
            particle:SetEndAlpha(0)
            particle:SetStartSize(math.max(1.5, profile.size * math.Rand(0.024, 0.041)))
            particle:SetEndSize(0)
            if i % 3 == 0 then
                particle:SetColor(profile.tint.r, profile.tint.g, profile.tint.b)
            else
                particle:SetColor(255, math.Rand(137, 211), 61)
            end
        end
    end
    if hasSmoke then
        for _ = 1, math.floor(profile.smoke * strength) do
            local particle = emitter:Add(smokePath, origin + VectorRand() * profile.size * 0.15)
            if particle then
                particle:SetVelocity(VectorRand() * profile.speed * 0.12 + Vector(0, 0, profile.size * 0.6))
                particle:SetAirResistance(42)
                particle:SetDieTime(math.Rand(0.48, 0.90))
                particle:SetStartAlpha(110)
                particle:SetEndAlpha(0)
                particle:SetStartSize(profile.size * 0.13)
                particle:SetEndSize(profile.size * 0.48)
                particle:SetRoll(math.Rand(0, 360))
                particle:SetRollDelta(math.Rand(-0.35, 0.35))
                particle:SetColor(57, 59, 60)
            end
        end
    end
    emitter:Finish()
end

function destruction.DrawEffects(ent, progress)
    if progress >= 1 then return end
    local class = ent:GetClass()
    local profile, origin = drone, ent:WorldSpaceCenter()
    if class == "d6_hopper" then
        profile, origin = hopper, ent:LocalToWorld(hopperCore)
    elseif class == "d6_spider_turret" then
        profile = ent:GetSpiderForm() == 2 and heavy or compact
    end
    if not ent.D6DestructionFlash and progress < 0.23 then
        ent.D6DestructionFlash = true
        burst(origin, profile, 1)
    end
    if not ent.D6DestructionVent and progress >= 0.36 and progress < 0.68 then
        ent.D6DestructionVent = true
        burst(origin, profile, 0.55)
    end
    local flash = 1 - math.Clamp(progress * 5, 0, 1)
    if flash > 0 then
        local size = profile.size * (0.45 + progress * 3)
        render.SetMaterial(glow)
        render.DrawSprite(origin, size, size, Color(255, 177, 75, 210 * flash))
    end
end

function destruction.DrawModel(ent, progress)
    local blend = render.GetBlend()
    local shade = 1 - 0.5 * math.Clamp(progress * 3, 0, 1)
    render.SetBlend(blend * destruction.Opacity(progress))
    render.SetColorModulation(shade, shade, shade)
    ent:DrawModel()
    render.SetColorModulation(1, 1, 1)
    render.SetBlend(blend)
    destruction.DrawEffects(ent, progress)
end
