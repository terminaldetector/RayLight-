-- ═══════════════════════════════════════════════════════════
-- d6_weapon_core.lua — Unified Weapon Framework (Phase B)
--
-- ЦЕЛЬ: не визуал, а ВЫРАЖЕНИЕ НАВЫКА ПИЛОТА. Оружие связано с
-- движением корабля:
--   • наследование скорости — снаряды несут импульс корабля,
--     поэтому по движущейся цели нужно упреждение (lead);
--   • отдача — каждый выстрел толкает корабль через ply.D6Vel,
--     поэтому залпами надо управлять (drift management);
--   • параллельные стволы — все дула бьют по борсайту (прицелу)
--     на любой дистанции, без схождения в фиксированную точку;
--   • цветовой язык урона — единая читаемость боя по классам.
--
-- Этот файл устраняет дублирование (ShootAng/Muzzle/EnsurePhys/
-- энергобар/делегирование ракет были скопированы в каждом SWEP)
-- и даёт единый спавнер D6_Wep.FireProjectile().
-- ═══════════════════════════════════════════════════════════

D6_Wep    = D6_Wep or {}
D6_DAMAGE = D6_DAMAGE or {}

-- ── Тюнинг связи с движением (реплицируемые конвары) ──────
-- Полная связь по умолчанию (Descent). Меняй вживую без правки кода:
--   d6_wep_inherit 1   — наследование скорости (0..1+)
--   d6_wep_recoil  1   — множитель отдачи (0 = выкл)
local cv_inherit = CreateConVar("d6_wep_inherit", "1.0",
    bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED), "Projectile ship-velocity inheritance factor", 0, 2)
local cv_recoil = CreateConVar("d6_wep_recoil", "1.0",
    bit.bor(FCVAR_ARCHIVE, FCVAR_REPLICATED), "Weapon firing recoil factor", 0, 3)

function D6_Wep.Inherit() return cv_inherit:GetFloat() end
function D6_Wep.Recoil()  return cv_recoil:GetFloat()  end

-- ═══════════════════════════════════════════════════════════
-- ТАКСОНОМИЯ УРОНА
-- Каждый класс задаёт: биты DMG_* (→ канал резиста в d6_shield),
-- цвета трассера/свечения (читаемость) и физпрофиль снаряда.
--   resist-канал d6_shield: BLAST→explosive, EBEAM/SHOCK→energy,
--   иначе→kinetic. Поэтому классы дают РАЗНЫЕ каналы.
-- ═══════════════════════════════════════════════════════════
D6_DAMAGE.kinetic = {
    dmgType = DMG_BULLET,                        -- → kinetic
    tracer  = Color(180, 220, 255),
    glow    = Color(140, 200, 255),
    gravity = false,                             -- пули быстрые, без дуги
}
D6_DAMAGE.energy = {
    dmgType = bit.bor(DMG_ENERGYBEAM, DMG_SHOCK),-- → energy
    tracer  = Color(80, 255, 140),
    glow    = Color(160, 255, 190),
    gravity = false,
}
D6_DAMAGE.explosive = {
    dmgType = DMG_BLAST,                          -- → explosive
    tracer  = Color(255, 140, 40),
    glow    = Color(255, 185, 95),
    gravity = false,
}
D6_DAMAGE.exotic = {
    dmgType = bit.bor(DMG_SHOCK, DMG_ENERGYBEAM), -- → energy (плазма-шар)
    tracer  = Color(0, 220, 255),
    glow    = Color(180, 255, 255),
    gravity = false,
}

function D6_Wep.DmgClass(name)
    return D6_DAMAGE[name] or D6_DAMAGE.kinetic
end

-- ═══════════════════════════════════════════════════════════
-- ПРИЦЕЛИВАНИЕ (единый источник — раньше ShootAng был в 7 файлах)
-- ═══════════════════════════════════════════════════════════
-- Направление стрельбы: pitch+yaw без крена (снаряд летит туда,
-- куда смотрит нос, крен на траекторию не влияет).
function D6_Wep.ShootAng(ply)
    local a = ply.D6AngSynced or ply.D6Ang or ply:EyeAngles()
    return Angle(a.p, a.y, 0)
end

-- Полный угол с креном — для смещения дул (rgt/up вращаются с креном).
function D6_Wep.AimAng(ply)
    return ply.D6AngSynced or ply.D6Ang or ply:EyeAngles()
end

-- Мировая позиция дула из { fwd, rgt, up }.
-- fwd берётся без крена (ShootAng), rgt/up — с креном (AimAng).
local function oldMuzzle(ply, off, aim)
    return ply:GetShootPos() + aim:Forward()*(off.fwd or 0)
        + aim:Right()*(off.rgt or 0) + aim:Up()*(off.up or 0)
end

function D6_Wep.Muzzle(ply, off, class, index)
    local aim = D6_Wep.AimAng(ply)
    if not class then
        local active = ply:GetActiveWeapon()
        class = IsValid(active) and active:GetClass() or ""
    end
    local slot = ply:GetNWBool("D6On") and D6_Arsenal.Slot(ply, class)
    if not slot then return oldMuzzle(ply, off, aim) end
    local item = D6_Arsenal.Entries[class]
    local origin = D6_Arsenal.MountOrigin(D6_Arsenal.Anchor(ply, aim), aim, slot)
    return D6_Arsenal.Port(origin, aim, item, index, off)
end

-- The workshop's explicit attachment points still take priority.
function D6_Wep.MuzzleFor(ply, class, idx, defaultOff)
    local override = D6_SCKBridge and D6_SCKBridge.GetMuzzle and D6_SCKBridge.GetMuzzle(class, idx)
    if override then return oldMuzzle(ply, override, D6_Wep.AimAng(ply)) end
    return D6_Wep.Muzzle(ply, defaultOff or {}, class, idx)
end

function D6_Wep.Converge(ply, muzzle, direction)
    if not ply:GetNWBool("D6On") then return direction end
    local origin = ply:GetShootPos()
    local tr = D6_Wep.CombatTrace({start = origin, endpos = origin + direction*8192, filter = ply, mask = MASK_SHOT})
    local distance = math.max((tr.HitPos - origin):Length(), 96)
    return (origin + direction*distance - muzzle):GetNormalized()
end

function D6_Wep.Targetable(owner, target)
    if not IsValid(target) or target == owner or target:Health() <= 0 then return false end
    if SERVER and target.D6_ReactorState then return D6_Reactor.Hittable(target, owner) end
    if target:IsPlayer() then return target:Alive() end
    if target:IsNPC() then return target:Disposition(owner) ~= D_LI end
    return target:IsNextBot()
end

function D6_Wep.Damageable(target)
    return IsValid(target) and (target:IsNPC() or target:IsPlayer() or target.D6_EpisodeTarget
        or target:GetClass() == "d6_gravity_panel" or target:GetClass() == "d6_geomod"
        or target:GetClass() == "func_breakable" or target:GetClass() == "func_breakable_surf")
end

local enforcerHulls = {}
local eliteScale = D6_Session.Enforcer.scale
local enforcerBoxes = {
    {Vector(-24,-18,-21)*eliteScale, Vector(26.7,18,15.5)*eliteScale},
    {Vector(-19,-31.6,-5.6)*eliteScale, Vector(28.8,-17,6)*eliteScale},
    {Vector(-19,17,-5.6)*eliteScale, Vector(28.8,31.6,6)*eliteScale},
    {Vector(-12,-22.5,16)*eliteScale, Vector(14.5,-6.4,28.7)*eliteScale},
    {Vector(-12,6.4,16)*eliteScale, Vector(14.5,22.5,28.7)*eliteScale},
}

function D6_Wep.RegisterEnforcerHull(npc, hull)
    local boxes = enforcerBoxes
    if hull and hull.parts then
        boxes = {}
        for i, part in ipairs(hull.parts) do
            boxes[i] = {Vector(unpack(part[1]))*hull.scale, Vector(unpack(part[2]))*hull.scale,part[3]}
        end
    end
    enforcerHulls[npc] = boxes
    npc:CallOnRemove("D6_EnforcerHull", function(ent) enforcerHulls[ent] = nil end)
end

local function includesEntity(filter, npc)
    if isfunction(filter) then return filter(npc) end
    if istable(filter) then return not table.HasValue(filter, npc) end
    return filter ~= npc
end

-- Stock scanner hitboxes don't extend to the custom chassis. Test the armour and pods
-- against the segment after the native trace so map cover and intervening hits still win.
function D6_Wep.CombatTrace(data)
    if GetGlobalBool("D6GeoLive",false) then data.ignoreworld=true end
    local result = data.mins and util.TraceHull(data) or util.TraceLine(data)
    if result.StartSolid or not next(enforcerHulls) then return result end
    local delta = data.endpos - data.start
    local length = delta:LengthSqr()
    if length < 0.001 then return result end
    local padding = data.maxs or vector_origin
    for npc, boxes in pairs(enforcerHulls) do
        if not IsValid(npc) or not includesEntity(data.filter, npc) then continue end
        local origin, angles = npc:GetPos(), npc:GetAngles()
        for _, box in ipairs(boxes) do
            local center,rotation=origin,angles
            if box[3] then center,rotation=D6_Drones.BankPose(npc,box[3],CurTime()) end
            local hit, normal = util.IntersectRayWithOBB(data.start, delta, center, rotation, box[1] - padding, box[2] + padding)
            if not hit then continue end
            local fraction = (hit - data.start):Dot(delta)/length
            if fraction >= 0 and fraction < result.Fraction then
                result = {Hit = true, HitNonWorld = true, HitWorld = false, StartSolid = false,
                    HitPos = hit, HitNormal = normal, Normal = delta:GetNormalized(), StartPos = data.start,
                    Fraction = fraction, Entity = npc, MatType = MAT_METAL, HitGroup = HITGROUP_GENERIC, PhysicsBone = 0}
            end
        end
    end
    return result
end

-- ═══════════════════════════════════════════════════════════
-- СВЯЗЬ С ДВИЖЕНИЕМ
-- ═══════════════════════════════════════════════════════════
-- Текущая скорость корабля. В 6DOF интегратор хранит ply.D6Vel
-- (d6_core.lua); вне 6DOF — обычный GetVelocity().
function D6_Wep.ShipVel(owner)
    if not IsValid(owner) then return Vector(0, 0, 0) end
    return (owner.D6On and owner.D6Vel) or owner:GetVelocity()
end

-- Отдача: толкает корабль ПРОТИВ направления выстрела.
-- Пишем прямо в ply.D6Vel — следующий тик Move() это интегрирует
-- (так же, как рывок/крюк в d6_core.lua). Сервер авторитетен.
function D6_Wep.ApplyRecoil(owner, dir, mag)
    if not SERVER or not IsValid(owner) then return end
    mag = (mag or 0) * D6_Wep.Recoil()
    if mag <= 0 then return end
    if owner.D6On and owner.D6Vel then
        owner.D6Vel = owner.D6Vel - dir * mag
    elseif owner.SetVelocity then
        owner:SetVelocity(-dir * mag)
    end
end

-- ═══════════════════════════════════════════════════════════
-- ФИЗИКА СНАРЯДА
-- ═══════════════════════════════════════════════════════════
function D6_Wep.EnsurePhys(ent, radius)
    local ph = ent:GetPhysicsObject()
    if IsValid(ph) then return ph end
    ent:PhysicsInitSphere(radius or 4, "metal")
    ent:SetMoveType(MOVETYPE_VPHYSICS)
    return ent:GetPhysicsObject()
end

if SERVER then
    util.AddNetworkString("D6_ImpactFX")
    util.AddNetworkString("D6_MuzzleFX")
    util.AddNetworkString("D6_MoveFX")

    function D6_Wep.MotionFX(from, to, kind)
        local recipients = RecipientFilter()
        recipients:AddPVS(from)
        recipients:AddPVS(to)
        net.Start("D6_MoveFX", true)
        net.WriteVector(from)
        net.WriteVector(to)
        net.WriteUInt(kind, 2)
        net.Send(recipients)
    end
    local tracked = {}
    local shotMesh = {kinetic = "shot_kinetic", energy = "shot_energy", explosive = "shot_rocket", exotic = "shot_exotic"}
    local shotFamily = {
        shot_kinetic = "kinetic", shot_shard = "kinetic",
        shot_energy = "arc", shot_arcpulse = "arc", shot_exotic = "arc",
        shot_shell = "rocket", shot_rocket = "rocket", shot_homing = "rocket", shot_cluster = "rocket",
        shot_ion = "heavy", shot_mega = "rocket",
    }

    local function shotPresentation(owner, art, support, explicit)
        if explicit then return explicit end
        local family = shotFamily[shotMesh[art] or art]
        if not family then return art end
        if support then return family == "rocket" and "support_rocket" or "support_bolt" end
        if not IsValid(owner) then return art end
        if owner.GetSpiderForm and owner:GetClass() == "d6_spider_turret" then
            return owner:GetSpiderForm() == 2 and "spider_heavy" or "spider_compact"
        end
        return owner.IsNPC and owner:IsNPC() and "enemy_" .. family or art
    end

    function D6_Wep.TagProjectile(ent, kind, scale, presentation)
        ent:SetNWString("D6_ProjectileArt", shotMesh[kind] or kind)
        ent:SetNWFloat("D6_ProjectileArtScale", scale or 1)
        if presentation and presentation ~= kind then ent:SetNW2String("D6_ShotFX", presentation) end
    end

    function D6_Wep.Ordnance(key, pos, owner, options)
        local spec = D6_Arsenal.Ordnance[key]
        if not spec or not spec.radius then return end
        local item = ents.Create("d6_ordnance")
        if not IsValid(item) then return end
        options = options or {}
        item.D6_Radius = spec.radius
        item.D6_Model = D6_Arsenal.NativeModel(spec.mesh)
        item.D6_Collectible = options.collectible
        item:SetPos(pos)
        item:SetAngles(options.angle or angle_zero)
        if IsValid(owner) then item:SetOwner(owner) end
        item:Spawn()
        item:SetCollisionGroup(options.group or COLLISION_GROUP_WEAPON)
        D6_Wep.TagProjectile(item, key, 1)
        local body = item:GetPhysicsObject()
        if not IsValid(body) then item:Remove(); return end
        body:SetMass(options.mass or 14)
        body:EnableGravity(options.gravity == true)
        body:EnableMotion(options.mobile == true)
        if options.mobile then body:Wake() end
        return item, body
    end

    function D6_Wep.MuzzleFX(pos, direction, kind)
        net.Start("D6_MuzzleFX", true)
        net.WriteVector(pos)
        net.WriteNormal(direction)
        net.WriteString(kind)
        net.SendPVS(pos)
    end

    function D6_Wep.ImpactFX(pos, normal, kind)
        net.Start("D6_ImpactFX", true)
        net.WriteVector(pos)
        net.WriteNormal(normal or vector_up)
        net.WriteString(kind)
        net.SendPVS(pos)
    end

    local ordinaryPrimary = {weapon_d6_mg=true, weapon_d6_flak=true, weapon_d6_plasma=true}

    function D6_Wep.MarkShot(weapon, origin, kick)
        if not IsValid(weapon) then return end
        weapon:SetNWFloat("D6_ShotAt", CurTime())
        weapon:SetNWFloat("D6_ShotKick", math.Clamp(kick or 1, 0.15, 2))
        if origin then weapon:SetNWVector("D6_ShotOrigin", origin) end
        if ordinaryPrimary[weapon:GetClass()] and D6_Supports and D6_Supports.OnPrimaryShot then
            D6_Supports.OnPrimaryShot(weapon:GetOwner())
        end
    end

    function D6_Wep.TrySpend(wep, ply, amount, context)
        if not IsValid(wep) or not IsValid(ply) then return false, "invalid" end
        local paid, reason
        if D6_WeaponFeed then
            paid, reason = D6_WeaponFeed.TrySpend(wep, ply, amount, context)
        else
            paid = D6_Energy.TryConsume(ply, "weapons", amount)
            reason = paid and nil or "energy"
        end
        if paid then return true end
        if context == "rail_lure" then
            wep:SetNextSecondaryFire(math.max(wep:GetNextSecondaryFire(), CurTime() + 0.23))
        else
            wep:SetNextPrimaryFire(math.max(wep:GetNextPrimaryFire(), CurTime() + 0.23))
        end
        if CurTime() >= (wep.D6_NextDrySound or 0) then
            ply:EmitSound("buttons/button10.wav", 62, 102)
            wep.D6_NextDrySound = CurTime() + 0.23
        end
        return false, reason
    end

    function D6_Wep.DeployPoint(ply, wanted, radius)
        local extents = Vector(radius, radius, radius)
        local tr = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start = ply:GetShootPos(), endpos = wanted, filter = ply,
            mins = -extents, maxs = extents, mask = MASK_SOLID})
        if tr.StartSolid then return end
        if tr.Hit then return tr.HitPos + tr.HitNormal*2 end
        return wanted
    end

    function D6_Wep.FindBlink(ply, direction, range)
        local origin = ply:GetPos()
        local mins, maxs = ply:GetHull()
        local tr = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start = origin, endpos = origin + direction*range,
            mins = mins, maxs = maxs, filter = ply, mask = MASK_PLAYERSOLID})
        if tr.StartSolid then return end
        local dest = tr.Hit and tr.HitPos + tr.HitNormal*5 or tr.HitPos
        if dest:DistToSqr(origin) < 50^2 or (not GetGlobalBool("D6GeoLive",false) and not util.IsInWorld(dest)) then return end
        local clearance = util.TraceHull({ignoreworld=GetGlobalBool("D6GeoLive",false),start = dest, endpos = dest, mins = mins, maxs = maxs,
            filter = ply, mask = MASK_PLAYERSOLID})
        if not clearance.Hit then return dest end
    end

    function D6_Wep.ProjectileMotion(ent)
        local state=tracked[ent]
        if not state or not ent.D6_Impact then return end
        local body=not state.velocity and ent:GetPhysicsObject()
        local velocity=state.velocity or (IsValid(body) and body:GetVelocity())
        if velocity then return state.last,velocity,state.extents.x end
    end

    -- One segment arbitrates map collision, portals and support devices. A support
    -- never wins through a wall or an earlier portal; failed/empty devices are inert.
    -- collision is supplied only from the deferred VPhysics contact wrapper below.
    function D6_Wep.StepProjectile(ent, state, dt, collision, hops)
        if ent.D6_SupportImpactPending and not collision then return end
        local from = state.last
        if state.steer and not collision and not hops then state.velocity = state.steer(ent, from, state.velocity, dt) end
        local to = collision and collision.HitPos or (state.velocity and from + state.velocity*dt or ent:GetPos())
        local tr = D6_Wep.CombatTrace({
            start = from, endpos = to, mask = MASK_SHOT, mins = -state.extents, maxs = state.extents,
            filter = state.filter,
        })
        local supports = D6_Supports
        local supportHit = not tr.StartSolid and supports and supports.TraceProjectile
            and supports.TraceProjectile(ent, from, to, state.extents.x, tr.Fraction)
        local maxFraction = supportHit and math.min(tr.Fraction, supportHit.fraction) or tr.Fraction
        local physical = not state.velocity and ent:GetPhysicsObject()
        local incoming = state.velocity or (collision and collision.OurOldVelocity)
            or (IsValid(physical) and physical:GetVelocity()) or ent:GetVelocity()
        local dest, velocity, fraction
        local function crossPortal(limit)
            if tr.StartSolid or (hops or 0) >= 4 then return end
            dest, velocity, fraction = D6_Gates.MoveShot(ent, from, to, state.extents.x, incoming, limit)
            if not dest then return end
            ent:SetNW2Int("D6_ShotTrailEpoch", ent:GetNW2Int("D6_ShotTrailEpoch",0)+1)
            ent:SetPos(dest)
            ent:SetAngles(velocity:Angle())
            state.last, state.velocity = dest, velocity
            local elapsed = IsValid(physical) and from:Distance(to)/math.max(incoming:Length(),1) or dt
            local remaining = elapsed * (1-fraction)
            local result = remaining > 0 and D6_Wep.StepProjectile(ent,state,remaining,nil,(hops or 0)+1)
            if IsValid(physical) and IsValid(ent) then
                physical:SetPos(state.last)
                physical:SetVelocity(state.velocity)
                state.velocity = nil
                physical:Wake()
            end
            return result ~= "move" and result or "portal"
        end
        local transit = crossPortal(maxFraction)
        if transit then return transit end
        if supportHit and supportHit.fraction < tr.Fraction then
            local action = supports.HandleProjectile(ent, supportHit, incoming)
            if action and action.kind == "consume" then
                -- Interception absorbs the round: do not also run its splash callback.
                ent.D6_Impact, ent.D6_PhysicsImpact = nil, nil
                ent:Remove()
                return "consume"
            elseif action and action.kind == "redirect" and action.velocity:LengthSqr() > 0 then
                -- Direction may change, but energy/damage/ownership are not duplicated.
                velocity = action.velocity:GetNormalized()*incoming:Length()
                dest = action.pos or supportHit.pos
                ent.D6_SupportReflected = true
                state.last, state.steer = dest, nil
                if state.velocity then state.velocity = velocity end
                ent:SetPos(dest)
                ent:SetAngles(velocity:Angle())
                if IsValid(physical) then physical:SetVelocity(velocity); physical:Wake() end
                return "redirect"
            end
            -- The device can become empty/ineligible between query and handling.
            -- In that case a portal farther along the original segment still wins.
            transit = crossPortal(tr.Fraction)
            if transit then return transit end
        end
        if tr.Hit then
            ent.D6_Impact(tr.Entity, tr.HitPos, tr.HitNormal)
            return "impact"
        elseif collision then
            -- Some native contacts do not appear in the swept mask. Preserve them.
            ent.D6_Impact(collision.HitEntity, collision.HitPos, collision.HitNormal)
            return "impact"
        end
        if state.velocity then
            ent:SetPos(to)
            if state.steer then ent:SetAngles(state.velocity:Angle()) end
        end
        state.last = to
        return "move"
    end

    hook.Add("Tick", "D6_ProjectileSweep", function()
        local dt = engine.TickInterval()
        for ent, state in pairs(tracked) do
            if not IsValid(ent) or not ent.D6_Impact then tracked[ent] = nil
            else D6_Wep.StepProjectile(ent, state, dt) end
        end
    end)

    -- ── Единый спавнер снаряда ───────────────────────────
    -- cfg:
    --   owner, pos, dir, speed              (обязательно)
    --   art                                (сетка DRMD)
    --   model, scale                       (своя модель при отсутствии art)
    --   color, renderAdd                    (визуал)
    --   dmgClass = "kinetic|energy|explosive|exotic"
    --   physRadius, mass, gravity, drag     (физика; gravity по умолчанию из класса)
    --   inherit                             (override фактора наследования)
    --   recoil                              (импульс отдачи на корабль)
    --   trails = { {col,sw,ew,life,mat}, {...} }
    --   life, onHit                         (→ D6_TrackProjectile)
    function D6_Wep.FireProjectile(cfg)
        local owner = cfg.owner
        local dc = D6_Wep.DmgClass(cfg.dmgClass)
        local direction = cfg.converge and D6_Wep.Converge(owner, cfg.pos, cfg.dir) or cfg.dir
        local velocity = direction * cfg.speed + D6_Wep.ShipVel(owner) * ((cfg.inherit or 1) * D6_Wep.Inherit())

        local radius = math.Clamp(cfg.physRadius or 3, 1, 16)
        local p = ents.Create("d6_projectile")
        if not IsValid(p) then return end
        p.D6_SourceSupport = cfg.sourceSupport
        p.D6_SupportShot = IsValid(cfg.sourceSupport) or cfg.support == true
        local gun=cfg.weapon
        if not IsValid(gun) and not p.D6_SupportShot and IsValid(owner) and owner:IsPlayer() then gun=owner:GetActiveWeapon() end
        -- Balance must see an explicit neutral identity: nil falls back to the
        -- owner's active SWEP and would change support damage when guns switch.
        if p.D6_SupportShot then p.D6_WeaponClass="d6_support"
        elseif IsValid(gun) then p.D6_WeaponClass=gun:GetClass() end
        if D6_Supports and D6_Supports.TagProjectile then D6_Supports.TagProjectile(p,owner) end
        if not cfg.swept then p.D6_PhysRadius = radius end
        p.D6_DamageClass = cfg.dmgClass
        local projectileArt = cfg.art or cfg.dmgClass or "kinetic"
        local presentation = shotPresentation(owner, projectileArt, p.D6_SupportShot, cfg.fxTag)
        local customModel = not cfg.art and cfg.model and util.IsValidModel(cfg.model)
        p.D6_Model = customModel and cfg.model or D6_Arsenal.NativeModel(shotMesh[projectileArt] or projectileArt)
        p:SetPos(cfg.pos)
        p:SetAngles(direction:Angle())
        p:SetOwner(owner)
        p:Spawn()
        p:SetCollisionGroup(COLLISION_GROUP_PROJECTILE)
        if customModel and cfg.scale then p:SetModelScale(cfg.scale,0) end
        if cfg.color then p:SetColor(cfg.color) end
        if cfg.projectileTint then p:SetNW2Bool("D6_ProjectileTint",true) end
        p:SetRenderMode(cfg.renderAdd ~= false and RENDERMODE_TRANSADD or RENDERMODE_NORMAL)

        -- Recognized DRMD shots draw a bounded client history from the swept
        -- body. Keep SpriteTrail only for external models without that renderer.
        if cfg.trails and (customModel or not shotFamily[shotMesh[projectileArt] or projectileArt]) then
            for i, t in ipairs(cfg.trails) do
                local sw = t.sw or 12
                util.SpriteTrail(p, i - 1, t.col or dc.tracer, false,
                    sw, t.ew or 0, t.life or 0.2, 1 / (sw + 1) * 0.5,
                    t.mat or "trails/laser.vmt")
            end
        end

        if not cfg.swept then
            local ph = p:GetPhysicsObject()
            if not IsValid(ph) then p:Remove(); return end
            local grav = cfg.gravity
            if grav == nil then grav = dc.gravity end
            ph:EnableGravity(grav == true)
            ph:EnableDrag(cfg.drag == true)
            ph:SetMass(cfg.mass or 1)
            ph:SetVelocity(velocity)
            ph:Wake()
        end

        local weapon = cfg.weapon
        if not customModel then D6_Wep.TagProjectile(p, projectileArt, cfg.artScale, presentation) end
        if cfg.muzzleFX then D6_Wep.MuzzleFX(cfg.pos, direction, presentation) end
        if IsValid(weapon) then D6_Wep.MarkShot(weapon, cfg.pos, cfg.recoil and cfg.recoil / 80 or 0.8) end
        if cfg.recoil then D6_Wep.ApplyRecoil(owner, direction, cfg.recoil) end

        D6_TrackProjectile(p, owner, function(projectile, hitEnt, hitPos, normal)
            if hitEnt ~= nil then D6_Wep.ImpactFX(hitPos, normal, presentation) end
            if IsValid(projectile) then projectile.D6_ContactPoint = hitPos end
            if cfg.onHit then cfg.onHit(projectile, hitEnt, hitPos, normal) end
        end, cfg.life or 5, cfg.swept)

        local extents = Vector(radius, radius, radius)
        local state = {
            last = cfg.pos, extents = extents, velocity = cfg.swept and velocity or nil, steer = cfg.swept and cfg.steer,
            filter = function(ent) return ent ~= owner and ent ~= p and not ent.D6_IsProjectile end,
        }
        tracked[p] = state
        if p.D6_PhysicsImpact then
            local nativeImpact = p.D6_PhysicsImpact
            p.D6_PhysicsImpact = function(projectile, data)
                if not projectile.D6_Impact or projectile.D6_SupportImpactPending then return end
                if data.HitEntity == owner or (IsValid(data.HitEntity) and data.HitEntity.D6_IsProjectile) then return end
                local supports = D6_Supports
                local supportHit = supports and supports.TraceProjectile
                    and supports.TraceProjectile(projectile, state.last, data.HitPos, radius, 1)
                if not supportHit then nativeImpact(projectile, data); return end
                -- PhysicsCollide must not remove/move bodies. Defer the arbitration,
                -- retaining the pre-impact velocity instead of a native bounce.
                projectile.D6_SupportImpactPending = true
                local collision = {HitEntity=IsValid(data.HitEntity) and data.HitEntity or game.GetWorld(), HitPos=data.HitPos,
                    HitNormal=data.HitNormal, OurOldVelocity=data.OurOldVelocity}
                timer.Simple(0, function()
                    if not IsValid(projectile) or not projectile.D6_Impact then return end
                    projectile.D6_SupportImpactPending = nil
                    D6_Wep.StepProjectile(projectile, state, 0, collision)
                end)
            end
        end
        if IsValid(weapon) then
            local tr = D6_Wep.CombatTrace({start = owner:GetShootPos(), endpos = cfg.pos, mask = MASK_SHOT,
                mins = -extents, maxs = extents, filter = state.filter})
            if tr.Hit and p.D6_Impact then p.D6_Impact(tr.Entity, tr.HitPos, tr.HitNormal) end
        end
        return p
    end

    -- ── Хелперы урона для onHit-колбэков ─────────────────
    function D6_Wep.DirectDamage(attacker, inflictor, target, dmg, dmgType, force, point)
        if not IsValid(target) then return end
        local di = DamageInfo()
        di:SetAttacker(IsValid(attacker) and attacker or game.GetWorld())
        di:SetInflictor(IsValid(inflictor) and inflictor or game.GetWorld())
        di:SetDamage(D6_Balance.Damage(attacker,inflictor,target,dmg))
        di:SetDamageType(dmgType)
        di:SetDamageForce(force or Vector(0, 0, 0))
        if target:GetClass() == "d6_geomod" then
            if target:GetGeoFinish()==10 or target:GetGeoFinish()==12 then
                target:Use(attacker)
                return
            end
            -- Blast weapons make one cut in SplashDamage, even on a seam.
            if di:IsExplosionDamage() then return end
            point = point or (IsValid(inflictor) and inflictor.D6_ContactPoint)
            if not point then return end
            di:SetDamagePosition(point)
        end
        target:TakeDamageInfo(di)
    end

    -- Радиальный урон: base в эпицентре + splash по спаду к радиусу.
    function D6_Wep.SplashDamage(attacker, inflictor, center, baseDmg, splashDmg, radius, dmgType, forceScale, ignore)
        hook.Run("D6_GeoBlast", center, baseDmg+splashDmg, radius)
        for _, e in ipairs(ents.FindInSphere(center, radius)) do
            if IsValid(e) and e ~= ignore and (e:IsNPC() or e:IsPlayer() or e:IsNextBot()
            or e.D6_EpisodeTarget or e:GetClass() == "func_breakable" or e:GetClass() == "func_breakable_surf"
            or (e:GetClass() == "prop_physics" and e:GetModel() == "models/props_c17/oildrum001_explosive.mdl")) then
                local toward = e:WorldSpaceCenter() - center
                local tr = util.TraceLine({ignoreworld=GetGlobalBool("D6GeoLive",false),start = center + toward:GetNormalized()*2, endpos = e:WorldSpaceCenter(),
                    filter = inflictor, mask = MASK_SHOT})
                if not tr.Hit or tr.Entity == e then
                    local dmg = baseDmg + splashDmg * math.max(0, 1 - toward:Length()/radius)
                    D6_Wep.DirectDamage(attacker, inflictor, e, dmg, dmgType, toward:GetNormalized()*(forceScale or 4000))
                end
            end
        end
    end
end

-- ═══════════════════════════════════════════════════════════
-- ОБЩИЕ ХЕЛПЕРЫ SWEP (раньше копировались в каждый файл)
-- ═══════════════════════════════════════════════════════════
-- Вторичка всех основных пушек = пуск ракет (делегирование).
-- (Пустые world-model стабы оставлены инлайн в каждом SWEP —
--  их вызов идёт на загрузке файла, до подключения этой либы.)
function D6_Wep.DelegateSecondary(owner)
    if not IsValid(owner) then return end
    local rkt = owner:GetWeapon("weapon_d6_rockets")
    if IsValid(rkt) and CurTime() >= rkt:GetNextPrimaryFire() then rkt:PrimaryAttack() end
end

if CLIENT then
    -- Единый энергобар над прицелом (раньше 5 копий DrawHUD).
    function D6_Wep.DrawEnergyHUD(ply, label, labelCol)
        if IsValid(ply) and ply:GetNWBool("D6On") then return end
        if not (IsValid(ply) and ply == LocalPlayer()) then return end
        local energy = ply:GetNWFloat("D6_WepEnergy", 100)
        local sw, sh = ScrW(), ScrH()
        local bw, bh = 140, 6
        local bx, by = sw / 2 - bw / 2, sh - 72
        surface.SetDrawColor(30, 30, 30, 180); surface.DrawRect(bx - 1, by - 1, bw + 2, bh + 2)
        local col = energy > 30 and Color(0, 180, 255) or Color(255, 60, 60)
        surface.SetDrawColor(col.r, col.g, col.b, 200)
        surface.DrawRect(bx, by, bw * (energy / 100), bh)
        draw.SimpleText(label .. "  ⚡ " .. math.floor(energy), "DermaDefault",
            sw / 2, sh - 90, labelCol or Color(180, 220, 255),
            TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    end

    -- Ammo pip bar for Category B weapons (limited-ammo missiles).
    -- Shows individual missile pips so remaining count reads at a glance.
    function D6_Wep.DrawAmmoHUD(ply, label, ammoType, maxAmmo, col)
        if IsValid(ply) and ply:GetNWBool("D6On") then return end
        if not (IsValid(ply) and ply == LocalPlayer()) then return end
        local count = ply:GetAmmoCount(ammoType)
        local sw, sh = ScrW(), ScrH()
        local bw, bh = 140, 8
        local bx    = sw / 2 - bw / 2
        local by    = sh - 74
        local pip   = math.max(4, math.floor((bw - (maxAmmo - 1) * 3) / maxAmmo))
        for i = 1, maxAmmo do
            local x = bx + (i - 1) * (pip + 3)
            surface.SetDrawColor(30, 30, 30, 180)
            surface.DrawRect(x - 1, by - 1, pip + 2, bh + 2)
            if i <= count then
                surface.SetDrawColor(col.r, col.g, col.b, 220)
            else
                surface.SetDrawColor(50, 50, 50, 120)
            end
            surface.DrawRect(x, by, pip, bh)
        end
        local labelCol = count > 0 and col or Color(255, 60, 60)
        draw.SimpleText(label .. "   " .. count .. " / " .. maxAmmo, "DermaDefault",
            sw / 2, sh - 90, labelCol, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    end

    -- Energy bar + cooldown/ready indicator for high-cooldown weapons
    -- (BFG, ultimates, deployables). cooldown = total seconds for the bar fill.
    function D6_Wep.DrawReadyHUD(ply, wep, label, col, cooldown)
        if IsValid(ply) and ply:GetNWBool("D6On") then return end
        if not (IsValid(ply) and ply == LocalPlayer()) then return end
        D6_Wep.DrawEnergyHUD(ply, label, col)
        if not IsValid(wep) then return end
        local sw, sh = ScrW(), ScrH()
        local rem = wep:GetNextPrimaryFire() - CurTime()
        if rem > 0 and cooldown and cooldown > 0 then
            local frac   = 1 - math.Clamp(rem / cooldown, 0, 1)
            local bw, bh = 140, 4
            local bx, by = sw / 2 - bw / 2, sh - 80
            surface.SetDrawColor(20, 20, 20, 180); surface.DrawRect(bx - 1, by - 1, bw + 2, bh + 2)
            surface.SetDrawColor(col.r, col.g, col.b, 210); surface.DrawRect(bx, by, bw * frac, bh)
        else
            draw.SimpleText("● ГОТОВ", "DermaDefault", sw / 2, sh - 80,
                col, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        end
    end
end

print("[D6] d6_weapon_core.lua OK")
