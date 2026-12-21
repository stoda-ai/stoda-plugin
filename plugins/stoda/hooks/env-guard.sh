#!/usr/bin/env bash
# PreToolUse hook: keeps the model out of .env files. Claude Code reads files inside the working folder without
# asking, and a skill's allowed-tools can only add permissions, so this is the one place a read can be refused.
# A protected file is one whose name is `.env` or `.env.<anything>` other than `.env.example`, in any letter case
# (macOS folders ignore case), checked on the path as given and on every hop of a symlink chain. Every Grep gets
# globs that leave .env files out, as Grep reads a .env that isn't gitignored or that its glob names.
# Not a sandbox. The Bash and Monitor check misses: a name built at run time (`cat $F`, `$(printf .env)`,
# `$'\x2eenv'`, `eval`), a glob after `shopt -s dotglob`, interpreters and their code (`python -c`, `node -e`),
# dotenv loaders (`dotenv`, `dotenv-cli`, `env-cmd`), whole-folder readers (`grep -r KEY .`, which only the
# embedded grep's .gitignore handling keeps off .env; `tar`, `zip`, `find … -exec cat`), Docker (`docker compose
# config`, `docker compose exec dev printenv`), a symlink reached after a `cd`, hard links, and programs run by a script.
# It also denies harmless commands that name a .env file, such as `cp .env.example .env` or a commit message.
set -euo pipefail
shopt -s extglob nocasematch

root=${CLAUDE_PLUGIN_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
# The reason goes into JSON as is, so the path's backslashes and quotes are escaped, and its control characters dropped.
path=${root//\\/\\\\}
path=${path//\"/\\\"}
path=$(printf '%s' "$path" | tr -d '\000-\037')
reason='That file holds the app'"'"'s secret keys, which you must never read, print, search or edit, and nothing in it may enter the chat. The app'"'"'s .env is created by /stoda:start, so never create or copy it yourself. To add a key, use /stoda:add-secret. To check whether one key is set, run '"'$path/scripts/env-has-value.sh'"' NAME (it prints set, empty or invalid, never the value); for every key the code reads, '"'$path/scripts/env-inventory.sh'"'. .env.example is allowed. To search the code, leave .env files out (a glob or --include such as *.ts).'

deny() {
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' \
    "$reason"
  exit 0
}

protected_name() {
  case $1 in
    (.env.example) return 1 ;;
    (.env | .env.*) return 0 ;;
  esac
  return 1
}

# A path, relative to the session's folder, that is or leads through symlinks to a protected name.
protected_path() {
  local p=$1 t hops=0
  while [[ $p == */ && $p != / ]]; do p=${p%/}; done
  [[ -n $p ]] || return 1
  if [[ $p == \~/* ]]; then p=$HOME/${p#\~/}; fi
  [[ $p == /* ]] || p=$cwd/$p
  while :; do
    protected_name "${p##*/}" && return 0
    [[ -L $p && $hops -lt 40 ]] || return 1
    t=$(readlink "$p" 2> /dev/null) || return 1
    [[ $t == /* ]] || t=${p%/*}/$t
    p=$t
    while [[ $p == */ && $p != / ]]; do p=${p%/}; done
    hops=$((hops + 1))
  done
}

# Whether glob $1 could match a protected name, judged on its part after the last top-level `/`. Caught: that part
# starts with `.env` or `.env.` once glob syntax is removed (`.env.s*`, `.e{n,}v`), or it matches a common .env
# name (`.e*`, `*.production.local`, `.{e,x}nv`). A part of wildcards only (`*`, `**`) is let through: it lists
# every file, and a shell `*` skips dot files. `*.ts` could match a file named `.env.ts`, which no app has.
glob_could_match() {
  local g=$1 seg bare c s
  # awk, in one pass: bash's ${g:i:1} rescans the word for each character, quadratic on a long word.
  seg=$(printf '%s\n' "$g" | awk '{ d = 0; st = 1; n = length($0)
    for (i = 1; i <= n; i++) { c = substr($0, i, 1); if (c == "{") d++; else if (c == "}") d--; else if (c == "/" && d <= 0) st = i + 1 }
    print substr($0, st) }')
  [[ -n ${seg//[\*\?]/} ]] || return 1
  [[ $seg == .env.example ]] && return 1
  bare=$seg
  for c in '*' '?' '[' ']' '{' '}' ',' '!'; do bare=${bare//"$c"/}; done
  [[ $bare == .env || $bare == .env.* ]] && return 0
  seg=${seg//\{/@(}
  seg=${seg//\}/)}
  seg=${seg//,/|}
  for s in .env .env.local .env.production .env.development .env.test .env.staging .env.production.local \
    .env.development.local .env.test.local .env.staging.local; do
    # The empty quotes leave $seg a pattern while telling shellcheck so.
    [[ $s == $seg"" ]] && return 0
  done
  return 1
}

raw_scan() {
  local s
  s=$(printf '%s' "$input" | sed -E 's/\.[eE][nN][vV]\.[eE][xX][aA][mM][pP][lL][eE]//g')
  if printf '%s' "$s" | grep -qi '\.env'; then deny; fi
  exit 0
}

field() {
  "$jq" -r ".tool_input.$1 // empty | if type == \"string\" then . else error(\"type\") end" <<< "$input" 2> /dev/null
}

# One of this plugin's own scripts, called with no shell operator: its first word has no `..` and is a regular file
# directly inside the plugin's scripts folder once symlinks are resolved.
own_script() {
  local cmd=$1 first dir
  first=${cmd%%[[:space:]]*}
  [[ $first == "$root/scripts/"* ]] || return 1
  [[ $cmd != *[\;\&\|\<\>\`\$\(\)]* && $cmd != *$'\n'* ]] || return 1
  [[ $first != *..* && -f $first && ! -L $first ]] || return 1
  dir=$(cd "${first%/*}" 2> /dev/null && pwd -P) || return 1
  [[ $dir == "$(cd "$root/scripts" 2> /dev/null && pwd -P)" ]]
}

# Does any command in $1 run `docker inspect` or `docker container inspect`? It prints the container's env, which
# env_file fills from .env, and Claude Code runs it unasked. Quotes are dropped and docker's global options skipped,
# so `docker --context x "inspect"` counts too.
docker_inspect() {
  local part
  set -f
  while IFS= read -r part; do
    [[ $part =~ (^|[[:space:]/])docker[[:space:]]+(.*)$ ]] || continue
    # shellcheck disable=SC2086 # split into words on purpose
    set -- ${BASH_REMATCH[2]}
    while (($# > 0)); do
      case $1 in
        -c | --context | -H | --host | --config | -l | --log-level | --tlscacert | --tlscert | --tlskey) shift 2 || break ;;
        -*) shift ;;
        container) shift ;;
        inspect) set +f; return 0 ;;
        *) break ;;
      esac
    done
  done <<< "$(printf '%s' "$1" | tr -d "\"'\\\\" | tr ';&|()`' '\n')"
  set +f
  return 1
}

command_names_env() {
  local cmd=$1 words w part
  own_script "$cmd" && return 1
  docker_inspect "$cmd" && return 0
  cmd=${cmd//\$\'/\'}
  cmd=${cmd//\$\"/\"}
  words=$(printf '%s' "$cmd" | tr -d "\"'\\\\" | tr ';&|<>()=:`\t\r\n' ' ')
  set -f
  for w in $words; do
    # A word with no `env` in it reaches a .env file only as a glob or a symlink.
    if [[ $w != *env* && $w != *[\*\?\[\{]* ]]; then
      [[ -L $w || -L $cwd/$w ]] || continue
    fi
    if [[ $w == *\{* ]]; then
      glob_could_match "$w" && { set +f; return 0; }
      continue
    fi
    for part in ${w//,/ }; do
      if [[ $part == *[\*\?\[]* ]]; then
        glob_could_match "$part" && { set +f; return 0; }
      else
        protected_path "$part" && { set +f; return 0; }
      fi
    done
  done
  set +f
  return 1
}

input=$(cat) || input=''
jq=$(command -v jq || true)
[[ -n $jq ]] || raw_scan
"$jq" -e 'type == "object" and ((.tool_input // {}) | type == "object")' <<< "$input" > /dev/null 2>&1 || raw_scan
tool=$("$jq" -r '.tool_name // "" | strings' <<< "$input" 2> /dev/null) || raw_scan
cwd=$("$jq" -r '.cwd // "" | strings' <<< "$input" 2> /dev/null) || raw_scan
[[ -n $cwd ]] || cwd=$PWD

case $tool in
  (Read | Edit | Write | MultiEdit)
    p=$(field file_path) || raw_scan
    protected_path "$p" && deny
    ;;
  (NotebookEdit)
    p=$(field notebook_path) || raw_scan
    protected_path "$p" && deny
    ;;
  (Grep)
    p=$(field path) || raw_scan
    field glob > /dev/null || raw_scan
    protected_path "$p" && deny
    # Claude Code splits `glob` on whitespace, and ripgrep lets the last matching glob win.
    "$jq" -c '{hookSpecificOutput: {hookEventName: "PreToolUse", updatedInput: (.tool_input
        + {glob: ([(.tool_input.glob // "" | select(. != "")), "!.[eE][nN][vV]", "!.[eE][nN][vV].*"] | join(" "))})}}' \
      <<< "$input" 2> /dev/null
    ;;
  (Glob)
    p=$(field path) || raw_scan
    g=$(field pattern) || raw_scan
    protected_path "$p" && deny
    glob_could_match "$g" && deny
    ;;
  (Bash | Monitor)
    c=$(field command) || raw_scan
    command_names_env "$c" && deny
    ;;
esac
exit 0
