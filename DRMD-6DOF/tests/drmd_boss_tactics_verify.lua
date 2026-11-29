-- Empty dedicated gm_flatgrass in Sandbox, sv_hibernate_think 1.
-- Server console: lua_openscript drmd_boss_tactics_verify.lua
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" or engine.ActiveGamemode() ~= "sandbox" then return end
for _, playerEntity in ipairs(player.GetAll()) do
    if not playerEntity:IsBot() or playerEntity:Nick() ~= "SourceTV" then return end
end

local tag, prefix = "D6BossTacticsSmoke", "[D6 Boss Tactics QA] "
if timer.Exists(tag) then return end
local tactics = GetConVar("d6_hopper_tactics")
local original = tactics:GetString()
local checks, failures = 0, 0
local pilot, boss, cover
local stage, run
local forward = Vector(1,0,0)
local phases = {
    {name="compact against overhead pilot", form=1, distance=0, height=248, feet=2},
    {name="heavy against overhead pilot", form=2, distance=0, height=240, feet=3},
    {name="heavy in close range", form=2, distance=501, height=80, feet=3, afterVolley=true},
}
local index = 1

local function check(name, pass, detail)
    checks = checks + 1
    if not pass then failures = failures + 1 end
    MsgN(prefix .. (pass and "PASS | " or "FAIL | ") .. name .. (detail and " | " .. detail or ""))
    return pass
end

local function retire()
    if IsValid(boss) then
        for _, class in ipairs({"d6_hopper_round", "d6_projectile"}) do
            for _, shot in ipairs(ents.FindByClass(class)) do if shot:GetOwner() == boss then shot:Remove() end end
        end
        boss:Remove()
    end
    if IsValid(cover) then cover:Remove() end
end

local function finish()
    timer.Remove(tag)
    hook.Remove("StartCommand", tag)
    retire()
    tactics:SetString(original)
    if IsValid(pilot) then pilot:Kick("Boss tactics QA complete") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function floor(x,y)
    return util.TraceLine({start=Vector(x,y,-12350), endpos=Vector(x,y,-12950), mask=MASK_SOLID_BRUSHONLY})
end

local function holdPilot(position, velocity)
    pilot:SetPos(position)
    pilot.D6Vel, pilot.D6ThrustCur = vector_origin, vector_origin
    pilot:SetLocalVelocity(velocity or vector_origin)
    if IsValid(boss) then
        local view = (boss:WorldSpaceCenter()-pilot:EyePos()):Angle()
        pilot:SetEyeAngles(view)
        pilot.D6AngSynced = view
    end
end

local function roundInMode(mode, target, velocity)
    tactics:SetInt(mode)
    holdPilot(target, velocity)
    boss.D6HopperNextScan = 0
    local now = CurTime()
    boss:ObservePilot(now)
    local observed = boss.D6HopperObservation
    if not observed or observed.target ~= pilot or observed.velocity:Dot(velocity) < velocity:LengthSqr()*.95
        or not boss:TryGroundFire(now, observed) then return end
    for _, round in ipairs(ents.FindByClass("d6_hopper_round")) do
        if round:GetOwner() ~= boss or round:IsMarkedForDeletion() then continue end
        local ray=round.D6_HopperFlight
        local result={origin=ray.last, point=observed.point, direction=ray.velocity:GetNormalized(), velocity=observed.velocity}
        round:Remove()
        return result
    end
end

local function hopper(now)
    local target = floor(6200,0).HitPos + Vector(1650,0,830)
    local velocity = Vector(0,456,342)
    holdPilot(target, velocity)
    boss = D6_Session.SpawnHopper(pilot, floor(6200,0).HitPos)
    if not check("Hopper spawns through the arena factory", IsValid(boss)) then finish(); return end
    local originalRound = roundInMode(0, target, velocity)
    local leadRound = roundInMode(1, target, velocity)
    if not check("same visible pilot and muzzle spawn real rounds in both modes", originalRound and leadRound) then finish(); return end
    local ideal = (originalRound.point-originalRound.origin):GetNormalized()
    check("tactics 0 uses the exact original sighted line", originalRound.direction:Dot(ideal) > .9999)
    local transverse = leadRound.direction-ideal
    check("tactics 1 leads two transverse axes into the pilot's observed movement",
        transverse.y > .075 and transverse.z > .045 and transverse:Dot(velocity) > 40,
        ("dy=%.3f dz=%.3f"):format(transverse.y,transverse.z))

    cover = ents.Create("prop_physics")
    cover:SetModel("models/hunter/blocks/cube025x025x025.mdl")
    cover:SetPos(leadRound.origin + leadRound.direction*970)
    cover:Spawn()
    if IsValid(cover:GetPhysicsObject()) then cover:GetPhysicsObject():EnableMotion(false) end
    local fallback = roundInMode(1, target, velocity)
    check("physical cover blocks the predicted ray and the original sighted shot remains available",
        fallback and ideal:Dot(fallback.direction) > .9999)
    cover:Remove()
    stage, run = "hopper flyby", {started=now, target=target}
end

local function hopperFlyby(now)
    local t = now-run.started
    local target = run.target+Vector(0,260*math.sin(1.7*t),180*math.sin(1.3*t))
    local velocity = Vector(0,442*math.cos(1.7*t),234*math.cos(1.3*t))
    holdPilot(target, velocity)
    if t >= 5 then stage,run = "spider",nil end
end

local function startSpider()
    retire()
    local scenario = phases[index]
    local trace = floor(4200,2100)
    local target = trace.HitPos + Vector(scenario.distance,0,scenario.height)
    holdPilot(target)
    boss = D6_Session.SpawnSpider(pilot, scenario.form, trace, forward)
    if not check(scenario.name .. " spawns through the arena factory", IsValid(boss)) then finish(); return end
    run = {target=target, origin=boss:GetPos(), minFeet=scenario.feet*2, shots={}, moving=0,
        maxLateral=0, deadline=CurTime()+10, total=0}
end

local function inspectSpider(now)
    local scenario = phases[index]
    holdPilot(run.target)
    if not IsValid(boss) then check(scenario.name .. " remains alive", false); finish(); return end
    local state = boss.D6SpiderCombat
    if state.stepAside then
        local offset = boss:GetPos() - run.origin
        run.moving = run.moving + 1
        run.minFeet = math.min(run.minFeet, boss:GetSpiderSupportCount())
        run.airborne = run.airborne or not boss:GetSpiderGrounded() or math.abs(offset.z) > 3
        run.maxLateral = math.max(run.maxLateral, math.abs(offset.y))
        run.onCooldown = run.onCooldown or (state.fireUntil > 0 and now >= state.fireUntil)
        for _, mount in ipairs(state.mounts) do run.chargedWhileRelocating = run.chargedWhileRelocating or mount.fireAt ~= nil end
    end
    for _, shot in ipairs(ents.FindByClass("d6_projectile")) do
        if shot:GetOwner() == boss and shot.D6_SpiderMount and not run.shots[shot] then
            run.shots[shot] = true
            run.total = run.total + 1
            run[shot.D6_SpiderMount] = true
            if run.moving > 0 and not state.stepAside then run.resumed = true end
        end
    end
    local requiredShots = scenario.form == 1 and run.muzzle or run.muzzle_l and run.muzzle_r
    local success = requiredShots and run.resumed and run.moving > 2 and run.maxLateral > 12
    if now < run.deadline and not success then return end
    check(scenario.name .. " steps laterally along the existing surface gait",
        run.moving > 2 and run.maxLateral > 12 and not run.airborne and run.minFeet >= scenario.feet,
        ("lateral=%.1f SU min_contacts=%d movement_samples=%d"):format(run.maxLateral,run.minFeet,run.moving))
    check(scenario.name .. " holds fire while stepping and resumes from its authored sockets",
        requiredShots and run.resumed and not run.chargedWhileRelocating and (not scenario.afterVolley or run.onCooldown),
        ("projectiles=%d distinct_sockets=%s"):format(run.total,tostring(requiredShots == true)))
    index, run = index+1, nil
    if not phases[index] then finish() end
end

pilot = player.CreateNextBot("Abaddon Boss Tactics QA")
if not check("dedicated pilot connects through ordinary PlayerSpawn", IsValid(pilot)) then finish(); return end
pilot:GodEnable()
hook.Add("StartCommand", tag, function(ply, cmd)
    if ply == pilot then cmd:ClearMovement(); cmd:ClearButtons() end
end)
stage = "hopper"
timer.Create(tag,.02,0,function()
    if not IsValid(pilot) then finish(); return end
    if not pilot:Alive() then return end
    if stage == "hopper" then hopper(CurTime())
    elseif stage == "hopper flyby" then hopperFlyby(CurTime())
    elseif not run then startSpider()
    else inspectSpider(CurTime()) end
end)
