-- Dedicated d6_reactor_escape, after InitPostEntity on an empty server.
-- Exercise actual 6DOF movement, hurt bounds and reactor lifecycle on the authored BSP.
if not SERVER or not game.IsDedicated() or game.GetMap() ~= D6_Mission.Reactor then return end

local count,failed=0,0
local function check(name,pass,detail)
    count=count+1
    if not pass then failed=failed+1 end
    print(("[D6 Reactor QA] %s | %s%s"):format(pass and "PASS" or "FAIL",name,detail and (" | "..tostring(detail)) or ""))
end
local function wait(label,seconds,predicate,done)
    local endAt=CurTime()+seconds
    timer.Create("D6ReactorTactics"..label,.02,0,function()
        local result=predicate()
        if not result and CurTime()<endAt then return end
        timer.Remove("D6ReactorTactics"..label)
        done(result)
    end)
end
local function pilotAt(actor,pilot)
    local height = (pilot:WorldSpaceCenter()-pilot:GetPos()).z
    for _,delta in ipairs({Vector(-492,0,35),Vector(0,-482,78),Vector(0,460,65),Vector(520,0,125),Vector(-265,-230,105),Vector(0,0,465)}) do
        local center=actor:GetPos()+delta
        local mins,maxs=D6_Spatial.PlayerHull(pilot)
        local position=center-Vector(0,0,height)
        local room=util.TraceHull({start=position,endpos=position,mins=mins,maxs=maxs,mask=MASK_SOLID_BRUSHONLY})
        if room.StartSolid or not util.IsInWorld(position) or util.TraceLine({start=center,endpos=actor:GetPos(),mask=MASK_SOLID_BRUSHONLY}).Hit then continue end
        pilot:SetPos(position)
        pilot.D6Vel=Vector()
        return true
    end
end
local function damage(from,core,amount)
    D6_Wep.DirectDamage(from,from:GetWeapon("weapon_d6_mg"),core,amount,DMG_BULLET)
end
local function finish()
    print(("[D6 Reactor QA] COMPLETE | %d checks | %d failures"):format(count,failed))
end
local function verifyEvacuation(bot, core, state)
    bot:GodEnable()
    damage(bot,core,1000)
    check("core collapse starts the unchanged 58-second evacuation and cancels phase hazards",
        core:GetReactorPhase()==D6_Reactor.Escape and state.deadline>CurTime()+57.9 and state.hazards==nil)
    local mark=ents.FindByName("d6_reactor_hazard_escape_1")[1]
    if not IsValid(mark) then check("authored escape bank exists",false);finish();return end
    local angle=mark:GetAngles()
    local offset=bot:WorldSpaceCenter()-bot:GetPos()
    bot:SetPos(mark:GetPos()+angle:Forward()*168+angle:Right()*100-offset)
    bot.D6Vel=Vector()
    wait("EscapeWarning",5,function()
        local record=state.hazards
        return record and record.phase==D6_Reactor.Escape and record.pending
    end,function(attack)
        check("escape uses one clearly warned authored lane",attack and attack.kind==3 and #attack.lanes==1)
        wait("EscapeLive",1.6,function() return attack and attack.untilTime end,function(active)
            check("the escape warning becomes a live beam before the original deadline",active and state.deadline>CurTime()+52)
            finish()
        end)
    end)
end

local function fight(bot,core,state)
    local sight=pilotAt(core,bot)
    check("stationary campaign assembly starts behind all three real coolant nodes",sight and state.total==3 and not D6_Reactor.Hittable(core,bot))
    local spawn=core:GetPos()
    local startHP=core:Health()
    wait("Fan",4,function()
        local hazard=state.hazards
        return hazard and hazard.pending and hazard.pending.kind==1 and hazard.pending
    end,function(fan)
        if not fan then check("charged, announced fan",false); finish(); return end
        local byWave,original={0,0},fan.lanes[1][2]
        local far=0
        for _,lane in ipairs(fan.lanes) do byWave[lane[3]]=byWave[lane[3]]+1; far=math.max(far,lane[1]:Distance(lane[2])) end
        check("two visible waves use frozen, BSP-clipped lanes reaching pilot space",byWave[1]>=3 and byWave[2]>=3 and far>400,byWave[1].."/"..byWave[2].." max="..math.floor(far))
        local before=bot:WorldSpaceCenter()
        local hullMin,hullMax=D6_Spatial.PlayerHull(bot)
        local delta
        for _,step in ipairs({Vector(0,1,0),Vector(0,-1,0),Vector(0,0,1),Vector(0,0,-1)}) do
            local tr=util.TraceHull({start=bot:GetPos(),endpos=bot:GetPos()+step*245,mins=hullMin,maxs=hullMax,mask=MASK_SOLID_BRUSHONLY})
            local omitted=true
            for _,lane in ipairs(fan.lanes) do
                if util.DistanceToLine(lane[1],lane[2],before+step*195)<66 then omitted=false;break end
            end
            if not tr.Hit and omitted then delta=step; break end
        end
        if not delta then check("dodge has room on the BSP",false); finish(); return end
        bot:GodDisable()
        bot:SetNWFloat("D6_Shield",100)
        local shield=bot:GetNWFloat("D6_Shield")
        local body=bot:Health()
        bot.D6AngSynced=delta:Angle()
        bot:SetEyeAngles(bot.D6AngSynced)
        bot:SetNWFloat("D6_Energy",100)
        local moved=D6_Mobility.StartDash(bot,Vector())
        local immediate=0
        timer.Simple(.072,function()
            if not IsValid(bot) then return end
            immediate=(bot:WorldSpaceCenter()-before):Dot(delta)
            bot.D6Vel=Vector(); bot.D6ThrustCur=Vector()
        end)
        wait("FanRelease",2.3,function() return state.hazards.fired>=2 end,function(fired)
            timer.Simple(.44,function()
                local travel=(bot:WorldSpaceCenter()-before):Dot(delta)
                check("real scanner displacement dodges the untracked salvo and actual projectiles fire",moved and fired and travel>125 and fan.lanes[1][2]==original
                    and bot:Health()>=body and bot:GetNWFloat("D6_Shield")>=shield-0.05,"axis="..tostring(delta).." dash="..tostring(moved).." immediate="..math.floor(immediate).." travel="..math.floor(travel).." hull="..bot:Health().." shield="..math.floor(bot:GetNWFloat("D6_Shield")))
                bot:GodEnable()
                damage(bot,core,70)
                check("ordinary damage still cannot touch the cooled core",core:Health()==startHP)
                for _,node in ipairs(state.nodes) do damage(bot,node,100) end
                check("three disabled nodes begin heat ramp without opening core early",state.disabled==3 and state.criticalAt>CurTime()+5
                    and not D6_Reactor.Hittable(core,bot) and state.deadline==nil)
                pilotAt(core,bot)
                wait("Ring",8.8,function()
                    return core:GetReactorPhase()==D6_Reactor.Critical and state.hazards and state.hazards.pending
                        and state.hazards.pending.kind==2 and state.hazards.pending
                end,function(ring)
                    if not ring then check("critical ring warning begins",false); finish(); return end
                    check("critical core is exposed and stationary with three actual ring waves",D6_Reactor.Hittable(core,bot)
                        and core:GetCharge()==1 and core:GetPos()==spawn and #ring.shots[1]==9 and #ring.shots[2]==10 and #ring.shots[3]==9)
                    local waves={}
                    for _,lane in ipairs(ring.lanes) do waves[lane[3]]=true end
                    check("all ring waves are announced and a clear omitted sector has a guide",waves[1] and waves[2] and waves[3]
                        and ring.gapGuide and ring.gapGuide[1]:DistToSqr(ring.gapGuide[2])>260^2)
                    core:TakeDamage(21,bot,bot:GetWeapon("weapon_d6_mg"))
                    check("one small attack cannot interrupt the warning",state.hazards.pending==ring and core:Health()==startHP-21)
                    core:TakeDamage(33,bot,bot:GetWeapon("weapon_d6_mg"))
                    local resetTime=state.hazards.nextAt
                    check("54 real damage interrupts the telegraphed attack without shielding the core",state.hazards.pending==nil
                        and core:GetNW2Float("D6_ReactorStaggerUntil")>CurTime()+3 and core:Health()==startHP-54
                        and D6_Reactor.Hittable(core,bot))
                    timer.Simple(1.25,function()
                        check("interrupted ring never releases and recovery gaps attacks",state.hazards.fired==0 and next(state.hazards.shots)==nil
                            and state.hazards.nextAt==resetTime)
                    end)
                    wait("Beam",7,function()
                        return state.hazards.pending and state.hazards.pending.kind==3 and state.hazards.pending
                    end,function(beam)
                        if not beam or #beam.lanes~=2 then check("next wound-up twin bank",false,beam and #beam.lanes);finish();return end
                        local lane=beam.lanes[1]
                        local a=lane[1]+(lane[2]-lane[1]):GetNormalized()*math.min(192,lane[1]:Distance(lane[2])*.42)
                        local _,b=util.DistanceToLine(beam.lanes[2][1],beam.lanes[2][2],a)
                        local offset=bot:WorldSpaceCenter()-bot:GetPos()
                        bot:SetPos((a+b)*.5-offset)
                        bot.D6Vel=Vector()
                        bot:GodDisable()
                        bot:SetNWFloat("D6_Shield",100)
                        local life=bot:Health()
                        wait("Live",2,function() return beam.untilTime end,function(live)
                            if not live then check("beam bank ignites",false);finish();return end
                            timer.Simple(.07,function()
                                check("active parallel beams leave the physical scanner center corridor safe",not beam.hit[bot] and bot:Health()>=life)
                                bot:SetPos(a-offset)
                                bot.D6Vel=Vector()
                                timer.Simple(.12,function()
                                    check("entering the same active line deals real beam damage",beam.hit[bot] and
                                        (bot:Health()<life or bot:GetNWFloat("D6_Shield")<99.9))
                                    verifyEvacuation(bot,core,state)
                                end)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end
timer.Simple(.25,function()
    local bot=player.CreateNextBot("Reactor Tactics QA")
    timer.Simple(.8,function()
        if not IsValid(bot) then check("dedicated test pilot",false);finish();return end
        bot:GodEnable()
        local state=D6_Reactor.Prepare(false)
        local ok=IsValid(bot) and bot.D6On and state and D6_Reactor.StartStory()
        if not ok then check("real map and pilot setup",false);finish();return end
        fight(bot,state.core,state)
    end)
end)
