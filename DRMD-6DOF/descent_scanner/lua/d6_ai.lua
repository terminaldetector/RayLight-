if not SERVER then return end

D6_EnemyAI = {}
local AI = D6_EnemyAI

function AI.PlayerBody(ply)
    if not IsValid(ply) or not ply:IsPlayer() or not ply:Alive() or ply:InVehicle()
        or ply:GetObserverMode() ~= OBS_MODE_NONE then return end
    local spider=ply:GetNW2Entity("D6_PilotedSpider")
    if IsValid(spider) and spider.GetSpiderPilot and spider:GetSpiderPilot()==ply then
        if not spider.D6_Dead and spider:Health()>0 and not (ply.D6SpiderSession and ply.D6SpiderSession.noTarget) then return spider end
        return
    end
    if not ply:IsFlagSet(FL_NOTARGET) then return ply end
end

function AI.CanAttack(npc,target)
    if not IsValid(npc) or not npc:IsNPC() or not IsValid(target) or target==npc
        or target.D6_Dead or target:Health()<=0 then return false end
    local ply=target:IsPlayer() and target or (target.GetSpiderPilot and target:GetSpiderPilot())
    return IsValid(ply) and AI.PlayerBody(ply)==target and npc:Disposition(ply)~=D_LI
end

function AI.Clear(npc,from,to,target,radius)
    local filter=function(ent) return ent~=npc and not ent.D6_IsProjectile end
    local data={start=from,endpos=to,mask=MASK_SHOT,filter=filter}
    local trace
    if radius then
        local extents=Vector(radius,radius,radius)
        data.mins,data.maxs=-extents,extents
        trace=util.TraceHull(data)
    else
        trace=util.TraceLine(data)
    end
    return not trace.StartSolid and not trace.AllSolid and (not trace.Hit or trace.Entity==target)
end

function AI.CanSee(npc,target,from)
    return AI.CanAttack(npc,target) and AI.Clear(npc,from or npc:WorldSpaceCenter(),target:WorldSpaceCenter(),target)
end

function AI.FindVisiblePlayer(npc,origin,range)
    local best,point,limit
    limit=range^2
    for _,ply in ipairs(player.GetAll()) do
        local body=AI.PlayerBody(ply)
        if AI.CanAttack(npc,body) then
            local center=body:WorldSpaceCenter()
            local distance=origin:DistToSqr(center)
            if distance<limit and AI.Clear(npc,origin,center,body) then
                best,point,limit=body,center,distance
            end
        end
    end
    return best,point
end

-- Observation stores a position only after a real trace. A hidden pilot is
-- never used as an aim point, even while the stored position is investigated.
function AI.Observe(npc,range,now)
    local memory=npc.D6_Observation or {nextScan=0}
    npc.D6_Observation=memory
    if now>=memory.nextScan then
        memory.nextScan=now+.16
        local origin=npc:WorldSpaceCenter()
        local target,point,best
        local function consider(candidate)
            if not AI.CanAttack(npc,candidate) then return end
            local center=candidate:WorldSpaceCenter()
            local distance=center:DistToSqr(origin)
            if distance<(best or range^2) and AI.Clear(npc,origin,center,candidate) then
                target,point,best=candidate,center,distance
            end
        end
        consider(AI.PlayerBody(npc.D6_Target))
        if not target then consider(memory.target) end
        if not target then target,point=AI.FindVisiblePlayer(npc,origin,range) end
        memory.visible=target~=nil
        if target then
            memory.target,memory.point,memory.untilTime=target,point,now+1.8
        end
    end
    if memory.visible and AI.CanAttack(npc,memory.target) then return memory.target,memory.point end
    if now<(memory.untilTime or 0) and AI.CanAttack(npc,memory.target) then return nil,memory.point end
    memory.target,memory.point=nil,nil
end

function AI.Investigate(npc,point,speed,now)
    local origin=npc:WorldSpaceCenter()
    local delta=point-origin
    if delta:LengthSqr()<58^2 then return vector_origin end
    local plan=npc.D6_Investigation
    if plan and plan.point==point and now<plan.untilTime then return plan.velocity end
    local forward=delta:GetNormalized()
    local side=forward:Cross(vector_up):GetNormalized()
    if side:LengthSqr()<.1 then side=npc:GetRight() end
    local sign=npc:EntIndex()%2==0 and 1 or -1
    local extents=Vector(20,20,20)
    local distance=math.min(delta:Length(),230)
    local function clearance(direction)
        local tr=util.TraceHull({start=origin,endpos=origin+direction*distance,
            mins=-extents,maxs=extents,mask=MASK_SOLID,filter=npc})
        return not tr.StartSolid and not tr.AllSolid and tr.Fraction or 0
    end
    local direction,fraction=forward,clearance(forward)
    if fraction<.92 then
        for _,turn in ipairs({side*sign,-side*sign,vector_up}) do
            local alternative=(forward*.39+turn):GetNormalized()
            local clear=clearance(alternative)
            if clear>fraction then direction,fraction=alternative,clear end
        end
    end
    local velocity=fraction>.19 and direction*speed or vector_origin
    npc.D6_Investigation={point=point,velocity=velocity,untilTime=now+.20}
    return velocity
end

function AI.ObserveFlight(npc,physics,range,speed)
    local now=CurTime()
    local target,point=AI.Observe(npc,range,now)
    if not target then
        local desired=point and AI.Investigate(npc,point,speed,now) or vector_origin
        physics:SetVelocity(LerpVector(math.min(FrameTime()*4,1),physics:GetVelocity(),desired))
    end
    return target,point
end

function AI.Detonate(npc,origin,radius,damage)
    for _,target in ipairs(ents.FindInSphere(origin,radius)) do
        if AI.CanSee(npc,target,origin) then
            local distance=origin:Distance(target:WorldSpaceCenter())
            if distance<radius then D6_Wep.DirectDamage(npc,npc,target,damage*(1-distance/radius),DMG_BLAST) end
        end
    end
    D6_Wep.ImpactFX(origin,vector_up,"explosive")
end

local COLORS = {
    mine  = Color(255, 180, 0),
    mg    = Color(255, 40,  40),
    rpg   = Color(40,  100, 255),
    grav  = Color(160, 40,  255),
    laser = Color(0,   255, 255),
    heavy = Color(20,  20,  20),
}

local MINE_DRIFT_SPEED   = 45
local MINE_TRIGGER_DIST  = 160
local MINE_BLIP_INTERVAL = 1.2

local function SafeGetPhys(ent)
    if not IsValid(ent) then return nil end
    local ph = ent:GetPhysicsObject()
    return IsValid(ph) and ph or nil
end

function SpawnEnemyDrone(ply, class, variant, customPos)
    local npc = D6_Actors.Create(class)
    if not IsValid(npc) then return end
    if customPos then
        npc:SetPos(customPos)
    elseif IsValid(ply) then
        local tr = ply:GetEyeTrace()
        npc:SetPos(tr.HitPos + tr.HitNormal * 50)
    else
        npc:Remove()
        return
    end
    npc:Spawn()
    npc:Activate()
    D6_Session.SetVariant(npc, variant, ply)
    npc.D6_NextAttack     = CurTime()
    npc.D6_NextDodge      = CurTime() + 1
    npc.D6_NextThrow      = 0
    npc.D6_NextCatchScan  = 0
    npc.D6_PatrolTarget   = nil
    npc.D6_PatrolTimeout  = 0
    npc:SetRenderMode(RENDERMODE_TRANSCOLOR)
    npc:SetColor(COLORS[variant] or color_white)
    if variant == "mg" then
        npc:SetModelScale(1.0, 0); npc:SetMaxHealth(120); npc:SetHealth(120)
    elseif variant == "heavy" then
        -- [D6 AI] heavy теперь визуально отличим: используем dropship.mdl × 0.15
        npc:SetModel("models/combine_dropship.mdl")
        npc:SetModelScale(0.15, 0)
        npc:SetMaxHealth(450); npc:SetHealth(450)
    elseif variant == "seeker" then
        -- [D6 AI] seeker — крупнее dropship × 0.18 + фиолетовый цвет
        npc:SetModel("models/combine_dropship.mdl")
        npc:SetModelScale(0.18, 0)
        npc:SetMaxHealth(280); npc:SetHealth(280)
        npc:SetColor(Color(180, 80, 220))
    else
        npc:SetModelScale(1.4, 0); npc:SetMaxHealth(150); npc:SetHealth(150)
    end
    if IsValid(ply) then npc:AddEntityRelationship(ply, D_HT, 99) end
    return npc
end

concommand.Add("6dof_spawn_mine",  function(ply) SpawnEnemyDrone(ply, "npc_cscanner", "mine")  end)
concommand.Add("6dof_spawn_mg",    function(ply) SpawnEnemyDrone(ply, "npc_cscanner", "mg")    end)
concommand.Add("6dof_spawn_rpg",   function(ply) SpawnEnemyDrone(ply, "npc_cscanner", "rpg")   end)
concommand.Add("6dof_spawn_grav",  function(ply) SpawnEnemyDrone(ply, "npc_cscanner", "grav")  end)
concommand.Add("6dof_spawn_laser", function(ply) SpawnEnemyDrone(ply, "npc_cscanner", "laser") end)
concommand.Add("6dof_spawn_heavy", function(ply) SpawnEnemyDrone(ply, "npc_cscanner", "heavy") end)

concommand.Add("6dof_spawn_squad", function(ply)
    local tr      = ply:GetEyeTrace()
    local basePos = tr.HitPos + tr.HitNormal * 60
    local layout  = { "heavy", "mg", "mg", "rpg", "laser", "mine" }
    for i, variant in ipairs(layout) do
        local angle  = (i / #layout) * math.pi * 2
        local offset = Vector(math.sin(angle) * 120, math.cos(angle) * 120, 40)
        SpawnEnemyDrone(ply, "npc_cscanner", variant, basePos + offset)
    end
    ply:PrintMessage(HUD_PRINTTALK, "[ОТРЯД] Тактическое звено Альянса развернуто!")
end)

concommand.Add("6dof_spawn_airmine", function(ply)
    local tr       = ply:GetEyeTrace()
    local spawnPos = tr.HitPos + tr.HitNormal * 70
    if tr.HitNormal.z == 0 then spawnPos.z = spawnPos.z + 80 end
    local mine, phys = D6_Wep.Ordnance("mine_air", spawnPos, ply, {mobile = true, mass = 16, group = COLLISION_GROUP_PROJECTILE})
    if not IsValid(mine) then return end
    phys:SetDamping(8,8)
    mine.IsAirMine = true
    mine:SetNWBool("D6_MineArmed", true)
    mine.NextScan  = CurTime()
    mine.NextBlip  = CurTime()
    mine.NextDrift = CurTime()
end)

local D6_LegacyFire = {
    mg = {move=535,standoff=390,range=1150,cooldown=1.42,windup=0.22,burst=4,interval=0.104,
        kind="kinetic",speed=1460,damage=9,spread=.069,sound="weapons/ar2/ar2_fire1.wav"},
    laser = {move=640,standoff=550,range=1350,cooldown=1.76,windup=0.42,burst=3,interval=0.128,
        kind="energy",art="shot_arcpulse",speed=1710,damage=14,spread=.048,sound="weapons/irifle/irifle_fire2.wav"},
    rpg = {move=435,standoff=760,range=1710,cooldown=2.92,windup=0.62,burst=2,interval=0.23,
        kind="explosive",art="shot_homing",speed=1140,damage=29,spread=.102,sound="weapons/rpg/rocketfire1.wav"},
    heavy = {move=330,standoff=705,range=1560,cooldown=2.65,windup=0.7,burst=1,interval=0,
        kind="energy",art="shot_ion",speed=975,damage=38,spread=0,sound="ambient/energy/zap5.wav"},
}

local _D6PropCache    = {}; local _D6PropT    = 0
local _D6ScannerCache = {}; local _D6ScannerT = 0
local classicLight = {angPower=270, angMax=370, rollMul=1.35, bankGain=1.15, bankMax=44, angSpinSup=.15}
local classicHeavy = {angPower=155, angMax=220, rollMul=.65, bankGain=.65, bankMax=23, angSpinSup=.15}

local function legacyVelocity(npc,spec,aim,dist,now)
    local forward=aim:Forward()
    local side=aim:Right()*(npc:EntIndex()%2==0 and 1 or -1)
    local offset=dist-spec.standoff
    if npc.D6_Variant=="mg" then
        return forward*math.Clamp(offset*1.85,-245,spec.move)+side*72
    elseif npc.D6_Variant=="laser" then
        return forward*math.Clamp(offset*1.25,-290,400)+side*math.min(290,dist*.42)
    elseif npc.D6_Variant=="rpg" then
        local shift=now<(npc.D6_RocketShiftUntil or 0) and side*158 or vector_origin
        return forward*math.Clamp(offset*1.22,-spec.move,spec.move*.62)+shift
    end
    if math.abs(offset)<190 then return vector_origin end
    return forward*math.Clamp(offset*1.12,-120,spec.move*.8)
end

-- =========================================================
-- ГЛАВНЫЙ AI THINK
-- =========================================================
hook.Add("Think", "D6_AI_Core", function()
    if not D6_Session.IsArena() then return end
    local ct = CurTime()
    if ct - _D6PropT    > 0.12 then _D6PropCache    = ents.FindByClass("d6_ordnance");  _D6PropT    = ct end
    if ct - _D6ScannerT > 0.10 then _D6ScannerCache = D6_Actors.GetAll(); _D6ScannerT = ct end

    -- ── 1. Воздушные мины ─────────────────────────────────
    for _, mine in ipairs(_D6PropCache) do
        if not mine.IsAirMine then continue end
        if not IsValid(mine) then continue end
        local minePos = mine:GetPos()
        if ct > (mine.NextBlip or 0) then
            mine:EmitSound("buttons/button14.wav", 60, 120)
            mine.NextBlip = ct + MINE_BLIP_INTERVAL
        end
        if ct > (mine.NextDrift or 0) then
            mine.NextDrift = ct + 0.2
            local closestPly, minDist = nil, 9999999
            for _, p in ipairs(player.GetAll()) do
                if p:Alive() then
                    local d = minePos:Distance(p:GetPos())
                    if d < minDist then minDist = d; closestPly = p end
                end
            end
            if IsValid(closestPly) then
                local phys = SafeGetPhys(mine)
                if phys then
                    local driftDir = (closestPly:GetPos() - minePos):GetNormalized()
                    phys:SetVelocity(LerpVector(0.15, phys:GetVelocity(), driftDir * MINE_DRIFT_SPEED))
                end
            end
        end
        if ct > (mine.NextScan or 0) then
            mine.NextScan = ct + 0.15
            for _, ent in ipairs(ents.FindInSphere(minePos, MINE_TRIGGER_DIST)) do
                if (ent:IsPlayer() or ent:IsNPC()) and not D6_Actors.IsCombat(ent) then
                    mine:EmitSound("ambient/explosions/explode_1.wav", 90, 100)
                    local explode = ents.Create("env_explosion")
                    if IsValid(explode) then
                        explode:SetPos(minePos)
                        explode:Spawn()
                        explode:SetKeyValue("iMagnitude", "120")
                        explode:Fire("Explode", 0, 0)
                        timer.Simple(0.1, function() if IsValid(explode) then explode:Remove() end end)
                    end
                    mine:Remove()
                    break
                end
            end
        end
    end

    local dt = math.min(FrameTime(), 0.06)
    for _, npc in ipairs(_D6ScannerCache) do
        if not IsValid(npc) or npc:Health() <= 0 then continue end
        local spec = D6_LegacyFire[npc.D6_Variant]
        local body = spec and SafeGetPhys(npc)
        if not body then continue end
        local light = npc.D6_Variant=="mg" or npc.D6_Variant=="laser"
        local profile = light and classicLight or classicHeavy
        local enemy,point = AI.Observe(npc,3000,ct)
        local center = npc:WorldSpaceCenter()
        if not point then
            body:SetVelocity(LerpVector(dt*4.8,body:GetVelocity(),vector_origin))
            D6_Attitude.Step(npc,body,dt,profile,vector_origin)
            continue
        end
        local travel = point-center
        local dist = travel:Length()
        local aim = D6_Attitude.AimFrame(travel, npc.D6_ClassicAimFrame or npc:GetAngles())
        npc.D6_ClassicAimFrame = aim
        local desired = IsValid(enemy) and legacyVelocity(npc,spec,aim,dist,ct) or AI.Investigate(npc,point,spec.move*.64,ct)
        if IsValid(enemy) and ct < (npc.D6_BreakUntil or 0) then desired = desired + (npc.D6_BreakVector or vector_origin) end
        if light and IsValid(enemy) and enemy:IsPlayer() and dist<1100 and (npc.D6_BraceUntil or 0)<=ct
            and ct>(npc.D6_NextDodge or 0) and enemy:EyeAngles():Forward():Dot(-aim:Forward())>.92 then
            npc.D6_NextDodge = ct+math.Rand(1.7,2.6)
            npc.D6_BreakUntil = ct+0.26
            npc.D6_BreakVector = aim:Right()*(npc:EntIndex()%2 == 0 and 510 or -510)+aim:Up()*129
            D6_Attitude.StartManeuver(npc,"banked_dodge",ct,npc.D6_BreakVector)
        end
        if IsValid(enemy) and light then
            desired = D6_Swarm.Steering(npc, desired, spec.move)
        else
            desired = D6_Swarm.Avoid(npc,desired)
        end
        if (npc.D6_BraceUntil or 0)>ct then desired=desired*.25 end
        local aimPoint, weight = point, light and .59 or .82
        if npc.D6_FireAim and (npc.D6_BraceUntil or 0)>ct then aimPoint, weight = npc.D6_FireAim, 1 end
        D6_Attitude.Step(npc,body,dt,profile,desired,aimPoint,weight)
        body:SetVelocity(LerpVector(dt*4.8,body:GetVelocity(),desired))
        body:EnableGravity(false)
        if IsValid(enemy) and dist<=spec.range and dist>140 and ct>=(npc.D6_NextAttack or 0)
            and AI.CanSee(npc,enemy) and D6_Swarm.AllowsFire(npc,ct,enemy,spec.windup+(spec.burst-1)*spec.interval+.10) then
            npc.D6_NextAttack = ct+spec.cooldown
            if npc.D6_Variant=="rpg" then npc.D6_RocketShiftUntil=ct+spec.windup+.8 end
            D6_Patterns.Warn(npc,point,spec.windup,spec.kind=="explosive" or npc.D6_Variant=="laser")
            local burstLive=true
            for i=1,spec.burst do
                timer.Simple(spec.windup+(i-1)*spec.interval, function()
                    if not IsValid(npc) or npc:Health()<=0 or not D6_Session.IsArena() then return end
                    if i==1 then npc:StopSound("ambient/energy/zap_loop1.wav") end
                    if not burstLive then return end
                    local now=CurTime()
                    local ownsAttack=D6_Swarm.HoldsAttack(npc,enemy,now)
                    if not ownsAttack or not AI.CanSee(npc,enemy) then
                        if ownsAttack then D6_Swarm.ReleaseAttack(npc,now) end
                        burstLive=false
                        return
                    end
                    local side = i%2 == 0 and 1 or -1
                    local spread=i%3==1 and 0 or side*spec.spread
                    local steered = spec.kind == "explosive" and D6_Patterns.HomeTowards(enemy,0.83) or nil
                    if D6_Patterns.AimVolley(npc,enemy,1+(i%2),spec.kind,spec.speed,spec.damage,spec.art,spread,steered) then
                        npc:EmitSound(spec.sound, 74, 100+i*3)
                    end
                    if i==spec.burst then D6_Swarm.ReleaseAttack(npc,now) end
                end)
            end
        end
    end
end)

print("[D6] d6_ai.lua OK")
