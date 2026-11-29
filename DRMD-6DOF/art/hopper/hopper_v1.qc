$modelname "drmd/hopper_v1.mdl"
$cdmaterials "models/drmd"
$origin 0 0 0 -90
$body "hopper" "hopper_v1_ref.smd"
$surfaceprop "metal"
$illumposition 0 0 564
$hboxset "default"
$hbox 0 "shell" -263 -268 -257 263 268 257
$lod 88 {
 replacemodel "hopper_v1_ref.smd" "hopper_v1_lod1.smd"
}
$lod 178 {
 replacemodel "hopper_v1_ref.smd" "hopper_v1_lod2.smd"
}
$attachment "muzzle" "emitter" 64 0 0 rotate 0 0 0
$attachment "emitter" "emitter" 58 0 0 rotate 0 0 0
$attachment "pod_l" "shell" 187 379 164 rotate 0 0 0
$attachment "pod_r" "shell" 187 -379 164 rotate 0 0 0
$attachment "landing_fl" "fl_foot" 0 0 -96 rotate 0 0 0
$attachment "landing_fr" "fr_foot" 0 0 -96 rotate 0 0 0
$attachment "landing_rl" "rl_foot" 0 0 -96 rotate 0 0 0
$attachment "landing_rr" "rr_foot" 0 0 -96 rotate 0 0 0
$sequence "ground_idle" "anims/ground_idle.smd" fps 30 loop
$sequence "ground_fire" "anims/ground_fire.smd" fps 30
$sequence "windup" "anims/windup.smd" fps 30
$sequence "takeoff" "anims/takeoff.smd" fps 30
$sequence "jump_loop" "anims/jump_loop.smd" fps 30 loop
$sequence "land" "anims/land.smd" fps 30
$sequence "recover" "anims/recover.smd" fps 30
$sequence "hit" "anims/hit.smd" fps 30
$sequence "destroy" "anims/destroy.smd" fps 30
