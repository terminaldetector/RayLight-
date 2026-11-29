if not SERVER then return end
D6_Swarm = {}
local S = D6_Swarm
local members = setmetatable({}, {__mode="k"})
local claims = setmetatable({}, {__mode="k"})
local anchors = {heavy=true, heavy_elite=true, arc_elite=true, rocket_strider=true, plasma_strider=true}
local priority = {anchor=9, gravity=6, support=4, screen=3, rear=2, flank=1}
local range, limit = 1450, 8
local attackPause = .18

local function alive(ent)
    return IsValid(ent) and not ent.D6_Dead and ent:Health()>0
end

function S.Register(ent, art)
    local role = anchors[ent.D6_Variant] and "anchor" or art.role
    if not role then return end
    members[ent] = {entity=ent, role=role, faction=art.faction}
    ent:CallOnRemove("D6_SwarmMember", function(unit) members[unit]=nil end)
end

function S.GetPlan(ent)
    local member = members[ent]
    return member and member.plan
end

local function apply(member, plan)
    member.plan = plan
    local ent = member.entity
    ent:SetNW2Entity("D6_SwarmLeader", plan and plan.leader or NULL)
    ent:SetNW2Int("D6_SwarmSlot", plan and plan.slot or 0)
    ent:SetNW2String("D6_SwarmPhase", plan and plan.phase or "")
end

local function rank(member)
    if member.role=="gravity" and member.entity:GetNW2Int("D6_GravityLoad", 0)>0 then return 11 end
    return priority[member.role]
end

local function greater(a, b)
    local ra, rb = rank(a), rank(b)
    if ra==rb then return a.entity:EntIndex()<b.entity:EntIndex() end
    return ra>rb
end

-- Relative to WorldSpaceCenter. Collision bounds follow the actual heavy or
-- Workshop body rather than the nominal radius of the scanner it replaced.
function S.Bounds(ent, minimum)
    local center = ent:WorldSpaceCenter()
    local lo, hi = ent:WorldSpaceAABB()
    local r = minimum or 10
    lo,hi=lo-center,hi-center
    return Vector(math.min(lo.x,-r),math.min(lo.y,-r),math.min(lo.z,-r)),
        Vector(math.max(hi.x,r),math.max(hi.y,r),math.max(hi.z,r))
end

function S.Trace(ent, from, to, minimum)
    local lo,hi=S.Bounds(ent,minimum)
    return util.TraceHull({start=from,endpos=to,mins=lo,maxs=hi,mask=MASK_NPCSOLID,
        filter=function(candidate) return candidate~=ent and not candidate.D6_IsProjectile end})
end

local function observe(member, now)
    local ent = member.entity
    -- Run at director frequency; role controllers reuse this observed sample.
    local reach = ent.D6_Loadout and math.max(ent.D6_Loadout.rangeMax or 900,900)*2 or 3000
    local target,point=D6_EnemyAI.Observe(ent,reach,now)
    local memory=ent.D6_Observation
    member.target = target or (point and memory and memory.target)
    member.point, member.visible = point, IsValid(target)
    if target then member.seen=memory.untilTime end
end

local function place(groups, member)
    local origin=member.entity:WorldSpaceCenter()
    local knobs=member.entity.D6_Swarm
    local reach=istable(knobs) and math.Clamp(tonumber(knobs.radius) or range,160,range) or range
    local closest,best=nil,reach^2
    for _,group in ipairs(groups) do
        if #group.members>=limit or group.target~=member.target or group.faction~=member.faction then continue end
        local leader=group.members[1].entity
        local center=leader:WorldSpaceCenter()
        local span=origin:DistToSqr(center)
        if span<best and not util.TraceLine({start=origin,endpos=center,mask=MASK_SOLID_BRUSHONLY}).Hit then
            closest,best=group,span
        end
    end
    if not closest then
        closest={members={},target=member.target,faction=member.faction}
        groups[#groups+1]=closest
    end
    closest.members[#closest.members+1]=member
end

local function roomAt(ent, origin, point)
    if not util.IsInWorld(point) then return false end
    local tr=S.Trace(ent,origin,point)
    return not tr.Hit
end

local function formationPoint(member, i, center, axis, anchorWidth, escort)
    local ent,role=member.entity,member.role
    local origin=ent:WorldSpaceCenter()
    local side=(i%2==0 and 1 or -1)
    local tier=math.floor((i-2)/2)
    local vertical=({86,-108,164,-168,112,-125,220})[i-1]
    local rear=role=="rear" and 260 or (role=="support" and 152 or 0)
    local wing=anchorWidth+(role=="flank" and 186 or 106)+tier*28
    local forward=rear>0 and -(anchorWidth+rear) or (escort and 110 or 58)
    local front=axis:Forward()*forward
    local lateral=axis:Right()*side*wing
    local elevation=axis:Up()*vertical
    -- If the authored slot does not fit, try bending the lane around the
    -- same side/height, then stay clear behind the anchor in a tight shaft.
    for _,offset in ipairs({front+lateral+elevation,front+lateral*.68-elevation*1.2,
        -axis:Forward()*(anchorWidth+100+(i-1)*58)+elevation*.53}) do
        local point=center+offset
        if roomAt(ent,origin,point) then return point end
    end
    return origin
end

local function shareState(group, used, now)
    local state
    for _,member in ipairs(group.members) do
        local old=member.plan and member.plan.shared
        if old and old.target==group.target and not used[old] then state=old; break end
    end
    if not state then state={target=group.target,requests={},turnAt=now+attackPause} end
    used[state]=true

    -- A warning starts a per-actor claim before the next director tick. Its
    -- holder must survive roster changes. If two squads merge, prefer an
    -- existing squad holder and then the earliest committed attack.
    local roster,holder,chosen={}
    for _,member in ipairs(group.members) do
        local ent=member.entity
        roster[ent]=true
        local claim=claims[ent]
        if not claim then continue end
        if claim.target~=group.target or now>=claim.expires then
            claims[ent]=nil
        elseif not chosen or (claim.grouped and not chosen.grouped) or (claim.grouped==chosen.grouped
            and (claim.committedAt<chosen.committedAt
                or (claim.committedAt==chosen.committedAt and ent:EntIndex()<holder:EntIndex()))) then
            holder,chosen=ent,claim
        end
    end
    for ent in pairs(roster) do
        if ent~=holder then claims[ent]=nil end
    end
    for ent in pairs(state.requests) do
        if not roster[ent] or ent==holder then state.requests[ent]=nil end
    end
    if chosen then
        chosen.grouped=#group.members>1
        state.active,state.untilTime=holder,chosen.expires
        state.turnAt=chosen.expires+attackPause
    elseif state.active then
        if not roster[state.active] then state.turnAt=math.max(state.turnAt,now+.25) end
        state.active,state.untilTime=nil,nil
    end
    return state
end

local function formation(group, now, used)
    local first=group.members[1]
    local leader=first.entity
    local escort=first.role=="gravity" and leader:GetNW2Int("D6_GravityLoad",0)>0
    local anchor=leader:WorldSpaceCenter()
    local point,seen,visible
    for _,member in ipairs(group.members) do
        if member.point and (not seen or (member.seen or 0)>seen) then
            point,seen=member.point,member.seen or 0
        end
        visible=visible or member.visible
    end
    local shared=shareState(group,used,now)
    local direction=point and point-anchor or leader:GetForward()*600
    local distance=direction:Length()
    -- Carry the deck through vertical crossings independently of the
    -- player's camera. Retain the frame when replacing a fallen leader.
    local axis=D6_Attitude.AimFrame(direction,shared.frame or leader:GetAngles())
    shared.frame=axis
    local phase=escort and "escort" or (not point and "patrol" or (not visible and "search"
        or (distance<235 and "disengage" or (distance>700 and "approach" or "attack"))))
    local count=#group.members
    local lo,hi=S.Bounds(leader)
    local width=math.max(-lo.x,-lo.y,hi.x,hi.y)
    for i,member in ipairs(group.members) do
        local changed=member.plan and member.plan.leader~=leader
        apply(member,{leader=leader,target=group.target,targetPoint=point,frame=axis,
            goal=i==1 and anchor or formationPoint(member,i,anchor,axis,width,escort),slot=i,phase=phase,
            regroup=changed and now+.36 or (member.plan and member.plan.regroup),
            role=member.role,members=group.members,count=count,shared=shared})
    end
end

local function update()
    if not D6_Session.IsArena() then return end
    local now=CurTime()
    local available,groups,used={},{},{}
    for ent,member in pairs(members) do
        if not alive(ent) then members[ent]=nil; continue end
        if ent.D6_SwarmExclude then apply(member); continue end
        observe(member,now)
        available[#available+1]=member
    end
    table.sort(available,greater)
    for _,member in ipairs(available) do place(groups,member) end
    for _,group in ipairs(groups) do formation(group,now,used) end
end

timer.Create("D6_SwarmDirector",.16,0,update)

-- Fair once staged: later callers cannot jump ahead of a living earlier
-- bidder. Requests from stale or aborted approaches expire by themselves.
function S.ReserveAttack(ent, target, now, duration)
    local plan=S.GetPlan(ent)
    if not plan or plan.count<2 then
        local claim=claims[ent]
        if claim and now<claim.expires then return claim.target==target and now+duration<=claim.expires end
        claims[ent]={target=target,expires=now+duration,committedAt=now,grouped=false}
        return true
    end
    if plan.target~=target or now<(plan.regroup or 0) then return false end
    local state=plan.shared
    if state.active==ent and now<state.untilTime then return now+duration<=state.untilTime end
    if state.active and (not alive(state.active) or now>=state.untilTime) then state.active=nil end
    local req=state.requests[ent]
    if not req or req.expires<=now then
        req={at=now}
        state.requests[ent]=req
    end
    req.expires=now+.25
    if state.active or now<state.turnAt then return false end
    for other,waiting in pairs(state.requests) do
        if other~=ent and waiting.expires>now and alive(other) and (waiting.at<req.at
            or (waiting.at==req.at and other:EntIndex()<ent:EntIndex())) then return false end
    end
    state.requests[ent]=nil
    state.active,state.untilTime=ent,now+duration
    claims[ent]={target=target,expires=state.untilTime,committedAt=now,grouped=true}
    state.turnAt=state.untilTime+attackPause
    return true
end

function S.ReleaseAttack(ent, now)
    claims[ent]=nil
    local plan=S.GetPlan(ent)
    if not plan then return end
    local state=plan.shared
    state.requests[ent]=nil
    if state.active==ent then
        state.active=nil
        state.turnAt=now+attackPause
    end
end

function S.HoldsAttack(ent, target, now)
    local plan=S.GetPlan(ent)
    local claim=claims[ent]
    return claim~=nil and claim.target==target and now<claim.expires and (not plan or plan.count<2
        or (plan.target==target and plan.shared.active==ent and now<plan.shared.untilTime))
end

function S.AllowsFire(ent, now, target, duration)
    local plan=S.GetPlan(ent)
    if plan and (plan.role=="support" or plan.role=="gravity") then return true end
    target=target or (plan and plan.target)
    return S.HoldsAttack(ent,target,now) or S.ReserveAttack(ent,target,now,duration or .65)
end

function S.Avoid(ent, wanted, minimum)
    local speed = wanted:Length()
    if speed<=1 then return wanted end
    local aim = wanted/speed
    local look = math.Clamp(speed*.34,64,320)
    local origin = ent:WorldSpaceCenter()
    local function probe(dir) return S.Trace(ent,origin,origin+dir*look,minimum) end
    local hit = probe(aim)
    if not hit.Hit then return wanted end
    if hit.StartSolid then return vector_origin end
    local tangent = aim-hit.HitNormal*math.min(0,aim:Dot(hit.HitNormal))
    local axes = aim:Angle()
    local best,clear=aim,hit.Fraction
    for _,candidate in ipairs({tangent,axes:Right()*.9+aim*.43,-axes:Right()*.9+aim*.43,
        axes:Up()*.9+aim*.43,-axes:Up()*.9+aim*.43}) do
        if candidate:LengthSqr()<.02 then continue end
        local dir=candidate:GetNormalized()
        local test=probe(dir)
        if test.Fraction>clear+.02 then best,clear=dir,test.Fraction end
    end
    if clear<.16 then return vector_origin end
    return best*speed*math.min(clear*.86,.84)
end

function S.Steering(ent, fallback, maxSpeed)
    local plan=S.GetPlan(ent)
    if not plan or plan.count<2 then return fallback and S.Avoid(ent,fallback) end
    local config=istable(ent.D6_Swarm) and ent.D6_Swarm or {}
    local cap=math.Clamp(tonumber(config.maxSpeed) or maxSpeed,100,1350)
    local separationRange=math.Clamp(tonumber(config.sepDist) or 144,48,280)
    local separation=Vector()
    local origin=ent:WorldSpaceCenter()
    local weight=math.Clamp(tonumber(config.separation) or 2.8,0,10)
    local cohesion=math.Clamp(tonumber(config.cohesion) or .8,0,4)
    local alignment=math.Clamp(tonumber(config.alignment) or 1,0,4)
    local pursuit=math.Clamp(tonumber(config.target) or 2.2,0,7)
    for _,neighbor in ipairs(plan.members) do
        local other=neighbor.entity
        if other==ent or not alive(other) then continue end
        local away=origin-other:WorldSpaceCenter()
        local distance=away:Length()
        if distance<separationRange and distance>.01 then
            separation=separation+away/distance*((separationRange-distance)*weight)
        end
    end
    local own=fallback or vector_origin
    local escort=plan.phase=="escort" and ent~=plan.leader
    local planVel=(plan.goal-origin)*(escort and 3.35 or 2.15)*(cohesion/.8)
    local leaderVel=ent~=plan.leader and IsValid(plan.leader) and plan.leader:GetVelocity() or vector_origin
    local keepOwn=ent==plan.leader and 1 or (escort and .16 or .27)
    local blend=planVel+leaderVel*alignment*.27+own*(keepOwn*pursuit/2.2)+separation
    if blend:LengthSqr()>cap^2 then blend=blend:GetNormalized()*cap end
    return S.Avoid(ent,blend)
end

hook.Add("D6_DroneCrossedGate","D6_SwarmTransit",function(ent)
    S.ReleaseAttack(ent,CurTime())
    local member=members[ent]
    if member then apply(member) end
    ent.D6_Observation=nil
    ent.D6_Investigation=nil
end)

cvars.AddChangeCallback("d6_profile",function()
    if D6_Session.IsArena() then return end
    table.Empty(claims)
    for ent,member in pairs(members) do if IsValid(ent) then apply(member) end end
end,"D6_SwarmProfile")
