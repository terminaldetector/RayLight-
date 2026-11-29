if not SERVER then return end
D6_Patterns = {}
local P = D6_Patterns
local AI = D6_EnemyAI
util.AddNetworkString("D6_ArcDischarge")
util.AddNetworkString("D6_RepairLink")
util.AddNetworkString("D6_VolleyPreview")

function P.Warn(npc, target, delay, settle)
    npc:SetNWVector("D6_ThreatAim", target)
    npc:SetNWFloat("D6_ThreatAt", CurTime() + delay)
    if settle then
        npc.D6_FireAim=target
        npc.D6_BraceUntil=CurTime()+delay
    end
    npc:EmitSound("ambient/energy/zap_loop1.wav", 68, 123)
end

function P.Launch(npc, from, direction, kind, speed, damage, art, steer, bank, plasma)
    local missile = kind == "explosive"
    local dense = art == "shot_ion"
    local radius=missile and 6 or dense and 7 or 3
    if not AI.Clear(npc,npc:GetPos(),from+direction*radius,nil,radius) then return end
    local ink = plasma and Color(101,202,248) or missile and Color(247,141,89)
        or (art == "shot_arcpulse" and Color(125,219,228) or Color(253,190,109))
    local shot=D6_Wep.FireProjectile({
        owner = npc, pos = from, dir = direction, speed = speed, swept = true,
        art = art, steer = steer, muzzleFX = true, dmgClass = kind,
        physRadius = radius, artScale = dense and 1.38 or 1.12,
        life = missile and 5 or 3, color = ink, inherit = 0, projectileTint=plasma,
        trails = {{col = ink, sw = plasma and 26 or missile and 16 or dense and 21 or 7, ew = 1, life = missile and 0.34 or 0.14}},
        onHit = function(projectile, victim, pos, normal)
            if victim == nil or not IsValid(npc) then return end
            local dtype = D6_Wep.DmgClass(kind).dmgType
            if AI.CanAttack(npc,victim) then
                D6_Wep.DirectDamage(npc, projectile, victim, damage, dtype, direction*1200)
            end
            if missile or dense then
                if not (IsValid(victim) and victim:IsNPC() and victim.D6_Variant) then
                    for _, ply in ipairs(player.GetAll()) do
                        local body=AI.PlayerBody(ply)
                        if body==victim or not AI.CanAttack(npc,body) then continue end
                        local point=body:WorldSpaceCenter()
                        local dist = point:Distance(pos)
                        if dist > 110 then continue end
                        if AI.Clear(npc,pos+normal*3,point,body) then
                            D6_Wep.DirectDamage(npc,projectile,body,damage*(1-dist/110)*0.62,dtype)
                        end
                    end
                end
            end
        end,
    })
    if IsValid(shot) then D6_Drones.Fired(npc,bank) end
    return shot
end

function P.AimVolley(npc, target, index, kind, speed, damage, art, spread, steer)
    local from = D6_Drones.Muzzle(npc, index)
    if not AI.CanSee(npc,target,from) then return end
    local point = target:WorldSpaceCenter()
    local flight = math.Clamp(point:Distance(from)/speed, 0.03, 0.64)
    point = point + target:GetVelocity()*flight*0.55
    if not AI.Clear(npc,from,point,target) then return end
    local axis = (point-from):Angle()
    local aim = (axis:Forward()+axis:Right()*(spread or 0)):GetNormalized()
    local bank=D6_Drones.PortBank(npc,index) or D6_Drones.PortBank(npc,1)
    return P.Launch(npc,from,aim,kind,speed,damage,art,steer,bank)
end

function P.Repair(npc, ally, slot, amount)
    local source=D6_Drones.Muzzle(npc,slot,npc:WorldSpaceCenter())
    local target=ally:WorldSpaceCenter()
    if util.TraceLine({start=source,endpos=target,filter={npc,ally},mask=MASK_SHOT}).Hit then return false end
    ally:SetHealth(math.min(ally:Health()+amount,ally:GetMaxHealth()))
    net.Start("D6_RepairLink",true)
    net.WriteVector(source)
    net.WriteVector(target)
    net.SendPVS(source)
    D6_Drones.Fired(npc,D6_Drones.PortBank(npc,slot))
    return true
end

function P.HomeTowards(target, strength)
    return function(projectile, position, velocity, dt)
        if not AI.CanSee(projectile:GetOwner(),target,position) then return velocity end
        local to = target:WorldSpaceCenter()+target:GetVelocity()*0.13-position
        if to:LengthSqr() < 8^2 then return velocity end
        return LerpVector(math.min(dt*strength, 1),velocity:GetNormalized(),to:GetNormalized()):GetNormalized()*velocity:Length()
    end
end

local function ready(npc, now)
    local plan = npc.D6_LockedAttack
    return (not plan or now >= plan.readyAt) and now >= (npc.D6_ActivateAttackAt or 0)
end

local recoveryMotion = {
    heavy_elite = {lateral=160,lift=67,back=64},
    arc_elite = {lateral=125,lift=184,back=50},
}

function P.RecoveryVelocity(npc, now)
    local plan = npc.D6_LockedAttack
    local spec = recoveryMotion[npc.D6_Variant]
    if not spec or not plan or now < plan.endAt or now >= plan.readyAt then return end
    local outward = (npc:GetPos()-plan.aim):GetNormalized()
    return outward*spec.back + plan.right*(plan.side*spec.lateral) - plan.up*(plan.side*spec.lift)
end

local function lanePoint(plan, horizontal, vertical)
    return plan.aim+(plan.right*horizontal+plan.up*vertical)*plan.distance
end

-- Each point is a crossing of the locked target plane. The gunners and their
-- warning markers both consume this snapshot, even if the pilot later dodges.
local function ringLanes(add, plan, wave, count, radius)
    for i=0,count-1 do
        local theta=i*math.pi*2/count
        local x,y=math.cos(theta)*radius,math.sin(theta)*radius
        if x*plan.side<=radius*.62 then add(x,y) end
    end
    if wave==1 then add(0,0) end
end

local layouts={
    enforcer=function(add,plan,wave)
        local spread=plan.rockets and .074 or .044
        local height=(wave-1.5)*(plan.overheat and .10 or .066)
        for side=-1,1,2 do add(side*.055-plan.side*spread,height) end
        return 0
    end,
    thermal=function(add,plan,wave)
        ringLanes(add,plan,wave,8,.25)
        return 3
    end,
    arcRing=function(add,plan,wave)
        ringLanes(add,plan,wave,14,.25+(wave-1)*.055)
        return 1+wave%2
    end,
    arcGrid=function(add,plan,wave)
        for column=-3,3 do
            for row=-2,2 do
                local height=row*.12
                if math.abs(height-plan.gap)>=.13 and (row+column+wave)%2==0 then
                    add(column*.105,height)
                end
            end
        end
        return 1+wave%2
    end,
    rocketRing=function(add,plan,wave)
        ringLanes(add,plan,wave,10,.28)
        return 1+(wave-1)%2
    end,
    rocketColumns=function(add,plan,wave)
        for column=-3,3 do
            if math.abs(column*.11-plan.gap)>=.14 then add(column*.11,(wave-1)*.16*plan.side) end
        end
        return 1+(wave-1)%2
    end,
    rocketLayers=function(add,plan,wave)
        local height=(wave-2)*.19
        if math.abs(height-plan.gap)<.15 then height=-plan.side*.35 end
        for column=-1,1 do add(column*.136,height) end
        return 1+(wave-1)%2
    end,
    plasma=function(add,plan,wave)
        local height=({0,-plan.side*.18,-plan.side*.34})[wave]
        for column=-2,2 do add(column*.144,height) end
        return 1
    end,
}

local function previewVolley(npc, plan, spec, origin, count, interval)
    local layout=layouts[spec.layout]
    if not layout then return end
    plan.waves,plan.slots={},{}
    net.Start("D6_VolleyPreview")
    net.WriteEntity(npc)
    net.WriteVector(origin)
    net.WriteVector(plan.aim)
    net.WriteFloat(plan.fireAt)
    net.WriteFloat(spec.windup)
    net.WriteFloat(interval)
    net.WriteBool(spec.rockets==true)
    net.WriteUInt(count,3)
    for wave=1,count do
        local points={}
        local slot=layout(function(x,y) points[#points+1]=lanePoint(plan,x,y) end,plan,wave)
        plan.waves[wave],plan.slots[wave]=points,slot
        net.WriteUInt(slot,4)
        net.WriteUInt(#points,5)
        for _,point in ipairs(points) do net.WriteVector(point) end
    end
    local viewers=RecipientFilter()
    viewers:AddPVS(origin)
    viewers:AddPVS(plan.aim)
    net.Send(viewers)
end

local function cancelVolley(npc,plan)
    npc.D6_LockedAttack,npc.D6_FireAim,npc.D6_BraceUntil=nil,nil,nil
    npc:SetNWFloat("D6_ThreatAt",0)
    npc:SetNW2Float("D6_BossRecover",0)
    if plan.waves then npc:SetNW2Float("D6_VolleyCancelled",plan.fireAt) end
    npc:StopSound("ambient/energy/zap_loop1.wav")
end

hook.Add("D6_DroneCrossedGate","D6_CancelOldVolley",function(npc)
    if npc.D6_LockedAttack then cancelVolley(npc,npc.D6_LockedAttack) end
end)

local function commit(npc, target, spec, fire)
    local now, origin = CurTime(), npc:GetPos()
    if not ready(npc, now) or not AI.CanSee(npc,target) then return end
    local aim = target:WorldSpaceCenter()
    local velocity = target.D6Vel or target.D6Velocity or target:GetVelocity()
    local lead = velocity * (spec.lead or .10)
    if lead:LengthSqr() > 150^2 then lead=lead:GetNormalized()*150 end
    if AI.Clear(npc,origin,aim+lead,target) then aim=aim+lead end
    local distance = origin:Distance(aim)
    if distance < (spec.minRange or 170) or distance > spec.range then return end

    local windup, count, interval = spec.windup, spec.count or 1, spec.interval or 0
    local duration = windup + (count-1)*interval
    if D6_Swarm.ReserveAttack and not D6_Swarm.ReserveAttack(npc,target,now,duration+.08) then return end
    local serial = (npc.D6_AttackSerial or 0) + 1
    local side = (serial+npc:EntIndex())%2 == 0 and 1 or -1
    local axis = D6_Attitude.AimFrame(aim-origin, npc:GetAngles())
    axis:RotateAroundAxis(axis:Forward(), spec.roll or 0)
    local plan = {
        aim=aim, right=axis:Right(), up=axis:Up(), distance=distance, target=target,
        side=side, gap=(spec.gap or 0)*side, fireAt=now+windup, endAt=now+duration+.08,
        readyAt=now+duration+spec.recovery, tell=spec.tell,
        rockets=spec.rockets, overheat=npc.D6_ReactorOvercharge,
    }
    npc.D6_AttackSerial, npc.D6_LockedAttack = serial, plan
    P.Warn(npc,aim,windup,true)
    npc.D6_BraceUntil=plan.endAt
    npc:SetNW2String("D6_BossTell",spec.tell)
    npc:SetNW2Vector("D6_BossTellAxis", spec.vertical and plan.up or plan.right)
    npc:SetNW2Float("D6_BossTellGap",plan.gap*distance)
    npc:SetNW2Float("D6_BossRecover",plan.readyAt)

    previewVolley(npc,plan,spec,origin,count,interval)
    npc:SetNW2Float("D6_BossFireUntil",plan.endAt)
    for wave=1,count do
        timer.Simple(windup+(wave-1)*interval,function()
            if not IsValid(npc) or npc.D6_LockedAttack~=plan then return end
            if wave==1 then npc:StopSound("ambient/energy/zap_loop1.wav") end
            if npc.D6_Dead or npc:Health()<=0 or not AI.CanAttack(npc,target)
                or not D6_Swarm.HoldsAttack(npc,target,CurTime()) then
                cancelVolley(npc,plan)
                return
            end
            fire(npc,plan,wave)
        end)
    end
    return plan
end


local function shootPoint(npc,plan,slot,aim,shot,from,bank,steer)
    from=from or D6_Drones.Muzzle(npc,slot)
    local direction=(aim-from):GetNormalized()
    if direction:Dot(npc:GetForward())<=0 or not AI.Clear(npc,from,aim,plan.target) then return end
    return P.Launch(npc,from,direction,shot.kind,shot.speed,shot.damage,
        shot.art,steer,bank or D6_Drones.PortBank(npc,slot),shot.plasma)
end

local function shootLane(npc,plan,slot,horizontal,vertical,shot,from,bank,steer)
    return shootPoint(npc,plan,slot,lanePoint(plan,horizontal,vertical),shot,from,bank,steer)
end

local function shootWave(npc,plan,wave,shot)
    local slot=plan.slots[wave]
    for _,point in ipairs(plan.waves[wave]) do shootPoint(npc,plan,slot,point,shot) end
end

local function firingSound(npc,sound,volume,pitch)
    npc:EmitSound(sound,volume,pitch)
end

local round={kind="kinetic",art="shot_kinetic",speed=1260,damage=16}
local heavyRocket={kind="explosive",art="shot_mega",speed=1040,damage=32}
local enforcerCannon={layout="enforcer",tell="lane",gap=.17,range=1500,windup=.6,count=4,interval=.115,recovery=1.5}
local enforcerRockets={layout="enforcer",rockets=true,tell="columns",gap=.2,range=1600,windup=.88,count=3,interval=.19,recovery=1.8}

function P.Enforcer(npc,target)
    local volley=(npc.D6_EnforcerVolley or 0)+1
    local rockets=volley%2==0
    local plan=commit(npc,target,rockets and enforcerRockets or enforcerCannon,function(ent,lock,wave)
        for side=-1,1,2 do
            local muzzle,bank=D6_Drones.EnforcerMuzzle(ent,rockets,wave,side)
            local point=lock.waves[wave][side<0 and 1 or 2]
            shootPoint(ent,lock,1,point,rockets and heavyRocket or round,muzzle,bank)
        end
        firingSound(ent,rockets and "weapons/rpg/rocketfire1.wav" or "weapons/ar2/ar2_fire1.wav",
            83,rockets and 91 or 84)
    end)
    if plan then npc.D6_EnforcerVolley=volley end
    return plan
end

local function discharge(npc,plan,slot,optic)
    local origin=D6_Drones.Muzzle(npc,slot)
    local dir=(plan.aim-origin):GetNormalized()
    local radius=optic and 13 or 8
    if not AI.Clear(npc,npc:GetPos(),origin+dir*radius,nil,radius) then return end
    local width=Vector(radius,radius,radius)
    local trace=D6_Wep.CombatTrace({start=origin,endpos=origin+dir*1760,mins=-width,maxs=width,filter=npc,mask=MASK_SHOT})
    if AI.CanAttack(npc,trace.Entity) then
        D6_Wep.DirectDamage(npc,npc,trace.Entity,optic and 57 or 22,DMG_ENERGYBEAM,dir*900)
    end
    net.Start("D6_ArcDischarge",true)
    net.WriteVector(origin)
    net.WriteVector(trace.HitPos)
    net.WriteBool(trace.Hit)
    net.WriteBool(optic==true)
    net.SendPAS((origin+trace.HitPos)*.5)
    D6_Drones.Fired(npc,D6_Drones.PortBank(npc,slot))
end

local arcModes = {
    {layout="thermal",tell="ring",gap=.21,range=1600,windup=.98,recovery=1.65},
    {tell="beam",range=1600,windup=.76,recovery=1.45},
    {tell="columns",gap=.22,range=1640,windup=.74,recovery=1.7},
    {tell="beam",range=1640,windup=1.08,recovery=2.1},
    {tell="lane",gap=.18,range=1640,windup=.70,count=4,interval=.095,recovery=1.65},
    {layout="arcRing",tell="ring",gap=.24,range=1640,windup=.84,count=3,interval=.27,recovery=1.6},
    {layout="arcGrid",tell="layers",vertical=true,gap=.24,range=1640,windup=.84,count=3,interval=.27,recovery=1.6},
}
local thermal={kind="energy",art="shot_ion",speed=700,damage=22}
local arc={kind="energy",art="shot_arcpulse",speed=1220,damage=14}
local arcPlasma={kind="explosive",art="shot_mega",speed=890,damage=34,plasma=true}
local rail={kind="kinetic",art="shot_kinetic",speed=3350,damage=46}
local rotary={kind="kinetic",art="shot_kinetic",speed=1820,damage=10}

local function fireArc(npc, plan, wave, mode)
    if mode==1 then
        shootWave(npc,plan,wave,thermal)
        firingSound(npc,"ambient/energy/weld2.wav",84,88)
    elseif mode==2 or mode==4 then
        if mode==4 then discharge(npc,plan,4,true)
        else discharge(npc,plan,1); discharge(npc,plan,2) end
        firingSound(npc,"ambient/energy/zap7.wav",mode==4 and 94 or 86,mode==4 and 75 or 88)
    elseif mode==3 then
        for slot=5,6 do shootLane(npc,plan,slot,(slot-5.5)*.13,-.11,arcPlasma) end
        for slot=1,2 do shootLane(npc,plan,slot,(slot-1.5)*.10,.08,arc) end
        firingSound(npc,"weapons/rpg/rocketfire1.wav",89,78)
    elseif mode==5 then
        if wave==1 then
            shootLane(npc,plan,3,0,0,rail)
            firingSound(npc,"weapons/gauss/fire1.wav",88,85)
        end
        for slot=7,8 do
            shootLane(npc,plan,slot,(slot-7.5)*.11-plan.side*.04,(wave-2)*.055,rotary)
        end
        firingSound(npc,"weapons/ar2/ar2_fire1.wav",79,92+wave*3)
    else
        local shot={kind="energy",art="shot_arcpulse",speed=680+wave*75,damage=D6_Balance.Reactor.arc_elite.wave}
        shootWave(npc,plan,wave,shot)
        firingSound(npc,"ambient/energy/zap7.wav",84,83+wave*8)
    end
end

function P.ArcOverheat(npc)
    if npc.D6_EncounterShield then return false end
    if npc.D6_ReactorOvercharge then return true end
    local health=npc:Health()
    if health<=0 or health>npc:GetMaxHealth()*.42 then return false end
    npc.D6_ReactorOvercharge=true
    npc:SetNW2Bool("D6_ReactorOvercharge",true)
    return true
end

function P.ArcElite(npc,target)
    local overheat=P.ArcOverheat(npc)
    local cycle=(overheat and (npc.D6_OverheatAttacks or 0) or (npc.D6_ArcAttack or 0))+1
    local mode=overheat and (cycle%4==0 and 4 or 6+(cycle-1)%2) or (cycle-1)%5+1
    local plan=commit(npc,target,arcModes[mode],function(ent,lock,wave)
        fireArc(ent,lock,wave,mode)
    end)
    if not plan then return end
    if overheat then npc.D6_OverheatAttacks=cycle else npc.D6_ArcAttack=mode end
    local thermalMode=mode==1 or mode==5
    npc.D6_ArcThermal=thermalMode
    npc:SetNWBool("D6_ArcThermal",thermalMode)
    npc:SetNW2Int("D6_ArcMode",mode)
    if mode==4 then npc:SetNW2Float("D6_EyeCharge",CurTime())
    elseif mode==5 then D6_Drones.Spin(npc,1.3) end
    return plan
end

local rocketModes={
    {layout="rocketColumns",tell="columns",gap=.22,range=1950,minRange=245,windup=.81,count=2,interval=.26,recovery=1.95},
    {layout="rocketRing",tell="ring",gap=.23,range=1950,minRange=245,windup=.88,count=2,interval=.30,recovery=2.15},
    {layout="rocketLayers",tell="layers",vertical=true,gap=.23,roll=24,range=1950,minRange=245,windup=.85,count=3,interval=.19,recovery=2.15},
}
local striderRocket={kind="explosive",art="shot_rocket",speed=930,damage=24}

function P.RocketStrider(npc,target)
    local mode=(npc.D6_PatternIndex or 0)%#rocketModes+1
    local plan=commit(npc,target,rocketModes[mode],function(ent,lock,wave)
        shootWave(ent,lock,wave,striderRocket)
        firingSound(ent,"weapons/rpg/rocketfire1.wav",83,83+wave*7)
    end)
    if plan then npc.D6_PatternIndex=mode end
    return plan
end

local plasmaModes={
    {layout="plasma",tell="layers",vertical=true,gap=.24,range=1760,windup=.91,count=3,interval=.31,recovery=1.87},
    {layout="plasma",tell="layers",vertical=true,gap=.24,roll=54,range=1760,windup=1.02,count=3,interval=.31,recovery=2.05},
}
local plasmaBall={kind="energy",art="shot_ion",speed=825,damage=31}

function P.PlasmaStrider(npc,target)
    local mode=(npc.D6_PatternIndex or 0)%#plasmaModes+1
    local plan=commit(npc,target,plasmaModes[mode],function(ent,lock,wave)
        shootWave(ent,lock,wave,plasmaBall)
        firingSound(ent,"ambient/energy/zap9.wav",87,76+wave*5)
    end)
    if plan then npc.D6_PatternIndex=mode end
    return plan
end

local gunship={tell="lane",gap=.16,range=1450,windup=.50,count=8,interval=.1,recovery=2.15,lead=.16}
local gunshipRound={kind="kinetic",art="shot_kinetic",speed=1690,damage=10}
function P.Gunship(npc,target)
    return commit(npc,target,gunship,function(ent,plan,wave)
        local offset=math.Remap(wave,1,gunship.count,-.105,.047)*plan.side
        shootLane(ent,plan,1,offset,math.sin(wave*.85)*.034,gunshipRound)
        firingSound(ent,"weapons/ar2/ar2_fire1.wav",76,99+wave*3)
    end)
end

local homing={tell="lane",gap=.17,range=1650,windup=.63,recovery=3.65}
local homingRocket={kind="explosive",art="shot_homing",speed=1270,damage=34}
function P.HomingElite(npc,target)
    return commit(npc,target,homing,function(ent,plan)
        if shootLane(ent,plan,1,-plan.side*.055,0,homingRocket,nil,nil,P.HomeTowards(target,.34)) then
            firingSound(ent,"weapons/rpg/rocketfire1.wav",85,95)
        end
    end)
end

local aa={tell="layers",vertical=true,gap=.24,range=1750,windup=.65,count=5,interval=.13,recovery=2.55}
local aaRocket={kind="explosive",art="shot_mega",speed=1180,damage=29}
function P.AntiAirElite(npc,target)
    return commit(npc,target,aa,function(ent,plan,wave)
        local height=(wave-1)*.085*(-plan.side)
        local across=(wave%2==0 and .054 or -.054)
        shootLane(ent,plan,1+wave%2,across,height,aaRocket)
        firingSound(ent,"weapons/rpg/rocketfire1.wav",78,86+wave*3)
    end)
end

-- Legacy actors still use VPhysics. All axes are relative to their approach
-- vector; recovery intentionally leaves the firing pose before setting up again.
function P.FlyAttack(npc,physics,spec,attack)
    local now,dt=CurTime(),math.min(FrameTime(),.05)
    local enemy,observed=AI.Observe(npc,spec.search or 3600,now)
    local plan=npc.D6_LockedAttack
    local active=plan and now<plan.readyAt
    local locked=active and now<plan.endAt
    local point=active and plan.aim or observed
    local pos=npc:GetPos()
    local wanted=vector_origin
    if point then
        local direction=point-pos
        local distance=direction:Length()
        local aim=D6_Attitude.AimFrame(direction,npc:GetAngles())
        if locked then
            if spec.strafe and now>=plan.fireAt then wanted=plan.right*spec.strafe*plan.side end
        elseif active then
            wanted=plan.right*plan.side*spec.lateral-plan.up*plan.side*spec.vertical-aim:Forward()*(spec.speed*.27)
        elseif IsValid(enemy) then
            local phase=now*spec.rate+npc:EntIndex()*.8
            local closing=math.Clamp((distance-spec.standoff)*1.45,-spec.speed,spec.speed)
            wanted=aim:Forward()*closing+aim:Right()*math.cos(phase)*spec.lateral
                +aim:Up()*math.sin(phase)*spec.vertical
        else
            wanted=AI.Investigate(npc,point,spec.speed*.48,now)
        end
        if spec.antiAir then
            wanted.z=math.Clamp(((npc.D6_GroundZ or pos.z)+70-pos.z)*1.35,-145,145)
        end
    end
    local speed=wanted:Length()
    if speed>spec.speed then wanted=wanted*(spec.speed/speed) end
    wanted=D6_Swarm.Avoid(npc,wanted,spec.hull)
    physics:SetVelocity(LerpVector(math.min(dt*(locked and 6 or 3.1),1),physics:GetVelocity(),wanted))
    D6_Attitude.Step(npc,physics,dt,spec,wanted,point,locked and 1 or active and .45 or .84)
    if not IsValid(enemy) or not ready(npc,now) or now<(npc.D6_NextAttackProbe or 0) then return end
    npc.D6_NextAttackProbe=now+.10
    local aim=observed-pos
    if aim:GetNormalized():Dot(npc:GetForward())<.55 then return end
    if not spec.antiAir or aim.z>-math.max(100,aim:Length()*.43) then attack(npc,enemy) end
end
