package net.meshmapper.app;

final class SpeedBadge {
    private boolean autoRight;

    void observe(int width, int leftInset, int rightInset) {
        // A wide ETA or media panel usually occupies the passenger side.
        // Keep the last choice when temporary controls appear or disappear.
        if (Math.abs(leftInset - rightInset) > width * .20f)
            autoRight = leftInset > rightInset;
    }

    float centerX(String preference, int left, int right, float unit) {
        boolean onRight = "right".equals(preference)
            || (!"left".equals(preference) && autoRight);
        return onRight ? right - 42 * unit : left + 42 * unit;
    }
}
