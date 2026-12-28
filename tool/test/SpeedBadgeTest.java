package net.meshmapper.app;

public final class SpeedBadgeTest {
    public static void main(String[] args) {
        SpeedBadge badge = new SpeedBadge();
        assert badge.centerX("auto", 0, 1000, 1) == 42;
        badge.observe(1000, 340, 0);
        assert badge.centerX("auto", 340, 1000, 1) == 958;
        badge.observe(1000, 0, 110);
        assert badge.centerX("auto", 0, 890, 2) == 806;
        assert badge.centerX("left", 340, 890, 1) == 382;
        badge.observe(1000, 0, 340);
        assert badge.centerX("auto", 0, 660, 1) == 42;
        assert badge.centerX("right", 0, 660, 1) == 618;
        badge.observe(1000, 0, 0);
        assert badge.centerX("auto", 0, 1000, 1) == 42;
    }
}
