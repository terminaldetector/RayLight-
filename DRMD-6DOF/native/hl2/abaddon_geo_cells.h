#ifndef ABADDON_GEO_CELLS_H
#define ABADDON_GEO_CELLS_H
#include "collisionutils.h"

// Version 1 of the map compiler's compound key. Sent in the entity baseline
// and after every rebuild, so a late joiner needs no hit history or sidecar.
namespace abaddon
{
enum { GeoCellBytes=30, GeoCells=16, GeoWire=GeoCellBytes*GeoCells+1 };

struct GeoCell
{
    Vector lo,hi;
    int finish,scars,facade,support;
    static int Read( const char *&p, int width )
    {
        int result=0;
        for ( int i=0; i<width; ++i )
        {
            char c=*p++;
            if ( (c<'0' || c>'9') && (c<'a' || c>'f') ) return -1;
            result=result*16+(c<='9' ? c-'0' : c-'a'+10);
        }
        return result;
    }
    static int Decode( const char *s, GeoCell *cells )
    {
        int bytes=Q_strlen(s);
        if ( bytes>=GeoWire || bytes%GeoCellBytes ) return 0;
        int n=bytes/GeoCellBytes;
        for ( int i=0; i<n; ++i )
        {
            GeoCell &c=cells[i];
            for ( int j=0; j<6; ++j )
            {
                int q=Read(s,4);
                if ( q<0 ) return 0;
                (j<3?c.lo:c.hi)[j%3]=(q-32768)*.5f;
                if ( j>=3 && (c.lo[j-3]>=c.hi[j-3] || c.hi[j-3]-c.lo[j-3]>4096) ) return 0;
            }
            c.finish=Read(s,1);
            c.scars=Read(s,2);
            c.facade=Read(s,3);
            if ( c.finish<0 || c.scars<0 || c.scars>191 || c.facade<0 ) return 0;
            c.support=c.scars>>6;
            c.scars&=63;
        }
        return n;
    }

    // Trace each solid, never the enclosing AABB. This is shared by client
    // prediction, bullets and authoritative hull movement.
    static bool Trace( const GeoCell *cells, int n, const Ray_t &ray, unsigned mask, trace_t &tr )
    {
        if ( !(mask & CONTENTS_SOLID) ) return false;
        bool hit=false;
        for ( int i=0; i<n; ++i )
        {
            trace_t candidate;
            candidate.dispFlags=0;
            float exitFraction=0.f;
            if ( !IntersectRayWithBox(ray,cells[i].lo,cells[i].hi,0.f,&candidate,&exitFraction) ) continue;
            if ( hit && !candidate.startsolid && tr.fraction<=candidate.fraction ) continue;
            static_cast<CBaseTrace&>(tr)=static_cast<CBaseTrace&>(candidate);
            tr.fractionleftsolid=exitFraction;
            tr.contents=CONTENTS_SOLID;
            tr.surface.name="**studio**";
            tr.surface.flags=0;
            tr.surface.surfaceProps=0;
            hit=true;
            if ( tr.allsolid ) break;
        }
        return hit;
    }
};
}
#endif
