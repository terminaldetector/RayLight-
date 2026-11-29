-- First-person projection of the four physical mounts. These offsets are visual
-- only: simulation and world muzzle positions remain D6_Arsenal.MountOrigin/Port.
D6_ViewMounts = {}
local V = D6_ViewMounts
local show = CreateClientConVar("d6_view_mount_show", "1", true, false, "Показывать орудия в кабине сканера", 0, 1)
local spread = CreateClientConVar("d6_view_mount_spread", "1.125", true, false, "Расстояние между боковыми орудиями", 1, 1.5)
local sideZ = CreateClientConVar("d6_view_mount_side_z", "-6", true, false, "Высота боковых орудий в кабине", -10, 0)
local topZ = CreateClientConVar("d6_view_mount_top_z", "14", true, false, "Высота верхнего орудия в кабине", 7, 20)
local bottomZ = CreateClientConVar("d6_view_mount_bottom_z", "-12", true, false, "Высота нижнего орудия в кабине", -18, -7)

V.Slots = {
    {pos = {24, -18, -5}, scale = 0.64},
    {pos = {24,  18, -5}, scale = 0.64},
    {pos = {23,   0, 11}, scale = 0.60},
    {pos = {24,   0,-12}, scale = 0.60},
}

function V.Visible()
    return show:GetBool()
end

function V.AddControls(panel)
    panel:CheckBox("Показывать орудия в кабине", show:GetName())
    panel:NumSlider("Разведение боковых орудий", spread:GetName(), 1, 1.5, 3)
    panel:NumSlider("Высота боковых орудий", sideZ:GetName(), -10, 0, 1)
    panel:NumSlider("Высота верхнего орудия", topZ:GetName(), 7, 20, 1)
    panel:NumSlider("Высота нижнего орудия", bottomZ:GetName(), -18, -7, 1)
    local reset = panel:Button("Сбросить положение и видимость")
    reset.DoClick = function()
        for _, setting in ipairs({show, spread, sideZ, topZ, bottomZ}) do
            RunConsoleCommand(setting:GetName(), setting:GetDefault())
        end
    end
end

function V.Collect(ply, arsenal, hasOverride)
    local active = ply:GetActiveWeapon()
    local activeClass = IsValid(active) and active:GetClass() or ""
    local mounts = {}
    for slot = 1, 4 do
        local class = arsenal.Get(ply, slot)
        local item = arsenal.Entries[class]
        if item then
            mounts[#mounts + 1] = {
                slot = slot, item = item, weapon = ply:GetWeapon(class),
                active = class == activeClass,
                -- The SCK bridge renders its own active override. Other mounts
                -- must remain visible instead of returning from the entire pass.
                customActive = class == activeClass and hasOverride and hasOverride(class),
            }
        end
    end
    return mounts
end

local function verticalScale(aspect)
    return math.min(1, (16/9) / math.max(aspect or 16/9, 0.1))
end

local function height(slot)
    if slot == 3 then return topZ:GetFloat() end
    if slot == 4 then return bottomZ:GetFloat() end
    return sideZ:GetFloat()
end

function V.Pose(origin, angles, slot, aspect, drift, bob)
    local view = V.Slots[slot]
    if not view then return end
    local p = view.pos
    local vertical = verticalScale(aspect)
    local position = origin + angles:Forward()*p[1]
        + angles:Right()*(p[2]*spread:GetFloat() + math.Clamp(drift or 0, -0.6, 0.6))
        + angles:Up()*(height(slot)*vertical + (bob or 0))
    return position, view.scale*math.max(0.72, vertical)
end

-- A workshop model brings its own pose. Translate its root from the previous
-- side anchor (±18) or vertical anchor, keeping its attachment chain together.
function V.WorkshopOrigin(origin, angles, slot, aspect)
    local view = V.Slots[slot]
    if not view then return origin end
    local p = view.pos
    local side = p[2] * (spread:GetFloat() - 1)
    return origin + angles:Right()*side + angles:Up()*((height(slot) - p[3])*verticalScale(aspect))
end
