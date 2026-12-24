<?php
declare(strict_types=1);

/**
 * Repeat rules. Mirrored by Recurrence.swift; both are checked against shared/fixtures/recurrence.json.
 *
 * {"unit": "day|week|month|year", "every": 2, "mode": "schedule|completion", "weekdays": [1..7 ISO], "day": 31}
 */
final class Recurrence
{
    /**
     * @param string $anchor the date this occurrence was for
     * @param string $completed the date it was completed
     */
    public static function next(array $rule, string $anchor, string $completed): string
    {
        $every = max(1, (int) ($rule['every'] ?? 1));
        $unit = $rule['unit'];
        if (($rule['mode'] ?? 'schedule') === 'completion') {
            return self::step($unit, $every, $completed, null);
        }
        if ($unit === 'week' && !empty($rule['weekdays'])) {
            return self::nextWeekday($rule['weekdays'], $every, $anchor, $completed);
        }
        $day = isset($rule['day']) ? (int) $rule['day'] : null;
        $start = 1;
        if ($unit === 'day' || $unit === 'week') {
            // Jump close to the target instead of walking through years of missed days.
            $length = $every * ($unit === 'week' ? 7 : 1);
            $start = max(1, intdiv(max(0, self::days($anchor, $completed)), $length));
        }
        for ($n = $start; ; $n++) {
            $date = self::step($unit, $every * $n, $anchor, $day);
            if ($date > $anchor && $date >= $completed) {
                return $date;
            }
        }
    }

    public static function addDays(string $date, int $days): string
    {
        return (new DateTimeImmutable("$date 00:00:00 UTC"))->modify(sprintf('%+d days', $days))->format('Y-m-d');
    }

    public static function days(string $from, string $to): int
    {
        return (int) round((strtotime("$to 00:00:00 UTC") - strtotime("$from 00:00:00 UTC")) / 86400);
    }

    public static function isDate(mixed $value): bool
    {
        return is_string($value)
            && preg_match('/^(\d{4})-(\d\d)-(\d\d)$/', $value, $m) === 1
            && checkdate((int) $m[2], (int) $m[3], (int) $m[1]);
    }

    public static function isRule(mixed $rule): bool
    {
        return is_array($rule)
            && in_array($rule['unit'] ?? null, ['day', 'week', 'month', 'year'], true)
            && is_int($rule['every'] ?? null) && $rule['every'] >= 1 && $rule['every'] <= 999
            && in_array($rule['mode'] ?? 'schedule', ['schedule', 'completion'], true)
            && (!isset($rule['day']) || (is_int($rule['day']) && $rule['day'] >= 1 && $rule['day'] <= 31))
            && (!isset($rule['weekdays']) || (is_array($rule['weekdays'])
                && array_filter($rule['weekdays'], fn ($d) => !is_int($d) || $d < 1 || $d > 7) === []));
    }

    /** Month and year steps keep the intended day, clamped to the month: Jan 31, Feb 28, Mar 31. */
    private static function step(string $unit, int $count, string $from, ?int $day): string
    {
        if ($unit === 'day' || $unit === 'week') {
            return self::addDays($from, $count * ($unit === 'week' ? 7 : 1));
        }
        [$y, $m, $d] = array_map('intval', explode('-', $from));
        $months = $y * 12 + $m - 1 + $count * ($unit === 'year' ? 12 : 1);
        $y = intdiv($months, 12);
        $m = $months % 12 + 1;
        $last = (int) date('t', gmmktime(12, 0, 0, $m, 1, $y));
        return sprintf('%04d-%02d-%02d', $y, $m, min($day ?? $d, $last));
    }

    private static function nextWeekday(array $weekdays, int $every, string $anchor, string $completed): string
    {
        $isoDay = fn (string $date) => (int) gmdate('N', strtotime("$date 00:00:00 UTC"));
        $week = self::addDays($anchor, 1 - $isoDay($anchor));
        for ($date = max(self::addDays($anchor, 1), $completed); ; $date = self::addDays($date, 1)) {
            if (in_array($isoDay($date), $weekdays, true) && intdiv(self::days($week, $date), 7) % $every === 0) {
                return $date;
            }
        }
    }
}
