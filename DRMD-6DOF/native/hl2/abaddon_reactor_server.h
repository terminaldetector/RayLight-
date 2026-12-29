#ifndef ABADDON_REACTOR_SERVER_H
#define ABADDON_REACTOR_SERVER_H

#include "abaddon_reactor_pattern.h"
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
    void ResetAttack( float pause );
    bool PrepareBeam( const Vector &target );
    bool PrepareVolley( CBasePlayer *pilot );
    void Volley( int wave, bool fire );
    void DrawRay( const Vector &start, const Vector &end, bool live, bool opening = false );
    int m_iStage, m_iCooling, m_iEmitter, m_iLastCount;
    float m_flPhaseAt, m_flNextWarning, m_flFireAt;
    Vector m_vecRayStart[2], m_vecRayEnd[2];
    Vector m_vecPort, m_vecAim, m_vecRight, m_vecUp, m_vecEscape;
    int m_iPattern, m_iWave, m_iGap, m_iCounter, m_iBeams;
    bool m_bBeamHit;
    float m_flRadius, m_flRange;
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
    DEFINE_ARRAY( m_vecRayStart, FIELD_POSITION_VECTOR, 2 ),
    DEFINE_ARRAY( m_vecRayEnd, FIELD_POSITION_VECTOR, 2 ),
    DEFINE_FIELD( m_vecPort, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_vecEscape, FIELD_POSITION_VECTOR ),
    DEFINE_FIELD( m_vecAim, FIELD_VECTOR ),
    DEFINE_FIELD( m_vecRight, FIELD_VECTOR ),
    DEFINE_FIELD( m_vecUp, FIELD_VECTOR ),
    DEFINE_FIELD( m_iPattern, FIELD_INTEGER ),
    DEFINE_FIELD( m_iWave, FIELD_INTEGER ),
    DEFINE_FIELD( m_iGap, FIELD_INTEGER ),
    DEFINE_FIELD( m_iCounter, FIELD_INTEGER ),
    DEFINE_FIELD( m_iBeams, FIELD_INTEGER ),
    DEFINE_FIELD( m_bBeamHit, FIELD_BOOLEAN ),
    DEFINE_FIELD( m_flRadius, FIELD_FLOAT ),
    DEFINE_FIELD( m_flRange, FIELD_FLOAT ),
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
    PrecacheScriptSound( "NPC_CombineBall.Explosion" );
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
    const int taken = MAX( 1, RoundFloatToInt( damage.GetDamage() ) );
    SetHealth( MAX( 0, GetHealth() - taken ) );
    if ( m_iStage == Exposed && m_iWave == 0 && gpGlobals->curtime < m_flFireAt )
    {
        m_iCounter += taken;
        if ( m_iCounter >= abaddon_reactor::StaggerDamage )
        {
            ResetAttack( 3.15f );
            g_pEffects->Sparks( GetAbsOrigin(), 5, 4 );
        }
    }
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
    ResetAttack( 2.3f );
    AddEffects( EF_NODRAW );
    CEffectData burst;
    burst.m_vOrigin = GetAbsOrigin();
    burst.m_fFlags = 1;
    DispatchEffect( "AbaddonBreakup", burst );
    EmitSound( "NPC_CombineBall.Explosion" );
    UTIL_ScreenShake( GetAbsOrigin(), 6, 40, 0.7f, 2600, SHAKE_START, true );
    variant_t value;
    if ( m_hGate ) m_hGate->AcceptInput( "Open", attacker, this, value, 0 );
    UTIL_CenterPrintAll( "#Ab_ReactorEscape" );
    return 1;
}

void CAbaddonReactorNode::DrawRay( const Vector &start, const Vector &end, bool live, bool opening )
{
    CBroadcastRecipientFilter recipients;
    const int beam = modelinfo->GetModelIndex( "sprites/laserbeam.vmt" );
    const float width = live ? m_flRadius * 2.f : opening ? 4.f : 1.8f;
    const bool hot = m_iStage != Cooling;
    te->BeamPoints( recipients, 0, &start, &end, beam, 0, 0, 0, .13f, width, width, 0, 0,
        opening ? 84 : hot ? 255 : 96, opening ? 255 : hot ? 132 : 210,
        opening ? 156 : hot ? 60 : 255, live || opening ? 230 : 100, 0 );
}

void CAbaddonReactorNode::ResetAttack( float pause )
{
    m_iPattern = abaddon_reactor::Idle;
    m_iWave = m_iCounter = 0;
    m_flNextWarning = gpGlobals->curtime + pause;
    m_flFireAt = 0;
    m_bBeamHit = false;
}

bool CAbaddonReactorNode::PrepareBeam( const Vector &target )
{
    const bool escape = m_iStage == Evacuating;
    const int count = escape ? 2 : 3;
    const float range = escape ? 800.f : 1200.f;
    m_flRadius = escape ? 13.f : 19.f;
    const Vector extent( m_flRadius, m_flRadius, m_flRadius );
    for ( int i = 0; i < count; ++i )
    {
        const int number = 1 + (m_iEmitter + i) % count;
        char name[48];
        Q_snprintf( name, sizeof(name), escape ? "d6_reactor_hazard_escape_%d" : "d6_reactor_hazard_%d", number );
        CBaseEntity *mark = gEntList.FindEntityByName( NULL, name );
        if ( !mark || mark->GetAbsOrigin().DistToSqr(target) > range * range ) continue;
        Vector forward, right, up;
        AngleVectors( mark->GetAbsAngles(), &forward, &right, &up );
        m_iBeams = 0;
        for ( int j = 0; j < (escape ? 1 : 2); ++j )
        {
            const float offset = escape ? 0.f : (j ? 58.f : -58.f);
            const Vector start = mark->GetAbsOrigin() + (number % 2 ? up : right) * offset;
            trace_t wall;
            CTraceFilterSkipTwoEntities filter( this, UTIL_GetLocalPlayer(), COLLISION_GROUP_NONE );
            UTIL_TraceHull( start, start + forward * 1390, -extent, extent, MASK_SHOT, &filter, &wall );
            if ( wall.startsolid || start.DistToSqr(wall.endpos) < 36*36 ) continue;
            m_vecRayStart[m_iBeams] = start;
            m_vecRayEnd[m_iBeams++] = wall.endpos;
        }
        if ( m_iBeams == 0 ) continue;
        m_iPattern = abaddon_reactor::Beam;
        m_flFireAt = gpGlobals->curtime + (escape ? .9f : 1.14f);
        return true;
    }
    return false;
}

bool CAbaddonReactorNode::PrepareVolley( CBasePlayer *pilot )
{
    using namespace abaddon_reactor;
    const Vector center = pilot->WorldSpaceCenter();
    Vector toward = center - GetAbsOrigin();
    const float range = VectorNormalize( toward );
    if ( range < 195 || range > 1900 ) return false;
    m_vecPort = GetAbsOrigin() + toward * 96;
    trace_t cover;
    UTIL_TraceLine( GetAbsOrigin(), center, MASK_SOLID_BRUSHONLY, this, COLLISION_GROUP_NONE, &cover );
    if ( cover.DidHit() ) return false;
    Vector lead = pilot->GetAbsVelocity() * .19f;
    if ( lead.LengthSqr() > 112*112 ) { VectorNormalize(lead); lead *= 112; }
    UTIL_TraceLine( m_vecPort, center + lead, MASK_SOLID_BRUSHONLY, this, COLLISION_GROUP_NONE, &cover );
    m_vecAim = center - m_vecPort;
    if ( !cover.DidHit() ) m_vecAim += lead;
    m_flRange = clamp( VectorNormalize( m_vecAim ) + 155.f, 340.f, 2000.f );
    VectorVectors( m_vecAim, m_vecRight, m_vecUp );
    m_iPattern = m_iStage == Exposed ? Ring : Fan;
    m_flRadius = m_iPattern == Ring ? 6.f : 4.f;
    if ( m_iPattern == Ring )
    {
        // Pick a real opening with space for a moving HL2 hull, then lock it.
        const int first = RandomInt( 0, RingSlots - 1 );
        bool found = false;
        for ( int i = 0; i < RingSlots; ++i )
        {
            m_iGap = (first + i) % RingSlots;
            const float theta = (m_iGap + 1) * (2*M_PI_F / RingSlots);
            const Vector side = m_vecRight * cosf(theta) + m_vecUp * sinf(theta);
            m_vecEscape = m_vecPort + (m_vecAim + side * .34f) * (m_flRange * .87f);
            UTIL_TraceHull( m_vecPort, m_vecEscape, Vector(-16,-16,-36), Vector(16,16,36),
                MASK_PLAYERSOLID_BRUSHONLY, this, COLLISION_GROUP_NONE, &cover );
            if ( !cover.startsolid && cover.fraction >= .68f )
            {
                m_vecEscape = cover.endpos;
                found = true;
                break;
            }
        }
        if ( !found ) { m_iPattern = Idle; return false; }
    }
    m_flFireAt = gpGlobals->curtime + (m_iPattern == Ring ? 1.18f : .89f);
    return true;
}

void CAbaddonReactorNode::Volley( int wave, bool fire )
{
    using namespace abaddon_reactor;
    Lane lanes[MaxLanes];
    const int count = Wave( static_cast<Pattern>(m_iPattern), wave, m_iGap, (m_iEmitter % 2 ? 1 : -1), lanes );
    const bool ring = m_iPattern == Ring;
    const float speed = ring ? 750.f + 57.f * (wave + 1) : 1050.f;
    for ( int i = 0; i < count; ++i )
    {
        Vector direction = m_vecAim + m_vecRight * lanes[i].right + m_vecUp * lanes[i].up;
        VectorNormalize( direction );
        trace_t limit;
        const Vector extent( m_flRadius, m_flRadius, m_flRadius );
        CTraceFilterSkipTwoEntities filter( this, UTIL_GetLocalPlayer(), COLLISION_GROUP_NONE );
        UTIL_TraceHull( m_vecPort, m_vecPort + direction * m_flRange, -extent, extent, MASK_SHOT, &filter, &limit );
        const float travel = m_vecPort.DistTo( limit.endpos );
        if ( limit.startsolid || travel < 36 ) continue;
        if ( !fire ) { DrawRay( m_vecPort, limit.endpos, false ); continue; }
        const AbaddonBoltSpec spec = { ABADDON_BOLT_PLASMA, ring ? 17.f : 14.f, 0, 0, m_flRadius, travel, 3.2f };
        AbaddonLaunchBolt( this, m_vecPort, direction * speed, spec, m_iEmitter );
    }
}

void CAbaddonReactorNode::TickEmitter( CBasePlayer *pilot )
{
    using namespace abaddon_reactor;
    const float now = gpGlobals->curtime;
    if ( m_iPattern == Idle )
    {
        if ( now < m_flNextWarning ) return;
        const bool escape = m_iStage == Evacuating;
        const bool preferBeam = escape || m_iEmitter % 3 == 1;
        bool prepared = preferBeam && PrepareBeam( pilot->WorldSpaceCenter() );
        if ( !prepared && !escape ) prepared = PrepareVolley( pilot );
        if ( !prepared && !preferBeam ) prepared = PrepareBeam( pilot->WorldSpaceCenter() );
        if ( !prepared )
        {
            m_flNextWarning = now + .65f;
            return;
        }
        ++m_iEmitter;
    }
    const float rest = m_iStage == Cooling ? 2.25f + .25f * m_iCooling :
        m_iStage == Evacuating ? 3.75f : 1.74f + .56f * GetHealth() / 315.f;
    if ( m_iPattern == Beam )
    {
        const bool live = now >= m_flFireAt;
        if ( now >= m_flFireAt + .48f ) { ResetAttack(rest); return; }
        const Vector extent( m_flRadius, m_flRadius, m_flRadius );
        for ( int i = 0; i < m_iBeams; ++i )
        {
            trace_t hit;
            UTIL_TraceHull( m_vecRayStart[i], m_vecRayEnd[i], -extent, extent, MASK_SHOT, this, COLLISION_GROUP_NONE, &hit );
            DrawRay( m_vecRayStart[i], live ? hit.endpos : m_vecRayEnd[i], live );
            if ( live && !m_bBeamHit && hit.m_pEnt == pilot )
            {
                const float damage = m_iStage == Evacuating ? 21.f : m_iStage == Exposed ? 30.f : 24.f;
                pilot->TakeDamage( CTakeDamageInfo( this, this, damage, DMG_ENERGYBEAM ) );
                m_bBeamHit = true;
            }
        }
        return;
    }
    const int total = m_iPattern == Ring ? 3 : 2;
    if ( now < m_flFireAt )
    {
        for ( int i = m_iWave; i < total; ++i ) Volley( i, false );
        if ( m_iPattern == Ring ) DrawRay( m_vecPort, m_vecEscape, false, true );
        return;
    }
    Volley( m_iWave++, true );
    if ( m_iWave >= total ) ResetAttack( rest );
    else m_flFireAt += m_iPattern == Ring ? .25f : .19f;
}

void CAbaddonReactorNode::ReactorThink()
{
    CBasePlayer *pilot = UTIL_GetLocalPlayer();
    const float now = gpGlobals->curtime;
    SetNextThink( now + .05f );
    if ( !pilot || !pilot->IsAlive() ) return;
    if ( m_iStage == Waiting )
    {
        m_iStage = Cooling;
        ResetAttack( 1.8f );
        UTIL_CenterPrintAll( "#Ab_ReactorCool" );
        if ( m_iCooling == 0 ) { m_iStage = Heating; m_flPhaseAt = now + 4.2f; }
    }
    if ( m_iStage == Heating && now >= m_flPhaseAt )
    {
        m_iStage = Exposed;
        ResetAttack( 1.8f );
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
        if ( Q_stricmp( STRING( gpGlobals->mapname ), "d6_rogue_reactor" ) &&
             Q_stricmp( STRING( gpGlobals->mapname ), "d6_geo_bsp_rogue_reactor" ) ) return;
        UTIL_PrecacheOther( "abaddon_reactor_core" );
    }
    virtual void LevelInitPostEntity()
    {
        if ( Q_stricmp( STRING( gpGlobals->mapname ), "d6_rogue_reactor" ) &&
             Q_stricmp( STRING( gpGlobals->mapname ), "d6_geo_bsp_rogue_reactor" ) ) return;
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
