include("shared.lua")
local goals = {"Запитать первый узел", "Запитать второй узел", "Войти на арену",
    "Уничтожить стража", "Активировать выход", "Экспедиция завершена"}
hook.Add("HUDPaint","D6_ExpeditionGoal",function()
    local stage = GetGlobalInt("D6GeoStage",0)
    if not goals[stage] then return end
    local pos = GetGlobalVector("D6GeoTarget",vector_origin)
    local dist = math.Round(EyePos():Distance(pos))
    local tint = Color(100,249,228)
    local text = goals[stage] .. (stage == 6 and "" or "  ·  "..dist)
    draw.SimpleTextOutlined(text,"DermaDefaultBold",ScrW()*.5,ScrH()*.19,tint,
        TEXT_ALIGN_CENTER,TEXT_ALIGN_CENTER,1,color_black)
    if stage == 6 then return end
    local screen = pos:ToScreen()
    local x,y = screen.x, screen.y
    if not screen.visible then
        x = (pos-EyePos()):Dot(EyeAngles():Right()) > 0 and ScrW()-32 or 32
        y = ScrH()*.5
    end
    x,y = math.Clamp(x,20,ScrW()-20),math.Clamp(y,40,ScrH()-40)
    surface.DrawCircle(x,y,10,tint)
end)
