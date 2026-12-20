#ifndef ABADDON_REACTOR_PATTERN_H
#define ABADDON_REACTOR_PATTERN_H

#include <cmath>

namespace abaddon_reactor
{
enum Pattern { Idle, Fan, Ring, Beam };
const int RingSlots = 12;
const int MaxLanes = 10;
const int StaggerDamage = 42;

struct Lane { float right, up; };

// Both the warning and the shot use these offsets in the locked firing plane.
// Three consecutive sectors stay free throughout the three expanding rings.
inline int Wave( Pattern pattern, int wave, int gap, int spin, Lane *lanes )
{
    if ( pattern == Fan )
    {
        const float spread[] = { -.22f, -.088f, 0, .088f, .22f };
        for ( int i = 0; i < 5; ++i )
            lanes[i] = Lane{ spread[i] * .9f, spread[i] * spin * .34f + wave * .04f };
        return 5;
    }
    int count = 0;
    for ( int i = 0; i < RingSlots; ++i )
    {
        if ( (i + RingSlots - gap) % RingSlots < 3 ) continue;
        const float theta = (i + wave * .24f * spin) * (6.28318530718f / RingSlots);
        const float radius = .29f + .075f * wave;
        lanes[count++] = Lane{ std::cos(theta) * radius, std::sin(theta) * radius };
    }
    if ( wave == 1 ) lanes[count++] = Lane{ 0, 0 };
    return count;
}
}
#endif
