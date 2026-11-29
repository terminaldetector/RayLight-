-- Dedicated Sandbox smoke. Copy into garrysmod/lua/ on an empty gm_flatgrass
-- server and run: lua_openscript drmd_hopper_verify.lua
-- The server must tick while empty (sv_hibernate_think 1 on the QA server).
if not SERVER then return end

local tag = "D6HopperSmoke"
local prefix = "[D6 Hopper QA] "
if timer.Exists(tag) then MsgN(prefix .. "already running"); return end
local function isTVRelay(ply)
    return ply:IsBot() and ply:Nick() == "SourceTV"
end
if not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" or engine.ActiveGamemode() ~= "sandbox"
    or #ents.FindByClass("d6_hopper") ~= 0 then
    MsgN(prefix .. "SKIP | requires an empty dedicated gm_flatgrass Sandbox")
    return
end
for _, ply in ipairs(player.GetAll()) do
    if not isTVRelay(ply) then MsgN(prefix .. "SKIP | another player is present"); return end
end

local pilot, boss, round, roundOwner, cover
local scene, pilotPoint, initial, flight, reference, shardCenter, shardSeenAt, shardFirstSet
local coverProbe
local previousPhase, cycle, landingHits, checks, failures = nil, 0, 0, 0, 0
local sawNaturalRound, checkedWindup, checkedJump = false, false, false
local stage, finished, deadline = "pilot", false, CurTime() + 25
local up = Vector(0, 0, 1)
local model = "models/drmd/hopper_v1.mdl"
local trials = {
    {name = "stationary"},
    {name = "left and up", offset = Vector(0, 650, 600), yaw = 90},
    {name = "right", offset = Vector(0, -1150, 140), yaw = -90},
}
local sampleTimes = {0.25, 0.5, 0.75}

local function check(name, passed, detail)
    checks = checks + 1
    if not passed then failures = failures + 1 end
    MsgN(prefix .. (passed and "PASS" or "FAIL") .. " | " .. name .. (detail and (" | " .. detail) or ""))
    return passed
end

local function removeShots(owner)
    if not IsValid(owner) then return end
    for _, class in ipairs({"d6_hopper_round", "d6_projectile"}) do
        for _, shot in ipairs(ents.FindByClass(class)) do
            if shot:GetOwner() == owner then shot:Remove() end
        end
    end
end

local function finish()
    if finished then return end
    finished = true
    timer.Remove(tag)
    hook.Remove("PlayerInitialSpawn", tag)
    hook.Remove("StartCommand", tag)
    hook.Remove("EntityTakeDamage", tag)
    removeShots(boss)
    removeShots(roundOwner)
    for _, fixture in ipairs({round or NULL, boss or NULL, roundOwner or NULL, cover or NULL}) do
        if IsValid(fixture) then fixture:Remove() end
    end
    if IsValid(pilot) then pilot:Kick("Hopper smoke complete") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function required(name, passed, detail)
    if check(name, passed, detail) then return true end
    finish()
    return false
end

local function mapFloor(point, rise, drop)
    local hit = util.TraceLine({start = point + up * rise, endpos = point - up * drop, mask = MASK_SOLID_BRUSHONLY})
    if hit.HitWorld and not hit.StartSolid and not hit.HitSky and hit.HitNormal.z > 0.995 then return hit.HitPos end
end

local function sceneFor(spawn)
    local offsets = {Vector(5000, 0, 0), Vector(-5000, 0, 0), Vector(0, 5000, 0), Vector(0, -5000, 0)}
    local samples = {Vector(-2200, -1500, 0), Vector(0, 1500, 0), Vector(2300, -900, 0), Vector(4500, 1400, 0)}
    for _, offset in ipairs(offsets) do
        local center = mapFloor(spawn + offset, 2048, 8192)
        if center then
            local flat = true
            for _, sample in ipairs(samples) do
                local floor = mapFloor(center + sample, 96, 192)
                if not floor or math.abs(floor.z - center.z) > 4 then flat = false; break end
            end
            if flat then return center end
        end
    end
end

local function holdPilot(center)
    local offset = pilot:WorldSpaceCenter() - pilot:GetPos()
    pilot:SetPos(center - offset)
    pilot.D6Vel = Vector()
    pilot.D6ThrustCur = Vector()
end

local function verifyAssets()
    local missing = {}
    for _, clip in ipairs({"ground_idle", "ground_fire", "windup", "takeoff", "jump_loop", "land", "recover", "hit", "destroy"}) do
        local index = boss:LookupSequence(clip)
        if index < 0 or boss:SequenceDuration(index) <= 0 then missing[#missing + 1] = clip end
    end
    local muzzle = boss:LookupAttachment("muzzle")
    local socket = muzzle > 0 and boss:GetAttachment(muzzle)
    if not required("compiled model, nine animation sequences and muzzle resolve",
        boss:GetModel() == model and #missing == 0 and socket and socket.Pos.z > boss:GetPos().z + 300,
        ("model=%s muzzle=%d missing=%s"):format(boss:GetModel(), muzzle, table.concat(missing, ","))) then return false end

    local materials = boss:GetMaterials()
    local textures, badSlots, resolved = {}, {}, 0
    for _, name in ipairs(materials) do
        local material = Material(name)
        local texture = material:GetString("$basetexture")
        local slot = name:match("^models/drmd/(hopper_[%w_]+)$")
        if material:IsError() or not slot or texture ~= "drmd/drmd_finish_" .. slot
            or textures[texture] or not file.Exists("materials/" .. texture .. ".vtf", "GAME") then
            badSlots[#badSlots + 1] = name .. "=" .. tostring(texture)
        else
            textures[texture], resolved = true, resolved + 1
        end
    end
    check("compiled Hopper resolves dedicated color textures on all material slots",
        #materials == 16 and resolved == 16,
        ("mounted=%d/%d unresolved=%s"):format(resolved, #materials, table.concat(badSlots, ",")))
    return true
end

local function hitCore(amount)
    local center = boss:GetPos() + Vector(0, 0, 645)
    local axis = Vector(1300, 0, 0)
    local hit = util.TraceLine({start = center + axis, endpos = center - axis, mask = MASK_SHOT, filter = pilot})
    if hit.Entity == boss then
        local info = DamageInfo()
        info:SetAttacker(pilot)
        info:SetInflictor(pilot)
        info:SetDamagePosition(hit.HitPos)
        info:SetDamageType(DMG_BULLET)
        info:SetDamage(amount)
        boss:TakeDamageInfo(info)
    end
    return hit.Entity
end

local function verifyCoreDamage(label, vulnerable)
    local before = boss:Health()
    local hit = hitCore(30)
    local after = boss:Health()
    check(label, hit == boss and (vulnerable and after == before - 30 or not vulnerable and after == before),
        ("hit=%s HP=%d->%d"):format(tostring(hit), before, after))
end

local function copyVector(v) return Vector(v.x, v.y, v.z) end

local function startFight()
    scene = sceneFor(pilot:GetPos())
    if not required("flat BSP area clear of the spawn platform", scene ~= nil) then return end
    pilotPoint = scene + Vector(2100, 0, 145)
    holdPilot(pilotPoint)
    pilot:SetMaxHealth(1000)
    pilot:SetHealth(1000)
    pilot:SetArmor(0)
    boss = D6_Session.SpawnHopper(pilot, scene)
    if not required("production Hopper factory spawns on the flat site", IsValid(boss), tostring(scene)) then return end
    if not verifyAssets() then return end
    initial = {position = copyVector(boss:GetPos()), yaw = boss:GetAngles().y,
        pilot = copyVector(pilotPoint), eye = pilot:EyeAngles(), cycle = boss.D6HopperCycle}
    verifyCoreDamage("ground core accepts bullet damage", true)
    stage, previousPhase = "fight", boss:GetHopperPhase()
end

local function restoreStart()
    -- Keep the same entity and restore its local cycle seed. Normal Think then
    -- observes the same pilot and computes the plan again in the same geometry.
    removeShots(boss)
    local now = CurTime()
    boss:SetPos(initial.position)
    boss:SetAngles(Angle(0, initial.yaw, 0))
    boss.D6HopperCycle = initial.cycle
    boss.D6HopperObservation = nil
    boss.D6HopperNextScan = now
    boss.D6HopperNextJump = now + 1.18
    boss.D6HopperNextFire = now + 0.52
    boss:PlayHopperClip("ground_idle", now)
    pilotPoint = initial.pilot
    pilot:SetEyeAngles(initial.eye)
    holdPilot(pilotPoint)
end

local function pilotVitals() return pilot:Health() + pilot:GetNWFloat("D6_Shield", 0) end

local function takeoff()
    local plan = assert(boss.D6HopperPlan, "jump without a committed plan")
    cycle = cycle + 1
    local trial = trials[cycle]
    local destination = trial.offset and plan.to + trial.offset or initial.pilot
    local movement = destination:DistToSqr(pilot:WorldSpaceCenter())
    flight = {
        from = copyVector(plan.from), to = copyVector(plan.to), height = plan.height, duration = plan.duration,
        yaw = plan.yaw, started = plan.started, unchanged = true, lifted = false, vitals = pilotVitals(),
        stimulus = trial.offset and movement > 300 ^ 2 or not trial.offset and movement < 2 ^ 2,
        samples = 0, maxError = 0, maxLift = 0,
    }
    reference = reference or flight
    pilotPoint = destination
    if trial.yaw then pilot:SetEyeAngles(Angle(0, trial.yaw, 0)) end
    holdPilot(pilotPoint)
end

local function sampleFlight()
    local plan, position = boss.D6HopperPlan, boss:GetPos()
    flight.unchanged = flight.unchanged and plan and plan.from:DistToSqr(flight.from) <= 0.01
        and plan.to:DistToSqr(flight.to) <= 0.01 and boss:GetHopperLandingPoint():DistToSqr(flight.to) <= 0.01
        and plan.height == flight.height and plan.duration == flight.duration
        and math.abs(math.AngleDifference(boss:GetAngles().y, flight.yaw)) <= 0.1
    flight.lifted = flight.lifted or position.z > math.max(flight.from.z, flight.to.z) + 120
    local progress = math.Clamp((CurTime() - flight.started) / flight.duration, 0, 1)
    flight.maxLift = math.max(flight.maxLift, position.z - Lerp(progress, flight.from.z, flight.to.z))
    if sampleTimes[flight.samples + 1] and progress >= sampleTimes[flight.samples + 1] then
        -- Compare at the observed normalized time to account for server tick rounding.
        local expected = LerpVector(progress, flight.from, flight.to) + up * (4 * flight.height * progress * (1 - progress))
        flight.maxError = math.max(flight.maxError, position:Distance(expected))
        flight.samples = flight.samples + 1
    end
end

local function verifyFlight()
    local same = flight.from:DistToSqr(reference.from) <= 0.01 and flight.to:DistToSqr(reference.to) <= 0.01
        and flight.height == reference.height and flight.duration == reference.duration
        and math.abs(math.AngleDifference(flight.yaw, reference.yaw)) <= 0.1
    local maxSpeed = (flight.from:Distance(flight.to) + 4 * flight.height) / flight.duration
    local tolerance = 5 + maxSpeed * 2 * engine.TickInterval()
    local elevatedApex = 1.12 * (490 + math.min(145, flight.from:Distance(flight.to) * 0.075))
    local apexTolerance = 3 + 4 * elevatedApex * (3 * engine.TickInterval() / flight.duration) ^ 2
    check("open-site apex reaches the elevated trajectory with pilot " .. trials[cycle].name,
        math.abs(flight.height - elevatedApex) <= 0.1 and math.abs(flight.maxLift - elevatedApex) <= apexTolerance,
        ("expected=%.1f SU planned=%.1f SU observed=%.1f SU"):format(elevatedApex, flight.height, flight.maxLift))
    check("same committed jump with pilot " .. trials[cycle].name,
        same and flight.stimulus and flight.lifted and flight.unchanged and flight.samples == #sampleTimes
        and flight.maxError <= tolerance and boss:GetPos():DistToSqr(flight.to) <= 4 ^ 2,
        ("samples=%d arc error=%.1f SU endpoint=%s"):format(flight.samples, flight.maxError, tostring(flight.to)))
end

local function startGeometryProbe()
    local site = mapFloor(scene + Vector(-2200, -1500, 0), 96, 192)
    if not required("geometry probe has real flatgrass BSP floor", site ~= nil) then return end
    shardCenter = site
    -- The distinct owner identifies these fragments without changing natural boss fire.
    roundOwner = ents.Create("info_target")
    round = ents.Create("d6_hopper_round")
    if not required("separate controlled projectile and owner exist", IsValid(roundOwner) and IsValid(round)) then return end
    roundOwner:SetPos(site + up * 440)
    roundOwner:Spawn()
    round:SetOwner(roundOwner)
    round:SetPos(site + up * 350)
    round:Spawn()
    if not required("controlled round starts above BSP", IsValid(round) and round:Launch(-up * 850)) then return end
    stage = "geometry"
end

local function sampleFight()
    if not IsValid(boss) then check("Hopper persists through the fight", false); finish(); return end
    holdPilot(pilotPoint)
    for _, shot in ipairs(ents.FindByClass("d6_hopper_round")) do
        if shot:GetOwner() == boss and shot.D6_IsProjectile then sawNaturalRound = true end
    end

    local phase = boss:GetHopperPhase()
    if phase == boss.HopperWindup and not checkedWindup then
        checkedWindup = true
        verifyCoreDamage("windup keeps HP unchanged after a core hit", false)
    elseif phase == boss.HopperJump then
        if previousPhase ~= phase then takeoff() end
        if not checkedJump then
            checkedJump = true
            verifyCoreDamage("airborne core hit keeps HP unchanged", false)
        end
        sampleFlight()
    elseif previousPhase == boss.HopperJump and phase == boss.HopperGround then
        verifyFlight()
        if cycle == 1 then
            local loss = flight.vitals - pilotVitals()
            check("one landing impact on the low, nearby pilot", landingHits == 1 and loss > 0,
                ("crush hits=%d HP+shield lost=%.1f"):format(landingHits, loss))
            check("natural ground fire creates a real boss-owned round", sawNaturalRound and boss.D6HopperShots > 0)
        else
            local label = cycle == 2 and "upward evasion protects the pilot" or "right evasion protects the pilot"
            check(label, landingHits == 1, "crush hits=" .. landingHits)
        end
        if cycle < #trials then
            restoreStart()
        else
            startGeometryProbe()
        end
    end
    previousPhase = phase
end

local function startCoverProbe()
    removeShots(boss)
    removeShots(roundOwner)
    if IsValid(roundOwner) then roundOwner:Remove() end
    local destroyed = false
    if IsValid(boss) and boss:GetHopperPhase() == boss.HopperGround and hitCore(boss:Health() + 1) == boss then
        destroyed = IsValid(boss) and boss:GetHopperPhase() == boss.HopperDestroyed
            and boss:Health() == 0 and boss:GetSolid() == SOLID_NONE and boss:GetSequence() == boss:LookupSequence("destroy")
    end
    check("lethal ground hit enters animated, non-solid destruction", destroyed)
    if not destroyed and IsValid(boss) then boss:Remove() end

    local center = shardCenter + up * 135
    local front, behind = center - Vector(210, 0, 0), center + Vector(115, 0, 0)
    roundOwner = ents.Create("info_target")
    if not required("cover fixture owns its own projectiles", IsValid(roundOwner)) then return end
    roundOwner:SetPos(front + up * 50)
    roundOwner:Spawn()
    cover = ents.Create("prop_physics")
    if not required("stock cover prop can be created", IsValid(cover)) then return end
    cover:SetModel("models/hunter/blocks/cube2x2x2.mdl")
    cover:SetPos(center)
    cover:Spawn()
    local body = IsValid(cover) and cover:GetPhysicsObject()
    if not required("frozen cover has real collision geometry", IsValid(body)) then return end
    body:EnableMotion(false)
    pilotPoint = behind
    holdPilot(pilotPoint)
    local options = {mask = MASK_SHOT, filter = {pilot, roundOwner}, start = front, endpos = behind}
    local near = util.TraceLine(options)
    options.start, options.endpos = behind, front
    local far = util.TraceLine(options)
    if not required("stock cover blocks the line to the active pilot",
        near.Entity == cover and far.Entity == cover and near.HitNormal.x < -0.9 and far.HitNormal.x > 0.9
        and near.HitPos.x < far.HitPos.x and far.HitPos.x < pilot:WorldSpaceCenter().x) then return end

    pilot:SetHealth(pilot:GetMaxHealth())
    pilot:SetNWFloat("D6_Shield", pilot:GetNWFloat("D6_ShieldMax", 100))
    coverProbe = {
        near = near.HitPos.x, far = far.HitPos.x, vitals = pilotVitals(),
        startedAt = CurTime(), crossed = false, hit = false,
    }
    round = ents.Create("d6_hopper_round")
    if not required("cover probe has a separate real round", IsValid(round)) then return end
    round:SetOwner(roundOwner)
    round:SetPos(front)
    round:Spawn()
    if not required("round launches toward the covered pilot", IsValid(round) and round:Launch(Vector(850, 0, 0))) then return end
    stage = "cover"
end

local function sampleShards()
    local set, angles = {}, {}
    local count, regular, stable = 0, true, true
    for _, shard in ipairs(ents.FindByClass("d6_projectile")) do
        if shard:GetOwner() == roundOwner and shard.D6_IsProjectile and shard:GetNWString("D6_ProjectileArt") == "shot_shard" then
            set[shard] = true
            count = count + 1
            if shardFirstSet and not shardFirstSet[shard] then stable = false end
            local delta = shard:GetPos() - shardCenter
            if delta.x * delta.x + delta.y * delta.y < 64 ^ 2 or delta.z < 0 or delta.z > 18 then regular = false end
            angles[#angles + 1] = math.deg(math.atan2(delta.y, delta.x))
        end
    end
    if count == 0 and not shardSeenAt then return end
    if not shardSeenAt then shardSeenAt, shardFirstSet = CurTime(), set end
    if CurTime() < shardSeenAt + 0.28 then return end

    table.sort(angles)
    for index, angle in ipairs(angles) do
        local nextAngle = angles[index + 1] or angles[1] + 360
        if math.abs(nextAngle - angle - 22.5) > 2 then regular = false end
    end
    check("BSP impact removes the parent and spawns exactly 16 ordinary fragments",
        not IsValid(round) and count == 16 and stable, "fragments=" .. count)
    check("fragments spread radially above the impact plane", count == 16 and regular)
    check("landing impact stays single through the rest of the smoke", landingHits == 1)
    startCoverProbe()
end

local function sampleCover()
    holdPilot(pilotPoint)
    for _, shard in ipairs(ents.FindByClass("d6_projectile")) do
        if shard:GetOwner() == roundOwner and shard:GetNWString("D6_ProjectileArt") == "shot_shard" then
            local x = shard:GetPos().x
            if x <= coverProbe.near and x > coverProbe.near - 55 then coverProbe.seenAt = coverProbe.seenAt or CurTime() end
            if x > coverProbe.far + 1 then coverProbe.crossed = true end
        end
    end
    if not coverProbe.seenAt then
        if CurTime() > coverProbe.startedAt + 1.2 then required("parent bursts on the near side of real cover", false) end
        return
    end
    if CurTime() < coverProbe.seenAt + 1.65 then return end
    check("parent bursts on the near side of real cover", not IsValid(round))
    check("no fragment passes the far face or damages the covered pilot",
        not coverProbe.crossed and not coverProbe.hit and math.abs(pilotVitals() - coverProbe.vitals) < 0.01,
        ("HP+shield %.1f->%.1f"):format(coverProbe.vitals, pilotVitals()))
    check("destruction completes and removes the Hopper", not IsValid(boss) and #ents.FindByClass("d6_hopper") == 0)
    finish()
end

if not required("arena runtime and compiled Hopper asset available",
    D6_Session and D6_Session.IsArena() and isfunction(D6_Session.SpawnHopper)
    and file.Exists(model, "GAME") and util.IsValidModel(model), model) then return end

pilot = player.CreateNextBot("Abaddon Hopper QA")
if not required("test pilot connects", IsValid(pilot)) then return end

hook.Add("PlayerInitialSpawn", tag, function(ply)
    if not ply:IsBot() then check("human player joined the QA map", false); finish() end
end)
hook.Add("StartCommand", tag, function(ply, cmd)
    if ply == pilot then cmd:ClearMovement(); cmd:ClearButtons() end
end)
hook.Add("EntityTakeDamage", tag, function(target, info)
    if target == pilot and IsValid(boss) and info:GetAttacker() == boss and info:GetInflictor() == boss
        and info:IsDamageType(DMG_CRUSH) then landingHits = landingHits + 1 end
    if stage == "cover" and target == pilot and info:GetAttacker() == roundOwner then coverProbe.hit = true end
end)

local function tick()
    if CurTime() >= deadline then check("smoke finishes before timeout", false, "stage=" .. stage); finish(); return end
    if not IsValid(pilot) or (stage ~= "pilot" and not pilot:Alive()) then
        check("test pilot remains alive", false); finish(); return
    end
    if stage == "pilot" then
        if pilot:Alive() and pilot.D6On and pilot:GetNWBool("D6On") then
            check("native PlayerSpawn entered D6 flight", true)
            startFight()
        end
    elseif stage == "fight" then
        sampleFight()
    elseif stage == "geometry" then
        holdPilot(pilotPoint)
        sampleShards()
    elseif stage == "cover" then
        sampleCover()
    end
end

timer.Create(tag, 0.02, 0, function()
    local ok, message = xpcall(tick, debug.traceback)
    if not ok then check("runtime error", false, tostring(message)); finish() end
end)
