#ifndef ABADDON_MACHINE_SERVER_H
#define ABADDON_MACHINE_SERVER_H

// Include once, after abaddon_projectile_server.h, in the HL2 server player TU.
#include "abaddon_machine.h"
#include "beam_shared.h"
#include "recipientfilter.h"
#include "te_effect_dispatch.h"

enum AbaddonMachineKind { MACHINE_HOPPER, MACHINE_COMPACT, MACHINE_HEAVY };
enum AbaddonMachinePhase { MACHINE_IDLE, MACHINE_CHARGE, MACHINE_WINDUP, MACHINE_LEAP,
    MACHINE_DROP, MACHINE_RECOVER, MACHINE_DESTROYED };

static const char *const AbaddonMachineModels[] = {
    "models/drmd/hopper_v1.mdl", "models/drmd/spider_compact.mdl", "models/drmd/spider_heavy.mdl"
};
static const char *const AbaddonMachineBeam = "sprites/bluelaser1.vmt";
static const char *const AbaddonMachineWarning = "NPC_RollerMine.Warn";
static const char *const AbaddonMachineShot = "NPC_CombineBall.Launch";
static const char *const AbaddonMachineImpact = "NPC_CombineBall.Explosion";
static const float AbaddonMachineInterval = 0.04f;
static const float AbaddonHopperWindup = 0.82f;
static const float AbaddonHopperDuration = 1.05f;

class CAbaddonMachine : public CBaseAnimating
{
    DECLARE_CLASS( CAbaddonMachine, CBaseAnimating );
    DECLARE_DATADESC();
public:
    void Precache();
    void Spawn();
    void UpdateOnRemove();
    void Event_Killed( const CTakeDamageInfo &info );
    int BloodColor() { return DONT_BLEED; }
    int ObjectCaps() { return BaseClass::ObjectCaps() & ~FCAP_ACROSS_TRANSITION; }

private:
    int Kind();
    void MachineThink();
    void InputEnable( inputdata_t &data );
    void InputDisable( inputdata_t &data );
    void SetEnabled( bool enabled );
    void SetClip( const char *name, bool restart = false );
    void Hold( float until );
    void Face( const Vector &point );
    bool Crawl( const Vector &point );
    void Sweep( const Vector &from, const Vector &to, unsigned int mask, trace_t &trace );
    bool Ground( const Vector &wanted, Vector &grounded );
    bool BeginLeap( const Vector &target );
    Vector LeapPoint( float phase );
    void StepLeap( float now );
    void Land( bool shock );
    void LandingRing( float life, bool impact );
    bool Socket( Vector &origin );
    void UpdateWarning();
    void RemoveWarning();
    void Aim( CBasePlayer *pilot );
    void Fire();

    bool m_bStartDisabled;
    bool m_bEnabled;
    int m_iPhase;
    int m_iSocket;
    int m_iAttack;
    int m_iBeamMaterial;
    float m_flPhaseAt;
    float m_flNextWarning;
    float m_flLeapStart;
    float m_flFallSpeed;
    Vector m_vecUp;
    Vector m_vecMins, m_vecMaxs;
    Vector m_vecLeapFrom, m_vecLeapTo;
    Vector m_vecAim;
    CHandle<CBeam> m_hWarning;
    COutputEvent m_OnDestroyed;
};

LINK_ENTITY_TO_CLASS( abaddon_hopper, CAbaddonMachine );
LINK_ENTITY_TO_CLASS( abaddon_spider_compact, CAbaddonMachine );
LINK_ENTITY_TO_CLASS( abaddon_spider_heavy, CAbaddonMachine );

BEGIN_DATADESC( CAbaddonMachine )
    DEFINE_KEYFIELD( m_bStartDisabled, FIELD_BOOLEAN, "StartDisabled" ),
    DEFINE_FIELD( m_bEnabled, FIELD_BOOLEAN ),
    DEFINE_FIELD( m_iPhase, FIELD_INTEGER ),
    DEFINE_FIELD( m_iSocket, FIELD_INTEGER ),
    DEFINE_FIELD( m_iAttack, FIELD_INTEGER ),
    DEFINE_FIELD( m_iBeamMaterial, FIELD_MODELINDEX ),
    DEFINE_FIELD( m_flPhaseAt, FIELD_TIME ),
    DEFINE_FIELD( m_flNextWarning, FIELD_TIME ),
    DEFINE_FIELD( m_flLeapStart, FIELD_TIME ),
    DEFINE_FIELD( m_flFallSpeed, FIELD_FLOAT ),
    DEFINE_FIELD( m_vecUp, FIELD_VECTOR ),
    DEFINE_FIELD( m_vecMins, FIELD_VECTOR ),
    DEFINE_FIELD( m_vecMaxs, FIELD_VECTOR ),
    DEFINE_FIELD( m_vecLeapFrom, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_vecLeapTo, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_vecAim, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_hWarning, FIELD_EHANDLE ),
    DEFINE_THINKFUNC( MachineThink ),
    DEFINE_INPUTFUNC( FIELD_VOID, "Enable", InputEnable ),
    DEFINE_INPUTFUNC( FIELD_VOID, "Disable", InputDisable ),
    DEFINE_OUTPUT( m_OnDestroyed, "OnDestroyed" ),
END_DATADESC()

int CAbaddonMachine::Kind()
{
    if ( ClassMatches( "abaddon_hopper" ) ) return MACHINE_HOPPER;
    return ClassMatches( "abaddon_spider_heavy" ) ? MACHINE_HEAVY : MACHINE_COMPACT;
}

void CAbaddonMachine::Precache()
{
    BaseClass::Precache();
    PrecacheModel( AbaddonMachineModels[Kind()] );
    m_iBeamMaterial = PrecacheModel( AbaddonMachineBeam );
    PrecacheModel( AbaddonBoltModel );
    PrecacheModel( AbaddonPlasmaModel );
    PrecacheScriptSound( AbaddonMachineWarning );
    PrecacheScriptSound( AbaddonMachineShot );
    PrecacheScriptSound( AbaddonMachineImpact );
}

void CAbaddonMachine::Spawn()
{
    BaseClass::Spawn();
    Precache();
    const int kind = Kind();
    const float scale = clamp( GetModelScale(), 0.12f, 1.0f );
    SetModel( AbaddonMachineModels[kind] );
    SetModelScale( scale );
    SetMoveType( MOVETYPE_NONE );
    SetCollisionGroup( COLLISION_GROUP_NONE );
    if ( kind == MACHINE_HOPPER )
    {
        m_vecMins.Init( -430, -465, 12 );
        m_vecMaxs.Init( 430, 465, 915 );
        m_vecUp.Init( 0, 0, 1 );
    }
    else
    {
        const float side = kind == MACHINE_HEAVY ? 37.0f : 27.0f;
        m_vecMins.Init( -side, -side, -side );
        m_vecMaxs.Init( side, side, side );
        AngleVectors( GetAbsAngles(), NULL, NULL, &m_vecUp );
    }
    const int health = GetHealth() > 0 ? GetHealth() : kind == MACHINE_HOPPER ? 340 : kind == MACHINE_HEAVY ? 180 : 105;
    SetHealth( health );
    SetMaxHealth( health );
    m_iAttack = m_iSocket = 0;
    m_iPhase = MACHINE_IDLE;
    m_bEnabled = false;
    m_flPhaseAt = gpGlobals->curtime;
    SetSolid( SOLID_NONE );
    m_takedamage = DAMAGE_NO;
    SetClip( kind == MACHINE_HOPPER ? "ground_idle" : "idle_attach", true );
    if ( !m_bStartDisabled ) SetEnabled( true );
}

void CAbaddonMachine::SetEnabled( bool enabled )
{
    if ( enabled == m_bEnabled || m_iPhase == MACHINE_DESTROYED ) return;
    if ( enabled )
    {
        trace_t clearance;
        Sweep( GetAbsOrigin(), GetAbsOrigin(), MASK_NPCSOLID, clearance );
        if ( clearance.startsolid || clearance.allsolid ) return;
    }
    else
    {
        RemoveWarning();
    }
    m_bEnabled = enabled;
    m_iPhase = MACHINE_IDLE;
    m_flPhaseAt = gpGlobals->curtime + .28f;
    m_takedamage = enabled ? DAMAGE_YES : DAMAGE_NO;
    SetSolid( enabled ? SOLID_BBOX : SOLID_NONE );
    UTIL_SetSize( this, m_vecMins, m_vecMaxs );
    SetClip( Kind() == MACHINE_HOPPER ? "ground_idle" : "idle_attach" );
    SetThink( &CAbaddonMachine::MachineThink );
    SetNextThink( enabled ? gpGlobals->curtime + AbaddonMachineInterval : TICK_NEVER_THINK );
}

void CAbaddonMachine::InputEnable( inputdata_t &data ) { SetEnabled( true ); }
void CAbaddonMachine::InputDisable( inputdata_t &data ) { SetEnabled( false ); }

void CAbaddonMachine::SetClip( const char *name, bool restart )
{
    const int sequence = LookupSequence( name );
    if ( sequence < 0 || ( sequence == GetSequence() && !restart ) ) return;
    ResetSequence( sequence );
    SetCycle( 0.0f );
}

void CAbaddonMachine::Hold( float until )
{
    m_iPhase = MACHINE_RECOVER;
    m_flPhaseAt = until;
}

void CAbaddonMachine::Sweep( const Vector &from, const Vector &to, unsigned int mask, trace_t &trace )
{
    const float scale = GetModelScale();
    UTIL_TraceHull( from, to, m_vecMins*scale, m_vecMaxs*scale, mask, this, COLLISION_GROUP_NONE, &trace );
}

void CAbaddonMachine::Face( const Vector &point )
{
    Vector desired = point-GetAbsOrigin();
    desired -= m_vecUp * DotProduct( desired, m_vecUp );
    if ( VectorNormalize( desired ) < 0.1f ) return;
    Vector forward;
    AngleVectors( GetAbsAngles(), &forward );
    forward += ( desired-forward ) * .27f;
    if ( VectorNormalize( forward ) < 0.1f ) return;
    QAngle facing;
    VectorAngles( forward, m_vecUp, facing );
    SetAbsAngles( facing );
}

bool CAbaddonMachine::Crawl( const Vector &point )
{
    const int kind = Kind();
    Vector direction = point-GetAbsOrigin();
    direction -= m_vecUp * DotProduct( direction, m_vecUp );
    if ( VectorNormalize( direction ) < ( kind == MACHINE_HEAVY ? 300.0f : 150.0f ) )
    {
        SetClip( "idle_attach" );
        return false;
    }
    const float clearance = ( kind == MACHINE_HEAVY ? 52.0f : 43.0f ) * GetModelScale();
    const Vector start = GetAbsOrigin();
    const Vector goal = start + direction * AbaddonMachineInterval * ( kind == MACHINE_HEAVY ? 95.0f : 145.0f );
    trace_t surface;
    UTIL_TraceLine( goal, goal-m_vecUp*(clearance+18.0f), MASK_SOLID_BRUSHONLY, this, COLLISION_GROUP_NONE, &surface );
    if ( !surface.DidHit() || surface.startsolid || DotProduct( surface.plane.normal, m_vecUp ) < .94f )
    {
        SetClip( "idle_attach" );
        return false;
    }
    trace_t path;
    Sweep( start, surface.endpos+m_vecUp*clearance, MASK_NPCSOLID, path );
    if ( path.DidHit() ) { SetClip( "idle_attach" ); return false; }
    UTIL_SetOrigin( this, path.endpos );
    SetClip( "crawl" );
    return true;
}

bool CAbaddonMachine::Ground( const Vector &wanted, Vector &grounded )
{
    trace_t trace;
    Sweep( wanted+Vector( 0, 0, 74 ), wanted-Vector( 0, 0, 146 ), MASK_NPCSOLID_BRUSHONLY, trace );
    if ( !trace.DidHit() || trace.startsolid || trace.plane.normal.z < .88f ) return false;
    // The sweep stops with its padded underside at the floor. Keep the model's
    // authored feet at floor level rather than sinking them by the padding.
    grounded = trace.endpos + Vector( 0, 0, m_vecMins.z*GetModelScale()+1.0f );
    Sweep( grounded, grounded, MASK_NPCSOLID, trace );
    return !trace.DidHit();
}

Vector CAbaddonMachine::LeapPoint( float phase )
{
    Vector next = m_vecLeapFrom + ( m_vecLeapTo-m_vecLeapFrom ) * phase;
    next.z += abaddon::HopperLeapHeight( phase, GetModelScale()*385.0f );
    return next;
}

bool CAbaddonMachine::BeginLeap( const Vector &target )
{
    m_vecLeapFrom = GetAbsOrigin();
    Vector direction = target-m_vecLeapFrom;
    direction.z = 0.0f;
    const float range = VectorNormalize( direction );
    if ( range < 290.0f || range > 960.0f ) return false;
    const float travel = clamp( range - 120.0f, 155.0f, 385.0f );
    if ( !Ground( m_vecLeapFrom + direction*travel, m_vecLeapTo ) ) return false;

    Vector previous = m_vecLeapFrom;
    for ( int step = 1; step <= 12; ++step )
    {
        const Vector next = LeapPoint( step / 12.0f );
        trace_t trace;
        Sweep( previous, next, MASK_NPCSOLID, trace );
        if ( trace.DidHit() ) return false;
        previous = next;
    }
    m_iPhase = MACHINE_WINDUP;
    m_flPhaseAt = gpGlobals->curtime + AbaddonHopperWindup;
    m_flNextWarning = gpGlobals->curtime + .24f;
    SetClip( "windup", true );
    LandingRing( .3f, false );
    EmitSound( AbaddonMachineWarning );
    return true;
}

void CAbaddonMachine::LandingRing( float life, bool impact )
{
    const Vector center = m_vecLeapTo + Vector( 0, 0, 4 );
    const float radius = 68.0f + 252.0f*GetModelScale();
    CPVSFilter filter( center );
    te->BeamRingPoint( filter, 0, center, impact ? 4.0f : radius*2.0f-1.0f, radius*2.0f,
        m_iBeamMaterial, 0, 0, 0, life, impact ? 4 : 2, 0, 0, 255, 117, 55, 215, 0, 0 );
}

void CAbaddonMachine::StepLeap( float now )
{
    const float phase = clamp( ( now-m_flLeapStart ) / AbaddonHopperDuration, 0.0f, 1.0f );
    const Vector start = GetAbsOrigin();
    const Vector next = m_iPhase == MACHINE_LEAP ? LeapPoint( phase ) : start-Vector( 0, 0, m_flFallSpeed*AbaddonMachineInterval );
    trace_t trace;
    Sweep( start, next, MASK_NPCSOLID, trace );
    if ( !trace.startsolid && !trace.allsolid ) UTIL_SetOrigin( this, trace.endpos );
    if ( m_iPhase == MACHINE_DROP )
    {
        if ( trace.DidHit() || now >= m_flPhaseAt ) Land( false );
        else m_flFallSpeed = MIN( m_flFallSpeed+34.0f, 680.0f );
        return;
    }
    if ( trace.DidHit() )
    {
        m_iPhase = MACHINE_DROP;
        m_flFallSpeed = 85.0f;
        m_flPhaseAt = now + 1.8f;
        return;
    }
    if ( phase >= 1.0f ) { Land( true ); return; }
    if ( phase >= .22f ) SetClip( "jump_loop" );
    if ( now >= m_flNextWarning )
    {
        LandingRing( .29f, false );
        m_flNextWarning = now + .23f;
    }
}

void CAbaddonMachine::Land( bool shock )
{
    SetClip( "land", true );
    Hold( gpGlobals->curtime + 1.05f );
    if ( !shock ) return;
    LandingRing( .25f, true );
    EmitSound( AbaddonMachineImpact );
    CBasePlayer *pilot = UTIL_GetLocalPlayer();
    if ( !AbaddonPilotInControl( dynamic_cast<CHL2_Player *>( pilot ) ) ) return;
    const Vector point = pilot->WorldSpaceCenter();
    const Vector center = GetAbsOrigin() + Vector( 0, 0, 9 );
    const float damage = abaddon::HopperImpactDamage( point.DistTo( center ), 68.0f + 252.0f*GetModelScale() );
    if ( damage <= 0.0f ) return;
    trace_t cover;
    UTIL_TraceLine( center, point, MASK_SOLID_BRUSHONLY, this, COLLISION_GROUP_NONE, &cover );
    if ( !cover.DidHit() ) pilot->TakeDamage( CTakeDamageInfo( this, this, damage, DMG_BLAST ) );
}

bool CAbaddonMachine::Socket( Vector &origin )
{
    static const char *const mounts[] = { "muzzle", "muzzle_l", "muzzle_r" };
    QAngle facing;
    return GetAttachment( mounts[m_iSocket], origin, facing );
}

void CAbaddonMachine::UpdateWarning()
{
    if ( !m_hWarning ) return;
    Vector origin;
    if ( !Socket( origin ) ) return;
    trace_t line;
    UTIL_TraceLine( origin, m_vecAim, MASK_SOLID_BRUSHONLY, this, COLLISION_GROUP_NONE, &line );
    m_hWarning->PointsInit( origin, line.endpos );
}

void CAbaddonMachine::RemoveWarning()
{
    if ( m_hWarning ) UTIL_Remove( m_hWarning );
    m_hWarning = NULL;
}

void CAbaddonMachine::Aim( CBasePlayer *pilot )
{
    Vector origin;
    if ( !Socket( origin ) ) return;
    m_vecAim = pilot->BodyTarget( origin, false );
    trace_t sight;
    UTIL_TraceLine( origin, m_vecAim, MASK_SHOT_HULL, this, COLLISION_GROUP_NONE, &sight );
    if ( sight.DidHit() && sight.m_pEnt != pilot ) return;
    m_iPhase = MACHINE_CHARGE;
    m_flPhaseAt = gpGlobals->curtime + ( Kind() == MACHINE_HOPPER ? .63f : .52f );
    if ( Kind() != MACHINE_HOPPER ) SetClip( "aim", true );
    m_hWarning = CBeam::BeamCreate( AbaddonMachineBeam, 1.55f );
    if ( m_hWarning )
    {
        const int kind = Kind();
        if ( kind == MACHINE_HEAVY ) m_hWarning->SetColor( 100, 210, 246 );
        else if ( kind == MACHINE_COMPACT ) m_hWarning->SetColor( 147, 235, 48 );
        else m_hWarning->SetColor( 255, 125, 48 );
        m_hWarning->SetBrightness( 145 );
        UpdateWarning();
    }
    EmitSound( AbaddonMachineWarning );
}

void CAbaddonMachine::Fire()
{
    RemoveWarning();
    const int kind = Kind();
    Vector origin;
    if ( Socket( origin ) )
    {
        Vector direction = m_vecAim-origin;
        if ( VectorNormalize( direction ) > 1.0f )
        {
            const AbaddonBoltSpec spec = { ABADDON_BOLT_PLASMA,
                kind == MACHINE_HOPPER ? 22.0f : kind == MACHINE_HEAVY ? 17.0f : 12.0f,
                0.0f, 0.0f, 3.5f, 1800.0f, 2.0f };
            if ( AbaddonLaunchBolt( this, origin, direction * ( kind == MACHINE_HOPPER ? 860.0f : 1130.0f ), spec, 0 ) )
            {
                SetClip( kind == MACHINE_HOPPER ? "ground_fire" : "fire", true );
                EmitSound( AbaddonMachineShot );
            }
        }
    }
    ++m_iAttack;
    if ( kind == MACHINE_HEAVY ) m_iSocket = ( m_iSocket+1 ) % 3;
    Hold( gpGlobals->curtime + ( kind == MACHINE_HOPPER ? .87f : kind == MACHINE_HEAVY ? .68f : 1.17f ) );
}

void CAbaddonMachine::MachineThink()
{
    const float now = gpGlobals->curtime;
    StudioFrameAdvance();
    SetSimulationTime( now );
    if ( m_iPhase == MACHINE_DESTROYED )
    {
        if ( now >= m_flPhaseAt ) UTIL_Remove( this );
        else SetNextThink( now + AbaddonMachineInterval );
        return;
    }
    if ( !m_bEnabled ) return;
    SetNextThink( now + AbaddonMachineInterval );
    if ( m_iPhase == MACHINE_LEAP || m_iPhase == MACHINE_DROP ) { StepLeap( now ); return; }
    if ( m_iPhase == MACHINE_WINDUP )
    {
        if ( now >= m_flPhaseAt )
        {
            m_iPhase = MACHINE_LEAP;
            m_flLeapStart = now;
            SetClip( "takeoff", true );
        }
        if ( now >= m_flNextWarning )
        {
            LandingRing( .29f, false );
            m_flNextWarning = now + .23f;
        }
        return;
    }
    if ( m_iPhase == MACHINE_CHARGE )
    {
        if ( !AbaddonPilotInControl( dynamic_cast<CHL2_Player *>( UTIL_GetLocalPlayer() ) ) )
        {
            RemoveWarning();
            Hold( now + .5f );
        }
        else if ( now >= m_flPhaseAt ) Fire();
        else UpdateWarning();
        return;
    }
    if ( m_iPhase == MACHINE_RECOVER && now < m_flPhaseAt ) return;
    m_iPhase = MACHINE_IDLE;
    const int kind = Kind();
    CBasePlayer *pilot = UTIL_GetLocalPlayer();
    if ( !AbaddonPilotInControl( dynamic_cast<CHL2_Player *>( pilot ) ) || pilot->WorldSpaceCenter().DistToSqr( GetAbsOrigin() ) > 1300.0f*1300.0f )
    {
        SetClip( kind == MACHINE_HOPPER ? "ground_idle" : "idle_attach" );
        return;
    }
    const Vector point = pilot->WorldSpaceCenter();
    Face( point );
    if ( kind == MACHINE_COMPACT && point.DistToSqr( GetAbsOrigin() ) > 515.0f*515.0f && Crawl( point ) ) return;
    if ( now >= m_flPhaseAt )
    {
        if ( kind == MACHINE_HOPPER && m_iAttack % 2 == 1 && BeginLeap( point ) ) { ++m_iAttack; return; }
        Aim( pilot );
    }
    if ( m_iPhase != MACHINE_IDLE ) return;
    if ( kind == MACHINE_HOPPER ) SetClip( "ground_idle" );
    else Crawl( point );
}

void CAbaddonMachine::Event_Killed( const CTakeDamageInfo &info )
{
    if ( m_iPhase == MACHINE_DESTROYED ) return;
    RemoveWarning();
    m_iPhase = MACHINE_DESTROYED;
    m_takedamage = DAMAGE_NO;
    m_lifeState = LIFE_DYING;
    SetSolid( SOLID_NONE );
    SetClip( "destroy", true );
    m_flPhaseAt = gpGlobals->curtime + clamp( SequenceDuration(), .25f, 1.6f );
    SetNextThink( gpGlobals->curtime + AbaddonMachineInterval );
    CEffectData effect;
    effect.m_vOrigin = WorldSpaceCenter();
    effect.m_fFlags = Kind() != MACHINE_COMPACT;
    DispatchEffect( "AbaddonBreakup", effect );
    EmitSound( AbaddonMachineImpact );
    m_OnDestroyed.FireOutput( info.GetAttacker(), this );
}

void CAbaddonMachine::UpdateOnRemove()
{
    RemoveWarning();
    BaseClass::UpdateOnRemove();
}

#endif
