#ifndef ABADDON_STRUCTURE_H
#define ABADDON_STRUCTURE_H
#include "abaddon_geomod_cut.h"
#include <stdlib.h>

namespace abaddon
{
// World sockets are carried only by descendants retaining the bottom face.
// 0 = legacy/static mount, 1 = dependent, 2 = foundation, 3 = render-only lining.
inline int GeoSocket( int role, float oldBase, float newBase )
{
    return role == 2 && oldBase != newBase ? 1 : role;
}
struct GeoSupport
{
    GeoBox box;
    int index, parent;
    bool fixed;

    static int Compare( const void *a, const void *b )
    {
        float d = ((const GeoSupport*)a)->box.lo[0] - ((const GeoSupport*)b)->box.lo[0];
        return d < 0 ? -1 : d > 0 ? 1 : 0;
    }

    static bool Touch( const GeoBox &a, const GeoBox &b )
    {
        int planes = 0;
        for ( int j = 0; j < 3; ++j )
        {
            if ( a.lo[j] > b.hi[j] || b.lo[j] > a.hi[j] ) return false;
            if ( a.lo[j] == b.hi[j] || b.lo[j] == a.hi[j] ) ++planes;
        }
        return planes <= 1; // sharing only an edge or corner carries no load
    }

    static int Root( GeoSupport *v, int i )
    {
        while ( v[i].parent != i )
        {
            v[i].parent = v[v[i].parent].parent;
            i = v[i].parent;
        }
        return i;
    }

    // One sweep per dirty simulation tick, not per projectile or per frame.
    static void Resolve( GeoSupport *v, int n )
    {
        if ( n == 0 ) return;
        qsort( v, n, sizeof(*v), Compare );
        for ( int i = 0; i < n; ++i ) v[i].parent = i;
        for ( int i = 0; i < n; ++i )
        {
            int a = Root( v, i );
            for ( int j = i+1; j < n && v[j].box.lo[0] <= v[i].box.hi[0]; ++j )
            {
                if ( !Touch( v[i].box, v[j].box ) ) continue;
                int b = Root( v, j );
                v[b].parent = a;
                v[a].fixed = v[a].fixed || v[b].fixed;
            }
        }
        for ( int i = 0; i < n; ++i ) v[i].fixed = v[Root(v,i)].fixed;
    }
};
}
#endif
