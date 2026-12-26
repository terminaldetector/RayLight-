#ifndef ABADDON_GEOMOD_CUT_H
#define ABADDON_GEOMOD_CUT_H

// World grid, shared by every material and every piece. No cell arrays or
// per-frame scanning. The result is the exact complement of a stepped crater.
#include <math.h>
namespace abaddon
{
struct GeoBox
{
    float lo[3], hi[3];
};

struct GeoCut
{
    int count;
    GeoBox pieces[14]; // two caps and at most four sides per horizontal band

    static float Snap( float v ) { return floorf( v / 16.f + 0.5f ) * 16.f; }

    void Slice( GeoBox &core, int axis, float low, float high )
    {
        if ( core.lo[axis] < low )
        {
            pieces[count] = core;
            pieces[count++].hi[axis] = low;
            core.lo[axis] = low;
        }
        if ( core.hi[axis] > high )
        {
            pieces[count] = core;
            pieces[count++].lo[axis] = high;
            core.hi[axis] = high;
        }
    }

    bool Carve( GeoBox box, const float *hit, float radius )
    {
        count = 0;
        const float r = Snap( radius );
        const float mid = r < 48.f ? r : Snap( r * 0.625f );
        const float x = Snap( hit[0] ), y = Snap( hit[1] ), z = Snap( hit[2] );
        const float edges[4] = { z-r, z-mid, z+mid, z+r };
        bool changed = false;
        for ( int i = 0; i < 3; ++i )
        {
            const float w = i == 1 ? r : mid;
            if ( edges[i+1] <= edges[i] || edges[i+1] <= box.lo[2] || edges[i] >= box.hi[2] ||
                 x+w <= box.lo[0] || x-w >= box.hi[0] || y+w <= box.lo[1] || y-w >= box.hi[1] )
                continue;
            changed = true;
            GeoBox band = box;
            if ( edges[i] > box.lo[2] )
            {
                pieces[count] = box;
                pieces[count++].hi[2] = edges[i];
                band.lo[2] = edges[i];
            }
            if ( edges[i+1] < box.hi[2] )
                band.hi[2] = edges[i+1];
            box.lo[2] = band.hi[2];
            Slice( band, 0, x-w, x+w );
            Slice( band, 1, y-w, y+w );
        }
        if ( changed && box.lo[2] < box.hi[2] )
            pieces[count++] = box;
        return changed;
    }
};
}
#endif
