if not CLIENT then return end
D6_ShotFX = {}
local FX = D6_ShotFX

local function texture(path, fallback)
    local texturePath = Material(path):GetString("$basetexture")
    return texturePath and texturePath ~= "" and texturePath or fallback
end
local glowTexture = texture("sprites/light_glow02_add","sprites/light_glow02")
local glow = CreateMaterial("d6_shot_glow_depth", "UnlitGeneric", {
    ["$basetexture"] = glowTexture, ["$additive"] = "1", ["$ignorez"] = "0",
    ["$vertexcolor"] = "1", ["$vertexalpha"] = "1",
})
local ribbon = CreateMaterial("d6_shot_ribbon_depth", "UnlitGeneric", {
    ["$basetexture"] = texture("sprites/laserbeam","sprites/laserbeam"), ["$additive"] = "1", ["$ignorez"] = "0",
    ["$vertexcolor"] = "1", ["$vertexalpha"] = "1", ["$nocull"] = "1",
})
local white = Color(255, 247, 222)
local blueWhite = Color(228, 251, 255)

local function style(color, core, width, trailLife, tail, head, muzzle, impact, sparkCount, shape)
    return {color=color, core=core, width=width, trailLife=trailLife, tail=tail,
        head=head, muzzle=muzzle, impact=impact, sparks=sparkCount, shape=shape}
end

local kinetic = style(Color(183, 224, 255), blueWhite, 2.1, .12, 98, 7, 18, 13, 3, "needle")
local shard = style(Color(255, 211, 110), white, 1.8, .092, 61, 6, 15, 10, 2, "needle")
local arc = style(Color(79, 211, 252), blueWhite, 3.1, .147, 116, 11, 22, 19, 4, "pulse")
local exotic = style(Color(185, 118, 255), blueWhite, 3.4, .15, 118, 13, 23, 21, 4, "pulse")
local rocket = style(Color(255, 129, 62), white, 4.6, .22, 156, 9, 32, 34, 5, "plume")
local heavy = style(Color(86, 236, 240), blueWhite, 5.0, .16, 143, 16, 34, 31, 6, "pulse")
local mega = style(Color(255, 145, 71), white, 6.6, .24, 186, 13, 41, 48, 7, "plume")
local hopperCore = style(Color(255, 103, 43), Color(255, 232, 161), 6.1, .16, 145, 18, 39, 32, 5, "hopper")
local hopperShard = style(Color(255, 189, 55), white, 2.5, .091, 56, 7, 0, 10, 1, "needle")

local profiles = {
    kinetic=kinetic, shot_kinetic=kinetic, shot_shard=shard,
    energy=arc, shot_energy=arc, shot_arcpulse=arc, exotic=exotic, shot_exotic=exotic, shot_ion=heavy,
    player_heavy=style(Color(255, 93, 64), Color(255, 221, 151), 5.9, .165, 143, 18, 35, 48, 7, "pulse"),
    player_bfg=style(Color(95, 255, 173), Color(226, 255, 229), 6.8, .19, 162, 21, 40, 59, 8, "pulse"),
    explosive=rocket, shot_rocket=rocket, shot_shell=rocket, shot_homing=rocket, shot_cluster=rocket, shot_mega=mega,
    hopper_core=hopperCore, hopper_shard=hopperShard,
    hopper_burst=style(Color(255, 113, 42), Color(255, 232, 161), 0, 0, 0, 0, 0, 44, 8, "burst"),
    resonator=style(Color(172, 183, 255), blueWhite, 0, 0, 0, 0, 0, 45, 6, "burst"),
    spider_compact=style(Color(137, 245, 83), Color(230, 255, 185), 2.75, .13, 108, 11, 22, 21, 4, "pulse"),
    spider_heavy=style(Color(85, 214, 253), blueWhite, 3.9, .15, 127, 14, 29, 27, 5, "pulse"),
    support_bolt=style(Color(140, 224, 171), Color(226, 255, 203), 2.15, .13, 89, 8, 16, 16, 3, "needle"),
    support_rocket=style(Color(230, 194, 109), white, 4.0, .19, 132, 8, 25, 28, 4, "plume"),
    enemy_kinetic=style(Color(255, 121, 84), white, 2.9, .13, 106, 9, 21, 15, 3, "needle"),
    enemy_arc=style(Color(108, 188, 255), blueWhite, 3.9, .14, 122, 13, 25, 22, 5, "pulse"),
    enemy_rocket=style(Color(255, 130, 69), white, 5.4, .20, 155, 12, 31, 37, 6, "plume"),
    enemy_heavy=style(Color(248, 144, 97), white, 5.7, .18, 154, 17, 36, 32, 6, "pulse"),
}

function FX.Profile(tag)
    return profiles[tag] or kinetic
end

local function tint(color, alpha)
    return Color(color.r, color.g, color.b, math.Clamp(alpha, 0, 255))
end

local function sprite(pos, size, color, alpha)
    if size <= 0.1 or alpha <= 1 then return end
    render.SetMaterial(glow)
    render.DrawSprite(pos, size, size, tint(color, alpha))
end

local function beam(from, to, width, color, alpha)
    if width <= 0.1 or alpha <= 1 or from:DistToSqr(to)<=.01 then return end
    render.SetMaterial(ribbon)
    render.DrawBeam(from, to, width, 0, 1, tint(color, alpha))
end

local function ring(pos, normal, radius, color, alpha, count)
    if radius < 0.5 or alpha <= 1 then return end
    local angle = normal:Angle()
    local right, up = angle:Right(), angle:Up()
    local last = pos + right * radius
    local lineColor = tint(color, alpha)
    for i=1,count do
        local t = i * 2 * math.pi / count
        local nextPoint = pos + (right * math.cos(t) + up * math.sin(t)) * radius
        render.DrawLine(last, nextPoint, lineColor, true)
        last = nextPoint
    end
end

local function worldRay(from, to)
    return util.TraceLine({start=from,endpos=to,mask=MASK_SOLID_BRUSHONLY})
end

local function insetWall(pos, normal)
    local tr = worldRay(pos + normal * 3, pos - normal * 12)
    if tr.HitWorld and not tr.StartSolid and tr.HitNormal:Dot(normal) > .65 then
        return tr.HitPos + normal * 1.2
    end
    return pos + normal * 1.1
end

local tails = setmetatable({}, {__mode="k"})
local function remember(ent, pos, now)
    local epoch = ent:GetNW2Int("D6_ShotTrailEpoch", 0)
    local state = tails[ent]
    if not state or state.epoch ~= epoch or now - state.at > .115
        or state.position:DistToSqr(pos) > 410^2 then
        state = {epoch=epoch,at=now,position=pos,points={}}
        tails[ent] = state
        return state
    end
    if pos:DistToSqr(state.position) < 2.5^2 then return state end
    -- Also check the short, interpolated head link before drawing it. A new
    -- position with no traversable link begins a fresh trail.
    if now - state.at >= 1/50 then
        local tr = worldRay(state.position, pos)
        if tr.Hit or tr.StartSolid then
            state.points = {}
        else
            if #state.points >= 7 then table.remove(state.points, 1) end
            state.points[#state.points+1] = {position=state.position,at=state.at}
        end
        state.position,state.at=pos,now
    end
    return state
end

function FX.DrawFlight(ent, pos, ang, style, ink, scale)
    local distance = EyePos():DistToSqr(pos)
    if distance > 2700^2 then return end
    local now = CurTime()
    local state = remember(ent, pos, now)
    local points = state.points
    local from, remaining = pos, style.tail * math.Clamp(scale, .65, 1.3)
    local headLink = state.position:DistToSqr(pos) > .25 and worldRay(state.position,pos)
    if not headLink or (not headLink.Hit and not headLink.StartSolid) then
        for i=#points+1,1,-1 do
            local p = points[i] or state
            local life = 1 - (now - p.at) / style.trailLife
            if life <= 0 or remaining <= 0 then break end
            local delta = p.position-from
            local length = delta:Length()
            if length < .25 then
                from=p.position
            else
                local to = from + delta * math.min(remaining/length, 1)
                local plume = style.shape == "plume"
                local width = scale * style.width * (plume and (.75 + (1-life)*.65) or (.35 + life*.65))
                local alpha = (plume and 137 or 173) * life
                beam(from,to,width,ink,alpha)
                if distance < 1600^2 then
                    beam(from,to,width*(plume and .36 or .38),style.core,202*life*life)
                end
                from,remaining=to,remaining-length
            end
        end
    end

    local phase = 0.9 + .1*math.sin(now * 39 + ent:EntIndex())
    local size = style.head * math.Clamp(scale,.55,1.42)
    sprite(pos, size * 1.42 * phase, ink, style.shape == "needle" and 89 or 112)
    sprite(pos, size * .48, style.core, style.shape == "plume" and 132 or 221)
    if style.shape == "hopper" and distance < 1600^2 then
        local axis = ang:Forward()
        local contact = pos - axis * 4
        if not worldRay(pos,contact).Hit then ring(contact,axis,5.7*scale,ink,138,12) end
    end
end

function FX.DrawOrdnance(ent, spec, pos, ang, ink, power)
    if not spec.state or EyePos():DistToSqr(pos)>1500^2 then return end
    local axis=ang:Up()
    local top=pos+axis*7
    if worldRay(pos,top).Hit then return end
    local ready=spec.state~="armed" or ent:GetNWBool("D6_MineArmed")
    local size=ready and 9 + power*5 or 4
    sprite(top,size,ink,ready and 112 or 45)
    sprite(top,ready and 3.2 or 1.8,white,ready and 193 or 70)
    if ready and EyePos():DistToSqr(pos)<850^2 then ring(top,axis,3.2+power*1.4,ink,78,12) end
end

local sparksAt, sparkCount = 0, 0
local function emitImpact(pos, normal, style)
    local now=CurTime()
    if now-sparksAt >= .45 then sparksAt,sparkCount=now,0 end
    if sparkCount >= 85 or EyePos():DistToSqr(pos)>1750^2 then return end
    local emitter=ParticleEmitter(pos)
    if not emitter then return end
    local spread=normal:Angle()
    local right,up=spread:Right(),spread:Up()
    local large=style.shape=="plume" or style.shape=="burst"
    local count=math.min(style.sparks,85-sparkCount)
    for i=1,count do
        local p=emitter:Add(glowTexture,pos)
        if p then
            local side = (right*math.Rand(-1,1) + up*math.Rand(-1,1)) * (large and 155 or 110)
            p:SetVelocity(normal * math.Rand(35, large and 160 or 110) + side)
            p:SetAirResistance(30)
            p:SetGravity(Vector(0,0,-160))
            p:SetCollide(true)
            p:SetBounce(.18)
            p:SetDieTime(math.Rand(.12, large and .33 or .24))
            p:SetStartSize(math.Rand(1.0, large and 3.9 or 2.55))
            p:SetEndSize(.15)
            p:SetStartAlpha(223)
            p:SetEndAlpha(0)
            local ink = i%4 == 0 and style.core or style.color
            p:SetColor(ink.r,ink.g,ink.b)
        end
    end
    if large and count >= 3 and sparkCount+count < 85 then
        local puff=emitter:Add("particle/particle_smokegrenade",pos+normal*3)
        if puff then
            puff:SetVelocity(normal*30 + Vector(0,0,16))
            puff:SetAirResistance(45)
            puff:SetCollide(true)
            puff:SetStartSize(style.impact*.17)
            puff:SetEndSize(style.impact*.51)
            puff:SetStartAlpha(style.shape=="burst" and 45 or 34)
            puff:SetEndAlpha(0)
            puff:SetDieTime(.42)
            puff:SetRoll(math.Rand(0,3))
            puff:SetColor(133,104,91)
            count=count+1
        end
    end
    sparkCount=sparkCount+count
    emitter:Finish()
end

local flashes, impacts = {}, {}
net.Receive("D6_MuzzleFX", function()
    local pos, axis, tag=net.ReadVector(),net.ReadNormal(),net.ReadString()
    if EyePos():DistToSqr(pos)>2350^2 or axis:LengthSqr()<.5 then return end
    local style=FX.Profile(tag)
    if style.muzzle<=0 then return end
    local now=CurTime()
    for i=#flashes,math.max(1,#flashes-5),-1 do
        local last=flashes[i]
        if now-last.at>.045 then break end
        if last.tag==tag and last.pos:DistToSqr(pos)<10^2 then return end
    end
    local jet=worldRay(pos, pos + axis * style.muzzle)
    if jet.StartSolid or jet.AllSolid then return end
    if #flashes>=64 then table.remove(flashes,1) end
    flashes[#flashes+1]={pos=pos,axis=axis,style=style,at=now,tag=tag,
        length=pos:Distance(jet.HitPos),life=style.shape=="needle" and .087 or .145}
end)

net.Receive("D6_ImpactFX", function()
    local pos,axis,tag=net.ReadVector(),net.ReadNormal(),net.ReadString()
    if EyePos():DistToSqr(pos)>2500^2 then return end
    local style=FX.Profile(tag)
    if axis:LengthSqr()<.5 then axis=vector_up end
    local center=insetWall(pos,axis)
    local now=CurTime()
    if #impacts>=48 then table.remove(impacts,1) end
    impacts[#impacts+1]={pos=center,axis=axis,style=style,at=now,
        life=style.shape=="needle" and .13 or style.shape=="burst" and .33 or .235}
    emitImpact(center,axis,style)
end)

hook.Add("PostDrawTranslucentRenderables","D6_ShotEvents",function(depth,sky)
    if depth or sky then return end
    local now=CurTime()
    for i=#flashes,1,-1 do
        local f=flashes[i]
        local t=(now-f.at)/f.life
        if t>=1 then
            table.remove(flashes,i)
        else
            local s,live=f.style,1-t
            local endpos=f.pos+f.axis*f.length*live
            beam(f.pos,endpos,s.width*2.1*live,s.color,169*live)
            beam(f.pos,endpos,s.width*.76*live,s.core,237*live)
            sprite(f.pos,s.muzzle*.71*live,s.color,127*live)
            sprite(f.pos,s.muzzle*.27*live,s.core,221*live)
            if s.shape~="needle" and f.length>10 then
                ring(f.pos+f.axis*math.min(f.length*.60,7+t*9),f.axis,(2+t*7)*s.width*.44,s.color,120*live,12)
            end
        end
    end
    for i=#impacts,1,-1 do
        local f=impacts[i]
        local t=(now-f.at)/f.life
        if t>=1 then
            table.remove(impacts,i)
        else
            local s,live=f.style,1-t
            local size=s.impact
            sprite(f.pos,size*(.60+t*.64),s.color,161*live*live)
            sprite(f.pos,size*.30*live,s.core,235*live)
            if s.shape~="needle" then
                ring(f.pos,f.axis,size*(.15+t*.72),s.color,176*live,16)
                if s.shape=="plume" or s.shape=="burst" then
                    ring(f.pos+f.axis*.45,f.axis,size*(.09+t*.45),s.core,123*live*live,12)
                end
            end
        end
    end
end)
