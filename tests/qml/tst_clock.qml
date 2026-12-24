// SPDX-License-Identifier: MIT
// Proof that the scheduler's clock is the system clock: a start and every re-base keep the instant
// exactly, so with the real clock at timeScale 1 now() is Date.now(), and an update's instant and the
// start of the flight it begins are one instant. A millisecond lost while a clock is set shows only
// when the system clock's millisecond changes at that moment, so each case repeats until that has
// happened many times. Every bound is a read of the system clock before or after the scheduler's; none
// has a tolerance.
import QtQuick
import QtTest
import "../../package/contents/ui"

Item {
    id: root

    width: 192
    height: 108

    Component {
        id: schedulerComponent

        RedrawScheduler {
            property int rebased: 0

            width: 192
            height: 108
            onClockRebased: rebased += 1
        }
    }

    TestCase {
        name: "Clock"
        when: windowShown

        // Changes of timeScale at an effective scale of 1 (a value that is not finite acts as 1): the
        // clock is re-based each time and must neither lose nor gain by it.
        function test_rebases_data() {
            return [
                { tag: "real", clockStart: NaN },
                { tag: "set", clockStart: 1798078300985 }
            ];
        }

        function test_rebases(data) {
            const changes = 100000;
            const from = Date.now();
            const s = createTemporaryObject(schedulerComponent, root, { clockStart: data.clockStart });
            const to = Date.now();
            verify(s);
            for (let i = 0; i < changes; ++i)
                s.timeScale = i % 2 === 0 ? NaN : 1;
            const before = Date.now();
            const t = s.now();
            const after = Date.now();
            compare(s.rebased, changes);
            const real = !isFinite(data.clockStart);
            const low = real ? before : data.clockStart + before - to;
            const high = real ? after : data.clockStart + after - from;
            verify(t >= low && t <= high, "clock " + t + " not in [" + low + ", " + high + "]");
        }

        // The clock set to an instant and returned to the real clock.
        function test_returnToRealClock() {
            const s = createTemporaryObject(schedulerComponent, root);
            verify(s);
            let outside = 0;
            for (let i = 0; i < 100000; ++i) {
                s.clockStart = 0;
                s.clockStart = NaN;
                const before = Date.now();
                const t = s.now();
                const after = Date.now();
                if (t < before || t > after)
                    outside += 1;
            }
            compare(outside, 0);
        }

        // An update that starts a flight shows the instant at which the flight starts.
        function test_flightStart() {
            const s = createTemporaryObject(schedulerComponent, root);
            verify(s);
            let notFlying = 0;
            let apart = 0;
            for (let i = 0; i < 40000; ++i) {
                s.placeLon = i % 2 === 0 ? 40 : -40;
                s.update();
                if (!s.flying)
                    notFlying += 1;
                if (s.flightStartReal !== s.timeMs)
                    apart += 1;
            }
            compare(notFlying, 0);
            compare(apart, 0);
        }
    }
}
