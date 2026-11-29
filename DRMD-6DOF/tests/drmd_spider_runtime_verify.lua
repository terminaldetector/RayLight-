-- Empty dedicated gm_flatgrass, with sv_hibernate_think 1.
-- Server console: lua_openscript drmd_spider_runtime_verify.lua
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" or engine.ActiveGamemode() ~= "sandbox" then return end

local tag = "D6SpiderRuntimeSmoke"
local prefix = "[D6 Spider QA] "
if timer.Exists(tag) then return end
for _, playerEntity in ipairs(player.GetAll()) do
    if not playerEntity:IsBot() or playerEntity:Nick() ~= "SourceTV" then
        MsgN(prefix .. "SKIP | another pilot is present")
        return
    end
end

local class = "d6_spider_turret"
local variants = {{key="compact", feet=4}, {key="heavy", feet=6}}
local clips = {"idle_attach", "crawl", "transfer", "corner_inside", "corner_outside", "halt",
    "aim", "fire", "detach", "fall", "recover", "destroy"}
local room = Vector(-700, 0, -12654)
local spawnPoint, outside = Vector(-890, 0, -12733), Vector(-3300, 200, -12350)
local spawnAim = Angle(34, 0, 0)
local up, across, climb = Vector(0, 0, 1), Vector(1, 0, 0), Vector(1, 0, 1)
local axes = {muzzle=true, muzzle_l=true, muzzle_r=true}
local stage, index, checks, failures = "pilot", 1, 0, 0
local pilot, spider, hold, route, prior, inputs, controlledShots, moveStart, untilAt
local unmodifiedFire, observedFire, originalDrive
local driveHook = "D6_SpiderInput"
local launches = {}
local deadline = CurTime() + 46

local function check(label, pass, detail)
    checks = checks + 1
    if not pass then failures = failures + 1 end
    MsgN(prefix .. (pass and "PASS" or "FAIL") .. " | " .. label .. (detail and " | " .. tostring(detail) or ""))
    return pass
end

local function removeSpider()
    if not IsValid(spider) then return end
    for _, shot in ipairs(ents.FindByClass("d6_projectile")) do
        if shot:GetOwner() == spider then shot:Remove() end
    end
    spider:Remove()
    spider = nil
end

local function finish()
    timer.Remove(tag)
    hook.Remove("StartCommand", tag)
    if originalDrive then hook.Add("StartCommand", driveHook, originalDrive) end
    if observedFire and D6_Wep.FireProjectile == observedFire then D6_Wep.FireProjectile = unmodifiedFire end
    if IsValid(pilot) and D6_SpiderMode then D6_SpiderMode.Exit(pilot) end
    removeSpider()
    if IsValid(pilot) then pilot:Kick("Spider runtime smoke complete") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function required(label, pass, detail)
    if check(label, pass, detail) then return true end
    finish()
    return false
end

local function worldTrace(start, direction, distance)
    return util.TraceLine({start=start, endpos=start + direction * distance, mask=MASK_SOLID_BRUSHONLY})
end

local function holdPilot(position, attitude)
    pilot:SetPos(position)
    pilot.D6Vel = Vector()
    pilot.D6ThrustCur = Vector()
    if attitude then
        pilot:SetEyeAngles(attitude)
        pilot.D6AngSynced = attitude
    end
end

local function findNewSpider()
    for _, entity in ipairs(ents.FindByClass(class)) do
        if not entity:IsMarkedForDeletion() and entity:GetCreator() == pilot then return entity end
    end
end

local function runMenu(command, argument)
    return concommand.Run(pilot, command, {argument}, argument)
end

local function spawnNPC(now)
    launches = {}
    hold = spawnPoint
    holdPilot(hold, spawnAim)
    stage, untilAt = "spawn", now + 0.25
end

local function checkAssets(entity, fixture)
    local names = {"eye", "muzzle", "muzzle_l", "muzzle_r", "foot_fl", "foot_fr", "foot_rl", "foot_rr"}
    if fixture.feet == 6 then names[#names + 1] = "foot_ml"; names[#names + 1] = "foot_mr" end
    local model = "models/drmd/spider_" .. fixture.key .. ".mdl"
    if entity:GetModel() ~= model or not util.IsValidModel(model) then return false end
    for _, name in ipairs(names) do if entity:LookupAttachment(name) <= 0 then return false end end
    for _, name in ipairs(clips) do
        local sequence = entity:LookupSequence(name)
        if sequence < 0 or entity:SequenceDuration(sequence) <= 0 then return false end
    end
    return true
end

local function configureRoute(now)
    -- Suppress hostile target selection while the fixture drives the real motor.
    spider:SetSpiderPilot(pilot)
    route = {feet={}, relays=0, transitions={}, sawFloor=false, sawWall=false, sawCeiling=false, stable=0, moves=0, clips={}}
    for i = 1, variants[index].feet do route.feet[i] = {lastStart=0, moves=0} end
    hold, stage, untilAt = outside, "traverse", now + 10
    holdPilot(hold)
end

local function observeFeet()
    local mask = spider:GetSpiderFootMask()
    local planted, swing, distinct, first = 0, 0, 0, nil
    for i, data in ipairs(route.feet) do
        local started = spider["GetSpiderFootStart" .. i](spider)
        if started > data.lastStart then
            data.lastStart, data.moves = started, data.moves + 1
            route.moves = route.moves + 1
        end
        local point = spider["GetSpiderFootTo" .. i](spider)
        local normal = spider["GetSpiderFootNormal" .. i](spider)
        if bit.band(mask, bit.lshift(1, i - 1)) ~= 0 and normal:LengthSqr() > 0.9 then
            local hit = worldTrace(point + normal * 4, -normal, 10)
            if hit.HitWorld and not hit.StartSolid and hit.HitNormal:Dot(normal) > 0.90 then
                planted = planted + 1
                first = first or point
                if point:DistToSqr(first) > 24 ^ 2 then distinct = distinct + 1 end
            end
        elseif started > 0 and CurTime() < started + spider["GetSpiderFootDuration" .. i](spider) then
            swing = swing + 1
        end
    end
    route.stable = math.max(route.stable, planted)
    if swing > 0 and planted > 0 and distinct > 0 then route.relays = route.relays + 1 end
end

local function checkRoute()
    local moved = 0
    for _, data in ipairs(route.feet) do if data.moves > 0 then moved = moved + 1 end end
    local key = variants[index].key
    check(key .. " walks continuously from BSP floor to wall and ceiling", route.sawFloor and route.sawWall
        and route.sawCeiling and route.ceilingMotion and #route.transitions >= 2,
        ("floor=%s wall=%s ceiling=%s transitions=%d along_ceiling=%s last=%s"):format(tostring(route.sawFloor),
            tostring(route.sawWall), tostring(route.sawCeiling), #route.transitions, tostring(route.ceilingMotion),
            tostring(spider:GetPos())))
    check(key .. " plants independent real BSP contacts while another leg swings", route.relays > 0 and moved >= 3
        and route.stable >= variants[index].feet / 2,
        ("world_anchors=%d feet_with_steps=%d mixed_samples=%d steps=%d"):format(route.stable, moved, route.relays, route.moves))
    check(key .. " runtime selects authored crawl and inside-corner sequences", route.clips.crawl and route.clips.transfer
        and route.clips.corner_inside)
end

local function startControl(now)
    launches = {}
    hold = spawnPoint
    holdPilot(hold, spawnAim)
    stage, untilAt = "enter", now + 0.55
end

-- Keep the production CUserCmd consumer, with deterministic inputs on its own tick.
local function emitInputs(playerEntity, cmd)
    if playerEntity == pilot then
        cmd:ClearButtons()
        cmd:ClearMovement()
        if inputs then
            cmd:SetButtons(inputs.buttons)
            cmd:SetSideMove(inputs.side)
            cmd:SetViewAngles(inputs.angle)
        end
    end
    if originalDrive then return originalDrive(playerEntity, cmd) end
end

local function observeLaunch(cfg)
    local projectile = unmodifiedFire(cfg)
    if not IsValid(projectile) or not IsValid(spider) or projectile:GetOwner() ~= spider then return projectile end
    local distances, alignments = {}, {}
    local direction = cfg.dir:GetNormalized()
    for name in pairs(axes) do
        local id = spider:LookupAttachment(name)
        local socket = id > 0 and spider:GetAttachment(id)
        if socket then
            distances[name] = projectile:GetPos():Distance(socket.Pos)
            alignments[name] = direction:Dot(socket.Ang:Forward())
        end
    end
    launches[#launches + 1] = {projectile=projectile, entity=spider, distances=distances, alignments=alignments,
        across=math.abs(direction:Dot(spider:GetSurfaceForward():GetNormalized()))}
    return projectile
end

local function inspectLaunches(manual)
    local good, origin, independent, aimDelta = 0, math.huge, false, 0
    for _, shot in ipairs(launches) do
        if not shot.mount and IsValid(shot.projectile) then
            shot.mount, shot.manual = shot.projectile.D6_SpiderMount, shot.projectile.D6_SpiderPilot == pilot
        end
        if shot.entity == spider and shot.mount and shot.manual == manual then
            local distance = shot.distances[shot.mount] or math.huge
            origin = math.min(origin, distance)
            if distance <= 5 and (shot.alignments[shot.mount] or 0) >= 0.95 then
                good = good + 1
                independent = independent or shot.across < 0.90
                aimDelta = math.max(aimDelta, math.deg(math.acos(math.Clamp(shot.across, 0, 1))))
            end
        end
    end
    return good, origin, independent, aimDelta
end

local function tick()
    local now = CurTime()
    if now >= deadline then required("smoke passes its deadline", false, stage); return end
    if not IsValid(pilot) then required("test pilot remains connected", false); return end
    if hold then holdPilot(hold, (stage == "spawn" or stage == "enter") and spawnAim or nil) end

    if stage == "pilot" then
        if pilot:Alive() and pilot:GetNWBool("D6On") then spawnNPC(now) end
    elseif stage == "spawn" and now >= untilAt then
        local fixture = variants[index]
        local eye = pilot:GetEyeTrace()
        if not required("normal spawn eye trace reaches a real floor", eye.HitWorld and eye.HitNormal.z > 0.99,
            tostring(eye.HitPos)) then return end
        runMenu("d6_spawn_unit", "spider_" .. fixture.key)
        spider = findNewSpider()
        if not required("normal spawn command creates the " .. fixture.key .. " Spider NPC", IsValid(spider)
            and spider:IsNPC() and spider:GetSpiderForm() == index and spider:GetSpiderGrounded() and checkAssets(spider, fixture),
            IsValid(spider) and spider:GetModel() or "missing entity") then return end
        hold = spider:GetPos() + Vector(224, 150, 7) - (pilot:WorldSpaceCenter() - pilot:GetPos())
        stage, untilAt = "npc_fire", now + 1.75
    elseif stage == "npc_fire" then
        local good, distance = inspectLaunches(false)
        if good <= 0 and now < untilAt then return end
        check(variants[index].key .. " unoccupied NPC fires at a real pilot from its aimed compiled socket",
            good > 0, ("shots=%d closest_mount=%.2f SU"):format(good, distance))
        configureRoute(now)
    elseif stage == "traverse" then
        if not IsValid(spider) then required("Spider survives its route", false); return end
        observeFeet()
        local normal = spider:GetSurfaceNormal()
        local contact = spider:GetSpiderContactMode()
        local clip = spider:GetSequenceName(spider:GetSequence())
        if clip and clip ~= "" then route.clips[clip] = true end
        if contact == spider.Transferring and route.lastMode ~= contact then route.transitions[#route.transitions + 1] = now end
        route.lastMode = contact
        route.sawFloor = route.sawFloor or (spider:GetSpiderGrounded() and normal.z > 0.95)
        route.sawWall = route.sawWall or (route.sawFloor and spider:GetSpiderGrounded() and normal.x < -0.95)
        if route.sawWall and spider:GetSpiderGrounded() and normal.z < -0.95 then
            route.sawCeiling = true
            route.ceilingStart = route.ceilingStart or spider:GetPos()
            route.ceilingMotion = route.ceilingStart.x - spider:GetPos().x > 65
        end
        spider:SetDesiredMotion(route.sawCeiling and -across or climb, 1)
        if not route.ceilingMotion and now < untilAt then return end
        checkRoute()
        removeSpider()
        if index == 1 then index = 2; spawnNPC(now) else startControl(now) end
    elseif stage == "enter" and now >= untilAt then
        prior = {move=pilot:GetMoveType(), flight=pilot:GetNWBool("D6On"), view=pilot:GetViewEntity(),
            observer=pilot:GetObserverMode(), frozen=pilot:IsFrozen(), hidden=pilot:GetNoDraw(),
            solidFlags=pilot:GetSolidFlags(), noTarget=pilot:IsFlagSet(FL_NOTARGET)}
        runMenu("d6_spider_mode", "heavy")
        spider = pilot:GetNW2Entity("D6_PilotedSpider")
        if not required("normal piloted mode enters the same real heavy Spider entity", IsValid(spider)
            and spider:GetClass() == class and spider:GetSpiderPilot() == pilot and checkAssets(spider, variants[2])) then return end
        hold, moveStart = nil, spider:GetPos()
        inputs = {buttons=IN_MOVERIGHT, side=450, angle=Angle(-10, 12, 0)}
        stage, untilAt = "drive", now + 0.75
    elseif stage == "drive" and now >= untilAt then
        local distance = spider:GetPos():Distance(moveStart)
        check("real piloted movement drives the physical body and keeps its BSP contacts", distance >= 30
            and spider:GetSpiderGrounded(), ("displacement=%.1f SU"):format(distance))
        inputs.buttons = bit.bor(IN_MOVERIGHT, IN_ATTACK)
        stage, untilAt = "fire", now + 1.6
    elseif stage == "fire" then
        local good, distance, independent, aimDelta = inspectLaunches(true)
        if not (good > 0 and independent) and now < untilAt then return end
        check("piloted weapon emits a tagged real projectile from the aimed compiled socket", good > 0,
            ("projectiles=%d closest_mount=%.2f SU"):format(good, distance))
        check("turret firing axis is independent of the movement/body forward axis", independent,
            ("separation=%.1f deg"):format(aimDelta))
        inputs = nil
        runMenu("d6_spider_mode", "exit")
        stage, untilAt = "exit", now + 0.42
        controlledShots = good
    elseif stage == "exit" and now >= untilAt then
        local oldPilotCleared = not IsValid(spider) or not IsValid(spider:GetSpiderPilot())
        check("normal exit clears both pilot references and restores the original player mode", oldPilotCleared
            and not pilot.D6SpiderSession and not IsValid(pilot:GetNW2Entity("D6_PilotedSpider")) and pilot:Alive()
            and pilot:GetMoveType() == prior.move and pilot:GetNWBool("D6On") == prior.flight
            and pilot:GetObserverMode() == prior.observer and pilot:GetViewEntity() == prior.view and pilot:IsFrozen() == prior.frozen
            and pilot:GetNoDraw() == prior.hidden and pilot:GetSolidFlags() == prior.solidFlags
            and pilot:IsFlagSet(FL_NOTARGET) == prior.noTarget)
        check("exited Spider no longer emits pilot-controlled shots", select(1, inspectLaunches(true)) == controlledShots)
        finish()
    end
end

if not required("Spider factory, piloted mode and projectile system load",
    D6_Session and isfunction(D6_Session.SpawnSpider) and D6_SpiderMode and D6_Wep and ents.FindByClass(class)[1] == nil) then return end
local floor, wall, ceiling = worldTrace(room, -up, 250), worldTrace(room, across, 400), worldTrace(room, up, 250)
if not required("gm_flatgrass west pavilion has native BSP floor, wall and ceiling",
    floor.HitWorld and wall.HitWorld and ceiling.HitWorld and floor.HitNormal.z > 0.99
    and wall.HitNormal.x < -0.99 and ceiling.HitNormal.z < -0.99,
    ("floor=%.1f wall=%.1f ceiling=%.1f"):format(floor.HitPos.z, wall.HitPos.x, ceiling.HitPos.z)) then return end

pilot = player.CreateNextBot("Abaddon Spider QA")
if not required("dedicated bot pilot connects", IsValid(pilot)) then return end
pilot:SetUserGroup("admin")
pilot:GodEnable()

-- Hook ordering is unspecified, so run the one production mode consumer after
-- filling the bot's real command while leaving all other engine hooks intact.
originalDrive = (hook.GetTable().StartCommand or {})[driveHook]
if not required("production Spider command consumer is loaded", isfunction(originalDrive)) then return end
hook.Remove("StartCommand", driveHook)
hook.Add("StartCommand", tag, emitInputs)
unmodifiedFire, observedFire = D6_Wep.FireProjectile, observeLaunch
D6_Wep.FireProjectile = observedFire
timer.Create(tag, 0.02, 0, function()
    local ok, err = xpcall(tick, debug.traceback)
    if not ok then check("runtime error", false, err); finish() end
end)
