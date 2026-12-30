import Foundation

/// Controller attitude quaternion calculated from gyro and accelerometer samples.
struct PSMotionOrientation: Equatable, Sendable {
    var x: Float
    var y: Float
    var z: Float
    var w: Float

    static let identity = PSMotionOrientation(x: 0, y: 0, z: 0, w: 1)
}

/// Madgwick-style orientation tracker translated from Chiaki's orientation code.
/// The internal frame starts rotated 90 degrees around X and is rotated back on
/// output so a controller at rest reports the identity quaternion.
struct PSMotionOrientationTracker: Sendable {
    private static let sinQuarterPi: Float = 0.7071067811865475
    private static let cosQuarterPi: Float = 0.7071067811865476

    private static let warmupSamples = 30
    private static let betaWarmup: Float = 20
    private static let betaDefault: Float = 0.05

    private static let orientFuzz: Float = 0.0007
    private static let fuzzWeightPrevious: Float = 0.75
    private static let fuzzWeightPrevious2x: Float = 0.6

    private var orientation = PSMotionOrientation(
        x: sinQuarterPi,
        y: 0,
        z: 0,
        w: cosQuarterPi
    )
    private var sampleIndex = 0
    private var timestamp: Double = 0
    private var hasTimestamp = false

    mutating func update(
        gyroX: Float,
        gyroY: Float,
        gyroZ: Float,
        accelX: Float,
        accelY: Float,
        accelZ: Float,
        at timestamp: Double
    ) -> PSMotionOrientation {
        sampleIndex += 1

        guard hasTimestamp else {
            hasTimestamp = true
            self.timestamp = timestamp
            return output
        }

        var delta = timestamp - self.timestamp
        if delta <= 0 || delta > 0.25 {
            delta = 1.0 / 60.0
        }
        self.timestamp = timestamp

        let beta = sampleIndex < Self.warmupSamples ? Self.betaWarmup : Self.betaDefault
        integrate(
            gx: gyroX.isFinite ? gyroX : 0,
            gy: gyroY.isFinite ? gyroY : 0,
            gz: gyroZ.isFinite ? gyroZ : 0,
            ax: accelX.isFinite ? accelX : 0,
            ay: accelY.isFinite ? accelY : 1,
            az: accelZ.isFinite ? accelZ : 0,
            beta: beta,
            timeStep: Float(delta)
        )
        return output
    }

    private var output: PSMotionOrientation {
        let c = Self.cosQuarterPi
        let s = -Self.sinQuarterPi
        return PSMotionOrientation(
            x: c * orientation.x + s * orientation.w,
            y: c * orientation.y - s * orientation.z,
            z: c * orientation.z + s * orientation.y,
            w: c * orientation.w - s * orientation.x
        )
    }

    private mutating func integrate(
        gx: Float,
        gy: Float,
        gz: Float,
        ax: Float,
        ay: Float,
        az: Float,
        beta: Float,
        timeStep: Float
    ) {
        var q0 = orientation.w
        var q1 = orientation.x
        var q2 = orientation.y
        var q3 = orientation.z

        let qDot1 = 0.5 * (-q1 * gx - q2 * gy - q3 * gz)
        let qDot2 = 0.5 * (q0 * gx + q2 * gz - q3 * gy)
        let qDot3 = 0.5 * (q0 * gy - q1 * gz + q3 * gx)
        let qDot4 = 0.5 * (q0 * gz + q1 * gy - q2 * gx)

        var step0: Float = 0
        var step1: Float = 0
        var step2: Float = 0
        var step3: Float = 0

        if !(ax == 0 && ay == 0 && az == 0) {
            var ax = ax
            var ay = ay
            var az = az
            var reciprocalNorm = 1 / sqrt(ax * ax + ay * ay + az * az)
            ax *= reciprocalNorm
            ay *= reciprocalNorm
            az *= reciprocalNorm

            let twoQ0 = 2 * q0
            let twoQ1 = 2 * q1
            let twoQ2 = 2 * q2
            let twoQ3 = 2 * q3
            let fourQ0 = 4 * q0
            let fourQ1 = 4 * q1
            let fourQ2 = 4 * q2
            let eightQ1 = 8 * q1
            let eightQ2 = 8 * q2
            let q0q0 = q0 * q0
            let q1q1 = q1 * q1
            let q2q2 = q2 * q2
            let q3q3 = q3 * q3

            step0 = fourQ0 * q2q2 + twoQ2 * ax + fourQ0 * q1q1 - twoQ1 * ay
            step1 = fourQ1 * q3q3 - twoQ3 * ax + 4 * q0q0 * q1 - twoQ0 * ay - fourQ1 + eightQ1 * q1q1 + eightQ1 * q2q2 + fourQ1 * az
            step2 = 4 * q0q0 * q2 + twoQ0 * ax + fourQ2 * q3q3 - twoQ3 * ay - fourQ2 + eightQ2 * q1q1 + eightQ2 * q2q2 + fourQ2 * az
            step3 = 4 * q1q1 * q3 - twoQ1 * ax + 4 * q2q2 * q3 - twoQ2 * ay

            reciprocalNorm = step0 * step0 + step1 * step1 + step2 * step2 + step3 * step3
            if reciprocalNorm > 0.000001 {
                reciprocalNorm = 1 / sqrt(reciprocalNorm)
                step0 *= reciprocalNorm
                step1 *= reciprocalNorm
                step2 *= reciprocalNorm
                step3 *= reciprocalNorm
            } else {
                step0 = 0
                step1 = 0
                step2 = 0
                step3 = 0
            }
        }

        q0 += (qDot1 - beta * step0) * timeStep
        q1 += (qDot2 - beta * step1) * timeStep
        q2 += (qDot3 - beta * step2) * timeStep
        q3 += (qDot4 - beta * step3) * timeStep

        let reciprocalNorm = 1 / sqrt(q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3)
        q0 *= reciprocalNorm
        q1 *= reciprocalNorm
        q2 *= reciprocalNorm
        q3 *= reciprocalNorm

        fuzz(q0, previous: &orientation.w)
        fuzz(q1, previous: &orientation.x)
        fuzz(q2, previous: &orientation.y)
        fuzz(q3, previous: &orientation.z)
    }

    private func fuzz(_ current: Float, previous: inout Float) {
        if current < previous + Self.orientFuzz / 2,
           current > previous - Self.orientFuzz / 2 {
            return
        }
        if current < previous + Self.orientFuzz,
           current > previous - Self.orientFuzz {
            previous = Self.fuzzWeightPrevious * previous
                + (1 - Self.fuzzWeightPrevious) * current
            return
        }
        if current < previous + Self.orientFuzz * 2,
           current > previous - Self.orientFuzz * 2 {
            previous = Self.fuzzWeightPrevious2x * previous
                + (1 - Self.fuzzWeightPrevious2x) * current
            return
        }
        previous = current
    }
}