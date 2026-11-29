-- Empty dedicated Sandbox on gm_flatgrass, sv_hibernate_think 1.
-- Server console: lua_openscript drmd_support_zero_cells_verify.lua
if not SERVER or not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" then return end

local tag = "D6ZeroCellSupportSmoke"
local prefix = "[D6 Zero Cell Support QA] "
if timer.Exists(tag) then return end
for _, playerEntity in ipairs(player.GetAll()) do
    if not playerEntity:IsBot() or playerEntity:Nick() ~= "SourceTV" then
        MsgN(prefix .. "SKIP | another pilot is present")
        return
    end
end

local S = D6_Supports
local loadouts = {{"reflector", "bulwark", "interceptor"}, {"missile", "resonator"}}
local run, checks, failures = 0, 0, 0
local pilot, enemy, hold, modules, stage, nextAt
local commandFrames, attackFrames, outOfStock, foreignFire = 0, 0, true, false
local deadline = CurTime() + 33

local function check(label, pass, detail)
    checks = checks + 1
    if not pass then failures = failures + 1 end
    MsgN(prefix .. (pass and "PASS" or "FAIL") .. " | " .. label .. (detail and " | " .. tostring(detail) or ""))
    return pass
end

local function clearRun()
    for _, shot in ipairs(ents.FindByClass("d6_projectile")) do
        if shot:GetOwner() == pilot or shot:GetOwner() == enemy then shot:Remove() end
    end
    if IsValid(enemy) then enemy:Remove() end
    if IsValid(pilot) then pilot:Kick("Zero-cell support smoke complete") end
    pilot, enemy, hold = nil, nil, nil
end

local function finish()
    timer.Remove(tag)
    hook.Remove("StartCommand", tag)
    hook.Remove("EntityTakeDamage", tag)
    clearRun()
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function required(label, pass, detail)
    if check(label, pass, detail) then return true end
    finish()
    return false
end

local function newPilot(now)
    run = run + 1
    pilot = player.CreateNextBot("Abaddon Zero Cells " .. run)
    if not required("native pilot joins for loadout " .. run, IsValid(pilot)) then return end
    pilot:GodEnable()
    stage, nextAt = "flight", now + 0.25
end

local function anchorPilot()
    pilot:SetPos(hold)
    pilot.D6Vel = Vector()
    pilot.D6ThrustCur = Vector()
end

local function spawnEnemy()
    local actor = D6_Actors.Create()
    if not IsValid(actor) then return end
    actor:SetPos(pilot:GetShootPos() + Vector(455, 54, 14))
    actor:Spawn()
    actor:SetMaxHealth(2600)
    actor:SetHealth(2600)
    actor:AddEntityRelationship(pilot, D_HT, 99)
    local physics = actor:GetPhysicsObject()
    if IsValid(physics) then physics:EnableMotion(false) end
    return actor
end

local function recordModules()
    modules = {}
    for slot, name in ipairs(loadouts[run]) do
        local ent = S.GetEntity(pilot, slot)
        if not required("real " .. name .. " loads without support cells", IsValid(ent) and ent.D6_SupportKind == name
            and ent:GetOwner() == pilot and S.GetState(pilot, slot) == "docked") then return false end
        modules[slot] = {ent=ent, name=name, start=ent:GetPos(), quietMove=0, travel=0, launches=0, hits=0,
            stamp=ent:GetNWFloat("D6_SupportShotAt", 0), impact=ent:GetNWFloat("D6_SupportHitAt", 0), modes={}}
    end
    return true
end

local function observe(quiet)
    outOfStock = outOfStock and pilot:GetAmmoCount(S.Ammo) == 0
    for _, data in ipairs(modules) do
        if IsValid(data.ent) then
            local displacement = data.ent:GetPos():Distance(data.start)
            data.travel = math.max(data.travel, displacement)
            if quiet then data.quietMove = math.max(data.quietMove, displacement) end
            data.modes[data.ent:GetNWString("D6_SupportState", "docked")] = true
            local stamp = data.ent:GetNWFloat("D6_SupportShotAt", 0)
            if stamp > data.stamp then data.launches, data.stamp = data.launches + 1, stamp end
            local impact = data.ent:GetNWFloat("D6_SupportHitAt", 0)
            if impact > data.impact then data.acted, data.impact = true, impact end
        end
    end
    for _, shot in ipairs(ents.FindByClass("d6_projectile")) do
        if shot:GetOwner() == pilot then
            if not shot.D6_SupportShot then foreignFire = true end
            for _, data in ipairs(modules) do
                if shot.D6_SupportShot and shot.D6_SourceSupport == data.ent then data.realShot = true end
            end
        end
    end
end

local function verifyActions()
    for _, data in ipairs(modules) do
        local roaming = data.name == "interceptor" or data.name == "bulwark" or data.name == "resonator"
        local range = data.name == "bulwark" and 18 or 58
        local actedInMotion = data.modes.active or data.name == "resonator" and data.acted
        local physical = roaming and data.modes.deploying and actedInMotion and data.modes.returning and data.travel >= range
            or not roaming and data.quietMove > 2
        local autonomous = data.realShot and data.launches > 0
        if data.name == "resonator" then autonomous = data.acted and data.hits > 0 end
        if data.name == "interceptor" or data.name == "reflector" then autonomous = autonomous and data.hits > 0 end
        check(data.name .. " moves and acts against a real visible enemy without activation input",
            not not (physical and autonomous), ("idle=%.1f SU excursion=%.1f SU shots=%d hits=%d states=%s/%s/%s")
                :format(data.quietMove, data.travel, data.launches, data.hits,
                    tostring(data.modes.deploying), tostring(data.modes.active), tostring(data.modes.returning)))
    end
end

local function tick()
    local now = CurTime()
    if now >= deadline then required("smoke passes its deadline", false, stage); return end
    if stage == "next" then if now >= nextAt then newPilot(now) end return end
    if not IsValid(pilot) then required("pilot remains present", false); return end
    if hold then anchorPilot() end

    if stage == "flight" then
        if now < nextAt or not S.CanUse(pilot) then return end
        hold = pilot:GetPos() + Vector(0, 0, 860)
        pilot:SetEyeAngles(Angle())
        pilot.D6AngSynced = Angle()
        anchorPilot()
        if run == 2 and not required("alternate loadout fits the same slots",
            S.Assign(pilot, 1, "missile") and S.Assign(pilot, 2, "resonator")) then return end
        pilot:SetAmmo(0, S.Ammo)
        stage, nextAt = "settle", now + 1.15
    elseif stage == "settle" then
        if now < nextAt then return end
        if not required("support stock is exactly 0/6", pilot:GetAmmoCount(S.Ammo) == 0 and S.MaxAmmo == 6)
            or not recordModules() then return end
        stage, nextAt = "quiet", now + 1.15
    elseif stage == "quiet" then
        observe(true)
        if now < nextAt then return end
        for _, data in ipairs(modules) do
            check(data.name .. " gives no offensive response without an enemy",
                data.launches == 0 and not data.acted and not data.modes.deploying)
        end
        enemy = spawnEnemy()
        if not required("real off-axis hostile is visible in the support envelope", IsValid(enemy)
            and S.IsHostile(pilot, enemy) and S.Visible(pilot, pilot:GetShootPos(), enemy)) then return end
        stage, nextAt = "combat", now + 8.0
    elseif stage == "combat" then
        observe(false)
        if now < nextAt then return end
        verifyActions()
        clearRun()
        if run < #loadouts then stage, nextAt = "next", now + 0.35; return end
        check("stock stayed at zero and no ordinary pilot projectile was emitted", outOfStock and not foreignFire)
        check("no command contained an attack button", commandFrames > 0 and attackFrames == 0,
            ("commands=%d attacks=%d"):format(commandFrames, attackFrames))
        finish()
    end
end

if not required("production support, projectile and NPC systems are loaded", S and D6_Wep and D6_Actors) then return end
hook.Add("StartCommand", tag, function(playerEntity, cmd)
    if playerEntity ~= pilot then return end
    commandFrames = commandFrames + 1
    if cmd:KeyDown(IN_ATTACK) or cmd:KeyDown(IN_ATTACK2) then attackFrames = attackFrames + 1 end
    cmd:ClearButtons()
    cmd:ClearMovement()
end)
hook.Add("EntityTakeDamage", tag, function(victim, info)
    if victim ~= enemy or info:GetAttacker() ~= pilot then return end
    local inflictor = info:GetInflictor()
    for _, data in ipairs(modules or {}) do
        if inflictor == data.ent or IsValid(inflictor) and inflictor.D6_SourceSupport == data.ent then
            data.hits = data.hits + 1
        end
    end
end)
newPilot(CurTime())
if IsValid(pilot) then
    timer.Create(tag, 0.02, 0, function()
        local ok, err = xpcall(tick, debug.traceback)
        if not ok then check("runtime error", false, err); finish() end
    end)
end
