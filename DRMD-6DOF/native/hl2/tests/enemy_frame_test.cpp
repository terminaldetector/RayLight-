#include "../abaddon_enemy_frame.h"

#include <cassert>
#include <cstdio>

int main()
{
	using namespace abaddon_enemy_frame;
	const float pi = 3.14159265358979323846f;
	const Vec3 forward( 1, 0, 0 ), up( 0, 0, 1 );
	const FlightBasis neutral = Compose( forward, up );
	const FlightBasis inverted = Bank( neutral, pi );
	assert( Dot( inverted.up, up ) < -.999f );

	FlightBasis frame = inverted;
	for ( int i = 1; i <= 144; ++i )
	{
		const float angle = pi * i / 72.f;
		const Vec3 target( std::cos( angle ), 0, std::sin( angle ) );
		const FlightBasis next = Transport( frame, target, pi );
		assert( Dot( next.forward, target ) > .9999f );
		assert( Dot( next.up, frame.up ) > .998f );
		assert( Dot( next.right, frame.right ) > .998f );
		assert( std::fabs( Dot( next.forward, next.up ) ) < .0001f );
		frame = next;
	}
	assert( Dot( frame.up, inverted.up ) > .9999f );
	assert( Dot( frame.right, inverted.right ) > .9999f );

	const FlightBasis reversed = Transport( inverted, forward * -1.f, pi );
	assert( Dot( reversed.forward, forward ) < -.999f );
	assert( Dot( reversed.up, inverted.up ) > .999f );

	const FlightBasis limited = Transport( inverted, Vec3( 0, 0, 1 ), .25f );
	assert( std::fabs( Dot( limited.forward, forward ) - std::cos( .25f ) ) < .0001f );
	assert( Dot( Bank( limited, .2f ).forward, limited.forward ) > .9999f );
	std::puts( "PASS: native enemy frame continuity, inverted roll and bounded turn" );
}
