#ifndef ABADDON_MACHINE_H
#define ABADDON_MACHINE_H

namespace abaddon
{
inline float HopperLeapHeight( float phase, float height )
{
    if ( phase <= 0.0f || phase >= 1.0f )
        return 0.0f;
    return 4.0f * height * phase * ( 1.0f - phase );
}

inline float HopperImpactDamage( float distance, float radius )
{
    if ( distance < 0.0f || distance >= radius )
        return 0.0f;
    return 32.0f * ( 1.0f - distance / radius );
}
}

#endif
