AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")
include("shared.lua")

local function snap(v) return math.floor(v/16+0.5)*16 end
local function grid(p) return Vector(snap(p.x), snap(p.y), snap(p.z)) end

function ENT:KeyValue(key, value)
    if key == "dimensions" then self.GeoDimensions = Vector(value)
    elseif key == "finish" then self.GeoMaterial = tonumber(value) end
end

function ENT:Initialize()
    local size = self.GeoDimensions
    if not size or math.min(size.x, size.y, size.z) <= 0 or math.max(size.x, size.y, size.z) > 4096 then
        self:Remove()
        return
    end
    -- base_anim needs a studio model for PVS. Its mesh is replaced in ENT:Draw.
    self:SetModel("models/drmd/shot_kinetic.mdl")
    self:DrawShadow(false)
    self:SetGeoSize(size)
    self:SetGeoFinish(math.Clamp(self.GeoMaterial or 0, 0, 3))
    self:PhysicsInitBox(size * -0.5, size * 0.5)
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_BBOX)
    self:SetCollisionBounds(size * -0.5, size * 0.5)
    local body = self:GetPhysicsObject()
    if IsValid(body) then body:EnableMotion(false) end
end

-- Same three horizontal bands as abaddon_geomod_cut.h. Only touched volumes
-- are replaced. All output boxes are disjoint, including at floor seams.
local function carve(ent, p, radius, plan)
    local h = ent:GetGeoSize()*0.5
    local a, b = ent:GetPos()-h, ent:GetPos()+h
    local mid = radius < 48 and radius or snap(radius*0.625)
    local edges = {p.z-radius, p.z-mid, p.z+mid, p.z+radius}
    local changed = false
    local function add(x0, y0, z0, x1, y1, z1)
        if x1 <= x0 or y1 <= y0 or z1 <= z0 then return end
        plan[#plan+1] = {pos=Vector((x0+x1)/2, (y0+y1)/2, (z0+z1)/2),
            size=Vector(x1-x0,y1-y0,z1-z0), finish=ent:GetGeoFinish(), group=ent.GeoGroup}
    end
    for i = 1, 3 do
        local w = i == 2 and radius or mid
        local x0, x1 = math.max(a.x,p.x-w), math.min(b.x,p.x+w)
        local y0, y1 = math.max(a.y,p.y-w), math.min(b.y,p.y+w)
        local z0, z1 = math.max(a.z,edges[i]), math.min(b.z,edges[i+1])
        if x0 < x1 and y0 < y1 and z0 < z1 then
            changed = true
            add(a.x,a.y,a.z,b.x,b.y,z0)
            add(a.x,a.y,z0,x0,b.y,z1)
            add(x1,a.y,z0,b.x,b.y,z1)
            add(x0,a.y,z0,x1,y0,z1)
            add(x0,y1,z0,x1,b.y,z1)
            a.z = z1
        end
    end
    if changed then add(a.x,a.y,a.z,b.x,b.y,b.z) end
    return changed
end

local function spawn(piece)
    local e = ents.Create("d6_geomod")
    if not IsValid(e) then return end
    e:SetPos(piece.pos)
    e.GeoDimensions, e.GeoMaterial, e.GeoGroup = piece.size, piece.finish, piece.group
    e:Spawn()
    if not IsValid(e) or e:IsMarkedForDeletion() then return end
    return e
end

local function excavate(point, radius)
    local retire, plan = {}, {}
    local total = 0
    for _, e in ipairs(ents.FindByClass("d6_geomod")) do
        if not e:IsMarkedForDeletion() then
            total = total+1
            if carve(e, point, radius, plan) then retire[#retire+1] = e end
        end
    end
    if #retire == 0 or total-#retire+#plan > 768 or ents.GetEdictCount()+#plan >= 7800 then return end
    local created = {}
    for _, piece in ipairs(plan) do
        local e = spawn(piece)
        if not e then
            for _, rollback in ipairs(created) do rollback:Remove() end
            return
        end
        created[#created+1] = e
    end
    for _, e in ipairs(retire) do
        e:SetNotSolid(true)
        e:Remove()
    end
    local dust = EffectData()
    dust:SetOrigin(point)
    dust:SetNormal(vector_up)
    dust:SetScale(radius/48)
    util.Effect("ThumperDust", dust)
end

-- Coalesce Source damage callbacks from the same explosion. Wait until all
-- visibility/cover checks for this tick have completed before changing solids.
local pending, order = {}, {}
local function queue(pos, radius)
    if radius < 16 or not pos then return end
    local point = grid(pos)
    local key = tostring(point)
    if pending[key] then
        pending[key].radius = math.max(pending[key].radius, snap(radius))
    elseif #order < 32 then
        pending[key] = {point=point, radius=snap(radius)}
        order[#order+1] = key
    end
end

hook.Add("Tick", "D6_GeoExcavate", function()
    if #order == 0 then return end
    local hits, keys = pending, order
    pending, order = {}, {}
    for _, key in ipairs(keys) do excavate(hits[key].point, hits[key].radius) end
end)
hook.Add("PreCleanupMap", "D6_GeoReset", function() pending, order = {}, {} end)

hook.Add("D6_GeoBlast", "D6_GeoExcavate", function(point, damage, radius)
    if damage <= 0 or radius <= 0 or not ents.FindByClass("d6_geomod")[1] then return end
    queue(point, math.Clamp(math.min(radius*0.75, damage*1.6), 16, 192))
end)

function ENT:OnTakeDamage(info)
    if info:GetDamage() <= 0 then return end
    local point = info:GetDamagePosition()
    if info:IsExplosionDamage() then
        queue(point, math.Clamp(info:GetDamage()*1.6, 16, 192))
    else
        queue(point + info:GetDamageForce():GetNormalized()*8, info:GetDamage() >= 20 and 32 or 16)
    end
end

-- Place a freestanding target on an existing map without touching map I/O.
-- All descendants retain their group so undo still works after a barrage.
concommand.Add("d6_geomod_wall", function(ply)
    if not IsValid(ply) or not (game.SinglePlayer() or ply:IsAdmin()) then return end
    if #ents.FindByClass("d6_geomod") >= 768 or ents.GetEdictCount() >= 7800 then return end
    local tr = ply:GetEyeTrace()
    if not tr.HitWorld or tr.HitSky or tr.HitNormal.z < 0.95 then return end
    local dir = ply:GetAimVector()
    local half = math.abs(dir.x) > math.abs(dir.y) and Vector(32,256,160) or Vector(256,32,160)
    local pos = grid(tr.HitPos)
    pos.z = math.ceil(tr.HitPos.z/16)*16 + half.z
    local test = util.TraceHull({start=pos, endpos=pos, mins=-half, maxs=half, mask=MASK_SOLID})
    if test.Hit or test.StartSolid or not util.IsInWorld(pos) then return end
    local group = {}
    if not spawn({pos=pos, size=half*2, finish=1, group=group}) then return end
    undo.Create("GeoMod")
    undo.AddFunction(function()
        for _, part in ipairs(ents.FindByClass("d6_geomod")) do
            if part.GeoGroup == group then part:Remove() end
        end
    end)
    undo.SetPlayer(ply)
    undo.Finish()
end)
