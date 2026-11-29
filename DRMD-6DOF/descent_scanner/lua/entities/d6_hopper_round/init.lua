AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

local parentArt, shardArt = "shot_cluster", "shot_shard"
local parentBounds = Vector(6, 6, 6)
local shardBounds = Vector(2, 2, 2)
local parentColor, shardColor = Color(255, 122, 65), Color(255, 188, 86)
local parentLife, shardLife = 6, 1.5
local parentDamage, shardDamage = 24, 9
local shardCount, shardSpeed = 16, 780
local maxVolleys, maxOwnerVolleys = 8, 4
local ownerVolleys, activeVolleys = {}, 0

local function trace(round, event, detail)
    local enabled = GetConVar("d6_hopper_trace")
    if enabled and enabled:GetBool() then
        print(("[D6 Hopper] %s round=%d %s"):format(event, round:EntIndex(), detail))
    end
end

-- Keep a slot until the large round and all its shards are gone.
local function trackMember(ent, volley)
    volley.members = volley.members + 1
    ent:CallOnRemove("D6_HopperVolley", function()
        volley.members = volley.members - 1
        if volley.members ~= 0 then return end
        activeVolleys = activeVolleys - 1
        local remaining = ownerVolleys[volley.owner] - 1
        ownerVolleys[volley.owner] = remaining > 0 and remaining or nil
    end)
end

local function reserveVolley(round, owner)
    local count = ownerVolleys[owner] or 0
    if activeVolleys >= maxVolleys or count >= maxOwnerVolleys then return end
    activeVolleys = activeVolleys + 1
    ownerVolleys[owner] = count + 1
    local volley = { owner = owner, members = 0, hit = {} }
    trackMember(round, volley)
    return volley
end

local function activePilot(target)
    return IsValid(target) and target:IsPlayer() and target:Alive()
        and target:GetNWBool("D6On", false) and not target:InVehicle()
end

local function clearAt(pos, bounds, filter)
    if not util.IsInWorld(pos) then return false end
    local clearance = util.TraceHull({
        start = pos, endpos = pos, mins = -bounds, maxs = bounds,
        mask = MASK_SHOT, filter = filter,
    })
    return not clearance.Hit and not clearance.StartSolid and not clearance.AllSolid
end

local function shardOrigin(round, impact, normal, filter)
    local from = round:GetPos()
    local wanted = impact + normal * 2
    local path = D6_Wep.CombatTrace({
        start = from, endpos = wanted, mins = -shardBounds, maxs = shardBounds,
        mask = MASK_SHOT, filter = filter,
    })
    if path.Hit and not path.StartSolid then
        -- Back up on the incoming side if a corner blocks the small offset.
        local delta = path.HitPos - from
        wanted = from + delta:GetNormalized() * math.max(0, delta:Length() - 0.25)
    end
    if not path.StartSolid and clearAt(wanted, shardBounds, filter) then return wanted end
    if clearAt(from, shardBounds, filter) then return from end
end

local function burst(round, volley, impact, normal, filter)
    local origin = shardOrigin(round, impact, normal, filter)
    if not origin then
        trace(round, "round_burst_skipped", "reason=blocked_origin")
        return
    end

    local owner = volley.owner
    local shards = {}
    for index = 0, shardCount - 1 do
        -- This encounter uses the standard Source gravity axis.
        local angle = index * 2 * math.pi / shardCount
        local direction = Vector(math.cos(angle), math.sin(angle), 0)
        local shard = D6_Wep.FireProjectile({
            owner = owner, pos = origin, dir = direction, speed = shardSpeed, inherit = 0,
            swept = true, physRadius = shardBounds.x, life = shardLife,
            dmgClass = "energy", art = shardArt, color = shardColor,
            onHit = function(projectile, target)
                if not IsValid(owner) or not activePilot(target) or volley.hit[target] then return end
                -- Nearby hulls may touch several rays before the pattern separates.
                volley.hit[target] = true
                D6_Wep.DirectDamage(owner, projectile, target, shardDamage, D6_Wep.DmgClass("energy").dmgType, direction * 700)
            end,
        })
        if not IsValid(shard) then
            for _, spawned in ipairs(shards) do spawned:Remove() end
            trace(round, "round_burst_skipped", "reason=entity_limit")
            return
        end
        shards[#shards + 1] = shard
        trackMember(shard, volley)
    end

    local effect = EffectData()
    effect:SetOrigin(origin)
    effect:SetNormal(normal)
    util.Effect("cball_explode", effect)
    trace(round, "round_burst", ("count=%d origin=%s"):format(#shards, tostring(origin)))
end

function ENT:Initialize()
    local model = D6_Arsenal and D6_Arsenal.NativeModel(parentArt)
    if not model or not file.Exists(model, "GAME") then model = "models/hunter/misc/sphere025x025.mdl" end
    self:SetModel(model)
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_NONE)
    self:SetCollisionGroup(COLLISION_GROUP_PROJECTILE)
    self:SetRenderMode(RENDERMODE_TRANSADD)
    self:SetColor(parentColor)
    self:DrawShadow(false)
    self.D6_DamageClass = "explosive"
    self.D6_HopperLaunchBy = CurTime() + 1
end

function ENT:Launch(velocity)
    if self.D6_HopperFlight then return false end
    local owner = self:GetOwner()
    local speedSquared = isvector(velocity) and velocity:LengthSqr()
    if not IsValid(owner) or not D6_Wep or not D6_TrackProjectile
        or not (speedSquared and speedSquared > 0 and speedSquared <= 5000 ^ 2) then
        self:Remove()
        return false
    end

    local function filter(ent)
        return ent ~= self and ent ~= owner and not ent.D6_IsProjectile
    end

    local origin = self:GetPos()
    if not clearAt(origin, parentBounds, filter) then
        self:Remove()
        return false
    end
    local volley = reserveVolley(self, owner)
    if not volley then
        trace(self, "round_spawn_skipped", "reason=volley_limit")
        self:Remove()
        return false
    end

    self.D6_HopperFlight = {
        last = origin, velocity = Vector(velocity.x, velocity.y, velocity.z), extents = parentBounds, filter = filter,
    }
    self:SetAngles(velocity:Angle())
    D6_Wep.TagProjectile(self, parentArt, 1.65)
    if D6_Supports and D6_Supports.TagProjectile then D6_Supports.TagProjectile(self, owner) end

    D6_TrackProjectile(self, owner, function(round, target, impact, normal)
        if target == nil or not IsValid(owner) then return end
        if IsValid(target) and (target:IsPlayer() or target:IsNPC() or target:IsNextBot()) then
            if activePilot(target) then
                local incoming = round.D6_HopperFlight.velocity:GetNormalized()
                D6_Wep.DirectDamage(owner, round, target, parentDamage, D6_Wep.DmgClass("explosive").dmgType, incoming * 1200)
            end
            return
        end
        burst(round, volley, impact, normal, filter)
    end, parentLife, true)

    self:NextThink(CurTime())
    trace(self, "round_spawn", ("owner=%d origin=%s velocity=%s"):format(owner:EntIndex(), tostring(origin), tostring(velocity)))
    return true
end

function ENT:Think()
    if self.D6_HopperFlight then
        if self.D6_Impact then D6_Wep.StepProjectile(self, self.D6_HopperFlight, engine.TickInterval()) end
        if not IsValid(self) or not self.D6_Impact then return end
        self:NextThink(CurTime())
    elseif CurTime() >= self.D6_HopperLaunchBy then
        self:Remove()
        return
    else
        self:NextThink(self.D6_HopperLaunchBy)
    end
    return true
end
