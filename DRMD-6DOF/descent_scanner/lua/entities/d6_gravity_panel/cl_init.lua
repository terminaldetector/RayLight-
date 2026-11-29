include("shared.lua")

local background = Color(17, 30, 36, 232)
local text = Color(114, 229, 250)

function ENT:Draw()
    self:DrawModel()
    local volume = self:GetControlVolume()
    if not IsValid(volume) or EyePos():DistToSqr(self:GetPos()) > 620^2 then return end
    local axis = volume:GetFieldAxis()
    local angle = self:LocalToWorldAngles(Angle(0, 90, 90))
    cam.Start3D2D(self:LocalToWorld(Vector(13, 0, 5)), angle, 0.12)
        draw.RoundedBox(3, -102, -32, 204, 64, background)
        draw.SimpleText("ГРАВИТАЦИЯ  " .. (D6_Spatial.AxisLabels[axis] or "OFF"), "DermaDefaultBold", 0, -7,
            text, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        draw.SimpleText("E или выстрел", "DermaDefault", 0, 13, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    cam.End3D2D()
end
