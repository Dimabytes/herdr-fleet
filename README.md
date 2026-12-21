# Herdr Fleet

Run several coding agents in parallel in [Herdr](https://herdr.dev/) under one orchestrator. It works in both Herdr programs: Herdr TUI, the terminal multiplexer (`herdr` CLI), and the Herdr desktop app on herdr-core (`hc` CLI). This repo is an agent skill: a `SKILL.md` with scripts that teaches your agent (Claude Code, Codex, and others) a new workflow.

It works with any mix of the agent CLIs Herdr supports (Claude, Codex, Cursor, Devin, and others); you only need the ones you have installed.
Use it to split a big research task, fan out a review, or cross-check one question on different models.

Agents report through files, not chat. Background watchers wake the orchestrator when a report is final.

![One prompt starts a bug review on claude, codex, cursor and devin in a Herdr grid](assets/demo.gif)

## Requirements

- macOS or Linux. Windows is not supported: the scripts are zsh.
- [Herdr](https://herdr.dev/): Herdr TUI or the Herdr app
- `zsh`, `python3`
- Node.js 18+ for the [Skills CLI](https://github.com/vercel-labs/skills) (`npx skills`)
- at least one agent CLI that Herdr supports, installed and logged in

## Install

```bash
npx skills add Dimabytes/herdr-fleet -g --skill herdr-fleet
npx skills add herdrdev/herdr -g --skill herdr # Herdr TUI only: the official Herdr skill, the fleet loads it first
```

The Herdr app needs no second skill: the fleet reads the manual that `hc --skill` prints from the installed herdr-core.

The skill finds the Herdr it runs in by itself: `HERDR_ENV=1` means Herdr TUI, `HC_TERMINAL_ID` means the Herdr app. The scripts and the run files are the same in both.

| | Herdr TUI | Herdr app |
| --- | --- | --- |
| Layout | one tab per run, agents in an even grid of panes | one tab per agent, named after the agent |
| Notice when a task ends | herdr notification | the app marks the agent in its sidebar and tab bar |
| Agent start | `herdr agent start` in a pane | `hc run` through your login shell |

## Quickstart

1. Herdr TUI: run `herdr` in your project, then start your agent in a pane (for example `claude`). Herdr app: open a tab in your project and start your agent there.
2. Ask it: "use herdr-fleet: review this repo on claude-opus, codex-sol and cursor-grok, then compare the reports".
3. On first launch the skill creates `.herdr-fleet.config.json` in the project root. Edit it to keep only your agents.

> [!WARNING]
> Fleet agents usually run with auto-approve: cursor `--force` (in the example config), devin `--permission-mode bypass`, grok `--always-approve`, command-code `--yolo`. No approval prompt stops these agents before a destructive command. The skill gives each agent a no-destruction rule, but it is an instruction, not a sandbox. Remove these flags if you do not accept that risk.

## Agents

The skill does not hardcode models. It reads `.herdr-fleet.config.json` in the project root, so each project has its own agents.
Create it once per project: copy [`herdr-fleet.config.example.json`](skills/herdr-fleet/herdr-fleet.config.example.json) there. The skill does not create it: without the file `launch.sh` stops with an error. The example has one entry per model (claude opus and sonnet, codex luna, sol and astra, cursor grok and composer). Keep only the agents you have installed.

Model ids drift. `scripts/models.sh` asks each installed CLI for its live model list: use it to fix a stale id. `MODEL=<id> launch.sh ...` overrides the model at launch time. You can also launch a bare kind (`launch.sh <name> <pane> codex`) with no config entry at all.

```json
{
  "agents": {
    "codex-sol": {
      "kind": "codex",
      "model": "gpt-6.1-sol",
      "args": ["--approve-for-me"],
      "notes": "Workhorse for coding and careful analysis, long single-task runs."
    }
  }
}
```

| Field   | Meaning                                                  |
| ------- | -------------------------------------------------------- |
| key     | agent name you use in chat: "run it on codex-sol and cursor-grok" |
| `kind`  | `herdr agent start --kind` value (the Herdr app takes the same names), or `command-code` (headless `cmd -p` per task, see [kinds.md](skills/herdr-fleet/kinds.md)) |
| `model` | passed as `--model <model>`; omit for the CLI default |
| `args`  | extra CLI args, one array item per argv item. Permissions: the CLI's classifier mode if it has one (claude `--permission-mode auto`, codex `--approve-for-me`), otherwise full auto-approve. grok is the exception: its `auto` mode blocks at random, so use `--always-approve` |
| `notes` | what it is good at; the orchestrator picks agents by it  |

## Scripts

| Script      | What it does                                                         |
| ----------- | -------------------------------------------------------------------- |
| `models.sh` | list the live model ids of each installed agent CLI |
| `launch.sh` | start an agent (config entry or bare kind, optional `MODEL=`) in a pane, cwd = run dir. Herdr app: in its own terminal and tab |
| `prompt.sh` | send a numbered task (own report, appended `finish.sh` line, optional `--replaces <agent>:<n>`) or a `--raw` nudge; flushes the agent's message queue (Enter for cursor and devin, Ctrl+X Ctrl+S for claude) and prints `QUEUED` if the message is still not delivered |
| `finish.sh` | the agent runs it as its last action: checks the task's report and writes `done-<n>` |
| `watch.sh`  | background watcher for one task: exits on done, idle, blocked, gone, timeout, exited (raises a herdr notification) |
| `command-code-run.sh` | runs one headless `cmd -p` task inside a command-code agent's pane |
| `collect.sh` | run index: every task of every agent in `index.md`; exits 0 only when every task is done or replaced (`prompt.sh --replaces`) |
| `cleanup.sh` | dry run by default; `--close` stops a run's processes and closes its panes (Herdr app: its terminals) |
| `grid.py`   | tiles a run's panes into an even grid (max 10 per tab). Herdr app: prints a placeholder, nothing to tile |
| `session.py` | picks Herdr TUI or the Herdr app; for the TUI it finds the orchestrator's own herdr session and pane by cwd. Pins the result in `$R/herdr.env`; the other scripts load it |
| `backend.sh` | the `herdr` and `hc` calls behind one set of functions; the other scripts source it |

## Contributors

<table>
  <tr>
    <td align="center" valign="top" width="120"><a href="https://github.com/Dimabytes"><img src="https://github.com/Dimabytes.png?size=100" width="100" alt="Dimabytes"/><br/><sub><b>Dmitrii Stovpets</b></sub></a><br/>💻 📖</td>
    <td align="center" valign="top" width="120"><a href="https://github.com/felipebasurto"><img src="https://github.com/felipebasurto.png?size=100" width="100" alt="felipebasurto"/><br/><sub><b>Felipe Basurto</b></sub></a><br/>💻 📖</td>
  </tr>
</table>

## License

MIT — see [LICENSE](./LICENSE).
