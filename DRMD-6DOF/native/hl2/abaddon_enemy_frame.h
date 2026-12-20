#ifndef ABADDON_ENEMY_FRAME_H
#define ABADDON_ENEMY_FRAME_H

#include "abaddon_flight_math.h"

namespace abaddon_enemy_frame
{
using abaddon::Vec3;
using abaddon::FlightBasis;

inline float Dot( const Vec3 &a, const Vec3 &b )
{
	return a.x*b.x + a.y*b.y + a.z*b.z;
}

inline Vec3 Cross( const Vec3 &a, const Vec3 &b )
{
	return Vec3( a.y*b.z-a.z*b.y, a.z*b.x-a.x*b.z, a.x*b.y-a.y*b.x );
}

inline Vec3 Unit( const Vec3 &v )
{
	const float length = std::sqrt( v.LengthSquared() );
	return length > .00001f ? v*(1.f/length) : Vec3();
}

inline Vec3 Rotate( const Vec3 &v, const Vec3 &axis, float angle )
{
	const float sine = std::sin( angle ), cosine = std::cos( angle );
	return v*cosine + Cross( axis, v )*sine + axis*( Dot( axis, v )*(1.f-cosine) );
}

inline FlightBasis Compose( const Vec3 &forward, const Vec3 &up )
{
	FlightBasis frame;
	frame.forward = Unit( forward );
	frame.right = Unit( Cross( frame.forward, up ) );
	frame.up = Cross( frame.right, frame.forward );
	return frame;
}

// Carry up through the same shortest turn, including a full nose reversal.
// Steering therefore does not exchange world references at a vertical pole.
inline FlightBasis Transport( const FlightBasis &start, const Vec3 &toward, float turnLimit )
{
	const Vec3 target = Unit( toward );
	if ( target.LengthSquared() < .5f || turnLimit <= 0 )
		return start;
	Vec3 axis = Cross( start.forward, target );
	const float sine = std::sqrt( axis.LengthSquared() );
	const float cosine = Dot( start.forward, target );
	if ( sine < .00001f )
	{
		if ( cosine >= 0 )
			return start;
		axis = start.up;
	}
	else
		axis = axis*(1.f/sine);
	const float angle = std::atan2( sine, cosine );
	const float step = angle < turnLimit ? angle : turnLimit;
	return Compose( Rotate( start.forward, axis, step ), Rotate( start.up, axis, step ) );
}

inline FlightBasis Bank( const FlightBasis &reference, float radians )
{
	return Compose( reference.forward, Rotate( reference.up, reference.forward, radians ) );
}
}

#endif
