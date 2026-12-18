#ifndef ABADDON_REACTOR_SERVER_H
#define ABADDON_REACTOR_SERVER_H

#include "igamesystem.h"
#include "IEffects.h"
#include "itempents.h"
#include "recipientfilter.h"

// The stand-alone arena uses the same named map anchors as the GMod mission.
// FIELD_TIME and position fields let a save resume in the middle of a warning.
class CAbaddonReactorNode : public CBaseAnimating
{
    DECLARE_CLASS( CAbaddonReactorNode, CBaseAnimating );
    DECLARE_DATADESC();
public:
    void Precache();
    void Spawn();
    int OnTakeDamage( const CTakeDamageInfo &damage );
    int ObjectCaps() { return BaseClass::ObjectCaps() & ~FCAP_ACROSS_TRANSITION; }
    void Start( CBaseEntity *exit, CBaseEntity *gate );
private:
    enum Phase { Waiting, Cooling, Heating, Exposed, Evacuating, Finished };
    void ReactorThink();
    void TickEmitter( CBasePlayer *pilot );
    void DisableCoolant();
    void DrawRay( const Vector &start, const Vector &end, bool live );
    int m_iStage, m_iCooling, m_iEmitter, m_iLastCount;
    float m_flPhaseAt, m_flNextWarning, m_flFireAt;
    Vector m_vecRayStart, m_vecRayEnd;
    EHANDLE m_hExit, m_hGate;
    CHandle<CAbaddonReactorNode> m_hCore;
};

LINK_ENTITY_TO_CLASS( abaddon_reactor_core, CAbaddonReactorNode );
LINK_ENTITY_TO_CLASS( abaddon_reactor_coolant, CAbaddonReactorNode );

BEGIN_DATADESC( CAbaddonReactorNode )
    DEFINE_FIELD( m_iStage, FIELD_INTEGER ),
    DEFINE_FIELD( m_iCooling, FIELD_INTEGER ),
    DEFINE_FIELD( m_iEmitter, FIELD_INTEGER ),
    DEFINE_FIELD( m_iLastCount, FIELD_INTEGER ),
    DEFINE_FIELD( m_flPhaseAt, FIELD_TIME ),
    DEFINE_FIELD( m_flNextWarning, FIELD_TIME ),
    DEFINE_FIELD( m_flFireAt, FIELD_TIME ),
    DEFINE_FIELD( m_vecRayStart, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_vecRayEnd, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_hExit, FIELD_EHANDLE ),
    DEFINE_FIELD( m_hGate, FIELD_EHANDLE ),
    DEFINE_FIELD( m_hCore, FIELD_EHANDLE ),
    DEFINE_THINKFUNC( ReactorThink ),
END_DATADESC()

void CAbaddonReactorNode::Precache()
{
    BaseClass::Precache();
    PrecacheModel( "models/drmd/node_dark.mdl" );
    PrecacheModel( "models/drmd/supply.mdl" );
    PrecacheModel( "sprites/laserbeam.vmt" );
    PrecacheScriptSound( "NPC_RollerMine.Explode" );
}

void CAbaddonReactorNode::Spawn()
{
    Precache();
    BaseClass::Spawn();
    const bool core = ClassMatches( "abaddon_reactor_core" );
    SetModel( core ? "models/drmd/node_dark.mdl" : "models/drmd/supply.mdl" );
    SetModelScale( core ? 5.0f : 4.0f );
    SetMoveType( MOVETYPE_NONE );
    SetSolid( SOLID_BBOX );
    // SetCollisionBounds accepts unscaled bounds. Model scale also scales this hull.
    CollisionProp()->SetCollisionBounds( Vector(-10,-10,-10), Vector(10,10,10) );
    SetRenderColor( core ? 138 : 68, 196, 255 );
    SetHealth( core ? 315 : 53 );
    m_takedamage = core ? DAMAGE_NO : DAMAGE_YES;
}

void CAbaddonReactorNode::Start( CBaseEntity *exit, CBaseEntity *gate )
{
    m_hExit = exit;
    m_hGate = gate;
    // The reserve is picked once. Entity handles and health are saved by Source.
    const int reserve = RandomInt( 1, 3 );
    for ( int i = 1; i <= 3; ++i )
    {
        if ( i == reserve ) continue;
        char name[40];
        Q_snprintf( name, sizeof(name), "d6_reactor_coolant_%d", i );
        CBaseEntity *mark = gEntList.FindEntityByName( NULL, name );
        if ( !mark ) continue;
        CAbaddonReactorNode *node = static_cast<CAbaddonReactorNode *>(
            CBaseEntity::Create( "abaddon_reactor_coolant", mark->GetAbsOrigin(), mark->GetAbsAngles(), this ) );
        if ( node ) { node->m_hCore = this; ++m_iCooling; }
    }
    m_iStage = Waiting;
    SetThink( &CAbaddonReactorNode::ReactorThink );
    SetNextThink( gpGlobals->curtime + 0.1f );
}

void CAbaddonReactorNode::DisableCoolant()
{
    if ( --m_iCooling > 0 ) { UTIL_CenterPrintAll( "#Ab_ReactorOne" ); return; }
    m_iStage = Heating;
    m_flPhaseAt = gpGlobals->curtime + 4.2f;
    UTIL_CenterPrintAll( "#Ab_ReactorHeat" );
}

int CAbaddonReactorNode::OnTakeDamage( const CTakeDamageInfo &damage )
{
    CBaseEntity *attacker = damage.GetAttacker();
    if ( !attacker || !attacker->IsPlayer() || m_takedamage != DAMAGE_YES || damage.GetDamage() <= 0 ) return 0;
    SetHealth( MAX( 0, GetHealth() - MAX( 1, RoundFloatToInt( damage.GetDamage() ) ) ) );
    if ( GetHealth() > 0 ) return 1;
    m_takedamage = DAMAGE_NO;
    AddSolidFlags( FSOLID_NOT_SOLID );
    g_pEffects->Sparks( GetAbsOrigin(), 3, 3 );
    if ( m_hCore )
    {
        m_hCore->DisableCoolant();
        UTIL_Remove( this );
        return 1;
    }
    m_iStage = Evacuating;
    m_flPhaseAt = gpGlobals->curtime + 40.0f;
    m_flFireAt = 0;
    m_flNextWarning = gpGlobals->curtime + 2.0f;
    AddEffects( EF_NODRAW );
    EmitSound( "NPC_RollerMine.Explode" );
    UTIL_ScreenShake( GetAbsOrigin(), 6, 40, 0.7f, 2600, SHAKE_START, true );
    variant_t value;
    if ( m_hGate ) m_hGate->AcceptInput( "Open", attacker, this, value, 0 );
    UTIL_CenterPrintAll( "#Ab_ReactorEscape" );
    return 1;
}

void CAbaddonReactorNode::DrawRay( const Vector &start, const Vector &end, bool live )
{
    CBroadcastRecipientFilter recipients;
    const int beam = modelinfo->GetModelIndex( "sprites/laserbeam.vmt" );
    te->BeamPoints( recipients, 0, &start, &end, beam, 0, 0, 0, live ? .32f : .16f,
        live ? 14.0f : 2.5f, live ? 14.0f : 2.5f, 0, 0,
        live ? 255 : 96, live ? 132 : 210, live ? 60 : 255, live ? 255 : 160, 0 );
}

void CAbaddonReactorNode::TickEmitter( CBasePlayer *pilot )
{
    const float now = gpGlobals->curtime;
    if ( m_flFireAt > 0 )
    {
        if ( now < m_flFireAt ) { DrawRay( m_vecRayStart, m_vecRayEnd, false ); return; }
        // Repeat the trace along the committed line, against CURRENT blockers.
        trace_t hit;
        UTIL_TraceHull( m_vecRayStart, m_vecRayEnd, Vector(-6,-6,-6), Vector(6,6,6),
            MASK_SHOT, this, COLLISION_GROUP_NONE, &hit );
        DrawRay( m_vecRayStart, hit.endpos, true );
        if ( hit.m_pEnt == pilot ) pilot->TakeDamage( CTakeDamageInfo( this, this, 16, DMG_ENERGYBEAM ) );
        m_flFireAt = 0;
        m_flNextWarning = now + (m_iStage == Cooling ? 3.2f : 2.1f);
        return;
    }
    if ( now < m_flNextWarning ) return;
    const bool escape = m_iStage == Evacuating;
    char name[48];
    Q_snprintf( name, sizeof(name), escape ? "d6_reactor_hazard_escape_%d" : "d6_reactor_hazard_%d",
        1 + (m_iEmitter++ % (escape ? 2 : 3)) );
    CBaseEntity *emitter = gEntList.FindEntityByName( NULL, name );
    m_flNextWarning = now + .65f;
    if ( !emitter ) return;
    m_vecRayStart = emitter->GetAbsOrigin();
    Vector axis = pilot->WorldSpaceCenter() - m_vecRayStart;
    const float distance = VectorNormalize( axis );
    if ( distance < 1 || distance > 3000 ) return;
    trace_t wall;
    UTIL_TraceLine( m_vecRayStart, m_vecRayStart + axis * 3200, MASK_SOLID_BRUSHONLY, this, COLLISION_GROUP_NONE, &wall );
    if ( (wall.endpos - m_vecRayStart).Length() + 1 < distance ) return;
    m_vecRayEnd = wall.endpos;
    m_flFireAt = now + (escape ? .85f : 1.15f);
    DrawRay( m_vecRayStart, m_vecRayEnd, false );
}

void CAbaddonReactorNode::ReactorThink()
{
    CBasePlayer *pilot = UTIL_GetLocalPlayer();
    const float now = gpGlobals->curtime;
    SetNextThink( now + .1f );
    if ( !pilot || !pilot->IsAlive() ) return;
    if ( m_iStage == Waiting )
    {
        m_iStage = Cooling;
        m_flNextWarning = now + 5.0f;
        UTIL_CenterPrintAll( "#Ab_ReactorCool" );
        if ( m_iCooling == 0 ) { m_iStage = Heating; m_flPhaseAt = now + 4.2f; }
    }
    if ( m_iStage == Heating && now >= m_flPhaseAt )
    {
        m_iStage = Exposed;
        m_takedamage = DAMAGE_YES;
        SetRenderColor( 255, 137, 54 );
        UTIL_CenterPrintAll( "#Ab_ReactorCore" );
    }
    if ( m_iStage == Evacuating )
    {
        const int remaining = Ceil2Int( m_flPhaseAt - now );
        if ( remaining <= 0 || (m_hExit && pilot->WorldSpaceCenter().DistToSqr( m_hExit->GetAbsOrigin() ) < 120*120) )
        {
            m_iStage = Finished;
            SetThink( NULL );
            if ( remaining > 0 ) UTIL_CenterPrintAll( "#Ab_ReactorWon" );
            else pilot->TakeDamage( CTakeDamageInfo( this, this, 2000, DMG_BLAST ) );
            return;
        }
        if ( remaining != m_iLastCount && (remaining == 30 || remaining == 20 || remaining <= 10) )
        {
            char count[8]; Q_snprintf( count, sizeof(count), "%d", remaining );
            UTIL_CenterPrintAll( "#Ab_ReactorTime", count );
        }
        m_iLastCount = remaining;
    }
    TickEmitter( pilot );
}

class CAbaddonReactorArena : public CAutoGameSystem
{
public:
    virtual void LevelInitPreEntity()
    {
        if ( Q_stricmp( STRING( gpGlobals->mapname ), "d6_rogue_reactor" ) ) return;
        UTIL_PrecacheOther( "abaddon_reactor_core" );
    }
    virtual void LevelInitPostEntity()
    {
        if ( Q_stricmp( STRING( gpGlobals->mapname ), "d6_rogue_reactor" ) ) return;
        if ( gEntList.FindEntityByClassname( NULL, "abaddon_reactor_core" ) ) return;
        CBaseEntity *center = gEntList.FindEntityByName( NULL, "d6_reactor_center" );
        CBaseEntity *exit = gEntList.FindEntityByName( NULL, "d6_reactor_escape_goal" );
        CBaseEntity *gate = gEntList.FindEntityByName( NULL, "d6_reactor_escape_gate" );
        if ( !center || !exit || !gate ) return;
        CBaseEntity *oldText = gEntList.FindEntityByName( NULL, "d6_rogue_reactor_text" );
        if ( oldText ) UTIL_Remove( oldText );
        CAbaddonReactorNode *core = static_cast<CAbaddonReactorNode *>( CBaseEntity::Create(
            "abaddon_reactor_core", center->GetAbsOrigin(), center->GetAbsAngles() ) );
        if ( core ) core->Start( exit, gate );
    }
};
static CAbaddonReactorArena g_AbaddonReactorArena;

#endif
