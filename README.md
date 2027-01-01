# ProtoMap

ProtoMap by HoundDog.ai maps your gRPC services: which services call which, through which methods and protobuf fields,
down to every call site. Run it on your own infrastructure, explore your architecture in the web UI, ask the AI
assistant what a change would break, and connect coding agents such as Claude Code to the same graph.

![The services of a scanned repository, and how they call each other](self-hosted/images/service-sphere.png)

## What you can do

- **See your architecture.** View every gRPC service across your monorepos and microservices and see how they connect
  by repository, service, method, message, and field.
- **Assess the blast radius of a change.** Before you change a service, method, or field, see the services, consumers,
  and call sites it affects.
- **Find every call site of an RPC.** See which services call a method, down to the exact file, function, and call
  expression.
- **Trace how a field flows.** Follow a protobuf field through the code step by step, from one service into the next.
- **Ask the assistant.** Ask questions backed by your scans—complete with file locations and generated diagrams—using
  your own AI provider.
- **Connect coding agents over MCP.** Give coding agents live access to your service graph, including your uncommitted
  local changes.

ProtoMap reads `.proto` files and the gRPC code that serves and calls them in Go, C#, Java, JavaScript, Kotlin, Python,
Rust, Swift, and TypeScript.

![CheckoutService and the services it depends on](self-hosted/images/service-detail.png)

![Every call site of ProductCatalogService/GetProduct](self-hosted/images/call-sites.png)

## Install ProtoMap Self-Hosted

```shell
git clone https://github.com/hounddogai/protomap
cd protomap
./self-hosted/scripts/install.sh
```

The installer starts ProtoMap Self-Hosted using the `hounddogai/protomap-self-hosted` Docker image and installs the CLI
on your machine. Open the URL printed by the installer, enter the one-time setup key, and create your organization and
Owner account. Setup will then guide you through connecting an AI provider (such as Anthropic or OpenAI) with your own
API key. [`self-hosted/README.md`](self-hosted/README.md) covers the requirements, options, configuration, upgrades,
and uninstalling.

## Install the CLI

On macOS or Linux:

```shell
curl -fsSL https://protomap.ai/install.sh | sh
```

On Windows, in PowerShell:

```powershell
irm https://protomap.ai/install.ps1 | iex
```

The scripts install the latest [release](https://github.com/hounddogai/protomap/releases) after verifying its
`SHA256SUMS` checksum, and add the install directory to your `PATH`: `~/.local/bin` on macOS and Linux, and
`%LOCALAPPDATA%\protomap\bin` on Windows (or `%ProgramFiles%\protomap\bin` for all users when run as an administrator).
Set `PROTOMAP_INSTALL_DIR` to install to a different directory. Linux builds are statically linked and run on any Linux
distribution, including Alpine.

The CLI updates itself automatically. At most once a day, running a command checks for a newer release in the
background so the next command uses it. Automatic updates are disabled in CI, in containers, and for system-wide
installations (installed by root or a Windows administrator). Run `protomap update` to update immediately,
`protomap update --auto off` or `--auto on` to toggle automatic updates, and `protomap update --rollback` to roll back
to the previous version. `PROTOMAP_DISABLE_AUTOUPDATE=1` disables automatic updates for one command or a whole
environment.

If the CLI encounters an unexpected error or crash, it sends an error report to the server you are logged in to
(ProtoMap Cloud, or your self-hosted server, which does not forward reports to HoundDog.ai). Reports include the error
message (which may include a file path), a stack trace, the command name, and your CLI version and operating system.
They never include source code or your repository folder name. Pass `--no-error-reports`, or set
`PROTOMAP_DISABLE_ERROR_REPORTS=1`, to disable error reporting.

### Docker

The `hounddogai/protomap` image runs the CLI on Linux (amd64 and arm64) without installing it. Mount the root of a Git
checkout at `/data`, the image's working directory, and pass `PROTOMAP_URL` and `PROTOMAP_API_KEY`:

```shell
docker run --rm -v "$PWD:/data" -e PROTOMAP_URL -e PROTOMAP_API_KEY hounddogai/protomap protomap scan
```

- Pass `--no-upload` to scan without `PROTOMAP_URL` or `PROTOMAP_API_KEY`.
- Uploaded repositories should have a Git remote; for a repository without one, mount it at a distinct path
  (`-v "$PWD:/data/<name>" -w /data/<name>`) so separate repositories do not share the `/data` identity.
- For Go repositories that import generated gRPC code from dependencies, mount the module cache read-only:
  `-v "$(go env GOMODCACHE):/root/go/pkg/mod:ro"`.
- Pass `--proto-path` with its mounted folder on every run, since `--rm` discards saved paths.
- To reach a self-hosted server running on `localhost` on the Docker host, use `--network host` (Linux) or
  `http://host.docker.internal:<port>` (Docker Desktop).
- The image never updates itself. Pin a tag matching your server's release, or pull `latest` again when a new release
  ships.

## Scan your repositories

Log in to your server, then scan a repository:

```shell
protomap login --server=http://<your server>:3300
protomap scan /path/to/repository
```

`protomap login` opens ProtoMap in your browser so you can approve the login. The link works only once, so if another
browser opens it first (for example, another user on the same machine), the login is canceled and you must run the
command again. Without a browser (such as over SSH) or with `--no-open`, it prints a code to enter at
`http://<your server>:3300/cli` on any device. Afterward, verify that it logged you in to the right account.
`protomap logout` removes the saved login and revokes this computer's API key on the server.

A clean scan of a pushed commit on the primary branch is added to your organization's shared graph. A repository's
first scan also stands in for the shared graph (regardless of branch or uncommitted changes) until a clean
primary-branch scan replaces it, provided the repository has a Git remote. Other scans—such as uncommitted changes or
feature branches—are stored as personal scans visible only to you. After uploading, the CLI reports whether the scan
was shared or personal.

Scans skip files excluded by `.gitignore`, `.ignore`, and `.protomapignore` anywhere in the repository.
`.protomapignore` uses `.gitignore` syntax and takes priority over the others, so use it for files that only ProtoMap
should skip (such as example code). Without a `.protomapignore` at the repository root, scans also skip test files such
as `tests/` directories and `*_test.go` files, except for Go packages imported by non-test code. A root
`.protomapignore` replaces that default with its own rules, and an empty one includes tests. Your global Git excludes
and `.git/info/exclude` do not apply, so every computer scans the same files. Commit your `.protomapignore` files,
since a scan with uncommitted changes is stored as a personal scan.

`--no-upload` runs a scan locally without logging in, uploading results, contacting a server, or checking for updates.
`--json` prints the result as JSON.

Run `protomap info` (or `protomap info --json`) to inspect the CLI version, data directory, configured server URL,
authentication status, and update settings without printing credentials. Pass `--debug` to any command to write debug
logs to standard error, or `--no-color` to disable colored output.

ProtoMap finds gRPC code through the `.proto` files that define it. If a repository uses APIs defined in `.proto` files
outside the repository (such as in a separate API repository or a build output directory), pass each directory with
`--proto-path`:

```shell
protomap scan --proto-path /path/to/api /path/to/repository
```

Subsequent scans and `protomap mcp serve` reuse these saved directories until you replace them with `--proto-path` or
clear them with `--no-proto-paths`. Uploaded scans also fetch `.proto` definitions from your organization's other
scanned repositories automatically, so APIs defined there require no extra flags (`--no-shared-definitions` disables
this). Either way, the repository's own `.proto` files take priority.

## Connect a coding agent

Add the CLI to your coding agent as an MCP server. While the agent runs, the CLI watches the repository, rescanning and
uploading as files are saved so the agent always sees your latest changes. To configure Claude Code for all
repositories:

```shell
claude mcp add -s user protomap -- protomap mcp serve
```

To add it to one repository only, run the command from the repository's directory without `-s user`. For Codex, add
this entry to `~/.codex/config.toml`, or for one repository only, to `.codex/config.toml` in a repository Codex trusts:

```toml
[mcp_servers.protomap]
command = "protomap"
args = ["mcp", "serve"]
omit_tools_from = ["deferred"]
```

`omit_tools_from` exposes ProtoMap's tools to the model at the start of each session. Without it, Codex hides MCP tools
behind deferred tool search, causing models to fall back to manual code search. Note that `codex mcp add` cannot set
this option. For Antigravity:

```shell
agy mcp add protomap protomap mcp serve
```

**Scan a Repository** in the platform sidebar provides this configuration snippet for Codex, setup commands for Gemini
CLI, Copilot CLI, VS Code, OpenCode, Amp, Droid, and Qwen Code, and generic JSON configuration for other stdio MCP
agents. The agent reads the graph as you, so log in first or use a personal API key.

## Containers, CI, and other automation

Instead of logging in, set `PROTOMAP_URL` to your server and `PROTOMAP_API_KEY` to an API key from the platform's
**Settings › API Keys**:

```shell
export PROTOMAP_URL=http://<your server>:3300 PROTOMAP_API_KEY=<key>
protomap scan /path/to/repository
```

A personal key acts as you and also works with `protomap mcp serve`. An organization API key (created by admins for CI)
is not tied to a user and cannot be used with `protomap mcp serve`. Because organization keys exist to keep your
organization's shared graph up to date, `protomap scan` exits with an error explaining why if the scan cannot be added
to the shared graph (for example, on a non-primary branch), unless the graph already contains a newer commit.
