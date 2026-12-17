#ifndef ABADDON_CAMPAIGN_DRONES_H
#define ABADDON_CAMPAIGN_DRONES_H

// Included by hl2_player.cpp after the shared bolt launcher and campaign gate.
#include "ai_basenpc.h"
#include "script_intro.h"

static const char *const AbaddonDroneClass = "npc_abaddon_drone";
static const char *const AbaddonInterceptorModel = "models/drmd/interceptor.mdl";
static const char *const AbaddonAssaultModel = "models/drmd/assault.mdl";

static void AbaddonPrecacheCampaignDrones()
{
    UTIL_PrecacheOther( AbaddonDroneClass );
}

static bool AbaddonPilotInControl( CHL2_Player *pilot )
{
    if ( !AbaddonCanEquip( pilot ) || pilot->IsPlayerLockedInPlace() || pilot->GetMoveParent() ||
         pilot->HasPhysicsFlag( PFLAG_ONBARNACLE ) || ( pilot->GetFlags() & ( FL_NOTARGET | FL_ONTRAIN ) ) ||
         ( CAI_BaseNPC::m_nDebugBits & bits_debugDisableAI ) )
        return false;

    CBaseEntity *floor = pilot->GetGroundEntity();
    if ( floor && ( floor->ClassMatches( "func_tracktrain" ) || floor->ClassMatches( "func_train" ) ) )
        return false;
    Vector cameraOrigin;
    CBaseEntity *camera;
    return !g_hIntroScript || !g_hIntroScript->GetIncludedPVSOrigin( &cameraOrigin, &camera );
}

// The authored hulls are static, with no walking animations or ground schedules.
// Keep HL2's NPC damage, relationships, physics sweeps and save/restore, but steer
// in the target's 3D frame instead of requiring a ground node graph.
class CAbaddonCampaignDrone : public CAI_BaseNPC
{
    DECLARE_CLASS( CAbaddonCampaignDrone, CAI_BaseNPC );
    DECLARE_DATADESC();
public:
    static bool Deploy( CHL2_Player *pilot, bool interceptor );
    void Precache();
    void Spawn();
    void Event_Killed( const CTakeDamageInfo &info );
    Class_T Classify() { return CLASS_SCANNER; }
    bool CanBecomeRagdoll() { return false; }
    int ObjectCaps() { return BaseClass::ObjectCaps() & ~FCAP_ACROSS_TRANSITION; }

private:
    void FlightThink();
    void Fire( CHL2_Player *pilot, const Vector &aim, const Vector &right, const Vector &up );
    bool m_bInterceptor;
    bool m_bLeft;
    float m_flNextShot;
    float m_flLastSight;
    float m_flBank;
};

LINK_ENTITY_TO_CLASS( npc_abaddon_drone, CAbaddonCampaignDrone );
BEGIN_DATADESC( CAbaddonCampaignDrone )
    DEFINE_FIELD( m_bInterceptor, FIELD_BOOLEAN ),
    DEFINE_FIELD( m_bLeft, FIELD_BOOLEAN ),
    DEFINE_FIELD( m_flNextShot, FIELD_TIME ),
    DEFINE_FIELD( m_flLastSight, FIELD_TIME ),
    DEFINE_FIELD( m_flBank, FIELD_FLOAT ),
    DEFINE_THINKFUNC( FlightThink ),
END_DATADESC()

void CAbaddonCampaignDrone::Precache()
{
    BaseClass::Precache();
    PrecacheModel( AbaddonInterceptorModel );
    PrecacheModel( AbaddonAssaultModel );
}

void CAbaddonCampaignDrone::Spawn()
{
    Precache();
    SetModel( m_bInterceptor ? AbaddonInterceptorModel : AbaddonAssaultModel );
    BaseClass::Spawn();
    SetHullType( HULL_SMALL_CENTERED );
    SetSolid( SOLID_BBOX );
    UTIL_SetSize( this, Vector( -20, -20, -12 ), Vector( 20, 20, 12 ) );
    AddSolidFlags( FSOLID_NOT_STANDABLE );
    AddFlag( FL_NPC | FL_AIMTARGET | FL_FLY );
    SetMoveType( MOVETYPE_FLY, MOVECOLLIDE_FLY_SLIDE );
    SetBloodColor( BLOOD_COLOR_MECH );
    SetHealth( m_bInterceptor ? 42 : 72 );
    SetMaxHealth( GetHealth() );
    m_takedamage = DAMAGE_YES;
    m_flLastSight = gpGlobals->curtime;
    m_flNextShot = m_flLastSight + ( m_bInterceptor ? 1.6f : 2.1f );
    m_bLeft = false;
    m_flBank = 0;
    SetThink( &CAbaddonCampaignDrone::FlightThink );
    SetNextThink( gpGlobals->curtime + .05f );
}

void CAbaddonCampaignDrone::Event_Killed( const CTakeDamageInfo &info )
{
    SetThink( NULL );
    CEffectData spark;
    spark.m_vOrigin = GetAbsOrigin();
    DispatchEffect( "cball_explode", spark );
    BaseClass::Event_Killed( info );
    UTIL_Remove( this );
}

void CAbaddonCampaignDrone::Fire( CHL2_Player *pilot, const Vector &aim, const Vector &right, const Vector &up )
{
    const float now = gpGlobals->curtime;
    if ( now < m_flNextShot )
        return;

    // Model-space sockets match the two GMod airframes in d6_drone_catalog.lua.
    const float side = m_bLeft ? -1.0f : 1.0f;
    const Vector muzzle = GetAbsOrigin() + ( m_bInterceptor ?
        aim * 16.4f + right * ( side * 12.3f ) - up * 3.1f :
        aim * 19.0f + right * ( side * 16.0f ) - up * 4.6f );
    trace_t cover;
    AbaddonTraceBolt( GetAbsOrigin(), muzzle, 2.0f, this, NULL, &cover );
    if ( cover.DidHit() )
        return;
    Vector shot = pilot->WorldSpaceCenter() - muzzle;
    if ( VectorNormalize( shot ) < 40.0f )
        return;

    const AbaddonBoltSpec pulse = { ABADDON_BOLT_KINETIC, 4, 0, 0, 1, 1600, 1.8f };
    const AbaddonBoltSpec arc = { ABADDON_BOLT_PLASMA, 6, 0, 0, 2, 1600, 1.8f };
    const float speed = m_bInterceptor ? 1100.0f : 1450.0f;
    if ( AbaddonLaunchBolt( this, muzzle, shot * speed, m_bInterceptor ? arc : pulse, 0 ) )
    {
        EmitSound( m_bInterceptor ? "Weapon_AR2.Single" : "Weapon_SMG1.Single" );
        m_bLeft = !m_bLeft;
        m_flNextShot = now + ( m_bInterceptor ? 1.65f : ( m_bLeft ? .18f : 1.8f ) );
    }
}

void CAbaddonCampaignDrone::FlightThink()
{
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetLocalPlayer() );
    const float now = gpGlobals->curtime;
    if ( !AbaddonCampaignEnabled() || !pilot || !pilot->IsAlive() || !IsInWorld() ||
         now - m_flLastSight > 15.0f )
    {
        UTIL_Remove( this );
        return;
    }

    SetNextThink( now + .05f );
    Vector aim = pilot->WorldSpaceCenter() - GetAbsOrigin();
    const float range = VectorNormalize( aim );
    if ( !AbaddonPilotInControl( pilot ) || range < 1 || range > 1800 )
    {
        SetAbsVelocity( vec3_origin );
        return;
    }

    trace_t sight;
    UTIL_TraceLine( GetAbsOrigin(), pilot->WorldSpaceCenter(), MASK_SHOT, this, COLLISION_GROUP_NONE, &sight );
    if ( sight.DidHit() && sight.m_pEnt != pilot )
    {
        SetAbsVelocity( GetAbsVelocity() * .85f );
        return;
    }

    m_flLastSight = now;
    const float phase = now * ( m_bInterceptor ? 1.5f : .85f ) + float( entindex() );
    const float strafe = sinf( phase );
    const float approach = clamp( ( range - ( m_bInterceptor ? 305.0f : 460.0f ) ) * 1.7f, -185.0f, 280.0f );
    QAngle facing;
    VectorAngles( aim, facing );
    Vector right, up;
    AngleVectors( facing, NULL, &right, &up );
    Vector desired = aim * approach + right * ( strafe * ( m_bInterceptor ? 215.0f : 90.0f ) );
    desired += up * ( 86.0f * cosf( phase * 1.4f ) + clamp( 70.0f + aim.z * range, -100.0f, 100.0f ) );

    // Look ahead with the collision hull; slide out of corners before impact.
    trace_t wall;
    UTIL_TraceHull( GetAbsOrigin(), GetAbsOrigin() + desired * .22f, WorldAlignMins(), WorldAlignMaxs(),
        MASK_NPCSOLID, this, COLLISION_GROUP_NPC, &wall );
    if ( wall.DidHit() && !wall.startsolid )
        desired += wall.plane.normal * ( 75.0f - DotProduct( desired, wall.plane.normal ) );
    SetAbsVelocity( GetAbsVelocity() * .77f + desired * .23f );

    m_flBank = Approach( strafe * ( m_bInterceptor ? 58.0f : 26.0f ), m_flBank, 6.0f );
    facing[ROLL] = m_flBank;
    AngleVectors( facing, NULL, &right, &up );
    // The studio meshes face local +Y. Apply the correction after banking.
    QAngle modelAngles;
    VectorAngles( right, up, modelAngles );
    SetAbsAngles( modelAngles );
    if ( range < 1350 )
        Fire( pilot, aim, right, up );
}

// Only retry on free, reachable volumes, outside level transitions and scripts.
static bool AbaddonDroneSite( CHL2_Player *pilot, const Vector &pos )
{
    const Vector hull( 26, 26, 20 );
    if ( enginetrace->PointOutsideWorld( pos ) || ( enginetrace->GetPointContents( pos ) & MASK_WATER ) )
        return false;
    trace_t path;
    UTIL_TraceHull( pilot->EyePosition(), pos, -hull, hull, MASK_NPCSOLID, pilot, COLLISION_GROUP_NPC, &path );
    if ( path.DidHit() )
        return false;
    const Vector margin( 96, 96, 96 );
    return !gEntList.FindEntityByClassnameWithin( NULL, "trigger_changelevel", pos - margin, pos + margin ) &&
        !gEntList.FindEntityByClassnameWithin( NULL, "trigger_transition", pos - margin, pos + margin ) &&
        !gEntList.FindEntityByClassnameWithin( NULL, "info_landmark", pos, 96.0f ) &&
        !gEntList.FindEntityByClassnameWithin( NULL, "scripted_sequence", pos, 96.0f );
}

bool CAbaddonCampaignDrone::Deploy( CHL2_Player *pilot, bool interceptor )
{
    if ( gEntList.NumberOfEdicts() >= MAX_EDICTS - 64 || g_AI_Manager.NumAIs() >= 250 )
        return false;
    int live = 0;
    CBaseEntity *ent = NULL;
    while ( ( ent = gEntList.FindEntityByClassname( ent, AbaddonDroneClass ) ) != NULL )
        if ( ent->IsAlive() && !ent->IsMarkedForDeletion() && ++live >= 3 )
            return false;

    const float offsets[] = { 24, -24, 0, 63, -63, 105, -105 };
    const float distances[] = { 510, 352, 234 };
    for ( int d = 0; d < ARRAYSIZE( distances ); ++d )
    {
        for ( int i = 0; i < ARRAYSIZE( offsets ); ++i )
        {
            Vector forward;
            const float yaw = pilot->EyeAngles().y + ( interceptor ? offsets[i] : -offsets[i] );
            AngleVectors( QAngle( 0, yaw, 0 ), &forward );
            const Vector pos = pilot->EyePosition() + forward * distances[d] + Vector( 0, 0, 52 - 24 * d );
            if ( !AbaddonDroneSite( pilot, pos ) )
                continue;
            CAbaddonCampaignDrone *drone = static_cast<CAbaddonCampaignDrone *>( CreateEntityByName( AbaddonDroneClass ) );
            if ( !drone )
                return false;
            drone->m_bInterceptor = interceptor;
            drone->SetAbsOrigin( pos );
            drone->SetAbsAngles( QAngle( 0, yaw + 90, 0 ) );
            if ( DispatchSpawn( drone ) != 0 )
                return false;
            drone->Activate();
            return true;
        }
    }
    return false;
}

static bool AbaddonDeployPatrol( CHL2_Player *pilot )
{
    if ( !CAbaddonCampaignDrone::Deploy( pilot, false ) )
        return false;
    // A narrow passage may have room for the lead ship alone.
    CAbaddonCampaignDrone::Deploy( pilot, true );
    return true;
}

// A server-only, map-local director preserves both the cooldown and the entry
// point over a save/load. CLogicalEntity does not travel through changelevel.
class CAbaddonDroneDirector : public CLogicalEntity
{
    DECLARE_CLASS( CAbaddonDroneDirector, CLogicalEntity );
    DECLARE_DATADESC();
public:
    void Spawn();
    void CheckWave();
    Vector m_vecEntry;
};

LINK_ENTITY_TO_CLASS( abaddon_drone_director, CAbaddonDroneDirector );
BEGIN_DATADESC( CAbaddonDroneDirector )
    DEFINE_FIELD( m_vecEntry, FIELD_POSITION_VECTOR ),
    DEFINE_THINKFUNC( CheckWave ),
END_DATADESC()

void CAbaddonDroneDirector::Spawn()
{
    BaseClass::Spawn();
    const bool arrival = !Q_stricmp( STRING( gpGlobals->mapname ), "d1_trainstation_01" );
    SetThink( &CAbaddonDroneDirector::CheckWave );
    SetNextThink( gpGlobals->curtime + ( arrival ? 30.0f : 10.0f ) );
}

void CAbaddonDroneDirector::CheckWave()
{
    if ( !AbaddonCampaignEnabled() )
    {
        UTIL_Remove( this );
        return;
    }
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetLocalPlayer() );
    if ( AbaddonPilotInControl( pilot ) && pilot->GetAbsOrigin().DistToSqr( m_vecEntry ) >= 256 * 256 &&
         !gEntList.FindEntityByClassname( NULL, AbaddonDroneClass ) && AbaddonDeployPatrol( pilot ) )
    {
        m_vecEntry = pilot->GetAbsOrigin();
        SetNextThink( gpGlobals->curtime + 60.0f );
    }
    else
    {
        SetNextThink( gpGlobals->curtime + 3.0f );
    }
}

static void AbaddonCampaignDronesThink( CHL2_Player *pilot )
{
    static CHandle<CAbaddonDroneDirector> director;
    if ( !AbaddonCampaignEnabled() || director || !AbaddonPilotInControl( pilot ) ||
         !Q_strnicmp( STRING( gpGlobals->mapname ), "d3_breen", 8 ) )
        return;
    // A restored director may already have a scheduled wave.
    director = static_cast<CAbaddonDroneDirector *>( gEntList.FindEntityByClassname( NULL, "abaddon_drone_director" ) );
    if ( !director )
    {
        director = static_cast<CAbaddonDroneDirector *>( CreateEntityByName( "abaddon_drone_director" ) );
        if ( director )
        {
            director->m_vecEntry = pilot->GetAbsOrigin();
            DispatchSpawn( director );
        }
    }
}

CON_COMMAND( d6_campaign_spawn, "Deploy a patrol or one campaign drone [interceptor|assault]" )
{
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetCommandClient() );
    if ( !pilot )
        return;
    if ( !AbaddonCampaignEnabled() || !AbaddonPilotInControl( pilot ) )
    {
        ClientPrint( pilot, HUD_PRINTCONSOLE, "Abaddon: campaign and player control required.\n" );
        return;
    }
    const bool patrol = args.ArgC() == 1;
    const bool interceptor = !patrol && !Q_stricmp( args[1], "interceptor" );
    if ( args.ArgC() > 2 || ( !patrol && !interceptor && Q_stricmp( args[1], "assault" ) ) )
    {
        ClientPrint( pilot, HUD_PRINTCONSOLE, "Usage: d6_campaign_spawn [interceptor|assault]\n" );
        return;
    }
    const bool spawned = patrol ? AbaddonDeployPatrol( pilot ) : CAbaddonCampaignDrone::Deploy( pilot, interceptor );
    ClientPrint( pilot, HUD_PRINTCONSOLE, spawned ? "Abaddon: deployment successful.\n" :
        "Abaddon: no safe site or drone cap reached.\n" );
}

#endif
