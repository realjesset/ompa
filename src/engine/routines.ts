import type { RoutineSpec } from "./protocol";

/** When a routine runs next, strictly after `now`, on the machine's own clock. */
export function nextRun(when: RoutineSpec["when"], now: number): number {
	if ("every" in when) return now + when.every * 60_000;
	const [hour = 0, minute = 0] = when.at.split(":").map(Number);
	for (let ahead = 0; ahead <= 7; ahead++) {
		const day = new Date(now);
		// Day arithmetic on the calendar, so a clock change doesn't move the hour.
		day.setDate(day.getDate() + ahead);
		day.setHours(hour, minute, 0, 0);
		if (day.getTime() > now && when.days.includes(day.getDay())) return day.getTime();
	}
	throw new Error("A routine needs at least one day");
}

const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

export function whenText(when: RoutineSpec["when"]): string {
	if ("every" in when) return when.every % 60 === 0 ? `every ${when.every / 60}h` : `every ${when.every} min`;
	const days = [...when.days].sort((a, b) => a - b).join("");
	const names = days === "0123456" ? "daily" : days === "12345" ? "weekdays" : days === "06" ? "weekends" : when.days.map(day => DAYS[day]).join(", ");
	return `${names} at ${when.at}`;
}
