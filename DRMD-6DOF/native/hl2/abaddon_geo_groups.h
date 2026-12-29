#ifndef ABADDON_GEO_GROUPS_H
#define ABADDON_GEO_GROUPS_H

// Keep the two socket bits in the unused high bits of the fracture byte.
// The layout and the lower six face bits are unchanged for converted maps.
static abaddon::GeoPiece GeoUnpack( const abaddon::GeoCell &c )
{
    abaddon::GeoPiece p={};
    for ( int j=0; j<3; ++j )
    {
        p.bounds.lo[j]=c.lo[j];
        p.bounds.hi[j]=c.hi[j];
    }
    p.finish=c.finish;
    p.scars=c.scars;
    p.facade=c.facade;
    p.support=c.support;
    return p;
}

static void GeoRollback( CUtlVector<CAbaddonGeo*> &made )
{
    for ( int i=0; i<made.Count(); ++i )
    {
        made[i]->SetSolid(SOLID_NONE);
        UTIL_Remove(made[i]);
    }
    made.RemoveAll();
}

static bool GeoPack( const abaddon::GeoPiece *parts, int count, bool live, CUtlVector<CAbaddonGeo*> &made )
{
    for ( int i=0; i<count; )
    {
        if ( gEntList.NumberOfEdicts()>=MAX_EDICTS-193 ) return false;
        CAbaddonGeo *e=static_cast<CAbaddonGeo*>(CreateEntityByName("d6_geomod"));
        if ( !e ) return false;
        e->m_live=live;
        Vector lo(16384,16384,16384), hi=-lo;
        char *wire=e->m_compound.GetForModify();
        int first=i;
        for ( ; i<count && i-first<abaddon::GeoCells; ++i )
        {
            const abaddon::GeoPiece &p=parts[i];
            Vector a,b;
            for ( int j=0; j<3; ++j )
            {
                a[j]=MIN(lo[j],p.bounds.lo[j]);
                b[j]=MAX(hi[j],p.bounds.hi[j]);
            }
            if ( b.x-a.x>8192 || b.y-a.y>8192 || b.z-a.z>8192 ) break;
            lo=a;
            hi=b;
            for ( int j=0; j<6; ++j )
            {
                float x=(j<3 ? p.bounds.lo : p.bounds.hi)[j%3];
                Q_snprintf(wire,5,"%04x",32768+(int)(x*2));
                wire+=4;
            }
            Q_snprintf(wire,7,"%x%02x%03x",p.finish,p.scars|(p.support<<6),p.facade);
            wire+=6;
        }
        if ( first==i ) { UTIL_Remove(e); return false; }
        e->SetAbsOrigin((hi+lo)*.5f);
        e->m_size=hi-lo;
        if ( DispatchSpawn(e)<0 || e->IsMarkedForDeletion() )
        {
            UTIL_Remove(e);
            return false;
        }
        made.AddToTail(e);
    }
    return true;
}

struct GeoLink
{
    CAbaddonGeo *owner;
    int cell;
    float base;
    static int Compare( const GeoLink *a, const GeoLink *b )
    {
        return a->base<b->base ? -1 : a->base>b->base ? 1 : 0;
    }
};

static int s_geoFallen;
static float s_nextFall;

// A network group is a packaging detail. Connectivity is between actual cells
// across ALL groups. Infer sockets once, before any originals are removed.
static void GeoCheckGroups( bool seed )
{
    CUtlVector<GeoLink> links, detached, panes;
    CUtlVector<abaddon::GeoSupport> nodes;
    CBaseEntity *ent=NULL;
    bool unassigned=false;
    while ( (ent=gEntList.FindEntityByClassname(ent,"d6_geomod"))!=NULL )
    {
        CAbaddonGeo *e=static_cast<CAbaddonGeo*>(ent);
        if ( !e->Structural() ) continue;
        for ( int j=0; j<e->m_cells.Count(); ++j )
        {
            const abaddon::GeoCell &c=e->m_cells[j];
            GeoLink l={e,j,c.lo.z};
            if ( c.finish==8 ) { panes.AddToTail(l); continue; }
            abaddon::GeoSupport node={};
            node.index=links.AddToTail(l);
            node.box=GeoUnpack(c).bounds;
            node.fixed=c.support==2;
            if ( !c.support ) unassigned=true;
            nodes.AddToTail(node);
        }
    }
    if ( (seed && !unassigned) || (!nodes.Count() && !panes.Count()) ) return;
    abaddon::GeoSupport::Resolve(nodes.Base(),nodes.Count());
    if ( seed )
    {
        CUtlVector<float> bottom;
        bottom.SetCount(nodes.Count());
        for ( int i=0; i<nodes.Count(); ++i ) bottom[i]=16384.f;
        for ( int i=0; i<nodes.Count(); ++i )
        {
            int root=abaddon::GeoSupport::Root(nodes.Base(),i);
            bottom[root]=MIN(bottom[root],nodes[i].box.lo[2]);
        }
        for ( int i=0; i<nodes.Count(); ++i )
        {
            const GeoLink &l=links[nodes[i].index];
            abaddon::GeoCell &c=l.owner->m_cells[l.cell];
            if ( c.support ) continue;
            c.support=l.base==bottom[abaddon::GeoSupport::Root(nodes.Base(),i)] ? 2 : 1;
            // Preserve the original foundation across saves and later cuts.
            char byte[3];
            Q_snprintf(byte,sizeof(byte),"%02x",c.scars|(c.support<<6));
            Q_memcpy(l.owner->m_compound.GetForModify()+l.cell*abaddon::GeoCellBytes+25,byte,2);
        }
        return;
    }
    for ( int i=0; i<nodes.Count(); ++i )
        if ( !nodes[i].fixed ) detached.AddToTail(links[nodes[i].index]);
    for ( int i=0; i<panes.Count(); ++i )
    {
        const GeoLink &pane=panes[i];
        abaddon::GeoBox box=GeoUnpack(pane.owner->m_cells[pane.cell]).bounds;
        bool framed=false;
        for ( int j=0; j<nodes.Count() && nodes[j].box.lo[0]<=box.hi[0]; ++j )
            if ( nodes[j].fixed && abaddon::GeoSupport::Touch(nodes[j].box,box) ) { framed=true; break; }
        if ( !framed ) detached.AddToTail(pane);
    }
    if ( !detached.Count() ) return;

    // Start with the lowest floor. Reserve survivors and debris before
    // releasing each group. A burst must not consume the last engine edicts.
    detached.Sort(GeoLink::Compare);
    const int batch=MIN(24,MAX(0,MAX_EDICTS-196-gEntList.NumberOfEdicts()));
    const int take=MIN(batch,detached.Count());
    if ( take<detached.Count() ) s_nextFall=gpGlobals->curtime+.10f;
    for ( int k=0; k<take; ++k )
    {
        CAbaddonGeo *old=detached[k].owner;
        if ( !old ) continue;
        bool discard[abaddon::GeoCells]={};
        for ( int j=k; j<take; ++j )
            if ( detached[j].owner==old ) { discard[detached[j].cell]=true; detached[j].owner=NULL; }
        CUtlVector<abaddon::GeoPiece> kept;
        CUtlVector<CAbaddonGeo*> made;
        for ( int j=0; j<old->m_cells.Count(); ++j )
            if ( !discard[j] ) kept.AddToTail(GeoUnpack(old->m_cells[j]));
        bool ok=GeoPack(kept.Base(),kept.Count(),old->m_live,made);
        int first=made.Count();
        for ( int j=0; ok && j<old->m_cells.Count(); ++j )
        {
            if ( !discard[j] ) continue;
            const abaddon::GeoCell &c=old->m_cells[j];
            CAbaddonGeo *e=static_cast<CAbaddonGeo*>(CreateEntityByName("d6_geomod"));
            if ( !e ) { ok=false; break; }
            e->m_live=old->m_live;
            e->m_size=c.hi-c.lo;
            e->SetAbsOrigin((c.lo+c.hi)*.5f);
            e->m_finish=c.finish;
            e->m_facade=c.facade;
            e->m_scars=c.scars;
            if ( DispatchSpawn(e)<0 || e->IsMarkedForDeletion() ) { UTIL_Remove(e); ok=false; break; }
            made.AddToTail(e);
        }
        if ( !ok ) { GeoRollback(made); continue; }
        old->SetSolid(SOLID_NONE);
        UTIL_Remove(old);
        for ( int j=first; j<made.Count(); ++j ) { made[j]->Drop(); ++s_geoFallen; }
    }
}
#endif
