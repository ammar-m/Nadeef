#!/bin/bash
#
# cleanup-caches.sh — safe developer cleanup for macOS, built to run on a schedule.
#
# Usage:
#   ./cleanup-caches.sh                 Report (default): sizes and suggestions, deletes NOTHING
#   ./cleanup-caches.sh --auto          Clean the safe caches without asking, then write the report
#                                       and show a notification (this is what the weekly job runs)
#   ./cleanup-caches.sh --clean         Same as --auto, but asks once before deleting
#   ./cleanup-caches.sh --projects      List build outputs in projects untouched for N days,
#                                       ask once, then delete them
# Options:
#   --dry-run       Show what would be deleted, delete nothing (works with every mode)
#   --days N        A project counts as untouched after N days without edits (default 30)
#   --roots "A B"   Folders that hold your projects (default: ~/Downloads ~/Work ~/Projects ~/Developer)
#
# Safety rules:
#   - No sudo. Only your own user-level caches.
#   - Prefers each tool's own cleanup command (npm cache clean, uv cache clean, brew cleanup, ...).
#   - rm only on a short whitelist, and every path must be inside ~/Library/Caches, ~/Library/Developer,
#     ~/.cache or ~/.npm (caches), or be a known build-output folder inside one of --roots (--projects).
#   - Never touched: Docker volumes (databases), containers, tagged images, Trash, Xcode Archives,
#     system caches, app data in ~/Library/Application Support, your files.

set -u

MODE="report"
DRY=0
DAYS=30
ROOTS="$HOME/Downloads $HOME/Work $HOME/Projects $HOME/Developer"
REPORT_DIR="$HOME/cleanup-reports"
KEEP_REPORTS=12

while [[ $# -gt 0 ]]; do
  case "$1" in
    --report)   MODE="report" ;;
    --auto)     MODE="auto" ;;
    --clean)    MODE="clean" ;;
    --projects) MODE="projects" ;;
    --dry-run)  DRY=1 ;;
    --days)     shift; DAYS="${1:-30}" ;;
    --roots)    shift; ROOTS="${1:-$ROOTS}" ;;
    -h|--help)  sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1 (try --help)"; exit 1 ;;
  esac
  shift
done

# launchd starts with a bare PATH: add the usual tool locations
export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"

FREED_KB=0
STAMP=$(date +%Y-%m-%d_%H%M)
mkdir -p "$REPORT_DIR"
REPORT="$REPORT_DIR/$STAMP-$MODE.txt"
# everything printed also goes to the report file
exec > >(tee "$REPORT") 2>&1

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
line() { printf -- '----------------------------------------\n'; }
kb_of() { [[ -e "$1" ]] && du -sk "$1" 2>/dev/null | awk '{print $1}' || echo 0; }
human() { awk -v k="$1" 'BEGIN { if (k >= 1048576) printf "%.1f GB", k/1048576; else printf "%d MB", k/1024 }'; }
free_kb() { df -k "$HOME" | awk 'NR==2 {print $4}'; }
docker_up() { command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; }

# ---------------------------------------------------------------- caches

# label | path — folders whose contents are pure cache and come back by themselves
CACHE_DIRS="
Chrome HTTP cache|$HOME/Library/Caches/Google
Playwright browsers|$HOME/Library/Caches/ms-playwright
Playwright (Go)|$HOME/Library/Caches/ms-playwright-go
TypeScript cache|$HOME/Library/Caches/typescript
node-gyp cache|$HOME/Library/Caches/node-gyp
Xcode DerivedData|$HOME/Library/Developer/Xcode/DerivedData
Puppeteer browsers|$HOME/.cache/puppeteer
npx packages|$HOME/.npm/_npx
"

# label | command — the tool's own cleanup
TOOL_CMDS="
npm|npm cache clean --force
pip|pip3 cache purge
uv|uv cache clean
pnpm|pnpm store prune
Yarn|yarn cache clean
Composer|composer clear-cache
CocoaPods|pod cache clean --all
Homebrew|brew cleanup -s --prune=all
Simulators (unavailable only)|xcrun simctl delete unavailable
"

clear_dir() {   # clear_dir <label> <dir>
  local label="$1" dir="$2"
  case "$dir" in
    "$HOME/Library/Caches/"?*|"$HOME/Library/Developer/"?*|"$HOME/.cache/"?*|"$HOME/.npm/"?*) ;;
    *) echo "  SKIP  $label — '$dir' is outside the allowed cache roots"; return ;;
  esac
  [[ -d "$dir" ]] || { echo "  --    $label — not present"; return; }
  local before after; before=$(kb_of "$dir")
  if [[ $DRY -eq 1 ]]; then echo "  DRY   $label — would free $(human "$before")"; return; fi
  rm -rf -- "${dir:?}"/* "${dir:?}"/.[!.]* 2>/dev/null
  after=$(kb_of "$dir")
  FREED_KB=$(( FREED_KB + before - after ))
  echo "  OK    $label — freed $(human $(( before - after )))"
}

run_tool() {    # run_tool <label> <command...>
  local label="$1"; shift
  command -v "$1" >/dev/null 2>&1 || { echo "  --    $label — not installed"; return; }
  if [[ $DRY -eq 1 ]]; then echo "  DRY   $label — would run: $*"; return; fi
  if "$@" >/dev/null 2>&1; then echo "  OK    $label — $*"; else echo "  WARN  $label — '$*' reported an error"; fi
}

clean_caches() {
  local before_free; before_free=$(free_kb)
  bold "Tool cleanups:"
  echo "$TOOL_CMDS" | while IFS='|' read -r label cmd; do
    [[ -z "$label" ]] && continue
    # shellcheck disable=SC2086
    run_tool "$label" $cmd
  done
  bold "Cache folders:"
  while IFS='|' read -r label dir; do
    [[ -z "$label" ]] && continue
    clear_dir "$label" "$dir"
  done <<< "$CACHE_DIRS"
  bold "Docker (build cache and untagged images only — volumes, containers and tagged images are kept):"
  if docker_up; then
    if [[ $DRY -eq 1 ]]; then
      echo "  DRY   would run: docker builder prune -af ; docker image prune -f"
      docker system df | awk 'NR==1 || /Build Cache/'
    else
      docker builder prune -af 2>/dev/null | tail -1 | sed 's/^/  OK    /'
      docker image prune -f 2>/dev/null | tail -1 | sed 's/^/  OK    /'
    fi
  else
    echo "  --    Docker not running, skipped"
  fi
  local after_free; after_free=$(free_kb)
  [[ $DRY -eq 0 && $after_free -gt $before_free ]] && FREED_KB=$(( after_free - before_free ))
}

# ---------------------------------------------------------------- projects

# build-output folder names that are always safe to rebuild
ARTIFACT_NAMES="node_modules .next .nuxt .turbo .parcel-cache .svelte-kit .dart_tool Pods .gradle .venv venv .expo"
MIN_KB=10240     # list only build folders of 10 MB or more
PROJECT_LIST="$(mktemp -t cleanup-projects)"
STATUS_CACHE="$(mktemp -t cleanup-status)"
trap 'rm -f "$PROJECT_LIST" "$STATUS_CACHE"' EXIT

# a project is "untouched" when nothing outside its build folders changed in $DAYS days
project_untouched() {
  local proj="$1"
  local hit
  hit=$(find "$proj" -maxdepth 6 \
        \( -name node_modules -o -name .next -o -name .turbo -o -name .dart_tool -o -name Pods -o -name .venv \
           -o -name venv -o -name build -o -name dist -o -name .git -o -name .expo -o -name .gradle \) -prune \
        -o -type f -mtime -"$DAYS" -print -quit 2>/dev/null)
  [[ -z "$hit" ]]
}

scan_projects() {   # fills $PROJECT_LIST with "kb<TAB>path" for build outputs in untouched projects
  : > "$PROJECT_LIST"
  local expr="" n
  for n in $ARTIFACT_NAMES; do expr="$expr -o -name $n"; done
  expr="${expr# -o }"
  local root
  for root in $ROOTS; do
    [[ -d "$root" ]] || continue
    # shellcheck disable=SC2086
    find "$root" -maxdepth 7 -type d \( $expr \) -prune -print 2>/dev/null
    # mobile build folders: ios/build, android/app/build, and Flutter's build/ next to pubspec.yaml
    find "$root" -maxdepth 7 -type d -name build \( -path "*/ios/build" -o -path "*/android/app/build" \) -prune -print 2>/dev/null
    find "$root" -maxdepth 6 -name pubspec.yaml -not -path "*/node_modules/*" 2>/dev/null | while read -r p; do
      [[ -d "$(dirname "$p")/build" ]] && echo "$(dirname "$p")/build"
    done
  done | sort -u | awk '{ for (i in seen) if (index($0, i "/") == 1) next; seen[$0]=1; print }' | while read -r dir; do
    local parent; parent=$(dirname "$dir")
    case "$parent" in */ios|*/android/app) parent=$(dirname "$parent") ;; esac
    case "$parent" in */android) parent=$(dirname "$parent") ;; esac
    # judge the whole repository, so one quiet folder of a busy monorepo isn't counted as old
    local proj; proj=$(git -C "$parent" rev-parse --show-toplevel 2>/dev/null || echo "$parent")
    local verdict; verdict=$(grep -F -x -m1 -e "old	$proj" -e "new	$proj" "$STATUS_CACHE" | cut -f1)
    if [[ -z "$verdict" ]]; then
      if project_untouched "$proj"; then verdict=old; else verdict=new; fi
      printf '%s\t%s\n' "$verdict" "$proj" >> "$STATUS_CACHE"
    fi
    [[ "$verdict" == old ]] || continue
    local kb; kb=$(kb_of "$dir")
    [[ $kb -ge $MIN_KB ]] || continue
    printf '%s\t%s\n' "$kb" "$dir"
  done | sort -rn > "$PROJECT_LIST"
}

projects_total_kb() { awk -F'\t' '{s+=$1} END {print s+0}' "$PROJECT_LIST"; }

print_projects() {
  local count; count=$(wc -l < "$PROJECT_LIST" | tr -d ' ')
  echo "  $count build folders in projects untouched for $DAYS+ days, $(human "$(projects_total_kb)") in all:"
  head -25 "$PROJECT_LIST" | while IFS=$'\t' read -r kb dir; do
    printf '  %9s   %s\n' "$(human "$kb")" "${dir/#$HOME/~}"
  done
  [[ $count -gt 25 ]] && echo "  ... and $(( count - 25 )) more"
}

delete_projects() {
  local ok=0 dir
  while IFS=$'\t' read -r kb dir; do
    # guard: must be inside a root, and its name must be a known build folder
    local inside=0 r
    for r in $ROOTS; do case "$dir" in "$r"/?*) inside=1 ;; esac; done
    local base; base=$(basename "$dir")
    case " $ARTIFACT_NAMES build " in *" $base "*) ;; *) inside=0 ;; esac
    [[ $inside -eq 1 ]] || { echo "  SKIP  $dir"; continue; }
    if [[ $DRY -eq 1 ]]; then echo "  DRY   would delete ${dir/#$HOME/~}"; continue; fi
    rm -rf -- "${dir:?}" && ok=$(( ok + 1 )) && FREED_KB=$(( FREED_KB + kb ))
  done < "$PROJECT_LIST"
  [[ $DRY -eq 1 ]] || echo "  OK    deleted $ok folders, freed $(human "$FREED_KB")"
}

# ---------------------------------------------------------------- report

report() {
  bold "Cache sizes:"
  while IFS='|' read -r label dir; do
    [[ -z "$label" ]] && continue
    printf '  %-28s %9s\n' "$label" "$(human "$(kb_of "$dir")")"
  done <<< "$CACHE_DIRS"
  printf '  %-28s %9s\n' "npm cache" "$(human "$(kb_of "$HOME/.npm/_cacache")")"
  printf '  %-28s %9s\n' "uv cache" "$(human "$(kb_of "$HOME/.cache/uv")")"
  printf '  %-28s %9s\n' "pip cache" "$(human "$(kb_of "$HOME/Library/Caches/pip")")"
  command -v brew >/dev/null 2>&1 && printf '  %-28s %9s\n' "Homebrew cache" "$(human "$(kb_of "$(brew --cache)")")"
  line
  bold "Big folders to review yourself (never deleted by this script):"
  for p in "$HOME/.gradle" "$HOME/.android/avd" "$HOME/Library/Android" "$HOME/.expo" "$HOME/.nuget" \
           "$HOME/Library/Developer/CoreSimulator" "$HOME/Library/Developer/Xcode/Archives" \
           "$HOME/Library/Application Support/Google/Chrome/OptGuideOnDeviceModel" "$HOME/.Trash"; do
    [[ -e "$p" ]] && printf '  %9s   %s\n' "$(human "$(kb_of "$p")")" "${p/#$HOME/~}"
  done
  line
  bold "Project build outputs (delete with --projects):"
  print_projects
  line
  bold "Files over 500 MB in Downloads, Desktop, Documents, Movies:"
  find "$HOME/Downloads" "$HOME/Desktop" "$HOME/Documents" "$HOME/Movies" -type f -size +500M \
       -not -path "*/node_modules/*" -not -path "*/.turbo/*" -exec du -h {} + 2>/dev/null | sort -hr | head -15 \
       | sed "s|$HOME|~|"
  line
  bold "Docker (informational — volumes hold databases and are never touched):"
  if docker_up; then
    docker system df
    echo "  Stopped containers:"
    docker ps -a --filter status=exited --format '    {{.Names}}\t{{.Image}}\t{{.Status}}' | head -10
    echo "  Volumes not used by any container (check before 'docker volume rm'):"
    docker volume ls -f dangling=true --format '    {{.Name}}' | head -15
  else
    echo "  Docker not running"
  fi
}

notify() {      # macOS notification with a one-line summary
  local msg="$1"
  osascript -e "display notification \"$msg\" with title \"Mac cleanup\" subtitle \"Report: ~/cleanup-reports\"" >/dev/null 2>&1 || true
}

prune_reports() { ls -1t "$REPORT_DIR"/*.txt 2>/dev/null | tail -n +$(( KEEP_REPORTS + 1 )) | while read -r f; do rm -f "$f"; done; }

# ---------------------------------------------------------------- main

bold "Mac cleanup — $MODE mode$([[ $DRY -eq 1 ]] && echo ' (dry run)') — $(date '+%Y-%m-%d %H:%M')"
echo "Free space: $(human "$(free_kb)")"
line

case "$MODE" in
  report)
    scan_projects
    report
    ;;
  auto|clean)
    if [[ "$MODE" == "clean" && $DRY -eq 0 ]]; then
      echo "Will clean: tool caches (npm, pip, uv, pnpm, Yarn, Composer, CocoaPods, Homebrew),"
      echo "Chrome/Playwright/Puppeteer/TypeScript/node-gyp caches, Xcode DerivedData, npx packages,"
      echo "unavailable simulators, Docker build cache and untagged images."
      printf 'Proceed? [y/N] '; read -r a < /dev/tty
      [[ "$a" == "y" || "$a" == "Y" ]] || { echo "Aborted. Nothing was deleted."; exit 0; }
    fi
    clean_caches
    line
    scan_projects
    report
    ;;
  projects)
    scan_projects
    print_projects
    if [[ ! -s "$PROJECT_LIST" ]]; then echo "Nothing to delete."; exit 0; fi
    if [[ $DRY -eq 0 ]]; then
      printf 'Delete all of these? They come back with npm install / pod install / flutter build. [y/N] '
      read -r a < /dev/tty
      [[ "$a" == "y" || "$a" == "Y" ]] || { echo "Aborted. Nothing was deleted."; exit 0; }
    fi
    delete_projects
    ;;
esac

line
FREE_NOW=$(free_kb)
SUMMARY="Free $(human "$FREE_NOW")"
[[ "$MODE" != "report" && $DRY -eq 0 ]] && SUMMARY="$SUMMARY, freed $(human "$FREED_KB")"
[[ -s "$PROJECT_LIST" && "$MODE" != "projects" ]] && SUMMARY="$SUMMARY, $(human "$(projects_total_kb)") more in old project builds"
bold "$SUMMARY"
echo "Report saved: ${REPORT/#$HOME/~}"
[[ "$MODE" == "auto" ]] && notify "$SUMMARY"
prune_reports
exit 0
