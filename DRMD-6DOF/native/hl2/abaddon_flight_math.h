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

const float FlightCruiseSpeed = 2200.0f;
const float FlightDashSpeed = 3200.0f;
const float FlightDashCooldown = 1.20f;

inline Vec3 FlightDash(const FlightBasis& basis, const Vec3& wish)
{
    const float magnitudeSquared = wish.LengthSquared();
    const Vec3 direction = magnitudeSquared > 0.000001f
        ? wish * (1.0f / std::sqrt(magnitudeSquared)) : basis.forward;
    return direction * FlightDashSpeed;
}

inline Vec3 StepFlight(const Vec3& velocity, const Vec3& wish, float seconds, bool braking = false)
{
    const float acceleration = 4200.0f;
    const float coastDrag = 0.52f;
    const float brakeDrag = 9.0f;

    if (seconds <= 0.0f)
        return velocity;
    if (seconds > 0.1f)
        seconds = 0.1f;

    // Both drags preserve direction, so a brake damps forward, strafe and lift
    // equally at any attitude. A brake wins over acceleration until released.
    const Vec3 boundedVelocity = LimitLength(velocity, FlightDashSpeed);
    if (braking)
        return boundedVelocity * std::exp(-brakeDrag * seconds);
    if (wish.LengthSquared() < 0.000001f)
        return boundedVelocity * std::exp(-coastDrag * seconds);

    // Velocity normally cannot exceed cruise speed. A dash may exceed it,
    // and ordinary thrust can only steer that velocity back toward cruise.
    const Vec3 target = LimitLength(wish, 1.0f) * FlightCruiseSpeed;
    return boundedVelocity + LimitLength(target - boundedVelocity, acceleration * seconds);
}
}  // namespace abaddon

#endif
