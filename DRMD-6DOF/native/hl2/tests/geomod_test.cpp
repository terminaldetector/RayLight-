#include "../abaddon_structure.h"
#include <cstdlib>
#include <cassert>

using abaddon::GeoBox;
using abaddon::GeoCut;

static bool Contains(const GeoBox &b, int x, int y, int z)
{
    return b.lo[0] < x && x < b.hi[0] && b.lo[1] < y && y < b.hi[1] && b.lo[2] < z && z < b.hi[2];
}

int main()
{
    using abaddon::GeoPiece;
    using abaddon::GeoSupport;
    GeoPiece slab = {{{0,0,0},{64,32,32}}, 1,2,0,0,0,false,0};
    GeoPiece left = slab.Slice({{0,0,0},{32,32,32}});
    GeoPiece right = slab.Slice({{32,0,0},{64,32,32}});
    assert(left.scars == 2 && right.scars == 1);
    GeoPiece pair[] = {right,left};
    assert(GeoPiece::Compact(pair,2)==1 && pair[0].scars==0 && pair[0].bounds.hi[0]==64);
    GeoPiece above = slab.Slice({{0,0,16},{64,32,32}});
    assert(above.support==1 && above.scars==16);
    assert(!left.Join(above,0));
    GeoPiece different = right;
    different.finish = 2;
    assert(!left.Join(different,0));
    different = right;
    different.circuit = 1;
    assert(!left.Join(different,0));
    different = right;
    different.placed = true;
    assert(!left.Join(different,0));
    different = right;
    different.bounds.lo[0] += 16;
    assert(!left.Join(different,0)); // Never fill a carved channel.
    different = right;
    different.bounds.lo[1] += 16;
    assert(!left.Join(different,0)); // A partial face leaves an L.
    different = slab;
    different.bounds.lo[2] = 32;
    different.bounds.hi[2] = 64;
    different.original = -1;
    assert(!slab.Join(different,2)); // Preserve both foundations.

    GeoSupport bridge[] = {
        {{{0,0,0},{16,16,64}},0,0,true},
        {{{64,0,0},{80,16,64}},1,0,true},
        {{{0,0,64},{80,16,80}},2,0,false},
        {{{80,16,80},{96,32,96}},3,0,false}
    };
    GeoSupport::Resolve(bridge,4);
    for (int i=0;i<4;++i) assert(bridge[i].fixed == (bridge[i].index != 3));
    assert(abaddon::GeoSocket(2,0,16)==1 && abaddon::GeoSocket(2,0,0)==2);
    GeoSupport cap[] = { {{{0,0,48},{16,16,64}},0,0,false}, {{{0,0,64},{80,16,80}},1,0,false} };
    GeoSupport::Resolve(cap,2);
    assert(!cap[0].fixed && !cap[1].fixed);
    // Indices deliberately straddle network packets. Disconnect one column,
    // then both. A suspended slab and its upper floor lose support together.
    for (int remaining=2;remaining>=0;--remaining)
    {
        GeoSupport tower[] = {
            {{{0,0,128},{96,32,144}},33,0,false},
            {{{40,0,80},{56,32,128}},18,0,false},
            {{{0,0,64},{96,32,80}},17,0,false},
            {{{0,0,0},{16,32,64}},0,0,true},
            {{{80,0,0},{96,32,64}},1,0,true}
        };
        GeoSupport::Resolve(tower,3+remaining);
        for (int i=0;i<3+remaining;++i) assert(tower[i].fixed==(remaining>0));
    }
    const GeoBox wall = {{-192, 0, -192}, {192, 64, 192}};
    const float impact[3] = {0, -8, 0};
    GeoCut cut;
    assert(cut.Carve(wall, impact, 144));
    assert(cut.count > 0 && cut.count <= 14);
    // Check all 16-unit cells for a clear central channel, no overlaps,
    // and intact corners. Repeating an identical hit cannot enlarge it.
    for (int x = -184; x < 192; x += 16)
        for (int y = 8; y < 64; y += 16)
            for (int z = -184; z < 192; z += 16)
            {
                int count = 0;
                for (int i = 0; i < cut.count; ++i)
                    count += Contains(cut.pieces[i], x, y, z) ? 1 : 0;
                const bool removed = (abs(z) < 96 && abs(x) < 144) || (abs(z) < 144 && abs(x) < 96);
                assert(count == (removed ? 0 : 1));
            }
    GeoCut again;
    for (int i = 0; i < cut.count; ++i)
        assert(!again.Carve(cut.pieces[i], impact, 144));
    const float bullet[3] = {0, 8, 0};
    assert(cut.Carve(wall, bullet, 16));
    bool back = false;
    for (int i = 0; i < cut.count; ++i)
        back |= Contains(cut.pieces[i], 8, 56, 8);
    assert(back);
    const GeoBox small = {{-16, 0, -16}, {16, 16, 16}};
    assert(cut.Carve(small, impact, 144) && cut.count == 0);
    const float miss[3] = {1024, 0, 0};
    assert(!cut.Carve(wall, miss, 144));
}
