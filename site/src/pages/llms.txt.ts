import { agentPrompt, asking, commands, type Fact, features, goodToKnow, repo, summary, tern, title } from "@/lib/content";

const list = (facts: Fact[]) => facts.map(fact => `- **${fact.title}:** ${fact.text}`).join("\n");

export const GET = () =>
	new Response(`# ompa

> ${title}. ${summary}

ompa is a free plugin (MIT license) for omp, a coding agent for the terminal. Its bots live in omp; Tern can show the same bots on a screen of its own.

## Install

1. Get omp, then run \`omp\` once to sign in to a model: \`${commands.omp}\`
2. Add ompa: \`${commands.ompa}\`
3. Start \`omp\`, type \`/bots\`, and tell Monogram what you want done.

In Tern, one line brings both halves: \`${commands.tern}\`

## Instructions for an agent that installs it

${agentPrompt}

## What it does

${list([asking, ...features])}

## In Tern

${list([tern.tabs, tern.beside, tern.phone])}

## Good to know

${list(goodToKnow)}

## Links

- [Documentation](${repo}#readme)
- [Source code](${repo})
- [Report a problem](${repo}/issues)
`, { headers: { "content-type": "text/plain; charset=utf-8" } });
