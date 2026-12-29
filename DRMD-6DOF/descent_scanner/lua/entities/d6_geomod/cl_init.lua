include("shared.lua")

local mats = {}
for _, name in ipairs({"fracture","panel","glass","gate","switch","strata","stars0","stars1","stars2","stars3","stars4","stars5"}) do
    mats[name] = Material("drmd/geomod_"..name)
end
local colors = {Color(146,170,183), Color(247,144,54), Color(65,110,135), Color(46,218,201),
 Color(193,171,148), Color(90,104,127), Color(43,60,77), Color(255,57,32),
 color_white, Color(255,155,42), Color(255,212,56), Color(75,255,122),
 Color(64,228,255), color_white, Color(253,146,57), Color(130,159,167)}
local offset, scale, center = Vector(0,-1088,-128),Vector(6592,2176,1664),Vector(3296,0,704)
local pad = Vector(8,8,8)
local core = Color(164,158,150)

local offsets, names, facades = nil, "", {}
local function readFacades()
    offsets={}
    local f=file.Open("maps/"..game.GetMap()..".bsp","rb","GAME")
    if not f then return end
    f:Seek(8+16*43)
    local pos, len=f:ReadLong(),f:ReadLong()
    f:Seek(8+16*44)
    local index, bytes=f:ReadLong(),f:ReadLong()
    if pos and len and index and bytes and pos>=1036 and index>=1036 and len>0 and len<=262144
        and bytes>0 and bytes<=16384 and bytes%4==0 and pos+len<=f:Size() and index+bytes<=f:Size() then
        f:Seek(pos)
        names=f:Read(len) or ""
        f:Seek(index)
        for i=1,bytes/4 do offsets[i]=f:ReadLong() end
    end
    f:Close()
end

local function facade(id)
    if not id or id<=0 or id>=4096 then return end
    if facades[id]~=nil then return facades[id] end
    facades[id]=false
    if not offsets then readFacades() end
    local pos=offsets[id]
    if not pos or pos<0 then return end
    local endpos=names:find("\0",pos+1,true)
    if not endpos or endpos-pos>260 then return end
    local path=names:sub(pos+1,endpos-1)
    if path:find("..",1,true) or path:find(":",1,true) then return end
    local mat=Material(path)
    local tex=not mat:IsError() and mat:GetTexture("$basetexture")
    if not tex or tex:IsError() then return end
    facades[id]=CreateMaterial("abaddon_geo_"..util.CRC(path),"UnlitGeneric",{
        ["$basetexture"]=tex:GetName(), ["$vertexcolor"]="1", ["$nocull"]="1"})
    return facades[id]
end

function ENT:Initialize()
    self:NetworkVarNotify("GeoPacket", function(ent,_,_,wire)
        if wire~="" then ent:BuildGeoCells(wire) end
    end)
    if self:GetGeoPacket()~="" then self:BuildGeoCells(self:GetGeoPacket()) end
    self:NetworkVarNotify("GeoSize", function(ent, _, _, size)
        ent:SetRenderBounds(size * -0.5 - pad, size * 0.5 + pad)
    end)
    local half = self:GetGeoSize() * 0.5
    self:SetRenderBounds(-half-pad, half+pad)
end

-- Match native world-space UVs. Splitting a panel never stretches the rivets.
function ENT:Draw()
    if self.GeoCells and GetGlobalBool("D6GeoLive",false) then return end
    if self.GeoCells then
        for _,cell in ipairs(self.GeoCells) do
            self:DrawBox(cell.lo,cell.hi,cell.finish,cell.scars,cell.facade)
        end
    elseif self:GetGeoFinish()~=8 and self:GetGeoPacket()=="" then self:DrawVolume() end
end

function ENT:DrawTranslucent()
    if self:GetGeoFinish()==8 then self:DrawVolume() end
end

function ENT:DrawVolume()
    local half = self:GetGeoSize() * 0.5
    if half.x <= 0 then return end
    local lo, hi = self:GetPos() - half, self:GetPos() + half
    self:DrawBox(lo,hi,self:GetGeoFinish(),self:GetGeoScars(),self:GetGeoFacade())
end

function ENT:DrawBox(lo,hi,f,scars,id)
    local tint = colors[f+1] or colors[1]
    local size = hi-lo
    local mat = f==8 and "glass" or f==9 and "gate" or (f>=10 and f<=12) and "switch"
        or (f==4 or f==14) and "strata" or "panel"
    if f==15 then
        mat="stars"..math.Clamp(id-1,0,5)
        tint=color_white
    elseif f==13 then
        local axis = size.x < size.y and 1 or 2
        if size.z < size[axis] then axis = 3 end
        mat = "stars"..((axis-1)*2+(self:GetPos()[axis]>center[axis] and 1 or 0))
    end
    local count = 0
    local original = (mat=="panel" or mat=="strata") and facade(id)
    for i=0,5 do count = count + bit.band(bit.rshift(scars,i),1) end
    if count<6 then self:DrawFaces(lo,hi,size,f,mat,original and color_white or tint,scars,false,6-count,original) end
    if count>0 then self:DrawFaces(lo,hi,size,f,"fracture",core,scars,true,count) end
end

function ENT:DrawFaces(lo,hi,size,f,mat,tint,scars,broken,count,original)
    render.SetMaterial(original or mats[mat])
    mesh.Begin(MATERIAL_QUADS, count)
    local p = Vector()
    for a = 1, 3 do
        local u, v = a%3+1, (a+1)%3+1
        for side = 0, 1 do
            if (bit.band(scars,bit.lshift(1,2*a-2+side))~=0)==broken then
                local light = not broken and (f>=8 or f==3 or f==7) and 1 or a == 3 and (side == 1 and 1 or 0.48) or (a == 1 and 0.84 or 0.66)
                for i = 0, 3 do
                    p[a] = side == 1 and hi[a] or lo[a]
                    p[u] = (i == 1 or i == 2) and hi[u] or lo[u]
                    p[v] = ((i >= 2) ~= (side == 1)) and hi[v] or lo[v]
                    mesh.Position(p)
                    local s,t = p[u]/128,p[v]/128
                    if original then
                        s = (a==1 and p.y or p.x)*4/math.max(original:Width(),1)
                        t = -(a==3 and p.y or p.z)*4/math.max(original:Height(),1)
                    elseif f==15 then s,t=(p[u]-lo[u])/size[u],(p[v]-lo[v])/size[v]
                    elseif f==13 then s,t=(p[u]-offset[u])/scale[u],(p[v]-offset[v])/scale[v]
                    elseif mat=="switch" or mat=="glass" then s,t=(p[u]-lo[u])/size[u],(hi[v]-p[v])/size[v] end
                    mesh.TexCoord(0, s,t)
                    mesh.Color(tint.r*light, tint.g*light, tint.b*light, 255)
                    mesh.AdvanceVertex()
                end
            end
        end
    end
    mesh.End()
end

-- Opaque BSP has just been submitted. Discard its depth as well as its
-- pixels and submit the replacement even inside leaves hidden by old PVS.
hook.Add("PreDrawOpaqueRenderables","D6_GeoLiveWorld",function(depth,sky)
    if depth or sky or not GetGlobalBool("D6GeoLive",false) then return end
    render.Clear(66,94,123,255,true,true)
    local eye,look=EyePos(),EyeAngles():Forward()
    for _,e in ipairs(ents.FindByClass("d6_geomod")) do
        if e.GeoCells then
            local half=e:GetGeoSize()*.5
            if (e:GetPos()-eye):Dot(look)>=-half:Length() then
                for _,c in ipairs(e.GeoCells) do
                    if ((c.lo+c.hi)*.5-eye):Dot(look)>=-(c.hi-c.lo):Length()*.5 then
                        e:DrawBox(c.lo,c.hi,c.finish,c.scars,c.facade)
                    end
                end
            end
        end
    end
end)
