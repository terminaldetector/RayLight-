#ifndef ABADDON_SUPPORT_SERVER_H
#define ABADDON_SUPPORT_SERVER_H

// Definitions are included once by hl2_player.cpp after the swept bolt spawner.
#include "abaddon_support_api.h"
#include "ai_basenpc.h"
#include "collisionutils.h"
#include "Sprite.h"

enum AbaddonSupportRole { ABADDON_PRISM, ABADDON_SCREEN, ABADDON_FANG, ABADDON_SUPPORT_COUNT };

struct AbaddonSupportProfile
{
    const char *name;
    const char *model;
    float scale;
    Color light;
};

static const AbaddonSupportProfile g_AbaddonSupportProfiles[ABADDON_SUPPORT_COUNT] =
{
    { "prism", "models/drmd/support_reflector.mdl", 1.0f, Color( 113, 224, 245 ) },
    { "screen", "models/drmd/mount_field.mdl", 1.12f, Color( 100, 155, 238 ) },
    { "fang", "models/drmd/interceptor.mdl", .48f, Color( 244, 191, 92 ) }
};

static const char *const AbaddonSupportGlow = "sprites/glow01.vmt";
static const float AbaddonSupportRange = 1050.0f;
static ConVar abaddon_support_trace( "abaddon_support_trace", "0", FCVAR_NONE, "Log native escort combat and receiver contacts" );

static bool AbaddonSupportPilotAvailable( CHL2_Player *pilot )
{
    return gpGlobals->maxClients == 1 && pilot && pilot == UTIL_GetLocalPlayer() &&
        pilot->IsAlive() && !pilot->IsObserver() && !pilot->IsInAVehicle() &&
        !pilot->GetMoveParent() && !pilot->GetUseEntity() && pilot->GetMoveType() == MOVETYPE_WALK &&
        !( pilot->GetFlags() & ( FL_FROZEN | FL_ONTRAIN ) );
}

bool AbaddonSupportCanDamage( CBaseEntity *attacker, CBaseEntity *target )
{
    if ( !attacker || !attacker->IsPlayer() || !target || !target->IsAlive() || target->m_takedamage == DAMAGE_NO ||
        target->IsMarkedForDeletion() || target->GetOwnerEntity() == attacker ||
        ( target->GetFlags() & FL_NOTARGET ) )
        return false;

    // Only opt-in Abaddon encounter actors can be automated targets. Stock HL2
    // actors retain every campaign relationship, even if currently hostile.
    if ( target->ClassMatches( "abaddon_hopper" ) || target->ClassMatches( "abaddon_spider_compact" ) ||
        target->ClassMatches( "abaddon_spider_heavy" ) )
        return target->GetOwnerEntity() == NULL;

    if ( !target->ClassMatches( "npc_abaddon_drone" ) &&
        !target->ClassMatches( "npc_abaddon_interceptor" ) &&
        !target->ClassMatches( "npc_abaddon_enforcer" ) &&
        !target->ClassMatches( "npc_abaddon_arc_elite" ) )
        return false;

    CAI_BaseNPC *npc = target->MyNPCPointer();
    return npc && !npc->IsInAScript() && npc->IRelationType( attacker ) == D_HT;
}

class CAbaddonSupport : public CBaseAnimating
{
    DECLARE_CLASS( CAbaddonSupport, CBaseAnimating );
    DECLARE_DATADESC();

public:
    CAbaddonSupport();
    void Precache();
    void Spawn();
    void OnRestore();
    void UpdateOnRemove();
    int ObjectCaps() { return BaseClass::ObjectCaps() & ~FCAP_ACROSS_TRANSITION; }

    void SetRole( AbaddonSupportRole role ) { m_iRole = role; }
    int Role() const { return m_iRole; }
    void SetEncounterActive( bool active );
    bool IsEncounterActive() const { return m_bActive; }
    bool IsAvailable( CHL2_Player *pilot );
    bool Redirect( CHL2_Player *pilot, const Vector &from, const Vector &end, float boltRadius,
        Vector &position, Vector &velocity, float &fraction );
    bool Screen( CHL2_Player *pilot, const Vector &from, const Vector &end, float boltRadius,
        const Vector &velocity, float &fraction );
    void PrintStatus( CHL2_Player *pilot ) const;

private:
    void SupportThink();
    void ChangePresence( bool visible );
    void MoveAndFace( CHL2_Player *pilot, const Vector &destination, const Vector &direction, float seconds );
    Vector Home( CHL2_Player *pilot, float now ) const;
    Vector Receptor();
    CBaseEntity *FindTarget( CHL2_Player *pilot, const Vector &origin, float range );
    bool ClearShot( CHL2_Player *pilot, CBaseEntity *target, const Vector &origin );
    void Fire( CHL2_Player *pilot, CBaseEntity *target, float damage, float speed );
    void Flash();

    CHandle< CSprite > m_hLight;
    EHANDLE m_hTarget;
    int m_iRole, m_iReadyShots, m_iCells, m_iRedirects, m_iShots, m_iBlocks;
    float m_flLastThink, m_flNextScan, m_flNextShot, m_flNextSortie, m_flSortieEnd;
    float m_flReflectUntil, m_flReflectReady, m_flFlashUntil;
    bool m_bReturning, m_bActive, m_bPlaced, m_bVisible;
};

LINK_ENTITY_TO_CLASS( abaddon_support, CAbaddonSupport );

BEGIN_DATADESC( CAbaddonSupport )
    DEFINE_THINKFUNC( SupportThink ),
    DEFINE_FIELD( m_hLight, FIELD_EHANDLE ),
    DEFINE_FIELD( m_hTarget, FIELD_EHANDLE ),
    DEFINE_FIELD( m_iRole, FIELD_INTEGER ),
    DEFINE_FIELD( m_iReadyShots, FIELD_INTEGER ),
    DEFINE_FIELD( m_iCells, FIELD_INTEGER ),
    DEFINE_FIELD( m_iRedirects, FIELD_INTEGER ),
    DEFINE_FIELD( m_iShots, FIELD_INTEGER ),
    DEFINE_FIELD( m_iBlocks, FIELD_INTEGER ),
    DEFINE_FIELD( m_flLastThink, FIELD_TIME ),
    DEFINE_FIELD( m_flNextScan, FIELD_TIME ),
    DEFINE_FIELD( m_flNextShot, FIELD_TIME ),
    DEFINE_FIELD( m_flNextSortie, FIELD_TIME ),
    DEFINE_FIELD( m_flSortieEnd, FIELD_TIME ),
    DEFINE_FIELD( m_flReflectUntil, FIELD_TIME ),
    DEFINE_FIELD( m_flReflectReady, FIELD_TIME ),
    DEFINE_FIELD( m_flFlashUntil, FIELD_TIME ),
    DEFINE_FIELD( m_bReturning, FIELD_BOOLEAN ),
END_DATADESC()

static CHandle< CAbaddonSupport > g_AbaddonWing[ABADDON_SUPPORT_COUNT];

bool AbaddonSupportBoltMayDamage( CBaseEntity *attacker, CBaseEntity *target )
{
    CHL2_Player *pilot = dynamic_cast< CHL2_Player * >( attacker );
    if ( !AbaddonSupportPilotAvailable( pilot ) || !AbaddonSupportCanDamage( attacker, target ) )
        return false;
    for ( int role = 0; role < ABADDON_SUPPORT_COUNT; ++role )
        if ( g_AbaddonWing[role] && g_AbaddonWing[role]->GetOwnerEntity() == pilot &&
            g_AbaddonWing[role]->IsEncounterActive() )
            return true;
    return false;
}

CAbaddonSupport::CAbaddonSupport() :
    m_iRole( ABADDON_PRISM ), m_iReadyShots( 0 ), m_iCells( 6 ), m_iRedirects( 0 ), m_iShots( 0 ), m_iBlocks( 0 ),
    m_flLastThink( 0 ), m_flNextScan( 0 ), m_flNextShot( 0 ), m_flNextSortie( 0 ), m_flSortieEnd( 0 ),
    m_flReflectUntil( 0 ), m_flReflectReady( 0 ), m_flFlashUntil( 0 ),
    m_bReturning( false ), m_bActive( false ), m_bPlaced( false ), m_bVisible( false )
{
}

void CAbaddonSupport::Precache()
{
    BaseClass::Precache();
    for ( int i = 0; i < ABADDON_SUPPORT_COUNT; ++i )
        PrecacheModel( g_AbaddonSupportProfiles[i].model );
    PrecacheModel( AbaddonSupportGlow );
    PrecacheScriptSound( "Weapon_AR2.Single" );
    PrecacheScriptSound( "Weapon_SMG1.Single" );
}

void CAbaddonSupport::Spawn()
{
    Precache();
    BaseClass::Spawn();
    const AbaddonSupportProfile &profile = g_AbaddonSupportProfiles[m_iRole];
    SetModel( profile.model );
    SetModelScale( profile.scale );
    SetMoveType( MOVETYPE_NONE );
    SetSolid( SOLID_NONE );
    AddEffects( EF_NOSHADOW | EF_NODRAW );
    m_hLight = CSprite::SpriteCreate( AbaddonSupportGlow, GetAbsOrigin(), false );
    if ( m_hLight )
    {
        m_hLight->FollowEntity( this );
        m_hLight->SetTransparency( kRenderTransAdd, profile.light.r(), profile.light.g(), profile.light.b(), 118, kRenderFxNone );
        m_hLight->SetScale( m_iRole == ABADDON_SCREEN ? .27f : .18f );
        m_hLight->TurnOff();
    }
    m_flLastThink = gpGlobals->curtime;
    SetThink( &CAbaddonSupport::SupportThink );
    SetNextThink( gpGlobals->curtime + .04f );
}

void CAbaddonSupport::OnRestore()
{
    BaseClass::OnRestore();
    // Reuse the saved attachment, charges and cooldown after the director
    // confirms the encounter, even when reloading in the same process.
    m_bActive = m_bPlaced = false;
    m_bVisible = true;
    ChangePresence( false );
}

void CAbaddonSupport::UpdateOnRemove()
{
    if ( m_hLight )
        UTIL_Remove( m_hLight );
    BaseClass::UpdateOnRemove();
}

void CAbaddonSupport::ChangePresence( bool visible )
{
    if ( m_bVisible == visible )
        return;
    m_bVisible = visible;
    if ( visible )
    {
        RemoveEffects( EF_NODRAW );
        if ( m_hLight ) m_hLight->TurnOn();
    }
    else
    {
        AddEffects( EF_NODRAW );
        if ( m_hLight ) m_hLight->TurnOff();
    }
}

void CAbaddonSupport::SetEncounterActive( bool active )
{
    if ( m_bActive == active )
        return;
    m_bActive = active;
    if ( !active )
    {
        m_bPlaced = false;
        m_hTarget = NULL;
        m_iReadyShots = 0;
        m_bReturning = false;
        ChangePresence( false );
    }
    SetNextThink( gpGlobals->curtime + .04f );
}

bool CAbaddonSupport::IsAvailable( CHL2_Player *pilot )
{
    return m_bActive && m_bVisible && GetOwnerEntity() == pilot &&
        AbaddonSupportPilotAvailable( pilot ) && !IsMarkedForDeletion();
}

static bool SupportTrace( const Vector &from, const Vector &to, float radius,
    const CBaseEntity *owner, const CBaseEntity *support, CBaseEntity *target, unsigned int mask, trace_t &trace )
{
    CTraceFilterSkipTwoEntities filter( owner, support, COLLISION_GROUP_NONE );
    const Vector bounds( radius, radius, radius );
    UTIL_TraceHull( from, to, -bounds, bounds, mask, &filter, &trace );
    return !trace.startsolid && !trace.allsolid && ( !trace.DidHit() || ( target && trace.m_pEnt == target ) );
}

Vector CAbaddonSupport::Home( CHL2_Player *pilot, float now ) const
{
    const Vector center = pilot->WorldSpaceCenter();
    if ( m_iRole == ABADDON_SCREEN )
    {
        Vector forward;
        AngleVectors( pilot->EyeAngles(), &forward );
        return center + forward * 66 + Vector( 0, 0, 10 );
    }
    const float phase = now * (m_iRole == ABADDON_PRISM ? 1.20f : 1.55f);
    const float side = m_iRole == ABADDON_PRISM ? -1.0f : 1.0f;
    return center + Vector( 17 + 17 * sinf( phase ), side * (55 + 12 * cosf( phase )), 30 + 8 * sinf( phase * .71f ) );
}

void CAbaddonSupport::MoveAndFace( CHL2_Player *pilot, const Vector &destination, const Vector &direction, float seconds )
{
    const Vector center = pilot->WorldSpaceCenter();
    trace_t trace;
    if ( !m_bPlaced || GetAbsOrigin().DistToSqr( center ) > Square( 850.0f ) )
    {
        const Vector home = Home( pilot, gpGlobals->curtime );
        SupportTrace( center, home, 10, pilot, this, NULL, MASK_SOLID, trace );
        m_bPlaced = !trace.startsolid && !trace.allsolid && trace.endpos.DistToSqr( center ) >= Square( 26.0f );
        if ( m_bPlaced )
            UTIL_SetOrigin( this, trace.endpos );
        ChangePresence( m_bPlaced );
    }
    if ( !m_bPlaced )
        return;

    const Vector origin = GetAbsOrigin();
    Vector delta = destination - origin;
    const float distance = VectorNormalize( delta );
    const float speed = clamp( pilot->GetAbsVelocity().Length() + 230.0f, 340.0f, 2550.0f );
    const Vector next = origin + delta * MIN( distance, speed * seconds );
    SupportTrace( origin, next, 10, pilot, this, NULL, MASK_SOLID, trace );
    if ( !trace.startsolid && !trace.allsolid )
        UTIL_SetOrigin( this, trace.endpos );
    if ( direction.LengthSqr() > 1 )
    {
        QAngle angle;
        VectorAngles( direction, angle );
        SetAbsAngles( angle );
    }
    SetSimulationTime( gpGlobals->curtime );
}

Vector CAbaddonSupport::Receptor()
{
    Vector origin;
    QAngle angle;
    if ( m_iRole == ABADDON_PRISM && GetAttachment( "receptor", origin, angle ) )
        return origin;
    return GetAbsOrigin();
}

bool CAbaddonSupport::ClearShot( CHL2_Player *pilot, CBaseEntity *target, const Vector &origin )
{
    trace_t trace;
    return AbaddonSupportCanDamage( pilot, target ) &&
        SupportTrace( origin, target->BodyTarget( origin, false ), 2, pilot, this, target, MASK_SHOT_HULL, trace );
}

CBaseEntity *CAbaddonSupport::FindTarget( CHL2_Player *pilot, const Vector &origin, float range )
{
    CBaseEntity *best = NULL;
    float nearest = Square( range );
    for ( CEntitySphereQuery sphere( origin, range ); CBaseEntity *ent = sphere.GetCurrentEntity(); sphere.NextEntity() )
    {
        const float distance = ent->WorldSpaceCenter().DistToSqr( origin );
        if ( distance < nearest && ClearShot( pilot, ent, origin ) )
        {
            nearest = distance;
            best = ent;
        }
    }
    return best;
}

void CAbaddonSupport::Flash()
{
    m_flFlashUntil = gpGlobals->curtime + .20f;
    if ( m_hLight ) m_hLight->SetBrightness( 255 );
}

void CAbaddonSupport::Fire( CHL2_Player *pilot, CBaseEntity *target, float damage, float speed )
{
    const Vector socket = Receptor();
    if ( !ClearShot( pilot, target, socket ) )
        return;
    Vector velocity = target->BodyTarget( socket, false ) - socket;
    if ( VectorNormalize( velocity ) < 1 )
        return;
    const AbaddonBoltSpec spec = { ABADDON_BOLT_KINETIC, damage, 0, 0, 2, AbaddonSupportRange + 100, 1.4f };
    if ( !AbaddonLaunchBolt( pilot, socket, velocity * speed, spec, 0, true ) )
        return;
    ++m_iShots;
    Flash();
    EmitSound( m_iRole == ABADDON_FANG ? "Weapon_SMG1.Single" : "Weapon_AR2.Single" );
    if ( abaddon_support_trace.GetBool() )
        Msg( "ABADDON_SUPPORT shot role=%s target=%s owner=%d\n",
            g_AbaddonSupportProfiles[m_iRole].name, target->GetClassname(), pilot->entindex() );
}

void CAbaddonSupport::SupportThink()
{
    const float now = gpGlobals->curtime;
    const float step = clamp( now - m_flLastThink, 0.0f, .08f );
    m_flLastThink = now;
    SetNextThink( now + (m_bActive ? .04f : .18f) );
    CHL2_Player *pilot = dynamic_cast< CHL2_Player * >( GetOwnerEntity() );
    if ( !pilot )
    {
        UTIL_Remove( this );
        return;
    }
    if ( !m_bActive || !AbaddonSupportPilotAvailable( pilot ) )
    {
        m_bPlaced = false;
        ChangePresence( false );
        return;
    }
    if ( m_hLight && m_flFlashUntil > 0 && now >= m_flFlashUntil )
    {
        m_hLight->SetBrightness( 118, .10f );
        m_flFlashUntil = 0;
    }

    const Vector home = Home( pilot, now );
    Vector direction;
    AngleVectors( pilot->EyeAngles(), &direction );
    direction *= 100;
    Vector destination = home;
    if ( m_iRole == ABADDON_SCREEN )
    {
        MoveAndFace( pilot, destination, direction, step );
        return;
    }

    const Vector origin = GetAbsOrigin();
    CBaseEntity *target = m_hTarget.Get();
    if ( now >= m_flNextScan && !m_bReturning )
    {
        m_flNextScan = now + .18f;
        if ( m_iRole == ABADDON_PRISM || ( m_iReadyShots == 0 && now >= m_flNextSortie ) )
        {
            target = FindTarget( pilot, origin, AbaddonSupportRange );
            m_hTarget = target;
            if ( target && m_iRole == ABADDON_FANG )
            {
                m_iReadyShots = 4;
                m_flSortieEnd = now + 2.4f;
                m_flNextSortie = now + 6.0f;
            }
        }
    }
    if ( m_iRole == ABADDON_FANG && m_iReadyShots > 0 &&
        ( now >= m_flSortieEnd || !AbaddonSupportCanDamage( pilot, target ) ||
          target->WorldSpaceCenter().DistToSqr( pilot->WorldSpaceCenter() ) > Square( 1500.0f ) ) )
    {
        m_iReadyShots = 0;
        m_bReturning = true;
    }
    if ( m_bReturning )
    {
        m_hTarget = NULL;
        target = NULL;
        if ( origin.DistToSqr( home ) < Square( 38.0f ) )
            m_bReturning = false;
    }
    if ( AbaddonSupportCanDamage( pilot, target ) )
    {
        direction = target->BodyTarget( origin, false ) - origin;
        if ( m_iRole == ABADDON_FANG && m_iReadyShots > 0 && direction.LengthSqr() > Square( 470.0f ) )
        {
            Vector approach = direction;
            VectorNormalize( approach );
            destination = origin + approach * 90;
        }
    }
    MoveAndFace( pilot, destination, direction, step );

    if ( !m_bVisible || now < m_flNextShot || !AbaddonSupportCanDamage( pilot, target ) )
        return;
    if ( m_iRole == ABADDON_PRISM )
    {
        m_flNextShot = now + 1.05f;
        Fire( pilot, target, 4, 1450 );
    }
    else if ( m_iReadyShots > 0 && GetAbsOrigin().DistToSqr( target->WorldSpaceCenter() ) <= Square( 660.0f ) &&
        ClearShot( pilot, target, GetAbsOrigin() ) )
    {
        m_flNextShot = now + .19f;
        Fire( pilot, target, 9, 1700 );
        if ( --m_iReadyShots == 0 )
            m_bReturning = true;
    }
}

static bool ReceiverContact( const Vector &start, const Vector &end, const Vector &receiver, float radius, float &fraction )
{
    float exit;
    const Vector delta = end - start;
    return delta.LengthSqr() >= 0.001f && IntersectRayWithSphere( start, delta, receiver, radius, &fraction, &exit );
}

bool CAbaddonSupport::Redirect( CHL2_Player *pilot, const Vector &from, const Vector &end, float boltRadius,
    Vector &position, Vector &velocity, float &fraction )
{
    const Vector receptor = Receptor();
    if ( !ReceiverContact( from, end, receptor, 14 + boltRadius, fraction ) )
        return false;
    const float now = gpGlobals->curtime;
    const bool newWindow = now >= m_flReflectUntil;
    if ( newWindow ? (m_iCells <= 0 || now < m_flReflectReady) : m_iRedirects >= 4 )
        return false;
    CBaseEntity *target = FindTarget( pilot, receptor, AbaddonSupportRange );
    if ( !target )
        return false;

    Vector direction = target->BodyTarget( receptor, false ) - receptor;
    if ( VectorNormalize( direction ) < 8 )
        return false;
    const Vector exit = receptor + direction * (boltRadius + 2);
    trace_t trace;
    if ( !SupportTrace( receptor, exit, boltRadius, pilot, this, NULL, MASK_SHOT_HULL, trace ) )
        return false;
    if ( newWindow )
    {
        if ( !pilot->TrySpendAbaddonEnergy( 10 ) )
            return false;
        --m_iCells;
        m_iRedirects = 0;
        m_flReflectUntil = now + 6.0f;
        m_flReflectReady = now + 7.0f;
    }
    ++m_iRedirects;
    position = exit;
    velocity = direction * velocity.Length();
    Flash();
    if ( abaddon_support_trace.GetBool() )
        Msg( "ABADDON_SUPPORT redirect owner=%d target=%s cells=%d window_shots=%d\n",
            pilot->entindex(), target->GetClassname(), m_iCells, m_iRedirects );
    return true;
}

bool CAbaddonSupport::Screen( CHL2_Player *pilot, const Vector &from, const Vector &end, float boltRadius,
    const Vector &velocity, float &fraction )
{
    const float now = gpGlobals->curtime;
    Vector facing;
    AngleVectors( pilot->EyeAngles(), &facing );
    if ( now < m_flNextShot || DotProduct( velocity, facing ) >= 0 ||
        DotProduct( GetAbsOrigin() - pilot->WorldSpaceCenter(), facing ) < 24 ||
        !ReceiverContact( from, end, GetAbsOrigin(), 19 + boltRadius, fraction ) ||
        !pilot->TrySpendAbaddonEnergy( 4 ) )
        return false;
    m_flNextShot = now + .65f;
    ++m_iBlocks;
    Flash();
    if ( abaddon_support_trace.GetBool() )
        Msg( "ABADDON_SUPPORT screen owner=%d blocks=%d\n", pilot->entindex(), m_iBlocks );
    return true;
}

AbaddonSupportBoltAction AbaddonInterceptSupportBolt( CBaseEntity *attacker,
    const Vector &start, const Vector &end, float hullRadius, Vector &position, Vector &velocity, float &fraction )
{
    CHL2_Player *pilot = dynamic_cast< CHL2_Player * >( UTIL_GetLocalPlayer() );
    if ( !pilot )
        return ABADDON_SUPPORT_BOLT_UNCHANGED;
    if ( attacker == pilot )
    {
        CAbaddonSupport *prism = g_AbaddonWing[ABADDON_PRISM];
        if ( prism && prism->IsAvailable( pilot ) && prism->Redirect( pilot, start, end, hullRadius, position, velocity, fraction ) )
            return ABADDON_SUPPORT_BOLT_REDIRECTED;
    }
    else
    {
        CAbaddonSupport *screen = g_AbaddonWing[ABADDON_SCREEN];
        if ( screen && screen->IsAvailable( pilot ) && AbaddonSupportCanDamage( pilot, attacker ) &&
            screen->Screen( pilot, start, end, hullRadius, velocity, fraction ) )
            return ABADDON_SUPPORT_BOLT_SCREENED;
    }
    return ABADDON_SUPPORT_BOLT_UNCHANGED;
}

void AbaddonSyncCampaignSupports( CHL2_Player *pilot, bool active )
{
    if ( !pilot || pilot != UTIL_GetLocalPlayer() || gpGlobals->maxClients != 1 )
        return;
    for ( int i = 0; i < ABADDON_SUPPORT_COUNT; ++i )
        g_AbaddonWing[i] = NULL;
    CBaseEntity *ent = NULL;
    while ( (ent = gEntList.FindEntityByClassname( ent, "abaddon_support" )) != NULL )
    {
        CAbaddonSupport *support = static_cast< CAbaddonSupport * >( ent );
        if ( support->GetOwnerEntity() != pilot || support->IsMarkedForDeletion() )
            continue;
        const int role = support->Role();
        if ( role < 0 || role >= ABADDON_SUPPORT_COUNT || g_AbaddonWing[role] )
        {
            UTIL_Remove( support );
            continue;
        }
        support->SetEncounterActive( active );
        g_AbaddonWing[role] = support;
    }
    if ( !active || !AbaddonSupportPilotAvailable( pilot ) )
        return;

    for ( int role = 0; role < ABADDON_SUPPORT_COUNT; ++role )
    {
        if ( g_AbaddonWing[role] || gEntList.NumberOfEdicts() >= MAX_EDICTS - 66 )
            continue;
        CAbaddonSupport *support = static_cast< CAbaddonSupport * >( CreateEntityByName( "abaddon_support" ) );
        if ( !support )
            continue;
        support->SetRole( static_cast< AbaddonSupportRole >( role ) );
        support->SetOwnerEntity( pilot );
        support->SetAbsOrigin( pilot->WorldSpaceCenter() );
        if ( DispatchSpawn( support ) == 0 )
        {
            support->SetEncounterActive( true );
            g_AbaddonWing[role] = support;
        }
    }
}

void CAbaddonSupport::PrintStatus( CHL2_Player *pilot ) const
{
    char status[160];
    V_snprintf( status, sizeof(status), "ABADDON_SUPPORT %s active=%d visible=%d cells=%d shots=%d blocks=%d\n",
        g_AbaddonSupportProfiles[m_iRole].name, m_bActive, m_bVisible, m_iCells, m_iShots, m_iBlocks );
    ClientPrint( pilot, HUD_PRINTCONSOLE, status );
}

CON_COMMAND( abaddon_support_status, "Print the current campaign escort ownership and combat state" )
{
    CHL2_Player *pilot = dynamic_cast< CHL2_Player * >( UTIL_GetCommandClient() );
    if ( !pilot )
        return;
    for ( int role = 0; role < ABADDON_SUPPORT_COUNT; ++role )
        if ( g_AbaddonWing[role] && g_AbaddonWing[role]->GetOwnerEntity() == pilot )
            g_AbaddonWing[role]->PrintStatus( pilot );
}

#endif
