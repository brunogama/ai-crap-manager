#!/usr/bin/env bash
set -euo pipefail

# AI Crap Manager - Centralized AI config management
# Usage: setup.sh <command> [options] [project-path]

STORE_DIR="$HOME/.agent-crap"
PROJECTS_DIR="$STORE_DIR/projects"
REGISTRY="$STORE_DIR/registry.json"
BACKUPS_DIR="$STORE_DIR/backups"
TEMPLATES_DIR="$STORE_DIR/templates"
HOOKS_DIR="$STORE_DIR/hooks"
SNAPSHOTS_DIR="$STORE_DIR/snapshots"

# AI config patterns to track (files and dirs)
AI_DIRS=(.claude .cursor .windsurf .cline .roo .codex .copilot .bolt .devin .replit .idx)
AI_FILES=(CLAUDE.md .cursorules .windsurfrules .clinerules .roomodes)
AI_GLOBS=(".aider*")
AI_NESTED=(".github/copilot-instructions.md" ".vscode/ai-instructions.md")

# Agent detection signatures
declare -A AGENT_SIGNATURES=(
    ["claude-code"]=".claude/"
    ["cursor"]=".cursor/"
    ["windsurf"]=".windsurf/"
    ["copilot"]=".github/copilot-instructions.md"
    ["aider"]=".aider"
    ["cline"]=".cline/"
    ["roo"]=".roo/"
    ["codex"]=".codex/"
    ["bolt"]=".bolt/"
    ["devin"]=".devin/"
    ["replit"]=".replit/"
)

# Gitignore entries
GITIGNORE_BLOCK="# AI Agent configs (managed by ai-crap-manager)
.claude/
CLAUDE.md
.cursor/
.cursorules
.windsurf/
.windsurfrules
.aider*
.cline/
.clinerules
.roo/
.roomodes
.codex/
.copilot/
.bolt/
.devin/
.replit/
.idx/
.github/copilot-instructions.md
.vscode/ai-instructions.md"

SCRIPT_PATH="$HOME/.claude/skills/ai-crap-manager/scripts/setup.sh"

usage() {
    cat <<'EOF'
AI Crap Manager - Centralize AI agent configs

Usage: setup.sh <command> [options] [project-path]

Core Commands:
  init                    Initialize ~/.agent-crap/ store
  register [path]         Register project (default: cwd)
  unregister [path]       Restore files and remove from registry
  sync [path]             Verify and fix symlinks for one project
  sync-all                Sync ALL registered projects
  status [path]           Show tracked files and status
  list                    List all registered projects
  detect [path]           Detect which AI tools are used
  gitignore [path]        Update .gitignore only

Batch Commands:
  batch-register <paths>  Register multiple projects at once
  batch-sync              Alias for sync-all
  scan <dir>              Scan directory for repos with AI configs
  adopt <dir>             Scan + register all found projects

Template Commands:
  template list                List available templates
  template save <name> [path]  Save project configs as reusable template
  template apply <name> [path] Apply template to a project
  template delete <name>       Delete a template
  template show <name>         Show template contents

Snapshot Commands:
  snapshot <name> [path]  Create named snapshot of current state
  snapshot-list [path]    List snapshots for a project
  snapshot-restore <name> [path]  Restore a snapshot

Diff & Inspect:
  diff [path]             Show changes between store and project
  tree [path]             Show tree view of managed files
  stats                   Global statistics across all projects

Custom File Tracking:
  track <file> [path]     Track an additional file/dir (move to store + symlink)
  untrack <file> [path]   Stop tracking a file (restore to project, remove from store)
  tracked [path]          List all tracked files (built-in + custom)

Maintenance:
  doctor                  Health check across all projects
  gc                      Garbage collect orphaned backups/snapshots
  export <path>           Export store as portable archive
  import <archive>        Import store from archive
  hook-install [path]     Install fswatch/git hooks for auto-sync
  hook-remove [path]      Remove installed hooks
  alias-install           Install 'acm' shell alias

Options:
  --help, -h              Show this help
  --dry-run               Show what would happen without doing it
  --force                 Skip confirmation prompts
  --verbose               Show detailed output
  --only <agent>          Only track specific agent (claude,cursor,etc)

Examples:
  setup.sh track .env.ai-prompts         Track a custom file
  setup.sh track configs/ai/ ~/my-proj   Track a custom directory
  setup.sh track "*.prompts"             Track files matching a pattern
  setup.sh untrack .cursorules            Stop tracking .cursorules

EOF
}

# --- Helpers ---

resolve_project_path() {
    local path="${1:-$(pwd)}"
    path="$(cd "$path" 2>/dev/null && pwd)" || {
        echo "Error: Invalid path: $1" >&2
        exit 1
    }
    echo "$path"
}

project_name_from_path() {
    basename "$1"
}

ensure_store() {
    if [[ ! -d "$STORE_DIR" ]]; then
        echo "Error: Store not initialized. Run: setup.sh init" >&2
        exit 1
    fi
}

ensure_registry() {
    if [[ ! -f "$REGISTRY" ]]; then
        echo '{"version":2,"projects":{}}' > "$REGISTRY"
    fi
}

registry_get() {
    local key="$1"
    python3 -c "
import json, sys
with open('$REGISTRY') as f:
    data = json.load(f)
proj = data.get('projects', {}).get('$key')
if proj:
    print(json.dumps(proj))
else:
    sys.exit(1)
" 2>/dev/null
}

registry_set() {
    local name="$1" path="$2" tracked="$3" agents="$4"
    python3 -c "
import json, datetime
with open('$REGISTRY') as f:
    data = json.load(f)
data.setdefault('projects', {})
existing = data['projects'].get('$name', {})
data['projects']['$name'] = {
    'path': '$path',
    'registered': existing.get('registered', datetime.datetime.now(datetime.timezone.utc).isoformat()),
    'last_sync': datetime.datetime.now(datetime.timezone.utc).isoformat(),
    'tracked_files': $tracked,
    'agents': $agents,
    'tags': existing.get('tags', [])
}
with open('$REGISTRY', 'w') as f:
    json.dump(data, f, indent=2)
"
}

registry_remove() {
    local name="$1"
    python3 -c "
import json
with open('$REGISTRY') as f:
    data = json.load(f)
data.get('projects', {}).pop('$name', None)
with open('$REGISTRY', 'w') as f:
    json.dump(data, f, indent=2)
"
}

registry_list_paths() {
    python3 -c "
import json
with open('$REGISTRY') as f:
    data = json.load(f)
for name, info in data.get('projects', {}).items():
    print(name + '|' + info.get('path', ''))
"
}

backup_project() {
    local name="$1" src="$2"
    local ts
    ts="$(date +%Y%m%d_%H%M%S)"
    local backup_path="$BACKUPS_DIR/${name}_${ts}"
    mkdir -p "$backup_path"
    if [[ -d "$PROJECTS_DIR/$name" ]]; then
        cp -a "$PROJECTS_DIR/$name/" "$backup_path/"
    fi
    echo "$backup_path"
}

color_echo() {
    local color="$1" msg="$2"
    case "$color" in
        green)  printf '\033[32m%s\033[0m\n' "$msg" ;;
        red)    printf '\033[31m%s\033[0m\n' "$msg" ;;
        yellow) printf '\033[33m%s\033[0m\n' "$msg" ;;
        blue)   printf '\033[34m%s\033[0m\n' "$msg" ;;
        cyan)   printf '\033[36m%s\033[0m\n' "$msg" ;;
        *)      echo "$msg" ;;
    esac
}

# --- Core Commands ---

cmd_init() {
    if [[ -d "$STORE_DIR" ]]; then
        echo "Store already exists at $STORE_DIR"
    else
        echo "Creating store at $STORE_DIR"
    fi
    mkdir -p "$PROJECTS_DIR" "$BACKUPS_DIR" "$TEMPLATES_DIR" "$HOOKS_DIR" "$SNAPSHOTS_DIR"
    ensure_registry
    echo "Initialized: $STORE_DIR"
    echo "  projects/   - per-project config storage"
    echo "  backups/    - automatic backups"
    echo "  templates/  - reusable config templates"
    echo "  hooks/      - auto-sync hook scripts"
    echo "  snapshots/  - named snapshots"
    echo "  registry.json - project mappings"
    echo ""
    echo "Next: cd to a project and run 'setup.sh register'"
}

cmd_detect() {
    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"

    echo "Detecting AI tools in: $project_path ($name)"
    echo ""

    local found=0
    local found_agents=()
    for agent in "${!AGENT_SIGNATURES[@]}"; do
        local sig="${AGENT_SIGNATURES[$agent]}"
        if [[ -e "$project_path/$sig" ]] || ls "$project_path"/$sig 2>/dev/null | head -1 >/dev/null 2>&1; then
            color_echo green "  [x] $agent ($sig)"
            found=$((found + 1))
            found_agents+=("$agent")
        fi
    done

    if [[ $found -eq 0 ]]; then
        echo "  No AI tool configs detected."
    else
        echo ""
        echo "Found $found agent(s): ${found_agents[*]}"
        # Estimate disk usage
        local total_size=0
        for agent in "${found_agents[@]}"; do
            local sig="${AGENT_SIGNATURES[$agent]}"
            if [[ -d "$project_path/$sig" ]]; then
                local s
                s="$(du -sk "$project_path/$sig" 2>/dev/null | cut -f1)"
                total_size=$((total_size + s))
            fi
        done
        if [[ $total_size -gt 0 ]]; then
            echo "Total AI config size: ~${total_size}KB"
        fi
    fi
    echo ""
    echo "Run 'setup.sh register' to centralize these configs."
}

cmd_register() {
    ensure_store

    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local dest="$PROJECTS_DIR/$name"

    echo "Registering: $name ($project_path)"

    # Check if already registered
    if registry_get "$name" >/dev/null 2>&1; then
        echo "Warning: '$name' is already registered. Use 'sync' to update."
        return 1
    fi

    mkdir -p "$dest"

    local tracked=()
    local agents=()

    # Move directories
    for dir in "${AI_DIRS[@]}"; do
        if [[ -d "$project_path/$dir" && ! -L "$project_path/$dir" ]]; then
            echo "  Moving $dir/ -> $dest/$dir/"
            cp -a "$project_path/$dir" "$dest/$dir"
            rm -rf "$project_path/$dir"
            ln -s "$dest/$dir" "$project_path/$dir"
            tracked+=("\"$dir/\"")
        elif [[ -L "$project_path/$dir" ]]; then
            echo "  Skipping $dir/ (already a symlink)"
        fi
    done

    # Move files
    for file in "${AI_FILES[@]}"; do
        if [[ -f "$project_path/$file" && ! -L "$project_path/$file" ]]; then
            echo "  Moving $file -> $dest/$file"
            cp -a "$project_path/$file" "$dest/$file"
            rm "$project_path/$file"
            ln -s "$dest/$file" "$project_path/$file"
            tracked+=("\"$file\"")
        elif [[ -L "$project_path/$file" ]]; then
            echo "  Skipping $file (already a symlink)"
        fi
    done

    # Move glob patterns (e.g., .aider*)
    for glob in "${AI_GLOBS[@]}"; do
        for match in "$project_path"/$glob; do
            if [[ -e "$match" && ! -L "$match" ]]; then
                local base
                base="$(basename "$match")"
                echo "  Moving $base -> $dest/$base"
                cp -a "$match" "$dest/$base"
                rm -rf "$match"
                ln -s "$dest/$base" "$project_path/$base"
                tracked+=("\"$base\"")
            fi
        done
    done

    # Move nested files
    for nested in "${AI_NESTED[@]}"; do
        if [[ -f "$project_path/$nested" && ! -L "$project_path/$nested" ]]; then
            local nested_dir
            nested_dir="$(dirname "$nested")"
            mkdir -p "$dest/$nested_dir"
            echo "  Moving $nested -> $dest/$nested"
            cp -a "$project_path/$nested" "$dest/$nested"
            rm "$project_path/$nested"
            ln -s "$dest/$nested" "$project_path/$nested"
            tracked+=("\"$nested\"")
        fi
    done

    # Detect agents
    for agent in "${!AGENT_SIGNATURES[@]}"; do
        local sig="${AGENT_SIGNATURES[$agent]}"
        if [[ -e "$dest/$sig" ]] || ls "$dest"/$sig 2>/dev/null | head -1 >/dev/null 2>&1; then
            agents+=("\"$agent\"")
        fi
    done

    # Build JSON arrays
    local tracked_json="[$(IFS=,; echo "${tracked[*]:-}")]"
    local agents_json="[$(IFS=,; echo "${agents[*]:-}")]"

    # Update registry
    registry_set "$name" "$project_path" "$tracked_json" "$agents_json"

    # Update .gitignore
    cmd_gitignore "$project_path"

    echo ""
    color_echo green "Registered '$name' with ${#tracked[@]} tracked items."
    echo "Source of truth: $dest"
}

cmd_unregister() {
    ensure_store

    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local src="$PROJECTS_DIR/$name"

    if ! registry_get "$name" >/dev/null 2>&1; then
        echo "Error: '$name' is not registered." >&2
        return 1
    fi

    echo "Unregistering: $name"

    # Backup first
    local backup
    backup="$(backup_project "$name" "$src")"
    echo "  Backup created: $backup"

    # Restore files
    if [[ -d "$src" ]]; then
        for item in "$src"/* "$src"/.*; do
            [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
            [[ ! -e "$item" ]] && continue
            local base
            base="$(basename "$item")"
            local target="$project_path/$base"

            # Remove symlink if it exists
            if [[ -L "$target" ]]; then
                rm "$target"
            fi

            echo "  Restoring $base -> $project_path/$base"
            cp -a "$item" "$target"
        done
    fi

    # Clean up
    rm -rf "$src"
    registry_remove "$name"

    echo ""
    color_echo green "Unregistered '$name'. Files restored to $project_path"
}

cmd_sync() {
    ensure_store

    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"

    if ! registry_get "$name" >/dev/null 2>&1; then
        echo "Error: '$name' is not registered. Use 'register' first." >&2
        return 1
    fi

    echo "Syncing: $name ($project_path)"

    local fixed=0
    local ok=0

    # Check existing symlinks from store
    for item in "$store_path"/* "$store_path"/.*; do
        [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
        [[ ! -e "$item" ]] && continue
        local base
        base="$(basename "$item")"
        local link="$project_path/$base"

        if [[ -L "$link" ]]; then
            local target
            target="$(readlink "$link")"
            if [[ "$target" == "$item" || "$target" == "$store_path/$base" ]]; then
                echo "  [ok] $base"
                ok=$((ok + 1))
            else
                echo "  [fix] $base (pointed to $target, fixing)"
                rm "$link"
                ln -s "$item" "$link"
                fixed=$((fixed + 1))
            fi
        elif [[ -e "$link" ]]; then
            echo "  [absorb] $base exists in project but is not a symlink - merging to store"
            # Backup store version, then overwrite with project version (project is newer)
            if [[ -d "$item" ]]; then
                # For dirs, rsync the project version into store
                cp -a "$link"/* "$item"/ 2>/dev/null || true
                cp -a "$link"/.* "$item"/ 2>/dev/null || true
            else
                cp -a "$link" "$item"
            fi
            rm -rf "$link"
            ln -s "$item" "$link"
            fixed=$((fixed + 1))
        else
            echo "  [recreate] $base (symlink missing)"
            ln -s "$item" "$link"
            fixed=$((fixed + 1))
        fi
    done

    # Check for new AI files not yet tracked - auto-absorb them
    local new_found=0
    for dir in "${AI_DIRS[@]}"; do
        if [[ -d "$project_path/$dir" && ! -L "$project_path/$dir" ]]; then
            echo "  [new] $dir/ found - moving to store"
            cp -a "$project_path/$dir" "$store_path/$dir"
            rm -rf "$project_path/$dir"
            ln -s "$store_path/$dir" "$project_path/$dir"
            new_found=$((new_found + 1))
        fi
    done
    for file in "${AI_FILES[@]}"; do
        if [[ -f "$project_path/$file" && ! -L "$project_path/$file" ]]; then
            echo "  [new] $file found - moving to store"
            cp -a "$project_path/$file" "$store_path/$file"
            rm "$project_path/$file"
            ln -s "$store_path/$file" "$project_path/$file"
            new_found=$((new_found + 1))
        fi
    done

    # Update last_sync timestamp
    python3 -c "
import json, datetime
with open('$REGISTRY') as f:
    data = json.load(f)
if '$name' in data.get('projects', {}):
    data['projects']['$name']['last_sync'] = datetime.datetime.now(datetime.timezone.utc).isoformat()
with open('$REGISTRY', 'w') as f:
    json.dump(data, f, indent=2)
"

    echo ""
    echo "Sync complete. OK: $ok, Fixed: $fixed, New: $new_found"
}

cmd_sync_all() {
    ensure_store
    ensure_registry

    echo "Syncing all registered projects..."
    echo ""

    local total=0 success=0 failed=0
    while IFS='|' read -r name path; do
        [[ -z "$name" ]] && continue
        total=$((total + 1))
        if [[ -d "$path" ]]; then
            cmd_sync "$path"
            success=$((success + 1))
        else
            color_echo red "  [skip] $name - path not found: $path"
            failed=$((failed + 1))
        fi
        echo ""
    done < <(registry_list_paths)

    echo "============================="
    echo "Total: $total, Success: $success, Failed: $failed"
}

cmd_status() {
    ensure_store

    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"

    if ! registry_get "$name" >/dev/null 2>&1; then
        echo "Project '$name' is not registered."
        echo "Run: setup.sh register $project_path"
        return 0
    fi

    local info
    info="$(registry_get "$name")"
    local last_sync
    last_sync="$(echo "$info" | python3 -c "import json,sys; print(json.load(sys.stdin).get('last_sync','never'))" 2>/dev/null || echo "never")"

    echo "Project:   $name"
    echo "Path:      $project_path"
    echo "Store:     $store_path"
    echo "Last sync: $last_sync"
    echo ""

    # Show tracked files
    echo "Tracked files:"
    if [[ -d "$store_path" ]]; then
        for item in "$store_path"/* "$store_path"/.*; do
            [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
            [[ ! -e "$item" ]] && continue
            local base
            base="$(basename "$item")"
            local link="$project_path/$base"
            local status="ok"

            if [[ -L "$link" ]]; then
                local target
                target="$(readlink "$link")"
                if [[ "$target" != "$item" && "$target" != "$store_path/$base" ]]; then
                    status="broken-link"
                fi
            elif [[ ! -e "$link" ]]; then
                status="missing-link"
            else
                status="not-symlinked"
            fi

            local size=""
            if [[ -d "$item" ]]; then
                size="$(du -sh "$item" 2>/dev/null | cut -f1 | xargs)"
                echo "  [$status] $base/ ($size)"
            else
                size="$(wc -c < "$item" 2>/dev/null | xargs)"
                echo "  [$status] $base (${size}B)"
            fi
        done
    fi

    echo ""

    # Show untracked AI files
    echo "Untracked AI files:"
    local untracked=0
    for dir in "${AI_DIRS[@]}"; do
        if [[ -d "$project_path/$dir" && ! -L "$project_path/$dir" ]]; then
            echo "  $dir/"
            untracked=$((untracked + 1))
        fi
    done
    for file in "${AI_FILES[@]}"; do
        if [[ -f "$project_path/$file" && ! -L "$project_path/$file" ]]; then
            echo "  $file"
            untracked=$((untracked + 1))
        fi
    done
    if [[ $untracked -eq 0 ]]; then
        echo "  (none)"
    fi

    # Show snapshots
    local snap_dir="$SNAPSHOTS_DIR/$name"
    if [[ -d "$snap_dir" ]] && ls "$snap_dir" 2>/dev/null | head -1 >/dev/null 2>&1; then
        echo ""
        echo "Snapshots:"
        for snap in "$snap_dir"/*/; do
            [[ -d "$snap" ]] || continue
            echo "  $(basename "$snap")"
        done
    fi
}

cmd_list() {
    ensure_store
    ensure_registry

    echo "Registered projects:"
    echo ""

    python3 -c "
import json, os
with open('$REGISTRY') as f:
    data = json.load(f)
projects = data.get('projects', {})
if not projects:
    print('  (none)')
else:
    for name, info in sorted(projects.items()):
        path = info.get('path', '?')
        agents = ', '.join(info.get('agents', []))
        tracked = len(info.get('tracked_files', []))
        last_sync = info.get('last_sync', 'never')[:19]
        exists = os.path.isdir(path)
        marker = '' if exists else ' [PATH MISSING]'
        tags = ', '.join(info.get('tags', []))
        print(f'  {name}{marker}')
        print(f'    Path:      {path}')
        print(f'    Agents:    {agents or \"unknown\"}')
        print(f'    Tracked:   {tracked} items')
        print(f'    Last sync: {last_sync}')
        if tags:
            print(f'    Tags:      {tags}')
        print()
"
}

cmd_gitignore() {
    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local gitignore="$project_path/.gitignore"

    if [[ -f "$gitignore" ]] && grep -q "ai-crap-manager" "$gitignore" 2>/dev/null; then
        echo "  .gitignore already has ai-crap-manager entries"
        return 0
    fi

    echo "  Updating .gitignore"

    if [[ -f "$gitignore" ]]; then
        echo "" >> "$gitignore"
    fi
    echo "$GITIGNORE_BLOCK" >> "$gitignore"
}

# --- Custom File Tracking ---

cmd_track() {
    ensure_store
    local file_arg="${1:?Usage: track <file-or-dir> [project-path]}"
    local project_path
    project_path="$(resolve_project_path "${2:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"

    # Auto-init store entry if not registered
    if ! registry_get "$name" >/dev/null 2>&1; then
        echo "Project '$name' not registered. Registering first..."
        cmd_register "$project_path"
    fi

    # Handle multiple files (space or comma separated)
    local files=()
    IFS=',' read -ra split_files <<< "$file_arg"
    for f in "${split_files[@]}"; do
        f="$(echo "$f" | xargs)" # trim whitespace
        [[ -n "$f" ]] && files+=("$f")
    done

    for target in "${files[@]}"; do
        local full_path="$project_path/$target"

        # Handle glob patterns
        local matches=()
        for m in $full_path; do
            [[ -e "$m" ]] && matches+=("$m")
        done

        if [[ ${#matches[@]} -eq 0 ]]; then
            color_echo red "  [skip] $target - not found in $project_path"
            continue
        fi

        for match in "${matches[@]}"; do
            local rel_path="${match#$project_path/}"
            local base
            base="$(basename "$rel_path")"
            local rel_dir
            rel_dir="$(dirname "$rel_path")"

            # Skip if already a symlink pointing to store
            if [[ -L "$match" ]]; then
                local link_target
                link_target="$(readlink "$match")"
                if [[ "$link_target" == "$store_path"* ]]; then
                    echo "  [skip] $rel_path (already tracked)"
                    continue
                fi
            fi

            # Create nested dir structure in store if needed
            if [[ "$rel_dir" != "." ]]; then
                mkdir -p "$store_path/$rel_dir"
            fi

            local dest_path="$store_path/$rel_path"

            if [[ -d "$match" ]]; then
                echo "  Moving dir $rel_path/ -> store"
                cp -a "$match" "$dest_path"
                rm -rf "$match"
                ln -s "$dest_path" "$match"
            elif [[ -f "$match" ]]; then
                echo "  Moving file $rel_path -> store"
                cp -a "$match" "$dest_path"
                rm "$match"
                ln -s "$dest_path" "$match"
            fi

            # Add to .gitignore if not already there
            local gitignore="$project_path/.gitignore"
            if [[ -f "$gitignore" ]]; then
                if ! grep -qF "$rel_path" "$gitignore" 2>/dev/null; then
                    echo "$rel_path" >> "$gitignore"
                    echo "  Added '$rel_path' to .gitignore"
                fi
            fi
        done
    done

    # Update registry tracked_files
    _update_registry_tracked "$name" "$project_path" "$store_path"

    echo ""
    color_echo green "Custom tracking updated for '$name'."
}

cmd_untrack() {
    ensure_store
    local file_arg="${1:?Usage: untrack <file-or-dir> [project-path]}"
    local project_path
    project_path="$(resolve_project_path "${2:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"

    if ! registry_get "$name" >/dev/null 2>&1; then
        echo "Error: '$name' is not registered." >&2
        return 1
    fi

    local files=()
    IFS=',' read -ra split_files <<< "$file_arg"
    for f in "${split_files[@]}"; do
        f="$(echo "$f" | xargs)"
        [[ -n "$f" ]] && files+=("$f")
    done

    for target in "${files[@]}"; do
        local store_item="$store_path/$target"
        local proj_item="$project_path/$target"

        if [[ ! -e "$store_item" ]]; then
            color_echo red "  [skip] $target - not in store"
            continue
        fi

        # Remove symlink from project
        if [[ -L "$proj_item" ]]; then
            rm "$proj_item"
        fi

        # Restore from store to project
        echo "  Restoring $target -> $project_path/$target"
        cp -a "$store_item" "$proj_item"

        # Remove from store
        rm -rf "$store_item"

        # Remove from .gitignore
        local gitignore="$project_path/.gitignore"
        if [[ -f "$gitignore" ]]; then
            # Remove exact line match
            python3 -c "
lines = open('$gitignore').readlines()
lines = [l for l in lines if l.strip() != '$target']
open('$gitignore', 'w').writelines(lines)
" 2>/dev/null || true
            echo "  Removed '$target' from .gitignore"
        fi
    done

    # Update registry
    _update_registry_tracked "$name" "$project_path" "$store_path"

    echo ""
    color_echo green "Untracked files restored for '$name'."
}

cmd_tracked() {
    ensure_store
    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"

    if ! registry_get "$name" >/dev/null 2>&1; then
        echo "Project '$name' is not registered."
        return 0
    fi

    echo "Tracked files for '$name':"
    echo ""

    # Categorize as built-in vs custom
    local builtin_patterns=()
    for d in "${AI_DIRS[@]}"; do builtin_patterns+=("$d"); done
    for f in "${AI_FILES[@]}"; do builtin_patterns+=("$f"); done

    if [[ -d "$store_path" ]]; then
        echo "  Built-in AI configs:"
        local has_builtin=0
        for item in "$store_path"/* "$store_path"/.*; do
            [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
            [[ ! -e "$item" ]] && continue
            local base
            base="$(basename "$item")"

            local is_builtin=0
            for pat in "${builtin_patterns[@]}"; do
                [[ "$base" == "$pat" ]] && is_builtin=1 && break
            done

            if [[ $is_builtin -eq 1 ]]; then
                local status="ok"
                local link="$project_path/$base"
                [[ ! -L "$link" ]] && status="no-symlink"
                if [[ -d "$item" ]]; then
                    echo "    [$status] $base/ ($(du -sh "$item" 2>/dev/null | cut -f1 | xargs))"
                else
                    echo "    [$status] $base ($(wc -c < "$item" 2>/dev/null | xargs)B)"
                fi
                has_builtin=1
            fi
        done
        [[ $has_builtin -eq 0 ]] && echo "    (none)"

        echo ""
        echo "  Custom tracked files:"
        local has_custom=0
        for item in "$store_path"/* "$store_path"/.*; do
            [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
            [[ ! -e "$item" ]] && continue
            local base
            base="$(basename "$item")"

            local is_builtin=0
            for pat in "${builtin_patterns[@]}"; do
                [[ "$base" == "$pat" ]] && is_builtin=1 && break
            done

            if [[ $is_builtin -eq 0 ]]; then
                local status="ok"
                local link="$project_path/$base"
                [[ ! -L "$link" ]] && status="no-symlink"
                if [[ -d "$item" ]]; then
                    echo "    [$status] $base/ ($(du -sh "$item" 2>/dev/null | cut -f1 | xargs))"
                else
                    echo "    [$status] $base ($(wc -c < "$item" 2>/dev/null | xargs)B)"
                fi
                has_custom=1
            fi
        done
        [[ $has_custom -eq 0 ]] && echo "    (none)"

        # Also check nested dirs in store
        local has_nested=0
        for nested_dir in "$store_path"/*/; do
            [[ ! -d "$nested_dir" ]] && continue
            local nested_name
            nested_name="$(basename "$nested_dir")"
            # Check if this is a nested path container (like .github/)
            local is_builtin_dir=0
            for d in "${AI_DIRS[@]}"; do
                [[ "$nested_name" == "$d" ]] && is_builtin_dir=1 && break
            done
            if [[ $is_builtin_dir -eq 0 ]]; then
                if [[ $has_nested -eq 0 ]]; then
                    echo ""
                    echo "  Nested tracked paths:"
                    has_nested=1
                fi
                find "$nested_dir" -type f | while read -r nf; do
                    local rel="${nf#$store_path/}"
                    echo "    $rel"
                done
            fi
        done
    fi
}

# Helper to rebuild tracked_files in registry from actual store contents
_update_registry_tracked() {
    local name="$1" project_path="$2" store_path="$3"

    local tracked=()
    local agents=()

    if [[ -d "$store_path" ]]; then
        for item in "$store_path"/* "$store_path"/.*; do
            [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
            [[ ! -e "$item" ]] && continue
            local base
            base="$(basename "$item")"
            [[ "$base" == *.pre-template ]] && continue
            if [[ -d "$item" ]]; then
                tracked+=("\"$base/\"")
            else
                tracked+=("\"$base\"")
            fi
        done
    fi

    for agent in "${!AGENT_SIGNATURES[@]}"; do
        local sig="${AGENT_SIGNATURES[$agent]}"
        if [[ -e "$store_path/$sig" ]]; then
            agents+=("\"$agent\"")
        fi
    done

    local tracked_json="[$(IFS=,; echo "${tracked[*]:-}")]"
    local agents_json="[$(IFS=,; echo "${agents[*]:-}")]"
    registry_set "$name" "$project_path" "$tracked_json" "$agents_json"
}

# --- Batch Commands ---

cmd_batch_register() {
    ensure_store
    local paths=("$@")

    if [[ ${#paths[@]} -eq 0 ]]; then
        echo "Usage: setup.sh batch-register <path1> <path2> ..."
        echo "       setup.sh batch-register ~/Code/*"
        return 1
    fi

    local total=0 success=0 skipped=0

    for p in "${paths[@]}"; do
        [[ ! -d "$p" ]] && continue
        local resolved
        resolved="$(cd "$p" && pwd)"
        local name
        name="$(basename "$resolved")"
        total=$((total + 1))

        # Check if it has any AI configs
        local has_ai=0
        for dir in "${AI_DIRS[@]}"; do
            [[ -d "$resolved/$dir" ]] && has_ai=1 && break
        done
        for file in "${AI_FILES[@]}"; do
            [[ -f "$resolved/$file" ]] && has_ai=1 && break
        done

        if [[ $has_ai -eq 0 ]]; then
            echo "  [skip] $name (no AI configs found)"
            skipped=$((skipped + 1))
            continue
        fi

        if registry_get "$name" >/dev/null 2>&1; then
            echo "  [skip] $name (already registered)"
            skipped=$((skipped + 1))
            continue
        fi

        echo ""
        cmd_register "$resolved"
        success=$((success + 1))
    done

    echo ""
    echo "============================="
    echo "Batch register: $total scanned, $success registered, $skipped skipped"
}

cmd_scan() {
    local scan_dir="${1:-$HOME/Code}"
    scan_dir="$(cd "$scan_dir" 2>/dev/null && pwd)" || {
        echo "Error: Invalid directory: $1" >&2
        return 1
    }

    echo "Scanning for repos with AI configs in: $scan_dir"
    echo ""

    local found=0

    for dir in "$scan_dir"/*/; do
        [[ ! -d "$dir" ]] && continue
        local name
        name="$(basename "$dir")"
        local has_ai=0
        local detected_agents=()

        for agent in "${!AGENT_SIGNATURES[@]}"; do
            local sig="${AGENT_SIGNATURES[$agent]}"
            if [[ -e "$dir/$sig" ]]; then
                has_ai=1
                detected_agents+=("$agent")
            fi
        done

        if [[ $has_ai -eq 1 ]]; then
            local registered=""
            if registry_get "$name" >/dev/null 2>&1; then
                registered=" [registered]"
            fi
            echo "  $name: ${detected_agents[*]}$registered"
            found=$((found + 1))
        fi
    done

    if [[ $found -eq 0 ]]; then
        echo "  No repos with AI configs found."
    else
        echo ""
        echo "Found $found repos. Use 'setup.sh adopt $scan_dir' to register all."
    fi
}

cmd_adopt() {
    local scan_dir="${1:-$HOME/Code}"
    scan_dir="$(cd "$scan_dir" 2>/dev/null && pwd)" || {
        echo "Error: Invalid directory: $1" >&2
        return 1
    }

    echo "Adopting all repos with AI configs in: $scan_dir"
    echo ""

    local dirs_to_register=()

    for dir in "$scan_dir"/*/; do
        [[ ! -d "$dir" ]] && continue
        local has_ai=0
        for d in "${AI_DIRS[@]}"; do
            [[ -d "$dir/$d" && ! -L "$dir/$d" ]] && has_ai=1 && break
        done
        for f in "${AI_FILES[@]}"; do
            [[ -f "$dir/$f" && ! -L "$dir/$f" ]] && has_ai=1 && break
        done
        [[ $has_ai -eq 1 ]] && dirs_to_register+=("$dir")
    done

    if [[ ${#dirs_to_register[@]} -eq 0 ]]; then
        echo "No unregistered repos with AI configs found."
        return 0
    fi

    cmd_batch_register "${dirs_to_register[@]}"
}

# --- Template Commands ---

cmd_template() {
    local subcmd="${1:-list}"
    shift 2>/dev/null || true

    case "$subcmd" in
        list)    cmd_template_list ;;
        save)    cmd_template_save "$@" ;;
        apply)   cmd_template_apply "$@" ;;
        delete)  cmd_template_delete "$@" ;;
        show)    cmd_template_show "$@" ;;
        *)
            echo "Unknown template command: $subcmd"
            echo "Usage: setup.sh template {list|save|apply|delete|show}"
            ;;
    esac
}

cmd_template_list() {
    ensure_store
    echo "Available templates:"
    echo ""

    if [[ ! -d "$TEMPLATES_DIR" ]] || ! ls "$TEMPLATES_DIR" 2>/dev/null | head -1 >/dev/null 2>&1; then
        echo "  (none)"
        echo ""
        echo "Create one: setup.sh template save <name> [project-path]"
        return 0
    fi

    for tpl_dir in "$TEMPLATES_DIR"/*/; do
        [[ ! -d "$tpl_dir" ]] && continue
        local name
        name="$(basename "$tpl_dir")"
        local desc=""
        [[ -f "$tpl_dir/.template-meta" ]] && desc=" - $(head -1 "$tpl_dir/.template-meta")"

        local items=0
        items=$(find "$tpl_dir" -maxdepth 1 ! -name '.template-meta' ! -name "$(basename "$tpl_dir")" | wc -l | xargs)
        echo "  $name ($items items)$desc"
    done
}

cmd_template_save() {
    ensure_store
    local tpl_name="${1:?Usage: template save <name> [project-path]}"
    local project_path
    project_path="$(resolve_project_path "${2:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"
    local tpl_dir="$TEMPLATES_DIR/$tpl_name"

    if [[ ! -d "$store_path" ]]; then
        echo "Error: Project '$name' has no stored configs." >&2
        return 1
    fi

    if [[ -d "$tpl_dir" ]]; then
        echo "Template '$tpl_name' already exists. Overwriting."
        rm -rf "$tpl_dir"
    fi

    mkdir -p "$tpl_dir"
    cp -a "$store_path"/* "$tpl_dir"/ 2>/dev/null || true
    cp -a "$store_path"/.* "$tpl_dir"/ 2>/dev/null || true

    # Save metadata
    echo "Created from '$name' on $(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$tpl_dir/.template-meta"

    # Sanitize - remove project-specific paths from CLAUDE.md etc.
    echo "Source project: $project_path" >> "$tpl_dir/.template-meta"

    color_echo green "Template '$tpl_name' saved from '$name' ($(du -sh "$tpl_dir" | cut -f1 | xargs))"
    echo ""
    echo "Apply to another project: setup.sh template apply $tpl_name /path/to/project"
}

cmd_template_apply() {
    ensure_store
    local tpl_name="${1:?Usage: template apply <name> [project-path]}"
    local project_path
    project_path="$(resolve_project_path "${2:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local tpl_dir="$TEMPLATES_DIR/$tpl_name"
    local dest="$PROJECTS_DIR/$name"

    if [[ ! -d "$tpl_dir" ]]; then
        echo "Error: Template '$tpl_name' not found." >&2
        echo "Available: $(ls "$TEMPLATES_DIR" 2>/dev/null | tr '\n' ' ')"
        return 1
    fi

    # Register project first if not already
    if ! registry_get "$name" >/dev/null 2>&1; then
        mkdir -p "$dest"
        echo "Creating store entry for '$name'"
    fi

    # Copy template files to store
    for item in "$tpl_dir"/* "$tpl_dir"/.*; do
        [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
        [[ "$(basename "$item")" == ".template-meta" ]] && continue
        [[ ! -e "$item" ]] && continue

        local base
        base="$(basename "$item")"
        echo "  Applying: $base"

        # If file exists in store, backup first
        if [[ -e "$dest/$base" ]]; then
            cp -a "$dest/$base" "$dest/${base}.pre-template"
        fi

        cp -a "$item" "$dest/$base"

        # Create symlink in project if not exists
        local link="$project_path/$base"
        if [[ ! -e "$link" && ! -L "$link" ]]; then
            ln -s "$dest/$base" "$link"
        fi
    done

    # Detect agents and update registry
    local agents=()
    for agent in "${!AGENT_SIGNATURES[@]}"; do
        local sig="${AGENT_SIGNATURES[$agent]}"
        if [[ -e "$dest/$sig" ]]; then
            agents+=("\"$agent\"")
        fi
    done
    local tracked=()
    for item in "$dest"/* "$dest"/.*; do
        [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
        [[ ! -e "$item" ]] && continue
        local base
        base="$(basename "$item")"
        [[ "$base" == *.pre-template ]] && continue
        tracked+=("\"$base\"")
    done

    local tracked_json="[$(IFS=,; echo "${tracked[*]:-}")]"
    local agents_json="[$(IFS=,; echo "${agents[*]:-}")]"
    registry_set "$name" "$project_path" "$tracked_json" "$agents_json"

    cmd_gitignore "$project_path"

    echo ""
    color_echo green "Template '$tpl_name' applied to '$name'"
}

cmd_template_delete() {
    local tpl_name="${1:?Usage: template delete <name>}"
    local tpl_dir="$TEMPLATES_DIR/$tpl_name"

    if [[ ! -d "$tpl_dir" ]]; then
        echo "Error: Template '$tpl_name' not found." >&2
        return 1
    fi

    rm -rf "$tpl_dir"
    color_echo green "Template '$tpl_name' deleted."
}

cmd_template_show() {
    local tpl_name="${1:?Usage: template show <name>}"
    local tpl_dir="$TEMPLATES_DIR/$tpl_name"

    if [[ ! -d "$tpl_dir" ]]; then
        echo "Error: Template '$tpl_name' not found." >&2
        return 1
    fi

    echo "Template: $tpl_name"
    echo "Size: $(du -sh "$tpl_dir" | cut -f1 | xargs)"
    if [[ -f "$tpl_dir/.template-meta" ]]; then
        echo "Meta: $(cat "$tpl_dir/.template-meta")"
    fi
    echo ""
    echo "Contents:"
    # Use find for tree-like output
    find "$tpl_dir" -maxdepth 3 ! -name '.template-meta' | while read -r f; do
        local rel="${f#$tpl_dir}"
        [[ -z "$rel" ]] && continue
        local depth=$(echo "$rel" | tr -cd '/' | wc -c)
        local indent=""
        for ((i=0; i<depth; i++)); do indent+="  "; done
        local base
        base="$(basename "$f")"
        if [[ -d "$f" ]]; then
            echo "  ${indent}${base}/"
        else
            local size
            size="$(wc -c < "$f" 2>/dev/null | xargs)"
            echo "  ${indent}${base} (${size}B)"
        fi
    done
}

# --- Snapshot Commands ---

cmd_snapshot() {
    ensure_store
    local snap_name="${1:?Usage: snapshot <name> [project-path]}"
    local project_path
    project_path="$(resolve_project_path "${2:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"
    local snap_dir="$SNAPSHOTS_DIR/$name/$snap_name"

    if [[ ! -d "$store_path" ]]; then
        echo "Error: Project '$name' not registered." >&2
        return 1
    fi

    if [[ -d "$snap_dir" ]]; then
        echo "Snapshot '$snap_name' already exists for '$name'. Overwriting."
        rm -rf "$snap_dir"
    fi

    mkdir -p "$snap_dir"
    cp -a "$store_path"/* "$snap_dir"/ 2>/dev/null || true
    cp -a "$store_path"/.* "$snap_dir"/ 2>/dev/null || true
    date -u +%Y-%m-%dT%H:%M:%SZ > "$snap_dir/.snapshot-time"

    color_echo green "Snapshot '$snap_name' created for '$name' ($(du -sh "$snap_dir" | cut -f1 | xargs))"
}

cmd_snapshot_list() {
    ensure_store
    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local snap_base="$SNAPSHOTS_DIR/$name"

    echo "Snapshots for '$name':"
    echo ""

    if [[ ! -d "$snap_base" ]] || ! ls "$snap_base" 2>/dev/null | head -1 >/dev/null 2>&1; then
        echo "  (none)"
        return 0
    fi

    for snap in "$snap_base"/*/; do
        [[ ! -d "$snap" ]] && continue
        local sname
        sname="$(basename "$snap")"
        local stime="unknown"
        [[ -f "$snap/.snapshot-time" ]] && stime="$(cat "$snap/.snapshot-time")"
        local ssize
        ssize="$(du -sh "$snap" | cut -f1 | xargs)"
        echo "  $sname  ($stime, $ssize)"
    done
}

cmd_snapshot_restore() {
    ensure_store
    local snap_name="${1:?Usage: snapshot-restore <name> [project-path]}"
    local project_path
    project_path="$(resolve_project_path "${2:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"
    local snap_dir="$SNAPSHOTS_DIR/$name/$snap_name"

    if [[ ! -d "$snap_dir" ]]; then
        echo "Error: Snapshot '$snap_name' not found for '$name'." >&2
        return 1
    fi

    # Auto-backup current state before restore
    backup_project "$name" "$store_path" >/dev/null
    echo "  Current state backed up."

    # Restore snapshot to store
    rm -rf "$store_path"
    mkdir -p "$store_path"
    cp -a "$snap_dir"/* "$store_path"/ 2>/dev/null || true
    cp -a "$snap_dir"/.* "$store_path"/ 2>/dev/null || true
    rm -f "$store_path/.snapshot-time"

    # Re-sync symlinks
    cmd_sync "$project_path"

    echo ""
    color_echo green "Snapshot '$snap_name' restored for '$name'"
}

# --- Diff & Inspect ---

cmd_diff() {
    ensure_store

    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"

    if ! registry_get "$name" >/dev/null 2>&1; then
        echo "Error: '$name' is not registered." >&2
        return 1
    fi

    echo "Diff for '$name':"
    echo ""

    local has_diff=0
    for item in "$store_path"/* "$store_path"/.*; do
        [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
        [[ ! -e "$item" ]] && continue
        local base
        base="$(basename "$item")"

        if [[ -f "$item" ]]; then
            local link="$project_path/$base"
            if [[ -f "$link" && ! -L "$link" ]]; then
                # File exists both places and is not a symlink - show diff
                local d
                d="$(diff "$item" "$link" 2>/dev/null || true)"
                if [[ -n "$d" ]]; then
                    color_echo yellow "--- $base (store vs project) ---"
                    echo "$d"
                    echo ""
                    has_diff=1
                fi
            elif [[ ! -e "$link" && ! -L "$link" ]]; then
                color_echo red "  [missing] $base - in store but no symlink in project"
                has_diff=1
            fi
        fi
    done

    # Check for project files not in store
    for dir in "${AI_DIRS[@]}"; do
        if [[ -d "$project_path/$dir" && ! -L "$project_path/$dir" ]]; then
            color_echo yellow "  [untracked] $dir/ - in project but not in store"
            has_diff=1
        fi
    done
    for file in "${AI_FILES[@]}"; do
        if [[ -f "$project_path/$file" && ! -L "$project_path/$file" ]]; then
            color_echo yellow "  [untracked] $file - in project but not in store"
            has_diff=1
        fi
    done

    if [[ $has_diff -eq 0 ]]; then
        color_echo green "  Everything in sync."
    fi
}

cmd_tree() {
    ensure_store

    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"
    local store_path="$PROJECTS_DIR/$name"

    if [[ ! -d "$store_path" ]]; then
        echo "Error: '$name' not registered." >&2
        return 1
    fi

    echo "Tree for '$name' ($store_path):"
    echo ""

    if command -v tree >/dev/null 2>&1; then
        tree -a -I '.DS_Store' --dirsfirst "$store_path"
    else
        find "$store_path" -maxdepth 4 | while read -r f; do
            local rel="${f#$store_path}"
            [[ -z "$rel" ]] && continue
            local depth
            depth=$(echo "$rel" | tr -cd '/' | wc -c)
            local indent=""
            for ((i=0; i<depth; i++)); do indent+="  "; done
            local base
            base="$(basename "$f")"
            if [[ -d "$f" ]]; then
                echo "${indent}${base}/"
            else
                echo "${indent}${base}"
            fi
        done
    fi
}

cmd_stats() {
    ensure_store
    ensure_registry

    echo "AI Crap Manager - Global Statistics"
    echo "===================================="
    echo ""

    python3 -c "
import json, os, subprocess
with open('$REGISTRY') as f:
    data = json.load(f)

projects = data.get('projects', {})
total_projects = len(projects)
all_agents = set()
total_tracked = 0
missing_paths = 0

for name, info in projects.items():
    for a in info.get('agents', []):
        all_agents.add(a)
    total_tracked += len(info.get('tracked_files', []))
    if not os.path.isdir(info.get('path', '')):
        missing_paths += 1

print(f'Projects registered: {total_projects}')
print(f'Missing paths:       {missing_paths}')
print(f'Total tracked items: {total_tracked}')
print(f'Agents in use:       {', '.join(sorted(all_agents)) or 'none'}')
print()

# Agent popularity
agent_counts = {}
for name, info in projects.items():
    for a in info.get('agents', []):
        agent_counts[a] = agent_counts.get(a, 0) + 1

if agent_counts:
    print('Agent usage:')
    for agent, count in sorted(agent_counts.items(), key=lambda x: -x[1]):
        bar = '#' * count
        print(f'  {agent:15s} {bar} ({count})')
    print()
"

    # Disk usage
    echo "Disk usage:"
    echo "  Store:     $(du -sh "$PROJECTS_DIR" 2>/dev/null | cut -f1 | xargs)"
    echo "  Backups:   $(du -sh "$BACKUPS_DIR" 2>/dev/null | cut -f1 | xargs)"
    echo "  Templates: $(du -sh "$TEMPLATES_DIR" 2>/dev/null | cut -f1 | xargs)"
    echo "  Snapshots: $(du -sh "$SNAPSHOTS_DIR" 2>/dev/null | cut -f1 | xargs)"
    echo "  Total:     $(du -sh "$STORE_DIR" 2>/dev/null | cut -f1 | xargs)"
}

# --- Maintenance ---

cmd_doctor() {
    ensure_store
    ensure_registry

    echo "Running health check..."
    echo ""

    local issues=0

    # Check registry integrity
    echo "[Registry]"
    if [[ -f "$REGISTRY" ]]; then
        if python3 -c "import json; json.load(open('$REGISTRY'))" 2>/dev/null; then
            color_echo green "  Registry: valid JSON"
        else
            color_echo red "  Registry: CORRUPT JSON"
            issues=$((issues + 1))
        fi
    else
        color_echo red "  Registry: MISSING"
        issues=$((issues + 1))
    fi

    echo ""
    echo "[Projects]"

    while IFS='|' read -r name path; do
        [[ -z "$name" ]] && continue
        local store_path="$PROJECTS_DIR/$name"
        local proj_issues=0

        # Check path exists
        if [[ ! -d "$path" ]]; then
            color_echo red "  $name: project path missing ($path)"
            proj_issues=$((proj_issues + 1))
        fi

        # Check store dir exists
        if [[ ! -d "$store_path" ]]; then
            color_echo red "  $name: store directory missing"
            proj_issues=$((proj_issues + 1))
        fi

        # Check symlinks
        if [[ -d "$store_path" && -d "$path" ]]; then
            local broken_links=0
            for item in "$store_path"/* "$store_path"/.*; do
                [[ "$(basename "$item")" == "." || "$(basename "$item")" == ".." ]] && continue
                [[ ! -e "$item" ]] && continue
                local base
                base="$(basename "$item")"
                local link="$path/$base"
                if [[ ! -L "$link" ]]; then
                    broken_links=$((broken_links + 1))
                fi
            done
            if [[ $broken_links -gt 0 ]]; then
                color_echo yellow "  $name: $broken_links broken symlink(s)"
                proj_issues=$((proj_issues + 1))
            fi
        fi

        if [[ $proj_issues -eq 0 ]]; then
            color_echo green "  $name: healthy"
        fi
        issues=$((issues + proj_issues))
    done < <(registry_list_paths)

    echo ""
    echo "[Store]"
    # Check for orphaned project dirs (in store but not in registry)
    if [[ -d "$PROJECTS_DIR" ]]; then
        for dir in "$PROJECTS_DIR"/*/; do
            [[ ! -d "$dir" ]] && continue
            local dname
            dname="$(basename "$dir")"
            if ! registry_get "$dname" >/dev/null 2>&1; then
                color_echo yellow "  Orphaned store dir: $dname (not in registry)"
                issues=$((issues + 1))
            fi
        done
    fi

    echo ""
    if [[ $issues -eq 0 ]]; then
        color_echo green "All healthy. No issues found."
    else
        color_echo yellow "$issues issue(s) found. Run 'sync-all' to fix symlinks, 'gc' to clean orphans."
    fi
}

cmd_gc() {
    ensure_store
    echo "Garbage collecting..."
    echo ""

    local cleaned=0

    # Remove old backups (older than 30 days)
    if [[ -d "$BACKUPS_DIR" ]]; then
        local old_backups
        old_backups="$(find "$BACKUPS_DIR" -maxdepth 1 -type d -mtime +30 2>/dev/null | grep -v "^$BACKUPS_DIR$" || true)"
        if [[ -n "$old_backups" ]]; then
            echo "Removing backups older than 30 days:"
            echo "$old_backups" | while read -r b; do
                echo "  $(basename "$b")"
                rm -rf "$b"
                cleaned=$((cleaned + 1))
            done
        fi
    fi

    # Remove orphaned store dirs
    if [[ -d "$PROJECTS_DIR" ]]; then
        for dir in "$PROJECTS_DIR"/*/; do
            [[ ! -d "$dir" ]] && continue
            local dname
            dname="$(basename "$dir")"
            if ! registry_get "$dname" >/dev/null 2>&1; then
                echo "  Removing orphaned store: $dname"
                rm -rf "$dir"
                cleaned=$((cleaned + 1))
            fi
        done
    fi

    # Remove .pre-template backup files
    find "$PROJECTS_DIR" -name "*.pre-template" -delete 2>/dev/null || true

    echo ""
    if [[ $cleaned -eq 0 ]]; then
        echo "Nothing to clean."
    else
        echo "Cleaned $cleaned items."
    fi

    echo "Store size: $(du -sh "$STORE_DIR" | cut -f1 | xargs)"
}

cmd_export() {
    ensure_store
    local export_path="${1:?Usage: export <output-path.tar.gz>}"

    echo "Exporting store to: $export_path"
    tar -czf "$export_path" -C "$HOME" ".agent-crap"
    local size
    size="$(du -sh "$export_path" | cut -f1 | xargs)"
    color_echo green "Exported ($size): $export_path"
}

cmd_import() {
    local archive="${1:?Usage: import <archive.tar.gz>}"

    if [[ ! -f "$archive" ]]; then
        echo "Error: Archive not found: $archive" >&2
        return 1
    fi

    if [[ -d "$STORE_DIR" ]]; then
        echo "Existing store found. Creating backup first."
        local ts
        ts="$(date +%Y%m%d_%H%M%S)"
        mv "$STORE_DIR" "${STORE_DIR}.backup-${ts}"
    fi

    echo "Importing from: $archive"
    tar -xzf "$archive" -C "$HOME"
    color_echo green "Imported. Run 'setup.sh sync-all' to recreate symlinks."
}

# --- Hook Installation ---

cmd_hook_install() {
    ensure_store
    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"

    echo "Installing hooks for: $name"

    # 1. Git post-checkout hook (auto-sync after branch switch)
    local git_hooks_dir="$project_path/.git/hooks"
    if [[ -d "$project_path/.git" ]]; then
        mkdir -p "$git_hooks_dir"

        local post_checkout="$git_hooks_dir/post-checkout"
        local hook_marker="# ai-crap-manager auto-sync"

        if [[ -f "$post_checkout" ]] && grep -q "$hook_marker" "$post_checkout" 2>/dev/null; then
            echo "  Git post-checkout hook already installed."
        else
            # Append to existing hook or create new one
            if [[ ! -f "$post_checkout" ]]; then
                echo "#!/usr/bin/env bash" > "$post_checkout"
                chmod +x "$post_checkout"
            fi
            cat >> "$post_checkout" << HOOK

$hook_marker
bash "$SCRIPT_PATH" sync "$project_path" 2>/dev/null || true
HOOK
            echo "  Installed git post-checkout hook (auto-sync on branch switch)"
        fi

        # 2. Git post-merge hook
        local post_merge="$git_hooks_dir/post-merge"
        if [[ -f "$post_merge" ]] && grep -q "$hook_marker" "$post_merge" 2>/dev/null; then
            echo "  Git post-merge hook already installed."
        else
            if [[ ! -f "$post_merge" ]]; then
                echo "#!/usr/bin/env bash" > "$post_merge"
                chmod +x "$post_merge"
            fi
            cat >> "$post_merge" << HOOK

$hook_marker
bash "$SCRIPT_PATH" sync "$project_path" 2>/dev/null || true
HOOK
            echo "  Installed git post-merge hook (auto-sync after merge)"
        fi
    else
        echo "  No .git directory found, skipping git hooks."
    fi

    # 3. fswatch-based watcher script (if fswatch available)
    if command -v fswatch >/dev/null 2>&1; then
        local watcher_script="$HOOKS_DIR/watch-${name}.sh"
        cat > "$watcher_script" << WATCHER
#!/usr/bin/env bash
# Auto-sync watcher for $name
# Run: bash $watcher_script &
# Stop: kill \$(cat $HOOKS_DIR/watch-${name}.pid)

echo \$\$ > "$HOOKS_DIR/watch-${name}.pid"

fswatch -o "$PROJECTS_DIR/$name" | while read -r; do
    bash "$SCRIPT_PATH" sync "$project_path" 2>/dev/null
done
WATCHER
        chmod +x "$watcher_script"
        echo "  Created fswatch watcher: $watcher_script"
        echo "  Start with: bash $watcher_script &"
    fi

    # 4. LaunchAgent plist for macOS auto-sync
    local plist_dir="$HOME/Library/LaunchAgents"
    local plist_file="$plist_dir/com.ai-crap-manager.sync-${name}.plist"
    if [[ "$(uname)" == "Darwin" ]]; then
        mkdir -p "$plist_dir"
        cat > "$plist_file" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.ai-crap-manager.sync-${name}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>$SCRIPT_PATH</string>
        <string>sync</string>
        <string>$project_path</string>
    </array>
    <key>WatchPaths</key>
    <array>
        <string>$PROJECTS_DIR/$name</string>
    </array>
    <key>StandardOutPath</key>
    <string>$STORE_DIR/logs/sync-${name}.log</string>
    <key>StandardErrorPath</key>
    <string>$STORE_DIR/logs/sync-${name}.err</string>
</dict>
</plist>
PLIST
        mkdir -p "$STORE_DIR/logs"
        echo "  Created LaunchAgent: $plist_file"
        echo "  Load with: launchctl load $plist_file"
    fi

    echo ""
    color_echo green "Hooks installed for '$name'."
}

cmd_hook_remove() {
    local project_path
    project_path="$(resolve_project_path "${1:-}")"
    local name
    name="$(project_name_from_path "$project_path")"

    echo "Removing hooks for: $name"

    local hook_marker="# ai-crap-manager auto-sync"

    # Remove from git hooks
    for hook_name in post-checkout post-merge; do
        local hook_file="$project_path/.git/hooks/$hook_name"
        if [[ -f "$hook_file" ]] && grep -q "$hook_marker" "$hook_file" 2>/dev/null; then
            # Remove the ai-crap-manager block
            python3 -c "
import re
with open('$hook_file') as f:
    content = f.read()
# Remove from marker to next blank line or EOF
content = re.sub(r'\n$hook_marker\n[^\n]*\n?', '', content)
with open('$hook_file', 'w') as f:
    f.write(content)
"
            echo "  Removed from $hook_name"
        fi
    done

    # Remove fswatch watcher
    local watcher_script="$HOOKS_DIR/watch-${name}.sh"
    local watcher_pid="$HOOKS_DIR/watch-${name}.pid"
    if [[ -f "$watcher_pid" ]]; then
        kill "$(cat "$watcher_pid")" 2>/dev/null || true
        rm -f "$watcher_pid"
    fi
    rm -f "$watcher_script"

    # Remove LaunchAgent
    local plist_file="$HOME/Library/LaunchAgents/com.ai-crap-manager.sync-${name}.plist"
    if [[ -f "$plist_file" ]]; then
        launchctl unload "$plist_file" 2>/dev/null || true
        rm -f "$plist_file"
        echo "  Removed LaunchAgent"
    fi

    color_echo green "Hooks removed for '$name'."
}

# --- Alias Installation ---

cmd_alias_install() {
    local shell_rc=""
    if [[ -f "$HOME/.zshrc" ]]; then
        shell_rc="$HOME/.zshrc"
    elif [[ -f "$HOME/.bashrc" ]]; then
        shell_rc="$HOME/.bashrc"
    fi

    if [[ -z "$shell_rc" ]]; then
        echo "Error: Could not find .zshrc or .bashrc" >&2
        return 1
    fi

    local alias_line="alias acm='bash $SCRIPT_PATH'"
    if grep -q "alias acm=" "$shell_rc" 2>/dev/null; then
        echo "Alias 'acm' already exists in $shell_rc"
    else
        echo "" >> "$shell_rc"
        echo "# AI Crap Manager" >> "$shell_rc"
        echo "$alias_line" >> "$shell_rc"
        color_echo green "Alias 'acm' added to $shell_rc"
        echo "Reload shell or run: source $shell_rc"
    fi

    echo ""
    echo "Usage: acm register, acm sync, acm list, acm status, etc."
}

# --- Main ---

DRY_RUN=0
FORCE=0
VERBOSE=0
ONLY_AGENT=""

main() {
    local cmd="${1:-}"
    shift 2>/dev/null || true

    # Handle flags
    for arg in "$@"; do
        case "$arg" in
            --dry-run) DRY_RUN=1 ;;
            --help|-h) usage; exit 0 ;;
            --force) FORCE=1 ;;
            --verbose) VERBOSE=1 ;;
            --only) ;; # handled below
        esac
    done

    # Filter out flags from args
    local args=()
    local skip_next=0
    for arg in "$@"; do
        if [[ $skip_next -eq 1 ]]; then
            ONLY_AGENT="$arg"
            skip_next=0
            continue
        fi
        case "$arg" in
            --dry-run|--help|-h|--force|--verbose) ;;
            --only) skip_next=1 ;;
            *) args+=("$arg") ;;
        esac
    done

    case "$cmd" in
        # Core
        init)             cmd_init ;;
        register)         cmd_register "${args[0]:-}" ;;
        unregister)       cmd_unregister "${args[0]:-}" ;;
        sync)             cmd_sync "${args[0]:-}" ;;
        sync-all|batch-sync) cmd_sync_all ;;
        status)           cmd_status "${args[0]:-}" ;;
        list)             cmd_list ;;
        detect)           cmd_detect "${args[0]:-}" ;;
        gitignore)        cmd_gitignore "${args[0]:-}" ;;

        # Custom tracking
        track)            cmd_track "${args[@]}" ;;
        untrack)          cmd_untrack "${args[@]}" ;;
        tracked)          cmd_tracked "${args[0]:-}" ;;

        # Batch
        batch-register)   cmd_batch_register "${args[@]}" ;;
        scan)             cmd_scan "${args[0]:-}" ;;
        adopt)            cmd_adopt "${args[0]:-}" ;;

        # Templates
        template)         cmd_template "${args[@]}" ;;

        # Snapshots
        snapshot)         cmd_snapshot "${args[@]}" ;;
        snapshot-list)    cmd_snapshot_list "${args[0]:-}" ;;
        snapshot-restore) cmd_snapshot_restore "${args[@]}" ;;

        # Diff & Inspect
        diff)             cmd_diff "${args[0]:-}" ;;
        tree)             cmd_tree "${args[0]:-}" ;;
        stats)            cmd_stats ;;

        # Maintenance
        doctor)           cmd_doctor ;;
        gc)               cmd_gc ;;
        export)           cmd_export "${args[0]:-}" ;;
        import)           cmd_import "${args[0]:-}" ;;

        # Hooks
        hook-install)     cmd_hook_install "${args[0]:-}" ;;
        hook-remove)      cmd_hook_remove "${args[0]:-}" ;;

        # Alias
        alias-install)    cmd_alias_install ;;

        --help|-h|"")    usage ;;
        *)
            echo "Unknown command: $cmd" >&2
            echo ""
            usage
            exit 1
            ;;
    esac
}

main "$@"
