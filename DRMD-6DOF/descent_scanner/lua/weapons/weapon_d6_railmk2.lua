-- ═══════════════════════════════════════════════════════════
-- weapon_d6_railmk2.lua — РЕЛЬСА МК2 (заряжаемая проникающая рельса)
--
--   Быстрый щелчок (<0.15 с): 18 энергии, одиночный цель, масса→урон.
--   Удержание ≥0.60 с: 35 энергии, проникает через 3 цели (урон ÷ 2).
--   ПКМ: точная гравитационная тяга — притягивает один проп.
--   Занимает слот 4/1 вместо старого gravyrailgun (в списке игрока).
--   Старый файл остаётся — NPC-спавнеры "grav" используют его.
-- ═══════════════════════════════════════════════════════════
AddCSLuaFile()

SWEP.PrintName      = "РЕЛЬСА МК2"
SWEP.Author         = "Half-Life: Abaddon"
SWEP.Category       = "Half-Life: Abaddon / Оружие"
SWEP.ScriptedEntityType = "d6_weapon"
SWEP.Slot           = 4
SWEP.SlotPos        = 1
SWEP.Spawnable      = true
SWEP.AdminSpawnable = true
SWEP.Base           = "weapon_base"
SWEP.HoldType       = "physgun"
SWEP.ViewModel      = "models/weapons/v_physics.mdl"
SWEP.WorldModel     = "models/weapons/w_physics.mdl"
SWEP.UseHands       = false
SWEP.DrawAmmo       = false
SWEP.DrawCrosshair  = false
SWEP.Primary.ClipSize      = -1
SWEP.Primary.DefaultClip   = -1
SWEP.Primary.Automatic     = false
SWEP.Primary.Ammo          = "none"
SWEP.Secondary.ClipSize    = -1
SWEP.Secondary.DefaultClip = -1
SWEP.Secondary.Automatic   = false
SWEP.Secondary.Ammo        = "none"

if SERVER and not _D6_RAILMK2_NET then
    util.AddNetworkString("D6_RailFire2")
    _D6_RAILMK2_NET = true
end

local ENERGY_QUICK  = 18
local ENERGY_CHARGE = 35
local ENERGY_LURE   = 12
local QUICK_THRESH  = 0.15
local CHARGE_TIME   = 0.60
local RAIL_RANGE    = 8000
local LURE_RANGE    = 1800
local LURE_SPEED    = 1400
local LURE_MAX_MASS = 400
local LURE_COOLDOWN = 1.2
local MUZZLE        = { fwd = 15, rgt = 0, up = -5 }

-- ── Живая настройка через D6_GravCfg (Q-меню) ───────────
-- Без D6_GravCfg — ранний выход, локалы сохраняют дефолты.
local function RefreshGravCfg()
    if not D6_GravCfg then return end
    local c = "weapon_d6_railmk2"
    ENERGY_QUICK  = D6_GravCfg.Get(c, "ENERGY_QUICK",  ENERGY_QUICK)
    ENERGY_CHARGE = D6_GravCfg.Get(c, "ENERGY_CHARGE", ENERGY_CHARGE)
    ENERGY_LURE   = D6_GravCfg.Get(c, "ENERGY_LURE",   ENERGY_LURE)
    CHARGE_TIME   = D6_GravCfg.Get(c, "CHARGE_TIME",   CHARGE_TIME)
    RAIL_RANGE    = D6_GravCfg.Get(c, "RAIL_RANGE",    RAIL_RANGE)
    LURE_RANGE    = D6_GravCfg.Get(c, "LURE_RANGE",    LURE_RANGE)
    LURE_SPEED    = D6_GravCfg.Get(c, "LURE_SPEED",    LURE_SPEED)
    LURE_MAX_MASS = D6_GravCfg.Get(c, "LURE_MAX_MASS", LURE_MAX_MASS)
    LURE_COOLDOWN = D6_GravCfg.Get(c, "LURE_COOLDOWN", LURE_COOLDOWN)
end

local function SetRecovery(weapon, delay)
    local feed = D6_WeaponFeed and D6_WeaponFeed.Status(weapon)
    weapon:SetNextPrimaryFire(math.max(CurTime() + delay, feed and feed.reloadAt or 0))
end

function SWEP:Initialize()
    RefreshGravCfg()
    self:SetWeaponHoldType(self.HoldType)
    self._ChargeStart = nil
    self._ChargeFired = false
end

function SWEP:Deploy()
    local charging = self._ChargeStart ~= nil
    self._ChargeStart = nil
    self._ChargeFired = false
    if SERVER then
        self:SetNWFloat("D6_RailCharge", 0)
        if charging then SetRecovery(self, 0.23) end
    end
    return true
end

function SWEP:Holster()
    local charging = self._ChargeStart ~= nil
    self._ChargeStart = nil
    self._ChargeFired = false
    if SERVER then
        self:SetNWFloat("D6_RailCharge", 0)
        if charging then SetRecovery(self, 0.23) end
    end
    return true
end

function SWEP:PrimaryAttack()
    if not SERVER then return end
    if CurTime() < self:GetNextPrimaryFire() then return end
    if self._ChargeStart then return end
    local owner = self:GetOwner()
    if not IsValid(owner) then return end
    RefreshGravCfg()
    self._ChargeStart = CurTime()
    self._ChargeFired = false
    self:SetNextPrimaryFire(CurTime() + 10)
    owner:EmitSound("ambient/energy/newspark01.wav", 70, 100)
end

-- Charge build and release detection.
function SWEP:Think()
    if not SERVER then return end
    if not self._ChargeStart then return end
    local owner = self:GetOwner()
    if not IsValid(owner) then
        self._ChargeStart, self._ChargeFired = nil, false
        self:SetNWFloat("D6_RailCharge", 0)
        SetRecovery(self, 0.23)
        return
    end
    RefreshGravCfg()

    local ct   = CurTime()
    local held = ct - self._ChargeStart
    local frac = math.min(1, held / CHARGE_TIME)
    self:SetNWFloat("D6_RailCharge", frac)

    -- Auto-fire on full charge
    if held >= CHARGE_TIME and not self._ChargeFired then
        self._ChargeFired = true
        self._ChargeStart = nil
        self:SetNWFloat("D6_RailCharge", 0)
        self._ChargeFired = self:_DoChargedShot(owner) == true
        return
    end

    -- Fire on release (before full charge)
    if not owner:KeyDown(IN_ATTACK) then
        self._ChargeStart = nil
        self:SetNWFloat("D6_RailCharge", 0)
        if not self._ChargeFired then
            self:_DoQuickShot(owner)
        end
        self._ChargeFired = false
    end
end

-- Only an owner's armed resonator can consume a rail. Map cover and earlier
-- entities retain priority; a denied trigger leaves the ordinary trace intact.
local function RailTrace(owner, from, dir, range, filter)
    local function intercept(start, ending, limit)
        local supports = D6_Supports
        if not supports or not supports.TraceRail or not supports.HitRail then return end
        local hit = supports.TraceRail(owner, start, ending, limit)
        if hit and hit.fraction < limit and supports.HitRail(owner, hit) then
            return {Hit=true, HitPos=hit.pos, HitNormal=-(ending-start):GetNormalized(),
                Fraction=hit.fraction, D6_Support=true}
        end
    end
    return D6_Gates.TraceBeam(from,dir,range,filter,intercept)
end

local function sendRail(segments, charged, damage)
    for _, segment in ipairs(segments) do
        net.Start("D6_RailFire2")
        net.WriteVector(segment[1])
        net.WriteVector(segment[2])
        net.WriteBool(charged)
        net.WriteFloat(damage)
        net.Broadcast()
    end
end

local function PenetratingTrace(src, dir, range, owner, maxHits)
    local results, segments = {}, {}
    local filter = {owner}
    for index = 1, maxHits do
        local tr, outgoing, path, remaining = RailTrace(owner,src,dir,range,filter)
        for i, piece in ipairs(path) do
            if index > 1 and i == 1 then
                -- This is the continuation immediately behind the pierced target.
                segments[#segments][2] = piece[2]
            else
                segments[#segments+1] = piece
            end
        end
        results[#results+1] = {hitPos=tr.HitPos,entity=tr.Entity,normal=tr.HitNormal,dir=outgoing}
        if not tr.Hit or not IsValid(tr.Entity) or tr.Entity:GetClass()=="worldspawn" or remaining<=8 then break end
        filter[#filter+1] = tr.Entity
        src, dir, range = tr.HitPos+outgoing*8, outgoing, remaining-8
    end
    return results, segments
end

function SWEP:_DoQuickShot(owner)
    if not D6_Wep.TrySpend(self, owner, ENERGY_QUICK) then
        -- Release the temporary ten-second charging lock on failed payment.
        SetRecovery(self, 0.23)
        return false
    end

    local sa  = D6_Wep.ShootAng(owner)
    local dir = sa:Forward()
    local src = D6_Wep.MuzzleFor(owner, self:GetClass(), 1, MUZZLE)

    local tr, outgoing, segments = RailTrace(owner, src, dir, RAIL_RANGE, owner)
    local hitPos = tr.HitPos

    if IsValid(tr.Entity) then
        local ph = tr.Entity:GetPhysicsObject()
        local mass = (IsValid(ph) and ph:GetMass()) or 150
        local dmg = math.Clamp(mass * 0.5, 50, 120)
        if tr.Entity:IsNPC() or tr.Entity:IsPlayer() then
            D6_Wep.DirectDamage(owner, owner, tr.Entity, dmg, DMG_BULLET, outgoing * 8000)
        elseif IsValid(ph) then
            ph:ApplyForceCenter(outgoing * mass * 600)
        end
        local ef = EffectData(); ef:SetOrigin(hitPos); ef:SetNormal(tr.HitNormal or -dir); ef:SetMagnitude(2)
        util.Effect("ManhackSparks", ef)
    end

    D6_Wep.ApplyRecoil(owner, dir, 90)

    D6_Wep.MarkShot(self, src, 1.3)
    sendRail(segments,false,0)

    owner:EmitSound("weapons/physcannon/superphys_launch1.wav", 80, 115)
    SetRecovery(self, 0.5)
    return true
end

function SWEP:_DoChargedShot(owner)
    if not D6_Wep.TrySpend(self, owner, ENERGY_CHARGE) then
        SetRecovery(self, 0.23)
        return false
    end

    local sa   = D6_Wep.ShootAng(owner)
    local dir  = sa:Forward()
    local src  = D6_Wep.MuzzleFor(owner, self:GetClass(), 1, MUZZLE)
    local hits, segments = PenetratingTrace(src, dir, RAIL_RANGE, owner, 3)
    local baseDmg = math.random(100, 250)

    for i, hit in ipairs(hits) do
        local dmgMult = 0.5 ^ (i - 1)
        local hitDmg  = baseDmg * dmgMult
        if IsValid(hit.entity) and (hit.entity:IsNPC() or hit.entity:IsPlayer()) then
            D6_Wep.DirectDamage(owner, owner, hit.entity, hitDmg, DMG_BULLET,
                hit.dir * 8000 * dmgMult)
            local ef = EffectData()
            ef:SetOrigin(hit.hitPos); ef:SetNormal(hit.normal or -dir); ef:SetMagnitude(3)
            util.Effect("ManhackSparks", ef)
        elseif IsValid(hit.entity) then
            local ph = hit.entity:GetPhysicsObject()
            if IsValid(ph) then ph:ApplyForceCenter(hit.dir * ph:GetMass() * 800 * dmgMult) end
        end
    end

    D6_Wep.ApplyRecoil(owner, dir, 150)

    D6_Wep.MarkShot(self, src, 1.3)
    sendRail(segments,true,baseDmg)

    owner:EmitSound("ambient/energy/zap9.wav", 85, 78)
    SetRecovery(self, 1.5)
    return true
end

-- ─── RMB: precision gravity lure ─────────────────────────
function SWEP:SecondaryAttack()
    if not SERVER then return end
    local ct = CurTime()
    if ct < (self._NextLure or 0) then return end
    local owner = self:GetOwner()
    if not IsValid(owner) then return end
    RefreshGravCfg()

    local sa       = D6_Wep.ShootAng(owner)
    local fwd      = sa:Forward()
    local muz      = owner:GetShootPos()
    local cosLimit = math.cos(math.rad(12))
    local bestEnt, bestMass = nil, 0

    for _, e in ipairs(ents.FindInSphere(muz, LURE_RANGE)) do
        if e:GetClass() == "prop_physics" then
            local ph = e:GetPhysicsObject()
            if IsValid(ph) then
                local mass = ph:GetMass()
                local toEnt = (e:GetPos() - muz):GetNormalized()
                if mass <= LURE_MAX_MASS and toEnt:Dot(fwd) >= cosLimit and mass > bestMass then
                    bestMass, bestEnt = mass, e
                end
            end
        end
    end

    if not IsValid(bestEnt) then
        self._NextLure = ct + 0.23
        self:SetNextSecondaryFire(self._NextLure)
        owner:EmitSound("common/wpn_denyselect.wav", 60, 110); return
    end

    if not D6_Wep.TrySpend(self, owner, ENERGY_LURE, "rail_lure") then return end
    self._NextLure = ct + LURE_COOLDOWN
    self:SetNextSecondaryFire(ct + LURE_COOLDOWN)

    local ph      = bestEnt:GetPhysicsObject()
    local toOwner = (owner:GetPos() - bestEnt:GetPos()):GetNormalized()
    ph:EnableGravity(false)
    ph:SetVelocity(toOwner * LURE_SPEED)
    ph:Wake()

    timer.Simple(2.5, function()
        if IsValid(bestEnt) then
            local p2 = bestEnt:GetPhysicsObject()
            if IsValid(p2) then p2:EnableGravity(true) end
        end
    end)

    owner:EmitSound("weapons/physcannon/physcannon_shoot.wav", 72, 130)
end

-- ─── Client: rail beam visual ─────────────────────────────
if CLIENT then
    local BEAM_MAT  = Material("cable/xbeam")
    local _railIdx  = 0

    net.Receive("D6_RailFire2", function()
        local src     = net.ReadVector()
        local dst     = net.ReadVector()
        local charged = net.ReadBool()
        local _dmg    = net.ReadFloat()

        local ef = EffectData()
        ef:SetOrigin(src); ef:SetNormal((dst - src):GetNormalized()); ef:SetMagnitude(charged and 3 or 2)
        util.Effect("ManhackSparks", ef)

        _railIdx = _railIdx + 1
        local key  = "D6_Rail2Beam_" .. _railIdx
        local life = CurTime() + (charged and 0.22 or 0.10)
        local bw   = charged and 10 or 4
        local col  = charged and Color(180, 255, 200) or Color(140, 255, 180)

        local fSrc = Vector(src.x, src.y, src.z)
        local fDst = Vector(dst.x, dst.y, dst.z)

        hook.Add("PostDrawTranslucentRenderables", key, function(d, s)
            if d or s then return end
            if CurTime() >= life then
                hook.Remove("PostDrawTranslucentRenderables", key); return
            end
            local frac = math.Clamp((life - CurTime()) / (charged and 0.22 or 0.10), 0, 1)
            render.SetMaterial(BEAM_MAT)
            render.DrawBeam(fSrc, fDst, bw, 0, 1, Color(col.r, col.g, col.b, frac * 255))
            if charged then
                render.DrawBeam(fSrc, fDst, bw * 2, 0, 1, Color(col.r, col.g, col.b, frac * 70))
            end
        end)
    end)
end

if CLIENT then
    function SWEP:DrawHUD()
        local ply = self:GetOwner()
        if not (IsValid(ply) and ply == LocalPlayer()) then return end
        D6_Wep.DrawEnergyHUD(ply, "РЕЛЬСА МК2", Color(140, 255, 180))

        local charge = self:GetNWFloat("D6_RailCharge", 0)
        if charge > 0 then
            local sw, sh = ScrW(), ScrH()
            local bw, bh = 140, 4
            local bx = sw / 2 - bw / 2
            local by = sh - 80
            surface.SetDrawColor(20, 40, 20, 180)
            surface.DrawRect(bx - 1, by - 1, bw + 2, bh + 2)
            local r = charge < 1 and 140 or 255
            local g = charge < 1 and 255 or 255
            surface.SetDrawColor(r, g, 180, 220)
            surface.DrawRect(bx, by, bw * charge, bh)
            if charge >= 1 then
                draw.SimpleText("▶ ОГОНЬ", "DermaDefault", sw / 2, by - 6,
                    Color(180, 255, 200), TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM)
            end
        end
    end
end

function SWEP:DrawWorldModel()
    if D6_Art then D6_Art.DrawWorldWeapon(self) else self:DrawModel() end
end
function SWEP:DrawWorldModelTranslucent() end

print("[D6] weapon_d6_railmk2.lua loaded")
