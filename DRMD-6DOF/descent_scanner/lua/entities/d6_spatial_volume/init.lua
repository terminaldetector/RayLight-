AddCSLuaFile("shared.lua")
AddCSLuaFile("cl_init.lua")
include("shared.lua")

local function number(value, fallback, low, high)
    local n = tonumber(value)
    if not n or n ~= n then return fallback end
    return math.Clamp(n, low, high)
end

function ENT:ConfigureField(half, axis, priority, surface, strength)
    if not isvector(half) then half = Vector(192, 192, 192) end
    self:SetFieldHalfExtents(Vector(number(half.x,192,16,2048),number(half.y,192,16,2048),number(half.z,192,16,2048)))
    self:SetFieldAxis(math.floor(number(axis, 0, 0, 7)))
    self:SetFieldPriority(math.floor(number(priority, 0, -100, 100)))
    self:SetAllowSurface(surface == true)
    self:SetFieldStrength(number(strength, 600, 0, 1800))
    self.D6FieldConfigured = true
end

function ENT:KeyValue(key, value)
    key = string.lower(key)
    if key == "half_extents" then self.D6FieldExtents = Vector(value)
    elseif key == "gravity_axis" then self.D6FieldAxis = value
    elseif key == "gravity_strength" then self.D6FieldStrength = value
    elseif key == "priority" then self.D6FieldPriority = value
    elseif key == "wall_walk" then self.D6FieldSurface = value == "1" end
end

function ENT:Initialize()
    if not self.D6FieldConfigured then
        self:ConfigureField(self.D6FieldExtents, self.D6FieldAxis, self.D6FieldPriority,
            self.D6FieldSurface, self.D6FieldStrength)
    end
    self:SetSolid(SOLID_NONE)
    self:SetMoveType(MOVETYPE_NONE)
    D6_Spatial.Volumes[self] = true
end

function ENT:AcceptInput(name, _, _, data)
    name = string.lower(name)
    if name == "setaxis" then self:SetFieldAxis(math.floor(number(data, self:GetFieldAxis(), 0, 7))); return true end
    if name == "disable" then
        if self:GetFieldAxis() > 0 then self.D6PreviousAxis = self:GetFieldAxis() end
        self:SetFieldAxis(0)
        return true
    end
    if name == "enable" then self:SetFieldAxis(self.D6PreviousAxis or 1); return true end
end
