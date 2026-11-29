-- Empty dedicated gm_flatgrass. Uses real entities, traces and VPhysics.
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" then return end
local G = D6_Gates
local a, b = Vector(-3600,500,-12000), Vector(-2400,500,-11920)
local entry, exit = G.CreateAuthoredPair(a, Angle(0,0,0), b, Angle(90,0,0))
local failed, checks = 0, 0
local function check(name, pass)
    checks = checks + 1
    if not pass then failed = failed+1 end
    MsgN("[D6 Portal QA] " .. (pass and "PASS " or "FAIL ") .. name)
end
check("authored pair linked both ways",IsValid(entry) and IsValid(exit) and entry:GetLinkedGate()==exit and exit:GetLinkedGate()==entry)
if not IsValid(entry) or not IsValid(exit) then return end
local from, incoming = a+Vector(60,0,0),Vector(-1000,0,0)
local shot = ents.Create("d6_projectile")
shot:SetPos(from)
shot:Spawn()
shot.D6_Impact = function() error("unexpected open-air impact") end
local state = {last=from,velocity=incoming,extents=Vector(2,2,2),filter=shot}
local result = D6_Wep.StepProjectile(shot,state,.12)
check("rotated shot advances exactly the remaining 65 units",result=="portal"
    and state.last:Distance(b+Vector(0,0,-74)) < .1 and state.velocity:Distance(Vector(0,0,-1000)) < .1
    and shot:GetNW2Int("D6_ShotTrailEpoch",0)==1)
local beam, ray, pieces = G.TraceBeam(from,incoming,140,shot)
check("laser has two visible segments and conserved range",#pieces==2 and ray:Dot(exit:GetForward())>.999
    and math.abs(pieces[1][1]:Distance(pieces[1][2])+pieces[2][1]:Distance(pieces[2][2])-140)<.1)
local pos, length = G.VisibleAim(from,b+exit:GetForward()*100,shot)
check("sight uses both clear segments",pos and pos:Distance(a)<.1 and length<162)
local function prop(model,where)
    local ent = ents.Create("prop_physics")
    ent:SetModel(model)
    ent:SetPos(where)
    ent:Spawn()
    return ent,ent:GetPhysicsObject()
end
local cover, body = prop("models/props_junk/wood_crate001a.mdl", b+exit:GetForward()*16)
body:EnableMotion(false)
local denied = G.MoveShot(shot,from,from+incoming*.12,2,incoming,1)
check("solid exit rejects shot and hides target",not denied and not G.VisibleAim(from,b+exit:GetForward()*100,shot))
cover:Remove()
local offset = entry:GetRight()*(G.width-1)
check("edge traversal rejects protruding hull",not G.MoveShot(shot,from+offset,from+offset+incoming*.12,3,incoming,1))
local oldAngle = Angle(22,65,37)
local back = G.MapAngles(G.MapAngles(oldAngle,entry,exit),exit,entry)
check("inverse transform preserves roll",back:Forward():Dot(oldAngle:Forward())>.99999 and back:Up():Dot(oldAngle:Up())>.99999)
shot:Remove()
local can, physics = prop("models/props_junk/PopCan01a.mdl",a+Vector(95,0,0))
physics:EnableGravity(false)
physics:EnableDrag(false)
physics:SetVelocity(incoming*.65)
physics:AddAngleVelocity(Vector(30,0,0))
physics:Wake()
timer.Simple(.32,function()
    check("free rotating prop exits in the new direction",IsValid(can)
        and can:GetPos():Distance(b)<220 and physics:GetVelocity():Dot(exit:GetForward())>600
        and physics:GetAngleVelocity():Length()>5)
    if IsValid(can) then can:Remove() end
    local drone = ents.Create("d6_combat_drone")
    drone:SetPos(a + Vector(140,0,0))
    drone:Spawn()
    local target = b + exit:GetForward()*160
    drone:SetNW2String("D6_ArtVariant","heavy_elite")
    check("oversized NPC has no flight edge",not G.FlightRoute(drone,drone:WorldSpaceCenter(),target))
    drone:SetNW2String("D6_ArtVariant","laser")
    local route = D6_NavFindPath(drone:WorldSpaceCenter(),target,drone)
    check("compact drone selects directed wall-to-ceiling route",route and route[2].gate==entry and route[2].exit==exit)
    drone.D6_PathIdx = 2
    if route then D6_PathFollow(drone,route,590) end
    local engine = drone:GetPhysicsObject()
    engine:EnableDrag(false)
    engine:SetVelocity(incoming*.6)
    engine:Wake()
    timer.Simple(.40,function()
        check("NPC takes edge once, advancing its route and rotating thrust",IsValid(drone)
            and drone:GetPos():Distance(b)<220 and drone.D6_PathIdx==3 and not drone.D6_RouteGate
            and drone.D6_DesiredVel:Dot(exit:GetForward())>450)
        if IsValid(drone) then drone:Remove() end
        entry:Remove()
        timer.Simple(.12,function()
            check("removing authored source retires the pair",not IsValid(entry) and not IsValid(exit))
            MsgN(("[D6 Portal QA] COMPLETE %d checks, %d failures"):format(checks,failed))
        end)
    end)
end)
