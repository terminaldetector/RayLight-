-- ═══════════════════════════════════════════════════════════
-- d6_modules.lua — Модульная система дронов (Stage 8)
--   Регистр модулей, D6_BuildDrone(), единый диспетчер.
--   Хелперы перенесены из d6_ai_roles.lua.
-- ═══════════════════════════════════════════════════════════
if not SERVER then return end

-- ─── Регистр модулей ─────────────────────────────────────
D6_Modules = D6_Modules or {}

function D6_RegisterModule(name, def)
    assert(type(name) == "string", "D6_RegisterModule: name must be string")
    local VALID_SLOTS = { primaryL=true, primaryR=true, utility=true, core=true }
    assert(VALID_SLOTS[def.slot], "D6_RegisterModule: invalid slot '" .. tostring(def.slot) .. "'")
    D6_Modules[name] = def
end

-- ─── Shared helpers (moved from d6_ai_roles.lua) ─────────
local _D6ModCache  = {}
local _D6ModCacheT = 0

local function RefreshModCache()
    local ct = CurTime()
    if ct - _D6ModCacheT > 0.10 then
        _D6ModCache  = D6_Actors.GetAll()
        _D6ModCacheT = ct
    end
end

local function RolePhys(npc)
    local ph = npc:GetPhysicsObject()
    return IsValid(ph) and ph or nil
end

-- Lerp6 replaced by D6_FlightControl below; kept for reference only.
-- local function Lerp6(phys, target)
--     phys:SetVelocity(LerpVector(FrameTime() * 5, phys:GetVelocity(), target))
-- end

local function BulletHit(_, tr, _)
    if tr.Hit then
        local ef = EffectData()
        ef:SetOrigin(tr.HitPos); ef:SetNormal(tr.HitNormal); ef:SetScale(0.7)
        util.Effect("AR2Impact", ef)
    end
end

-- ─── Act 3: Flight Evolution — Stage 9-12 helpers ────────

-- Default physics profile (fallback when LOADOUT has no phys={} table).
-- Phase C: promoted legacy→physics (Stage 9-12 is now the default path),
-- + angMax clamp (Stage 10 stability).
-- Phase F: rollMul (per-axis roll authority), bankGain/bankMax (how hard the
-- class banks into turns) carry movement identity. All optional → defaults here.
local D6_DEFAULT_PHYS = {
    mass       = 80,
    spoolUp    = 8,   spoolDown = 3,
    velLerp    = 5,   maxSpeed  = 700,
    angPower   = 220, angInertia = 0.88, angSpinSup = 0.20, angMax = 400,
    rollMul    = 1.0, bankGain = 1.0, bankMax = 50,
    flightMode = "physics",
}

local function D6_ResolveOrientation(npc, aim, physics, profile, dt, now)
    local weight = (npc.D6_AI == "pressure" or npc.D6_AI == "flank") and .30 or .72
    if npc.D6_FireAim and (npc.D6_BraceUntil or 0) > now then
        aim, weight = npc.D6_FireAim, 1
    end
    D6_Attitude.Step(npc,physics,dt,profile,npc.D6_DesiredVel,aim,weight)
end

-- Stage 11/12: Flight controller
-- legacy mode: bit-identical Lerp6 reproduction (Phase-0 non-breaking migration)
-- physics mode: two-stage spool (ThrustCur → DesiredVel) + inertia (Vel → ThrustCur)
local function D6_FlightControl(npc, fp, phys, ft)
    local burst=npc.D6_BossBurst
    if burst and burst.expires>CurTime() and D6_ReactorBoss.Ram(npc,burst,ft) then
        phys:SetVelocity(burst.velocity)
        npc.D6_Vel=burst.velocity
        return
    end
    if burst then npc.D6_BossBurst=nil end
    if fp.flightMode == "legacy" then
        if npc.D6_DesiredVel == nil then return end
        local rate = npc.D6_DesiredVelRate or 5
        phys:SetVelocity(LerpVector(ft * rate, phys:GetVelocity(), npc.D6_DesiredVel))
        return
    end

    -- Physics mode: spool ThrustCur, apply inertia via velLerp
    if npc.D6_DesiredVel ~= nil then
        local sp = (npc.D6_DesiredVel:LengthSqr() >= npc.D6_ThrustCur:LengthSqr())
                   and fp.spoolUp or fp.spoolDown
        npc.D6_ThrustCur = LerpVector(ft * sp, npc.D6_ThrustCur, npc.D6_DesiredVel)
    else
        -- Coast: engine winds down
        npc.D6_ThrustCur = LerpVector(ft * fp.spoolDown, npc.D6_ThrustCur, Vector(0,0,0))
    end

    npc.D6_Vel = LerpVector(ft * fp.velLerp, npc.D6_Vel, npc.D6_ThrustCur)
    local speed = npc.D6_Vel:Length()
    if speed > fp.maxSpeed then npc.D6_Vel = npc.D6_Vel * (fp.maxSpeed / speed) end
    if speed > 0.5 then phys:SetVelocity(npc.D6_Vel) end
end

-- Mobile assault intent. Staging follows an observed goal, a pass locks one
-- swept direction, and recovery clears the firing lane before re-entry.
local function D6_WorkshopTime(minimum, maximum, fallback, cap)
    local low=math.Clamp(tonumber(minimum) or fallback,.05,cap)
    local high=math.Clamp(tonumber(maximum) or fallback,.05,cap)
    return math.Rand(math.min(low,high),math.max(low,high))
end

local function D6_WorkshopOrbit(run, style, now, range)
    run.orbitBegan=now
    run.orbitUntil=now+D6_WorkshopTime(style.orbitMin,style.orbitMax,.95,8)
    run.incline=math.Rand(0,math.Clamp(tonumber(style.inclMax) or .52,0,1.4))*run.above
    run.favorsPass=(tonumber(style.runMax) or .58)>0 and run.breakDistance+65<range
        and math.Rand(0,1)<math.Clamp(tonumber(style.aggression) or .85,0,1)
end

local function D6_EndPass(npc, run, now)
    if run.phase=="warn" then
        npc:SetNWFloat("D6_ThreatAt",0)
        npc:StopSound("ambient/energy/zap_loop1.wav")
    end
    if run.claimed then D6_Swarm.ReleaseAttack(npc,now) end
    run.phase,run.untilTime="recover",now+run.breakTime
    npc:SetNW2String("D6_CombatPhase","recover")
end

local function D6_CombatMotion(npc, loadout, target, point, dist, now, plan, roleFire)
    local run=npc.D6_CombatPass
    local style=npc.D6_CombatStyle
    local range=loadout.rangeMax or 600
    local speed=(loadout.speed or 500)*(style and math.Clamp(tonumber(style.spdMul) or 1,.5,1.6) or 1)
    local origin=npc:WorldSpaceCenter()
    local grouped=plan and plan.target==target and plan.count>1
    local ai=npc.D6_AI
    local mobile=ai=="pressure" or ai=="flank"
    local specialtyLocked=npc.D6_ChargePlan or (npc.D6_LockedAttack and now<npc.D6_LockedAttack.readyAt)
        or (now<(npc.D6_BraceUntil or 0)) or (ai=="support" and npc.D6_RoleState>=2)
    local eligible=IsValid(target) and not specialtyLocked and (mobile or (style and dist<=range*2.4))
        and npc.D6_RoleState~=4 and not (grouped and plan.phase=="escort") and not IsValid(npc.D6_RouteGate)
    if run and (not eligible or target~=run.target) and run.phase~="recover" then
        D6_EndPass(npc,run,now)
    end
    if run and run.phase=="recover" then
        if now<run.untilTime then
            if run.exit and not specialtyLocked then npc.D6_DesiredVel=run.exit*speed*.82 end
            return false,not specialtyLocked
        end
        npc.D6_CombatPass,run=nil,nil
        npc.D6_PassRetryAt=now+.32
    end
    if not eligible then
        npc:SetNW2String("D6_CombatPhase","")
        return false,false
    end
    if not run then
        local delta=point-origin
        local frame=grouped and plan.frame or delta:Angle()
        local seat=grouped and plan.slot or npc:EntIndex()
        local side=seat%2==0 and 1 or -1
        local above=math.floor(seat/2)%2==0 and 1 or -1
        run={phase="stage",target=target,side=side,above=above,frame=frame,
            radial=(-frame:Forward()+frame:Right()*side*.48+frame:Up()*above*.42):GetNormalized(),
            separateWindup=npc.D6_IndependentWindup, breakDistance=style and math.Clamp(tonumber(style.breakIn) or 220,80,1200) or 200,
            breakTime=style and D6_WorkshopTime(style.breakMin,style.breakMax,.88,5) or .88}
        if style then D6_WorkshopOrbit(run,style,now,range) end
        npc.D6_CombatPass=run
        npc:SetNW2String("D6_CombatPhase","stage")
    end
    if run.phase=="warn" and now>=run.untilTime then
        if D6_Swarm.HoldsAttack(npc,target,now) and D6_EnemyAI.CanSee(npc,target)
            and not D6_Swarm.Trace(npc,origin,origin+run.direction*speed*.38).Hit then
            npc:SetNWFloat("D6_ThreatAt",0)
            npc:StopSound("ambient/energy/zap_loop1.wav")
            run.phase,run.untilTime="pass",now+run.passTime
            npc:SetNW2String("D6_CombatPhase","pass")
        else
            D6_EndPass(npc,run,now)
        end
    end
    if run.phase=="pass" then
        if now>=run.untilTime or dist<run.breakDistance or not D6_Swarm.HoldsAttack(npc,target,now)
            or D6_Swarm.Trace(npc,origin,origin+run.direction*speed*.27).Hit then
            D6_EndPass(npc,run,now)
        else
            npc.D6_DesiredVel=run.direction*speed
            run.flew=true
            return D6_EnemyAI.CanSee(npc,target),true
        end
    end
    if run.phase=="recover" then
        npc.D6_DesiredVel=run.exit*speed*.82
        local kind=run.above>0 and "split_s" or "immelmann"
        local choices=npc.D6_Maneuvers
        if run.flew and D6_Attitude and now>=(npc.D6_PeelAt or 0) then
            if (not choices or choices[kind]) and D6_Attitude.StartManeuver(npc,kind,now,npc.D6_DesiredVel)
                or (not choices or choices.barrel) and D6_Attitude.StartManeuver(npc,"barrel",now,npc.D6_DesiredVel) then
                npc.D6_PeelAt=now+5.2
            end
        end
        return false,true
    elseif run.phase=="warn" then
        npc.D6_DesiredVel=vector_origin
        return false,true
    end

    if not style and run.separateWindup then return roleFire,false end
    local orbitRadius=style and math.Clamp(tonumber(style.orbitR) or 480,150,2000) or range*.86
    if style and now>=run.orbitUntil and not run.favorsPass then D6_WorkshopOrbit(run,style,now,range) end
    if style and now<run.orbitUntil then
        local frame=run.frame
        local tangent=frame:Right()*math.cos(run.incline)+frame:Up()*math.sin(run.incline)
        local angle=(now-run.orbitBegan)*speed*.66/orbitRadius*run.side
        local radial=-frame:Forward()*math.cos(angle)+tangent*math.sin(angle)
        local want=point+radial*orbitRadius-origin
        local span=want:Length()
        npc.D6_DesiredVel=span>1 and want/span*math.min(speed*.76,span*2.8) or vector_origin
        return roleFire,true
    end
    local radius=math.Clamp(orbitRadius,math.min(310,range*.79),range*.93)
    local steer=point+run.radial*radius-origin
    local length=steer:Length()
    npc.D6_DesiredVel=length>1 and steer/length*math.min(speed*.76,length*2.8) or vector_origin
    if length<=155 and dist<=range and dist>=math.max(300,run.breakDistance+65)
        and now>=(npc.D6_PassRetryAt or 0) and D6_EnemyAI.CanSee(npc,target) then
        -- Snapshot observed motion once. No retargeting the body mid-pass.
        local aim=D6_Attitude.AimFrame(point+target:GetVelocity()*.13-origin,run.frame)
        local bias=style and math.Clamp(tonumber(style.vbias) or .55,0,1) or .55
        local peel=aim:Right()*run.side*.8+aim:Up()*run.above*bias
        local attack=(aim:Forward()+peel*.25):GetNormalized()
        local duration=style and D6_WorkshopTime(style.runMin,style.runMax,.58,5) or .58
        local reach=style and math.min(speed*duration,math.max(90,dist-run.breakDistance)) or speed*duration
        local tr=D6_Swarm.Trace(npc,origin,origin+attack*reach)
        if not tr.Hit and D6_Swarm.ReserveAttack(npc,target,now,.27+duration+.13) then
            run.phase,run.untilTime,run.passTime="warn",now+.27,duration
            run.claimed=true
            run.direction,run.exit=attack,(peel-aim:Forward()*.55):GetNormalized()
            npc:SetNW2String("D6_CombatPhase","warn")
            D6_Patterns.Warn(npc,point,.27,false)
        end
        npc.D6_PassRetryAt=now+.07
    end
    return false,true
end

local function D6_Incoming(npc, origin)
    local lo,hi=D6_Swarm.Bounds(npc)
    local extents=(hi-lo)*.5
    local ownVelocity=npc:GetVelocity()
    local earliest,threat=.42,nil
    for _,shot in ipairs(ents.FindInSphere(origin,1150)) do
        if not shot.D6_IsProjectile then continue end
        local owner=shot:GetOwner()
        if not D6_EnemyAI.CanAttack(npc,owner) then continue end
        local from,velocity,radius=D6_Wep.ProjectileMotion(shot)
        if not velocity then continue end
        local offset=from-origin
        local relative=velocity-ownVelocity
        local speedSqr=relative:LengthSqr()
        if speedSqr<300^2 then continue end
        local time=-offset:Dot(relative)/speedSqr
        if time<.11 or time>=earliest then continue end
        local miss=offset+relative*time
        local margin=radius+21
        if math.abs(miss.x)>extents.x+margin or math.abs(miss.y)>extents.y+margin
            or math.abs(miss.z)>extents.z+margin then continue end
        if D6_EnemyAI.Clear(npc,from,from+velocity*time,npc,radius) then
            earliest,threat=time,relative
        end
    end
    return threat
end

-- Defensive impulse is reserved for a real approaching hostile projectile.
-- Choose a free corridor across its axis, telegraph, and commit one short
-- velocity intent through the same flight controller as every other action.
local function D6_Dodge(npc, loadout, now)
    local dodge=npc.D6_DodgeIntent
    if dodge and now>=dodge.untilTime then
        npc.D6_DodgeIntent,dodge=nil,nil
        npc:SetNW2String("D6_Evasion","")
    end
    if dodge then
        if now>=dodge.start then
            if not dodge.started then
                dodge.started=true
                npc:SetNW2String("D6_Evasion","dodge")
                if D6_Attitude then D6_Attitude.StartManeuver(npc,"banked_dodge",now,dodge.velocity) end
            end
            npc.D6_DesiredVel,npc.D6_DesiredVelRate=dodge.velocity,12
        else
            npc.D6_DesiredVel=(npc.D6_DesiredVel or vector_origin)*.45
        end
        return true
    end
    local ai=npc.D6_AI
    local pass=npc.D6_CombatPass
    local intercept=npc.D6_Intercept
    if ai=="anchor" or ai=="standoff" or (now<(npc.D6_BraceUntil or 0))
        or IsValid(npc.D6_RouteGate) or (pass and (pass.phase=="pass" or pass.phase=="warn"))
        or (intercept and (intercept.phase=="pass" or intercept.phase=="windup"))
        or now<(npc.D6_DodgeAt or 0) then return false end
    npc.D6_DodgeAt=now+.068
    local origin=npc:WorldSpaceCenter()
    local incoming=D6_Incoming(npc,origin)
    if not incoming then return false end
    local axis=incoming:Angle()
    local speed=math.min((loadout.speed or 500)*1.24,960)
    local side=npc:EntIndex()%2==0 and 1 or -1
    for _,offset in ipairs({axis:Right()*side+axis:Up()*.68,-axis:Right()*side+axis:Up()*.55,
        axis:Up(),-axis:Up()}) do
        local direction=offset:GetNormalized()
        if D6_Swarm.Trace(npc,origin,origin+direction*speed*.43).Hit then continue end
        npc.D6_DodgeIntent={start=now+.13,untilTime=now+.49,velocity=direction*speed}
        npc.D6_DodgeAt=now+2.35
        npc:SetNW2String("D6_Evasion","warn")
        npc:EmitSound("npc/scanner/scanner_alert1.wav",61,130)
        npc.D6_DesiredVel=(npc.D6_DesiredVel or vector_origin)*.45
        return true
    end
    return false
end

-- ─── Модули ───────────────────────────────────────────────

D6_RegisterModule("EnforcerBattery", {
    slot = "primaryL", energyCost = 19, cooldown = 3.9, range = 1450, patternManaged = true,
    OnFire = function(npc, target) return D6_Patterns.Enforcer(npc, target) end,
})

D6_RegisterModule("ArcBattery", {
    slot = "primaryL", energyCost = 23, cooldown = 4.6, range = 1510, patternManaged = true,
    OnFire = function(npc, target) return D6_Patterns.ArcElite(npc,target) end,
})

local function fireFromModule(npc, target, ctx, kind, speed, damage, art, spread, soundName, steer)
    local socket = ctx.slot == "primaryR" and 2 or 1
    if D6_Patterns.AimVolley(npc,target,socket,kind,speed,damage,art,spread,steer) then
        npc:EmitSound(soundName, 74, socket == 1 and 102 or 111)
    end
end

D6_RegisterModule("Pulsar", {
    slot = "primaryL", energyCost = 3, cooldown = .36, range = 950,
    OnFire = function(npc,target,ctx)
        fireFromModule(npc,target,ctx,"kinetic",1480,12,nil,ctx.slot=="primaryR" and .035 or 0,"weapons/ar2/ar2_fire1.wav")
    end,
})
D6_RegisterModule("Laser", {
    slot = "primaryL", energyCost = 3, cooldown = .41, range = 1020,
    OnFire = function(npc,target,ctx)
        fireFromModule(npc,target,ctx,"energy",1710,14,"shot_arcpulse",0,"weapons/irifle/irifle_fire2.wav")
    end,
})
D6_RegisterModule("Missile", {
    slot = "primaryR", energyCost = 18, cooldown = 2.71, range = 2500, ownWindup = true,
    OnFire = function(npc,target,ctx)
        D6_Patterns.Warn(npc,target:WorldSpaceCenter(),.57,true)
        timer.Simple(.57,function()
            if not IsValid(npc) or npc:Health() <= 0 then return end
            npc:StopSound("ambient/energy/zap_loop1.wav")
            if not D6_EnemyAI.CanSee(npc,target) or not D6_Swarm.HoldsAttack(npc,target,CurTime()) then return end
            fireFromModule(npc,target,ctx,"explosive",1100,32,"shot_homing",.07,"weapons/rpg/rocketfire1.wav",D6_Patterns.HomeTowards(target,1.1))
        end)
    end,
})
D6_RegisterModule("ComBall", {
    slot = "primaryR", energyCost = 27, cooldown = 3.47, range = 1175,
    OnFire = function(npc,target,ctx)
        fireFromModule(npc,target,ctx,"energy",950,40,"shot_ion",0,"ambient/energy/zap5.wav")
    end,
})

local function repairCandidates(npc,radius)
    local source=D6_Drones.Get(npc)
    local candidates={}
    for _,ally in ipairs(ents.FindInSphere(npc:GetPos(),radius)) do
        if not IsValid(ally) or ally==npc or not ally.D6_Variant or ally.D6_Dead or ally:Health()<=0 then continue end
        local art=D6_Drones.Get(ally)
        if not art or (source and art.faction~=source.faction) then continue end
        local damage=1-ally:Health()/math.max(1,ally:GetMaxHealth())
        if damage>0 then candidates[#candidates+1]={unit=ally,damage=damage} end
    end
    table.sort(candidates,function(a,b)
        if a.damage~=b.damage then return a.damage>b.damage end
        return a.unit:EntIndex()<b.unit:EntIndex()
    end)
    return candidates
end

-- REPAIRBEAM — лечит союзников в радиусе
D6_RegisterModule("RepairBeam", {
    slot = "utility", energyCost = 0, cooldown = 0, range = 0, passive = true,
    Think = function(npc, ctx)
        if CurTime() < (npc.D6_NextHeal or 0) then return end
        local lo       = npc.D6_Loadout or {}
        local interval = lo.healInterval or 0.5
        local radius   = lo.healRadius   or 300
        local amt      = lo.healAmt      or 4
        npc.D6_NextHeal = CurTime() + interval
        local slot=(npc.D6_RepairPort or 0)%2+1
        for _, candidate in ipairs(repairCandidates(npc,radius)) do
            if D6_Patterns.Repair(npc,candidate.unit,slot,amt) then npc.D6_RepairPort=slot;break end
        end
    end,
})

-- SHIELDGENERATOR — регенерирует щит дрона (core, Think-based)
D6_RegisterModule("ShieldGenerator", {
    slot = "core", energyCost = 0, cooldown = 0, range = 0, passive = true,
    Think = function(npc, ctx)
        if npc.D6_Shield == nil or npc.D6_ShieldMax == nil then return end
        local last = npc.D6_ShieldLastHit or 0
        if (CurTime() - last) < 3 then return end
        if npc.D6_Shield < npc.D6_ShieldMax then
            npc.D6_Shield = math.min(npc.D6_ShieldMax, npc.D6_Shield + 8 * FrameTime())
        end
    end,
})

-- GRAVITYUNIT — гравитационный толчок (utility)
D6_RegisterModule("GravityUnit", {
    slot = "utility", energyCost = 15, cooldown = 3.0, range = 600,
    OnFire = function(npc, target, ctx)
        local myPos = npc:GetPos()
        local dir   = (target:GetPos() - myPos):GetNormalized()
        target:SetVelocity(-dir * 800 + Vector(0, 0, 200))
        local ef = EffectData(); ef:SetOrigin(target:GetPos()); ef:SetScale(3)
        util.Effect("cball_bounce", ef)
        npc:EmitSound("weapons/physcannon/superphys_launch1.wav", 85, 80)
    end,
})

-- ─── D6_BuildDrone ────────────────────────────────────────
-- loadout = {
--   ai, slots={primaryL,primaryR,utility,core}, hp, scale, color, speed,
--   rangeMin, rangeMax, retreatHP, retreatDist, chargeDist, chargeCD, chargeDur, chargeSpeed,
--   healRadius, healAmt, healInterval,
--   shield, shieldMax, armor, armorMax, resist={kinetic,energy,explosive}
-- }
function D6_BuildDrone(loadout, pos, targetPly)
    -- NPC Workshop: базовая сущность настраивается профилем
    local npc = D6_Actors.Create(loadout.entity)
    if not IsValid(npc) then return nil end

    npc:SetPos(pos)
    npc:Spawn()
    npc:Activate()

    -- NPC Workshop: кастомная модель/скин/бодигруппы (опционально)
    if loadout.model and loadout.model ~= ""
        and util.IsValidModel(loadout.model) then
        npc:SetModel(loadout.model)
    end
    if loadout.skin then npc:SetSkin(loadout.skin) end
    if istable(loadout.bodygroups) then
        for grp, val in pairs(loadout.bodygroups) do
            npc:SetBodygroup(tonumber(grp) or 0, val)
        end
    end

    -- Поведение и состояние
    npc.D6_AI        = loadout.ai
    npc.D6_Loadout   = loadout
    npc.D6_RoleState = 1
    npc.D6_NextAttack = CurTime() + 1
    npc.D6_NextHeal   = CurTime() + (loadout.healInterval or 0.5)
    npc.D6_ChargeCD   = 0
    npc.D6_ChargeOn   = false

    -- Визуал
    npc:SetRenderMode(RENDERMODE_TRANSCOLOR)
    npc:SetColor(loadout.color or Color(200, 200, 200))
    npc:SetModelScale(loadout.scale or 1.0, 0)
    -- NPC Workshop: collisionScale масштабирует хитбокс отдельно от модели
    if loadout.hull then
        local hull = loadout.hull
        local mins = Vector(-hull.radius, -hull.radius, -hull.below)
        local maxs = Vector(hull.radius, hull.radius, hull.above)
        npc:PhysicsInitBox(mins, maxs)
        npc:SetMoveType(MOVETYPE_VPHYSICS)
        npc:SetSolid(SOLID_VPHYSICS)
        npc:SetCollisionBounds(mins/loadout.scale, maxs/loadout.scale)
        D6_Wep.RegisterEnforcerHull(npc,hull)
    else
        local size = math.floor(12 * (loadout.scale or 1.0) * (loadout.collisionScale or 1.0))
        local mins = Vector(-size, -size, math.floor(-size * 0.8))
        local maxs = Vector(size, size, math.floor(size * 1.4))
        if npc:GetClass() == D6_Actors.Class then
            -- SetCollisionBounds alone does not resize a SOLID_VPHYSICS body.
            -- The procedural chassis owns its actual box; native Workshop NPCs
            -- retain their existing collision setup below.
            npc:PhysicsInitBox(mins, maxs)
            npc:SetMoveType(MOVETYPE_VPHYSICS)
            npc:SetSolid(SOLID_VPHYSICS)
            npc:SetCollisionBounds(mins/(loadout.scale or 1), maxs/(loadout.scale or 1))
            -- Scripted weapon traces also use the physical hull. The native
            -- point trace can hit the narrower fallback model on a Lua NPC.
            D6_Wep.RegisterEnforcerHull(npc, {scale=1, parts={{{mins:Unpack()},{maxs:Unpack()}}}})
        else
            npc:SetCollisionBounds(mins, maxs)
        end
    end
    npc:SetMaxHealth(loadout.hp or 100)
    npc:SetHealth(loadout.hp or 100)

    -- NPC Workshop: персональные переопределения (фолбэк — прежние
    -- константы; без профиля поведение байт-в-байт прежнее)
    npc.D6_CombatStyle = istable(loadout.combat) and loadout.combat or nil
    npc.D6_Maneuvers   = loadout.maneuvers   -- → фильтр barrel/split_s/immelmann
    npc.D6_Swarm       = loadout.swarm       -- → веса boids (d6_ai.lua)
    npc.D6_SwarmExclude = istable(loadout.swarm) and loadout.swarm.exclude or nil
    npc.D6_NavGroups   = loadout.nav         -- → группы маршрутов nav-графа

    -- Враждебность
    if IsValid(targetPly) then
        npc:AddEntityRelationship(targetPly, D_HT, 99)
    else
        for _, ply in ipairs(player.GetAll()) do
            if IsValid(ply) then npc:AddEntityRelationship(ply, D_HT, 99) end
        end
    end

    -- Защитные слои (Stage 7, D6_DroneDefense)
    npc.D6_Shield       = loadout.shield    or 0
    npc.D6_ShieldMax    = loadout.shieldMax or 0
    npc.D6_Armor        = loadout.armor     or 0
    npc.D6_ArmorMax     = loadout.armorMax  or 0
    npc.D6_ShieldLastHit = 0
    npc.D6_Resist       = loadout.resist    or { kinetic=0, energy=0, explosive=0 }

    -- Модульная энергия (отдельно от пула игрока)
    npc.D6_ModEnergyMax = 100
    npc.D6_ModEnergy    = 100

    -- Привязка модулей по слотам
    npc.D6_Modules = {}
    local slots = loadout.slots or {}
    for slot, modName in pairs(slots) do
        local def=modName and D6_Modules[modName]
        if def then
            if def.patternManaged or def.ownWindup then npc.D6_IndependentWindup=true end
            npc.D6_Modules[slot] = {
                def          = def,
                name         = modName,
                lastFire     = 0,
                disabledUntil = nil,
            }
        end
    end

    -- ── Act 3: Flight Evolution fields ───────────────────────
    local fp = loadout.phys or D6_DEFAULT_PHYS
    npc.D6_PhysProfile    = fp
    npc.D6_BodyAng        = Angle(npc:GetAngles())
    npc.D6_Vel            = Vector(0, 0, 0)
    npc.D6_ThrustCur      = Vector(0, 0, 0)
    npc.D6_DesiredVel     = nil
    npc.D6_DesiredVelRate = 5
    -- Stage 12.7: nav-graph patrol state
    npc.D6_NavPath        = nil
    npc.D6_PathIdx        = nil
    local bp = RolePhys(npc)
    if bp then
        bp:SetMass(fp.mass or D6_DEFAULT_PHYS.mass)
        bp:EnableGravity(false)
    end

    return npc
end

-- ─── Поведения (движение + машина состояний) ─────────────
local D6_RunBehavior = {}

-- PRESSURE (assault): PATROL/APPROACH/ATTACK/RETREAT
D6_RunBehavior["pressure"] = function(npc, phys, loadout, target, dist, ct)
    local state  = npc.D6_RoleState
    local hpFrac = npc:Health() / math.max(npc:GetMaxHealth(), 1)
    local rHP    = loadout.retreatHP or 0.3
    local rMax   = loadout.rangeMax  or 600
    local spd    = loadout.speed     or 500

    if state == 1 then
        if IsValid(target) and dist < 2000 then state = 2 end
    elseif state == 2 then
        if not IsValid(target) then state = 1
        elseif dist < rMax then state = 3
        elseif hpFrac < rHP then state = 4 end
    elseif state == 3 then
        if not IsValid(target) then state = 1
        elseif dist < 300 or hpFrac < rHP then state = 4
        elseif dist > rMax * 1.4 then state = 2 end
    elseif state == 4 then
        if not IsValid(target) or (dist > 700 and hpFrac > 0.5) then state = 2 end
    end
    npc.D6_RoleState = state

    if IsValid(target) then
        local dir  = (target:GetPos() - npc:GetPos()):GetNormalized()
        if state == 2 then
            npc.D6_DesiredVel = dir * spd
        elseif state == 3 then
            local perp = dir:Cross(Vector(0, 0, 1)):GetNormalized()
            npc.D6_DesiredVel = (dir * 0.3 + perp * 0.7):GetNormalized() * spd
        elseif state == 4 then
            npc.D6_DesiredVel = -dir * spd
        end
    end
    return state == 3
end

-- FLANK (interceptor): PATROL/APPROACH(перпендикулярно)/ATTACK(страйф)
D6_RunBehavior["flank"] = function(npc, phys, loadout, target, dist, ct)
    local state = npc.D6_RoleState
    local rMax  = loadout.rangeMax or 500
    local spd   = loadout.speed    or 750

    if state == 1 then
        if IsValid(target) and dist < 2000 then state = 2 end
    elseif state == 2 then
        if not IsValid(target) then state = 1
        elseif dist < rMax then state = 3 end
    elseif state == 3 then
        if not IsValid(target) then state = 1
        elseif dist > rMax * 1.5 then state = 2 end
    end
    npc.D6_RoleState = state

    if IsValid(target) then
        local dir  = (target:GetPos() - npc:GetPos()):GetNormalized()
        local perp = dir:Cross(Vector(0, 0, 1)):GetNormalized()
        if state == 2 then
            npc.D6_DesiredVel = (dir * 0.5 + perp * 0.5):GetNormalized() * spd
        elseif state == 3 then
            npc.D6_DesiredVel = perp * spd
        end
    end
    return state == 3
end

-- STANDOFF: hold a firing lane, then shift briefly after the salvo.
D6_RunBehavior["standoff"] = function(npc, phys, loadout, target, dist, ct)
    if not IsValid(target) then npc.D6_RoleState=1; return false end
    local rMin=loadout.rangeMin or 1500
    local rMax=loadout.rangeMax or 2500
    local retreat=loadout.retreatDist or 800
    local speed=loadout.speed or 220
    local state=dist<retreat and 4 or dist>rMax and 2 or 3
    npc.D6_RoleState=state
    local dir=(target:WorldSpaceCenter()-npc:WorldSpaceCenter()):GetNormalized()
    if state==2 then npc.D6_DesiredVel=dir*speed
    elseif state==4 then npc.D6_DesiredVel=-dir*speed*1.3
    elseif ct<(npc.D6_RepositionUntil or 0) then
        local sign=npc:EntIndex()%2==0 and 1 or -1
        npc.D6_DesiredVel=dir:Cross(vector_up):GetNormalized()*speed*.58*sign
    elseif dist<rMin then
        npc.D6_DesiredVel=-dir*speed*.28
    end
    return state==3
end

-- SUPPORT: repair an injured wingmate, with an escape route when threatened.
D6_RunBehavior["support"] = function(npc, phys, loadout, target, dist, ct)
    local radius=loadout.healRadius or 300
    local speed=loadout.speed or 280
    if IsValid(target) and dist<470 then
        local dir=(target:WorldSpaceCenter()-npc:WorldSpaceCenter()):GetNormalized()
        npc.D6_DesiredVel=-dir*speed
        npc.D6_RoleState=4
        return false
    end
    if ct>=(npc.D6_RepairSeekAt or 0) then
        local candidate=repairCandidates(npc,math.max(950,radius*3))[1]
        npc.D6_RepairTarget=candidate and candidate.unit or nil
        npc.D6_RepairSeekAt=ct+.36
    end
    local plan=D6_Swarm.GetPlan(npc)
    local ally=npc.D6_RepairTarget
    if not IsValid(ally) and plan and plan.leader~=npc and IsValid(plan.leader) then
        ally=plan.leader
    end
    npc.D6_RoleState=IsValid(ally) and 2 or 1
    if IsValid(ally) then
        local point=ally:WorldSpaceCenter()
        if point:DistToSqr(npc:WorldSpaceCenter())>(radius*.71)^2
            or not D6_EnemyAI.Clear(npc,npc:WorldSpaceCenter(),point,ally) then
            npc.D6_DesiredVel=D6_EnemyAI.Investigate(npc,point,speed*.66,ct)
        end
    end
    return false
end

-- ANCHOR: a target-visible, announced charge along one swept corridor.
D6_RunBehavior["anchor"] = function(npc, phys, loadout, target, dist, ct)
    local rMax=loadout.rangeMax or 900
    local speed=loadout.speed or 200
    local plan=npc.D6_ChargePlan
    local origin=npc:WorldSpaceCenter()
    local pass=npc.D6_CombatPass
    if pass and (pass.phase=="warn" or pass.phase=="pass") then
        npc.D6_RoleState=3
        return true
    end
    if plan then
        npc.D6_RoleState=4
        if ct<plan.launchAt and IsValid(target) and target==plan.target and D6_EnemyAI.CanSee(npc,target) then
            return false
        end
        local swept=D6_Swarm.Trace(npc,origin,origin+plan.direction*math.max(65,plan.speed*.17))
        if ct<plan.endAt and ct>=plan.launchAt and D6_Swarm.HoldsAttack(npc,plan.target,ct)
            and (not swept.Hit or swept.Entity==plan.target) then
            if not npc.D6_ChargeOn then
                npc:SetNWFloat("D6_ThreatAt",0)
                npc:StopSound("ambient/energy/zap_loop1.wav")
                npc.D6_ChargeOn=true
            end
            npc.D6_DesiredVelRate=8
            npc.D6_DesiredVel=plan.direction*plan.speed
            return false
        end
        local flew=npc.D6_ChargeOn
        npc.D6_ChargePlan,npc.D6_ChargeOn=nil,false
        npc.D6_ChargeCD=ct+(loadout.chargeCD or 8)
        npc.D6_ChargeRecover=ct+.58
        D6_Swarm.ReleaseAttack(npc,ct)
        npc:SetNWFloat("D6_ThreatAt",0)
        npc:StopSound("ambient/energy/zap_loop1.wav")
        if flew then
            local struck=false
            for _,foe in ipairs(ents.FindInSphere(origin,100)) do
                if D6_EnemyAI.CanSee(npc,foe,origin) then
                    D6_Wep.DirectDamage(npc,npc,foe,80,DMG_BLAST)
                    struck=true
                end
            end
            if struck then npc:EmitSound("ambient/explosions/explode_1.wav",80,110) end
        end
        return false
    end
    if ct<(npc.D6_ChargeRecover or 0) or (npc.D6_LockedAttack and ct<npc.D6_LockedAttack.readyAt) then
        npc.D6_RoleState=4
        return false
    end
    if not IsValid(target) then npc.D6_RoleState=1; return false end
    local dir=(target:WorldSpaceCenter()-origin):GetNormalized()
    if dist>rMax then
        npc.D6_RoleState=2
        npc.D6_DesiredVel=dir*speed
        return false
    end
    if dist<(loadout.chargeDist or 600) and ct>(npc.D6_ChargeCD or 0)
        and ct>=(npc.D6_ChargeProbeAt or 0) and D6_EnemyAI.CanSee(npc,target) then
        npc.D6_ChargeProbeAt=ct+.13
        local windup,duration=.32,loadout.chargeDur or .4
        local dashSpeed=loadout.chargeSpeed or 900
        local path=D6_Swarm.Trace(npc,origin,origin+dir*dashSpeed*duration)
        if (not path.Hit or path.Entity==target) and D6_Swarm.ReserveAttack(npc,target,ct,windup+duration+.13) then
            npc.D6_RoleState=4
            npc.D6_ChargePlan={target=target,direction=dir,speed=dashSpeed,launchAt=ct+windup,endAt=ct+windup+duration}
            D6_Patterns.Warn(npc,target:WorldSpaceCenter(),windup,false)
            return false
        end
    end
    npc.D6_RoleState=3
    return true
end

hook.Add("D6_DroneCrossedGate","D6_ModularTransit",function(npc)
    if not npc.D6_AI then return end
    npc.D6_CombatPass,npc.D6_ChargePlan,npc.D6_DodgeIntent=nil,nil,nil
    npc.D6_ChargeOn=false
    npc.D6_ChargeRecover=CurTime()+.46
    npc.D6_PassRetryAt=CurTime()+.46
    npc.D6_FireAim,npc.D6_BraceUntil=nil,nil
    npc:SetNWFloat("D6_ThreatAt",0)
    npc:SetNW2String("D6_CombatPhase","")
    npc:SetNW2String("D6_Evasion","")
    npc:StopSound("ambient/energy/zap_loop1.wav")
end)

-- ─── Единый диспетчер ────────────────────────────────────
hook.Add("Think", "D6_RoleDispatch", function()
    RefreshModCache()
    local ct = CurTime()
    local ft = FrameTime()
    if ft <= 0 then return end

    for _, npc in ipairs(_D6ModCache) do
        if not IsValid(npc) or npc.D6_Dead or npc:Health() <= 0 or not npc.D6_AI then continue end
        local phys = RolePhys(npc)
        if not phys then continue end

        local loadout = npc.D6_Loadout or {}
        local plan = D6_Swarm.GetPlan(npc)
        local escort=plan and plan.leader~=npc and plan.phase=="escort"
        local interceptor=npc.D6_AI=="flank" and loadout.intercept and not escort
        local myPos   = npc:GetPos()
        local scanDist = math.max(loadout.rangeMax or 900, 900) * 2
        local target,observed=D6_EnemyAI.Observe(npc,scanDist,ct)
        local dist=observed and myPos:Distance(observed) or scanDist
        if npc.D6_Variant=="arc_elite" and ct>=(npc.D6_BankUpdate or 0) then
            local lock=npc.D6_LockedAttack
            local aim=lock and ct<lock.endAt and lock.aim
                or (IsValid(target) and observed+target:GetVelocity()*.075)
            if aim then
                npc.D6_BankUpdate=ct+.056
                D6_Drones.TrackBanks(npc,aim,.056)
            end
        end

        -- Reset per-tick movement intent (behavior will set if actively moving)
        npc.D6_DesiredVel     = nil
        npc.D6_DesiredVelRate = 5

        local behavior = D6_RunBehavior[npc.D6_AI]
        local inAttack
        if interceptor then
            inAttack = D6_RunInterceptor(npc, loadout, target, ct, observed)
        else
            if npc.D6_Intercept then D6_RunInterceptor(npc, loadout, nil, ct) end
            inAttack = behavior and behavior(npc, phys, loadout, target, dist, ct) or false
        end
        if not IsValid(target) and observed and not npc.D6_DesiredVel and npc.D6_AI~="support"
            and ct>=(npc.D6_ChargeRecover or 0) then
            npc.D6_RoleState=2
            npc.D6_DesiredVel=D6_EnemyAI.Investigate(npc,observed,(loadout.speed or 400)*.58,ct)
        end

        local fp = npc.D6_PhysProfile or D6_DEFAULT_PHYS

        -- Stage 12.7: nav-graph patrol when idle (state 1, no player in range).
        -- Uses D6_NavFindPath / D6_PathFollow from d6_nav.lua; both are safe no-ops
        -- when D6_NavGraph has no nodes (map has no d6_nav_node entities).
        if npc.D6_RoleState == 1 and not IsValid(target) then
            if not npc.D6_NavPath then
                if table.Count(D6_NavGraph.nodes) >= 2 then
                    local wander
                    -- NPC Workshop: патрульный маршрут профиля — случайный
                    -- узел из группы nav.patrol; иначе прежнее блуждание.
                    local pgroup = istable(npc.D6_NavGroups) and npc.D6_NavGroups.patrol
                    if pgroup and pgroup ~= "" then
                        local pool = {}
                        for _, node in pairs(D6_NavGraph.nodes) do
                            if node.group == pgroup then pool[#pool + 1] = node.pos end
                        end
                        if #pool > 0 then wander = pool[math.random(#pool)] end
                    end
                    wander = wander or myPos + Vector(
                        math.Rand(-800, 800), math.Rand(-800, 800), math.Rand(-200, 200))
                    local path = D6_NavFindPath(myPos, wander, npc)
                    if path then
                        npc.D6_NavPath = path
                        npc.D6_PathIdx = 1
                    end
                end
            end
            if npc.D6_NavPath then
                local done = D6_PathFollow(npc, npc.D6_NavPath, loadout.speed or 400)
                if done then npc.D6_NavPath = nil end
            end
        elseif npc.D6_NavPath then
            npc.D6_NavPath, npc.D6_PathIdx, npc.D6_RouteGate = nil, nil, nil  -- engaged: abandon patrol path
        end

        local hasPass
        if not interceptor and (npc.D6_AI=="pressure" or npc.D6_AI=="flank" or npc.D6_CombatStyle) then
            local canPass
            canPass,hasPass=D6_CombatMotion(npc,loadout,target,observed,dist,ct,plan,inAttack)
            if hasPass then inAttack=canPass end
        end
        local dodge=D6_Dodge(npc,loadout,ct)
        if dodge then inAttack=false end
        if (npc.D6_BraceUntil or 0)>ct then
            npc.D6_DesiredVel=npc.D6_Vel*.18
            npc.D6_DesiredVelRate=7
        elseif not IsValid(npc.D6_RouteGate) and D6_Patterns.RecoveryVelocity then
            npc.D6_DesiredVel=D6_Patterns.RecoveryVelocity(npc,ct) or npc.D6_DesiredVel
        end
        if D6_Attitude then
            npc.D6_DesiredVel=D6_Attitude.ManeuverVelocity(npc,npc.D6_DesiredVel,ct)
        end
        local pass=npc.D6_CombatPass
        local intercept=npc.D6_Intercept
        local fixedRoute=npc.D6_ChargeOn or (pass and pass.phase=="pass") or (intercept and intercept.phase=="pass")
        -- Fixed passes already sweep their locked corridor. Generic steering
        -- can bend free movement but cannot redirect a committed attack.
        if not IsValid(npc.D6_RouteGate) and not fixedRoute then
            local escorting=escort and (npc.D6_AI=="pressure" or npc.D6_AI=="flank")
            local idleFormation=plan and plan.count>1 and npc.D6_RoleState==1 and not npc.D6_NavPath and not interceptor
            if (escorting or idleFormation) and not dodge and not hasPass then
                npc.D6_DesiredVel=D6_Swarm.Steering(npc,npc.D6_DesiredVel,fp.maxSpeed)
            elseif npc.D6_DesiredVel then
                npc.D6_DesiredVel=D6_Swarm.Avoid(npc,npc.D6_DesiredVel)
            end
        end

        D6_ResolveOrientation(npc, IsValid(target) and observed or nil, phys, fp, ft, ct)

        -- Stages 11/12: flight controller integrates D6_Vel → physics
        D6_FlightControl(npc, fp, phys, ft)

        -- Модульный огонь и Think
        if npc.D6_Modules then
            for slot, modEntry in pairs(npc.D6_Modules) do
                if not modEntry then continue end
                -- Восстановление повреждённого модуля
                if modEntry.disabledUntil then
                    if ct >= modEntry.disabledUntil then
                        modEntry.disabledUntil = nil
                    else
                        continue
                    end
                end

                local def = modEntry.def
                if not def then continue end

                if def.Think and (def.passive or IsValid(target)) then
                    def.Think(npc, { target = target, dist = dist, ct = ct })
                end

                -- OnFire: только в фазе атаки, с кулдауном, дальностью, энергией
                if def.OnFire and inAttack and IsValid(target) and dist<=(def.range or 1000)
                    and ct>=modEntry.lastFire+(def.cooldown or 1) and D6_EnemyAI.CanSee(npc,target) then
                    local cost=def.energyCost or 0
                    if npc.D6_ModEnergy<cost then continue end
                    if pass and pass.phase=="pass" and (def.ownWindup or def.patternManaged) then continue end
                    if def.ownWindup then
                        if not D6_Swarm.ReserveAttack(npc,target,ct,1.08) then continue end
                    elseif not def.patternManaged and not D6_Swarm.AllowsFire(npc,ct,target,.66) then
                        continue
                    end
                    local accepted=def.OnFire(npc,target,{dist=dist,ct=ct,slot=slot})
                    if def.patternManaged and not accepted then continue end
                    npc.D6_ModEnergy=npc.D6_ModEnergy-cost
                    modEntry.lastFire=ct
                    if npc.D6_AI=="standoff" then npc.D6_RepositionUntil=ct+1.15 end
                end
            end
        end

        -- Реген щита дрона (базовый, если нет ShieldGenerator)
        if npc.D6_Shield ~= nil and npc.D6_ShieldMax and npc.D6_Shield < npc.D6_ShieldMax then
            local last = npc.D6_ShieldLastHit or 0
            if (ct - last) > 5 and not (npc.D6_Modules and npc.D6_Modules["core"]) then
                npc.D6_Shield = math.min(npc.D6_ShieldMax, npc.D6_Shield + 4 * ft)
            end
        end

        -- Реген модульной энергии
        local modMax = npc.D6_ModEnergyMax or 100
        if (npc.D6_ModEnergy or 0) < modMax then
            npc.D6_ModEnergy = math.min(modMax, (npc.D6_ModEnergy or 0) + 20 * ft)
        end
    end
end)

print("[D6] d6_modules.lua OK")
