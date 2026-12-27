import { describe, expect, it } from 'vitest';
import {
	comparisonWindow,
	dayPeriod,
	listDays,
	monthLabel,
	monthPeriod,
	previousMonthPeriod,
	previousWeekPeriod,
	previousYearPeriod,
	weekPeriod,
	yearPeriod
} from './period';

const d = (y: number, m: number, day: number) => ({ y, m, d: day });

describe('month periods', () => {
	it('covers the calendar month', () => {
		expect(monthPeriod(d(2026, 7, 17))).toEqual({
			from: d(2026, 7, 1),
			toExclusive: d(2026, 8, 1)
		});
	});

	it('wraps the year at December/January', () => {
		expect(monthPeriod(d(2026, 12, 5))).toEqual({
			from: d(2026, 12, 1),
			toExclusive: d(2027, 1, 1)
		});
		expect(previousMonthPeriod(d(2026, 1, 5))).toEqual({
			from: d(2025, 12, 1),
			toExclusive: d(2026, 1, 1)
		});
	});

	it('lists the right number of days (leap February)', () => {
		expect(listDays(monthPeriod(d(2028, 2, 10)))).toHaveLength(29);
		expect(listDays(monthPeriod(d(2026, 2, 10)))).toHaveLength(28);
	});

	it('labels months', () => {
		expect(monthLabel(d(2026, 7, 1))).toBe('July 2026');
	});
});

describe('week periods', () => {
	// 2026-07-17 is a Friday.
	it('honors Monday week start', () => {
		expect(weekPeriod(d(2026, 7, 17), 1)).toEqual({
			from: d(2026, 7, 13),
			toExclusive: d(2026, 7, 20)
		});
	});

	it('honors Sunday week start', () => {
		expect(weekPeriod(d(2026, 7, 17), 7)).toEqual({
			from: d(2026, 7, 12),
			toExclusive: d(2026, 7, 19)
		});
	});

	it('a day on the boundary starts its own week', () => {
		expect(weekPeriod(d(2026, 7, 13), 1).from).toEqual(d(2026, 7, 13));
		expect(weekPeriod(d(2026, 7, 12), 7).from).toEqual(d(2026, 7, 12));
	});

	it('previous week is exactly the 7 days before', () => {
		expect(previousWeekPeriod(d(2026, 7, 17), 1)).toEqual({
			from: d(2026, 7, 6),
			toExclusive: d(2026, 7, 13)
		});
	});
});

describe('comparisonWindow', () => {
	const month = (today: ReturnType<typeof d>, viewed = today) =>
		comparisonWindow('month', monthPeriod(viewed), previousMonthPeriod(viewed), today);
	const year = (today: ReturnType<typeof d>) =>
		comparisonWindow('year', yearPeriod(today), previousYearPeriod(today), today);

	it('takes as many days as have passed, today included', () => {
		expect(month(d(2026, 7, 17))).toEqual({
			window: { from: d(2026, 6, 1), toExclusive: d(2026, 6, 18) },
			complete: false
		});
	});

	it('takes one day on the first day of a window', () => {
		expect(month(d(2026, 7, 1)).window).toEqual(dayPeriod(d(2026, 6, 1)));
		const week = comparisonWindow(
			'week',
			weekPeriod(d(2026, 7, 13), 1),
			previousWeekPeriod(d(2026, 7, 13), 1),
			d(2026, 7, 13)
		);
		expect(week.window).toEqual(dayPeriod(d(2026, 7, 6)));
	});

	it('clamps to the end of a shorter previous month', () => {
		expect(month(d(2026, 3, 31))).toEqual({
			window: monthPeriod(d(2026, 2, 1)),
			complete: false
		});
	});

	it('covers the whole previous window once this one has ended', () => {
		const viewed = d(2026, 6, 1);
		expect(month(d(2026, 7, 1), viewed)).toEqual({
			window: monthPeriod(d(2026, 5, 1)),
			complete: true
		});
		// The last day is still running.
		expect(month(d(2026, 6, 30), viewed).complete).toBe(false);
	});

	it('cuts a year at the same date last year, leap day included', () => {
		expect(year(d(2028, 2, 29)).window.toExclusive).toEqual(d(2027, 3, 1));
		expect(year(d(2028, 3, 1)).window.toExclusive).toEqual(d(2027, 3, 2));
		expect(year(d(2029, 3, 1)).window.toExclusive).toEqual(d(2028, 3, 2));
	});

	it('is empty for a window that has not started', () => {
		expect(month(d(2026, 6, 15), d(2026, 8, 1)).window).toEqual({
			from: d(2026, 7, 1),
			toExclusive: d(2026, 7, 1)
		});
	});
});
