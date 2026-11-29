-- Dedicated gm_flatgrass Sandbox smoke: lua_openscript drmd_support_runtime_verify.lua
-- Use an empty QA server with sv_hibernate_think 1. Only the test injects contact rounds.
if not SERVER then return end

local tag = "D6AutonomousSupportSmoke"
local prefix = "[D6 Autonomous Support QA] "
if timer.Exists(tag) then return end
if not game.IsDedicated() or game.GetMap() ~= "gm_flatgrass" or engine.ActiveGamemode() ~= "sandbox" then
    MsgN(prefix .. "SKIP | requires an empty dedicated gm_flatgrass Sandbox")
    return
end
for _, ply in ipairs(player.GetAll()) do
    if not ply:IsBot() or ply:Nick() ~= "SourceTV" then
        MsgN(prefix .. "SKIP | another player is present")
        return
    end
end

local S = D6_Supports
local pilot, interceptor, guard, prism, hidden, target, incoming, hold
local phase, checks, failures = "pilot", 0, 0
local deadline = CurTime() + 26
local frames, attackFrames, ordinaryShot, damageHits, prismHits, hiddenHits = 0, 0, false, 0, 0, 0
local startPos, moving, targetTracked, shots = nil, 0, false, 0
local shotAt, ammoBefore, guardHitAt, guardEnergy, guardCost, incomingHit, nextAt
local plateCenter, plateForward, threatDirection, guardReoriented
local contact, fixtureRounds = {}, {}

local function check(label, pass, detail)
    checks = checks + 1
    if not pass then failures = failures + 1 end
    MsgN(prefix .. (pass and "PASS" or "FAIL") .. " | " .. label .. (detail and " | " .. detail or ""))
    return pass
end

local function finish()
    timer.Remove(tag)
    hook.Remove("StartCommand", tag)
    hook.Remove("EntityTakeDamage", tag)
    for _, projectile in ipairs(ents.FindByClass("d6_projectile")) do
        if projectile:GetOwner() == pilot or projectile:GetOwner() == target then projectile:Remove() end
    end
    if IsValid(target) then target:Remove() end
    if IsValid(pilot) then pilot:Kick("Autonomous support smoke complete") end
    MsgN(("%sCOMPLETE | %d checks | %d failures"):format(prefix, checks, failures))
end

local function requireCheck(label, pass, detail)
    if check(label, pass, detail) then return true end
    finish()
    return false
end

local function holdPilot()
    pilot:SetPos(hold)
    pilot.D6Vel = Vector()
    pilot.D6ThrustCur = Vector()
end

local function spawnTarget()
    local hostile = D6_Actors.Create()
    if not IsValid(hostile) then return end
    hostile:SetPos(pilot:GetShootPos() + Vector(620, 150, 18))
    hostile:Spawn()
    hostile:SetMaxHealth(500)
    hostile:SetHealth(500)
    local physics = hostile:GetPhysicsObject()
    if IsValid(physics) then physics:EnableMotion(false) end
    hostile:AddEntityRelationship(pilot, D_HT, 99)
    return hostile
end

local function launchIncoming(towardPilot)
    local origin, direction
    if towardPilot then
        -- Approach from the side of the guard's current facing. Its own threat
        -- sensor must move and turn the plate into the incoming trajectory.
        threatDirection = guard:GetRight()
        origin = S.Anchor(pilot) + threatDirection * 590
        direction = -threatDirection
    else
        -- Cross the rear of the plate while travelling away from the pilot.
        plateForward = guard:GetForward()
        plateCenter = guard:GetPos() + plateForward * 12
        origin, direction = plateCenter - plateForward * 32, plateForward
    end
    incomingHit = false
    return D6_Wep.FireProjectile({owner=target, pos=origin, dir=direction,
        speed=780, swept=true, inherit=0, dmgClass="kinetic", life=1.1,
        onHit=function(_, victim) incomingHit = victim == pilot end})
end

local function launchContact(module, class, onHit, approach)
    local weapon = pilot:GetWeapon(class)
    if not IsValid(weapon) then weapon = pilot:Give(class) end
    if not IsValid(weapon) then return end
    local direction = approach or D6_Wep.AimAng(pilot):Forward()
    local shot = D6_Wep.FireProjectile({owner=pilot, weapon=weapon,
        pos=S.Socket(module, 1) - direction * 75, dir=direction,
        speed=1500, swept=true, inherit=0, dmgClass="energy", life=0.65,
        onHit=onHit or function() end})
    if IsValid(shot) then fixtureRounds[shot] = true end
    return shot
end

local function reserve()
    return pilot:GetAmmoCount(S.Ammo), D6_Energy.Get(pilot)
end

local function startPrism(now)
    prism = S.GetEntity(pilot, 1)
    if not requireCheck("Prism remains docked before contact", IsValid(prism) and S.GetState(pilot, 1) == "docked") then return end
    target:SetMaxHealth(2500)
    target:SetHealth(2500)
    -- Ensure spare cells for detecting an erroneous second charge.
    S.GrantInitial(pilot, true)
    contact.cells, contact.energy = reserve()
    contact.prismShotAt = prism:GetNWFloat("D6_SupportShotAt", 0)
    contact.round = launchContact(prism, "weapon_d6_plasma", function(projectile, victim)
        contact.redirected = victim == target and projectile.D6_SupportReflected and projectile:GetOwner() == pilot
    end)
    if not requireCheck("real own plasma round approaches Prism's docked socket", IsValid(contact.round)) then return end
    phase, nextAt = "prism_pulse", now + 0.74
end

local function startHidden(now)
    local assigned = S.Assign(pilot, 2, "resonator")
    hidden = S.GetEntity(pilot, 2)
    if not requireCheck("docked Hidden resolves in an ordinary support slot", assigned and IsValid(hidden)
        and S.GetState(pilot, 2) == "docked") then return end
    target:SetPos(S.Socket(hidden, 1) + Vector(155, -95, 0))
    contact.cells, contact.energy = reserve()
    contact.ready = pilot:GetNW2Float("D6_SupportReady2", 0)
    -- A lateral approach isolates Hidden from Prism at the front of the wing.
    contact.hiddenApproach = D6_Wep.AimAng(pilot):Right()
    contact.round = launchContact(hidden, "weapon_d6_heavy", nil, contact.hiddenApproach)
    if not requireCheck("real own blaster round approaches Hidden's docked socket", IsValid(contact.round)) then return end
    phase, nextAt = "hidden", now + 0.36
end

local function sampleContact(now)
    local cells, energy = reserve()
    if phase == "prism_pulse" then
        local stamp = prism:GetNWFloat("D6_SupportShotAt", 0)
        if stamp > contact.prismShotAt then contact.cost = contact.cost or contact.energy - energy
        else contact.energy = energy end
        if now < nextAt then return end
        local ready = pilot:GetNW2Float("D6_SupportReady1", 0)
        if not requireCheck("docked Prism redirects the ordinary pulse and deducts one activation",
            contact.redirected and cells == contact.cells - 1 and contact.cost and math.abs(contact.cost - 10) < 0.5
            and ready > now and S.GetState(pilot, 1) == "docked", ("energy=%.2f"):format(contact.cost or 0)) then return end
        contact.cells, contact.energy, contact.ready = cells, energy, ready
        contact.prismShotAt, contact.burst, contact.maxAlive = stamp, 0, 0
        contact.round = launchContact(prism, "weapon_d6_heavy")
        if not requireCheck("real own blaster round reaches the same docked Prism window", IsValid(contact.round)) then return end
        phase, nextAt = "prism_charge", now + 0.60
    elseif phase == "prism_charge" then
        local combat = prism:GetNWString("D6_SupportCombat", "idle")
        if now < nextAt and (combat ~= "charged_fire" or IsValid(contact.round)) then return end
        if not requireCheck("blaster contact arms Prism without charging again",
            combat == "charged_fire" and not IsValid(contact.round) and cells == contact.cells
            and energy >= contact.energy - 0.2 and pilot:GetNW2Float("D6_SupportReady1", 0) == contact.ready
            and S.GetState(pilot, 1) == "docked") then return end
        contact.chargedAt, phase = now, "prism_burst"
    elseif phase == "prism_burst" then
        local stamp = prism:GetNWFloat("D6_SupportShotAt", 0)
        if stamp > contact.prismShotAt then contact.burst, contact.prismShotAt = contact.burst + 1, stamp end
        if not contact.withoutTarget and now - contact.chargedAt >= 1.5 then
            target:SetPos(pilot:GetShootPos() + Vector(1800, 900, 0))
            contact.withoutTarget = contact.burst
        end
        if prism:GetNWString("D6_SupportCombat", "idle") == "charged_fire" then return end
        contact.duration = now - contact.chargedAt
        phase, nextAt = "prism_done", now + 0.5
    elseif phase == "prism_done" then
        if now < nextAt then return end
        check("charged Prism fires a sustained autonomous burst, then fully resets while docked",
            contact.burst >= 23 and contact.withoutTarget and contact.burst > contact.withoutTarget and prismHits > 3
            and contact.maxAlive <= 16 and contact.duration >= 8 and contact.duration <= 9
            and prism:GetNWString("D6_SupportCombat", "idle") == "idle" and S.GetState(pilot, 1) == "docked"
            and cells == contact.cells and prism:GetNWFloat("D6_SupportShotAt", 0) == contact.prismShotAt,
            ("rounds=%d attributed_hits=%d peak_live=%d seconds=%.2f"):format(contact.burst, prismHits,
                contact.maxAlive, contact.duration))
        startHidden(now)
    elseif phase == "hidden" then
        local ready = pilot:GetNW2Float("D6_SupportReady2", 0)
        if ready > contact.ready then contact.hiddenCost = contact.hiddenCost or contact.energy - energy
        else contact.energy = energy end
        if now < nextAt then return end
        if not requireCheck("docked Hidden detonates on its own blaster with one payment",
            hiddenHits == 1 and not IsValid(contact.round) and ready > now and cells == contact.cells - 1
            and contact.hiddenCost and math.abs(contact.hiddenCost - 18) < 0.5 and S.GetState(pilot, 2) == "docked",
            ("hits=%d energy=%.2f"):format(hiddenHits, contact.hiddenCost or 0)) then return end
        contact.ready, contact.cells = ready, cells
        contact.round = launchContact(hidden, "weapon_d6_heavy", nil, contact.hiddenApproach)
        if not requireCheck("a second real blaster arrives within Hidden's cooldown", IsValid(contact.round) and cells > 0) then return end
        phase, nextAt = "hidden_duplicate", now + 0.36
    elseif phase == "hidden_duplicate" and now >= nextAt then
        check("Hidden cooldown blocks duplicate detonation and payment", hiddenHits == 1 and cells == contact.cells
            and pilot:GetNW2Float("D6_SupportReady2", 0) == contact.ready)
        check("pilot issued no attack input or ordinary shots outside test fixtures", frames > 0
            and attackFrames == 0 and not ordinaryShot, ("commands=%d attacks=%d"):format(frames, attackFrames))
        finish()
    end
end

local function tick()
    local now = CurTime()
    if now >= deadline then requireCheck("smoke finishes before timeout", false, "phase=" .. phase); return end
    if not IsValid(pilot) or (phase ~= "pilot" and not pilot:Alive()) then
        requireCheck("test pilot remains alive", false); return
    end
    if hold then holdPilot() end
    if phase == "pilot" then
        if not S.CanUse(pilot) then return end
        if not hold then
            hold = pilot:GetPos() + Vector(0, 0, 850)
            pilot:SetEyeAngles(Angle())
            pilot.D6AngSynced = Angle()
            holdPilot()
            nextAt = now + 1.0
        end
        if now < nextAt then return end
        guard, interceptor = S.GetEntity(pilot, 2), S.GetEntity(pilot, 3)
        if not requireCheck("native flight owns docked Stvor and Klyck entities", IsValid(guard) and IsValid(interceptor)
            and guard.D6_SupportKind == "bulwark" and interceptor.D6_SupportKind == "interceptor"
            and S.GetState(pilot, 2) == "docked" and S.GetState(pilot, 3) == "docked"
            and interceptor:GetPos():DistToSqr((S.Anchor(pilot))) <= 180 ^ 2) then return end
        startPos, ammoBefore = interceptor:GetPos(), pilot:GetAmmoCount(S.Ammo)
        phase, nextAt = "orbit", now + 0.75
        return
    end

    if phase == "orbit" then
        moving = math.max(moving, startPos:Distance(interceptor:GetPos()))
        if now < nextAt then return end
        check("docked Klyck orbits a stationary pilot without spending a cell", moving > 8
            and pilot:GetAmmoCount(S.Ammo) == ammoBefore, ("displacement=%.1f SU"):format(moving))
        local activated, reason = S.Activate(pilot, 3)
        if not requireCheck("Klyck deploys on a clear site before any hostile exists", activated
            and pilot:GetAmmoCount(S.Ammo) == ammoBefore - 1, tostring(reason)) then return end
        phase = "search"
    elseif phase == "search" then
        if S.GetState(pilot, 3) ~= "active" then return end
        check("Klyck is active and initially has no shot or target", not IsValid(interceptor.D6_SupportTarget)
            and interceptor:GetNWFloat("D6_SupportShotAt", 0) == 0)
        target = spawnTarget()
        if not requireCheck("an off-axis hostile enters search range after deploy", IsValid(target)
            and S.IsHostile(pilot, target)) then return end
        shotAt, phase = 0, "intercept"
    elseif phase == "intercept" then
        targetTracked = targetTracked or interceptor.D6_SupportTarget == target
        local stamp = interceptor:GetNWFloat("D6_SupportShotAt", 0)
        if stamp > shotAt then shots, shotAt = shots + 1, stamp end
        if S.GetState(pilot, 3) ~= "docked" then return end
        check("Klyck autonomously acquires and hits the new hostile with its own finite burst",
            targetTracked and shots == 4 and damageHits > 0 and IsValid(target) and target:Health() < 500,
            ("acquired=%s shots=%d attributed_hits=%d hp=%d"):format(tostring(targetTracked), shots, damageHits, target:Health()))
        check("Klyck returns without a second cell payment", pilot:GetAmmoCount(S.Ammo) == ammoBefore - 1)
        guardHitAt = guard:GetNWFloat("D6_SupportHitAt", 0)
        incoming = launchIncoming(false)
        if not requireCheck("a real hostile round approaches the rear of the plate away from the pilot", IsValid(incoming)
            and S.IsHostileShot(pilot, incoming)) then return end
        phase, nextAt = "rear", now + 0.20
    elseif phase == "rear" then
        if now < nextAt then return end
        check("Stvor allows a rear-to-front plate crossing away from the pilot",
            IsValid(incoming) and (incoming:GetPos() - plateCenter):Dot(plateForward) > 50
            and guard:GetNWFloat("D6_SupportHitAt", 0) == guardHitAt)
        guardEnergy = D6_Energy.Get(pilot)
        incoming = launchIncoming(true)
        if not requireCheck("a real hostile round approaches the pilot from the guard's side", IsValid(incoming)
            and S.IsHostileShot(pilot, incoming)) then return end
        phase, nextAt = "front", now + 0.95
    elseif phase == "front" then
        guardReoriented = guardReoriented or guard:GetForward():Dot(threatDirection) > 0.85
        local energy = D6_Energy.Get(pilot)
        if guard:GetNWFloat("D6_SupportHitAt", 0) > guardHitAt then
            guardCost = guardCost or guardEnergy - energy
        else
            guardEnergy = energy
        end
        if now < nextAt then return end
        check("Stvor moves and turns into a side threat to the pilot for one guard payment", guardReoriented and not incomingHit
            and not IsValid(incoming) and guard:GetNWFloat("D6_SupportHitAt", 0) > guardHitAt
            and guardCost and math.abs(guardCost - 4) < 0.5 and S.GetState(pilot, 2) == "docked"
            and pilot:GetAmmoCount(S.Ammo) == ammoBefore - 1, ("energy=%.2f"):format(guardCost or 0))
        startPrism(now)
    else
        sampleContact(now)
    end

    local alive = 0
    for _, projectile in ipairs(ents.FindByClass("d6_projectile")) do
        if projectile:GetOwner() == pilot and not projectile.D6_SupportShot and not fixtureRounds[projectile] then ordinaryShot = true end
        if IsValid(prism) and projectile.D6_SourceSupport == prism and projectile:GetOwner() == pilot then alive = alive + 1 end
    end
    if contact.maxAlive then contact.maxAlive = math.max(contact.maxAlive, alive) end
end

if not requireCheck("support manager and weapon pipeline are loaded", S and D6_Wep and D6_Actors and D6_Energy) then return end
pilot = player.CreateNextBot("Abaddon Support QA")
if not requireCheck("test pilot connects", IsValid(pilot)) then return end
-- This fixture drives legacy deployments and physical contact; the zero-cell
-- escort smoke exercises the default policy without overrides.
pilot.D6_SupportAutoReady = {reflector=math.huge, bulwark=math.huge, interceptor=math.huge,
    missile=math.huge, resonator=math.huge}
pilot:GodEnable()

hook.Add("StartCommand", tag, function(ply, cmd)
    if ply ~= pilot then return end
    frames = frames + 1
    if cmd:KeyDown(IN_ATTACK) or cmd:KeyDown(IN_ATTACK2) then attackFrames = attackFrames + 1 end
    cmd:ClearMovement()
    cmd:ClearButtons()
end)
hook.Add("EntityTakeDamage", tag, function(victim, info)
    if victim ~= target or info:GetAttacker() ~= pilot then return end
    local inflictor = info:GetInflictor()
    if not IsValid(inflictor) then return end
    if inflictor == hidden then hiddenHits = hiddenHits + 1 end
    if inflictor:GetClass() ~= "d6_projectile" or not inflictor.D6_SupportShot or inflictor:GetOwner() ~= pilot then return end
    if inflictor.D6_SourceSupport == interceptor then damageHits = damageHits + 1 end
    if inflictor.D6_SourceSupport == prism then prismHits = prismHits + 1 end
end)

timer.Create(tag, 0.02, 0, function()
    local ok, failure = xpcall(tick, debug.traceback)
    if not ok then check("runtime error", false, tostring(failure)); finish() end
end)
