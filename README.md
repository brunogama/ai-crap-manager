# AI Crap Manager

Centralized management for AI-generated configuration files across all your projects.

One directory. Symlinks everywhere. Git stays clean.

## The Problem

Every AI coding tool drops config files at your project root:

```
my-project/
  .claude/           # Claude Code
  CLAUDE.md
  .cursor/           # Cursor
  .cursorules
  .windsurf/         # Windsurf
  .windsurfrules
  .github/copilot-instructions.md
  .aider.conf.yml    # Aider
  .cline/            # Cline
  .roo/              # Roo
  .codex/            # Codex
  ...
```

This causes real problems:

- **Git pollution.** PRs full of AI config diffs that nobody reviews. Merge conflicts on `.cursorules` because two developers use different prompts.
- **Cross-tool friction.** You refine a CLAUDE.md over weeks, then want to use Cursor on the same project. Now you have two sets of instructions that drift apart.
- **No portability.** Switch machines and your carefully tuned agent configs are scattered across dozens of repos. No way to back them up, template them, or sync them.
- **Team noise.** Half the team uses Claude, half uses Cursor. Everyone's configs end up in the repo, and `.gitignore` becomes a battlefield.

## The Solution

`ai-crap-manager` (acm) moves all AI config files into a single central directory (`~/.agent-crap/`) and replaces them with symlinks. The AI tools see symlinks and work normally. Git sees entries in `.gitignore` and stays clean.

```
~/.agent-crap/
  projects/
    my-app/              # All AI configs for my-app live here
      .claude/
      CLAUDE.md
      .cursor/
      .cursorules
    another-repo/
      .claude/
      CLAUDE.md
  templates/             # Reusable starter configs
  snapshots/             # Named point-in-time captures
  backups/               # Automatic safety nets
  registry.json          # Maps project names to original paths
```

Your project root gets symlinks:

```
my-project/
  .claude -> ~/.agent-crap/projects/my-project/.claude
  CLAUDE.md -> ~/.agent-crap/projects/my-project/CLAUDE.md
  .cursor -> ~/.agent-crap/projects/my-project/.cursor
```

## Installation

### As a Claude Code Skill

Copy the skill into your Claude Code skills directory:

```bash
cp -r skills/ai-crap-manager ~/.claude/skills/ai-crap-manager
```

Then use it by saying things like "register this repo" or "track my ai files" in Claude Code.

### Standalone

The core is a single bash script with no dependencies beyond `bash`, `python3`, and standard Unix tools.

```bash
# Clone
git clone https://github.com/brunogama/ai-crap-manager.git

# Initialize the central store
bash ai-crap-manager/scripts/setup.sh init

# Install the shell alias (adds 'acm' to .zshrc/.bashrc)
bash ai-crap-manager/scripts/setup.sh alias-install
source ~/.zshrc  # or ~/.bashrc

# Register your first project
cd ~/Code/my-project
acm register
```

## Quick Start

```bash
# 1. Initialize
acm init

# 2. Register a project (moves configs to store, creates symlinks)
cd ~/Code/my-project
acm register

# 3. Register all projects at once
acm adopt ~/Code

# 4. Check status
acm status
acm list
```

## Features

### Core Operations

```bash
acm init                    # Create ~/.agent-crap/ store
acm register [path]         # Register project (default: cwd)
acm unregister [path]       # Restore files to project, remove from registry
acm sync [path]             # Fix broken symlinks, absorb new AI files
acm sync-all                # Sync every registered project
acm status [path]           # Symlink health, tracked files, snapshots
acm list                    # All registered projects with metadata
acm detect [path]           # Which AI tools are in use
```

### Batch Operations

```bash
acm batch-register ~/Code/*  # Register multiple projects
acm scan ~/Code              # Find repos with AI configs (non-destructive)
acm adopt ~/Code             # Scan + register everything found
```

`scan` is read-only -- it reports what it finds. `adopt` acts on what `scan` would find.

### Custom File Tracking

Track any file or directory, not just built-in AI patterns:

```bash
acm track my-prompts.txt           # Single file
acm track "prompts/,configs/ai/"   # Comma-separated, dirs
acm track "*.prompts"              # Glob patterns
acm track nested/path/config.yaml  # Nested paths

acm untrack my-prompts.txt         # Restore to project
acm tracked                        # List everything (built-in + custom)
```

`track` auto-registers the project if needed, moves the file to the store, creates a symlink, and adds it to `.gitignore`. `untrack` reverses all of that.

### Templates

Save a project's AI config as a reusable template. Apply it to new projects.

```bash
acm template save swift-pro ~/Code/my-polished-app
acm template apply swift-pro ~/Code/new-project
acm template list
acm template show swift-pro
acm template delete swift-pro
```

Use cases:
- "Swift app" template with your CLAUDE.md, hooks, and agents pre-configured
- "React" template with Cursor rules and Copilot instructions
- "Minimal" template with just a CLAUDE.md skeleton

### Snapshots

Named, intentional captures of a project's AI config state. Unlike automatic backups, snapshots are deliberate.

```bash
acm snapshot stable              # Capture current state
acm snapshot-list                # See all snapshots
acm snapshot-restore stable      # Roll back (auto-backs up current state first)
```

Use before experimenting with major config changes. Restore takes seconds.

### Auto-Sync Hooks

Install hooks so you never think about syncing:

```bash
acm hook-install [path]    # Install all hooks
acm hook-remove [path]     # Clean removal
```

What gets installed:

| Hook | Trigger | Effect |
|------|---------|--------|
| Git post-checkout | Branch switch | Recreates symlinks |
| Git post-merge | After pull/merge | Absorbs new AI files |
| fswatch watcher | Store file changes | Live sync (if fswatch installed) |
| macOS LaunchAgent | WatchPaths | Background daemon |

### Inspection

```bash
acm diff [path]     # Content diff between store and project
acm tree [path]     # Tree view of managed files
acm stats           # Global: project count, agent usage, disk
```

### Maintenance

```bash
acm doctor           # Health check: JSON validity, broken links, orphans
acm gc               # Remove backups older than 30 days, orphaned dirs
acm export out.tar.gz   # Portable archive of entire store
acm import out.tar.gz   # Restore on new machine
```

## Supported AI Tools

| Pattern | Tool |
|---------|------|
| `.claude/`, `CLAUDE.md` | Claude Code |
| `.cursor/`, `.cursorules` | Cursor |
| `.windsurf/`, `.windsurfrules` | Windsurf |
| `.github/copilot-instructions.md` | GitHub Copilot |
| `.vscode/ai-instructions.md` | VS Code AI |
| `.aider*` | Aider |
| `.cline/`, `.clinerules` | Cline |
| `.roo/`, `.roomodes` | Roo |
| `.codex/` | Codex |
| `.copilot/` | Copilot |
| `.bolt/` | Bolt |
| `.devin/` | Devin |
| `.replit/` | Replit |
| `.idx/` | IDX |

Plus any custom files via `acm track`.

## Workflows

### Onboard all existing projects

```bash
acm init
acm adopt ~/Code
acm alias-install
```

Three commands. Every project with AI configs is now centralized.

### New project from template

```bash
cd ~/Code/new-project
acm template apply swift-pro
acm hook-install
```

Start coding with your full AI setup ready.

### Before a risky config change

```bash
acm snapshot working
# ... rewrite CLAUDE.md, change hooks, experiment ...
acm snapshot-restore working    # nope, back to safety
```

### Moving to a new machine

```bash
# Old machine
acm export ~/Desktop/ai-configs.tar.gz

# New machine
acm import ~/Desktop/ai-configs.tar.gz
acm sync-all
```

### Periodic maintenance

```bash
acm doctor    # catch problems
acm gc        # reclaim space
acm stats     # see the big picture
```

## How It Works

1. **Register** moves AI config files/dirs from project root into `~/.agent-crap/projects/{name}/`.
2. **Symlinks** are created at the original locations pointing back to the store.
3. **`.gitignore`** is updated with all known AI patterns.
4. **Registry** (`registry.json`) tracks which projects are managed, what files are tracked, and which agents are detected.
5. **Sync** verifies symlinks are intact, recreates broken ones, and absorbs new AI files that appeared since last sync.
6. **Templates** are copies of a project's store directory, saved under `~/.agent-crap/templates/`.
7. **Snapshots** are copies saved under `~/.agent-crap/snapshots/{project}/{name}/`.

Every destructive operation creates a backup first. `unregister` fully restores files to their original locations.

## Safety

- All destructive operations auto-backup before proceeding
- `unregister` restores every file to its original location
- `snapshot-restore` backs up current state before restoring
- `import` backs up existing store before overwriting
- `doctor` catches corruption, orphans, and broken links
- `gc` only removes backups older than 30 days
- Registry is the single source of truth

## Requirements

- bash 4+
- python3 (for JSON manipulation in registry)
- Standard Unix tools (cp, ln, rm, find, du, diff, tar)
- Optional: `tree` (for `acm tree`), `fswatch` (for live sync)
- macOS or Linux

## Project Structure

```
ai-crap-manager/
  scripts/
    setup.sh          # The entire tool -- single script, no dependencies
  skills/
    ai-crap-manager/
      SKILL.md         # Claude Code skill definition
      scripts/
        setup.sh       # Same script, skill-local copy
  LICENSE
  README.md
```

## License

MIT
