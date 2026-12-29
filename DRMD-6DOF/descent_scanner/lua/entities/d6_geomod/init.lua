AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")
include("shared.lua")

local resolve = include("structure.lua")
local excavate,compact = include("excavation.lua")
local pack=include("groups.lua")
local nextFall=0
local stats = {joins=0, refused=0,fallen=0}
local structureDirty = false
local function snap(v) return math.floor(v/16+0.5)*16 end
local function grid(p) return Vector(snap(p.x), snap(p.y), snap(p.z)) end

function ENT:KeyValue(key, value)
    if key == "support" then self.GeoRole = tonumber(value)
    elseif key == "circuit" then self.GeoCircuit = tonumber(value)
    elseif key == "compound" then self.GeoPacked = value
    elseif key == "facade" then self.GeoSurface = tonumber(value)
    elseif key == "dimensions" then self.GeoDimensions = Vector(value)
    elseif key == "finish" then self.GeoMaterial = tonumber(value) end
end

function ENT:Initialize()
    local size = self.GeoDimensions
    local limit = self.GeoRole==3 and 32768 or self.GeoPacked and 8192 or 4096
    if not size or math.min(size.x, size.y, size.z) <= 0 or math.max(size.x, size.y, size.z) > limit then
        self:Remove()
        return
    end
    -- base_anim needs a studio model for PVS. Its mesh is replaced in ENT:Draw.
    self:SetModel("models/drmd/shot_kinetic.mdl")
    self:DrawShadow(false)
    self:SetGeoSize(size)
    self:SetGeoFacade(self.GeoSurface or 0)
    self:SetGeoScars(self.GeoCutFaces or 0)
    self:SetGeoFinish(math.Clamp(self.GeoMaterial or 0, 0, 15))
    self:SetUseType(SIMPLE_USE)
    if self.GeoRole == 3 then
        self:SetSolid(SOLID_NONE)
        self:SetMoveType(MOVETYPE_NONE)
        return
    end
    if self.GeoPacked then
        if not self:BuildGeoCells(self.GeoPacked) then self:Remove() return end
        self:SetGeoPacket(self.GeoPacked)
        return
    end
    self:PhysicsInitBox(size * -0.5, size * 0.5)
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_BBOX)
    self:SetCollisionBounds(size * -0.5, size * 0.5)
    local body = self:GetPhysicsObject()
    if IsValid(body) then body:EnableMotion(false) end
end

function ENT:UpdateTransmitState()
    return (self.GeoLive or self.GeoRole == 3) and TRANSMIT_ALWAYS or TRANSMIT_PVS
end

function ENT:Use(activator)
    if not IsValid(activator) or not activator:IsPlayer() then return end
    local mat = self:GetGeoFinish()
    if mat ~= 10 and mat ~= 12 then return end
    local world = ents.FindByClass("d6_world")[1]
    if IsValid(world) then world:Switch(self.GeoCircuit) end
end

function ENT:Shatter()
    self:SetNotSolid(true)
    local glass = self:GetGeoFinish() == 8
    local fx = EffectData()
    fx:SetOrigin(self:GetPos())
    fx:SetNormal(vector_up)
    fx:SetScale(2)
    if glass then
        self:EmitSound("physics/glass/glass_largesheet_break1.wav")
        util.Effect("GlassImpact",fx)
    else
        if self:GetGeoSize():LengthSqr() > 16384 then self:EmitSound("Breakable.MatMetal") end
        util.Effect("ThumperDust",fx)
    end
    self:Remove()
end

function ENT:Drop()
    self.Falling, self.LastMove = CurTime(), CurTime()
    self:SetNotSolid(true)
    self:PhysicsDestroy()
    self.Drift = game.GetMap() == "d6_geo_orbit" and Vector(64,self:EntIndex()%2==1 and 90 or -90,46) or Vector()
    self:NextThink(CurTime()+.04)
end

function ENT:Think()
    if not self.Falling then self:NextThink(CurTime()+60) return true end
    local dt = math.Clamp(CurTime()-self.LastMove,0,.15)
    self.LastMove = CurTime()
    if game.GetMap() ~= "d6_geo_orbit" then self.Drift.z = self.Drift.z-600*dt end
    local half, pos = self:GetGeoSize()*.48, self:GetPos()
    local tr = util.TraceHull({start=pos,endpos=pos+self.Drift*dt,mins=-half,maxs=half,
        ignoreworld=self.GeoLive,filter=self,mask=MASK_SOLID,collisiongroup=COLLISION_GROUP_DEBRIS})
    self:SetPos(tr.HitPos)
    if IsValid(tr.Entity) and tr.Entity:GetClass()=="d6_geomod" and tr.Entity:GetGeoFinish()==8
        and not tr.Entity:IsMarkedForDeletion() then
        tr.Entity:Shatter()
    elseif tr.Hit or CurTime()-self.Falling>3 then
        if not tr.StartSolid and self.Drift.z < -330 and self:GetGeoSize():LengthSqr()>16384
            and IsValid(tr.Entity) and tr.Entity:GetClass()=="d6_geomod" then
            hook.Run("D6_GeoBlast",tr.HitPos-vector_up*half.z,32,72)
        end
        self:Shatter()
        return
    end
    self:NextThink(CurTime()+.04)
    return true
end

local function spawn(piece)
    local e = ents.Create("d6_geomod")
    if not IsValid(e) then return end
    e:SetPos(piece.pos)
    e.GeoDimensions, e.GeoMaterial, e.GeoGroup = piece.size, piece.finish, piece.group
    e.GeoRole, e.GeoCircuit = piece.role, piece.circuit
    e.GeoPacked, e.GeoSurface = piece.compound, piece.facade
    e.GeoLive = piece.live
    e.GeoCutFaces = piece.scars
    e:Spawn()
    if not IsValid(e) or e:IsMarkedForDeletion() then return end
    return e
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
        order[#order+1] = pending[key]
    end
end

hook.Add("Tick", "D6_GeoExcavate", function()
    if #order == 0 and not structureDirty and (nextFall==0 or CurTime()<nextFall) then return end
    local hits = order
    pending, order = {}, {}
    if not GetGlobalBool("D6GeoLive",false) and (#hits>0 or structureDirty) then resolve(true) end
    if (#hits>0 and excavate(hits,spawn,stats,pack)) or structureDirty or nextFall>0 then
        nextFall=resolve(false,spawn,pack,stats) and CurTime()+.1 or 0
    end
    structureDirty = false
end)
hook.Add("PreCleanupMap", "D6_GeoReset", function()
    pending, order, structureDirty = {}, {}, false
    stats.joins, stats.refused, stats.fallen, nextFall = 0, 0, 0, 0
end)

concommand.Add("d6_geomod_status", function(ply)
    local pieces = ents.FindByClass("d6_geomod")
    local placed = 0
    for _,e in ipairs(pieces) do if e.GeoGroup then placed = placed+1 end end
    local message = string.format("ABADDON_GEOMOD pieces=%d placed=%d edicts=%d joins=%d refused=%d fallen=%d live=%s",
        #pieces, placed, ents.GetEdictCount(), stats.joins, stats.refused, stats.fallen,tostring(GetGlobalBool("D6GeoLive")))
    if IsValid(ply) then ply:PrintMessage(HUD_PRINTCONSOLE,message) else print(message) end
end)

hook.Add("D6_GeoBlast", "D6_GeoExcavate", function(point, damage, radius)
    if damage <= 0 or radius <= 0 or not ents.FindByClass("d6_geomod")[1] then return end
    queue(point, math.Clamp(math.min(radius*0.75, damage*1.6), 16, 192))
end)

function ENT:OnTakeDamage(info)
    if self.Falling or self.GeoRole == 3 or info:GetDamage() <= 0 then return end
    if self:GetGeoFinish()==10 or self:GetGeoFinish()==12 then
        if not info:IsExplosionDamage() then self:Use(info:GetAttacker()) end
        return
    end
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
    if GetGlobalBool("D6GeoLive",false) or not IsValid(ply) or not (game.SinglePlayer() or ply:IsAdmin()) then return end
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
    if not spawn({pos=pos, size=half*2, finish=1, group=group, role=2}) then return end
    undo.Create("GeoMod")
    undo.AddFunction(function()
        for _, part in ipairs(ents.FindByClass("d6_geomod")) do
            if part.GeoGroup == group then part:Remove() structureDirty = true end
        end
    end)
    undo.SetPlayer(ply)
    undo.Finish()
end)

include("live.lua")(spawn,pack,compact,resolve,function()
    pending,order,structureDirty,nextFall={},{},false,0
    stats.fallen=0
end)
