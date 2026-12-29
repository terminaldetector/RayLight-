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

// A frame is planned as boxes, with a link to any unchanged server solid.
// Only cut faces expose substrate. Joins preserve the two outer end caps.
struct GeoPiece
{
    GeoBox bounds;
    int finish, support, circuit, original, scars;
    bool placed;
    int facade;

    GeoPiece Slice( const GeoBox &box ) const
    {
        GeoPiece part = *this;
        part.bounds = box;
        part.original = -1;
        part.support = GeoSocket( support, bounds.lo[2], box.lo[2] );
        for ( int j = 0; j < 3; ++j )
        {
            if ( bounds.lo[j] != box.lo[j] ) part.scars |= 1 << (2*j);
            if ( bounds.hi[j] != box.hi[j] ) part.scars |= 2 << (2*j);
        }
        return part;
    }

    bool Join( const GeoPiece &next, int axis )
    {
        if ( (original >= 0 && next.original >= 0) || circuit || next.circuit ||
             facade != next.facade || finish != next.finish || support != next.support || placed != next.placed ||
             (axis == 2 && support == 2) || bounds.hi[axis] != next.bounds.lo[axis] ||
             next.bounds.hi[axis] - bounds.lo[axis] > 4096.f ) return false;
        for ( int j = 0; j < 3; ++j )
            if ( j != axis && (bounds.lo[j] != next.bounds.lo[j] ||
                              bounds.hi[j] != next.bounds.hi[j]) ) return false;
        const int low = 1 << (2*axis), high = low << 1;
        scars = (scars & next.scars & ~(low|high)) | (scars & low) | (next.scars & high);
        bounds.hi[axis] = next.bounds.hi[axis];
        original = -1;
        return true;
    }

    template<int axis>
    static int Compare( const void *left, const void *right )
    {
        const GeoBox &a = ((const GeoPiece*)left)->bounds, &b = ((const GeoPiece*)right)->bounds;
        for ( int j = 0; j < 3; ++j )
        {
            if ( j == axis ) continue;
            if ( a.lo[j] != b.lo[j] ) return a.lo[j] < b.lo[j] ? -1 : 1;
            if ( a.hi[j] != b.hi[j] ) return a.hi[j] < b.hi[j] ? -1 : 1;
        }
        return a.lo[axis] == b.lo[axis] ? 0 : a.lo[axis] < b.lo[axis] ? -1 : 1;
    }

    template<int axis>
    static int Fold( GeoPiece *v, int n )
    {
        if ( n < 2 ) return n;
        qsort( v, n, sizeof(*v), Compare<axis> );
        int kept = 1;
        for ( int i = 1; i < n; ++i )
            if ( !v[kept-1].Join(v[i],axis) ) v[kept++] = v[i];
        return kept;
    }

    static int Compact( GeoPiece *v, int n )
    {
        return Fold<2>(v, Fold<1>(v, Fold<0>(v,n)));
    }
};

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
