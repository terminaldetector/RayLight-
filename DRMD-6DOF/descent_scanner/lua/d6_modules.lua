-- ═══════════════════════════════════════════════════════════
-- d6_modules.lua — Модульная система дронов (Stage 8)
--   Регистр модулей, D6_BuildDrone(), единый диспетчер.
--   Хелперы перенесены из d6_ai_roles.lua.
-- ═══════════════════════════════════════════════════════════
if not SERVER then return end

-- ─── Регистр модулей ─────────────────────────────────────
D6_Modules = D6_Modules or {}

function D6_RegisterModule(name, def)
    assert(type(name) == "string", "D6_RegisterModule: name must be string")
    local VALID_SLOTS = { primaryL=true, primaryR=true, utility=true, core=true }
    assert(VALID_SLOTS[def.slot], "D6_RegisterModule: invalid slot '" .. tostring(def.slot) .. "'")
    D6_Modules[name] = def
end

-- ─── Shared helpers (moved from d6_ai_roles.lua) ─────────
local _D6ModCache  = {}
local _D6ModCacheT = 0

local function RefreshModCache()
    local ct = CurTime()
    if ct - _D6ModCacheT > 0.10 then
        _D6ModCache  = D6_Actors.GetAll()
        _D6ModCacheT = ct
    end
end

local function RolePhys(npc)
    local ph = npc:GetPhysicsObject()
    return IsValid(ph) and ph or nil
end

-- Lerp6 replaced by D6_FlightControl below; kept for reference only.
-- local function Lerp6(phys, target)
--     phys:SetVelocity(LerpVector(FrameTime() * 5, phys:GetVelocity(), target))
-- end

local function BulletHit(_, tr, _)
    if tr.Hit then
        local ef = EffectData()
        ef:SetOrigin(tr.HitPos); ef:SetNormal(tr.HitNormal); ef:SetScale(0.7)
        util.Effect("AR2Impact", ef)
    end
end

-- ─── Act 3: Flight Evolution — Stage 9-12 helpers ────────

-- Default physics profile (fallback when LOADOUT has no phys={} table).
-- Phase C: promoted legacy→physics (Stage 9-12 is now the default path),
-- + angMax clamp (Stage 10 stability).
-- Phase F: rollMul (per-axis roll authority), bankGain/bankMax (how hard the
-- class banks into turns) carry movement identity. All optional → defaults here.
local D6_DEFAULT_PHYS = {
    mass       = 80,
    spoolUp    = 8,   spoolDown = 3,
    velLerp    = 5,   maxSpeed  = 700,
    angPower   = 220, angInertia = 0.88, angSpinSup = 0.20, angMax = 400,
    rollMul    = 1.0, bankGain = 1.0, bankMax = 50,
    flightMode = "physics",
}

-- Stage 9: Orientation policy
-- Yaw → face target; Pitch → blend velocity/target; Roll → emergent bank.
-- Phase C: no-target fallback (orient to travel + auto-level) so patrolling
-- and idle drones no longer freeze their facing.
local function D6_ResolveOrientation(npc, target)
    local des    = npc.D6_DesiredAng
    local vel    = npc.D6_Vel
    local moving = vel:Length() > 50
    -- Phase F: per-class bank authority — how hard this drone rolls into turns.
    local fp     = npc.D6_PhysProfile or D6_DEFAULT_PHYS
    local bankG  = fp.bankGain or 1
    local bankM  = fp.bankMax  or 50

    if npc.D6_FireAim and (npc.D6_BraceUntil or 0)>CurTime() then
        local aim=(npc.D6_FireAim-npc:GetPos()):Angle()
        des.p,des.y,des.r=aim.p,aim.y,0
    elseif IsValid(target) then
        local toTarget = target:GetPos() - npc:GetPos()
        local desYaw   = toTarget:Angle().y
        local tgtPitch = toTarget:Angle().p
        local velPitch = moving and vel:Angle().p or tgtPitch
        local desPitch = tgtPitch + (velPitch - tgtPitch) * 0.6
        -- Roll: bank into yaw rate (mirrors d6_ai.lua:274 proven formula)
        des.p = desPitch
        des.y = desYaw
        des.r = math.Clamp(npc.D6_AngVel.y * -0.4 * bankG, -bankM, bankM)
    elseif moving then
        -- No target: face direction of travel, gentle bank, level wings.
        local va = vel:Angle()
        des.y = va.y
        des.p = va.p
        des.r = math.Clamp(npc.D6_AngVel.y * -0.4 * bankG, -bankM * 0.6, bankM * 0.6)
    else
        -- Idle: hold heading, level out pitch/roll.
        des.p = des.p * 0.9
        des.r = des.r * 0.8
    end
end

-- Stage 10: Angular spring-damper — moves D6_BodyAng toward D6_DesiredAng.
-- Phase C: per-axis angular-velocity clamp (fp.angMax) prevents over-rotation.
local function D6_StepAngular(npc, fp, ft)
    local av    = npc.D6_AngVel
    local body  = npc.D6_BodyAng
    local des   = npc.D6_DesiredAng
    local ai    = math.pow(fp.angInertia, ft * 60)
    local ap    = fp.angPower
    local maxAV = fp.angMax or 400

    av.y  = math.Clamp(av.y * ai + math.NormalizeAngle(des.y - body.y) * ap * ft, -maxAV, maxAV)
    body.y = math.NormalizeAngle(body.y + av.y * ft)

    av.p  = math.Clamp(av.p * ai + math.NormalizeAngle(des.p - body.p) * ap * ft, -maxAV, maxAV)
    body.p = math.Clamp(body.p + av.p * ft, -89, 89)

    -- Roll axis can have its own authority (fp.rollMul) for class identity.
    local rp = ap * (fp.rollMul or 1)
    av.r  = math.Clamp(av.r * ai + math.NormalizeAngle(des.r - body.r) * rp * ft, -maxAV, maxAV)
    body.r = math.NormalizeAngle(body.r + av.r * ft)

    npc:SetAngles(body)
    local ph = RolePhys(npc)
    if ph then ph:AddAngleVelocity(-ph:GetAngleVelocity() * fp.angSpinSup) end
end

-- Stage 11/12: Flight controller
-- legacy mode: bit-identical Lerp6 reproduction (Phase-0 non-breaking migration)
-- physics mode: two-stage spool (ThrustCur → DesiredVel) + inertia (Vel → ThrustCur)
local function D6_FlightControl(npc, fp, phys, ft)
    local burst=npc.D6_BossBurst
    if burst and burst.expires>CurTime() then
        D6_ReactorBoss.Ram(npc,burst,ft)
        phys:SetVelocity(burst.velocity)
        npc.D6_Vel=burst.velocity
        return
    end
    if fp.flightMode == "legacy" then
        if npc.D6_DesiredVel == nil then return end
        local rate = npc.D6_DesiredVelRate or 5
        phys:SetVelocity(LerpVector(ft * rate, phys:GetVelocity(), npc.D6_DesiredVel))
        return
    end

    -- Physics mode: spool ThrustCur, apply inertia via velLerp
    if npc.D6_DesiredVel ~= nil then
        local sp = (npc.D6_DesiredVel:LengthSqr() >= npc.D6_ThrustCur:LengthSqr())
                   and fp.spoolUp or fp.spoolDown
        npc.D6_ThrustCur = LerpVector(ft * sp, npc.D6_ThrustCur, npc.D6_DesiredVel)
    else
        -- Coast: engine winds down
        npc.D6_ThrustCur = LerpVector(ft * fp.spoolDown, npc.D6_ThrustCur, Vector(0,0,0))
    end

    npc.D6_Vel = LerpVector(ft * fp.velLerp, npc.D6_Vel, npc.D6_ThrustCur)
    local speed = npc.D6_Vel:Length()
    if speed > fp.maxSpeed then npc.D6_Vel = npc.D6_Vel * (fp.maxSpeed / speed) end
    if speed > 0.5 then phys:SetVelocity(npc.D6_Vel) end
end

-- ═══════════════════════════════════════════════════════════
-- Stage 15 — Collision Avoidance
-- Bends D6_DesiredVel away from world geometry BEFORE the flight
-- controller integrates it. Forward + horizontal whiskers; steer along
-- hit normals weighted by closeness. World brushes only (cheap), so it
-- never fights props/other drones. Additive — DesiredVel still owned by
-- the behavior; we only rotate it.
-- ═══════════════════════════════════════════════════════════
local _AVOID_MASK = MASK_SOLID_BRUSHONLY
local function D6_AvoidObstacles(npc, fp, ft)
    local dv = npc.D6_DesiredVel
    if dv == nil then return end
    -- The final route waypoint intentionally faces a wall-mounted aperture.
    if IsValid(npc.D6_RouteGate) and IsValid(npc.D6_RouteGate:GetLinkedGate()) then return end
    local speed = dv:Length()
    if speed < 1 then return end

    local dir   = dv / speed
    local pos   = npc:GetPos()
    local look  = math.Clamp(speed * 0.45, 90, 420)  -- lookahead scales with speed
    local right = dir:Cross(Vector(0, 0, 1)):GetNormalized()

    local steer, hit = Vector(0, 0, 0), false
    local function probe(d, weight)
        local tr = util.TraceLine({ start = pos, endpos = pos + d * look, filter = npc, mask = _AVOID_MASK })
        if tr.Hit and tr.Fraction < 1 then
            hit = true
            -- Slide component: project d onto the wall plane (parallel to wall = safe direction).
            -- This avoids the anti-parallel cancellation when d ≈ -HitNormal (head-on approach):
            -- the slide is the part of d that runs along the wall, not into it.
            local slide = d - tr.HitNormal * d:Dot(tr.HitNormal)
            if slide:LengthSqr() < 0.01 then
                -- Perfectly head-on: no slide direction. Pick an arbitrary tangent.
                slide = tr.HitNormal:Cross(Vector(0, 0, 1))
                if slide:LengthSqr() < 0.01 then slide = tr.HitNormal:Cross(Vector(1, 0, 0)) end
            end
            steer = steer + slide:GetNormalized() * (1 - tr.Fraction) * weight
        end
    end

    probe(dir, 1.0)
    probe((dir + right * 0.6):GetNormalized(), 0.6)
    probe((dir - right * 0.6):GetNormalized(), 0.6)
    -- Vertical probes: detect floor and ceiling obstacles.
    -- Critical for tunnels, vertical shafts, and diving/climbing attack runs.
    local up = right:Cross(dir):GetNormalized()
    probe((dir + up * 0.6):GetNormalized(), 0.4)  -- ceiling
    probe((dir - up * 0.6):GetNormalized(), 0.4)  -- floor

    if hit then
        local strength = fp.avoid or 1.3
        npc.D6_DesiredVel = (dir + steer * strength):GetNormalized() * speed
        -- Proximity brake: strong steer = close to geometry = reduce velocity so
        -- the drone has time/space to execute the turn. Caps at 60% speed reduction.
        local sl = steer:Length()
        if sl > 0.4 then
            npc.D6_Vel = npc.D6_Vel * math.max(0.4, 1 - (sl - 0.4) * 0.6)
        end
    end
end

-- ═══════════════════════════════════════════════════════════
-- Stage 14 — Advanced Maneuvers (orientation-only flair)
-- Barrel Roll / Split-S / Immelmann driven on D6_BodyAng directly (no
-- position teleports; velocity keeps flowing from combat motion). Module
-- fire stays angle-independent, so accuracy is never degraded.
-- ═══════════════════════════════════════════════════════════
local function D6_StartManeuver(npc, kind, ct)
    local body = npc.D6_BodyAng
    npc.D6_Maneuver = {
        kind = kind, t0 = ct,
        dur  = (kind == "barrel") and 0.7 or 1.0,
        r0   = body.r, p0 = body.p,
    }
end

-- Returns true while a maneuver controls orientation this tick.
local function D6_StepManeuver(npc, ct)
    local m = npc.D6_Maneuver
    if not m then return false end
    local frac = (ct - m.t0) / m.dur
    if frac >= 1 then npc.D6_Maneuver = nil; return false end

    local body = npc.D6_BodyAng
    if m.kind == "barrel" then
        body.r = math.NormalizeAngle(m.r0 + frac * 360)
    elseif m.kind == "split_s" then
        body.r = math.NormalizeAngle(m.r0 + math.min(1, frac * 2) * 180)
        body.p = math.Clamp(m.p0 + math.max(0, frac - 0.5) * 2 * -100, -89, 89)
    elseif m.kind == "immelmann" then
        body.p = math.Clamp(m.p0 + math.min(1, frac * 1.6) * 70, -89, 89)
        body.r = math.NormalizeAngle(m.r0 + math.max(0, frac - 0.6) * 2.5 * 180)
    end

    npc.D6_AngVel.r = 0
    npc:SetAngles(body)
    return true
end

-- ═══════════════════════════════════════════════════════════
-- Phase D — Combat Motion (fight through movement)
-- A per-role pattern state machine that NEVER lets a drone sit still
-- while engaged. Three phases compose the six requested motions:
--   ORBIT  → orbit attack (circle-strafe at preferred radius, firing)
--   RUN    → attack run; vertical bias = dive attack (from above) or
--            climb attack (from below)
--   BREAK  → break-away maneuver (peel off + altitude swing, maybe flair)
--   loop ORBIT→RUN→BREAK→ORBIT = re-engagement loop
-- Per-role style decides preferred radius, how often it commits to a run
-- (aggression), and vertical aggressiveness (vbias). Ranged/support roles
-- (aggression 0, no runs) orbit perpetually instead of hovering.
-- ═══════════════════════════════════════════════════════════
local D6_COMBAT_STYLE = {
    -- assault: aggressive diver — tight orbit, frequent diving runs. 30° max orbital tilt.
    pressure = { orbitR=480, inclMax=0.52, orbitMin=0.8, orbitMax=1.6, runMin=0.8, runMax=1.4,
                 breakMin=0.7, breakMax=1.1, breakIn=220, vbias=0.55, aggression=0.85, spdMul=1.0 },
    -- Fallback for Workshop profiles with the original flank/orbit controls.
    flank    = { orbitR=380, inclMax=1.05, orbitMin=1.2, orbitMax=2.6, runMin=0.6, runMax=1.0,
                 breakMin=0.6, breakMax=1.0, breakIn=200, vbias=0.7,  aggression=0.75, spdMul=1.12 },
    -- artillery: near-flat orbit (10° max) — deliberate shell platform silhouette.
    standoff = { orbitR=720, inclMax=0.17, orbitMin=3.0, orbitMax=5.0, runMin=0, runMax=0,
                 breakMin=1.0, breakMax=1.6, breakIn=600, vbias=0.2,  aggression=0.0,  spdMul=0.95 },
    -- support: high-strafe kiting orbit, evasive, 40° max tilt for vertical variance.
    support  = { orbitR=650, inclMax=0.70, orbitMin=1.6, orbitMax=3.2, runMin=0, runMax=0,
                 breakMin=1.0, breakMax=1.5, breakIn=400, vbias=0.3,  aggression=0.0,  spdMul=1.15 },
    -- heavy_elite: slow orbit, 20° max tilt — massive but not flat.
    anchor   = { orbitR=550, inclMax=0.35, orbitMin=1.2, orbitMax=2.2, runMin=1.0, runMax=1.6,
                 breakMin=0.6, breakMax=1.0, breakIn=200, vbias=0.45, aggression=0.7, spdMul=1.0 },
}

local _UP = Vector(0, 0, 1)

-- Dive when above the target, climb when below, else set up a vertical pass.
local function D6_PickRunType(npc, target)
    local dz = npc:GetPos().z - target:GetPos().z
    if dz > 120 then return "dive"
    elseif dz < -120 then return "climb"
    else return (math.random() < 0.5) and "dive" or "climb" end
end

-- Combat motion drives whenever engaged, EXCEPT during behavior-owned
-- special movement (retreat / charge) — those keep the behavior's intent.
local function D6_ShouldFightMoving(npc, target, dist, loadout)
    if not IsValid(target) then return false end
    if dist > (loadout.rangeMax or 800) * 2.4 then return false end  -- still approaching: let behavior run
    local ai, st = npc.D6_AI, npc.D6_RoleState
    if ai~="pressure" and ai~="flank" and not npc.D6_CombatStyle then return false end
    if (ai == "pressure" or ai == "standoff") and st == 4 then return false end  -- retreat
    if ai == "anchor" and st == 4 then return false end                          -- charge
    return true
end

-- Build a new randomised orbital-plane normal within inclMax radians of world-UP.
-- Each orbit phase entry re-randomises so every engagement sweep uses a fresh tilt,
-- giving drones varied vertical attack geometry across encounters.
local function D6_RollOrbitalNormal(style)
    local inclMax = style.inclMax or 0.35
    local yr  = math.Rand(0, 360)
    local pr  = math.Rand(0, inclMax) * 57.296  -- radians → degrees for Angle()
    local tf  = Angle(pr, yr, 0):Forward()
    local cand = Vector(0, 0, 1):Cross(tf)
    return (cand:LengthSqr() > 0.01) and cand:GetNormalized() or Vector(0, 1, 0)
end

local function D6_CombatMotion(npc, loadout, target, dist, ct, style)
    local spd  = (loadout.speed or 500) * (style.spdMul or 1)
    local tpos = target:GetPos()
    local mpos = npc:GetPos()

    local prevPhase = npc.D6_CMPhase or 1
    local phase     = prevPhase
    if not npc.D6_CMSign or npc.D6_CMSign == 0 then
        npc.D6_CMSign = (math.random() < 0.5) and 1 or -1
    end

    if phase == 1 then
        -- ── ORBIT ATTACK ───────────────────────────────────────
        -- True 3D sphere orbit on a tilted orbital plane (D6_CMNormal).
        -- Re-randomise the plane on every phase-1 entry so vertical geometry varies
        -- across combat cycles. Radial correction maintains preferred orbit radius.
        if prevPhase ~= 1 then  -- entering orbit from break or fresh start
            npc.D6_CMNormal = D6_RollOrbitalNormal(style)
        end
        local orbitNormal = npc.D6_CMNormal or _UP

        local R    = style.orbitR or 500
        local r    = mpos - tpos               -- radial vector: target → drone
        local rLen = r:Length()
        local rHat = rLen > 1 and (r / rLen) or npc:GetForward()

        -- Tangent lies on the orbital plane at the drone's current sphere position.
        local tangent3D = rHat:Cross(orbitNormal):GetNormalized()
        if tangent3D:LengthSqr() < 0.01 then
            tangent3D = orbitNormal:Cross(Vector(1, 0, 0)):GetNormalized()
        end

        -- Radial correction steers toward preferred orbit radius.
        local radErr = math.Clamp((rLen - R) / math.max(R, 1), -1, 1)
        npc.D6_DesiredVel = (tangent3D * npc.D6_CMSign - rHat * radErr * 0.5):GetNormalized() * spd

        if ct > (npc.D6_CMEnd or 0) then
            if (style.runMax or 0) > 0 and math.random() < (style.aggression or 0.5) then
                phase = 2
                npc.D6_CMRunType = D6_PickRunType(npc, target)
                npc.D6_CMEnd = ct + math.Rand(style.runMin or 0.8, style.runMax or 1.4)
            else
                npc.D6_CMEnd = ct + math.Rand(style.orbitMin or 1.5, style.orbitMax or 3.0)
                if math.random() < 0.3 then npc.D6_CMSign = -npc.D6_CMSign end
            end
        end

    elseif phase == 2 then
        -- ── ATTACK RUN ─────────────────────────────────────────
        -- Full 3D approach; dive/climb uses the orbital-plane "up" axis so runs
        -- tilt through vertical space rather than just adding a Z scalar.
        local orbitNormal = npc.D6_CMNormal or _UP
        local to3D = (tpos - mpos):GetNormalized()
        -- In-plane perpendicular to approach direction = the vertical axis for bias.
        local perpUp = to3D:Cross(orbitNormal):Cross(to3D):GetNormalized()
        if perpUp:LengthSqr() < 0.01 then perpUp = orbitNormal end

        local vb   = style.vbias or 0.4
        local vert = (npc.D6_CMRunType == "dive") and -vb
                  or (npc.D6_CMRunType == "climb") and  vb or 0
        npc.D6_DesiredVel = (to3D + perpUp * vert):GetNormalized() * spd

        if ct > (npc.D6_CMEnd or 0) or dist < (style.breakIn or 250) then
            phase = 3
            npc.D6_CMEnd = ct + math.Rand(style.breakMin or 0.7, style.breakMax or 1.1)
            if ct > (npc.D6_ManeuverCD or 0) and math.random() < 0.5 then
                -- NPC Workshop: npc.D6_Maneuvers фильтрует доступные манёвры
                local kinds = { "barrel", "split_s", "immelmann" }
                if istable(npc.D6_Maneuvers) then
                    kinds = {}
                    for _, k in ipairs({ "barrel", "split_s", "immelmann" }) do
                        if npc.D6_Maneuvers[k] then kinds[#kinds + 1] = k end
                    end
                end
                if #kinds > 0 then
                    D6_StartManeuver(npc, kinds[math.random(#kinds)], ct)
                    npc.D6_ManeuverCD = ct + math.Rand(4, 7)
                end
            end
        end

    else
        -- ── BREAK-AWAY ─────────────────────────────────────────
        -- Peel off in 3D: reverse approach + orbital-plane cross-tangent + orbital
        -- normal swing (opposite of the run vertical bias) for altitude recovery.
        local orbitNormal = npc.D6_CMNormal or _UP
        local backDir = -(tpos - mpos):GetNormalized()
        local crossTangent = backDir:Cross(orbitNormal):GetNormalized()
        if crossTangent:LengthSqr() < 0.01 then
            crossTangent = orbitNormal:Cross(Vector(0, 0, 1)):GetNormalized()
        end
        local swing = (npc.D6_CMRunType == "climb") and -0.4 or 0.5
        npc.D6_DesiredVel = (backDir * 0.4 + crossTangent * npc.D6_CMSign * 0.7
                           + orbitNormal * swing):GetNormalized() * spd

        if ct > (npc.D6_CMEnd or 0) then
            phase = 1
            npc.D6_CMEnd = ct + math.Rand(style.orbitMin or 1.0, style.orbitMax or 2.0)
            if math.random() < 0.4 then npc.D6_CMSign = -npc.D6_CMSign end
        end
    end

    npc.D6_CMPhase = phase
end

-- ─── Модули ───────────────────────────────────────────────

D6_RegisterModule("EnforcerBattery", {
    slot = "primaryL", energyCost = 19, cooldown = 3.9, range = 1450,
    OnFire = function(npc, target) D6_Patterns.Enforcer(npc, target) end,
})

D6_RegisterModule("ArcBattery", {
    slot = "primaryL", energyCost = 23, cooldown = 4.6, range = 1510,
    OnFire = function(npc, target) D6_Patterns.ArcElite(npc,target) end,
})

local function fireFromModule(npc, target, ctx, kind, speed, damage, art, spread, soundName, steer)
    local socket = ctx.slot == "primaryR" and 2 or 1
    if D6_Patterns.AimVolley(npc,target,socket,kind,speed,damage,art,spread,steer) then
        npc:EmitSound(soundName, 74, socket == 1 and 102 or 111)
    end
end

D6_RegisterModule("Pulsar", {
    slot = "primaryL", energyCost = 3, cooldown = .36, range = 950,
    OnFire = function(npc,target,ctx)
        fireFromModule(npc,target,ctx,"kinetic",1480,12,nil,ctx.slot=="primaryR" and .035 or 0,"weapons/ar2/ar2_fire1.wav")
    end,
})
D6_RegisterModule("Laser", {
    slot = "primaryL", energyCost = 3, cooldown = .41, range = 1020,
    OnFire = function(npc,target,ctx)
        fireFromModule(npc,target,ctx,"energy",1710,14,"shot_arcpulse",0,"weapons/irifle/irifle_fire2.wav")
    end,
})
D6_RegisterModule("Missile", {
    slot = "primaryR", energyCost = 18, cooldown = 2.71, range = 2500,
    OnFire = function(npc,target,ctx)
        D6_Patterns.Warn(npc,target:WorldSpaceCenter(),.57,true)
        timer.Simple(.57,function()
            if not IsValid(npc) or npc:Health() <= 0 then return end
            npc:StopSound("ambient/energy/zap_loop1.wav")
            if not D6_EnemyAI.CanSee(npc,target) then return end
            fireFromModule(npc,target,ctx,"explosive",1100,32,"shot_homing",.07,"weapons/rpg/rocketfire1.wav",D6_Patterns.HomeTowards(target,1.1))
        end)
    end,
})
D6_RegisterModule("ComBall", {
    slot = "primaryR", energyCost = 27, cooldown = 3.47, range = 1175,
    OnFire = function(npc,target,ctx)
        fireFromModule(npc,target,ctx,"energy",950,40,"shot_ion",0,"ambient/energy/zap5.wav")
    end,
})

local function repairCandidates(npc,radius)
    local source=D6_Drones.Get(npc)
    local candidates={}
    for _,ally in ipairs(ents.FindInSphere(npc:GetPos(),radius)) do
        if not IsValid(ally) or ally==npc or not ally.D6_Variant or ally.D6_Dead or ally:Health()<=0 then continue end
        local art=D6_Drones.Get(ally)
        if not art or (source and art.faction~=source.faction) then continue end
        local damage=1-ally:Health()/math.max(1,ally:GetMaxHealth())
        if damage>0 then candidates[#candidates+1]={unit=ally,damage=damage} end
    end
    table.sort(candidates,function(a,b)
        if a.damage~=b.damage then return a.damage>b.damage end
        return a.unit:EntIndex()<b.unit:EntIndex()
    end)
    return candidates
end

-- REPAIRBEAM — лечит союзников в радиусе
D6_RegisterModule("RepairBeam", {
    slot = "utility", energyCost = 0, cooldown = 0, range = 0, passive = true,
    Think = function(npc, ctx)
        if CurTime() < (npc.D6_NextHeal or 0) then return end
        local lo       = npc.D6_Loadout or {}
        local interval = lo.healInterval or 0.5
        local radius   = lo.healRadius   or 300
        local amt      = lo.healAmt      or 4
        npc.D6_NextHeal = CurTime() + interval
        local slot=(npc.D6_RepairPort or 0)%2+1
        for _, candidate in ipairs(repairCandidates(npc,radius)) do
            if D6_Patterns.Repair(npc,candidate.unit,slot,amt) then npc.D6_RepairPort=slot;break end
        end
    end,
})

-- SHIELDGENERATOR — регенерирует щит дрона (core, Think-based)
D6_RegisterModule("ShieldGenerator", {
    slot = "core", energyCost = 0, cooldown = 0, range = 0, passive = true,
    Think = function(npc, ctx)
        if npc.D6_Shield == nil or npc.D6_ShieldMax == nil then return end
        local last = npc.D6_ShieldLastHit or 0
        if (CurTime() - last) < 3 then return end
        if npc.D6_Shield < npc.D6_ShieldMax then
            npc.D6_Shield = math.min(npc.D6_ShieldMax, npc.D6_Shield + 8 * FrameTime())
        end
    end,
})

-- GRAVITYUNIT — гравитационный толчок (utility)
D6_RegisterModule("GravityUnit", {
    slot = "utility", energyCost = 15, cooldown = 3.0, range = 600,
    OnFire = function(npc, target, ctx)
        local myPos = npc:GetPos()
        local dir   = (target:GetPos() - myPos):GetNormalized()
        target:SetVelocity(-dir * 800 + Vector(0, 0, 200))
        local ef = EffectData(); ef:SetOrigin(target:GetPos()); ef:SetScale(3)
        util.Effect("cball_bounce", ef)
        npc:EmitSound("weapons/physcannon/superphys_launch1.wav", 85, 80)
    end,
})

-- ─── D6_BuildDrone ────────────────────────────────────────
-- loadout = {
--   ai, slots={primaryL,primaryR,utility,core}, hp, scale, color, speed,
--   rangeMin, rangeMax, retreatHP, retreatDist, chargeDist, chargeCD, chargeDur, chargeSpeed,
--   healRadius, healAmt, healInterval,
--   shield, shieldMax, armor, armorMax, resist={kinetic,energy,explosive}
-- }
function D6_BuildDrone(loadout, pos, targetPly)
    -- NPC Workshop: базовая сущность настраивается профилем
    local npc = D6_Actors.Create(loadout.entity)
    if not IsValid(npc) then return nil end

    npc:SetPos(pos)
    npc:Spawn()
    npc:Activate()

    -- NPC Workshop: кастомная модель/скин/бодигруппы (опционально)
    if loadout.model and loadout.model ~= ""
        and util.IsValidModel(loadout.model) then
        npc:SetModel(loadout.model)
    end
    if loadout.skin then npc:SetSkin(loadout.skin) end
    if istable(loadout.bodygroups) then
        for grp, val in pairs(loadout.bodygroups) do
            npc:SetBodygroup(tonumber(grp) or 0, val)
        end
    end

    -- Поведение и состояние
    npc.D6_AI        = loadout.ai
    npc.D6_Loadout   = loadout
    npc.D6_RoleState = 1
    npc.D6_NextAttack = CurTime() + 1
    npc.D6_NextHeal   = CurTime() + (loadout.healInterval or 0.5)
    npc.D6_ChargeCD   = 0
    npc.D6_ChargeOn   = false
    npc.D6_ChargeEnd  = 0

    -- Визуал
    npc:SetRenderMode(RENDERMODE_TRANSCOLOR)
    npc:SetColor(loadout.color or Color(200, 200, 200))
    npc:SetModelScale(loadout.scale or 1.0, 0)
    -- NPC Workshop: collisionScale масштабирует хитбокс отдельно от модели
    if loadout.hull then
        local hull = loadout.hull
        local mins = Vector(-hull.radius, -hull.radius, -hull.below)
        local maxs = Vector(hull.radius, hull.radius, hull.above)
        npc:PhysicsInitBox(mins, maxs)
        npc:SetMoveType(MOVETYPE_VPHYSICS)
        npc:SetSolid(SOLID_VPHYSICS)
        npc:SetCollisionBounds(mins/loadout.scale, maxs/loadout.scale)
        D6_Wep.RegisterEnforcerHull(npc,hull)
    else
        local size = math.floor(12 * (loadout.scale or 1.0) * (loadout.collisionScale or 1.0))
        local mins = Vector(-size, -size, math.floor(-size * 0.8))
        local maxs = Vector(size, size, math.floor(size * 1.4))
        if npc:GetClass() == D6_Actors.Class then
            -- SetCollisionBounds alone does not resize a SOLID_VPHYSICS body.
            -- The procedural chassis owns its actual box; native Workshop NPCs
            -- retain their existing collision setup below.
            npc:PhysicsInitBox(mins, maxs)
            npc:SetMoveType(MOVETYPE_VPHYSICS)
            npc:SetSolid(SOLID_VPHYSICS)
            npc:SetCollisionBounds(mins/(loadout.scale or 1), maxs/(loadout.scale or 1))
            -- Scripted weapon traces also use the physical hull. The native
            -- point trace can hit the narrower fallback model on a Lua NPC.
            D6_Wep.RegisterEnforcerHull(npc, {scale=1, parts={{{mins:Unpack()},{maxs:Unpack()}}}})
        else
            npc:SetCollisionBounds(mins, maxs)
        end
    end
    npc:SetMaxHealth(loadout.hp or 100)
    npc:SetHealth(loadout.hp or 100)

    -- NPC Workshop: персональные переопределения (фолбэк — прежние
    -- константы; без профиля поведение байт-в-байт прежнее)
    npc.D6_CombatStyle = loadout.combat      -- → диспетчер вместо D6_COMBAT_STYLE[ai]
    npc.D6_Maneuvers   = loadout.maneuvers   -- → фильтр barrel/split_s/immelmann
    npc.D6_Swarm       = loadout.swarm       -- → веса boids (d6_ai.lua)
    npc.D6_SwarmExclude = istable(loadout.swarm) and loadout.swarm.exclude or nil
    npc.D6_NavGroups   = loadout.nav         -- → группы маршрутов nav-графа

    -- Враждебность
    if IsValid(targetPly) then
        npc:AddEntityRelationship(targetPly, D_HT, 99)
    else
        for _, ply in ipairs(player.GetAll()) do
            if IsValid(ply) then npc:AddEntityRelationship(ply, D_HT, 99) end
        end
    end

    -- Защитные слои (Stage 7, D6_DroneDefense)
    npc.D6_Shield       = loadout.shield    or 0
    npc.D6_ShieldMax    = loadout.shieldMax or 0
    npc.D6_Armor        = loadout.armor     or 0
    npc.D6_ArmorMax     = loadout.armorMax  or 0
    npc.D6_ShieldLastHit = 0
    npc.D6_Resist       = loadout.resist    or { kinetic=0, energy=0, explosive=0 }

    -- Модульная энергия (отдельно от пула игрока)
    npc.D6_ModEnergyMax = 100
    npc.D6_ModEnergy    = 100

    -- Привязка модулей по слотам
    npc.D6_Modules = {}
    local slots = loadout.slots or {}
    for slot, modName in pairs(slots) do
        if modName and D6_Modules[modName] then
            npc.D6_Modules[slot] = {
                def          = D6_Modules[modName],
                name         = modName,
                lastFire     = 0,
                disabledUntil = nil,
            }
        end
    end

    -- ── Act 3: Flight Evolution fields ───────────────────────
    local fp = loadout.phys or D6_DEFAULT_PHYS
    npc.D6_PhysProfile    = fp
    npc.D6_BodyAng        = Angle(npc:GetAngles())
    npc.D6_DesiredAng     = Angle(npc:GetAngles())
    npc.D6_AngVel         = { p=0, y=0, r=0 }
    npc.D6_Vel            = Vector(0, 0, 0)
    npc.D6_ThrustCur      = Vector(0, 0, 0)
    npc.D6_DesiredVel     = nil
    npc.D6_DesiredVelRate = 5
    -- Combat-motion + maneuver state (Phase C/D/Act3)
    npc.D6_CMPhase        = nil
    npc.D6_CMSign         = 0
    npc.D6_CMRunType      = nil
    npc.D6_CMNormal       = nil   -- tilted orbital-plane normal; re-rolled each orbit entry
    npc.D6_Maneuver       = nil
    npc.D6_ManeuverCD     = 0
    -- Stage 12.7: nav-graph patrol state
    npc.D6_NavPath        = nil
    npc.D6_PathIdx        = nil
    local bp = RolePhys(npc)
    if bp then
        bp:SetMass(fp.mass or D6_DEFAULT_PHYS.mass)
        bp:EnableGravity(false)
    end

    return npc
end

-- ─── Поведения (движение + машина состояний) ─────────────
local D6_RunBehavior = {}

-- PRESSURE (assault): PATROL/APPROACH/ATTACK/RETREAT
D6_RunBehavior["pressure"] = function(npc, phys, loadout, target, dist, ct)
    local state  = npc.D6_RoleState
    local hpFrac = npc:Health() / math.max(npc:GetMaxHealth(), 1)
    local rHP    = loadout.retreatHP or 0.3
    local rMax   = loadout.rangeMax  or 600
    local spd    = loadout.speed     or 500

    if state == 1 then
        if IsValid(target) and dist < 2000 then state = 2 end
    elseif state == 2 then
        if not IsValid(target) then state = 1
        elseif dist < rMax then state = 3
        elseif hpFrac < rHP then state = 4 end
    elseif state == 3 then
        if not IsValid(target) then state = 1
        elseif dist < 300 or hpFrac < rHP then state = 4
        elseif dist > rMax * 1.4 then state = 2 end
    elseif state == 4 then
        if not IsValid(target) or (dist > 700 and hpFrac > 0.5) then state = 2 end
    end
    npc.D6_RoleState = state

    if IsValid(target) then
        local dir  = (target:GetPos() - npc:GetPos()):GetNormalized()
        if state == 2 then
            npc.D6_DesiredVel = dir * spd
        elseif state == 3 then
            local perp = dir:Cross(Vector(0, 0, 1)):GetNormalized()
            npc.D6_DesiredVel = (dir * 0.3 + perp * 0.7):GetNormalized() * spd
        elseif state == 4 then
            npc.D6_DesiredVel = -dir * spd
        end
    end
    return state == 3
end

-- FLANK (interceptor): PATROL/APPROACH(перпендикулярно)/ATTACK(страйф)
D6_RunBehavior["flank"] = function(npc, phys, loadout, target, dist, ct)
    local state = npc.D6_RoleState
    local rMax  = loadout.rangeMax or 500
    local spd   = loadout.speed    or 750

    if state == 1 then
        if IsValid(target) and dist < 2000 then state = 2 end
    elseif state == 2 then
        if not IsValid(target) then state = 1
        elseif dist < rMax then state = 3 end
    elseif state == 3 then
        if not IsValid(target) then state = 1
        elseif dist > rMax * 1.5 then state = 2 end
    end
    npc.D6_RoleState = state

    if IsValid(target) then
        local dir  = (target:GetPos() - npc:GetPos()):GetNormalized()
        local perp = dir:Cross(Vector(0, 0, 1)):GetNormalized()
        if state == 2 then
            npc.D6_DesiredVel = (dir * 0.5 + perp * 0.5):GetNormalized() * spd
        elseif state == 3 then
            npc.D6_DesiredVel = perp * spd
        end
    end
    return state == 3
end

-- STANDOFF: hold a firing lane, then shift briefly after the salvo.
D6_RunBehavior["standoff"] = function(npc, phys, loadout, target, dist, ct)
    if not IsValid(target) then npc.D6_RoleState=1; return false end
    local rMin=loadout.rangeMin or 1500
    local rMax=loadout.rangeMax or 2500
    local retreat=loadout.retreatDist or 800
    local speed=loadout.speed or 220
    local state=dist<retreat and 4 or dist>rMax and 2 or 3
    npc.D6_RoleState=state
    local dir=(target:WorldSpaceCenter()-npc:WorldSpaceCenter()):GetNormalized()
    if state==2 then npc.D6_DesiredVel=dir*speed
    elseif state==4 then npc.D6_DesiredVel=-dir*speed*1.3
    elseif ct<(npc.D6_RepositionUntil or 0) then
        local sign=npc:EntIndex()%2==0 and 1 or -1
        npc.D6_DesiredVel=dir:Cross(vector_up):GetNormalized()*speed*.58*sign
    elseif dist<rMin then
        npc.D6_DesiredVel=-dir*speed*.28
    end
    return state==3
end

-- SUPPORT: repair an injured wingmate, with an escape route when threatened.
D6_RunBehavior["support"] = function(npc, phys, loadout, target, dist, ct)
    local radius=loadout.healRadius or 300
    local speed=loadout.speed or 280
    if IsValid(target) and dist<470 then
        local dir=(target:WorldSpaceCenter()-npc:WorldSpaceCenter()):GetNormalized()
        npc.D6_DesiredVel=-dir*speed
        npc.D6_RoleState=4
        return false
    end
    if ct>=(npc.D6_RepairSeekAt or 0) then
        local candidate=repairCandidates(npc,math.max(950,radius*3))[1]
        npc.D6_RepairTarget=candidate and candidate.unit or nil
        npc.D6_RepairSeekAt=ct+.36
    end
    local ally=npc.D6_RepairTarget
    npc.D6_RoleState=IsValid(ally) and 2 or 1
    if IsValid(ally) then
        local point=ally:WorldSpaceCenter()
        if point:DistToSqr(npc:WorldSpaceCenter())>(radius*.71)^2
            or not D6_EnemyAI.Clear(npc,npc:WorldSpaceCenter(),point,ally) then
            npc.D6_DesiredVel=D6_EnemyAI.Investigate(npc,point,speed*.66,ct)
        end
    end
    return false
end

-- ANCHOR: commit to a straight charge and recover in place.
D6_RunBehavior["anchor"] = function(npc, phys, loadout, target, dist, ct)
    local rMax=loadout.rangeMax or 900
    local speed=loadout.speed or 200
    if npc.D6_ChargeOn then
        if ct<npc.D6_ChargeEnd then
            npc.D6_DesiredVelRate=8
            npc.D6_DesiredVel=npc.D6_ChargeDirection*(loadout.chargeSpeed or 900)
            return false
        end
        npc.D6_ChargeCD=ct+(loadout.chargeCD or 8)
        npc.D6_ChargeOn=false
        npc.D6_ChargeRecover=ct+.33
        local origin=npc:GetPos()
        local struck=false
        for _,foe in ipairs(ents.FindInSphere(origin,100)) do
            if D6_EnemyAI.CanSee(npc,foe,origin) then
                D6_Wep.DirectDamage(npc,npc,foe,80,DMG_BLAST)
                struck=true
            end
        end
        if struck then npc:EmitSound("ambient/explosions/explode_1.wav",80,110) end
    end
    if ct<(npc.D6_ChargeRecover or 0) then npc.D6_RoleState=4; return false end
    if not IsValid(target) then npc.D6_RoleState=1; return false end
    local dir=(target:WorldSpaceCenter()-npc:WorldSpaceCenter()):GetNormalized()
    if dist>rMax then
        npc.D6_RoleState=2
        npc.D6_DesiredVel=dir*speed
        return false
    end
    if dist<(loadout.chargeDist or 600) and ct>(npc.D6_ChargeCD or 0) and D6_EnemyAI.CanSee(npc,target) then
        npc.D6_RoleState=4
        npc.D6_ChargeOn=true
        npc.D6_ChargeEnd=ct+(loadout.chargeDur or .4)
        npc.D6_ChargeDirection=dir
        return false
    end
    npc.D6_RoleState=3
    return true
end

-- ─── Единый диспетчер ────────────────────────────────────
hook.Add("Think", "D6_RoleDispatch", function()
    RefreshModCache()
    local ct = CurTime()
    local ft = FrameTime()
    if ft <= 0 then return end

    for _, npc in ipairs(_D6ModCache) do
        if not IsValid(npc) or npc.D6_Dead or npc:Health() <= 0 or not npc.D6_AI then continue end
        local phys = RolePhys(npc)
        if not phys then continue end

        local loadout = npc.D6_Loadout or {}
        local plan = D6_Swarm.GetPlan(npc)
        local interceptor = npc.D6_AI == "flank" and loadout.intercept and (not plan or plan.phase ~= "escort")
        local myPos   = npc:GetPos()
        local scanDist = math.max(loadout.rangeMax or 900, 900) * 2
        local target,observed=D6_EnemyAI.Observe(npc,scanDist,ct)
        local dist=observed and myPos:Distance(observed) or scanDist
        if IsValid(target) and npc.D6_Variant=="arc_elite" and ct>=(npc.D6_BankUpdate or 0) then
            npc.D6_BankUpdate=ct+.056
            D6_Drones.TrackBanks(npc,target:WorldSpaceCenter()+target:GetVelocity()*.075,.056)
        end

        -- Reset per-tick movement intent (behavior will set if actively moving)
        npc.D6_DesiredVel     = nil
        npc.D6_DesiredVelRate = 5

        local behavior = D6_RunBehavior[npc.D6_AI]
        local inAttack
        if interceptor then
            inAttack = D6_RunInterceptor(npc, loadout, target, ct)
        else
            if npc.D6_Intercept then D6_RunInterceptor(npc, loadout, nil, ct) end
            inAttack = behavior and behavior(npc, phys, loadout, target, dist, ct) or false
        end
        if not IsValid(target) and observed and not npc.D6_DesiredVel and npc.D6_AI~="support"
            and ct>=(npc.D6_ChargeRecover or 0) then
            npc.D6_RoleState=2
            npc.D6_DesiredVel=D6_EnemyAI.Investigate(npc,observed,(loadout.speed or 400)*.58,ct)
        end

        local fp = npc.D6_PhysProfile or D6_DEFAULT_PHYS

        -- Stage 12.7: nav-graph patrol when idle (state 1, no player in range).
        -- Uses D6_NavFindPath / D6_PathFollow from d6_nav.lua; both are safe no-ops
        -- when D6_NavGraph has no nodes (map has no d6_nav_node entities).
        if npc.D6_RoleState == 1 and not IsValid(target) then
            if not npc.D6_NavPath then
                if table.Count(D6_NavGraph.nodes) >= 2 then
                    local wander
                    -- NPC Workshop: патрульный маршрут профиля — случайный
                    -- узел из группы nav.patrol; иначе прежнее блуждание.
                    local pgroup = istable(npc.D6_NavGroups) and npc.D6_NavGroups.patrol
                    if pgroup and pgroup ~= "" then
                        local pool = {}
                        for _, node in pairs(D6_NavGraph.nodes) do
                            if node.group == pgroup then pool[#pool + 1] = node.pos end
                        end
                        if #pool > 0 then wander = pool[math.random(#pool)] end
                    end
                    wander = wander or myPos + Vector(
                        math.Rand(-800, 800), math.Rand(-800, 800), math.Rand(-200, 200))
                    local path = D6_NavFindPath(myPos, wander, npc)
                    if path then
                        npc.D6_NavPath = path
                        npc.D6_PathIdx = 1
                    end
                end
            end
            if npc.D6_NavPath then
                local done = D6_PathFollow(npc, npc.D6_NavPath, loadout.speed or 400)
                if done then npc.D6_NavPath = nil end
            end
        elseif npc.D6_NavPath then
            npc.D6_NavPath, npc.D6_PathIdx, npc.D6_RouteGate = nil, nil, nil  -- engaged: abandon patrol path
        end

        -- Retreats, charges and coordinated interceptors own their route.
        -- NPC Workshop: персональный стиль профиля приоритетнее ролевого.
        local style = npc.D6_CombatStyle or D6_COMBAT_STYLE[npc.D6_AI]
        if not interceptor and style and D6_ShouldFightMoving(npc, target, dist, loadout) then
            D6_CombatMotion(npc, loadout, target, dist, ct, style)
        end

        if interceptor and npc.D6_DesiredVel then
            local hull = math.max(14, 16*(loadout.scale or 1)*(loadout.collisionScale or 1))
            npc.D6_DesiredVel = D6_Swarm.Avoid(npc, npc.D6_DesiredVel, hull)
        elseif plan and IsValid(target) and plan.target==target and plan.count>1
            and (npc.D6_AI=="pressure" or npc.D6_AI=="flank") then
            npc.D6_DesiredVel = D6_Swarm.Steering(npc,npc.D6_DesiredVel,fp.maxSpeed)
        else
            D6_AvoidObstacles(npc, fp, ft)
        end
        if (npc.D6_BraceUntil or 0)>ct then
            npc.D6_DesiredVel=npc.D6_Vel*.18
            npc.D6_DesiredVelRate=7
        end

        -- Stages 9/10/14: orientation (maneuver override → else target/travel) → angular
        if not D6_StepManeuver(npc, ct) then
            D6_ResolveOrientation(npc, IsValid(target) and target or nil)
            D6_StepAngular(npc, fp, ft)
        end

        -- Stages 11/12: flight controller integrates D6_Vel → physics
        D6_FlightControl(npc, fp, phys, ft)

        -- Модульный огонь и Think
        if npc.D6_Modules then
            for slot, modEntry in pairs(npc.D6_Modules) do
                if not modEntry then continue end
                -- Восстановление повреждённого модуля
                if modEntry.disabledUntil then
                    if ct >= modEntry.disabledUntil then
                        modEntry.disabledUntil = nil
                    else
                        continue
                    end
                end

                local def = modEntry.def
                if not def then continue end

                if def.Think and (def.passive or IsValid(target)) then
                    def.Think(npc, { target = target, dist = dist, ct = ct })
                end

                -- OnFire: только в фазе атаки, с кулдауном, дальностью, энергией
                if def.OnFire and inAttack and IsValid(target) and D6_Swarm.AllowsFire(npc,ct) then
                    local cd = def.cooldown or 1
                    if ct >= modEntry.lastFire + cd then
                        if dist <= (def.range or 1000) and D6_EnemyAI.CanSee(npc,target) then
                            local cost = def.energyCost or 0
                            if npc.D6_ModEnergy >= cost then
                                npc.D6_ModEnergy  = npc.D6_ModEnergy - cost
                                modEntry.lastFire = ct
                                def.OnFire(npc, target, { dist = dist, ct = ct, slot = slot })
                                if npc.D6_AI=="standoff" then npc.D6_RepositionUntil=ct+1.15 end
                            end
                        end
                    end
                end
            end
        end

        -- Реген щита дрона (базовый, если нет ShieldGenerator)
        if npc.D6_Shield ~= nil and npc.D6_ShieldMax and npc.D6_Shield < npc.D6_ShieldMax then
            local last = npc.D6_ShieldLastHit or 0
            if (ct - last) > 5 and not (npc.D6_Modules and npc.D6_Modules["core"]) then
                npc.D6_Shield = math.min(npc.D6_ShieldMax, npc.D6_Shield + 4 * ft)
            end
        end

        -- Реген модульной энергии
        local modMax = npc.D6_ModEnergyMax or 100
        if (npc.D6_ModEnergy or 0) < modMax then
            npc.D6_ModEnergy = math.min(modMax, (npc.D6_ModEnergy or 0) + 20 * ft)
        end
    end
end)

print("[D6] d6_modules.lua OK")
