-- Run on a clean dedicated Sandbox gm_flatgrass with sv_hibernate_think 1.
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" then return end

local tag, prefix = "D6AttitudeVerify", "[D6 ATTITUDE QA] "
local forward, up = Vector(1,0,0), Vector(0,0,1)
local origin = Vector(-3390,100,-12240)
local profile = {angPower=350, angInertia=.83, angMax=440, rollMul=1.6, bankGain=1.2, bankMax=62}
local npc, body, classic, pilot
local stage, phaseStart, initial, basis
local height, side, upsideDown, backwards, lastPosition, maxTurn, maxJump
local seenPole, crossedPole, banked, firedAtPilot
local checks, failures = 0, 0
local began = CurTime()

local function check(name, ok, detail)
    checks = checks+1
    if not ok then failures = failures+1 end
    MsgN(prefix .. (ok and "PASS | " or "FAIL | ") .. name .. (detail and " | " .. detail or ""))
    return ok
end

local function finish()
    timer.Remove(tag)
    hook.Remove("StartCommand",tag)
    if IsValid(npc) then npc:Remove() end
    if IsValid(classic) then classic:Remove() end
    if IsValid(pilot) then pilot:Kick("attitude verification finished") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function start(test, position, velocity, angle)
    if IsValid(npc) then npc:Remove() end
    npc=ents.Create("d6_combat_drone")
    npc:SetPos(position)
    npc:SetAngles(angle)
    npc:Spawn()
    body=npc:GetPhysicsObject()
    body:EnableGravity(false)
    body:Wake()
    body:SetVelocity(velocity)
    stage,phaseStart,initial,basis=test,CurTime(),position,angle
    height,side,upsideDown,backwards,maxTurn,maxJump=0,0,1,1,0,0
    lastPosition=position
end

if not check("shared flight attitude is loaded", D6_Attitude and D6_Attitude.Step) then finish(); return end
local prior = Angle(-84,34,29)
local before = D6_Attitude.AimFrame(Vector(.012,0,1),prior)
local after = D6_Attitude.AimFrame(Vector(-.012,0,1),before)
local reverse = D6_Attitude.AimFrame(-prior:Forward(),prior)
check("aim frame carries its side across the pole and preserves up on an exact reversal",
    before:Right():Dot(after:Right())>.995 and reverse:Up():Dot(prior:Up())>.999
    and reverse:Forward():Dot(prior:Forward())<-.999)
start("pole",origin,forward*150,Angle(-70,0,0))

local function run()
    local now=CurTime()
    local elapsed=now-phaseStart
    local dt=engine.TickInterval()
    if now-began>16 then check("verified sequence completes",false,stage); finish(); return end
    if stage=="pole" then
        local desired=Angle(-70-math.min(elapsed*38,48),0,0):Forward()*160
        D6_Attitude.Step(npc,body,dt,profile,desired,nil,0)
        body:SetVelocity(desired)
        local angle=npc:GetAngles()
        seenPole=seenPole or angle:Forward().z>.995
        crossedPole=crossedPole or (seenPole and angle:Forward().x<-.24)
        local continuity=math.min(angle:Forward():Dot(basis:Forward()),angle:Up():Dot(basis:Up()))
        maxTurn=math.max(maxTurn, math.deg(math.acos(math.Clamp(continuity,-1,1))))
        basis=angle
        if elapsed>1.8 then
            check("real body passes the vertical pole continuously past ninety degrees", seenPole and crossedPole and maxTurn<16,
                ("peak orientation step %.2f degrees"):format(maxTurn))
            start("barrel",origin,forward*340,Angle())
        end
        return
    end
    if stage=="barrel" or stage=="split_s" or stage=="immelmann" or stage=="inverted_s" then
        if elapsed<.10 then return end
        if not npc.D6_AttitudeStarted then
            npc.D6_AttitudeStarted=true
            local kind=stage=="inverted_s" and "split_s" or stage
            if not check(stage .. " starts after a real swept-volume clearance test",
                D6_Attitude.StartManeuver(npc,kind,now,forward*340)) then finish(); return end
        end
        local active=npc.D6_Maneuver
        if not active then
            if stage=="barrel" then
                check("barrel inverts its actual body and deflects real position laterally and vertically",
                    upsideDown<-.92 and side>14 and height>13 and maxJump<80,
                    ("up %.2f, lateral %.1f, vertical %.1f"):format(upsideDown,side,height))
                start("split_s",origin,forward*340,Angle())
            elseif stage=="split_s" then
                check("split-S rolls inverted, dives and exits on a reversed physical heading",
                    upsideDown<-.93 and height>65 and backwards<-.92 and maxJump<80,
                    ("up %.2f, dive %.1f, heading %.2f"):format(upsideDown,height,backwards))
                start("immelmann",origin,forward*340,Angle())
            elseif stage=="immelmann" then
                check("Immelmann climbs and reverses heading before rolling back upright",
                    npc:GetPos().z-initial.z>65 and backwards<-.92 and npc:GetUp():Dot(up)>.85 and maxJump<80,
                    ("rise %.1f, heading %.2f, final up %.2f"):format(npc:GetPos().z-initial.z,backwards,npc:GetUp():Dot(up)))
                start("inverted_s",origin,forward*340,Angle(0,0,180))
            else
                check("a split-S begun inverted follows the local down axis",
                    npc:GetPos().z-initial.z>65 and backwards<-.92 and maxJump<80,
                    ("rise %.1f along local down, heading %.2f"):format(npc:GetPos().z-initial.z,backwards))
                local wall=Vector(-451,5,-12642)
                start("blocked",wall,forward*350,Angle())
            end
            return
        end
        local wanted=D6_Attitude.ManeuverVelocity(npc,forward*340,now)
        D6_Attitude.Step(npc,body,dt,profile,wanted,initial+Vector(0,1500,0),.45)
        body:SetVelocity(wanted)
        local point=npc:GetPos()
        local angle=npc:GetAngles()
        side=math.max(side,math.abs(point.y-initial.y))
        height=math.max(height,math.abs(point.z-initial.z))
        upsideDown=math.min(upsideDown,angle:Up():Dot(up))
        backwards=math.min(backwards,body:GetVelocity():GetNormalized():Dot(forward))
        maxJump=math.max(maxJump,(point-lastPosition):Length())
        lastPosition=point
        return
    end
    if stage=="blocked" then
        if elapsed<.10 then return end
        body:SetVelocity(forward*350)
        check("geometry rejects a stunt toward an adjacent solid wall",
            not D6_Attitude.StartManeuver(npc,"barrel",now,forward*350))
        npc:Remove()
        pilot=player.CreateNextBot("D6 Attitude Target")
        if not check("classic behavior receives an actual visible pilot",IsValid(pilot)) then finish(); return end
        pilot:SetPos(origin+Vector(430,0,0))
        pilot:GodEnable()
        classic=SpawnEnemyDrone(pilot,"npc_cscanner","mg",origin)
        if not check("stock classic MG factory creates a D6 body", IsValid(classic)) then finish(); return end
        hook.Add("StartCommand",tag,function(ply,cmd)
            if ply~=pilot or not IsValid(classic) then return end
            local aim=(classic:WorldSpaceCenter()-ply:GetShootPos()):Angle()
            cmd:ClearButtons()
            cmd:ClearMovement()
            cmd:SetViewAngles(aim)
            ply.D6AngSynced=aim
        end)
        stage,phaseStart="classic",now
        return
    end
    if stage=="classic" then
        if not firedAtPilot then
            for _, shot in ipairs(ents.FindByClass("d6_projectile")) do
                if shot:GetOwner()==classic then
                    local where, velocity=D6_Wep.ProjectileMotion(shot)
                    if where and velocity then
                        local sight=(pilot:WorldSpaceCenter()-where):GetNormalized()
                        firedAtPilot=velocity:GetNormalized():Dot(sight)>.82
                    end
                end
                if firedAtPilot then break end
            end
        end
        local maneuver=classic.D6_Maneuver
        if maneuver and maneuver.kind=="banked_dodge" then
            local angle=classic:GetAngles()
            local planeUp=(up-angle:Forward()*up:Dot(angle:Forward())):GetNormalized()
            banked=banked or angle:Up():Dot(planeUp)<.93
        end
        if (banked and firedAtPilot) or elapsed>7 then
            check("ordinary MG enemy selects visibly banked evasion while the pilot tracks it",
                banked and classic.D6_LastManeuver=="banked_dodge")
            check("classic weapon loop still fires real reserved shots toward the pilot", firedAtPilot)
            finish()
        end
    end
end

timer.Create(tag, .015, 0, function()
    local ok, err=xpcall(run,debug.traceback)
    if not ok then check("runtime executes without a Lua error",false,err); finish() end
end)
