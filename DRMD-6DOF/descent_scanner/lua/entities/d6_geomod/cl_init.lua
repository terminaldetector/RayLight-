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

function ENT:Initialize()
    self:NetworkVarNotify("GeoSize", function(ent, _, _, size)
        ent:SetRenderBounds(size * -0.5 - pad, size * 0.5 + pad)
    end)
    local half = self:GetGeoSize() * 0.5
    self:SetRenderBounds(-half-pad, half+pad)
end

-- Match native world-space UVs. Splitting a panel never stretches the rivets.
function ENT:Draw()
    if self:GetGeoFinish()~=8 then self:DrawVolume() end
end

function ENT:DrawTranslucent()
    if self:GetGeoFinish()==8 then self:DrawVolume() end
end

function ENT:DrawVolume()
    local half = self:GetGeoSize() * 0.5
    if half.x <= 0 then return end
    local lo, hi = self:GetPos() - half, self:GetPos() + half
    local tint = colors[self:GetGeoFinish()+1] or colors[1]
    local f, size = self:GetGeoFinish(),self:GetGeoSize()
    local mat = f==8 and "glass" or f==9 and "gate" or (f>=10 and f<=12) and "switch"
        or (f==4 or f==14) and "strata" or "panel"
    if f==13 then
        local axis = size.x < size.y and 1 or 2
        if size.z < size[axis] then axis = 3 end
        mat = "stars"..((axis-1)*2+(self:GetPos()[axis]>center[axis] and 1 or 0))
    end
    local scars, count = self:GetGeoScars(), 0
    for i=0,5 do count = count + bit.band(bit.rshift(scars,i),1) end
    if count<6 then self:DrawFaces(lo,hi,size,f,mat,tint,scars,false,6-count) end
    if count>0 then self:DrawFaces(lo,hi,size,f,"fracture",core,scars,true,count) end
end

function ENT:DrawFaces(lo,hi,size,f,mat,tint,scars,broken,count)
    render.SetMaterial(mats[mat])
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
                    if f==13 then s,t=(p[u]-offset[u])/scale[u],(p[v]-offset[v])/scale[v]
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
