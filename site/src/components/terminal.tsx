/** The bots' screen of omp, to try out in the page: the same list, chats, questions and keys, with bots that follow a script. */
import { ArrowDown01Icon, ArrowLeft01Icon, ArrowRight01Icon, Clock01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/react";
import { cn } from "cn";
import { Fragment, type KeyboardEvent, type ReactNode, type SubmitEvent, useEffect, useRef, useState, useSyncExternalStore } from "react";
import { Button } from "@/components/ui/button";
import { command, commands, hire, runRoutine, send, suggestions, take, team, toggleRoutine } from "@/lib/demo/script";
import { type Ask, type Block, type Bot, type Part, ROOM, ROUTINES, type State, type Step, type View } from "@/lib/demo/team";

/** Longer runs of steps fold into a line, as in omp. */
const MOST_STEPS = 3;

function Mark({ state }: { state: State }) {
	if (state === "working") return <span aria-hidden="true" className="size-2.5 shrink-0 animate-spin rounded-full border-2 border-primary/30 border-t-primary motion-reduce:animate-none" />;
	return <span aria-hidden="true" className={cn("size-2.5 shrink-0 rounded-full", state === "needs" ? "bg-needs" : "bg-ready")} />;
}

const waitsFor = (ask: Ask | undefined): string => (ask?.kind === "approval" ? "needs your OK" : "has a question");

// ─── The list ───────────────────────────────────────────────────────────

function Entry({ id, on, mark, name, right, tone, children }: { id: string; on: boolean; mark: ReactNode; name: string; right: string | number; tone?: string; children: ReactNode }) {
	return (
		<li>
			<button
				type="button"
				data-chat={id}
				aria-current={on ? "true" : undefined}
				onClick={() => team.open(id)}
				className={cn("grid w-full cursor-pointer grid-cols-[0.75rem_minmax(0,1fr)_auto] items-center gap-x-2.5 border-l-4 border-transparent py-1.5 pr-3 pl-3 text-left -outline-offset-2 hover:bg-accent/60", on && "border-primary bg-accent hover:bg-accent")}
			>
				<span className="flex justify-center text-muted-foreground">{mark}</span>
				<span className={cn("truncate", on && "font-bold")}>{name}</span>
				<span className={cn("text-muted-foreground", tone)}>{right}</span>
				<span className="col-span-2 col-start-2 truncate text-muted-foreground">{children}</span>
			</button>
		</li>
	);
}

function List({ view }: { view: View }) {
	const { bots, room, routines, sel } = view;
	const next = routines.find(routine => routine.on);
	const title = "px-4 pt-4 pb-2 text-muted-foreground";
	return (
		<nav aria-label="Chats" className={cn("min-h-0 w-full shrink-0 overflow-y-auto pb-4 md:w-72 md:border-r", !view.list && "max-md:hidden")}>
			<p className={title} id="demo-bots">BOTS</p>
			<ul aria-labelledby="demo-bots" className="flex flex-col gap-2">
				{bots.map(bot => (
					<Entry key={bot.id} id={bot.id} on={bot.id === sel} mark={<Mark state={bot.state} />} name={bot.name} right={bot.ask ? 1 : bot.unread || bot.at} tone={bot.ask ? "text-needs" : bot.unread ? "text-primary" : undefined}>
						{bot.state === "needs" ? <span className="text-needs">{waitsFor(bot.ask)}</span> : bot.state === "working" ? <span className="text-primary">working…</span> : bot.line || bot.role}
					</Entry>
				))}
			</ul>
			<p className={title} id="demo-groups">GROUPS</p>
			<ul aria-labelledby="demo-groups">
				<Entry id={ROOM} on={sel === ROOM} mark="#" name={room.name} right={room.unread || ""} tone="text-primary">
					{room.writing ? <span className="text-primary">{team.name(room.writing)} is writing…</span> : room.line}
				</Entry>
			</ul>
			<p className={title} id="demo-later">LATER</p>
			<ul aria-labelledby="demo-later">
				<Entry id={ROUTINES} on={sel === ROUTINES} mark={<HugeiconsIcon icon={Clock01Icon} size={14} strokeWidth={2} aria-hidden="true" />} name="Routines" right={routines.length}>
					{next ? `${next.name}, ${next.next}` : "all paused"}
				</Entry>
			</ul>
		</nav>
	);
}

// ─── What is said ───────────────────────────────────────────────────────

/** Text with `**strong**` and backticks; everything else stays what it is. */
function Words({ text }: { text: string }) {
	return text.split(/(\*\*[^*]+\*\*|`[^`]+`)/).map((part, i) =>
		part.startsWith("**") && part.endsWith("**") && part.length > 4 ? <strong key={i} className="font-bold text-foreground">{part.slice(2, -2)}</strong>
		: part.startsWith("`") && part.endsWith("`") && part.length > 2 ? <span key={i} className="text-ready">{part.slice(1, -1)}</span>
		: <Fragment key={i}>{part}</Fragment>,
	);
}

function Said({ part }: { part: Part }) {
	if (typeof part === "string") return <p className="max-w-[75ch] whitespace-pre-line wrap-anywhere"><Words text={part} /></p>;
	if ("code" in part) return <pre tabIndex={0} aria-label="Code" className="overflow-x-auto border-l-2 pl-3 text-ready -outline-offset-2"><code>{part.code}</code></pre>;
	if ("table" in part) {
		const [head = [], ...rows] = part.table;
		return (
			<table className="w-fit max-w-full border-collapse text-left">
				<thead><tr>{head.map(cell => <th key={cell} scope="col" className="border px-2 py-1 font-bold sm:px-3">{cell}</th>)}</tr></thead>
				<tbody>{rows.map(row => <tr key={row[0]}>{row.map((cell, i) => <td key={i} className="border px-2 py-1 sm:px-3">{cell}</td>)}</tr>)}</tbody>
			</table>
		);
	}
	return (
		<dl className="grid max-w-[60ch] grid-cols-[auto_minmax(0,1fr)] items-center gap-x-4 gap-y-3">
			{part.bars.map(bar => (
				<Fragment key={bar.label}>
					<dt>{bar.label}</dt>
					<dd className="flex items-center gap-3">
						<span aria-hidden="true" className={cn("h-6 rounded-sm", bar.tone === "bad" ? "bg-needs" : "bg-ready")} style={{ width: `${bar.value * 0.78}%` }} />
						<span className="whitespace-nowrap text-muted-foreground">{bar.text}</span>
					</dd>
				</Fragment>
			))}
		</dl>
	);
}

const DONE: Record<Step["state"], [glyph: string, said: string]> = { running: ["", "running"], done: ["✓", "done"], stopped: ["–", "stopped"] };

function StepRow({ step, open }: { step: Step; open: boolean }) {
	const [glyph, said] = DONE[step.state];
	return (
		<li>
			<p className="flex items-center gap-2.5">
				<span className="flex w-3 shrink-0 justify-center text-ready">{step.state === "running" ? <Mark state="working" /> : <span aria-hidden="true">{glyph}</span>}</span>
				<span className="sr-only">{said}:</span>
				<span className="shrink-0 font-bold">{step.name}</span>
				<span className="truncate text-muted-foreground">{step.target}</span>
			</p>
			{open && step.out && <pre className="mt-1 mb-2 ml-5.5 border-l-2 pl-3 whitespace-pre-wrap wrap-anywhere text-muted-foreground">{step.out}</pre>}
		</li>
	);
}

/** A line that opens to show what is in it. */
function Fold({ open, turn, title, tone, note, children }: { open: boolean; turn: () => void; title: string; tone: string; note?: string; children: ReactNode }) {
	return (
		<div>
			<button type="button" aria-expanded={open} onClick={turn} className="flex max-w-full cursor-pointer items-center gap-2.5 rounded-sm text-left hover:underline">
				<HugeiconsIcon icon={open ? ArrowDown01Icon : ArrowRight01Icon} size={12} strokeWidth={3} aria-hidden="true" className="shrink-0 text-muted-foreground" />
				<span className={cn("shrink-0", tone)}>{title}</span>
				{note && <span className="truncate text-muted-foreground">{note}</span>}
			</button>
			{open && <div className="mt-1 ml-5.5">{children}</div>}
		</div>
	);
}

function BlockView({ block, open, turn }: { block: Block; open: boolean; turn: () => void }) {
	switch (block.kind) {
		case "user":
			return <div className="bg-card px-3 py-3"><p className="whitespace-pre-line wrap-anywhere"><span className="sr-only">You: </span>{block.text}</p></div>;
		case "say":
			return (
				<div className="flex flex-col gap-3">
					<p className="-mb-3"><span className="font-bold text-primary">{block.by}</span> <span className="ml-1 text-muted-foreground">{block.at}</span></p>
					{block.parts.length ? block.parts.map((part, i) => <Said key={i} part={part} />) : <p className="text-muted-foreground">…</p>}
				</div>
			);
		case "line":
			return <Fold open={open} turn={turn} title={block.title} tone="text-primary"><Said part={block.text} /></Fold>;
		case "note":
			return <p className="text-muted-foreground">{block.text}</p>;
		case "steps": {
			const { steps } = block;
			if (steps.length <= MOST_STEPS) return <ul>{steps.map(step => <StepRow key={step.id} step={step} open={open} />)}</ul>;
			const counts = new Map<string, number>();
			for (const { name } of steps) counts.set(name, (counts.get(name) ?? 0) + 1);
			const running = steps.find(step => step.state === "running");
			return (
				<div>
					<Fold open={open} turn={turn} title={`${steps.length} steps`} tone="text-foreground" note={[...counts].map(([name, n]) => (n > 1 ? `${name} ${n}` : name)).join(", ")}>
						<ul>{steps.map(step => <StepRow key={step.id} step={step} open />)}</ul>
					</Fold>
					{!open && running && <ul><StepRow step={running} open={false} /></ul>}
				</div>
			);
		}
	}
}

const quiet = (block: Block | undefined): boolean => block?.kind === "steps" || block?.kind === "line" || block?.kind === "note";

function Log({ id, blocks, all }: { id: string; blocks: Block[]; all: boolean }) {
	/** Folds turned the other way than `all`. */
	const [turned, setTurned] = useState<ReadonlySet<string>>(new Set());
	useEffect(() => setTurned(new Set()), [all]);
	const turn = (block: string): void => {
		const next = new Set(turned);
		if (!next.delete(block)) next.add(block);
		setTurned(next);
	};
	return (
		// Laid out from its end, so it opens there and stays there while something is being said.
		<div role="log" aria-label={`Chat with ${team.name(id)}`} aria-busy={blocks.some(block => block.kind === "say" && block.live)} tabIndex={0} className="flex min-h-0 flex-1 flex-col-reverse overflow-y-auto px-3 -outline-offset-2 sm:px-4">
			<div className="mb-auto flex flex-col py-4">
				{blocks.length === 0 && <p className="text-muted-foreground">A new conversation. Say what you want done.</p>}
				{blocks.map((block, i) => (
					<div key={block.id} className={cn(i > 0 && !(quiet(block) && quiet(blocks[i - 1])) && "mt-5")}>
						<BlockView block={block} open={turned.has(block.id) !== all} turn={() => turn(block.id)} />
					</div>
				))}
			</div>
		</div>
	);
}

// ─── What waits for the user ────────────────────────────────────────────

/** A box as omp draws it, its title in the top edge. */
function Box({ title, children }: { title: string; children: ReactNode }) {
	return (
		<fieldset data-ask className="mx-3 mb-3 max-h-[60%] min-w-0 shrink-0 overflow-y-auto rounded-md border border-needs px-3 pb-3 sm:mx-4">
			<legend className="px-2 font-bold text-needs">{title}</legend>
			{children}
		</fieldset>
	);
}

function Approval({ bot, ask }: { bot: Bot; ask: Ask }) {
	return (
		<Box title={ask.title}>
			<p className="mb-3 whitespace-pre-line wrap-anywhere">{ask.detail}</p>
			<div className="flex flex-wrap gap-2 font-sans">
				{ask.options.map((option, i) => <Button key={option} type="button" size="sm" variant={i === 0 ? "default" : "secondary"} data-first={i === 0 || undefined} className="h-auto min-h-8 max-w-full py-1 text-left whitespace-normal" onClick={() => team.answer(bot.id, option)}>{option}</Button>)}
			</div>
		</Box>
	);
}

function Question({ bot, ask }: { bot: Bot; ask: Ask }) {
	const [chosen, choose] = useState<string | undefined>(ask.options[0]);
	const [own, setOwn] = useState("");
	const answer = chosen ?? own.trim();
	const submit = (event: SubmitEvent): void => {
		event.preventDefault();
		if (answer) team.answer(bot.id, answer);
	};
	return (
		<Box title={`${bot.name} asks`}>
			<form onSubmit={submit} aria-label={ask.title} className="flex flex-col gap-1">
				<p className="font-bold">{ask.title}</p>
				{ask.options.map(option => (
					<label key={option} className="flex cursor-pointer items-center gap-2.5 py-0.5 hover:bg-accent/60">
						<input type="radio" name={ask.id} checked={chosen === option} onChange={() => choose(option)} data-first={chosen === option || undefined} className="size-3.5 accent-primary" />
						{option}
					</label>
				))}
				<div className="mt-1 flex items-center gap-3">
					<input aria-label="An answer in your own words" placeholder="Or in your own words" value={own} maxLength={80} autoComplete="off" onChange={event => (setOwn(event.target.value), choose(event.target.value.trim() ? undefined : ask.options[0]))} className="min-w-0 flex-1 bg-transparent py-1 text-base outline-none placeholder:text-muted-foreground focus-visible:underline focus-visible:decoration-primary focus-visible:underline-offset-4 md:text-sm" />
					<Button type="submit" size="sm" className="font-sans" disabled={!answer}>Send answer</Button>
				</div>
			</form>
		</Box>
	);
}

function NewBot() {
	const [name, setName] = useState("");
	const [role, setRole] = useState("");
	const submit = (event: SubmitEvent): void => {
		event.preventDefault();
		if (name.trim() && role.trim()) hire(name.trim(), role.trim());
	};
	const field = "min-w-0 border-b bg-transparent py-1 text-base outline-none placeholder:text-muted-foreground focus-visible:border-primary md:text-sm";
	return (
		<Box title="New bot">
			<form onSubmit={submit} aria-label="New bot" className="flex flex-col gap-3">
				<div className="grid grid-cols-[auto_minmax(0,1fr)] items-center gap-x-4 gap-y-2">
					<label htmlFor="demo-name">Name</label>
					<input id="demo-name" data-first value={name} onChange={event => setName(event.target.value)} required maxLength={20} autoComplete="off" placeholder="What you call it" className={field} />
					<label htmlFor="demo-role">Job</label>
					<input id="demo-role" value={role} onChange={event => setRole(event.target.value)} required maxLength={60} autoComplete="off" placeholder="Writes the docs nobody writes" className={field} />
				</div>
				<div className="flex gap-2 font-sans">
					<Button type="submit" size="sm">Add to the team</Button>
					<Button type="button" size="sm" variant="secondary" onClick={() => team.set({ making: false, notice: undefined })}>Cancel</Button>
				</div>
			</form>
		</Box>
	);
}

// ─── Writing ────────────────────────────────────────────────────────────

interface Choice {
	id: string;
	note: string;
}

/** What the last word can become: a command at the start, a bot after an `@`. */
function choicesFor(text: string, view: View): Choice[] {
	if (/^\/\w*$/.test(text)) return commands.filter(command => command.id.startsWith(text) && command.id !== text);
	const typed = /(?:^|\s)@([\p{L}\p{N}_-]*)$/u.exec(text)?.[1]?.toLowerCase();
	if (typed === undefined) return [];
	return view.bots.filter(bot => bot.id !== view.sel && bot.id.startsWith(typed) && bot.id !== typed).map(bot => ({ id: `@${bot.id}`, note: bot.role }));
}

function Composer({ view, name, asks }: { view: View; name: string; asks: boolean }) {
	const [text, setText] = useState("");
	const [at, setAt] = useState(0);
	const [shut, setShut] = useState(false);
	const choices = shut ? [] : choicesFor(text, view);
	const here = Math.min(at, choices.length - 1);
	const type = (next: string): void => (setText(next), setAt(0), setShut(false));
	const pick = (choice: Choice): void => type(text.replace(/[/@][\p{L}\p{N}_-]*$/u, `${choice.id} `));
	const submit = (event: SubmitEvent): void => {
		event.preventDefault();
		const said = text.trim();
		if (!said) return;
		if (!command(said)) send(said);
		type("");
	};
	const onKeyDown = (event: KeyboardEvent): void => {
		if (event.nativeEvent.isComposing) return;
		const taken = choices[here];
		if (taken) {
			if (event.key === "ArrowDown") setAt((here + 1) % choices.length);
			else if (event.key === "ArrowUp") setAt((here - 1 + choices.length) % choices.length);
			else if (event.key === "Enter" || (event.key === "Tab" && !event.shiftKey)) pick(taken);
			else if (event.key === "Escape") setShut(true);
			else return;
			event.preventDefault();
			event.stopPropagation();
		} else if (text && (event.key === "ArrowUp" || event.key === "ArrowDown")) event.stopPropagation();
		else if (text && event.ctrlKey && event.key === "c" && event.currentTarget instanceof HTMLInputElement && event.currentTarget.selectionStart === event.currentTarget.selectionEnd) {
			type("");
			event.preventDefault();
			event.stopPropagation();
		}
	};
	return (
		<form onSubmit={submit} className="relative shrink-0 px-3 sm:px-4">
			{choices.length > 0 && (
				<ul id="demo-choices" role="listbox" aria-label="Suggestions" className="absolute inset-x-3 bottom-full border bg-card sm:inset-x-4">
					{choices.map((choice, i) => (
						<li key={choice.id} id={`demo-choice-${i}`} role="option" aria-selected={i === here} onPointerDown={event => (event.preventDefault(), pick(choice))} className={cn("flex cursor-pointer gap-4 px-3 py-1 hover:bg-accent", i === here && "bg-accent")}>
							<span className="shrink-0">{choice.id}</span>
							<span className="truncate text-muted-foreground">{choice.note}</span>
						</li>
					))}
				</ul>
			)}
			<div className={cn("flex items-center gap-2 border-y py-2", asks ? "border-needs" : "border-primary")}>
				<input
					data-composer
					role="combobox"
					aria-label={`Message ${name}`}
					aria-autocomplete="list"
					aria-expanded={choices.length > 0}
					aria-controls="demo-choices"
					aria-activedescendant={choices.length ? `demo-choice-${here}` : undefined}
					value={text}
					maxLength={300}
					autoComplete="off"
					enterKeyHint="send"
					placeholder={`Message ${name}, @ brings in another bot`}
					onChange={event => type(event.target.value)}
					onKeyDown={onKeyDown}
					className="min-w-0 flex-1 bg-transparent px-2 text-base text-foreground caret-primary outline-none placeholder:text-muted-foreground md:text-sm"
				/>
				<Button type="submit" size="xs" className="font-sans" disabled={!text.trim()}>Send</Button>
			</div>
		</form>
	);
}

// ─── Routines ───────────────────────────────────────────────────────────

function Routines({ view }: { view: View }) {
	return (
		<ul aria-label="Routines" className="flex min-h-0 flex-1 flex-col gap-5 overflow-y-auto px-3 py-4 sm:px-4">
			{view.routines.map(routine => (
				<li key={routine.id}>
					<p className="flex gap-3"><span className="font-bold">{routine.name}</span> <span className="text-muted-foreground">{team.name(routine.bot)}</span> <span className={cn("ml-auto", routine.on ? "text-ready" : "text-muted-foreground")}>{routine.on ? "on" : "paused"}</span></p>
					<p className="text-muted-foreground">{routine.when}{routine.on && `, next ${routine.next}`}</p>
					<p className="max-w-[75ch]">{routine.task}</p>
					<div className="mt-2 flex gap-2 font-sans">
						<Button type="button" size="xs" variant="secondary" aria-label={`${routine.on ? "Pause" : "Resume"} ${routine.name}`} onClick={() => toggleRoutine(routine.id)}>{routine.on ? "Pause" : "Resume"}</Button>
						<Button type="button" size="xs" variant="secondary" aria-label={`Run now: ${routine.name}`} onClick={() => runRoutine(routine.id)}>Run now</Button>
					</div>
				</li>
			))}
		</ul>
	);
}

// ─── The screen ─────────────────────────────────────────────────────────

function Key({ keys, children, run }: { keys: string; children: string; run: () => void }) {
	return (
		<button type="button" onClick={run} className="cursor-pointer rounded-sm py-1 whitespace-nowrap hover:text-foreground">
			<kbd className="mr-1.5 font-mono text-foreground max-md:hidden">{keys}</kbd>{children}
		</button>
	);
}

function Head({ view, bot }: { view: View; bot: Bot | undefined }) {
	const { sel, room } = view;
	const about = bot ? bot.role : sel === ROOM ? "Monogram, Carl, Irving, Roger" : "What runs by itself";
	const facts = bot ? [bot.runs, bot.where, bot.may].filter(Boolean).join(" · ") : sel === ROOM ? room.topic : "";
	return (
		<div className="flex shrink-0 items-center gap-2.5 border-b px-3 py-3 sm:px-4">
			<Button type="button" size="icon-sm" variant="ghost" aria-label="All chats" className="-ml-2 md:hidden" onClick={() => team.set({ list: true })}><HugeiconsIcon icon={ArrowLeft01Icon} strokeWidth={2} aria-hidden="true" /></Button>
			{bot && <Mark state={bot.state} />}
			<p className="shrink-0 font-bold">{team.name(sel)}</p>
			<p className="truncate text-muted-foreground">{about}</p>
			<p className="ml-auto truncate text-muted-foreground max-lg:hidden">{facts}</p>
		</div>
	);
}

export default function Terminal() {
	const view = useSyncExternalStore(team.subscribe, team.view, team.view);
	const { sel, list, making } = view;
	const [all, setAll] = useState(false);
	const root = useRef<HTMLDivElement>(null);
	/** Somebody has clicked in here. */
	const used = useRef(false);
	const bot = view.bots.find(bot => bot.id === sel);
	const ask = bot?.ask;
	const waiting = team.nextWaiting();

	useEffect(() => team.start(), []);

	/** Puts the keys where they are of use: on what waits, else in the message box. */
	const focus = (): void => {
		// On a touch screen this would bring up the keyboard over the chat.
		if (matchMedia("(pointer: coarse)").matches) return;
		(root.current?.querySelector<HTMLElement>("[data-ask] [data-first]") ?? root.current?.querySelector<HTMLElement>("[data-composer]"))?.focus({ preventScroll: true });
	};
	// Follows whoever is using the terminal; never takes the keys from the rest of the page.
	useEffect(() => {
		const active = document.activeElement;
		if (root.current?.contains(active) || (active === document.body && used.current)) focus();
	}, [sel, ask?.id, making]);

	const move = (by: number): void => {
		const chats = team.chats;
		team.open(chats[(chats.indexOf(sel) + by + chats.length) % chats.length]!);
	};
	const next = (): void => {
		const to = team.nextWaiting();
		if (to) team.open(to);
	};
	const make = (): void => team.set({ making: true, list: false, notice: undefined });

	const onKeyDown = (event: KeyboardEvent<HTMLDivElement>): void => {
		const target = event.target as HTMLElement;
		const composer = target.closest("[data-composer]") !== null;
		const free = composer || target.closest("[data-chat]") !== null;
		if (event.ctrlKey && !event.metaKey && !event.altKey && !event.shiftKey) {
			const run = { g: next, o: () => setAll(!all), n: make }[event.key];
			if (!run) return;
			run();
		} else if (event.altKey || event.metaKey || event.ctrlKey) return;
		else if (free && (event.key === "ArrowUp" || event.key === "ArrowDown")) move(event.key === "ArrowUp" ? -1 : 1);
		else if (event.key === "Escape") {
			if (making) team.set({ making: false, notice: undefined });
			else if (target.closest("[data-ask]")) root.current?.querySelector<HTMLElement>("[data-composer]")?.focus({ preventScroll: true });
			else if (!list && matchMedia("(width < 48rem)").matches) team.set({ list: true });
			else target.blur();
		} else return;
		event.preventDefault();
	};

	return (
		<div ref={root} role="group" aria-label="The bots' screen, a demo you can use" onKeyDown={onKeyDown} onPointerDown={() => (used.current = true)} className="term relative flex h-[42rem] max-h-[max(34rem,88svh)] flex-col overflow-hidden rounded-2xl border-6 border-frame bg-background text-foreground sm:rounded-3xl">
			<div className="flex shrink-0 items-center gap-2 overflow-x-auto bg-frame px-3 py-2.5 sm:px-4">
				<p className="shrink-0 font-heading text-base font-semibold max-sm:sr-only">Try it</p>
				{suggestions(view).map(one => <Button key={one.label} type="button" size="sm" variant={one.text ? "secondary" : "default"} onClick={() => (used.current = true, take(one))}>{one.label}</Button>)}
				<Button type="button" size="sm" variant="ghost" onClick={() => team.startOver()}>Start over</Button>
			</div>
			<div className="flex min-h-0 flex-1 font-mono text-[0.8125rem]/relaxed [font-variant-ligatures:none] sm:text-sm/relaxed">
				<List view={view} />
				<div className={cn("flex min-w-0 flex-1 flex-col", list && "max-md:hidden")}>
					<Head view={view} bot={bot} />
					{sel === ROUTINES ? <Routines view={view} /> : <Log key={sel} id={sel} blocks={view.logs[sel] ?? []} all={all} />}
					{making ? <NewBot /> : bot && ask && (ask.kind === "approval" ? <Approval key={ask.id} bot={bot} ask={ask} /> : <Question key={ask.id} bot={bot} ask={ask} />)}
					{view.notice && <p role="alert" className="shrink-0 px-3 pb-2 text-needs sm:px-4">{view.notice}</p>}
					{sel !== ROUTINES && <Composer key={`to-${sel}`} view={view} name={team.name(sel)} asks={ask !== undefined} />}
					<div className="flex shrink-0 gap-x-5 overflow-x-auto px-3 py-2 text-muted-foreground sm:px-4">
						<Key keys="↑↓" run={() => move(1)}>next chat</Key>
						{waiting && <Key keys="ctrl+g" run={next}>next that waits</Key>}
						<Key keys="ctrl+o" run={() => setAll(!all)}>details</Key>
						<Key keys="ctrl+n" run={make}>new bot</Key>
					</div>
				</div>
			</div>
			<p role="status" className="sr-only">{view.news}</p>
		</div>
	);
}
