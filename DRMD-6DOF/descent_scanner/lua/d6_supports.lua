-- Independent escorts equipped in Abaddon’s three support slots.
D6_Supports = D6_Supports or {}
local S = D6_Supports
S.MaxActive, S.Ammo, S.MaxAmmo = 3, "d6_support_cell", 6
S.Defaults = {"reflector", "bulwark", "interceptor"}
S.Order = {
    {id="reflector", name="Призма", mesh="support_reflector", model="models/drmd/support_reflector.mdl", color=Color(108,207,222),
        role="Отражение и огонь",
        description="Плавает рядом, стреляет по видимой угрозе и перенаправляет ваши выстрелы. Тяжёлый заряд усиливает очередь.",
        energy=10, cooldown=7, duration=6, ports={{16,0,0}}},
    {id="bulwark", name="Створ", mesh="support_bulwark", color=Color(131,181,217),
        role="Фронтальный щит",
        description="Разворачивает щит к угрозе. Сам выходит к видимому врагу, стреляет веером и возвращается к защите.",
        energy=14, cooldown=9, duration=3.5, ports={{18,-10,-6},{18,10,-6},{18,-10,6},{18,10,6}}},
    {id="interceptor", name="Клык", mesh="support_interceptor", color=Color(196,191,142),
        role="Перехват",
        description="Кружит рядом, сам находит врага, выходит на перехват и возвращается после очереди.",
        energy=14, cooldown=8, duration=4, ports={{24,-5,0},{24,5,0}}},
    {id="missile", name="Кассета", mesh="support_missile", color=Color(216,158,104),
        role="Управляемая ракета",
        description="Сопровождает пилота, сам захватывает видимого врага и пускает управляемую ракету.",
        energy=16, cooldown=8, ports={{20,-7,-5},{20,7,-5},{20,-7,5},{20,7,5}}},
    {id="resonator", name="Резонатор", mesh="support_resonator", color=Color(160,202,178),
        role="Ближний подрыв",
        description="Вылетает к близкой угрозе и подрывается в радиусе действия. Свой рейл или тяжёлый заряд также активирует его.",
        energy=18, cooldown=12, duration=12, ports={{14,0,0}}},
}
S.Definitions = {}
for _, def in ipairs(S.Order) do S.Definitions[def.id] = def end

local function slotNumber(value)
    local n = tonumber(value)
    if n and n >= 1 and n <= S.MaxActive and n == math.floor(n) then return n end
end

local function pilotedSpider(ply)
    local spider=ply:GetNW2Entity("D6_PilotedSpider")
    if IsValid(spider) and spider.GetSpiderPilot and spider:GetSpiderPilot()==ply then return spider end
end

function S.CanUse(ply)
    if not IsValid(ply) or not ply:IsPlayer() or not ply:Alive() or ply:InVehicle()
        or ply:GetObserverMode() ~= OBS_MODE_NONE then return false end
    if ply:GetNWBool("D6On", false) or IsValid(pilotedSpider(ply)) then return true end
    return D6_Session.IsArena() and D6_Mission.AllowsFlight()
end

function S.CanRefillInArena(ply)
    return D6_Session and D6_Session.IsArena() and D6_Session.CanEditWorld(ply)
end

function S.GetLoadout(ply)
    local out = {}
    for slot=1,S.MaxActive do
        local id = IsValid(ply) and ply:GetNW2String("D6_Support"..slot, S.Defaults[slot]) or S.Defaults[slot]
        out[slot] = S.Definitions[id] and id or S.Defaults[slot]
    end
    return out
end

function S.GetEntity(ply, slot)
    slot = slotNumber(slot)
    if not slot or not IsValid(ply) then return end
    local ent = ply:GetNW2Entity("D6_SupportEntity"..slot)
    if IsValid(ent) and ent:GetOwner() == ply then return ent end
end

function S.GetState(ply, slot)
    local ent = S.GetEntity(ply, slot)
    return IsValid(ent) and ent:GetNWString("D6_SupportState", "docked") or "docked"
end

function S.SocketAt(def, position, ang, port)
    local point = def and def.ports[((port or 1)-1) % #def.ports+1] or {0,0,0}
    -- Source model local +Y points left; Angle:Right() points toward local -Y.
    return position+ang:Forward()*point[1]-ang:Right()*point[2]+ang:Up()*point[3]
end

function S.Socket(ent, port)
    local def = S.Definitions[ent:GetNWString("D6_SupportKind", "")]
    return S.SocketAt(def,ent:GetPos(),ent:GetAngles(),port)
end

if not SERVER then return end

S.Players = S.Players or {}
local records = S.Players
local bodyRadius = 28
local bounds = Vector(bodyRadius,bodyRadius,bodyRadius)
local worldUp, worldForward = Vector(0,0,1), Vector(1,0,0)
local escortLeash, escortSpeedLimit = 1100, 8200
local orbits = {
    reflector={radius=118, height=25, lift=12},
    bulwark={radius=88, height=8, lift=8},
    interceptor={radius=152, height=23, lift=27},
    missile={radius=105, height=41, lift=11},
    resonator={radius=142, height=8, lift=15},
}
-- Rev A's measured charge lasts 8.49 s with a shot attempt every two logic ticks.
-- Keep a per-module projectile pool and lighter bolts for Abaddon's 3D combat.
local prismFire = {range=1250, leash=1450, duration=8.5, capacity=16, cadence=1/15, search=0.18, damage=4}
local guard = {offset=72, energy=4, cooldown=0.65}
local intercept = {range=1400, leash=1600, shots=4, cadence=0.16, search=0.2, sightGrace=0.28}
local autonomy = {
    reflector={range=1050, delay=0.10, cooldown=1.05},
    bulwark={range=800, delay=0.65, cooldown=6.5},
    interceptor={range=1050, delay=0.25, cooldown=5.8},
    missile={range=1050, delay=0.45, cooldown=5.4},
    resonator={range=590, delay=0.35, cooldown=7.5},
}

local function record(ply)
    if not records[ply] then records[ply] = {entities={}} end
    return records[ply]
end

function S.Anchor(ply)
    local spider=pilotedSpider(ply)
    if spider then
        local angle=spider:GetAngles()
        local normal=spider:GetSurfaceNormal()
        local forward=spider:GetSurfaceForward()
        if normal:LengthSqr()>0.5 and forward:LengthSqr()>0.5 then
            angle=forward:AngleEx(normal)
        else
            normal=angle:Up()
        end
        return spider:GetPos()+normal*58,angle
    end
    return ply:GetShootPos(),D6_Wep.AimAng(ply)
end

local function anchorPosition(ply)
    return (S.Anchor(ply))
end

local function aim(ply)
    local _, angle=S.Anchor(ply)
    return angle
end

local function escortFrame(ply)
    local spider = pilotedSpider(ply)
    if not spider then return ply:GetShootPos(), worldUp, worldForward end
    local normal = spider:GetSurfaceNormal()
    if normal:LengthSqr() < 0.5 then normal = spider:GetAngles():Up() end
    local forward = spider.GetSpiderFrameForward and spider:GetSpiderFrameForward() or worldForward
    forward = forward - normal * forward:Dot(normal)
    if forward:LengthSqr() < 0.01 then
        local fallback = math.abs(normal.z) < 0.8 and worldUp or worldForward
        forward = fallback - normal * fallback:Dot(normal)
    end
    return spider:GetPos() + normal * 58, normal, forward:GetNormalized()
end

local function orbitPoint(position, normal, forward, slot, kind, now)
    local orbit = orbits[kind]
    local phase = (now * 1.35 + (slot-1) * math.pi * 2/3) % (math.pi * 2)
    local left = normal:Cross(forward)
    local radial = (forward * math.cos(phase) + left * math.sin(phase)) * orbit.radius
    return position + radial + normal * (orbit.height + orbit.lift * math.sin(phase * 2))
end

function S.Home(ply, slot, kind, now)
    local position,normal,forward = escortFrame(ply)
    return orbitPoint(position,normal,forward,slot,kind or S.GetLoadout(ply)[slot],now or CurTime())
end

local function filterFor(ply)
    local filter = {ply}
    local spider=pilotedSpider(ply)
    if spider then filter[#filter+1]=spider end
    local rec = records[ply]
    if rec then for _, ent in pairs(rec.entities) do if IsValid(ent) then filter[#filter+1]=ent end end end
    return filter
end

-- Return a reachable point, never a point on the far side of a wall.
function S.SafePoint(ply, wanted, start)
    local tr = util.TraceHull({start=start or anchorPosition(ply), endpos=wanted,
        mins=-bounds, maxs=bounds, mask=MASK_SOLID, filter=filterFor(ply)})
    if tr.StartSolid or tr.AllSolid or not util.IsInWorld(tr.HitPos) then return end
    return tr.Hit and tr.HitPos+tr.HitNormal*2 or tr.HitPos
end

local function setState(ent, state)
    ent.D6_SupportMode = state
    ent:SetNWString("D6_SupportState", state)
end

local function setPrismCombat(ent, state)
    ent:SetNWString("D6_SupportCombat",state)
end

local function running(ent)
    return ent.D6_SupportMode ~= "docked" or (ent.D6_Prism and CurTime()<(ent.D6_SupportUntil or 0))
end

local function autoReady(ply,kind)
    return (ply.D6_SupportAutoReady and ply.D6_SupportAutoReady[kind]) or 0
end

local function delayAuto(ply,kind,untilTime)
    ply.D6_SupportAutoReady=ply.D6_SupportAutoReady or {}
    ply.D6_SupportAutoReady[kind]=math.max(autoReady(ply,kind),untilTime)
end

local function setAutoState(ent,state)
    if ent.D6_SupportAutoState==state then return end
    ent.D6_SupportAutoState=state
    ent:SetNWString("D6_SupportAI",state)
end

function S.GrantInitial(ply, all)
    if not IsValid(ply) or not ply:IsPlayer() then return 0 end
    if ply.D6_SupportSupplyGranted and not all then return 0 end
    ply.D6_SupportSupplyGranted = true
    local amount = math.max(0, (all and S.MaxAmmo or 3)-ply:GetAmmoCount(S.Ammo))
    if amount > 0 then ply:GiveAmmo(amount, S.Ammo, true) end
    return amount
end

function S.Restock(ply)
    if not IsValid(ply) or not ply.D6_SupportSupplyGranted then return 0 end
    local amount = math.max(0, math.min(2, S.MaxAmmo-ply:GetAmmoCount(S.Ammo)))
    if amount > 0 then ply:GiveAmmo(amount, S.Ammo, true) end
    return amount
end

function S.Ensure(ply)
    if not S.CanUse(ply) then return false end
    local rec, loadout = record(ply), S.GetLoadout(ply)
    for slot=1,S.MaxActive do
        ply:SetNW2String("D6_Support"..slot, loadout[slot])
        local ent = rec.entities[slot]
        if IsValid(ent) and (ent:GetOwner() ~= ply or ent.D6_SupportKind ~= loadout[slot]) then
            if ent:GetOwner() == ply then ent:Remove() end
            ent, rec.entities[slot] = nil, nil
        end
        if not IsValid(ent) and CurTime() >= (rec.retryAt or 0) then
            local pos = S.SafePoint(ply, S.Home(ply,slot,loadout[slot]))
            if pos then
                ent = ents.Create("d6_support")
                if IsValid(ent) then
                    ent.D6_SupportKind, ent.D6_SupportSlot = loadout[slot], slot
                    ent.D6_AutoNextSeek=CurTime()+0.55+slot*0.14
                    ent.D6_WeaponClass = "d6_support"
                    ent:SetOwner(ply)
                    ent:SetPos(pos)
                    local origin, _, forward = escortFrame(ply)
                    local bearing = pos-origin
                    if loadout[slot] == "reflector" then bearing = -bearing end
                    ent:SetAngles((bearing:LengthSqr() > 1 and bearing or forward):Angle())
                    ent:SetNWString("D6_SupportKind", loadout[slot])
                    ent:SetNWInt("D6_SupportSlot", slot)
                    ent:SetNWFloat("D6_SupportPower", 0)
                    setState(ent,"docked")
                    rec.entities[slot] = ent
                    ent:Spawn()
                    if IsValid(ent) then ply:SetNW2Entity("D6_SupportEntity"..slot, ent) end
                end
            end
        end
    end
    return true
end

function S.Cleanup(ply)
    local rec = records[ply]
    if rec then
        for _, ent in pairs(rec.entities) do
            if IsValid(ent) and ent:GetOwner() == ply then ent:Remove() end
        end
    end
    records[ply] = nil
    if IsValid(ply) then
        for slot=1,S.MaxActive do ply:SetNW2Entity("D6_SupportEntity"..slot, NULL) end
    end
    -- Ready deadlines and D6_SupportSupplyGranted intentionally survive cleanup.
end

function S.Assign(ply, slot, id)
    slot = slotNumber(slot)
    if not S.CanUse(ply) or not slot or not S.Definitions[id] then return false,"invalid" end
    local loadout = S.GetLoadout(ply)
    for i=1,S.MaxActive do if i ~= slot and loadout[i] == id then return false,"duplicate" end end
    if loadout[slot] == id then return true end
    local rec = record(ply)
    local ent = rec.entities[slot]
    if IsValid(ent) and running(ent) then return false,"busy" end
    if IsValid(ent) and ent:GetOwner() == ply then ent:Remove() end
    rec.entities[slot] = nil
    ply:SetNW2Entity("D6_SupportEntity"..slot, NULL)
    ply:SetNW2String("D6_Support"..slot, id)
    S.Ensure(ply)
    return true
end

function S.Recall(ply, slot)
    if not IsValid(ply) then return false end
    if slot ~= nil and not slotNumber(slot) then return false end
    local rec = records[ply]
    if not rec then return false end
    for i=1,S.MaxActive do
        if slot == nil or i == tonumber(slot) then
            local ent = rec.entities[i]
            if IsValid(ent) and ent:GetOwner() == ply then
                ent.D6_SupportUntil, ent.D6_SupportRemaining, ent.D6_SupportTarget = 0,0,nil
                ent.D6_Interceptor=nil
                ent.D6_SupportAutoCycle,ent.D6_SupportAutoThreat=nil,nil
                ent.D6_AutoTarget,ent.D6_AutoTargetSince=nil,nil
                delayAuto(ply,ent.D6_SupportKind,CurTime()+1.2)
                setAutoState(ent,"escort")
                if ent.D6_Prism then
                    ent.D6_Prism=nil
                    setPrismCombat(ent,"idle")
                end
                ent:SetNWFloat("D6_SupportPower",0)
                if ent.D6_SupportMode ~= "docked" then
                    if ent.D6_SupportMode ~= "returning" then ent.D6_SupportReturnBy=CurTime()+4 end
                    setState(ent,"returning")
                end
            end
        end
    end
    return true
end

function S.IsHostile(ply, target)
    if not IsValid(target) or target == ply or target:Health() <= 0 then return false end
    if target:IsPlayer() or (target.GetSpiderPilot and IsValid(target:GetSpiderPilot())) then return false end
    -- Hopper acquires all active pilots through its own FSM, without an NPC relationship schedule.
    if target:GetClass() == "d6_hopper" then return true end
    if target:IsNPC() then
        return target:Disposition(ply) == D_HT
            or (D6_Actors and D6_Actors.IsCombat(target) and target:Disposition(ply) ~= D_LI)
    end
    -- Do not silently turn co-op players or neutral props into auto-aim targets.
    if not target:IsNextBot() then return false end
    if target.D6_EpisodeTarget == true then return true end
    local enemy = target.GetEnemy and target:GetEnemy()
    return IsValid(enemy) and (enemy == ply or enemy == pilotedSpider(ply))
end

function S.TagProjectile(projectile, owner)
    if not IsValid(projectile) or not IsValid(owner) then return end
    local hostile = {}
    for ply in pairs(records) do
        if S.CanUse(ply) and S.IsHostile(ply,owner) then hostile[ply]=true end
    end
    projectile.D6_SupportHostility = hostile
end

function S.IsHostileShot(ply, projectile)
    local owner = projectile:GetOwner()
    if IsValid(owner) and owner:Health()>0 then return S.IsHostile(ply,owner) end
    -- A dead shooter's existing projectile remains hostile after NPC removal.
    return projectile.D6_SupportHostility and projectile.D6_SupportHostility[ply] == true or false
end

function S.Visible(ply, from, target, support)
    if not S.IsHostile(ply,target) then return false end
    local filter = filterFor(ply)
    if IsValid(support) then filter[#filter+1]=support end
    local tr = util.TraceLine({start=from, endpos=target:WorldSpaceCenter(), filter=filter, mask=MASK_SHOT})
    return not tr.StartSolid and (not tr.Hit or tr.Entity == target)
end

function S.FindTarget(ply, from, range, support, forward, leash, cone)
    local best, score = nil, math.huge
    if forward == nil then forward = aim(ply):Forward() end
    local ownerFrom = leash and anchorPosition(ply)
    cone=cone or -0.15
    for _, target in ipairs(ents.FindInSphere(from, range)) do
        if S.IsHostile(ply,target) then
            local center = target:WorldSpaceCenter()
            local delta = center-from
            local facing = forward and delta:GetNormalized():Dot(forward) or 1
            local distance = delta:LengthSqr()
            local value = distance+(1-facing)*range*range*0.3
            if distance<=range^2 and facing > cone and value < score and (not leash or center:DistToSqr(ownerFrom)<=leash^2)
                and S.Visible(ply,from,target,support) then
                best, score = target, value
            end
        end
    end
    return best
end

local function paymentProblem(ply, slot, def)
    if CurTime() < ply:GetNW2Float("D6_SupportReady"..slot,0) then return "cooldown" end
    if ply:GetAmmoCount(S.Ammo) < 1 then return "ammo" end
    if D6_Energy.Get(ply) < def.energy then return "energy" end
end

local function pay(ply, slot, def)
    local reason = paymentProblem(ply,slot,def)
    if reason then return false,reason end
    if not D6_Energy.TryConsume(ply,"weapons",def.energy) then return false,"energy" end
    ply:RemoveAmmo(1,S.Ammo)
    ply:SetNW2Float("D6_SupportReady"..slot,CurTime()+def.cooldown)
    return true
end

local function muzzleClear(ply,origin,from)
    local clear = util.TraceHull({start=origin, endpos=from, mins=Vector(-3,-3,-3),
        maxs=Vector(3,3,3), filter=filterFor(ply), mask=MASK_SHOT})
    return not clear.Hit and not clear.StartSolid
end

local function fire(ent, direction, port, missile, damage)
    local ply = ent:GetOwner()
    local from = S.Socket(ent,port)
    if not muzzleClear(ply,ent:GetPos(),from) then return false end
    local target = ent.D6_SupportTarget
    local shot = D6_Wep.FireProjectile({owner=ply, pos=from, dir=direction, sourceSupport=ent, support=true,
        speed=missile and 850 or 1350, inherit=0, swept=true, physRadius=missile and 4 or 2,
        dmgClass=missile and "explosive" or "kinetic", art=missile and "shot_rocket" or "shot_kinetic",
        renderAdd=false, life=missile and 3.5 or 1.3,
        steer=missile and function(projectile, pos, velocity, dt)
            if not S.CanUse(ply) or not S.Visible(ply,pos,target,ent) then return velocity end
            local desired=(target:WorldSpaceCenter()-pos):GetNormalized()
            return LerpVector(math.min(dt*2.4,1),velocity:GetNormalized(),desired):GetNormalized()*velocity:Length()
        end or nil,
        onHit=function(projectile,victim,pos,normal)
            if not victim or not S.CanUse(ply) or not IsValid(ent) then return end
            local dtype=missile and DMG_BLAST or DMG_BULLET
            if S.IsHostile(ply,victim) then
                D6_Wep.DirectDamage(ply,projectile,victim,damage or (missile and 65 or 13),dtype,direction*900)
            end
            if missile then
                for _, other in ipairs(ents.FindInSphere(pos,110)) do
                    if other ~= victim and S.Visible(ply,pos+normal*3,other,ent) then
                        local damage=35*math.max(0,1-other:WorldSpaceCenter():Distance(pos)/110)
                        D6_Wep.DirectDamage(ply,projectile,other,damage,DMG_BLAST)
                    end
                end
            end
        end,
    })
    if not shot then return false end
    ent:SetNWFloat("D6_SupportShotAt",CurTime())
    ent:SetNWInt("D6_SupportShotPort",port)
    D6_Wep.MuzzleFX(from,direction,missile and "explosive" or "kinetic")
    return shot
end

local function launchMissile(ply,ent,slot,autoTarget)
    local def = S.Definitions.missile
    local origin = ent:GetPos()
    local target = autoTarget or S.FindTarget(ply,origin,1400,ent)
    if not IsValid(target) then return false,"target" end
    local center = target:WorldSpaceCenter()
    local angle = (center-origin):Angle()
    local port = (ent.D6_SupportPort or 0)%#def.ports+1
    local muzzle = S.SocketAt(def,origin,angle,port)
    if not muzzleClear(ply,origin,muzzle) or not S.Visible(ply,muzzle,target,ent) then return false,"blocked" end
    local previousReady=ply:GetNW2Float("D6_SupportReady"..slot,0)
    local previousAngles=ent:GetAngles()
    if not autoTarget then
        local paid, reason = pay(ply,slot,def)
        if not paid then return false,reason end
    end
    ent.D6_SupportTarget=target
    ent:SetAngles(angle)
    local fired=fire(ent,(center-muzzle):GetNormalized(),port,true,autoTarget and 40 or nil)
    ent.D6_SupportTarget=nil
    if not fired then
        if not autoTarget then
            D6_Energy.Add(ply,def.energy)
            if ply:GetAmmoCount(S.Ammo)<S.MaxAmmo then ply:GiveAmmo(1,S.Ammo,true) end
            ply:SetNW2Float("D6_SupportReady"..slot,previousReady)
        end
        ent:SetAngles(previousAngles)
        return false,"spawn"
    end
    ent.D6_SupportPort=port
    ent.D6_SupportAimUntil=CurTime()+0.15
    delayAuto(ply,def.id,CurTime()+autonomy.missile.cooldown)
    return true
end

function S.OnPrimaryShot(ply)
    local rec = records[ply]
    if not rec or not S.CanUse(ply) or ply:GetAmmoCount(S.Ammo)<1 then return end
    local now = CurTime()
    for slot,ent in pairs(rec.entities) do
        if IsValid(ent) and ent.D6_SupportKind == "missile" and ent.D6_SupportMode == "docked"
            and now >= ply:GetNW2Float("D6_SupportReady"..slot,0) and now >= (ent.D6_MissileNextSeek or 0) then
            -- A volley marks several projectiles. Limit acquisition even when no shot can be launched.
            ent.D6_MissileNextSeek=now+0.2
            return launchMissile(ply,ent,slot)
        end
    end
end

local function deploySupport(ply,ent,a,range,autoTarget)
    local def = S.Definitions[ent.D6_SupportKind]
    local ownerFrom=anchorPosition(ply)
    local goal = S.SafePoint(ply,ownerFrom+a:Forward()*range,ent:GetPos())
    if not goal or (not autoTarget and goal:DistToSqr(ent:GetPos()) < 32^2) then return false,"blocked" end
    if not autoTarget then
        local paid, reason = pay(ply,ent.D6_SupportSlot,def)
        if not paid then return false,reason end
    end
    local now = CurTime()
    ent.D6_SupportGoal = goal
    ent.D6_SupportBasis = Angle(a.p,a.y,a.r)
    ent.D6_SupportAutoCycle,ent.D6_SupportAutoThreat=autoTarget~=nil,autoTarget
    ent:SetAngles(ent.D6_SupportBasis)
    ent.D6_SupportUntil = now+(autoTarget and def.id=="resonator" and 2.8 or def.duration)
    if def.id == "reflector" then
        ent.D6_Prism={originOffset=goal-ownerFrom, since=now}
        ent.D6_SupportRemaining=4
    elseif def.id == "interceptor" then
        ent.D6_Interceptor={nextSeek=now, lastSeen=now, locks=autoTarget and 1 or 0}
        ent.D6_SupportTarget=autoTarget
    end
    ent.D6_SupportNextShot, ent.D6_SupportShots = now+0.25,0
    ent:SetNWFloat("D6_SupportPower",1)
    setState(ent,"deploying")
    return true
end

function S.Activate(ply, slot)
    if not S.CanUse(ply) then return false,"invalid" end
    slot = slotNumber(slot)
    if not slot then return false,"invalid" end
    S.Ensure(ply)
    local ent = S.GetEntity(ply,slot)
    if not IsValid(ent) then return false,"blocked" end
    if running(ent) then return S.Recall(ply,slot) end
    local kind=ent.D6_SupportKind
    if kind == "missile" then return launchMissile(ply,ent,slot) end
    local range = kind == "resonator" and 320 or kind == "bulwark" and 150 or 220
    local ok,reason=deploySupport(ply,ent,aim(ply),range)
    if ok then delayAuto(ply,kind,CurTime()+autonomy[kind].cooldown) end
    return ok,reason
end

-- The analytic intersections also work in the Lua contract test, without an engine trace substitute.
function S.SegmentSphere(from,to,center,radius)
    local delta,offset=to-from,from-center
    local a=delta:LengthSqr()
    if a < 0.000001 then return end
    local c=offset:LengthSqr()-radius*radius
    if c <= 0 then return 0 end
    local b=offset:Dot(delta)
    local disc=b*b-a*c
    if disc < 0 then return end
    local t=(-b-math.sqrt(disc))/a
    if t >= 0 and t <= 1 then return t end
end

function S.SegmentShield(from,to,ent,radius)
    local a=ent:GetAngles()
    local center=ent:GetPos()+a:Forward()*12
    local delta,offset=to-from,from-center
    -- Guard only a projectile approaching the front face, never a rear shot.
    if offset:Dot(a:Forward()) <= 0 or delta:Dot(a:Forward()) >= 0 then return end
    local near,far=0,1
    local axes={a:Forward(),a:Right(),a:Up()}
    local sizes={4+radius,22+radius,18+radius}
    for i,axis in ipairs(axes) do
        local p,d=offset:Dot(axis),delta:Dot(axis)
        if math.abs(d) < 0.000001 then
            if math.abs(p) > sizes[i] then return end
        else
            local t0,t1=(-sizes[i]-p)/d,(sizes[i]-p)/d
            if t0 > t1 then t0,t1=t1,t0 end
            near,far=math.max(near,t0),math.min(far,t1)
            if near > far then return end
        end
    end
    if near >= 0 and near <= 1 then return near end
end

local function armed(ent)
    return IsValid(ent) and ent.D6_SupportMode == "active" and CurTime() < (ent.D6_SupportUntil or 0)
end

local function companionClose(ent,ply)
    if ent.D6_SupportMode ~= "docked" then return false end
    local origin = anchorPosition(ply)
    if ent:GetPos():DistToSqr(origin) > escortLeash^2 then return false end
    local tr = util.TraceLine({start=origin,endpos=ent:GetPos(),mask=MASK_SOLID_BRUSHONLY,filter=filterFor(ply)})
    return not tr.Hit and not tr.StartSolid and not tr.AllSolid
end

local function dockedGuard(ent,ply)
    if ent.D6_SupportMode ~= "docked" or CurTime() < (ply.D6_SupportGuardReady or 0)
        or D6_Energy.Get(ply) < guard.energy then return false end
    local span = ent:GetPos() - anchorPosition(ply)
    return span:LengthSqr() <= 210^2 and span:LengthSqr() > 24^2
        and ent:GetAngles():Forward():Dot(span:GetNormalized()) >= 0.5
end

local function warnGuard(ent,ply,projectile,from,to)
    local dir = (to-from):GetNormalized()
    local toward = anchorPosition(ply) - from
    local along = toward:Dot(dir)
    if along <= 0 or along > 900 or (toward-dir*along):LengthSqr() > 100^2 then return end
    local now = CurTime()
    local prior = ent.D6_GuardIncoming
    if prior and now < prior.untilTime and prior.projectile ~= projectile and along > prior.distance then return end
    ent.D6_GuardIncoming = {projectile=projectile, direction=-dir, distance=along, untilTime=now+0.45}
end

local function ownRound(projectile,ply)
    local owner=projectile:GetOwner()
    local own=owner==ply or (projectile.D6_SpiderPilot==ply and IsValid(owner) and owner==pilotedSpider(ply))
    return own and not projectile.D6_SupportReflected
        and not projectile.D6_SupportShot and not IsValid(projectile.D6_SourceSupport)
end

local function bulwarkContact(ent,projectile,ply)
    return projectile.D6_WeaponClass=="weapon_d6_heavy" and ownRound(projectile,ply)
        and companionClose(ent,ply) and not paymentProblem(ply,ent.D6_SupportSlot,S.Definitions.bulwark)
end

local function traceBulwarkContact(ent,from,to,radius)
    local a=ent:GetAngles()
    local top=ent:GetPos()+a:Forward()*12+a:Up()*13
    local side=a:Right()*17
    -- A central heavy round can still travel to the companions further ahead.
    local left=S.SegmentSphere(from,to,top-side,8+radius)
    local right=S.SegmentSphere(from,to,top+side,8+radius)
    if left and right then return math.min(left,right) end
    return left or right
end

local function prismWindow(ent)
    if CurTime()<(ent.D6_SupportUntil or 0) and (armed(ent) or ent.D6_SupportMode=="docked") then
        return ent.D6_Prism
    end
end

local function prismContact(ent,projectile,ply)
    if not ownRound(projectile,ply) then return end
    local prism=prismWindow(ent)
    if not prism and (not companionClose(ent,ply)
        or paymentProblem(ply,ent.D6_SupportSlot,S.Definitions.reflector)) then return end
    local class=projectile.D6_WeaponClass
    if class == "weapon_d6_heavy" then
        if not prism or not prism.charged then return "charge" end
        return
    end
    if class == "weapon_d6_bfg" or (prism and (prism.chargeUntil or ent.D6_SupportRemaining<=0)) then return end
    if projectile.D6_DamageClass == "kinetic" or projectile.D6_DamageClass == "energy"
        or class == "weapon_d6_plasma" then return "redirect" end
end

local function prismForHit(ent,ply)
    local prism=prismWindow(ent)
    if prism then return prism end
    local def=S.Definitions.reflector
    if not companionClose(ent,ply) or not pay(ply,ent.D6_SupportSlot,def) then return end
    local a=ent:GetAngles()
    ent.D6_SupportBasis=Angle(a.p,a.y,a.r)
    ent.D6_Prism={}
    ent.D6_SupportUntil=CurTime()+def.duration
    ent.D6_SupportRemaining=4
    ent:SetNWFloat("D6_SupportPower",1)
    setPrismCombat(ent,"redirect")
    return ent.D6_Prism
end

local function resonatorReady(ent,ply)
    return armed(ent) or (companionClose(ent,ply)
        and not paymentProblem(ply,ent.D6_SupportSlot,S.Definitions.resonator))
end

function S.TraceProjectile(projectile,from,to,radius,maxFraction)
    if not IsValid(projectile) or projectile.D6_SupportConsumed then return end
    local best,limit=nil,maxFraction or 1
    for ply,rec in pairs(records) do
        if S.CanUse(ply) then
            for _,ent in pairs(rec.entities) do
                if IsValid(ent) and ent:GetOwner() == ply then
                    local fraction,kind=nil,ent.D6_SupportKind
                    if kind == "reflector" and prismContact(ent,projectile,ply) then
                        fraction=S.SegmentSphere(from,to,S.Socket(ent,1),14+(radius or 0))
                    elseif kind == "bulwark" then
                        if bulwarkContact(ent,projectile,ply) then
                            fraction=traceBulwarkContact(ent,from,to,radius or 0)
                        elseif ent.D6_SupportMode=="docked" and S.IsHostileShot(ply,projectile) then
                            warnGuard(ent,ply,projectile,from,to)
                            if dockedGuard(ent,ply) then fraction=S.SegmentShield(from,to,ent,radius or 0) end
                        end
                    elseif kind == "resonator" and projectile.D6_WeaponClass == "weapon_d6_heavy"
                        and ownRound(projectile,ply) and resonatorReady(ent,ply) then
                        fraction=S.SegmentSphere(from,to,S.Socket(ent,1),14+(radius or 0))
                    end
                    if fraction and fraction < limit then
                        best,limit={fraction=fraction,pos=from+(to-from)*fraction,support=ent},fraction
                    end
                end
            end
        end
    end
    return best
end

local function detonate(ent)
    if not IsValid(ent) or ent.D6_SupportKind ~= "resonator" then return false end
    local ply,pos=ent:GetOwner(),ent:GetPos()
    if not S.CanUse(ply) or not resonatorReady(ent,ply) then return false end
    if ent.D6_SupportMode=="docked" and not pay(ply,ent.D6_SupportSlot,S.Definitions.resonator) then return false end
    local automatic=ent.D6_SupportAutoCycle
    -- Start recovery before damage so a chain callback cannot trigger again.
    S.Recall(ply,ent.D6_SupportSlot)
    ent:SetNWFloat("D6_SupportHitAt",CurTime())
    for _,target in ipairs(ents.FindInSphere(pos,280)) do
        if S.Visible(ply,pos,target,ent) then
            local toward=target:WorldSpaceCenter()-pos
            local distance=toward:Length()
            if distance<=280 then
                local strength=1-distance/280
                local damage=automatic and (65+45*strength) or (150+100*strength)
                D6_Wep.DirectDamage(ply,ent,target,damage,DMG_BLAST,toward:GetNormalized()*2600)
            end
        end
    end
    D6_Wep.MuzzleFX(pos,ent:GetAngles():Forward(),"exotic")
    ent:EmitSound("weapons/physcannon/energy_sing_explosion2.wav",78,110)
    return true
end

local function aimedBolt(ent,ply,target,port,damage)
    local center=target:WorldSpaceCenter()
    local origin=ent:GetPos()
    local angle=(center-origin):Angle()
    local muzzle=S.SocketAt(S.Definitions[ent.D6_SupportKind],origin,angle,port)
    if not S.Visible(ply,muzzle,target,ent) then return false end
    ent:SetAngles(angle)
    return fire(ent,(center-muzzle):GetNormalized(),port,false,damage)
end

local function autoTarget(ent,ply,now,policy)
    if now < (ent.D6_AutoNextSeek or 0) then return ent.D6_AutoTarget end
    ent.D6_AutoNextSeek = now + 0.24
    local target = ent.D6_AutoTarget
    local origin = ent:GetPos()
    if IsValid(target) then
        local center = target:WorldSpaceCenter()
        if origin:DistToSqr(center) <= policy.range^2 and anchorPosition(ply):DistToSqr(center) <= policy.range^2
            and S.Visible(ply,origin,target,ent) then return target end
    end
    target = S.FindTarget(ply,origin,policy.range,ent,false,policy.range)
    ent.D6_AutoTarget, ent.D6_AutoTargetSince = target, now
    return target
end

function S.DecideBody(ply,slot,ent,now)
    if running(ent) then return end
    local kind = ent.D6_SupportKind
    local policy = autonomy[kind]
    if now < autoReady(ply,kind) then
        setAutoState(ent,"escort")
        return
    end
    local target = autoTarget(ent,ply,now,policy)
    if not IsValid(target) then
        setAutoState(ent,"escort")
        return
    end
    setAutoState(ent,"lock")
    if now - ent.D6_AutoTargetSince < policy.delay then return end
    local delta = target:WorldSpaceCenter() - anchorPosition(ply)
    if delta:LengthSqr() > policy.range^2 or not S.Visible(ply,ent:GetPos(),target,ent) then return end
    local success
    if kind == "reflector" then
        success = aimedBolt(ent,ply,target,1,prismFire.damage)
        if success then ent.D6_SupportAimUntil = now + 0.25 end
    elseif kind == "missile" then
        success = launchMissile(ply,ent,slot,target)
    else
        local range = kind == "resonator" and math.Clamp(delta:Length()-90,225,320)
            or kind == "bulwark" and 150 or 220
        success = deploySupport(ply,ent,delta:Angle(),range,target)
    end
    delayAuto(ply,kind,now+(success and policy.cooldown or 0.65))
    ent.D6_AutoTarget, ent.D6_AutoTargetSince = nil,nil
    -- A blocked muzzle or approach needs a new sightline on the next search.
    ent.D6_AutoNextSeek = now
    setAutoState(ent,success and "committed" or "escort")
end

-- Batch entry point for deterministic replays; live entities tick independently.
function S.StepAutonomy(ply,now)
    local rec = records[ply]
    if not rec or not S.CanUse(ply) then return end
    for slot,ent in pairs(rec.entities) do
        if IsValid(ent) then S.DecideBody(ply,slot,ent,now or CurTime()) end
    end
end

function S.HandleProjectile(projectile,hit,velocity)
    local ent=hit and hit.support
    if not IsValid(projectile) or projectile.D6_SupportConsumed or not IsValid(ent) then return end
    local ply=ent:GetOwner()
    if not S.CanUse(ply) then return end
    if ent.D6_SupportKind == "reflector" then
        local action=prismContact(ent,projectile,ply)
        if action == "charge" then
            local prism=prismForHit(ent,ply)
            if not prism then return end
            local now=CurTime()
            projectile.D6_SupportConsumed=true
            prism.charged=true
            prism.chargeUntil=now+prismFire.duration
            ent.D6_SupportUntil=math.max(ent.D6_SupportUntil,prism.chargeUntil)
            prism.projectiles={}
            prism.targets={}
            prism.targetIndex=0
            prism.nextSeek=now
            prism.nextShot=now
            setPrismCombat(ent,"charged_fire")
            ent:SetNWFloat("D6_SupportHitAt",now)
            D6_Wep.MuzzleFX(hit.pos,ent:GetAngles():Forward(),"energy")
            return {kind="consume"}
        end
        if action ~= "redirect" then return end
        local target=S.FindTarget(ply,hit.pos,1600,ent,false,prismFire.leash)
        if not target or not velocity or velocity:LengthSqr() < 1 then return end
        if not prismForHit(ent,ply) then return end
        ent.D6_SupportRemaining=ent.D6_SupportRemaining-1
        projectile.D6_SupportReflected=true
        ent:SetNWFloat("D6_SupportShotAt",CurTime())
        ent:SetNWInt("D6_SupportShotPort",1)
        D6_Wep.MuzzleFX(hit.pos,(target:WorldSpaceCenter()-hit.pos):GetNormalized(),"energy")
        return {kind="redirect",pos=hit.pos,velocity=(target:WorldSpaceCenter()-hit.pos):GetNormalized()*velocity:Length()}
    elseif ent.D6_SupportKind == "bulwark" then
        if bulwarkContact(ent,projectile,ply) and S.Activate(ply,ent.D6_SupportSlot) then
            projectile.D6_SupportConsumed=true
            return {kind="consume"}
        elseif dockedGuard(ent,ply) and S.IsHostileShot(ply,projectile)
            and D6_Energy.TryConsume(ply,"weapons",guard.energy) then
            local now = CurTime()
            ply.D6_SupportGuardReady=now+guard.cooldown
            ent:SetNWFloat("D6_SupportHitAt",now)
            return {kind="consume"}
        end
    elseif ent.D6_SupportKind == "resonator" and ownRound(projectile,ply)
        and projectile.D6_WeaponClass == "weapon_d6_heavy" and detonate(ent) then
        projectile.D6_SupportConsumed=true
        return {kind="consume"}
    end
end

local function prismPosition(ent,ownerFrom,now)
    local basis,prism=ent.D6_SupportBasis,ent.D6_Prism
    if not prism or not prism.originOffset then return end
    -- Keep the deployment bearing as the pilot looks away. The node follows
    -- translation and drifts only within the size of its receiving aperture.
    local t=(now-prism.since)*2.5
    return ownerFrom+prism.originOffset+basis:Right()*(8*math.sin(t))+basis:Up()*(5*math.sin(t*0.7))
end

local function prismTarget(ent,ply,prism,from,now)
    local ownerFrom=anchorPosition(ply)
    if now>=prism.nextSeek then
        local targets={}
        for _,target in ipairs(ents.FindInSphere(from,prismFire.range)) do
            if S.IsHostile(ply,target) and target:WorldSpaceCenter():DistToSqr(ownerFrom)<=prismFire.leash^2
                and S.Visible(ply,from,target,ent) then
                targets[#targets+1]=target
                if #targets==prismFire.capacity then break end
            end
        end
        table.sort(targets,function(a,b) return a:EntIndex()<b:EntIndex() end)
        prism.targets=targets
        prism.nextSeek=now+prismFire.search
    end
    for _=1,#prism.targets do
        prism.targetIndex=prism.targetIndex%#prism.targets+1
        local target=prism.targets[prism.targetIndex]
        if S.IsHostile(ply,target) and target:WorldSpaceCenter():DistToSqr(ownerFrom)<=prismFire.leash^2
            and target:WorldSpaceCenter():DistToSqr(from)<=prismFire.range^2
            and S.Visible(ply,from,target,ent) then return target end
    end
end

local function stepPrism(ent,ply,now)
    local prism=ent.D6_Prism
    if now<prism.nextShot then return end
    prism.nextShot=math.max(prism.nextShot+prismFire.cadence,now+prismFire.cadence*0.5)
    local projectiles=prism.projectiles
    for i=#projectiles,1,-1 do
        if not IsValid(projectiles[i]) then table.remove(projectiles,i) end
    end
    if #projectiles>=prismFire.capacity then return end
    local target=prismTarget(ent,ply,prism,ent:GetPos(),now)
    local center=IsValid(target) and target:WorldSpaceCenter()
    local angle=center and (center-ent:GetPos()):Angle() or Angle(math.Rand(-75,75),math.Rand(-180,180),0)
    ent:SetAngles(angle)
    local muzzle=S.Socket(ent,1)
    if center and (center:DistToSqr(muzzle)>prismFire.range^2 or not S.Visible(ply,muzzle,target,ent)) then return end
    local direction=center and (center-muzzle):GetNormalized() or angle:Forward()
    local projectile=fire(ent,direction,1,false,prismFire.damage)
    if IsValid(projectile) then projectiles[#projectiles+1]=projectile end
end

local function interceptorTarget(ent,ply,now)
    local pursuit = ent.D6_Interceptor
    if not pursuit then return end
    local from = ent:GetPos()
    local target = ent.D6_SupportTarget
    if S.IsHostile(ply,target) then
        local center = target:WorldSpaceCenter()
        if center:DistToSqr(anchorPosition(ply))<=intercept.leash^2
            and center:DistToSqr(from)<=intercept.range^2 then
            if S.Visible(ply,from,target,ent) then
                pursuit.lastSeen=now
                return target
            end
            if now-pursuit.lastSeen<intercept.sightGrace then return end
        end
    end
    ent.D6_SupportTarget=nil
    if pursuit.locks>=2 then
        S.Recall(ply,ent.D6_SupportSlot)
        return
    end
    if now<pursuit.nextSeek then return end
    pursuit.nextSeek=now+intercept.search
    target=S.FindTarget(ply,from,intercept.range,ent,false,intercept.leash)
    if not IsValid(target) then return end
    pursuit.locks=pursuit.locks+1
    pursuit.lastSeen=now
    ent.D6_SupportTarget=target
    return target
end

local function fireInterceptor(ent,ply,target,now)
    local center = target:WorldSpaceCenter()
    ent:SetAngles((center-ent:GetPos()):Angle())
    if now<ent.D6_SupportNextShot then return end
    ent.D6_SupportNextShot=now+intercept.cadence
    local index=ent.D6_SupportShots+1
    local port=(index-1)%2+1
    local muzzle=S.Socket(ent,port)
    if S.Visible(ply,muzzle,target,ent) and fire(ent,(center-muzzle):GetNormalized(),port,false) then
        ent.D6_SupportShots=index
        if index>=intercept.shots then S.Recall(ply,ent.D6_SupportSlot) end
    end
end

function S.TraceRail(ply,from,to,maxFraction)
    if not S.CanUse(ply) then return end
    local rec,best,limit=records[ply],nil,maxFraction or 1
    if not rec then return end
    for _,ent in pairs(rec.entities) do
        if IsValid(ent) and ent:GetOwner() == ply and ent.D6_SupportKind == "resonator" and resonatorReady(ent,ply) then
            local fraction=S.SegmentSphere(from,to,S.Socket(ent,1),14)
            if fraction and fraction < limit then best,limit={fraction=fraction,pos=from+(to-from)*fraction,support=ent},fraction end
        end
    end
    return best
end

function S.HitRail(ply,hit)
    local ent=hit and hit.support
    return IsValid(ent) and ent:GetOwner() == ply and detonate(ent) or false
end

local function ownerVelocity(ply,ent,position,now)
    local spider = pilotedSpider(ply)
    local source = spider or ply
    local velocity = spider and spider.D6Velocity
        or (ply:GetNWBool("D6On",false) and ply.D6Vel)
        or (ply.GetVelocity and ply:GetVelocity()) or vector_origin
    local sampledAt = ent.D6_EscortSampleAt
    if sampledAt and ent.D6_EscortSource == source and now > sampledAt and now-sampledAt <= 0.15 then
        local observed = (position-ent.D6_EscortSamplePos)/(now-sampledAt)
        if observed:LengthSqr() > 1 and observed:LengthSqr() <= escortSpeedLimit^2 then velocity = observed end
    end
    ent.D6_EscortSource,ent.D6_EscortSamplePos,ent.D6_EscortSampleAt = source,position,now
    return velocity
end

-- Translation feed-forward keeps the independent orbit centered during a boost.
-- The complete movement and the remaining wall slide are swept from the real body.
function S.Move(ent,wanted,dt,carry)
    local ply,from=ent:GetOwner(),ent:GetPos()
    local delta=wanted-from
    local distance=delta:Length()
    if distance < 0.25 or dt <= 0 then return distance < 16 end
    local step
    if carry then
        local velocity = carry:Length()
        local cap = math.min(escortSpeedLimit,math.max(2650,velocity+1400))
        local translation = carry * dt
        step = translation + (delta-translation) * math.min(dt*12,1)
        if step:LengthSqr() > (cap*dt)^2 then step=step:GetNormalized()*(cap*dt) end
    else
        step = delta*(math.min(distance,1450*dt)/distance)
    end

    local data={start=from,endpos=from+step,mins=-bounds,maxs=bounds,filter=filterFor(ply),mask=MASK_SOLID}
    local tr=util.TraceHull(data)
    if tr.StartSolid or tr.AllSolid then return false end
    local destination=tr.HitPos
    if tr.Hit then
        local remainder=step*(1-tr.Fraction)
        local slide=remainder-tr.HitNormal*math.min(0,remainder:Dot(tr.HitNormal))
        data.start=destination+tr.HitNormal*0.5
        data.endpos=data.start+slide
        local second=util.TraceHull(data)
        if not second.StartSolid and not second.AllSolid then destination=second.HitPos end
    end
    if util.IsInWorld(destination) then ent:SetPos(destination) end
    return ent:GetPos():DistToSqr(wanted)<16^2
end

local function guardBearing(ent,ply,ownerFrom,now)
    local incoming = ent.D6_GuardIncoming
    if incoming and now < incoming.untilTime and IsValid(incoming.projectile) then return incoming.direction end
    local threat = ent.D6_AutoTarget
    if S.IsHostile(ply,threat) and S.Visible(ply,ent:GetPos(),threat,ent) then
        return (threat:WorldSpaceCenter()-ownerFrom):GetNormalized()
    end
end

local function faceEscort(ent,kind,ownerFrom,up,from,guardDirection,dt)
    local offset = ent:GetPos()-ownerFrom
    local direction = offset
    if kind=="reflector" then
        direction = -offset -- The owner's round can reach the moving receiver.
    elseif kind=="bulwark" and guardDirection then
        direction = guardDirection
    elseif kind=="interceptor" then
        local radial = offset-up*offset:Dot(up)
        direction = up:Cross(radial)
        if direction:LengthSqr() < 1 then direction = ent:GetPos()-from end
    end
    if direction:LengthSqr() < 0.01 then return end
    direction=direction:GetNormalized()
    local angle=direction:Cross(up):LengthSqr() > 0.01 and direction:AngleEx(up) or direction:Angle()
    ent:SetAngles(LerpAngle(math.min(dt*14,1),ent:GetAngles(),angle))
end

local function resonatorPursuit(ent,ply,ownerFrom,now)
    local threat=ent.D6_SupportAutoThreat
    if not S.IsHostile(ply,threat) then return end
    local center=threat:WorldSpaceCenter()
    local leash=autonomy.resonator.range
    if center:DistToSqr(ownerFrom) > leash^2 then return end
    if not S.Visible(ply,ent:GetPos(),threat,ent) then
        if now < (ent.D6_ResonatorSeenUntil or 0) then return ent.D6_SupportGoal end
        return
    end
    local away=(ownerFrom-center):GetNormalized()
    local goal=center+away*108
    ent.D6_ResonatorSeenUntil=now+0.25
    ent.D6_SupportGoal=goal
    return goal,threat
end

function S.StepBody(ply,slot,ent,dt,now)
    if not IsValid(ent) or ent:GetOwner() ~= ply then return false end
    local rec=records[ply]
    if not rec or rec.entities[slot] ~= ent then return false end
    now=now or CurTime()
    local ownerFrom,up,forward=escortFrame(ply)
    local from=ent:GetPos()
    local carry=ownerVelocity(ply,ent,ownerFrom,now)
    local state,kind=ent.D6_SupportMode,ent.D6_SupportKind
    if state ~= "docked" and state ~= "returning" and now>=(ent.D6_SupportUntil or 0) then
        S.Recall(ply,slot); state="returning"
    elseif state=="docked" and kind=="reflector" and ent.D6_Prism and not prismWindow(ent) then
        S.Recall(ply,slot)
    end
    local home=orbitPoint(ownerFrom,up,forward,slot,kind,now)
    local follow=state=="docked" or state=="returning"
    local wanted=ent.D6_SupportGoal
    local target, guardDirection

    if follow then
        wanted=home
        if kind=="bulwark" and state=="docked" then
            guardDirection=guardBearing(ent,ply,ownerFrom,now)
            if guardDirection then wanted=ownerFrom+guardDirection*guard.offset end
        end
    elseif state=="active" and kind=="reflector" then
        wanted=prismPosition(ent,ownerFrom,now) or wanted
        follow=true
    elseif kind=="resonator" and ent.D6_SupportAutoCycle then
        wanted,target=resonatorPursuit(ent,ply,ownerFrom,now)
        if not wanted then
            S.Recall(ply,slot)
            state,wanted,follow="returning",home,true
        end
    elseif kind=="interceptor" and (state=="active" or ent.D6_SupportAutoCycle) then
        target=interceptorTarget(ent,ply,now)
        if ent.D6_SupportMode=="returning" then
            state,wanted,follow="returning",home,true
        elseif IsValid(target) then
            local center=target:WorldSpaceCenter()
            wanted=center+(ownerFrom-center):GetNormalized()*190
        else
            wanted=from
        end
    end

    if follow then wanted=S.SafePoint(ply,wanted or home,ownerFrom) end
    local arrived=wanted and S.Move(ent,wanted,dt,follow and carry or nil)
    if state=="returning" and arrived then
        state="docked"
        setState(ent,state)
        ent.D6_SupportReturnBy=nil
    elseif state=="deploying" then
        local reach = kind=="resonator" and 225 or kind=="interceptor" and 270
        local inAttackRange=reach and IsValid(target)
            and ent:GetPos():DistToSqr(target:WorldSpaceCenter()) <= reach^2
        if arrived or inAttackRange then
            state="active"
            setState(ent,state)
            ent.D6_SupportNextShot=now+0.15
            if kind=="reflector" then setPrismCombat(ent,"redirect") end
        end
    end

    local prism=kind=="reflector" and prismWindow(ent)
    if prism and prism.chargeUntil then
        stepPrism(ent,ply,now)
    elseif state=="docked" or state=="returning" then
        if now>=(ent.D6_SupportAimUntil or 0) then faceEscort(ent,kind,ownerFrom,up,from,guardDirection,dt) end
    elseif kind=="bulwark" and armed(ent) then
        if now>=(ent.D6_SupportNextShot or 0) then
            local a=ent.D6_SupportBasis
            local dirs={a:Forward(),a:Right(),-a:Forward(),-a:Right(),a:Up(),-a:Up()}
            local index=(ent.D6_SupportShots or 0)+1
            if index<=#dirs then
                local port=(index-1)%4+1
                local threat=ent.D6_SupportAutoThreat
                if index~=1 or not IsValid(threat) or not aimedBolt(ent,ply,threat,port) then
                    ent:SetAngles(dirs[index]:Angle())
                    fire(ent,dirs[index],port,false)
                end
                ent.D6_SupportShots=index
                ent.D6_SupportNextShot=now+0.12
            else S.Recall(ply,slot) end
        end
    elseif kind=="interceptor" and IsValid(target) and armed(ent) then
        fireInterceptor(ent,ply,target,now)
    elseif kind=="resonator" and IsValid(target) and armed(ent) and now>=ent.D6_SupportNextShot then
        ent.D6_SupportNextShot=now+0.18
        if ent:GetPos():DistToSqr(target:WorldSpaceCenter())<=280^2 and S.Visible(ply,ent:GetPos(),target,ent) then
            detonate(ent)
        end
    end
    if ent:GetPos():DistToSqr(ownerFrom)>2000^2
        or (state=="returning" and not arrived and now>=(ent.D6_SupportReturnBy or math.huge)) then
        -- Retire a lost body; the next one starts cold on the owner's reachable side.
        ent:Remove(); rec.entities[slot]=nil; rec.retryAt=now+1
        ply:SetNW2Entity("D6_SupportEntity"..slot,NULL)
        return false
    end
    return true
end

function S.Step(ply,dt)
    if not S.CanUse(ply) then S.Cleanup(ply); return end
    local rec, now=records[ply],CurTime()
    if not rec then return end
    for slot,ent in pairs(rec.entities) do S.StepBody(ply,slot,ent,dt,now) end
end

local nextEnsure = 0
hook.Add("Think","D6_SupportFormation",function()
    local now = CurTime()
    if now < nextEnsure then return end
    nextEnsure = now + 0.2
    for _,ply in ipairs(player.GetAll()) do
        if S.CanUse(ply) then S.Ensure(ply)
        elseif records[ply] then S.Cleanup(ply) end
    end
end)
hook.Add("PlayerDeath","D6_SupportDeath",S.Cleanup)
hook.Add("PlayerDisconnected","D6_SupportDisconnect",S.Cleanup)
hook.Add("PreCleanupMap","D6_SupportMapCleanup",function()
    for ply in pairs(records) do S.Cleanup(ply) end
end)

local errors = {invalid="Нет доступа к настройке саппортов.", duplicate="Этот тип уже установлен.",
    busy="Дождитесь возвращения модуля в строй."}

concommand.Add("d6_support_set",function(ply,_,args)
    if not S.CanUse(ply) then return end
    local rec = record(ply)
    if CurTime() < (rec.nextEquip or 0) then return end
    rec.nextEquip = CurTime()+0.08
    local ok,reason = S.Assign(ply,args[1],args[2])
    if not ok and errors[reason] then ply:PrintMessage(HUD_PRINTTALK,"[D6] "..errors[reason]) end
end)

-- Archived binds from previous builds must not issue orders on upgraded installations.
for _,name in ipairs({"d6_support_select","d6_support_action","d6_support_recall"}) do
    concommand.Add(name,function() end)
end
