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
    UTIL_PrecacheOther( "abaddon_hopper" );
    UTIL_PrecacheOther( "abaddon_spider_compact" );
    UTIL_PrecacheOther( "abaddon_spider_heavy" );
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
    spark.m_vStart = GetAbsVelocity();
    DispatchEffect( "AbaddonBreakup", spark );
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
static bool AbaddonDroneSite( CHL2_Player *pilot, const Vector &pos, const Vector &hull, bool sweep = false )
{
    if ( enginetrace->PointOutsideWorld( pos ) || ( enginetrace->GetPointContents( pos ) & MASK_WATER ) )
        return false;
    trace_t path;
    if ( !sweep )
    {
        UTIL_TraceLine( pilot->EyePosition(), pos, MASK_NPCSOLID, pilot, COLLISION_GROUP_NPC, &path );
        if ( path.DidHit() )
            return false;
    }
    const Vector start = sweep ? pilot->EyePosition() : pos;
    UTIL_TraceHull( start, pos, -hull, hull, MASK_NPCSOLID, pilot, COLLISION_GROUP_NPC, &path );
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
            if ( !AbaddonDroneSite( pilot, pos, Vector(26,26,20), true ) )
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

namespace abaddon_encounter
{
enum Stage { SWARM, ENFORCER, ARC, HOPPER, SPIDER, HEAVY, STAGES };
static const char *const names[] = { "swarm", "enforcer", "arc", "hopper", "spider", "heavy" };
static const char *const titles[] = { "Swarm", "Enforcer", "Arc", "Hopper", "Spider", "Heavy Spider" };

static bool Arena()
{
    return gpGlobals->maxClients == 1 && ( !Q_stricmp( STRING( gpGlobals->mapname ), "d6_reactor_escape" ) ||
        FStrEq( STRING( gpGlobals->mapname ), "d6_geo_reactor" ) ||
        FStrEq( STRING( gpGlobals->mapname ), "d6_geo_bsp_reactor_escape" ) );
}

static bool Coast()
{
    return AbaddonCampaignEnabled() && !Q_strnicmp( STRING( gpGlobals->mapname ), "d2_coast_", 9 );
}

static bool Allowed()
{
    const char *map = STRING( gpGlobals->mapname );
    return Arena() || ( AbaddonCampaignEnabled() && ( Coast() ||
        !Q_strnicmp( map, "d1_canals_", 10 ) || !Q_strnicmp( map, "d3_c17_", 7 ) ) );
}

static CBaseEntity *Airframe( CHL2_Player *pilot, int role, const char *anchor, int slot )
{
    const abaddon_enemy::Airframe &frame = abaddon_enemy::aircraft[role];
    const Vector hull( frame.radius + 3, frame.radius + 3, frame.height + 3 );
    Vector pos;
    if ( Arena() )
    {
        CBaseEntity *mark = gEntList.FindEntityByName( NULL, anchor );
        if ( !mark ) return NULL;
        pos = mark->GetAbsOrigin();
        trace_t site;
        UTIL_TraceHull( pos, pos, -hull, hull, MASK_NPCSOLID, NULL, COLLISION_GROUP_NPC, &site );
        if ( site.DidHit() || pilot->WorldSpaceCenter().DistToSqr(pos) < 160*160 ) return NULL;
    }
    else
    {
        const float offsets[] = { 0, -32, 32, -68, 68, 110, -110 };
        bool clear = false;
        for ( int i = 0; i < ARRAYSIZE(offsets); ++i )
        {
            Vector forward;
            AngleVectors( QAngle(0, pilot->EyeAngles().y + offsets[(i + slot) % ARRAYSIZE(offsets)], 0), &forward );
            pos = pilot->EyePosition() + forward * (role == abaddon_enemy::INTERCEPTOR ? 460 : 720)
                + Vector(0,0, (slot & 1) ? 96 : 170);
            if ( AbaddonDroneSite( pilot, pos, hull ) ) { clear = true; break; }
        }
        if ( !clear ) return NULL;
    }
    QAngle facing;
    VectorAngles( pilot->WorldSpaceCenter() - pos, facing );
    CBaseEntity *npc = CreateEntityByName( abaddon_enemy::npcClass[role] );
    if ( !npc ) return NULL;
    npc->KeyValue( "abaddonsquad", "abaddon_campaign_wave" );
    npc->SetAbsOrigin( pos );
    npc->SetAbsAngles( facing );
    if ( DispatchSpawn(npc) != 0 ) return NULL;
    npc->Activate();
    return npc;
}

static CBaseEntity *Machine( CHL2_Player *pilot, int stage )
{
    const bool hopper = stage == HOPPER;
    const bool heavy = stage == HEAVY;
    const char *name = hopper ? "abaddon_hopper" : heavy ? "abaddon_spider_heavy" : "abaddon_spider_compact";
    // The full-size outdoor mesh is 915 units tall. This mobile encounter uses
    // the same rig at 32% and reserves the entire leap column before spawning.
    const float radius = hopper ? 152.0f : heavy ? 39.0f : 29.0f;
    const float height = hopper ? 420.0f : radius;
    const Vector mins(-radius,-radius,hopper ? 2 : -radius), maxs(radius,radius,height);
    const float offsets[] = { 0, 40, -40, 80, -80, 120, -120, 180 };
    for ( int i = 0; i < ARRAYSIZE(offsets); ++i )
    {
        Vector forward;
        const float yaw = pilot->EyeAngles().y + offsets[i];
        AngleVectors( QAngle(0,yaw,0), &forward );
        const Vector from = pilot->EyePosition() + forward*(hopper ? 730 : 460) + Vector(0,0,48);
        trace_t floor;
        UTIL_TraceLine( from, from - Vector(0,0,1000), MASK_NPCSOLID_BRUSHONLY, pilot, COLLISION_GROUP_NONE, &floor );
        if ( !floor.DidHitWorld() || floor.startsolid || floor.plane.normal.z < .95f ) continue;
        const Vector pos = floor.endpos + Vector(0,0, hopper ? 1 : heavy ? 52 : 43);
        if ( !AbaddonDroneSite(pilot, pos + Vector(0,0,hopper ? 128 : 0), Vector(26,26,20)) ||
             (enginetrace->GetPointContents(pos) & MASK_WATER) ) continue;
        trace_t solid;
        UTIL_TraceHull( pos, pos, mins, maxs, MASK_NPCSOLID, NULL, COLLISION_GROUP_NONE, &solid );
        if ( solid.DidHit() ) continue;
        if ( hopper )
        {
            int foot = 0;
            for ( ; foot < 4; ++foot )
            {
                const Vector pad = pos + Vector(foot & 1 ? 108 : -108, foot & 2 ? 110 : -110, 14);
                trace_t contact;
                UTIL_TraceLine( pad, pad - Vector(0,0,32), MASK_NPCSOLID_BRUSHONLY, pilot, COLLISION_GROUP_NONE, &contact );
                if ( !contact.DidHitWorld() || contact.startsolid || contact.plane.normal.z < .88f ) break;
            }
            if ( foot < 4 ) continue;
        }
        CBaseEntity *actor = CreateEntityByName( name );
        if ( !actor ) return NULL;
        if ( hopper ) actor->KeyValue( "modelscale", "0.32" );
        actor->SetAbsOrigin( pos );
        actor->SetAbsAngles( QAngle(0,yaw + 180,0) );
        if ( DispatchSpawn(actor) != 0 ) return NULL;
        if ( actor->m_takedamage == DAMAGE_NO ) { UTIL_Remove(actor); continue; }
        actor->Activate();
        return actor;
    }
    return NULL;
}
}

// One map-local scheduler owns the old patrol timer, the optional arena sequence
// and its escorts. Only the handles saved here can be retired by the director.
class CAbaddonDroneDirector : public CLogicalEntity
{
    DECLARE_CLASS( CAbaddonDroneDirector, CLogicalEntity );
    DECLARE_DATADESC();
public:
    void Spawn();
    void CheckWave();
    bool Start( CHL2_Player *pilot, int requested );
    bool Occupied() const { return m_bInCombat || gpGlobals->curtime < m_flNextStage; }
    Vector m_vecEntry;
private:
    void Retire();
    EHANDLE m_hActors[5];
    int m_iNextStage;
    bool m_bInCombat;
    float m_flNextStage, m_flNextPatrol;
};

LINK_ENTITY_TO_CLASS( abaddon_drone_director, CAbaddonDroneDirector );
BEGIN_DATADESC( CAbaddonDroneDirector )
    DEFINE_FIELD( m_vecEntry, FIELD_POSITION_VECTOR ),
    DEFINE_ARRAY( m_hActors, FIELD_EHANDLE, 5 ),
    DEFINE_FIELD( m_iNextStage, FIELD_INTEGER ),
    DEFINE_FIELD( m_bInCombat, FIELD_BOOLEAN ),
    DEFINE_FIELD( m_flNextStage, FIELD_TIME ),
    DEFINE_FIELD( m_flNextPatrol, FIELD_TIME ),
    DEFINE_THINKFUNC( CheckWave ),
END_DATADESC()

void CAbaddonDroneDirector::Spawn()
{
    BaseClass::Spawn();
    const bool arrival = !Q_stricmp( STRING( gpGlobals->mapname ), "d1_trainstation_01" );
    m_flNextPatrol = gpGlobals->curtime + ( arrival ? 30.0f : 10.0f );
    SetThink( &CAbaddonDroneDirector::CheckWave );
    SetNextThink( gpGlobals->curtime + .25f );
}

void CAbaddonDroneDirector::Retire()
{
    for ( int i = 0; i < ARRAYSIZE(m_hActors); ++i )
    {
        if ( m_hActors[i] && m_hActors[i]->IsAlive() ) UTIL_Remove( m_hActors[i] );
        m_hActors[i] = NULL;
    }
    m_bInCombat = false;
}

bool CAbaddonDroneDirector::Start( CHL2_Player *pilot, int requested )
{
    using namespace abaddon_encounter;
    if ( !Allowed() || !AbaddonPilotInControl(pilot) || Occupied() ||
         gEntList.FindEntityByClassname(NULL, AbaddonDroneClass) ||
         gEntList.NumberOfEdicts() >= MAX_EDICTS - 86 || g_AI_Manager.NumAIs() >= 245 )
        return false;
    m_flNextStage = gpGlobals->curtime + 1.0f;
    const int stage = requested < 0 ? m_iNextStage % ( (Coast() || Arena()) ? STAGES : HOPPER ) : requested;
    int actual = stage;
    if ( stage == SWARM )
    {
        const int count = Arena() ? 5 : 3;
        for ( int i = 0; i < count; ++i )
        {
            char marker[32];
            Q_snprintf( marker, sizeof(marker), "d6_swarm_%d", i+1 );
            m_hActors[i] = Airframe( pilot, abaddon_enemy::INTERCEPTOR, marker, i );
        }
    }
    else if ( stage == ENFORCER || stage == ARC )
    {
        const bool arc = stage == ARC;
        m_hActors[0] = Airframe( pilot, arc ? abaddon_enemy::ARC : abaddon_enemy::ENFORCER,
            arc ? "d6_arc_boss" : "d6_enforcer_boss", 0 );
        if ( !m_hActors[0] ) return false;
        m_hActors[1] = Airframe( pilot, abaddon_enemy::INTERCEPTOR, arc ? "d6_arc_support" : "d6_enforcer_support", 1 );
    }
    else if ( Coast() || Arena() )
    {
        m_hActors[0] = Machine( pilot, stage );
        if ( !m_hActors[0] && requested < 0 && stage == HOPPER )
        {
            actual = HEAVY;
            m_hActors[0] = Machine( pilot, actual );
        }
    }
    for ( int i = 0; i < ARRAYSIZE(m_hActors); ++i )
        if ( m_hActors[i] ) m_bInCombat = true;
    if ( !m_bInCombat ) return false;
    m_iNextStage = stage + 1;
    m_vecEntry = pilot->GetAbsOrigin();
    AbaddonSyncCampaignSupports( pilot, true );
    ClientPrint( pilot, HUD_PRINTCENTER, titles[actual] );
    return true;
}

void CAbaddonDroneDirector::CheckWave()
{
    using namespace abaddon_encounter;
    const float now = gpGlobals->curtime;
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetLocalPlayer() );
    if ( !AbaddonCampaignEnabled() && !Arena() )
    {
        Retire();
        AbaddonSyncCampaignSupports( pilot, false );
        UTIL_Remove( this );
        return;
    }
    SetNextThink( now + .25f );
    const bool control = AbaddonPilotInControl(pilot);
    if ( m_bInCombat )
    {
        bool living = false;
        for ( int i = 0; i < ARRAYSIZE(m_hActors); ++i )
            if ( m_hActors[i] && m_hActors[i]->IsAlive() && !m_hActors[i]->IsMarkedForDeletion() )
                living = true;
        if ( living && ( Arena() || ( pilot && pilot->IsAlive() && !pilot->IsInAVehicle() &&
             !pilot->IsPlayerLockedInPlace() && pilot->GetAbsOrigin().DistToSqr(m_vecEntry) < 2600*2600 ) ) )
        {
            AbaddonSyncCampaignSupports( pilot, control );
            return;
        }
        Retire();
        AbaddonSyncCampaignSupports( pilot, false );
        m_flNextStage = now + 2.0f;
        m_flNextPatrol = now + 60.0f;
    }
    // Fly independently in free sections. The fire-control allowlist excludes
    // story NPCs. Returning to a vehicle or scripted scene hides the wing.
    AbaddonSyncCampaignSupports( pilot, control && pilot->IsAbaddonFlightEnabled() && Allowed() );
    if ( !control || Occupied() ) return;
    if ( Arena() )
    {
        // Cross the authored hall thresholds to start. A cleared wave never
        // overlaps the following boss. F6 also requests the next wave early.
        if ( m_iNextStage > ARC ) return;
        CBaseEntity *entry = gEntList.FindEntityByName( NULL, m_iNextStage == ARC ? "d6_guard_enter" : "d6_swarm_enter" );
        if ( entry && pilot->GetAbsOrigin().x >= entry->GetAbsOrigin().x - 128 )
            Start( pilot, -1 );
        return;
    }
    if ( now < m_flNextPatrol ) return;
    m_flNextPatrol = now + 3.0f;
    if ( pilot->GetAbsOrigin().DistToSqr( m_vecEntry ) >= 256*256 &&
         !gEntList.FindEntityByClassname( NULL, AbaddonDroneClass ) && AbaddonDeployPatrol( pilot ) )
    {
        m_vecEntry = pilot->GetAbsOrigin();
        m_flNextPatrol = now + 60.0f;
    }
}

static CAbaddonDroneDirector *AbaddonCampaignDirector( CHL2_Player *pilot )
{
    static CHandle<CAbaddonDroneDirector> director;
    if ( !( AbaddonCampaignEnabled() || abaddon_encounter::Arena() ) || !AbaddonPilotInControl( pilot ) ||
         !Q_strnicmp( STRING( gpGlobals->mapname ), "d3_breen", 8 ) )
        return NULL;
    if ( director ) return director;
    director = static_cast<CAbaddonDroneDirector *>( gEntList.FindEntityByClassname( NULL, "abaddon_drone_director" ) );
    if ( !director )
    {
        director = static_cast<CAbaddonDroneDirector *>( CreateEntityByName( "abaddon_drone_director" ) );
        if ( director )
        {
            director->m_vecEntry = pilot->GetAbsOrigin();
            if ( DispatchSpawn( director ) != 0 ) director = NULL;
        }
    }
    return director;
}

static void AbaddonCampaignDronesThink( CHL2_Player *pilot )
{
    AbaddonCampaignDirector( pilot );
}

CON_COMMAND( d6_campaign_encounter, "Start the next safe encounter [swarm|enforcer|arc|hopper|spider|heavy]" )
{
    using namespace abaddon_encounter;
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetCommandClient() );
    if ( !pilot ) return;
    int requested = -1;
    if ( args.ArgC() > 1 )
    {
        for ( int i = 0; i < STAGES; ++i )
            if ( !Q_stricmp( args[1], names[i] ) ) requested = i;
        if ( requested < 0 || args.ArgC() != 2 ) return;
    }
    CAbaddonDroneDirector *director = AbaddonCampaignDirector( pilot );
    if ( !director || !director->Start( pilot, requested ) )
        ClientPrint( pilot, HUD_PRINTCENTER, "#Ab_EncounterBlocked" );
}

CON_COMMAND( d6_campaign_spawn, "Deploy a patrol or one campaign drone [interceptor|assault]" )
{
    CHL2_Player *pilot = dynamic_cast<CHL2_Player *>( UTIL_GetCommandClient() );
    if ( !pilot )
        return;
    CAbaddonDroneDirector *director = AbaddonCampaignDirector( pilot );
    if ( !AbaddonCampaignEnabled() || !director || director->Occupied() )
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
