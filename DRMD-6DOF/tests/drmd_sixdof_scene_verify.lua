-- Run with lua_openscript drmd_sixdof_scene_verify.lua on an empty dedicated gm_flatgrass Sandbox.
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass"
    or engine.ActiveGamemode() ~= "sandbox" then return end

local name = "D6SixDOFSceneQA"
local prefix = "[D6 SixDOF Scene QA] "
if timer.Exists(name) then return end
for _, p in ipairs(player.GetAll()) do
    if not p:IsBot() or p:Nick() ~= "SourceTV" then return end
    D6_Session.DisableFlight(p)
    p:Spectate(OBS_MODE_ROAMING)
    p:SetSolid(SOLID_NONE)
end

local pilot = player.CreateNextBot("Abaddon 6DOF QA")
local actors, origins, fired, rounds = {}, {}, {}, {}
local checks, failures = 0, 0
local boss, lock, fixedAim, dodge, pilotView, warning, oldBoss, firstVolley
local stage, startAt, deadline = "arrive", CurTime() + .65, CurTime() + 25

local function check(label, passed, detail)
    checks = checks + 1
    if not passed then failures = failures + 1 end
    MsgN(prefix .. (passed and "PASS" or "FAIL") .. " | " .. label .. (detail and " | " .. tostring(detail) or ""))
    return passed
end

local function stop()
    timer.Remove(name)
    hook.Remove("StartCommand", name)
    hook.Remove("OnEntityCreated", name)
    D6_Scenes.Clear()
    timer.Simple(.13, function()
        local lingering = 0
        for round in pairs(rounds) do if IsValid(round) then lingering = lingering + 1 end end
        check("reset removes all scene actors and their live rounds",
            #ents.FindByName("d6_scene_sixdof_*") == 0 and lingering == 0)
        if IsValid(pilot) then pilot:Kick() end
        MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
    end)
end

hook.Add("StartCommand", name, function(ply, cmd)
    if ply ~= pilot then return end
    cmd:ClearButtons()
    cmd:ClearMovement()
    if pilotView then cmd:SetViewAngles(pilotView) end
    if stage == "dodge" then cmd:SetButtons(bit.bor(IN_MOVERIGHT, IN_JUMP)) end
end)

hook.Add("OnEntityCreated", name, function(ent)
    if ent:GetClass() ~= "d6_projectile" then return end
    timer.Simple(0, function()
        if not IsValid(ent) then return end
        local shooter = ent:GetOwner()
        if not origins[shooter] then return end
        fired[shooter] = (fired[shooter] or 0) + 1
        rounds[ent] = true
    end)
end)

local function formation()
    local leader, slots, moved, lowest, highest = nil, {}, 0, math.huge, -math.huge
    for _, ent in ipairs(actors) do
        local plan = IsValid(ent) and D6_Swarm.GetPlan(ent)
        if not plan or plan.target ~= pilot or not IsValid(plan.leader)
            or (leader and plan.leader ~= leader) or slots[plan.slot] then return end
        leader, slots[plan.slot] = plan.leader, true
        lowest, highest = math.min(lowest, plan.goal.z), math.max(highest, plan.goal.z)
        if ent:GetPos():DistToSqr(origins[ent]) >= 50 ^ 2 then moved = moved + 1 end
    end
    return leader, highest - lowest, moved
end

timer.Create(name, .03, 0, function()
    if not IsValid(pilot) or not pilot:Alive() or CurTime() > deadline then
        check("live scenario completed before timeout", false, stage)
        stop()
        return
    end

    if stage == "arrive" then
        if CurTime() < startAt then return end
        local ok, why = D6_Scenes.Start(pilot, "sixdof")
        if not check("production 6DOF scene opens from Sandbox", ok, ok and game.GetMap() or why) then stop(); return end
        pilot:GodEnable()
        pilotView = pilot:EyeAngles()
        check("pilot arrives in active 6DOF flight", pilot:GetNWBool("D6On"))
        boss = ents.FindByName("d6_scene_sixdof_enforcer")[1]
        if not check("full-sized Enforcer spawns above the pilot", IsValid(boss)
            and boss.D6_Variant == "heavy_elite" and boss:GetPos().z > pilot:GetPos().z + 120) then stop(); return end
        actors = ents.FindByName("d6_scene_sixdof_*")
        if not check("Enforcer and four production flying units spawn", #actors == 5) then stop(); return end
        for _, ent in ipairs(actors) do origins[ent] = ent:GetPos() end
        stage = "observe"
    elseif stage == "observe" then
        if not IsValid(boss) then check("Enforcer survives while preparing", false); stop(); return end
        local leader, elevations, moved = formation()
        local attack = boss.D6_LockedAttack
        if not leader or elevations < 80 or moved < 3 or not attack or not isvector(attack.aim)
            or (attack.fireAt or 0) - CurTime() < .33 then return end
        check("five drones use distinct slots and elevations in a moving wing", true,
            ("%s · %.1f SU height spread"):format(leader.D6_Variant, elevations))
        warning = boss:GetNW2String("D6_BossTell", "")
        if not check("SixDOF boss gives a real committed attack warning", warning ~= "", warning) then stop(); return end
        lock, fixedAim, dodge = attack, attack.aim * 1, pilot:GetPos()
        stage = "dodge"
    elseif stage == "dodge" then
        if pilot:GetPos():DistToSqr(dodge) < 170 ^ 2 then return end
        check("live input changes the pilot's altitude and firing lane", pilot:GetPos().z - dodge.z > 45,
            ("%.1f SU rise"):format(pilot:GetPos().z - dodge.z))
        check("committed burst keeps its initial aim through the dodge",
            boss.D6_LockedAttack == lock and lock.aim:DistToSqr(fixedAim) < .01)
        stage = "recovery"
    elseif stage == "recovery" then
        if CurTime() < (lock.endAt or math.huge) or (fired[boss] or 0) < 1 then return end
        check("Enforcer launches live projectiles and enters recovery",
            CurTime() < (lock.readyAt or 0), ("%d rounds"):format(fired[boss]))
        firstVolley = fired[boss]
        stage = "turns"
    elseif stage == "turns" then
        local swarmShots = 0
        for ent, count in pairs(fired) do if ent ~= boss then swarmShots = swarmShots + count end end
        local second = boss.D6_LockedAttack
        if swarmShots == 0 or not second or second == lock or CurTime() < (second.endAt or math.huge)
            or fired[boss] <= firstVolley then return end
        check("the escort fires by the next Enforcer turn", true, ("%d rounds"):format(swarmShots))
        check("the next Enforcer turn changes the attack with real shots",
            second.tell ~= warning, ("%s → %s · %d rounds"):format(warning, second.tell, fired[boss] - firstVolley))
        oldBoss = boss
        stage = "restart"
        D6_Scenes.Clear()
    elseif stage == "restart" and not IsValid(oldBoss) then
        local ok = D6_Scenes.Start(pilot, "sixdof")
        local replacement = ents.FindByName("d6_scene_sixdof_enforcer")[1]
        check("the standard scene startup works again after reset",
            ok and IsValid(replacement) and replacement ~= oldBoss and #ents.FindByName("d6_scene_sixdof_*") == 5)
        stop()
    end
end)
