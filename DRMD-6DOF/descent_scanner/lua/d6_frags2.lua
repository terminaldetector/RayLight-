-- =========================================================
-- DESCENT 6DOF: d6_frags2.lua
-- Бестиарий волна 2: ракетные элиты и страйдеры
--
-- НОВЫЕ ПРОТИВНИКИ:
--   rocket_elite_homing – Ракетный элитный (ГСН-ракета)
--   rocket_elite_aa     – Ракетный элитный (зенитка с взрывчаткой)
--   rocket_strider      – Ракетный страйдер (пространственные ракетные залпы)
--   plasma_strider      – Плазмострайдер (залпы слоями)
--
-- КОМАНДЫ СПАВНА:
--   6dof_spawn_rocket_elite_homing – ракетный ГСН-элита
--   6dof_spawn_rocket_elite_aa     – зенитка-элита
--   6dof_spawn_rocket_strider      – ракетный страйдер
--   6dof_spawn_plasma_strider      – плазмострайдер
--   6dof_spawn_wave2               – все 4 типа сразу
--
-- СОВМЕСТИМОСТЬ:
--   Диспетчер d6_modules.lua пропускает эти NPC (D6_AI == nil).
--   D6_FragsBoidsExclude расширяется — Boids их игнорирует.
--   Не трогает d6_frags.lua, d6_ai_roles.lua, d6_modules.lua.
-- =========================================================

if not SERVER then return end

-- ─── Исключение из Boids ──────────────────────────────────
D6_FragsBoidsExclude = D6_FragsBoidsExclude or {}
D6_FragsBoidsExclude["rocket_elite_homing"] = true
D6_FragsBoidsExclude["rocket_elite_aa"]     = true
D6_FragsBoidsExclude["rocket_strider"]      = true
D6_FragsBoidsExclude["plasma_strider"]      = true

-- ─── Цвета ───────────────────────────────────────────────
local WAVE2_COLORS = {
    rocket_elite_homing = Color(255, 140,   0),   -- оранжевый
    rocket_elite_aa     = Color( 60, 160,  60),   -- военный зелёный
    rocket_strider      = Color( 50,  50,  80),   -- тёмный стальной
    plasma_strider      = Color(120,  60, 255),   -- фиолетово-синий
}

-- ─── Константы ───────────────────────────────────────────

local REH_HP, REH_SCALE, REH_SHIELD = 300, 1.3, 80
local REAA_HP, REAA_SCALE, REAA_RESIST = 250, 1.2, .7
local RS_HP, RS_SCALE, RS_RESIST = 800, 2.2, .75
local PS_HP, PS_SCALE, PS_SHIELD = 600, 2.0, 200
local REH_MISSILE_SPD, REH_TURN_RATE = 2200, .08

local flights = {
    rocket_elite_homing = {standoff=650,speed=525,lateral=320,vertical=140,rate=1.35,
        angPower=205,angMax=180,bankGain=.89,bankMax=42,hull=25},
    rocket_elite_aa = {standoff=525,speed=300,lateral=130,vertical=0,rate=.70,
        angPower=180,angMax=118,bankGain=.45,bankMax=25,hull=25,antiAir=true},
    rocket_strider = {standoff=800,speed=450,lateral=265,vertical=180,rate=.93,
        angPower=170,angMax=102,bankGain=.72,bankMax=37,hull=38},
    plasma_strider = {standoff=970,speed=390,lateral=137,vertical=255,rate=1.19,
        angPower=155,angMax=96,bankGain=.66,bankMax=36,hull=40},
}

local function regenerateShield(npc, delay, rate)
    if (npc.D6_Shield or 0) < (npc.D6_ShieldMax or 0) and CurTime() > (npc.D6_ShieldLastHit or 0)+delay then
        npc.D6_Shield=math.min(npc.D6_ShieldMax,npc.D6_Shield+rate*FrameTime())
    end
end

-- ─── Вспомогательные ─────────────────────────────────────
-- Таблица активных ГСН-ракет волны 2 (отдельная от D6_SeekerMissiles)
D6_Wave2Missiles = D6_Wave2Missiles or {}

-- =========================================================
-- ╔════════════════════════════════════════════════════════╗
-- ║  1. РАКЕТНЫЙ ЭЛИТНЫЙ (ГСН) — rocket_elite_homing      ║
-- ║  npc_cscanner, масштаб 1.3, щит 80 HP                 ║
-- ║  Орбитирует на 500-800 u, стреляет одной               ║
-- ║  высокоманёвренной ГСН-ракетой каждые 5 с.             ║
-- ╚════════════════════════════════════════════════════════╝
-- =========================================================

function SpawnRocketEliteHoming(ply, customPos)
    local pos = customPos
    if not pos then
        local tr = ply:GetEyeTrace()
        pos = tr.HitPos + tr.HitNormal * 60
    end

    local npc = D6_Actors.Create()
    if not IsValid(npc) then return nil end

    npc:SetPos(pos)
    npc:Spawn()
    npc:Activate()

    npc:SetModelScale(REH_SCALE, 0)
    npc:SetMaxHealth(REH_HP)
    npc:SetHealth(REH_HP)
    npc:SetRenderMode(RENDERMODE_TRANSCOLOR)
    npc:SetColor(WAVE2_COLORS.rocket_elite_homing)

    D6_Session.SetVariant(npc, "rocket_elite_homing", ply)
    npc.D6_ActivateAttackAt = CurTime() + 2.5
    npc.D6_Shield      = REH_SHIELD
    npc.D6_ShieldMax   = REH_SHIELD

    if IsValid(ply) then
        npc:AddEntityRelationship(ply, D_HT, 99)
    end
    return npc
end

concommand.Add("6dof_spawn_rocket_elite_homing", function(ply)
    if not IsValid(ply) then return end
    ply.D6SpawnCD = ply.D6SpawnCD or 0
    if CurTime() < ply.D6SpawnCD then return end
    ply.D6SpawnCD = CurTime() + 2.5
    SpawnRocketEliteHoming(ply)
    ply:PrintMessage(HUD_PRINTTALK,
        "[ГСН-ЭЛИТА] Ракетный элитный (самонаводка) развёрнут!")
end)

-- ── Think: орбита + ГСН-ракета ───────────────────────────
hook.Add("Think", "D6Frags2_HomingEliteAI", function()
    for _, npc in ipairs(D6_Actors.GetAll()) do
        if npc.D6_Variant ~= "rocket_elite_homing" then continue end
        local physics=npc:GetPhysicsObject()
        if not IsValid(physics) then continue end
        regenerateShield(npc,3,5)
        D6_Patterns.FlyAttack(npc,physics,flights.rocket_elite_homing,D6_Patterns.HomingElite)
    end
end)

-- ── Щит ГСН-элиты поглощает урон ─────────────────────────
hook.Add("EntityTakeDamage", "D6Frags2_HomingEliteShield", function(target, dmginfo)
    if not IsValid(target) or target.D6_Variant ~= "rocket_elite_homing" then return end
    local shield = target.D6_Shield or 0
    if shield <= 0 then return end

    local dmg = dmginfo:GetDamage()
    if shield >= dmg then
        target.D6_Shield = shield - dmg
        dmginfo:SetDamage(0)
    else
        target.D6_Shield = 0
        dmginfo:SetDamage(dmg - shield)
    end
    target.D6_ShieldLastHit = CurTime()

    local ef = EffectData()
    ef:SetOrigin(target:GetPos()); ef:SetScale(0.8)
    util.Effect("cball_bounce", ef)
end)

-- =========================================================
-- ╔════════════════════════════════════════════════════════╗
-- ║  2. РАКЕТНЫЙ ЭЛИТНЫЙ (ЗЕНИТКА-AA) — rocket_elite_aa   ║
-- ║  npc_cscanner, масштаб 1.2                             ║
-- ║  Держится у "земли" (Z спавна), преследует игрока      ║
-- ║  горизонтально. Залп из 5 ракет с веером вверх,        ║
-- ║  каждые 4 с. 30% резист пулям.                         ║
-- ╚════════════════════════════════════════════════════════╝
-- =========================================================

function SpawnRocketEliteAA(ply, customPos)
    local pos = customPos
    if not pos then
        local tr = ply:GetEyeTrace()
        pos = tr.HitPos + tr.HitNormal * 40
    end

    local npc = D6_Actors.Create()
    if not IsValid(npc) then return nil end

    npc:SetPos(pos)
    npc:Spawn()
    npc:Activate()

    npc:SetModelScale(REAA_SCALE, 0)
    npc:SetMaxHealth(REAA_HP)
    npc:SetHealth(REAA_HP)
    npc:SetRenderMode(RENDERMODE_TRANSCOLOR)
    npc:SetColor(WAVE2_COLORS.rocket_elite_aa)

    D6_Session.SetVariant(npc, "rocket_elite_aa", ply)
    npc.D6_ActivateAttackAt = CurTime() + 3.0
    npc.D6_GroundZ   = pos.z  -- зенитка "приземляется" на высоту спавна

    if IsValid(ply) then
        npc:AddEntityRelationship(ply, D_HT, 99)
    end
    return npc
end

concommand.Add("6dof_spawn_rocket_elite_aa", function(ply)
    if not IsValid(ply) then return end
    ply.D6SpawnCD = ply.D6SpawnCD or 0
    if CurTime() < ply.D6SpawnCD then return end
    ply.D6SpawnCD = CurTime() + 2.5
    SpawnRocketEliteAA(ply)
    ply:PrintMessage(HUD_PRINTTALK,
        "[ЗЕНИТКА-AA] Зенитная ракетная установка развёрнута!")
end)

-- ── Think: удержание высоты + зенитный залп ──────────────
hook.Add("Think", "D6Frags2_AAAI", function()
    for _, npc in ipairs(D6_Actors.GetAll()) do
        if npc.D6_Variant ~= "rocket_elite_aa" then continue end
        local physics=npc:GetPhysicsObject()
        if not IsValid(physics) then continue end
        D6_Patterns.FlyAttack(npc,physics,flights.rocket_elite_aa,D6_Patterns.AntiAirElite)
    end
end)

-- ── 30% резист кинетике для зенитки ──────────────────────
hook.Add("EntityTakeDamage", "D6Frags2_AAArmor", function(target, dmginfo)
    if not IsValid(target) or target.D6_Variant ~= "rocket_elite_aa" then return end
    if bit.band(dmginfo:GetDamageType(), DMG_BULLET) ~= 0 then
        dmginfo:SetDamage(dmginfo:GetDamage() * REAA_RESIST)
    end
end)

-- =========================================================
-- ╔════════════════════════════════════════════════════════╗
-- ║  3. РАКЕТНЫЙ СТРАЙДЕР — rocket_strider                 ║
-- ║  npc_cscanner, масштаб 2.2, HP 800                     ║
-- ║  Боковые ракетные кассеты: колонны, кольцо, слои.     ║
-- ║  Ориентируется по трём осям, тормозит для залпа.      ║
-- ║  После серии уходит на следующий заход.               ║
-- ║  25% резист ВСЕМУ входящему урону.                     ║
-- ╚════════════════════════════════════════════════════════╝
-- =========================================================

function SpawnRocketStrider(ply, customPos)
    local pos = customPos
    if not pos then
        local tr = ply:GetEyeTrace()
        pos = tr.HitPos + tr.HitNormal * 100
    end

    local npc = D6_Actors.Create()
    if not IsValid(npc) then return nil end

    npc:SetPos(pos)
    npc:Spawn()
    npc:Activate()

    npc:SetModelScale(RS_SCALE, 0)
    npc:SetMaxHealth(RS_HP)
    npc:SetHealth(RS_HP)
    npc:SetRenderMode(RENDERMODE_TRANSCOLOR)
    npc:SetColor(WAVE2_COLORS.rocket_strider)

    D6_Session.SetVariant(npc, "rocket_strider", ply)
    npc.D6_ActivateAttackAt = CurTime() + 3.5

    if IsValid(ply) then
        npc:AddEntityRelationship(ply, D_HT, 99)
    end
    return npc
end

concommand.Add("6dof_spawn_rocket_strider", function(ply)
    if not IsValid(ply) then return end
    ply.D6SpawnCD = ply.D6SpawnCD or 0
    if CurTime() < ply.D6SpawnCD then return end
    ply.D6SpawnCD = CurTime() + 2.5
    SpawnRocketStrider(ply)
    ply:PrintMessage(HUD_PRINTTALK,
        "[СТРАЙДЕР] Ракетный страйдер развёрнут!")
end)

-- ── Think: заход, ракетный залп и уход ──────────────────
hook.Add("Think", "D6Frags2_RocketStriderAI", function()
    for _, npc in ipairs(D6_Actors.GetAll()) do
        if npc.D6_Variant ~= "rocket_strider" then continue end
        local physics=npc:GetPhysicsObject()
        if not IsValid(physics) then continue end
        D6_Patterns.FlyAttack(npc,physics,flights.rocket_strider,D6_Patterns.RocketStrider)
    end
end)

-- ── 25% резист всему урону для страйдера ─────────────────
hook.Add("EntityTakeDamage", "D6Frags2_StriderArmor", function(target, dmginfo)
    if not IsValid(target) or target.D6_Variant ~= "rocket_strider" then return end
    dmginfo:SetDamage(dmginfo:GetDamage() * RS_RESIST)
end)

-- =========================================================
-- ╔════════════════════════════════════════════════════════╗
-- ║  4. ПЛАЗМОСТРАЙДЕР — plasma_strider                    ║
-- ║  npc_cscanner, масштаб 2.0, щит 200 HP                ║
-- ║  Три слоя плазмы по заранее выбранной плоскости.     ║
-- ║  Наклоняет плоскость между залпами и меняет высоту.    ║
-- ║  Между зарядами есть окно восстановления.             ║
-- ╚════════════════════════════════════════════════════════╝
-- =========================================================

function SpawnPlasmaStrider(ply, customPos)
    local pos = customPos
    if not pos then
        local tr = ply:GetEyeTrace()
        pos = tr.HitPos + tr.HitNormal * 100
    end

    local npc = D6_Actors.Create()
    if not IsValid(npc) then return nil end

    npc:SetPos(pos)
    npc:Spawn()
    npc:Activate()

    npc:SetModelScale(PS_SCALE, 0)
    npc:SetMaxHealth(PS_HP)
    npc:SetHealth(PS_HP)
    npc:SetRenderMode(RENDERMODE_TRANSCOLOR)
    npc:SetColor(WAVE2_COLORS.plasma_strider)

    D6_Session.SetVariant(npc, "plasma_strider", ply)
    npc.D6_ActivateAttackAt = CurTime() + 4.0
    npc.D6_Shield     = PS_SHIELD
    npc.D6_ShieldMax  = PS_SHIELD

    if IsValid(ply) then
        npc:AddEntityRelationship(ply, D_HT, 99)
    end
    return npc
end

concommand.Add("6dof_spawn_plasma_strider", function(ply)
    if not IsValid(ply) then return end
    ply.D6SpawnCD = ply.D6SpawnCD or 0
    if CurTime() < ply.D6SpawnCD then return end
    ply.D6SpawnCD = CurTime() + 2.5
    SpawnPlasmaStrider(ply)
    ply:PrintMessage(HUD_PRINTTALK,
        "[ПЛАЗМАСТР.] Плазмострайдер развёрнут!")
end)

-- ── Think: смена высоты и серии плазмы ─────────────────
hook.Add("Think", "D6Frags2_PlasmaStriderAI", function()
    for _, npc in ipairs(D6_Actors.GetAll()) do
        if npc.D6_Variant ~= "plasma_strider" then continue end
        local physics=npc:GetPhysicsObject()
        if not IsValid(physics) then continue end
        regenerateShield(npc,4,2.5)
        D6_Patterns.FlyAttack(npc,physics,flights.plasma_strider,D6_Patterns.PlasmaStrider)
    end
end)

-- ── Щит плазмострайдера поглощает урон ───────────────────
hook.Add("EntityTakeDamage", "D6Frags2_PlasmaShield", function(target, dmginfo)
    if not IsValid(target) or target.D6_Variant ~= "plasma_strider" then return end
    local shield = target.D6_Shield or 0
    if shield <= 0 then return end

    local dmg = dmginfo:GetDamage()
    if shield >= dmg then
        target.D6_Shield = shield - dmg
        dmginfo:SetDamage(0)
    else
        target.D6_Shield = 0
        dmginfo:SetDamage(dmg - shield)
    end
    target.D6_ShieldLastHit = CurTime()

    local ef = EffectData()
    ef:SetOrigin(target:GetPos()); ef:SetScale(1.2)
    util.Effect("cball_bounce", ef)
end)

-- ─── Think: самонаведение ГСН-ракет волны 2 ──────────────
-- Обрабатывает только D6_Wave2Missiles (независимо от D6_SeekerMissiles).
hook.Add("Think", "D6Frags2_Wave2MissilesThink", function()
    if (D6_Wave2MissileTick or 0) > CurTime() then return end
    D6_Wave2MissileTick = CurTime() + 0.05  -- 20 Hz — как у Seeker

    local toRemove = {}

    for missile, data in pairs(D6_Wave2Missiles) do
        if not IsValid(missile) then
            toRemove[missile] = true
            continue
        end
        if CurTime() > data.expireTime then
            toRemove[missile] = true
            if IsValid(missile) then missile:Remove() end
            continue
        end

        local mph = missile:GetPhysicsObject()
        if not IsValid(mph) then continue end

        local missPos=missile:GetPos()
        local owner=IsValid(data.owner) and data.owner or missile:GetOwner()
        local tgt=data.target
        if not D6_EnemyAI.CanSee(owner,tgt,missPos) then
            tgt=D6_EnemyAI.FindVisiblePlayer(owner,missPos,3000)
            data.target = tgt
        end
        if not IsValid(tgt) then continue end

        local tgtPos   = tgt:WorldSpaceCenter()
        local dist     = missPos:Distance(tgtPos)
        local tgtVel   = tgt.D6_Vel or tgt:GetVelocity()
        local tof      = dist / (data.speed or REH_MISSILE_SPD)
        local predPos  = tgtPos + tgtVel * tof * 0.5

        local wantDir  = (predPos - missPos):GetNormalized()
        local newAng   = LerpAngle(data.turnRate or REH_TURN_RATE,
                                    missile:GetAngles(), wantDir:Angle())

        missile:SetAngles(newAng)
        mph:SetVelocity(newAng:Forward() * (data.speed or REH_MISSILE_SPD))
    end

    for m in pairs(toRemove) do D6_Wave2Missiles[m] = nil end
end)

hook.Add("EntityRemoved", "D6Frags2_MissileCleanup", function(ent)
    if D6_Wave2Missiles then D6_Wave2Missiles[ent] = nil end
end)

-- ─── Команда: все 4 типа волны 2 сразу ──────────────────
concommand.Add("6dof_spawn_wave2", function(ply)
    if not IsValid(ply) then return end
    ply.D6SpawnCD = ply.D6SpawnCD or 0
    if CurTime() < ply.D6SpawnCD then return end
    ply.D6SpawnCD = CurTime() + 2.5

    local tr      = ply:GetEyeTrace()
    local basePos = tr.HitPos + tr.HitNormal * 80

    local types = {
        { fn = SpawnRocketEliteHoming, label = "ГСН-элита"  },
        { fn = SpawnRocketEliteAA,     label = "зенитка-AA" },
        { fn = SpawnRocketStrider,     label = "страйдер"   },
        { fn = SpawnPlasmaStrider,     label = "плазмастр." },
    }

    for i, t in ipairs(types) do
        local angle  = ((i - 1) / #types) * math.pi * 2
        local offset = Vector(
            math.sin(angle) * 300,
            math.cos(angle) * 300,
            60
        )
        t.fn(ply, basePos + offset)
    end

    ply:PrintMessage(HUD_PRINTTALK, "[ВОЛНА 2] Все 4 типа врагов развёрнуты!")
end)

-- ─── InitPostEntity: информация в консоль ────────────────
hook.Add("InitPostEntity", "D6Frags2_PrintInfo", function()
    MsgC(Color(255, 160, 0),
        "\n[D6 Frags2] Волна 2 загружена. Команды спавна:\n",
        color_white,
        "  6dof_spawn_rocket_elite_homing – Ракетный элитный ГСН   (HP:" .. REH_HP  .. ", щит:" .. REH_SHIELD  .. ")\n",
        "  6dof_spawn_rocket_elite_aa     – Зенитная установка       (HP:" .. REAA_HP .. ")\n",
        "  6dof_spawn_rocket_strider      – Ракетный страйдер        (HP:" .. RS_HP   .. ")\n",
        "  6dof_spawn_plasma_strider      – Плазмострайдер           (HP:" .. PS_HP   .. ", щит:" .. PS_SHIELD  .. ")\n",
        "  6dof_spawn_wave2               – Все 4 типа сразу\n",
        Color(255, 160, 0),
        "[D6 Frags2] Варианты не входят в Boids (D6_FragsBoidsExclude).\n\n"
    )
end)
