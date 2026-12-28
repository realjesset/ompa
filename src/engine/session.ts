/**
 * One bot's omp session. omp does the work: models, tools, history, compaction, retries and approvals
 * all follow the user's omp settings. ompa adds the bot's character, its team tools, and carries omp's
 * dialogs to whichever screen is open.
 */
import * as fs from "node:fs";
import {
	AgentRegistry,
	type AgentSession,
	type AgentSessionEvent,
	createAgentSession,
	type ExtensionAPI,
	type ExtensionApprovalAnswer,
	type ExtensionContext,
	type ExtensionFormDialogResult,
	type ExtensionUIContext,
	getAgentDir,
	logger,
	type SessionEntry,
	SessionManager,
	type Settings,
} from "@oh-my-pi/pi-coding-agent";
import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";
import { createNoOpUIContext } from "@oh-my-pi/pi-coding-agent/extensibility/extensions/noop-ui-context";
import { initializeExtensions } from "@oh-my-pi/pi-coding-agent/modes/runtime-init";
import type { ImageContent } from "@oh-my-pi/pi-ai";
import type { RichTextPart } from "@oh-my-pi/pi-wire";
import { botHome } from "./paths";
import { photoRules } from "./photos";
import { plainForm } from "./plain";
import { type AskAnswer, type AskBody, type BotSpec, MAIL, type MailDetails } from "./protocol";
import { eachText, pieces, type Vault } from "./secrets";
import type { Space } from "./space";

/** What all bots share of the omp process they live in. */
export interface Host {
	settings: Settings;
	modelRegistry: ExtensionContext["modelRegistry"];
	vault: Vault;
}

export interface Hooks {
	/** omp needs the user. Resolves `undefined` when `signal` aborts or the dialog is closed. */
	ask(body: AskBody, options: { signal?: AbortSignal; toolCallId?: string }): Promise<AskAnswer>;
	entry(entry: SessionEntry): void;
	event(event: AgentSessionEvent): void;
	/** The bot rests: nothing runs and nothing can wake it but a new message. */
	rested(end: { said: string; failed?: string; stopped: boolean }): void;
	tools(pi: ExtensionAPI): void;
	/** Added to omp's system prompt. */
	prompt(): string;
}

/** What a tool call asks for, in words; other tools go by their names. */
const WANTS: Record<string, string> = {
	bash: "run a command",
	write: "write a file",
	edit: "edit a file",
	bot_create: "add bots",
	group_create: "open a group",
	routine_add: "add a routine",
	folder_open: "open a folder of yours",
	deliver: "put something on your computer",
	space_move: "work somewhere else",
	my_tool: "run a tool of the team",
	skill_save: "remember how something is done",
	tool_save: "save a tool for the team",
	learned_remove: "forget something it learned",
};
/** What a bot that may only look can still ask for. */
const LOOKS: Record<string, true> = { folder_open: true, space_move: true, skill_save: true, tool_save: true, learned_remove: true };

/** Entries that belong in a chat; the rest is omp's bookkeeping. */
export function shown(entry: SessionEntry): boolean {
	return entry.type === "message" || entry.type === "custom_message" || entry.type === "compaction";
}

function textOf(content: unknown): string {
	if (typeof content === "string") return content.trim();
	if (!Array.isArray(content)) return "";
	return content
		.flatMap(part => (part?.type === "text" && typeof part.text === "string" ? [part.text] : []))
		.join("\n")
		.trim();
}

export class BotSession {
	#manager: Promise<SessionManager> | undefined;
	#session: Promise<AgentSession> | undefined;
	#live: AgentSession | undefined;
	#said = "";
	#failed: string | undefined;
	#stopped = false;
	#closing: Promise<void> = Promise.resolve();

	constructor(
		readonly spec: BotSpec,
		readonly host: Host,
		readonly space: Space,
		readonly hooks: Hooks,
	) {}

	/** The omp session once the bot has been needed. */
	get live(): AgentSession | undefined {
		return this.#live;
	}

	manager(): Promise<SessionManager> {
		this.#manager ??= (async () => {
			// omp lets one process at a time own a session file; the last owner has to be gone.
			await this.#closing;
			const home = botHome(this.spec.id);
			fs.mkdirSync(home, { recursive: true, mode: 0o700 });
			const saved = this.spec.sessionFile;
			const manager = saved && fs.existsSync(saved) ? await SessionManager.open(saved, undefined, undefined, { suppressBreadcrumb: true }) : SessionManager.create(home);
			if (manager.getSessionFile() !== saved) await manager.setSessionName(this.spec.name, "user");
			this.spec.sessionFile = manager.getSessionFile();
			manager.onEntryAppended = entry => {
				if (shown(entry)) this.hooks.entry(entry);
			};
			return manager;
		})();
		this.#manager.catch(() => (this.#manager = undefined));
		return this.#manager;
	}

	#open(): Promise<AgentSession> {
		this.#session ??= this.#create();
		this.#session.catch(() => (this.#session = undefined));
		return this.#session;
	}

	async #create(): Promise<AgentSession> {
		const { spec, host, hooks } = this;
		const home = botHome(spec.id);
		const sessionManager = await this.manager();
		const settings = await host.settings.cloneForCwd(home);
		const own = spec.place === "space";
		if (own) await this.space.choose();
		lookup("tools.approvalMode")?.override(settings, spec.access === "full" ? "yolo" : "always-ask");
		// omp runs a helper without the bot's rules when it is isolated or in a thread of its own.
		lookup("task.isolation.enabled")?.override(settings, false);
		lookup("task.workerThreads")?.override(settings, 0);
		if (own) {
			// The user's other omp sessions are theirs.
			lookup("task.crossInstance")?.override(settings, false);
			// A helper can do no more there than the bot, which is free in its space.
			const policies = lookup("tools.approval");
			policies?.override(settings, { task: "allow", ...(policies.get(settings) as object) });
		}
		const { session, setToolUIContext } = await createAgentSession({
			cwd: home,
			agentDir: getAgentDir(),
			settings,
			sessionManager,
			modelRegistry: host.modelRegistry,
			authStorage: host.modelRegistry.authStorage,
			// Each bot is the main agent of a tree of its own.
			agentRegistry: new AgentRegistry(),
			...(spec.model ? { modelPattern: spec.model } : {}),
			...(spec.effort ? { thinkingLevel: spec.effort as AgentSession["thinkingLevel"] } : {}),
			appendSystemPrompt: hooks.prompt(),
			extensions: [pi => hooks.tools(pi), photoRules],
			inheritedNamedSecrets: await host.vault.get(Object.keys(spec.secrets ?? {})),
			// What works on this machine stays out of a space, and so does what would only start it.
			...(own ? { disableExtensionDiscovery: true, enableMCP: false, enableLsp: false } : {}),
			interactivePrompts: true,
			bindProcessState: false,
			autoTitle: false,
			agentDisplayName: spec.name,
		});
		const ui = this.#ui();
		const report = (error: unknown) => logger.warn("ompa: an extension failed in a bot", { bot: spec.id, error: String(error) });
		await initializeExtensions(session, {
			mode: "rpc",
			uiContext: ui,
			reportSendError: (_action, error) => report(error),
			reportRuntimeError: error => report(error.error),
		});
		setToolUIContext(ui, true);
		session.subscribe(event => this.#on(event));
		this.#live = session;
		return session;
	}

	#on(event: AgentSessionEvent): void {
		if (event.type === "message_end" && event.message.role === "assistant") {
			const message = event.message;
			this.#failed = message.stopReason === "error" ? message.errorMessage || "The model request failed" : undefined;
			this.#said = this.shown(textOf(message.content)) || this.#said;
		}
		this.hooks.event(event);
		if (event.type === "agent_end") this.#rest();
	}

	#rest(): void {
		const end = { said: this.#said, failed: this.#failed, stopped: this.#stopped };
		this.#said = "";
		this.#failed = undefined;
		this.#stopped = false;
		this.hooks.rested(end);
	}

	/** omp's dialogs, answered by whoever looks at the bot. */
	#ui(): ExtensionUIContext {
		const { ask } = this.hooks;
		const base = createNoOpUIContext(() => false);
		// Getters such as `theme` stay getters.
		return Object.defineProperties(Object.create(base) as ExtensionUIContext, Object.getOwnPropertyDescriptors({
			approve: async (prompt, options): Promise<ExtensionApprovalAnswer> => {
				const tool = /^Allow tool: (.+)$/m.exec(prompt.full)?.[1];
				// A bot that may only look is refused at once; its prompt says so too.
				if (this.spec.access === "read" && !LOOKS[tool ?? ""]) return "deny";
				const title = tool ? `${this.spec.name} wants to ${WANTS[tool] ?? `use ${tool}`}` : `${this.spec.name} needs your OK`;
				const { full, compact, shellCommand } = prompt;
				const safe = { ...prompt, ...this.seal({ full, compact, ...(shellCommand === undefined ? {} : { shellCommand }) }) };
				const value = await ask({ kind: "approval", title, prompt: safe }, { signal: options?.signal, toolCallId: options?.toolCallId });
				// omp takes only an answer its prompt offers; anything else is a no there.
				return (value ?? "deny") as ExtensionApprovalAnswer;
			},
			formDialog: async (html, options) => ((await ask({ kind: "form", html, plain: plainForm(html) }, { signal: options?.signal })) ?? undefined) as ExtensionFormDialogResult | undefined,
			select: async (title, options, dialog) => {
				const labels = options.map(option => (typeof option === "string" ? option : option.label));
				const value = await ask({ kind: "select", title, options }, { signal: dialog?.signal });
				return typeof value === "string" && labels.includes(value) ? value : undefined;
			},
			confirm: async (title, message, dialog) => (await ask({ kind: "confirm", title, message }, { signal: dialog?.signal })) === true,
			input: async (title, placeholder, dialog) => {
				const value = await ask({ kind: "input", title, placeholder, secret: dialog?.secret }, { signal: dialog?.signal });
				return typeof value === "string" ? value : undefined;
			},
		} satisfies Partial<ExtensionUIContext>));
	}

	/** Runs `start` on the session. A turn that never began still ends, with why. */
	async #run(start: (session: AgentSession) => Promise<unknown>): Promise<void> {
		try {
			await start(await this.#open());
		} catch (error) {
			// Mid-turn, omp reports the end itself.
			if (this.#live?.isRunActive) throw error;
			this.#failed = error instanceof Error ? error.message : String(error);
			this.#rest();
		}
	}

	/** Gives the bot the secrets `text` names, and returns what each is called in this chat. */
	async #grant(session: AgentSession, text: string): Promise<ReadonlyMap<string, RichTextPart & object>> {
		const given = new Map<string, RichTextPart & object>();
		for (const { id, value, ephemeral } of await this.host.vault.in(text)) {
			const known = session.obfuscator?.describeNamedSecret(id);
			const { n, placeholder } = known ? { n: known.n, placeholder: session.obfuscator?.placeholderForNamedSecret(id) ?? "" } : await session.registerNamedSecret(id, value, { ephemeral });
			this.spec.secrets = { ...this.spec.secrets, [id]: placeholder };
			given.set(id, { type: "secret", id, ...(ephemeral ? { ephemeral, n } : {}) });
		}
		return given;
	}

	/** What omp made of a secret, by its name again: for screens, other bots and the disk. */
	shown = <T>(value: T): T => {
		const names = Object.entries(this.spec.secrets ?? {}).filter(([, placeholder]) => placeholder);
		if (!names.length) return value;
		return eachText(value, text => (text.includes("$$") ? names.reduce((text, [id, placeholder]) => text.replaceAll(placeholder, `@s:${id}`), text) : text));
	};

	/** The same for what a tool was given, where omp has put the secrets themselves. */
	seal = <T>(value: T): T => {
		const hidden = this.#live?.obfuscator;
		return hidden?.hasSecrets() ? this.shown(eachText(value, text => hidden.obfuscate(text))) : value;
	};

	/** The user's message: a prompt, or a steer while the bot works. */
	user(text: string, images?: ImageContent[]): Promise<void> {
		return this.#run(async session => {
			const given = await this.#grant(session, text);
			const richText = given.size ? pieces(text, new Set(given.keys())).map(piece => (typeof piece === "string" ? piece : (given.get(piece.id) ?? ""))) : undefined;
			return session.prompt(text, { streamingBehavior: "steer", images, userInitiated: true, ...(richText ? { richText } : {}) });
		});
	}

	/** A message of ompa's, which starts a turn. */
	mail(prompt: string, details: MailDetails): Promise<void> {
		return this.#run(async session => {
			const given = await this.#grant(session, prompt);
			const content = given.size ? pieces(prompt, new Set(given.keys())).map(piece => (typeof piece === "string" ? piece : this.spec.secrets?.[piece.id])).join("") : prompt;
			return session.sendCustomMessage<MailDetails>({ customType: MAIL, content, display: true, details, attribution: "agent" }, { triggerTurn: true });
		});
	}

	async stop(): Promise<void> {
		if (!this.#live?.isRunActive) return;
		this.#stopped = true;
		await this.#live.abort();
	}

	/** Ends the omp session; the next message opens it again, with its history and the bot's settings as they are then. */
	close(): Promise<void> {
		const session = this.#session;
		this.#session = undefined;
		this.#manager = undefined;
		this.#live = undefined;
		if (session) this.#closing = session.then(live => live.dispose()).catch(error => logger.warn("ompa: a bot's session did not close cleanly", { bot: this.spec.id, error: String(error) }));
		return this.#closing;
	}
}
