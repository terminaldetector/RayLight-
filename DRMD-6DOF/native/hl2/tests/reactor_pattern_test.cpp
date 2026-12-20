#include "../abaddon_reactor_pattern.h"

#include <cassert>
#include <cstdio>

int main()
{
    using namespace abaddon_reactor;
    Lane lanes[MaxLanes];
    for ( int spin = -1; spin <= 1; spin += 2 )
    {
        for ( int gap = 0; gap < RingSlots; ++gap )
        {
            const float theta = (gap + 1) * (6.28318530718f / RingSlots);
            const float x = std::cos(theta) * .34f, y = std::sin(theta) * .34f;
            for ( int wave = 0; wave < 3; ++wave )
            {
                const int count = Wave( Ring, wave, gap, spin, lanes );
                assert( count == (wave == 1 ? 10 : 9) );
                for ( int i = 0; i < count; ++i )
                {
                    const float dx = lanes[i].right - x, dy = lanes[i].up - y;
                    assert( dx*dx + dy*dy > .23f * .23f );
                }
            }
        }
        assert( Wave( Fan, 0, 0, spin, lanes ) == 5 );
        assert( lanes[0].right < 0 && lanes[4].right > 0 && lanes[2].up == 0 );
        assert( Wave( Fan, 1, 0, spin, lanes ) == 5 && lanes[2].up > 0 );
    }
    std::puts( "PASS: both fan banks and every rotating reactor gap" );
}
