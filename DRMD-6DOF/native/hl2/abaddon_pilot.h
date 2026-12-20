#ifndef ABADDON_PILOT_H
#define ABADDON_PILOT_H

#include "abaddon_flight_math.h"

namespace abaddon
{
// Positive Source roll lowers the right wing. Sample the alternate controls
// even while holding Shift/F so their transient key state is always consumed.
inline float BankInput(bool leftShift, bool f, float altLeft, float altRight)
{
    return (f ? 1.f : altRight) - (leftShift ? 1.f : altLeft);
}

// Keep the body orientation across commands and render-only mouse samples.
// Source's MatrixAngles discards roll near vertical. Never feed that projection
// back into the next input sample. Only the engine boundary needs Euler angles.
class PilotAttitude
{
    double w, x, y, z, rate;
    bool leveling;

    static double Radians(double degrees) { return degrees * 0.017453292519943295; }
    static double Degrees(double radians) { return radians * 57.29577951308232; }

    void Turn(double dx, double dy, double dz, double angle)
    {
        if (angle == 0) return;
        const double half = Radians(angle) * .5;
        const double s = std::sin(half), c = std::cos(half);
        dx *= s; dy *= s; dz *= s;
        const double a = w*c - x*dx - y*dy - z*dz;
        const double b = x*c + w*dx + y*dz - z*dy;
        const double d = y*c + w*dy + z*dx - x*dz;
        const double e = z*c + w*dz + x*dy - y*dx;
        const double length = std::sqrt(a*a + b*b + d*d + e*e);
        w = a/length; x = b/length; y = d/length; z = e/length;
    }

public:
    PilotAttitude() { Reset(0, 0, 0); }
    void Reset(float pitch, float yaw, float roll)
    {
        w = 1; x = y = z = rate = 0;
        leveling = false;
        // Source AngleMatrix is Rz(yaw) * Ry(pitch) * Rx(roll).
        Turn(0, 0, 1, yaw);
        Turn(0, 1, 0, pitch);
        Turn(1, 0, 0, roll);
    }

    void Look(float pitch, float yaw)
    {
        Turn(0, 1, 0, pitch);
        Turn(0, 0, 1, yaw);
    }

    void Level() { leveling = true; rate = 0; }

    void Bank(float command, float seconds)
    {
        if (seconds <= 0) return;
        const double dt = seconds > .1f ? .1 : seconds;
        if (command != 0) leveling = false;
        if (leveling)
        {
            // At a pole there is no preferred horizon. Wait for the pilot
            // to steer away, without inventing a yaw or changing the nose.
            const double leftZ = 2*(y*z+w*x), upZ = 1-2*(x*x+y*y);
            if (leftZ*leftZ + upZ*upZ < .01) return;
            const double error = Degrees(std::atan2(leftZ, upZ));
            if (std::fabs(error) < .1) leveling = false;
            Turn(1, 0, 0, leveling ? error*(std::exp(-6*dt)-1) : -error);
            return;
        }
        // d6_client.lua uses 175 degrees/s and a 5/s roll response. Integrate
        // the response exactly so render FPS cannot double the roll speed.
        const double target = 175.0 * command;
        const double next = target + (rate-target)*std::exp(-5*dt);
        Turn(1, 0, 0, target*dt + (rate-next)/5);
        rate = std::fabs(next) < .001 ? 0 : next;
    }

    Vec3 Angles() const
    {
        const double fx = 1-2*(y*y+z*z), fy = 2*(x*y+w*z), fz = 2*(x*z-w*y);
        const double xy = std::sqrt(fx*fx+fy*fy);
        const double pitch = std::atan2(-fz, xy);
        if (xy < 1e-9)
            return Vec3(float(Degrees(pitch)), float(Degrees(std::atan2(2*(w*z-x*y), 1-2*(x*x+z*z)))), 0);
        return Vec3(float(Degrees(pitch)), float(Degrees(std::atan2(fy, fx))),
            float(Degrees(std::atan2(2*(y*z+w*x), 1-2*(x*x+y*y)))));
    }
};
}
#endif
