$modelname "drmd/spider_compact.mdl"
$cdmaterials "models/drmd"
$origin 0 0 0 -90
$body "chassis" "spider_compact_ref.smd"
$surfaceprop "metal"
$illumposition 0 0 0
$hboxset "default"
$hbox 0 "body" -21 -21 -21 21 21 21
$lod 28 {
 replacemodel "spider_compact_ref.smd" "spider_compact_lod1.smd"
}
$lod 64 {
 replacemodel "spider_compact_ref.smd" "spider_compact_lod2.smd"
}
$attachment "eye" "body" 21.4 0 2 rotate 0 0 0
$attachment "muzzle" "turret_pitch" 31.25 0 0 rotate 0 0 0
$attachment "muzzle_l" "turret_l_pitch" 28.25 2.05 0 rotate 0 0 0
$attachment "muzzle_r" "turret_r_pitch" 28.25 -2.05 0 rotate 0 0 0
$attachment "foot_fl" "leg_fl_toe" 0 0 -4 rotate 0 0 0
$attachment "foot_fr" "leg_fr_toe" 0 0 -4 rotate 0 0 0
$attachment "foot_rl" "leg_rl_toe" 0 0 -4 rotate 0 0 0
$attachment "foot_rr" "leg_rr_toe" 0 0 -4 rotate 0 0 0
$sequence "idle_attach" "anims/compact/idle_attach.smd" fps 30 loop
$sequence "crawl" "anims/compact/crawl.smd" fps 30 loop
$sequence "transfer" "anims/compact/transfer.smd" fps 30
$sequence "corner_inside" "anims/compact/corner_inside.smd" fps 30
$sequence "corner_outside" "anims/compact/corner_outside.smd" fps 30
$sequence "halt" "anims/compact/halt.smd" fps 30
$sequence "aim" "anims/compact/aim.smd" fps 30
$sequence "fire" "anims/compact/fire.smd" fps 30
$sequence "detach" "anims/compact/detach.smd" fps 30
$sequence "fall" "anims/compact/fall.smd" fps 30 loop
$sequence "recover" "anims/compact/recover.smd" fps 30
$sequence "destroy" "anims/compact/destroy.smd" fps 30
