AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

local seedVar = CreateConVar("d6_world_seed","73",FCVAR_ARCHIVE,"Сид следующей экспедиции",1,9999999)
local themes = {d6_geo_world=0, d6_geo_depths=1, d6_geo_orbit=2}

function ENT:Initialize()
    self:SetNoDraw(true)
    self.Nodes, self.Goals, self.Linked = {}, {}, {}
    local theme = themes[game.GetMap()]
    if not theme then return end
    self.Seed, self.Theme = seedVar:GetInt(), theme
    local bank = file.Read("scripts/abaddon_world.txt","GAME")
    if not bank then ErrorNoHalt("GeoMod: missing sector bank\n") return end
    local plan = {}
    for row in bank:gmatch("[^\r\n]+") do
        local v = {}
        for field in row:gmatch("%-?%d+") do v[#v+1] = tonumber(field) end
        if #v ~= 12 then ErrorNoHalt("Invalid GeoMod row\n") return end
        if v[1] == theme then
            local h = (self.Seed*48271 + (v[2]+7)*103993)%2147483647
            h = (h*16807 + 37)%2147483647
            if h%8 == v[3] then
                local lo,hi = Vector(v[4],v[5],v[6]),Vector(v[7],v[8],v[9])
                local center = (lo+hi)*.5
                if math.floor(h/8)%2 == 1 then center.y = -center.y end
                plan[#plan+1] = {pos=center,size=hi-lo,finish=v[10],role=v[11],circuit=v[12]}
                if v[10] == 10 or v[10] == 12 then self.Goals[v[12]] = center end
            end
        end
    end
    if #self.Goals ~= 3 or #plan > 512 or ents.GetEdictCount()+#plan >= 7800 then return end
    for _, piece in ipairs(plan) do
        local e = ents.Create("d6_geomod")
        if not IsValid(e) then
            for _, old in ipairs(self.Nodes) do SafeRemoveEntity(old) end
            return
        end
        e:SetPos(piece.pos)
        e.GeoDimensions, e.GeoMaterial = piece.size, piece.finish
        e.GeoRole, e.GeoCircuit = piece.role, piece.circuit
        e:Spawn()
        self.Nodes[#self.Nodes+1] = e
    end
    self.Ready = true
    print("ABADDON_WORLD seed="..self.Seed.." theme="..theme.." blocks="..#plan)
    self:NextThink(CurTime()+.25)
end

function ENT:Switch(number)
    if not self.Ready or self.Complete or not self.Goals[number] or self.Linked[number] then return end
    if number == 3 and not self.Defeated then return end
    self.Linked[number] = true
    if number == 3 then self.Complete = true
    else
        local z = self.Theme == 1 and (number == 1 and 688 or 304)
            or ((self.Theme==2 or number==1) and 688 or 560)
        local site = Vector(224+1152*(number+1),0,z)
        local pilot
        for _,ply in ipairs(player.GetHumans()) do
            if ply:Alive() then
                if ply:Health()<ply:GetMaxHealth() then ply:SetHealth(math.min(ply:GetMaxHealth(),ply:Health()+25)) end
                pilot = pilot or ply
            end
        end
        local half = Vector(36,36,32)
        if pilot and SpawnD6Role and not util.TraceHull({start=site,endpos=site,mins=-half,maxs=half,mask=MASK_NPCSOLID}).Hit then
            SpawnD6Role("interceptor",site,pilot)
        end
    end
    for _,part in ipairs(ents.FindByClass("d6_geomod")) do
        if part.GeoCircuit == number and not part:IsMarkedForDeletion() then
            if part:GetGeoFinish()==9 then part:Shatter()
            else part:SetGeoFinish(11) part:EmitSound("buttons/button14.wav") end
        end
    end
end

function ENT:Think()
    if not self.Ready then return end
    local stage, target
    if not self.Linked[1] then stage,target = 1,self.Goals[1]
    elseif not self.Linked[2] then stage,target = 2,self.Goals[2]
    elseif self.Defeated then stage,target = self.Complete and 6 or 5,self.Goals[3]
    else
        stage,target = 3,Vector(5100,0,400)
        if not IsValid(self.Boss) and SpawnD6Role then
            local site = Vector(5680,0,690)
            local half = Vector(208,208,175)
            for _,ply in ipairs(player.GetHumans()) do
                if ply:Alive() and ply:GetPos().x >= 4700 and
                    not util.TraceHull({start=site,endpos=site,mins=-half,maxs=half,mask=MASK_NPCSOLID}).Hit then
                    local role = (self.Theme==2 or self.Seed%2==0) and "arc_elite" or "heavy_elite"
                    self.Boss = SpawnD6Role(role,site,ply)
                    break
                end
            end
        end
        if IsValid(self.Boss) then stage,target=4,self.Boss:WorldSpaceCenter() end
    end
    SetGlobalInt("D6GeoStage",stage)
    SetGlobalVector("D6GeoTarget",target)
    self:NextThink(CurTime()+.25)
    return true
end

function ENT:OnRemove()
    SetGlobalInt("D6GeoStage",0)
end

local function killed(npc)
    local director = ents.FindByClass("d6_world")[1]
    if IsValid(director) and director.Boss == npc then director.Defeated = true end
end
hook.Add("OnNPCKilled","D6_GeoBossDown",killed)
hook.Add("PostEntityTakeDamage","D6_GeoBossHull",function(ent,_,took)
    if took and ent.D6_Variant and ent:Health() <= 0 then killed(ent) end
end)
