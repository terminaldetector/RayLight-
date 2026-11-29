-- Empty dedicated gm_flatgrass in Sandbox, with sv_hibernate_think 1.
-- Server console: lua_openscript drmd_arc_overheat_verify.lua
if not SERVER or not game.IsDedicated() or game.GetMap()~="gm_flatgrass" or engine.ActiveGamemode()~="sandbox" then return end
for _,ply in ipairs(player.GetAll()) do
    if not ply:IsBot() or ply:Nick()~="SourceTV" then return end
end

local tag,prefix="D6ArcOverheatSmoke","[D6 Arc Overheat QA] "
if timer.Exists(tag) then return end
local origin=Vector(-4200,2080,-12080)
local hold=origin+Vector(680,0,0)
local escape=hold+Vector(0,-330,220)
local pilot,boss,current,aim
local checks,failures,completed=0,0,0
local moved=false
local pattern
local shots={}
local deadline=CurTime()+20
local fireProjectile=D6_Wep.FireProjectile

local function check(label,pass,detail)
    checks=checks+1
    if not pass then failures=failures+1 end
    MsgN(prefix..(pass and "PASS | " or "FAIL | ")..label..(detail and " | "..detail or ""))
    return pass
end

local function observeProjectile(cfg)
    local projectile=fireProjectile(cfg)
    if IsValid(boss) and cfg.owner==boss and cfg.art=="shot_arcpulse" and IsValid(projectile)
        and boss.D6_LockedAttack then
        local plan=boss.D6_LockedAttack
        local evidence=shots[plan] or {count=0,times={}}
        evidence.count=evidence.count+1
        evidence.times[CurTime()]=true
        shots[plan]=evidence
    end
    return projectile
end

local function finish()
    timer.Remove(tag)
    hook.Remove("StartCommand",tag)
    if D6_Wep.FireProjectile==observeProjectile then D6_Wep.FireProjectile=fireProjectile end
    if IsValid(boss) then
        for _,projectile in ipairs(ents.FindByClass("d6_projectile")) do
            if projectile:GetOwner()==boss then projectile:Remove() end
        end
        boss:Remove()
    end
    if IsValid(pilot) then pilot:Kick("Arc overheat smoke finished") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix,checks,failures))
end

local function place(position)
    pilot.D6Vel,pilot.D6ThrustCur=Vector(),Vector()
    pilot:SetPos(position)
    pilot:SetLocalVelocity(Vector())
end

pilot=player.CreateNextBot("Arc Overheat QA")
if not check("ordinary arena pilot connects",IsValid(pilot)) then finish();return end
pilot:GodEnable()
hook.Add("StartCommand",tag,function(ply,cmd)
    if ply==pilot then cmd:ClearButtons();cmd:ClearMovement() end
end)
D6_Wep.FireProjectile=observeProjectile

timer.Create(tag,.025,0,function()
    if not IsValid(pilot) or CurTime()>=deadline then check("timely overheat cycles",false);finish();return end
    if not pilot:Alive() or not pilot:GetNWBool("D6On") then return end
    if not boss then
        place(hold)
        boss=SpawnD6Role("arc_elite",origin,pilot)
        if not check("normal Arc factory starts above its heat threshold",IsValid(boss)
            and not boss:GetNW2Bool("D6_ReactorOvercharge") and boss:GetMaxHealth()>0) then finish();return end
        boss:SetHealth(math.floor(boss:GetMaxHealth()*.41))
        return
    end
    if not IsValid(boss) then check("live Arc through both volleys",false);finish();return end

    local plan=boss.D6_LockedAttack
    if plan and plan~=current then
        current=plan
        aim=Vector(plan.aim.x,plan.aim.y,plan.aim.z)
        pattern=completed==0 and "ring" or "layers"
        moved=false
    end
    local now=CurTime()
    if not current or now<current.fireAt-.6 then place(hold);return end
    if now<=current.endAt then
        place(escape)
        moved=moved or pilot:GetPos():Distance(hold)>320
        return
    end
    place(hold)
    if not pattern or now<current.endAt+.12 then return end
    local actual=shots[current] or {count=0,times={}}
    check("41% hull activates the "..pattern.." on the ordinary weapon scheduler",
        boss:GetNW2Bool("D6_ReactorOvercharge") and current.tell==pattern and current.aim:Distance(aim)<.001 and moved)
    check("three bursts emit live rounds in the "..pattern.." pattern",
        table.Count(actual.times)==3 and actual.count>=25,
        ("rounds %d, waves %d"):format(actual.count,table.Count(actual.times)))
    pattern=nil
    completed=completed+1
    if completed==2 then finish() end
end)
