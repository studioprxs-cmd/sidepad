package studio.prxs.paddisplay;

// Used only on the codec thread. A static screen needs no polling after the
// final output. An outstanding frame still gets drained even if input stops.
final class AirPlayDrain {
    private int outstanding;
    private long lastInput;

    void submitted(long now) { outstanding++; lastInput = now; }
    void output() { if (outstanding > 0) outstanding--; }
    void reset() { outstanding = 0; lastInput = 0; }

    int delayMs(boolean inputWaiting, long now) {
        if (inputWaiting) return 2;
        if (outstanding == 0) return -1;
        long age = now - lastInput;
        if (age < 50_000_000L) return 2;
        return age < 200_000_000L ? 8 : 50;
    }
}
