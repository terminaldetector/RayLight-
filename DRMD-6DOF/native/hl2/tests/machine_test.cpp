#include "../abaddon_machine.h"

#include <cassert>
#include <cstdio>

int main()
{
    assert( abaddon::HopperLeapHeight( 0.0f, 80.0f ) == 0.0f );
    assert( abaddon::HopperLeapHeight( 1.0f, 80.0f ) == 0.0f );
    assert( abaddon::HopperLeapHeight( -0.5f, 80.0f ) == 0.0f );
    assert( abaddon::HopperLeapHeight( 1.2f, 80.0f ) == 0.0f );
    assert( abaddon::HopperLeapHeight( 0.5f, 80.0f ) == 80.0f );
    assert( abaddon::HopperLeapHeight( 0.25f, 80.0f ) == 60.0f );
    assert( abaddon::HopperLeapHeight( 0.75f, 80.0f ) == 60.0f );
    assert( abaddon::HopperImpactDamage( 0.0f, 120.0f ) == 32.0f );
    assert( abaddon::HopperImpactDamage( 60.0f, 120.0f ) == 16.0f );
    assert( abaddon::HopperImpactDamage( 120.0f, 120.0f ) == 0.0f );
    assert( abaddon::HopperImpactDamage( 140.0f, 120.0f ) == 0.0f );
    std::puts( "PASS | Hopper arc starts and lands at the authored height, with a bounded apex and landing radius" );
    return 0;
}
