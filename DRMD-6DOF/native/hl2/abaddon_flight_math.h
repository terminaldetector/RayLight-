#ifndef ABADDON_FLIGHT_MATH_H
#define ABADDON_FLIGHT_MATH_H

#include <cmath>

namespace abaddon
{
struct Vec3
{
    float x, y, z;

    explicit Vec3(float xValue = 0, float yValue = 0, float zValue = 0)
        : x(xValue), y(yValue), z(zValue) {}

    Vec3 operator+(const Vec3& other) const
    {
        return Vec3(x + other.x, y + other.y, z + other.z);
    }

    Vec3 operator-(const Vec3& other) const
    {
        return Vec3(x - other.x, y - other.y, z - other.z);
    }

    Vec3 operator*(float scale) const
    {
        return Vec3(x * scale, y * scale, z * scale);
    }

    float LengthSquared() const { return x * x + y * y + z * z; }
};

struct FlightBasis
{
    Vec3 forward, right, up;
};

inline Vec3 LimitLength(const Vec3& value, float limit)
{
    const float lengthSquared = value.LengthSquared();
    if (lengthSquared <= limit * limit)
        return value;

    return value * (limit / std::sqrt(lengthSquared));
}

inline Vec3 FlightWish(const FlightBasis& basis, float forward, float side, float lift)
{
    return LimitLength(basis.forward * forward + basis.right * side + basis.up * lift, 1.0f);
}

const float FlightDashCooldown = 1.20f;

struct FlightTuning
{
    float cruise, dash, acceleration, coastDrag, slide, lift;
};

// Source units. The slower preset leaves room for braking on campaign maps.
// Open arenas retain the original GMod cap and directional thrust ratios.
inline FlightTuning TuneFlight(bool fast, bool stabilize, float limit = 0)
{
    FlightTuning t = fast ? FlightTuning{2200, 3200, 4200, 2.0f, .72f, .65f}
                         : FlightTuning{960, 1720, 3600, 4.0f, 1, 1};
    if (limit > 0) t.cruise = limit;
    if (t.dash < t.cruise) t.dash = t.cruise;
    if (!stabilize) t.coastDrag = .52f;
    return t;
}

inline Vec3 PilotThrust(const FlightBasis& basis, float forward, float side, float lift, const FlightTuning &t)
{
    const Vec3 input = LimitLength(Vec3(forward, side, lift), 1.0f);
    return FlightWish(basis, input.x, input.y * t.slide, input.z * t.lift);
}

inline Vec3 FlightDash(const FlightBasis& basis, const Vec3& wish, const FlightTuning &t)
{
    const float magnitudeSquared = wish.LengthSquared();
    const Vec3 direction = magnitudeSquared > 0.000001f
        ? wish * (1.0f / std::sqrt(magnitudeSquared)) : basis.forward;
    return direction * t.dash;
}

inline Vec3 StepFlight(const Vec3& velocity, const Vec3& wish, float seconds,
                       const FlightTuning &t, bool braking = false)
{
    const float brakeDrag = 9.0f;

    if (seconds <= 0.0f)
        return velocity;
    if (seconds > 0.1f)
        seconds = 0.1f;

    // Both drags preserve direction, so a brake damps forward, strafe and lift
    // equally at any attitude. A brake wins over acceleration until released.
    const Vec3 boundedVelocity = LimitLength(velocity, t.dash);
    if (braking)
        return boundedVelocity * std::exp(-brakeDrag * seconds);
    if (wish.LengthSquared() < 0.000001f)
    {
        const Vec3 drift = boundedVelocity * std::exp(-t.coastDrag * seconds);
        return drift.LengthSquared() < 1.f ? Vec3() : drift;
    }

    // Velocity normally cannot exceed cruise speed. A dash may exceed it,
    // and ordinary thrust can only steer that velocity back toward cruise.
    const Vec3 target = LimitLength(wish, 1.0f) * t.cruise;
    return boundedVelocity + LimitLength(target - boundedVelocity, t.acceleration * seconds);
}
}  // namespace abaddon

#endif
