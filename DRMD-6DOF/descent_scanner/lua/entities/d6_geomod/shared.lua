ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Abaddon GeoMod"
ENT.Spawnable = false
ENT.DisableDuplicator = true
ENT.PhysgunDisabled = true
ENT.RenderGroup = RENDERGROUP_BOTH

function ENT:SetupDataTables()
    self:NetworkVar("Vector", 0, "GeoSize")
    self:NetworkVar("Int", 0, "GeoFinish")
    self:NetworkVar("Int", 1, "GeoScars")
    self:NetworkVar("Int", 2, "GeoFacade")
    self:NetworkVar("String", 0, "GeoPacket")
end

function ENT:CanTool() return false end
function ENT:CanProperty() return false end
function ENT:GravGunPickupAllowed() return false end

-- Same 30-byte record as the offline BSP compiler and abaddon_geo_cells.h.
-- A baseline includes the complete state, including any holes cut before join.
function ENT:BuildGeoCells(wire)
    if not wire or #wire==0 or #wire>480 or #wire%30~=0 or string.find(wire,"[^0-9a-f]") then return false end
    local cells, hulls, center = {}, {}, self:GetPos()
    local function coord(i) return (tonumber(wire:sub(i,i+3),16)-32768)*.5 end
    for i=1,#wire,30 do
        local lo = Vector(coord(i),coord(i+4),coord(i+8))
        local hi = Vector(coord(i+12),coord(i+16),coord(i+20))
        local finish = tonumber(wire:sub(i+24,i+24),16)
        local scars = tonumber(wire:sub(i+25,i+26),16)
        local facade = tonumber(wire:sub(i+27,i+29),16)
        local size = hi-lo
        if math.min(size.x,size.y,size.z)<=0 or math.max(size.x,size.y,size.z)>4096 or scars>191 then return false end
        cells[#cells+1] = {lo=lo,hi=hi,finish=finish,scars=scars%64,facade=facade,role=math.floor(scars/64),circuit=0,original=self}
        local verts = {}
        for k=0,7 do
            verts[k+1] = Vector(k%2==0 and lo.x or hi.x, bit.band(k,2)==0 and lo.y or hi.y,
                k<4 and lo.z or hi.z) - center
        end
        hulls[#hulls+1] = verts
    end
    self:PhysicsInitMultiConvex(hulls)
    local body = self:GetPhysicsObject()
    if not IsValid(body) then return false end
    self:SetMoveType(MOVETYPE_NONE)
    self:SetSolid(SOLID_VPHYSICS)
    self:EnableCustomCollisions(true)
    body:EnableMotion(false)
    self.GeoCells = cells
    return true
end
