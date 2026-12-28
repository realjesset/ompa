/** The screens with sample data and no engine: `omp --no-extensions -e dev/preview.ts`, then `/bots`. */
import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import type { BotView, Op, Ops, RoomLine, TeamView } from "../src/engine/protocol";
import { plainForm } from "../src/engine/plain";
import { DEFAULTS } from "../src/engine/settings";
import { MAIL } from "../src/engine/protocol";
import { nextRun } from "../src/engine/routines";
import { type Link, Model } from "../src/ui/model";
import { showScreen, showStrip } from "../src/ui/open";

const now = Date.now();
const ago = (min: number) => now - min * 60_000;
let n = 0;
const entry = (message: object, min: number) => ({ type: "message", id: `e${n++}`, parentId: null, timestamp: "", message: { timestamp: ago(min), ...message } });
const user = (text: string, min: number, extra: object[] = []) => entry({ role: "user", content: [{ type: "text", text }, ...extra] }, min);
const say = (text: string, min: number) => entry({ role: "assistant", content: [{ type: "text", text }], stopReason: "stop" }, min);
const step = (name: string, args: object, out: string | null, min: number, isError = false) => {
	const id = `t${n++}`;
	const call = entry({ role: "assistant", content: [{ type: "toolCall", id, name, arguments: args }], stopReason: "toolUse" }, min);
	return out === null ? [call] : [call, entry({ role: "toolResult", toolCallId: id, isError, content: [{ type: "text", text: out }] }, min)];
};
const mail = (details: object, min: number) => ({ type: "custom_message", id: `e${n++}`, parentId: null, timestamp: "", customType: MAIL, content: "", display: true, details, at: ago(min) });

const monogram = [
	user("People in Danville say the login-inator hangs after an hour. Find out why, fix it, and draw me what happens.", 42),
	say("Carl takes the bug, Irving checks what the OAuth docs say about refresh tokens. I put it together.", 41),
	...step("bot_message", { to: "carl", text: "The login-inator hangs after about an hour. Suspect the token refresh in `src/auth/refresh.ts`. Reproduce it with a test first." }, "sent", 41),
	...step("bot_message", { to: "irving", text: "May a refresh token be used twice at the same time? Look at RFC 9700." }, "sent", 41),
	mail({ kind: "answer", name: "Irving", text: "No. With rotation, a second use of the same refresh token **revokes the whole family** (RFC 9700, 4.14.2)." }, 30),
	mail({ kind: "answer", name: "Carl", text: "Two requests refresh at once, the second one is refused and the page waits for ever. Fixed with one shared refresh; 14 tests pass." }, 12),
	say(`Found and fixed. Two requests noticed the expired token **at the same moment** and both refreshed it. The server takes the second use for theft and ends the session.

\`\`\`mermaid
sequenceDiagram
    participant A as Tab A
    participant B as Tab B
    participant S as Server
    A->>S: refresh(token 1)
    B->>S: refresh(token 1)
    S-->>A: token 2
    S-->>B: 401, session ended
\`\`\`

Now the first request refreshes and the others wait for it:

\`\`\`mermaid
flowchart LR
    R[Request] --> E{Expired?}
    E -->|no| G[Go on]
    E -->|yes| L{Refreshing?}
    L -->|yes| W[Wait for it]
    L -->|no| N[Refresh]
    W --> G
    N --> G
\`\`\`

| Check | Before | After |
|---|--:|--:|
| 50 requests at expiry | 49 refused | 0 refused |
| Refresh calls | 50 | 1 |
| Tests | 13 | 14 |

\`\`\`ts
const fresh = (refreshing ??= refresh(token).finally(() => (refreshing = undefined)));
\`\`\`

Carl has it on \`fix/login-inator\`. Shall I ask Roger for the release note?`, 11),
	user("yes, and show me how the wait times look now", 4),
	say(`Roger is on it. Wait at expiry, before and after:

\`\`\`svg
<svg viewBox="0 0 560 150" xmlns="http://www.w3.org/2000/svg" font-family="Menlo" font-size="14"><text x="0" y="32" fill="currentColor">before</text><rect x="80" y="14" width="420" height="26" rx="4" fill="var(--error)"/><text x="510" y="32" fill="var(--muted)">30 s</text><text x="0" y="82" fill="currentColor">after</text><rect x="80" y="64" width="24" height="26" rx="4" fill="var(--success)"/><text x="114" y="82" fill="var(--muted)">0.2 s</text><line x1="80" y1="112" x2="500" y2="112" stroke="var(--border)"/><text x="80" y="136" fill="var(--muted)">time until the page answers</text></svg>
\`\`\``, 3),
];
const carl = [
	mail({ kind: "mail", name: "Monogram", text: "The login-inator hangs after about an hour. Suspect the token refresh in `src/auth/refresh.ts`. Reproduce it with a test first." }, 41),
	...step("read", { path: "src/auth/refresh.ts" }, "1  export async function refresh(token: string) {", 40),
	...step("grep", { pattern: "refresh\\(" }, "src/auth/refresh.ts:1\nsrc/http.ts:48", 40),
	...step("edit", { path: "src/auth/refresh.ts" }, "@@ -4,3 +4,5 @@\n-  const fresh = await refresh(token);\n+  refreshing ??= refresh(token).finally(() => (refreshing = undefined));\n+  const fresh = await refreshing;\n", 38),
	...step("bash", { command: "bun test src/auth" }, "14 pass\n0 fail", 37),
	say("Two requests refresh at once; the second is refused and the page waits for ever. Fixed with one shared refresh, 14 tests pass.", 12),
	user("Push it and open a pull request, please. The token is @s:danville-github", 3),
	...step("bash", { command: "git status --short" }, " M src/auth/refresh.ts\n M test/refresh.test.ts", 2),
	...step("bash", { command: "bun run lint" }, "no problems", 2),
	...step("read", { path: ".github/pull_request_template.md" }, "## What\n## Why", 2),
	...step("bash", { command: "git push -u origin fix/login-inator" }, null, 1),
];
const irving = [
	mail({ kind: "mail", name: "Monogram", text: "May a refresh token be used twice at the same time? Look at RFC 9700." }, 41),
	...step("web_search", { query: "RFC 9700 refresh token rotation reuse" }, "rfc-editor.org/rfc/rfc9700", 40),
	...step("read", { path: "https://www.rfc-editor.org/rfc/rfc9700" }, "4.14.2 ...", 39),
	say("No. With rotation, a second use of the same refresh token **revokes the whole family** (RFC 9700, 4.14.2).", 30),
	user("Which login-inators get this right? Compare a few.", 2),
	...step("web_search", { query: "oauth client library single flight refresh" }, null, 1),
];
const roger = [
	mail({ kind: "mail", name: "Monogram", text: "Write the release note for the login-inator fix on `fix/login-inator`." }, 3),
	...step("read", { path: "CHANGELOG.md" }, "## 2.4.0", 3),
	say("Before I write it: who reads this one?", 2),
];
const lines: RoomLine[] = [
	{ id: "l1", at: ago(90), from: "user", by: "You", text: "Can 2.4.1 go out today? @carl @roger" },
	{ id: "l2", at: ago(89), from: "carl", by: "Carl", text: "Yes, once the refresh fix is merged. Tests pass; nothing else is open for 2.4.1." },
	{ id: "l3", at: ago(88), from: "roger", by: "Roger", text: "Note is drafted:\n\n> **Citizens of Danville: the login-inator no longer hangs** when a session is renewed in two tabs at once.\n\n@irving is the RFC link public?" },
	{ id: "l4", at: ago(87), from: "irving", by: "Irving", text: "It is: https://www.rfc-editor.org/rfc/rfc9700#section-4.14.2" },
	{ id: "l5", at: ago(86), from: "note", by: "", text: "Everyone has answered" },
];

const form = (html: string) => ({ kind: "form" as const, html, plain: plainForm(html) });
const bot = (id: string, name: string, role: string, more: Partial<BotView>): BotView => ({ kind: "bot", id, name, tag: id, role, access: "ask", place: "space", where: "Kiri container", unread: 0, state: "ready", line: "", at: ago(5), asks: [], runs: "claude-opus-5-5", ...more });
const team: TeamView = {
	settings: DEFAULTS,
	bots: [
		bot("monogram", "Monogram", "Runs the agency", { line: "Roger is on it. Wait at expiry, before and after", at: ago(3) }),
		bot("carl", "Carl", "Fixes bugs, unpaid", {
			state: "needs", at: ago(1), place: "computer", where: "this Mac",
			asks: [{ id: "a1", bot: "carl", at: ago(1), body: { kind: "approval", title: "Carl wants to run a command", prompt: { full: "Allow tool: bash\nCommand: git push -u origin fix/login-inator", compact: "Allow tool: bash\nCommand: git push -u origin fix/login-inator", shellCommand: "git push -u origin fix/login-inator", session: "Approve git push for this session" } } }],
		}),
		bot("irving", "Irving", "Researches, keeps a scrapbook of it all", { state: "working", access: "read", at: ago(1), runs: "gemini-4-neon" }),
		bot("roger", "Roger", "Announces releases, as mayor", {
			state: "needs", at: ago(2),
			asks: [{ id: "a2", bot: "roger", at: ago(2), body: form(`<form><fieldset><legend>Who reads this release note?</legend><label><input type="radio" name="who" value="users" checked> The citizens of Danville</label><label><input type="radio" name="who" value="devs"> The other scientists</label></fieldset></form>`) }],
		}),
	],
	rooms: [{ kind: "room", id: "104-days", tag: "104-days", name: "104 Days", topic: "What we ship this summer", members: ["monogram", "carl", "irving", "roger"], unread: 2, line: "Irving: It is: rfc-editor.org", at: ago(86) }],
	routines: [
		{ id: "r1", bot: "irving", name: "Whatcha Doin", task: "Read the issues opened since yesterday and tell me the three that matter, with links.", when: { at: "08:30", days: [1, 2, 3, 4, 5] }, on: true, next: nextRun({ at: "08:30", days: [1, 2, 3, 4, 5] }, now) },
		{ id: "r2", bot: "carl", name: "Self-Destruct Check", task: "Run the whole test suite on main. Only write when something fails.", when: { at: "02:00", days: [0, 1, 2, 3, 4, 5, 6] }, on: true, next: nextRun({ at: "02:00", days: [0, 1, 2, 3, 4, 5, 6] }, now) },
		{ id: "r3", bot: "roger", name: "Mayor's Address", task: "Collect what was merged into the draft of the next release note.", when: { every: 240 }, on: false, next: now },
	],
};
const chats: Record<string, unknown[]> = { monogram, carl, irving, roger };

class Sample implements Link {
	model!: Model;
	async ask<K extends Op>(op: K, params: Ops[K][0]): Promise<Ops[K][1]> {
		const given = params as { to?: string; ask?: string; text?: string };
		let result: unknown = null;
		if (op === "history") result = { items: chats[given.to ?? ""] ?? [], more: false };
		if (op === "lines") result = { items: lines, more: false };
		if (op === "secrets") result = ["danville-github", "inator-api-key", "owca-mainframe"];
		if (op === "secret" && (params as Ops["secret"][0]).keep) result = (params as Ops["secret"][0]).keep?.name || "e-k3j2a1";
		if (op === "answer") {
			result = true;
			for (const one of team.bots) if (one.asks.some(ask => ask.id === given.ask)) Object.assign(one, { asks: [], state: "working" });
			this.model.news({ ev: "team", team: { ...team, bots: team.bots.map(one => ({ ...one })) } });
		}
		if (op === "routine") {
			const { id, on, remove } = params as Ops["routine"][0];
			team.routines = team.routines.flatMap(one => (one.id !== id ? [one] : remove ? [] : [{ ...one, on: on ?? one.on }]));
			this.model.news({ ev: "team", team: { ...team } });
		}
		if (op === "send") this.model.news({ ev: "entry", bot: given.to ?? "", entry: user(given.text ?? "", 0) as never });
		return result as Ops[K][1];
	}
}

export default function preview(pi: ExtensionAPI): void {
	const sample = new Sample();
	const model = new Model(sample);
	sample.model = model;
	model.news({ ev: "team", team });
	pi.registerCommand("bots", { description: "Your team of bots", handler: async (_args, ctx) => {
		await model.open("monogram");
		await showScreen(ctx, model, pi.pi.settings);
	} });
	pi.on("session_start", (_event, ctx) => showStrip(ctx, model, "ctrl+alt+b"));
}
