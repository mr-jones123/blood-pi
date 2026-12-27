# Kernel sandbox and sandboxed audit subagents

Blood Pi runs command execution inside the macOS kernel sandbox (Seatbelt via `/usr/bin/sandbox-exec`) when it is
available. Subagents used by the review and audit commands get their own disposable checkout and the same sandbox
policy.

## Existing command execution

`tool_bash` (`src/tools.blood`) builds every shell command with `sandboxed_bash`: `/usr/bin/sandbox-exec -p <profile>
bash -c <command>` with the working directory set to the tool root. The Python interpreter in `src/repl.blood`
(`Repl.spawn_at`) is launched the same way.

The Seatbelt profile in `src/sandbox.blood` starts with `(deny default)` and allows:

- process, signal, sysctl, mach lookup, file reads and ioctl (normal interpreter/runtime operation);
- `file-write*` only under the workspace root, `/private/tmp`, `/tmp`, `$TMPDIR`/`$TMP`, optional extra roots, and
  `/dev/null`;
- network writes only if `allow_network` is set; command execution keeps network denied.

`bpi run` and TUI workers therefore run their shell and Python children under kernel-enforced write and network
restrictions. If `/usr/bin/sandbox-exec` is missing (non-macOS), commands fall back to direct execution.

## Sandboxed subagents and audit commands

```sh
bpi review --root ./project
bpi security-audit --root ./project --out report.md
bpi test-audit --projects /Users/xy/Programming/Self-Projects
```

In the TUI, type `/review`, `/security-audit` or `/test-audit` in the editor and press Enter. They use
the current session's provider, model, base URL and API key, default their root to the current folder,
and accept an optional path (`/review ./project`) or audit flags (`/security-audit --projects ../ --out report.md`).
The report streams into the transcript through the TUI worker.

`review`, `security-audit` and `test-audit` share `AuditArgs` (`--root`, `--projects`, provider/model flags,
`--max-turns`, `--timeout-s`, `--out`, `--keep`, `--list`). `--list` prints the discovered targets and exits without
calling a model.

- `--projects DIR` scans direct child directories that are main git repositories (a `.git` directory), skipping hidden
  folders and linked worktrees (`.git` file). `--root` audits one explicit folder.
- Each target gets one subagent, launched as a parallel `bpi run` child (`std.tasks.par_map`). A git target gets a
  disposable detached worktree under `/private/tmp/bpi-subagent-<pid>-<seq>/work`; the worktree and scratch directory
  are removed after the run unless `--keep` is set. The original project is never modified.
- Subagent tools are `read,grep,find,bash` (no `write`/`edit` and no interpreter). Their bash calls go through
  `sandboxed_bash` with the worktree as the writable workspace; git metadata is supplied as an extra writable root.
  Non-git targets use `BPI_SANDBOX_READ_ONLY=1` so only temp directories are writable.
- The prompt for each kind is `audit_prompt`: code review (bugs/regressions/tests), security audit (secrets,
  injection, auth/credential handling, unsafe file/process behavior), or test audit (coverage, flaky/slow tests,
  failures). Results are printed grouped by project and kind, with an optional combined markdown report (`--out`).
- The child `bpi run` process itself is not wrapped in a second Seatbelt profile because macOS refuses nested
  `sandbox-exec`; it needs network for model calls. Every command it executes is wrapped in the seatbelt profile,
  and its only file-modifying tools are `bash` commands under that profile.

## Verification

- `src/sandbox_tests.blood`: profile contains deny-by-default, writable roots and `/dev/null`; a live sandbox command
  writes inside its workspace, is refused an outside write (`Operation not permitted`), and cannot open a network
  socket; child environment snapshots preserve inherited variables and policy flags.
- `src/repl_tests.blood`: a sandboxed interpreter writes inside its root and is refused an outside write.
- `src/subagent_tests.blood`: project scanning, worktree creation/cleanup, non-git read-only policy, subagent command
  report parsing and parallel result order; a subagent that ends without a report (including a `max_turns` stop)
  fails its result with the stop reason. A local mock-provider run (`bpi review` and `bpi test-audit --projects`)
  verified that subagent bash cannot write outside its worktree, leaves the original repo untouched, and cleans up
  its worktree.

## Limits

- Kernel enforcement is macOS-only (`sandbox-exec`); other platforms currently execute commands without a kernel
  sandbox.
- Reads are allowed globally; the sandbox restricts writes and network for command execution.
- Subagent audits are read/report workflows (no code edits); `write`/`edit` tools are intentionally not offered.
