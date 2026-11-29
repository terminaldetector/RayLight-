$modelname "drmd/spider_heavy.mdl"
$cdmaterials "models/drmd"
$origin 0 0 0 -90
$body "chassis" "spider_heavy_ref.smd"
$surfaceprop "metal"
$illumposition 0 0 0
$hboxset "default"
$hbox 0 "body" -29 -29 -29 29 29 29
$lod 28 {
 replacemodel "spider_heavy_ref.smd" "spider_heavy_lod1.smd"
}
$lod 64 {
 replacemodel "spider_heavy_ref.smd" "spider_heavy_lod2.smd"
}
$attachment "eye" "body" 31.6 0 2 rotate 0 0 0
$attachment "muzzle" "turret_pitch" 44.25 0 0 rotate 0 0 0
$attachment "muzzle_l" "turret_l_pitch" 38.25 0 0 rotate 0 0 0
$attachment "muzzle_r" "turret_r_pitch" 38.25 0 0 rotate 0 0 0
$attachment "foot_fl" "leg_fl_toe" 0 0 -6 rotate 0 0 0
$attachment "foot_fr" "leg_fr_toe" 0 0 -6 rotate 0 0 0
$attachment "foot_ml" "leg_ml_toe" 0 0 -6 rotate 0 0 0
$attachment "foot_mr" "leg_mr_toe" 0 0 -6 rotate 0 0 0
$attachment "foot_rl" "leg_rl_toe" 0 0 -6 rotate 0 0 0
$attachment "foot_rr" "leg_rr_toe" 0 0 -6 rotate 0 0 0
$sequence "idle_attach" "anims/heavy/idle_attach.smd" fps 30 loop
$sequence "crawl" "anims/heavy/crawl.smd" fps 30 loop
$sequence "transfer" "anims/heavy/transfer.smd" fps 30
$sequence "corner_inside" "anims/heavy/corner_inside.smd" fps 30
$sequence "corner_outside" "anims/heavy/corner_outside.smd" fps 30
$sequence "halt" "anims/heavy/halt.smd" fps 30
$sequence "aim" "anims/heavy/aim.smd" fps 30
$sequence "fire" "anims/heavy/fire.smd" fps 30
$sequence "detach" "anims/heavy/detach.smd" fps 30
$sequence "fall" "anims/heavy/fall.smd" fps 30 loop
$sequence "recover" "anims/heavy/recover.smd" fps 30
$sequence "destroy" "anims/heavy/destroy.smd" fps 30
