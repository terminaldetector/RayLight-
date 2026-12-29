#ifndef ABADDON_GEOMOD_SERVER_H
#define ABADDON_GEOMOD_SERVER_H

#include "igamesystem.h"
#include "entitylist.h"
#include "abaddon_structure.h"
#include "hl2/abaddon_geo_cells.h"
#include "physics_shared.h"
#include "itempents.h"
#include "recipientfilter.h"
#include "IEffects.h"

static void AbaddonUseCircuit( int number );
static bool s_structureDirty;
static bool AbaddonSpace() { return FStrEq( STRING( gpGlobals->mapname ), "d6_geo_orbit" ); }

static ConVar d6_geomod_rockets( "d6_geomod_rockets", "1", FCVAR_REPLICATED,
    "Upper plasma feed fires rockets: 0 off, 1 on GeoMod maps, 2 on all maps", true, 0, true, 2 );

class CAbaddonGeo : public CBaseEntity
{
public:
    DECLARE_CLASS( CAbaddonGeo, CBaseEntity );
    DECLARE_SERVERCLASS();
    DECLARE_DATADESC();

    CNetworkVar( int, m_facade );
    CNetworkString( m_compound, abaddon::GeoWire );
    CPhysCollide *m_compoundHull;
    CUtlVector<abaddon::GeoCell> m_cells;
    bool Compound() const { return m_compound.Get()[0]!=0; }

    bool KeyValue( const char *key, const char *value ) OVERRIDE
    {
        if ( FStrEq(key,"compound") )
        {
            if ( Q_strlen(value)>=abaddon::GeoWire ) return false;
            Q_strncpy(m_compound.GetForModify(),value,abaddon::GeoWire);
            return true;
        }
        return BaseClass::KeyValue(key,value);
    }
    bool TestCollision( const Ray_t &ray, unsigned mask, trace_t &tr ) OVERRIDE
    {
        return abaddon::GeoCell::Trace(m_cells.Base(),m_cells.Count(),ray,mask,tr);
    }
    bool LoadCells()
    {
        m_cells.SetCount(abaddon::GeoCells);
        int n=abaddon::GeoCell::Decode(m_compound.Get(),m_cells.Base());
        m_cells.SetCountNonDestructively(n);
        return n>0;
    }
    bool BuildCompound()
    {
        if ( !LoadCells() ) return false;
        CPhysConvex *hulls[abaddon::GeoCells];
        const Vector origin=GetAbsOrigin();
        for ( int i=0; i<m_cells.Count(); ++i )
        {
            const abaddon::GeoCell &cell=m_cells[i];
            Vector points[8], *ptrs[8];
            for ( int k=0; k<8; ++k )
            {
                for ( int j=0; j<3; ++j )
                    points[k][j]=((k&(1<<j)) ? cell.hi[j] : cell.lo[j])-origin[j];
                ptrs[k]=&points[k];
            }
            hulls[i]=physcollision->ConvexFromVerts(ptrs,8);
            if ( !hulls[i] )
            {
                for ( int j=0; j<i; ++j ) physcollision->ConvexFree(hulls[j]);
                return false;
            }
        }
        m_compoundHull=physcollision->ConvertConvexToCollide(hulls,m_cells.Count());
        if ( !m_compoundHull ) return false;
        VPhysicsSetObject(PhysModelCreateCustom(this,m_compoundHull,origin,vec3_angle,"GeoMod",true));
        AddSolidFlags(FSOLID_CUSTOMRAYTEST|FSOLID_CUSTOMBOXTEST);
        return VPhysicsGetObject()!=NULL;
    }
    void OnRestore() OVERRIDE
    {
        BaseClass::OnRestore();
        if ( Compound() )
        {
            if ( VPhysicsGetObject() ) LoadCells();
            else if ( !BuildCompound() ) Warning("GeoMod: cannot restore compound collision\n");
        }
    }
    void VPhysicsDestroyObject() OVERRIDE
    {
        BaseClass::VPhysicsDestroyObject();
        if ( m_compoundHull )
        {
            physcollision->DestroyCollide(m_compoundHull);
            m_compoundHull=NULL;
        }
    }

    Vector m_size;
    bool m_placed, m_falling;
    int m_support, m_circuit;
    float m_fallStart, m_lastMove;
    Vector m_drift;
    bool Structural() { return !m_falling && m_support != 3 && !IsMarkedForDeletion(); }
    abaddon::GeoBox Bounds()
    {
        abaddon::GeoBox box;
        const Vector pos = GetAbsOrigin();
        for ( int j = 0; j < 3; ++j )
        {
            box.lo[j] = pos[j] - m_size[j]*.5f;
            box.hi[j] = pos[j] + m_size[j]*.5f;
        }
        return box;
    }
    void Drop();
    void FallThink();
    void Shatter();
    void Precache() OVERRIDE
    {
        BaseClass::Precache();
        PrecacheModel( "models/brokenglass_piece.mdl" );
        PrecacheScriptSound( "Breakable.MatGlass" );
        PrecacheScriptSound( "Breakable.MatMetal" );
        PrecacheScriptSound( "Buttons.snd14" );
    }
    int ObjectCaps() OVERRIDE
    {
        return (BaseClass::ObjectCaps() & ~FCAP_ACROSS_TRANSITION) |
            ((m_finish == 10 || m_finish == 12) ? FCAP_IMPULSE_USE : 0);
    }
    void Use( CBaseEntity *activator, CBaseEntity *, USE_TYPE, float ) OVERRIDE
    {
        if ( activator && activator->IsPlayer() && (m_finish == 10 || m_finish == 12) )
            AbaddonUseCircuit( m_circuit );
    }
    CNetworkVar( int, m_finish );
    CNetworkVar( int, m_scars );
    // Model-less entities normally have transmission disabled.
    int UpdateTransmitState() OVERRIDE { return SetTransmitState( m_support == 3 ? FL_EDICT_ALWAYS : FL_EDICT_PVSCHECK ); }
    void Spawn() OVERRIDE
    {
        BaseClass::Spawn();
        Precache();
        const float limit=m_support==3 ? 32768.f : Compound() ? 8192.f : 4096.f;
        if ( !m_size.IsValid() || m_size.x <= 0 || m_size.y <= 0 || m_size.z <= 0 ||
             m_size.x > limit || m_size.y > limit || m_size.z > limit )
        {
            UTIL_Remove( this );
            return;
        }
        SetMoveType( MOVETYPE_NONE );
        SetSolid( SOLID_BBOX );
        UTIL_SetSize( this, -0.5f*m_size, 0.5f*m_size );
        AddEffects( EF_NOSHADOW );
        if ( m_support == 3 )
        {
            AddSolidFlags( FSOLID_NOT_SOLID );
            return;
        }
        if ( Compound() )
        {
            if ( !BuildCompound() ) { Warning("GeoMod: invalid compound\n"); UTIL_Remove(this); return; }
        }
        else VPhysicsInitStatic();
        m_takedamage = DAMAGE_EVENTS_ONLY;
    }
    void TraceAttack( const CTakeDamageInfo &info, const Vector &dir, trace_t *tr,
                      CDmgAccumulator *accumulator ) OVERRIDE;
};

LINK_ENTITY_TO_CLASS( d6_geomod, CAbaddonGeo );
IMPLEMENT_SERVERCLASS_ST( CAbaddonGeo, DT_AbaddonGeo )
    SendPropString( SENDINFO( m_compound ) ),
    SendPropInt( SENDINFO( m_facade ), 12, SPROP_UNSIGNED ),
    SendPropInt( SENDINFO( m_scars ), 6, SPROP_UNSIGNED ),
    SendPropInt( SENDINFO( m_finish ), 4, SPROP_UNSIGNED ),
END_SEND_TABLE()
BEGIN_DATADESC( CAbaddonGeo )
    DEFINE_ARRAY( m_compound, FIELD_CHARACTER, abaddon::GeoWire ),
    DEFINE_KEYFIELD( m_facade, FIELD_INTEGER, "facade" ),
    DEFINE_KEYFIELD( m_support, FIELD_INTEGER, "support" ),
    DEFINE_KEYFIELD( m_circuit, FIELD_INTEGER, "circuit" ),
    DEFINE_FIELD( m_scars, FIELD_INTEGER ),
    DEFINE_FIELD( m_falling, FIELD_BOOLEAN ),
    DEFINE_FIELD( m_fallStart, FIELD_TIME ),
    DEFINE_FIELD( m_lastMove, FIELD_TIME ),
    DEFINE_FIELD( m_drift, FIELD_VECTOR ),
    DEFINE_THINKFUNC( FallThink ),
    DEFINE_FIELD( m_placed, FIELD_BOOLEAN ),
    DEFINE_KEYFIELD( m_size, FIELD_VECTOR, "dimensions" ),
    DEFINE_KEYFIELD( m_finish, FIELD_INTEGER, "finish" ),
END_DATADESC()

void CAbaddonGeo::Shatter()
{
    const Vector center = GetAbsOrigin();
    const bool glass = m_finish == 8;
    AddSolidFlags( FSOLID_NOT_SOLID );
    if ( glass )
    {
        CPASFilter near( center );
        te->BreakModel( near, 0, center, vec3_angle, m_size, Vector(0,0,80),
            modelinfo->GetModelIndex("models/brokenglass_piece.mdl"), 130, 14, 1.25f, BREAK_GLASS );
        EmitSound( "Breakable.MatGlass" );
    }
    else
    {
        UTIL_Smoke( center, 3, 12 );
        g_pEffects->Sparks( center, 2, 2 );
        if ( m_size.LengthSqr() > 128*128 ) EmitSound( "Breakable.MatMetal" );
    }
    UTIL_Remove( this );
}

void CAbaddonGeo::Drop()
{
    m_falling = true;
    m_takedamage = DAMAGE_NO;
    AddSolidFlags( FSOLID_NOT_SOLID );
    VPhysicsDestroyObject();
    m_fallStart = m_lastMove = gpGlobals->curtime;
    m_drift = AbaddonSpace() ? Vector(64, (entindex()&1) ? 90 : -90, 46) : vec3_origin;
    SetThink( &CAbaddonGeo::FallThink );
    SetNextThink( gpGlobals->curtime + .04f );
}

void CAbaddonGeo::FallThink()
{
    const float now = gpGlobals->curtime;
    const float dt = clamp( now - m_lastMove, 0.f, .15f );
    m_lastMove = now;
    if ( !AbaddonSpace() ) m_drift.z -= 600.f * dt;
    const Vector pos = GetAbsOrigin(), half = m_size*.48f;
    trace_t tr;
    UTIL_TraceHull( pos, pos + m_drift*dt, -half, half, MASK_SOLID, this, COLLISION_GROUP_DEBRIS, &tr );
    UTIL_SetOrigin( this, tr.endpos );
    CAbaddonGeo *pane = dynamic_cast<CAbaddonGeo*>(tr.m_pEnt);
    if ( pane && pane->m_finish == 8 && !pane->IsMarkedForDeletion() ) pane->Shatter();
    else if ( tr.DidHit() || now-m_fallStart > 3.0f ) { Shatter(); return; }
    SetNextThink( now + .04f );
}

static void AbaddonCheckStructure()
{
    CUtlVector<abaddon::GeoSupport> parts;
    CUtlVector<CAbaddonGeo*> refs, panes;
    CBaseEntity *ent = NULL;
    while ( (ent = gEntList.FindEntityByClassname(ent,"d6_geomod")) != NULL )
    {
        CAbaddonGeo *part = static_cast<CAbaddonGeo*>(ent);
        if ( !part->Structural() || part->Compound() || part->m_circuit ) continue;
        if ( part->m_finish == 8 )
        {
            if ( part->m_support == 1 ) panes.AddToTail(part);
            continue;
        }
        abaddon::GeoSupport node = {};
        node.box = part->Bounds();
        node.index = refs.AddToTail(part);
        node.fixed = part->m_support != 1;
        parts.AddToTail(node);
    }
    abaddon::GeoSupport::Resolve( parts.Base(), parts.Count() );
    for ( int i=0; i<parts.Count(); ++i )
        if ( !parts[i].fixed ) refs[parts[i].index]->Drop();
    // A mounted window needs a surviving frame but cannot hold up a building.
    for ( int p=0; p<panes.Count(); ++p )
    {
        const abaddon::GeoBox box = panes[p]->Bounds();
        bool framed = false;
        for ( int j=0; j<parts.Count() && parts[j].box.lo[0]<=box.hi[0]; ++j )
            if ( parts[j].fixed && abaddon::GeoSupport::Touch(parts[j].box,box) )
            {
                framed = true;
                break;
            }
        if ( !framed ) panes[p]->Shatter();
    }
}

// Queue changes until after traces, blast occlusion tests and physics callbacks.
// Reserve replacement entities before removing anything. A failed split must
// never erase a room, leave invisible collision or exhaust Source edicts.
class CAbaddonExcavation : public CAutoGameSystemPerFrame
{
    struct Hit { Vector point; float radius; };
    typedef abaddon::GeoPiece Piece;
    CUtlVector<Hit> m_queue;
    int m_joins, m_refused;

    static int Compact( CUtlVector<Piece> &pieces )
    {
        const int n = pieces.Count();
        pieces.SetCountNonDestructively( Piece::Compact(pieces.Base(),n) );
        return n-pieces.Count();
    }

    // Include one spare grid cell for an exact join to an adjacent fragment.
    bool Nearby( const abaddon::GeoBox &box ) const
    {
        for ( int i = 0; i < m_queue.Count(); ++i )
        {
            const Hit &hit = m_queue[i];
            const float r = hit.radius + 16.f;
            int j = 0;
            for ( ; j < 3; ++j )
                if ( box.lo[j] > hit.point[j]+r || box.hi[j] < hit.point[j]-r ) break;
            if ( j == 3 ) return true;
        }
        return false;
    }

    static bool Fits( const CUtlVector<Piece> &pieces, int freePieces, int freeEdicts )
    {
        if ( pieces.Count() > freePieces ) return false;
        for ( int i = 0; i < pieces.Count(); ++i )
            if ( pieces[i].original < 0 && --freeEdicts < 0 ) return false;
        return true;
    }

    // A compound is immutable. Rebuild only the spatial groups intersected
    // by this tick. Keep all replacements or leave the original untouched.
    void Repack( CAbaddonGeo *source, int &total )
    {
        CUtlVector<Piece> parts, next;
        for ( int i=0; i<source->m_cells.Count(); ++i )
        {
            const abaddon::GeoCell &c=source->m_cells[i];
            Piece p={};
            for ( int j=0; j<3; ++j )
            {
                p.bounds.lo[j]=c.lo[j];
                p.bounds.hi[j]=c.hi[j];
            }
            p.finish=c.finish;
            p.scars=c.scars;
            p.facade=c.facade;
            p.original=i;
            parts.AddToTail(p);
        }
        int last=-1;
        for ( int i=0; i<m_queue.Count(); ++i )
        {
            const Hit &hit=m_queue[i];
            next.RemoveAll();
            bool changed=false;
            for ( int j=0; j<parts.Count(); ++j )
            {
                abaddon::GeoCut cut;
                const Piece &p=parts[j];
                if ( !cut.Carve(p.bounds,hit.point.Base(),hit.radius) ) { next.AddToTail(p); continue; }
                changed=true;
                for ( int k=0; k<cut.count; ++k ) next.AddToTail(p.Slice(cut.pieces[k]));
            }
            if ( !changed ) continue;
            const int saved=Compact(next);
            const int groups=(next.Count()+abaddon::GeoCells-1)/abaddon::GeoCells;
            if ( total-1+groups>768 || (groups && gEntList.NumberOfEdicts()+groups>=MAX_EDICTS-192) )
            {
                ++m_refused;
                continue;
            }
            m_joins+=saved;
            parts.Swap(next);
            last=i;
        }
        if ( last<0 ) return;
        CUtlVector<CAbaddonGeo*> made;
        for ( int i=0; i<parts.Count(); i+=abaddon::GeoCells )
        {
            CAbaddonGeo *e=static_cast<CAbaddonGeo*>(CreateEntityByName("d6_geomod"));
            if ( e )
            {
                Vector lo(16384,16384,16384), hi=-lo;
                char *wire=e->m_compound.GetForModify();
                for ( int k=i; k<MIN(i+abaddon::GeoCells,parts.Count()); ++k )
                {
                    const Piece &p=parts[k];
                    for ( int j=0; j<3; ++j )
                    {
                        lo[j]=MIN(lo[j],p.bounds.lo[j]);
                        hi[j]=MAX(hi[j],p.bounds.hi[j]);
                    }
                    for ( int j=0; j<6; ++j )
                    {
                        float x=(j<3 ? p.bounds.lo : p.bounds.hi)[j%3];
                        Q_snprintf(wire,5,"%04x",32768+(int)(x*2));
                        wire+=4;
                    }
                    Q_snprintf(wire,7,"%x%02x%03x",p.finish,p.scars,p.facade);
                    wire+=6;
                }
                e->SetAbsOrigin((hi+lo)*.5f);
                e->m_size=hi-lo;
                if ( DispatchSpawn(e)>=0 && !e->IsMarkedForDeletion() )
                {
                    made.AddToTail(e);
                    continue;
                }
                UTIL_Remove(e);
            }
            for ( int j=0; j<made.Count(); ++j ) UTIL_Remove(made[j]);
            ++m_refused;
            return;
        }
        total+=made.Count()-1;
        source->SetSolid(SOLID_NONE);
        UTIL_Remove(source);
        UTIL_Smoke(m_queue[last].point,m_queue[last].radius*.048f,16);
    }

    void Excavate()
    {
        CUtlVector<CAbaddonGeo *> old, spawned, groups;
        CUtlVector<Piece> plan, next;
        CUtlVector<int> accepted;
        int total = 0, joins = 0;
        CBaseEntity *e = NULL;
        while ( (e = gEntList.FindEntityByClassname(e,"d6_geomod")) != NULL )
        {
            if ( e->IsMarkedForDeletion() ) continue;
            ++total;
            CAbaddonGeo *wall = static_cast<CAbaddonGeo *>(e);
            if ( !wall->Structural() || (wall->m_finish >= 10 && wall->m_finish <= 12) ) continue;
            Piece piece;
            piece.bounds = wall->Bounds();
            if ( !Nearby(piece.bounds) ) continue;
            if ( wall->Compound() ) { groups.AddToTail(wall); continue; }
            if ( wall->m_finish == 8 )
            {
                abaddon::GeoCut cut;
                for ( int i = 0; i < m_queue.Count(); ++i )
                    if ( cut.Carve(piece.bounds,m_queue[i].point.Base(),m_queue[i].radius) )
                    {
                        wall->Shatter();
                        --total;
                        break;
                    }
                continue;
            }
            piece.finish = wall->m_finish.Get();
            piece.facade = wall->m_facade.Get();
            piece.support = wall->m_support;
            piece.circuit = wall->m_circuit;
            piece.placed = wall->m_placed;
            piece.scars = wall->m_scars.Get();
            piece.original = old.AddToTail(wall);
            plan.AddToTail(piece);
        }
        for ( int g=0; g<groups.Count(); ++g ) Repack(groups[g],total);
        if ( !old.Count() ) return;
        // Keep prior successful holes even if the next impact cannot be reserved.
        const int freePieces = 768 - total + old.Count();
        const int freeEdicts = MAX_EDICTS - 193 - gEntList.NumberOfEdicts();
        for ( int k = 0; k < m_queue.Count(); ++k )
        {
            const Hit &event = m_queue[k];
            next.RemoveAll();
            bool changed = false;
            for ( int j = 0; j < plan.Count(); ++j )
            {
                const Piece &source = plan[j];
                abaddon::GeoCut cut;
                if ( !cut.Carve(source.bounds,event.point.Base(),event.radius) )
                {
                    next.AddToTail(source);
                    continue;
                }
                changed = true;
                for ( int i = 0; i < cut.count; ++i )
                    next.AddToTail( source.Slice(cut.pieces[i]) );
            }
            if ( !changed ) continue;
            if ( !Fits(next, freePieces, freeEdicts) )
            {
                const int saved = Compact(next);
                if ( !Fits(next, freePieces, freeEdicts) ) { ++m_refused; continue; }
                joins += saved;
            }
            accepted.AddToTail(k);
            plan.Swap(next);
        }
        if ( accepted.Count() == 0 ) return;
        joins += Compact(plan);
        for ( int i = 0; i < plan.Count(); ++i )
        {
            const Piece &piece = plan[i];
            if ( piece.original >= 0 )
            {
                old[piece.original] = NULL;
                continue;
            }
            CAbaddonGeo *wall = static_cast<CAbaddonGeo *>(CreateEntityByName("d6_geomod"));
            if ( wall )
            {
                Vector center;
                for ( int j = 0; j < 3; ++j )
                {
                    center[j] = .5f*(piece.bounds.lo[j] + piece.bounds.hi[j]);
                    wall->m_size[j] = piece.bounds.hi[j] - piece.bounds.lo[j];
                }
                wall->SetAbsOrigin(center);
                wall->m_finish = piece.finish;
                wall->m_facade = piece.facade;
                wall->m_support = piece.support;
                wall->m_circuit = piece.circuit;
                wall->m_placed = piece.placed;
                wall->m_scars = piece.scars;
                if ( DispatchSpawn(wall) >= 0 && !wall->IsMarkedForDeletion() )
                {
                    spawned.AddToTail(wall);
                    continue;
                }
                UTIL_Remove(wall);
            }
            // Nothing in the original collision set has been removed yet.
            for ( int j = 0; j < spawned.Count(); ++j ) UTIL_Remove(spawned[j]);
            m_refused += accepted.Count();
            return;
        }
        for ( int i = 0; i < old.Count(); ++i )
        {
            if ( !old[i] ) continue;
            old[i]->SetSolid(SOLID_NONE);
            UTIL_Remove(old[i]);
        }
        m_joins += joins;
        s_structureDirty = true;
        for ( int i = 0; i < accepted.Count(); ++i )
        {
            const Hit &event = m_queue[accepted[i]];
            UTIL_Smoke( event.point, event.radius * .048f, 16 );
        }
    }
public:
    CAbaddonExcavation() : CAutoGameSystemPerFrame("AbaddonExcavation"), m_joins(0), m_refused(0) {}
    int Joins() const { return m_joins; }
    int Refused() const { return m_refused; }
    void Queue( const Vector &point, float radius )
    {
        if ( !point.IsValid() || radius < 16 ) return;
        radius = abaddon::GeoCut::Snap(radius);
        Vector center;
        for ( int j = 0; j < 3; ++j ) center[j] = abaddon::GeoCut::Snap( point[j] );
        for ( int i = 0; i < m_queue.Count(); ++i )
        {
            if ( m_queue[i].point != center ) continue;
            m_queue[i].radius = MAX( radius, m_queue[i].radius );
            return;
        }
        if ( m_queue.Count() >= 32 ) return;
        Hit hit = {center, radius};
        m_queue.AddToTail( hit );
    }
    void LevelShutdownPreEntity() OVERRIDE { m_queue.RemoveAll(); s_structureDirty = false; m_joins = m_refused = 0; }
    void FrameUpdatePostEntityThink() OVERRIDE
    {
        if ( m_queue.Count() ) Excavate();
        m_queue.RemoveAll();
        if ( s_structureDirty ) { s_structureDirty = false; AbaddonCheckStructure(); }
    }
};
static CAbaddonExcavation s_excavation;

// Temporary, saveable test geometry. Never remove a level-authored volume,
// trigger, or campaign brush when clearing a player's test pieces.
static int AbaddonGeoCount( bool clear, int &placed )
{
    int count = 0;
    placed = 0;
    CBaseEntity *e = NULL;
    while ( ( e = gEntList.FindEntityByClassname( e, "d6_geomod" ) ) != NULL )
    {
        if ( e->IsMarkedForDeletion() ) continue;
        ++count;
        if ( !static_cast<CAbaddonGeo *>( e )->m_placed ) continue;
        ++placed;
        if ( clear ) UTIL_Remove( e );
    }
    return count;
}

CON_COMMAND( d6_geomod_status, "Print live GeoMod pieces and Source edict usage" )
{
    int placed;
    const int count = AbaddonGeoCount( false, placed );
    Msg( "ABADDON_GEOMOD pieces=%d placed=%d edicts=%d/%d joins=%d refused=%d\n", count, placed,
        gEntList.NumberOfEdicts(), MAX_EDICTS, s_excavation.Joins(), s_excavation.Refused() );
}

CON_COMMAND( d6_geomod_clear, "Clear only player-placed GeoMod surfaces and their remnants" )
{
    if ( gpGlobals->maxClients != 1 ) return;
    int placed;
    AbaddonGeoCount( true, placed );
    if ( placed ) s_structureDirty = true;
    Msg( "ABADDON_GEOMOD cleared=%d\n", placed );
}

CON_COMMAND( d6_geomod_wall, "Aim at flat ground to place a destructible panel" )
{
    CBasePlayer *pilot = UTIL_GetCommandClient();
    int placed;
    if ( !pilot || !pilot->IsAlive() || gpGlobals->maxClients != 1 ||
         AbaddonGeoCount( false, placed ) >= 768 || gEntList.NumberOfEdicts() >= MAX_EDICTS-192 ) return;
    Vector aim;
    AngleVectors( pilot->EyeAngles(), &aim );
    trace_t tr;
    UTIL_TraceLine( pilot->EyePosition(), pilot->EyePosition() + 4096*aim, MASK_SOLID,
        pilot, COLLISION_GROUP_NONE, &tr );
    if ( !tr.DidHitWorld() || tr.startsolid || (tr.surface.flags & SURF_SKY) || tr.plane.normal.z < .95f )
    {
        Msg( "GeoMod: aim at a flat stretch of world floor.\n" );
        return;
    }
    const Vector half = fabsf(aim.x) > fabsf(aim.y) ? Vector(32,256,160) : Vector(256,32,160);
    const Vector center( abaddon::GeoCut::Snap(tr.endpos.x), abaddon::GeoCut::Snap(tr.endpos.y),
        ceilf(tr.endpos.z/16.f)*16.f + half.z );
    UTIL_TraceHull( center, center, -half, half, MASK_SOLID, NULL, COLLISION_GROUP_NONE, &tr );
    if ( tr.DidHit() )
    {
        Msg( "GeoMod: need free space for a 512 x 64 x 320 wall.\n" );
        return;
    }
    CAbaddonGeo *wall = static_cast<CAbaddonGeo *>( CreateEntityByName( "d6_geomod" ) );
    if ( !wall ) return;
    wall->SetAbsOrigin( center );
    wall->m_size = half*2.f;
    wall->m_finish = 1;
    wall->m_placed = true;
    wall->m_support = 2;
    DispatchSpawn( wall );
}

// Engine radius damage visits BodyTarget (normally a distant wall center).
// Process the explosion once, independently of how many pieces it touched.
void AbaddonGeoBlast( const Vector &point, float damage, float radius )
{
    if ( damage <= 0 || radius <= 0 || !gEntList.FindEntityByClassname( NULL, "d6_geomod" ) ) return;
    s_excavation.Queue( point, clamp( MIN( radius * 0.75f, damage * 1.6f ), 16.f, 192.f ) );
}

void CAbaddonGeo::TraceAttack( const CTakeDamageInfo &info, const Vector &dir, trace_t *tr,
                               CDmgAccumulator *accumulator )
{
    if ( info.GetDamage() > 0 && info.GetAttacker() && info.GetAttacker()->IsPlayer() &&
         (m_finish == 10 || m_finish == 12) && !(info.GetDamageType() & DMG_BLAST) )
    {
        AbaddonUseCircuit( m_circuit );
        return;
    }
    if ( info.GetDamage() > 0 && ( info.GetDamageType() & ( DMG_BULLET | DMG_BUCKSHOT | DMG_CLUB ) ) )
        s_excavation.Queue( tr->endpos + dir*8.f, info.GetDamage() >= 20.f ? 32.f : 16.f );
    BaseClass::TraceAttack( info, dir, tr, accumulator );
}
#endif
