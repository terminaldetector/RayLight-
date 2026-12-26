include("shared.lua")

local panel = Material("drmd/geomod_panel")
local colors = {Color(146,170,183), Color(247,144,54), Color(65,110,135), Color(46,218,201)}

function ENT:Initialize()
    self:NetworkVarNotify("GeoSize", function(ent, _, _, size)
        ent:SetRenderBounds(size * -0.5, size * 0.5)
    end)
    local half = self:GetGeoSize() * 0.5
    self:SetRenderBounds(-half, half)
end

-- Match native world-space UVs. Splitting a panel never stretches the rivets.
function ENT:Draw()
    local half = self:GetGeoSize() * 0.5
    if half.x <= 0 then return end
    local lo, hi = self:GetPos() - half, self:GetPos() + half
    local tint = colors[self:GetGeoFinish()+1] or colors[1]
    render.SetMaterial(panel)
    mesh.Begin(MATERIAL_QUADS, 6)
    local p = Vector()
    for a = 1, 3 do
        local u, v = a%3+1, (a+1)%3+1
        for side = 0, 1 do
            local light = a == 3 and (side == 1 and 1 or 0.48) or (a == 1 and 0.84 or 0.66)
            for i = 0, 3 do
                p[a] = side == 1 and hi[a] or lo[a]
                p[u] = (i == 1 or i == 2) and hi[u] or lo[u]
                p[v] = ((i >= 2) ~= (side == 1)) and hi[v] or lo[v]
                mesh.Position(p)
                mesh.TexCoord(0, p[u]/128, p[v]/128)
                mesh.Color(tint.r*light, tint.g*light, tint.b*light, 255)
                mesh.AdvanceVertex()
            end
        end
    end
    mesh.End()
end
