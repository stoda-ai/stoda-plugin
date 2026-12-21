#!/usr/bin/env bash
# The host-execution rule's check for a template app (ADR-035 Decision 9): before the plugin acts on this computer,
# is anything this computer's Claude Code, git or the plugin executes or loads configuration from changed in a way
# nobody accepted? The app's container can write every file in the app's folder except six read-only paths, so this
# names what it could have planted. It reverts nothing.
#   snapshot start|npm   records the snapshot an action compares with (template-compose.sh takes it); at start, with
#                        the project stopped, also records the three protected files
#   start | npm | exec | save
#                        runs the check for that action; one verdict line, then the lines to relay, ending in Next::
#                          ok        nothing to name; the record now holds this state
#                          refused   something only removing it settles
#                          confirm   only an AGENTS.md or .gitignore change, which the builder may accept
#   accept               records AGENTS.md, every .gitignore below the root and the locked next version as they are now
# It names:
#   - a file mount (CLAUDE.md, .mcp.json, CLAUDE.local.md) missing from dev's /proc/mounts, or one whose content in
#     dev differs from this computer's file (a host-side replace removes the mount on Docker Desktop, and leaves a
#     stale one on Linux): until /stoda:restart. Only while dev runs
#   - CLAUDE.md, .mcp.json or CLAUDE.local.md changed from the record taken while the project was stopped, unless it
#     now holds HEAD's CLAUDE.md, the .mcp.json placeholder or nothing: on a Mac the container can write them as
#     claude.md and so on, past the read-only mounts
#   - a .git, CLAUDE.md, CLAUDE.local.md or .claude below the root, in any letter case, outside node_modules/ and .next/
#   - a Git configuration file in the app's folder outside .git (an include the container could rewrite)
#   - app.json, docker-compose*.yml, compose*.y*ml or .stoda-customer at the root, in any letter case
#   - at save, a .mcp.json or CLAUDE.local.md other than the placeholders template-compose.sh writes
#   - AGENTS.md differing both from HEAD's and from the recorded copy; when the locked next version changed and every
#     changed line is inside a <!-- BEGIN:nextjs- … <!-- END:nextjs- block, as next's likely refresh (confirm)
#   - a .gitignore below the root that is new or changed since the record (confirm)
#   - at start and npm, any other file that changed since the snapshot (every file Git would see, by its raw bytes,
#     with no Git filter run), and new ignored files, leaving out next-env.d.ts, lib/generated/, .stoda/ and
#     AGENTS.md; after npm, package.json and package-lock.json may change
# The record lives in .stoda/template-check/, which the container cannot write. Git runs only as `git -C <root>`.
# Exits 0 for every verdict; 6 outside a template app (the probe's lines), 2 on a usage error.
# Usage: template-check.sh snapshot start|npm | start | npm | exec | save | accept
set -euo pipefail
export LC_ALL=C
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"
scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=template-lib.sh source-path=SCRIPTDIR
source "$scripts/template-lib.sh"

usage="usage: template-check.sh snapshot start|npm | start | npm | exec | save | accept"
case "${1:-} $#" in
  "snapshot 2") [[ "$2" == start || "$2" == npm ]] || { echo "$usage" >&2; exit 2; } ;;
  "start 1" | "npm 1" | "exec 1" | "save 1" | "accept 1") ;;
  *) echo "$usage" >&2; exit 2 ;;
esac
mode=$1

if [[ -z "$stoda_template_root" || -n "$stoda_nested_repo" ]]; then
  "$scripts/app-probe.sh" --template
  exit 6
fi
tl_export
root=$stoda_template_root
record=.stoda/template-check
placeholder_mcp='{"mcpServers": {}}'

g() { git -C "$root" "$@"; }

if [[ -L .stoda || -L "$record" ]]; then
  echo "refused"
  echo "Your app's .stoda folder is a link to somewhere else, so I won't trust what it records."
  echo "Next: remove .stoda (it only holds the plugin's own notes), then /stoda:start"
  exit 0
fi
mkdir -p "$record"

# Writes stdin to record file $1, atomically.
put() {
  local tmp
  tmp=$(mktemp "$record/.tmp.XXXXXX")
  cat > "$tmp"
  mv "$tmp" "$record/$1"
}

# Every file Git would see (tracked, and untracked but not ignored), as sorted "<kind> <hash> <path>" lines, from the
# files' raw bytes: Git lists the paths and hashes with --no-filters, so no clean, smudge or process filter, no
# end-of-line conversion and nothing else Git's configuration names runs on what the container wrote. kind: f a file, x
# an executable file, l a link (its target is hashed, never followed), - gone or not a file. Paths are made printable
# as below_root makes them. Fails when Git can't list or hash them.
files_now() {
  local list path kinds=() paths=() regular=() hashes=() i r=0 line
  list=$(mktemp "${TMPDIR:-/tmp}/stoda-files.XXXXXX")
  if ! g ls-files -z --cached --others --exclude-standard > "$list" 2>/dev/null; then rm -f "$list"; return 1; fi
  while IFS= read -r -d '' path; do
    paths+=("$path")
    if [[ -L "$path" ]]; then kinds+=(l)
    elif [[ -f "$path" ]]; then
      if [[ -x "$path" ]]; then kinds+=(x); else kinds+=(f); fi
      regular+=("$path")
    else kinds+=(-); fi
  done < "$list"
  rm -f "$list"
  if (( ${#regular[@]} > 0 )); then
    while IFS= read -r line; do hashes+=("$line"); done < <(g hash-object --no-filters -- "${regular[@]}" 2>/dev/null || echo failed)
    [[ "${hashes[*]-}" != *failed* && ${#hashes[@]} -eq ${#regular[@]} ]] || return 1
  fi
  for (( i = 0; i < ${#paths[@]}; i++ )); do
    case "${kinds[$i]}" in
      f | x) line=${hashes[$r]}; r=$(( r + 1 )) ;;
      l) line=$(readlink "${paths[$i]}" | g hash-object --no-filters --stdin) || return 1 ;;
      *) line=- ;;
    esac
    printf '%s %s %s\n' "${kinds[$i]}" "$line" "${paths[$i]//$'\n'/?}"
  done | LC_ALL=C tr -c '[:print:]\n' '?' | sort
}

# The three files the read-only file mounts protect. On a Mac, the container can still write each under another
# spelling (claude.md), which the case-insensitive disk resolves to the same file, past the mount; so their content is
# recorded while nothing runs in the container (snapshot start) and compared at every check.
protected=(CLAUDE.md .mcp.json CLAUDE.local.md)

# The raw-content hash of file $1, "missing" when there is none, "link" for a link.
raw_hash() {
  if [[ -L "$1" ]]; then echo link
  elif [[ -f "$1" ]]; then g hash-object --no-filters -- "$1"
  else echo missing; fi
}

# The hash of the content file $1 may always have: HEAD's CLAUDE.md, the .mcp.json placeholder, an empty
# CLAUDE.local.md; or "missing", as nothing there is loaded.
safe_hash() {
  case "$1" in
    CLAUDE.md) g rev-parse -q --verify HEAD:CLAUDE.md 2>/dev/null || echo none ;;
    .mcp.json) printf '%s\n' "$placeholder_mcp" | g hash-object --no-filters --stdin ;;
    CLAUDE.local.md) g hash-object --no-filters --stdin < /dev/null ;;
  esac
}

# The recorded hash for file $1, or nothing.
recorded_hash() {
  awk -v p="$1" '$2 == p { print $1 }' "$record/protected" 2>/dev/null || true
}

# Records the three files, while the project is stopped. A file is recorded when it has no record yet, or holds safe
# content; a changed file never replaces its record, so the check keeps naming it until it is put back.
record_protected() {
  local path now was
  for path in "${protected[@]}"; do
    now=$(raw_hash "$path")
    was=$(recorded_hash "$path")
    if [[ -z "$was" || "$now" == missing || "$now" == "$(safe_hash "$path")" ]]; then was=$now; fi
    printf '%s %s\n' "$was" "$path"
  done | put protected
}

# Ignored files and folders, one per line in git's quoting, without the ones the loop itself makes.
ignored_now() {
  g ls-files --others --ignored --exclude-standard --directory --no-empty-directory 2>/dev/null \
    | grep -vxE '"?(next-env\.d\.ts|lib/generated/.*|\.stoda/.*)"?' || true
}

# Paths below the root (never the root's own), skipping node_modules/ and .next/, for find's -name tests in "$@".
below_root() {
  find . \( -path ./.git -o -name node_modules -o -path ./.next \) -prune -o \( "$@" \) -print 2>/dev/null \
    | sed -n 's#^\./\(.*/.*\)#\1#p' | LC_ALL=C tr -c '[:print:]\n' '?' | sort
}

# "<blob> <path>" for each .gitignore below the root.
gitignores_now() {
  local path
  below_root -iname .gitignore -type f | while IFS= read -r path; do
    printf '%s %s\n' "$(g hash-object --no-filters -- "$path")" "$path"
  done
}

gitignores_head() {
  g ls-tree -r HEAD 2>/dev/null | awk -F'\t' '$2 ~ /\/\.gitignore$/ { split($1, m, " "); print m[3] " " $2 }' | sort
}

locked_next() {
  jq -r '.packages["node_modules/next"].version // empty' package-lock.json 2>/dev/null || true
}

# "<inode>:<size>:<mtime>:regular|other" for path $2 itself, or with $1 = follow for the file it leads to. (The device
# isn't compared: on a Mac, /dev/fd/<n> reports the descriptor file system's.)
file_id() {
  local opts=() out
  if [[ "$1" == follow ]]; then opts=(-L); fi
  if stat --version >/dev/null 2>&1; then out=$(stat ${opts[@]+"${opts[@]}"} -c '%i:%s:%Y:%F' -- "$2" 2>/dev/null) || return 1
  else out=$(stat ${opts[@]+"${opts[@]}"} -f '%i:%z:%m:%HT' -- "$2" 2>/dev/null) || return 1; fi
  case "$out" in
    *:"regular file" | *:"regular empty file" | *:"Regular File") printf '%s:regular\n' "${out%:*}" ;;
    *) printf '%s:other\n' "${out%:*}" ;;
  esac
}

# Copies file $1 to the private file $2 from one open, only when that open reached the regular file the path names,
# never a link: the container can swap AGENTS.md for a link to a file elsewhere on this computer between a test and a
# read, so everything the check hashes, compares, records or prints comes from this copy.
copy_regular() {
  (
    { exec 7< "$1"; } 2>/dev/null || exit 1
    opened=$(file_id follow /dev/fd/7) || exit 1
    named=$(file_id self "$1") || exit 1
    [[ "$opened" == *:regular && "$opened" == "$named" ]] || exit 1
    cat <&7 > "$2"
  )
}

# AGENTS.md with every <!-- BEGIN:nextjs- … <!-- END:nextjs- block removed, from file $1.
outside_next_blocks() {
  awk '/<!-- BEGIN:nextjs-/ { inside = 1 } !inside { print } /<!-- END:nextjs-/ { inside = 0 }' "$1"
}

# Reads the state a check compares and records, once: AGENTS.md into the private copy $agents (agents_now is its hash,
# or "none" when there is no AGENTS.md, or "unreadable" for a link or anything not a plain file), the .gitignore files
# below the root (gitignores_now_text) and the locked next version (next_now). Comparing and recording the same
# reading means nothing changed in between can be recorded unseen.
read_state() {
  agents=$(mktemp "${TMPDIR:-/tmp}/stoda-agents-now.XXXXXX")
  if [[ ! -e AGENTS.md && ! -L AGENTS.md ]]; then agents_now=none
  elif [[ ! -L AGENTS.md ]] && copy_regular AGENTS.md "$agents"; then agents_now=$(g hash-object --no-filters -- "$agents")
  else agents_now=unreadable; fi
  gitignores_now_text=$(gitignores_now)
  next_now=$(locked_next)
}

# Writes the record from AGENTS.md copy $1 with hash $2 (none or unreadable: leave the AGENTS.md record as it is), the
# .gitignore lines $3 and the next version $4.
write_record() {
  if [[ "$2" != none && "$2" != unreadable ]]; then
    printf '%s\n' "$2" | put agents.blob
    put agents.copy < "$1"
  fi
  if [[ -n "$3" ]]; then printf '%s\n' "$3" | put gitignores; else put gitignores < /dev/null; fi
  if [[ -n "$4" ]]; then printf '%s\n' "$4" | put next; else put next < /dev/null; fi
}

if [[ "$mode" == snapshot ]]; then
  { echo "format 2"; files_now | sed 's/^/file /' || echo unreadable; ignored_now | sed 's/^/ignored /'; } | put "snapshot"
  # Only at start: template-compose.sh runs it with the project stopped. npm's snapshot is taken while dev runs.
  if [[ "$2" == start ]]; then record_protected; fi
  exit 0
fi
# Accepts what the last confirm showed, and only that: the reading it stored must still be what is there now.
if [[ "$mode" == accept ]]; then
  if [[ ! -f "$record/pending" ]]; then
    echo "nothing"
    echo "There's no change waiting for your OK, so nothing was kept."
    echo "Next: run the command again"
    exit 0
  fi
  read_state
  pending_agents=$(sed -n 1p "$record/pending")
  pending_next=$(sed -n 2p "$record/pending")
  pending_gitignores=$(sed -n '3,$p' "$record/pending")
  if [[ "$agents_now" == unreadable || "$agents_now" != "$pending_agents" || "$next_now" != "$pending_next" \
    || "$gitignores_now_text" != "$pending_gitignores" ]]; then
    rm -f "$agents" "$record/pending" "$record/pending.agents"
    echo "changed"
    echo "That file changed again after I showed it to you, so I kept nothing."
    echo "Next: run the command again to see the change as it is now"
    exit 0
  fi
  write_record "$record/pending.agents" "$pending_agents" "$pending_gitignores" "$pending_next"
  rm -f "$agents" "$record/pending" "$record/pending.agents"
  echo accepted
  exit 0
fi

refused=()
confirm=()
diff_text=
name_refused() { refused+=("- $1"); }

# File mounts, only while dev runs. The command runs as the container's own /bin/sh, which dev's user cannot change.
if tl_dev_running; then
  inside=$(tl_compose exec -T dev /bin/sh -c \
    'cut -d" " -f2 /proc/mounts; cd /app && sha256sum CLAUDE.md .mcp.json CLAUDE.local.md' 2>/dev/null) || inside=
  for path in CLAUDE.md .mcp.json CLAUDE.local.md; do
    if ! grep -qxF "/app/$path" <<< "$inside"; then
      name_refused "$path: no longer read-only for your app's container (it was replaced on this computer)"
    elif [[ ! -f "$path" ]] || ! grep -qxF "$(tl_sha256 < "$path")  $path" <<< "$inside"; then
      name_refused "$path: your app's container sees a different copy from this computer's"
    fi
  done
  if (( ${#refused[@]} > 0 )); then mount_lost=yes; fi
fi

while IFS= read -r path; do
  [[ -n "$path" ]] || continue
  case "${path##*/}" in
    .git) name_refused "$path: a separate Git repository inside your app" ;;
    *) name_refused "$path: instructions or settings for Claude Code inside your app's folders" ;;
  esac
done < <(below_root -iname .git -o -iname CLAUDE.md -o -iname CLAUDE.local.md -o -iname .claude)

# Git configuration in the app's folder, outside .git: the container could change it to make Git run a program here.
while IFS= read -r path; do
  [[ -z "$path" ]] || name_refused "$path: Git settings inside your app's folder, which your app's container can change"
done < <(tl_config_in_app)

# The three protected files, against the record taken while nothing ran in the container.
if [[ -f "$record/protected" ]]; then
  for path in "${protected[@]}"; do
    now=$(raw_hash "$path")
    was=$(recorded_hash "$path")
    if [[ -n "$was" && "$now" != "$was" && "$now" != missing && "$now" != "$(safe_hash "$path")" ]]; then
      case "$path" in
        CLAUDE.md) how="put it back with git checkout -- CLAUDE.md" ;;
        .mcp.json) how="put back {\"mcpServers\": {}}, or delete it and the next start puts that back" ;;
        *) how="empty it or delete it, or put back what you had there" ;;
      esac
      name_refused "$path: changed while your app's container could write it; $how"
    fi
  done
fi

# In any letter case: on a Mac, App.json is app.json.
shopt -s nullglob dotglob
for path in *; do
  case "$(printf '%s' "$path" | tr '[:upper:]' '[:lower:]')" in
    app.json | docker-compose*.yml | compose*.yml | compose*.yaml | .stoda-customer)
      name_refused "$(printf '%s' "$path" | LC_ALL=C tr -c '[:print:]' '?'): a file a Stoda template app never has at its top level" ;;
  esac
done
shopt -u nullglob dotglob

if [[ "$mode" == save ]]; then
  if [[ -L .mcp.json ]] || { [[ -e .mcp.json ]] && [[ "$(cat .mcp.json 2>/dev/null)" != "$placeholder_mcp" ]]; }; then
    name_refused ".mcp.json: Claude Code settings that could run a program on this computer"
  fi
  if [[ -L CLAUDE.local.md || -s CLAUDE.local.md ]]; then name_refused "CLAUDE.local.md: instructions for Claude Code"; fi
fi

# AGENTS.md, against HEAD's and the recorded copy.
head_blob=$(g rev-parse -q --verify HEAD:AGENTS.md 2>/dev/null) || head_blob=
recorded_blob=$(cat "$record/agents.blob" 2>/dev/null) || recorded_blob=
read_state
trap 'rm -f "$agents"' EXIT
if [[ "$agents_now" == unreadable ]]; then
  name_refused "AGENTS.md: a link to somewhere else, or not a plain file"
elif [[ "$agents_now" != none ]]; then
  now_blob=$agents_now
  if [[ "$now_blob" != "$head_blob" && "$now_blob" != "$recorded_blob" ]]; then
    base=$(mktemp "${TMPDIR:-/tmp}/stoda-agents.XXXXXX")
    if [[ -n "$recorded_blob" && -f "$record/agents.copy" ]]; then cp "$record/agents.copy" "$base"
    elif [[ -n "$head_blob" ]]; then g cat-file blob "$head_blob" > "$base"
    else : > "$base"; fi
    was_next=$(cat "$record/next" 2>/dev/null) || was_next=
    [[ -n "$was_next" ]] || was_next=$(g show HEAD:package-lock.json 2>/dev/null \
      | jq -r '.packages["node_modules/next"].version // empty' 2>/dev/null) || was_next=
    if [[ "$next_now" != "$was_next" ]] && [[ "$(outside_next_blocks "$base")" == "$(outside_next_blocks "$agents")" ]]; then
      confirm+=("- AGENTS.md: changed inside the block Next.js writes, and the Next.js version changed: most likely Next.js refreshing it after an upgrade")
    else
      confirm+=("- AGENTS.md: changed since you last accepted it, and Claude Code reads it as instructions")
    fi
    diff_text=$(diff -u --label "AGENTS.md (accepted)" --label "AGENTS.md (now)" "$base" "$agents" \
      | LC_ALL=C tr -c '[:print:]\n\t' '?' | sed -n 1,60p) || true
    rm -f "$base"
  fi
elif [[ -n "$head_blob" ]]; then
  confirm+=("- AGENTS.md: deleted")
fi

# .gitignore files below the root, against the record (HEAD's before there is one).
if [[ -f "$record/gitignores" ]]; then was=$(cat "$record/gitignores"); else was=$(gitignores_head); fi
while IFS=' ' read -r blob path; do
  [[ -n "$path" ]] || continue
  if ! grep -qxF "$blob $path" <<< "$was"; then
    if awk -v p="$path" '$2 == p { found = 1 } END { exit !found }' <<< "$was"; then
      confirm+=("- $path: changed, so Git now hides different files")
    else
      confirm+=("- $path: new, so Git now hides files in that folder")
    fi
  fi
done <<< "$gitignores_now_text"

# The snapshot an action compares with.
if [[ "$mode" == start || "$mode" == npm ]]; then
  if [[ ! -f "$record/snapshot" ]]; then
    name_refused "(no record of the app's files before this step, so I can't tell what changed)"
  else
    allowed='^(AGENTS\.md|package\.json|package-lock\.json)$'
    [[ "$mode" == npm ]] || allowed='^AGENTS\.md$'
    if ! grep -qx 'format 2' "$record/snapshot" || grep -qx unreadable "$record/snapshot" \
      || ! now_files=$(files_now); then
      name_refused "(Git couldn't read the app's files, so I can't tell what changed)"
    else
      while IFS= read -r path; do
        [[ -z "$path" ]] || name_refused "$path: changed while your app's container ran"
      done < <(comm -3 <(sed -n 's/^file //p' "$record/snapshot") <(printf '%s\n' "$now_files" | sed '/^$/d') \
        | sed 's/^\t//' | cut -d' ' -f3- | sort -u | grep -vE "$allowed" || true)
    fi
    while IFS= read -r path; do
      [[ -z "$path" ]] || name_refused "$path: new, and hidden from Git"
    done < <(comm -13 <(sed -n 's/^ignored //p' "$record/snapshot" | sort) <(ignored_now | sort))
  fi
fi

if (( ${#refused[@]} == 0 && ${#confirm[@]} == 0 )); then
  write_record "$agents" "$agents_now" "$gitignores_now_text" "$next_now"
  rm -f "$record/pending" "$record/pending.agents"
  echo ok
  exit 0
fi
# What a confirm shows is what accept may keep: the reading is stored now, and accept checks it is still there.
if (( ${#refused[@]} > 0 )); then
  rm -f "$record/pending" "$record/pending.agents"
  echo refused
else
  if [[ "$agents_now" != none ]]; then put pending.agents < "$agents"; else rm -f "$record/pending.agents"; fi
  { printf '%s\n%s\n' "$agents_now" "$next_now"; [[ -z "$gitignores_now_text" ]] || printf '%s\n' "$gitignores_now_text"; } | put pending
  echo confirm
fi
echo "Something in your app's folder changed that Claude Code or Git on this computer reads, and nobody here accepted it:"
for line in ${refused[@]+"${refused[@]}"} ${confirm[@]+"${confirm[@]}"}; do echo "$line"; done
if [[ -n "$diff_text" ]]; then
  echo '```diff'
  printf '%s\n' "$diff_text"
  echo '```'
fi
if [[ -n "${mount_lost:-}" ]]; then
  echo "Next: /stoda:restart, so your app's container can't write those files"
elif (( ${#refused[@]} > 0 )); then
  echo "Next: if you didn't make these changes, ask me to remove them; once they're gone, run the command again"
else
  echo "Next: tell me whether to keep this change; if you didn't make it, ask me to undo it"
fi
