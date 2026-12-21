#!/usr/bin/env bash
# PreToolUse hook for Bash: inside a Stoda app, keeps Claude from running the app's code, or the repository's own
# Docker files, on the builder's computer. Stoda runs the app only in its container (/stoda:start), and that container
# protects the builder only if the app's code is not also run outside it.
#
# Scope: acts only where `git config --local stoda.app` is true in the repository at the hook's cwd (app-run.sh up
# sets it). Anywhere else, and with STODA_RUN_GUARD=0, it exits 0 with no output. It also exits 0 silently (allows)
# on input it cannot parse, and when jq or git is missing (no marker can be read): a guard bug must never block every
# command. It is a steering aid for Claude, not a security boundary.
#
# Denied at a command position (start of the command; after ; & && || | ( ) $( ` or a newline; after FOO=1
# assignments, redirections and the wrappers env, sudo, exec, time, command, xargs, nohup, nice, timeout, and the
# keywords if/then/do/else/!/{; a wrapper given by path, /usr/bin/env say, counts as its name): npm npx pnpm pnpx yarn
# bun bunx node tsx ts-node next vite prisma corepack, by name or by path (./node_modules/.bin/next,
# /usr/local/bin/node), and anything run from a node_modules/.bin folder. `env -S STRING` is checked again on STRING.
# A version query as the whole simple command (`node --version`, `npm -v`, `-V`; a redirection such as `> v.txt` is
# not an argument) is allowed for a runner named bare or by an absolute path outside node_modules: never for one in
# the app's folder or a node_modules/.bin, which the app's code controls.
# Docker: `docker compose`/`docker-compose` with any verb but ps, ls, version (or none, or --help); `docker run`,
# `docker build`, `docker buildx build|b|bake`, `docker container run|create`, `docker image build`. Other docker
# commands (ps, images, logs, inspect, version, info …) are left alone.
# `bash|sh|zsh|dash|ksh -c STRING` and `eval STRING` are checked again on STRING. Words in argument position
# (`git commit -m "npm install"`, `echo node`) are never denied; neither is the plugin's own scripts folder.
#
# Not a sandbox. Misses: a name built at run time (`$X run dev`, `$(echo npm) i`; quoting such as `"n"pm` is caught),
# scripts that run npm themselves (`bash run.sh`, `make dev`, `just dev`), other interpreters, a `cd` to another
# repository inside the command (the scope is the hook's cwd). Heredoc bodies are skipped, so a commit message written
# through `$(cat <<'EOF' … EOF)` is not read as commands, and neither is a heredoc fed to a shell.
set -uo pipefail

[[ ${STODA_RUN_GUARD:-1} == 0 ]] && exit 0

hooks_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd) || exit 0
root=${CLAUDE_PLUGIN_ROOT:-${hooks_dir%/*}}
own_root=${hooks_dir%/*}

input=$(cat 2>/dev/null) || exit 0
jq=$(command -v jq) || exit 0
"$jq" -e 'type == "object" and ((.tool_input // {}) | type == "object")' <<<"$input" >/dev/null 2>&1 || exit 0
cmd=$("$jq" -r '.tool_input.command // "" | strings' <<<"$input" 2>/dev/null) || exit 0
cwd=$("$jq" -r '.cwd // "" | strings' <<<"$input" 2>/dev/null) || exit 0
[[ -n $cmd ]] || exit 0
[[ -n $cwd && -d $cwd ]] || cwd=$PWD
command -v git >/dev/null 2>&1 || exit 0

# The scope marker, read from the repository's own config only.
marked=$(git -C "$cwd" config --local --bool --get stoda.app 2>/dev/null) || exit 0
[[ $marked == true ]] || exit 0
repo_top=$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null) || repo_top=

# Splits a shell command into simple commands, one per output line, words separated by \037 with quotes removed.
# Handles ' " \ ; & | ( ) $( ` newlines, comments and heredoc bodies (skipped). `>&`, `<&` and `&>` are not
# separators. Inside "…", $( and ` start a nested command; the quote resumes after it.
split_commands() {
  printf '%s' "$1" | LC_ALL=C awk '
    BEGIN { RS = "\001" }
    { s = s $0 }
    function endword() { if (inw) { gsub(/\n/, " ", w); words = words (nw ? "\037" : "") w; nw++ } w = ""; inw = 0 }
    function endcmd() { endword(); if (nw) print words; words = ""; nw = 0 }
    END {
      n = length(s); q = ""; depth = 0; nh = 0; inw = 0; w = ""; words = ""; nw = 0
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1); d = substr(s, i + 1, 1)
        if (q == "\047") { if (c == "\047") q = ""; else w = w c; continue }
        if (q == "\"") {
          if (c == "\"") { q = ""; continue }
          if (c == "\\" && (d == "$" || d == "`" || d == "\"" || d == "\\" || d == "\n")) { if (d != "\n") w = w d; i++; continue }
          if (c == "$" && d == "(") { endcmd(); depth++; st[depth] = "("; sq[depth] = "\""; q = ""; i++; continue }
          if (c == "`") { endcmd(); depth++; st[depth] = "`"; sq[depth] = "\""; q = ""; continue }
          w = w c; continue
        }
        if (c == "\\") { if (d != "\n") { w = w d; inw = 1 } i++; continue }
        if (c == "\047" || c == "\"") { q = c; inw = 1; continue }
        if (c == " " || c == "\t") { endword(); continue }
        if (c == "#" && !inw) { while (i < n && substr(s, i + 1, 1) != "\n") i++; continue }
        if (c == "$" && d == "(") { endcmd(); depth++; st[depth] = "("; sq[depth] = ""; i++; continue }
        if (c == "`") {
          endcmd()
          if (depth > 0 && st[depth] == "`") { q = sq[depth]; depth-- } else { depth++; st[depth] = "`"; sq[depth] = "" }
          continue
        }
        if (c == "(") { endcmd(); depth++; st[depth] = "("; sq[depth] = ""; continue }
        if (c == ")") { endcmd(); if (depth > 0) { q = sq[depth]; depth-- } continue }
        if (c == "&" && (p == ">" || p == "<" || d == ">")) { w = w c; inw = 1; p = c; continue }
        if (c == "<" && d == "<" && substr(s, i + 2, 1) != "<") {
          endword(); i += 2
          if (substr(s, i, 1) == "-") i++
          while (substr(s, i, 1) == " " || substr(s, i, 1) == "\t") i++
          dl = ""
          while (i <= n) {
            e = substr(s, i, 1)
            if (e ~ /[ \t\n;&|()<>]/) break
            if (e != "\047" && e != "\"" && e != "\\") dl = dl e
            i++
          }
          i--
          if (dl != "") hd[++nh] = dl
          p = ""; continue
        }
        if (c == ";" || c == "&" || c == "|" || c == "\n") {
          endcmd()
          if (c == "\n" && nh > 0) {
            for (k = 1; k <= nh; k++) {
              while (i < n) {
                j = index(substr(s, i + 1), "\n")
                line = (j ? substr(s, i + 1, j - 1) : substr(s, i + 1))
                i = (j ? i + j : n)
                sub(/^[ \t]+/, "", line)
                if (line == hd[k]) break
              }
            }
            nh = 0
          }
          p = c; continue
        }
        w = w c; inw = 1; p = c
      }
      endcmd()
    }'
}

runner_name() {
  case $1 in
    npm | npx | pnpm | pnpx | yarn | bun | bunx | node | tsx | ts-node | next | vite | prisma | corepack) return 0 ;;
  esac
  return 1
}

# Whether the simple command in "$@" (words, quotes removed) is denied. $depth limits -c/eval rechecks.
simple_denied() {
  local w base sub inner
  # Leading assignments, redirections, keywords and wrappers.
  while (($# > 0)); do
    w=$1
    case $w in
      [A-Za-z_]*=*)
        [[ ${w%%=*} =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || break
        shift; continue ;;
      [0-9]*'>' | [0-9]*'<' | '>' | '>>' | '<' | '&>' | '&>>' | '>&' | [0-9]*'>>' | [0-9]*'>&' | [0-9]*'<&' | '<&')
        shift; (($# > 0)) && shift; continue ;;
      '>'* | '<'* | [0-9]'>'* | [0-9]'<'* | '&>'*) shift; continue ;;
    esac
    # A dependency's executable is denied wherever it stands, before any wrapper is recognised by its name: a package
    # can name a binary env, time or nice.
    [[ $w != *node_modules/.bin/* ]] || return 0
    # A wrapper by path (/usr/bin/env, /usr/bin/sudo) is the wrapper.
    case ${w##*/} in
      '!' | '{' | if | then | do | else | elif | while | until | time | nohup | exec | builtin)
        shift
        while (($# > 0)) && [[ $1 == -* && $1 != -- ]]; do
          [[ $1 == -a ]] && shift
          shift
        done
        continue ;;
      env)
        shift
        while (($# > 0)); do
          case $1 in
            -u | -C | --unset | --chdir) shift; (($# > 0)) && shift ;;
            # The split string is a command line of its own: checked again, with what follows it.
            -S | --split-string) shift; (($# > 0)) || return 1; inner=$1; shift; recheck "$inner${*:+ $*}"; return ;;
            -S*) inner=${1#-S}; shift; recheck "$inner${*:+ $*}"; return ;;
            --split-string=*) inner=${1#--split-string=}; shift; recheck "$inner${*:+ $*}"; return ;;
            -*) shift ;;
            [A-Za-z_]*=*) shift ;;
            *) break ;;
          esac
        done
        continue ;;
      sudo | doas)
        shift
        while (($# > 0)) && [[ $1 == -* ]]; do
          case $1 in
            -u | -g | -C | -h | -p | -U | -r | -t | -T | -D) shift; (($# > 0)) && shift ;;
            --) shift; break ;;
            *) shift ;;
          esac
        done
        continue ;;
      command)
        shift
        while (($# > 0)) && [[ $1 == -* ]]; do
          case $1 in
            -v | -V) return 1 ;;
            *) shift ;;
          esac
        done
        continue ;;
      xargs)
        shift
        while (($# > 0)) && [[ $1 == -* ]]; do
          case $1 in
            -n | -L | -I | -P | -s | -E | -d | -a | -J | -R | -S) shift; (($# > 0)) && shift ;;
            *) shift ;;
          esac
        done
        continue ;;
      nice)
        shift
        while (($# > 0)) && [[ $1 == -* ]]; do
          [[ $1 == -n ]] && shift
          shift
        done
        continue ;;
      timeout | gtimeout)
        shift
        while (($# > 0)) && [[ $1 == -* ]]; do
          case $1 in
            -s | -k | --signal | --kill-after) shift; (($# > 0)) && shift ;;
            *) shift ;;
          esac
        done
        (($# > 0)) && shift
        continue ;;
    esac
    break
  done
  (($# > 0)) || return 1
  w=$1

  # The plugin's own scripts. The first two patterns are the literal, unexpanded variable.
  # shellcheck disable=SC2016
  case $w in
    '${CLAUDE_PLUGIN_ROOT}/scripts/'* | '$CLAUDE_PLUGIN_ROOT/scripts/'* | "$root/scripts/"* | "$own_root/scripts/"*)
      return 1 ;;
  esac

  base=${w##*/}
  shift

  if runner_name "$base" || [[ $w == *node_modules/.bin/* ]]; then
    trusted_runner "$w" && version_query "$@" && return 1
    return 0
  fi

  case $base in
    docker-compose) compose_denied "$@"; return ;;
    docker) docker_denied "$@"; return ;;
    bash | sh | zsh | dash | ksh)
      while (($# > 0)); do
        case $1 in
          -c | -[a-zA-Z]*c | -c[a-zA-Z]*)
            shift
            (($# > 0)) || return 1
            inner=$1
            recheck "$inner"
            return ;;
          -o | +o) shift; (($# > 0)) && shift ;;
          -* | +*) shift ;;
          *) return 1 ;;
        esac
      done
      return 1 ;;
    eval)
      recheck "$*"
      return ;;
  esac
  return 1
}

# Whether runner word $1 is one the app's code can't have put there: a bare name (found on PATH), or an absolute
# path outside node_modules and outside the hook's repository.
trusted_runner() {
  local dir
  [[ $1 != */* ]] && return 0
  [[ $1 == /* && $1 != *node_modules/* ]] || return 1
  [[ -n ${repo_top:-} ]] || return 0
  dir=$(cd "${1%/*}" 2>/dev/null && pwd -P) || dir=${1%/*}
  [[ $dir != "$repo_top" && $dir != "$repo_top"/* ]]
}

# Whether the arguments in "$@" are exactly one version flag, redirections aside (`node --version > v.txt`).
version_query() {
  local -a rest=()
  while (($# > 0)); do
    case $1 in
      [0-9]*'>' | [0-9]*'<' | '>' | '>>' | '<' | '&>' | '&>>' | '>&' | [0-9]*'>>' | [0-9]*'>&' | [0-9]*'<&' | '<&')
        shift; (($# > 0)) && shift; continue ;;
      '>'* | '<'* | [0-9]'>'* | [0-9]'<'* | '&>'*) shift; continue ;;
    esac
    rest+=("$1")
    shift
  done
  ((${#rest[@]} == 1)) || return 1
  case ${rest[0]} in --version | -v | -V) return 0 ;; esac
  return 1
}

# A docker-compose / docker compose verb list: ps, ls, version and help are queries.
compose_denied() {
  while (($# > 0)); do
    case $1 in
      -f | --file | -p | --project-name | --env-file | --profile | --project-directory | --ansi | --progress | --parallel)
        shift; (($# > 0)) && shift ;;
      -*) shift ;;
      ps | ls | version | help) return 1 ;;
      *) return 0 ;;
    esac
  done
  return 1
}

docker_denied() {
  while (($# > 0)); do
    case $1 in
      -c | --context | -H | --host | --config | -l | --log-level | --tlscacert | --tlscert | --tlskey) shift; (($# > 0)) && shift ;;
      -*) shift ;;
      *) break ;;
    esac
  done
  (($# > 0)) || return 1
  sub=$1
  shift
  case $sub in
    compose) compose_denied "$@"; return ;;
    run | build) return 0 ;;
    buildx | builder)
      while (($# > 0)) && [[ $1 == -* ]]; do shift; done
      case ${1:-} in build | b | bake) return 0 ;; esac
      return 1 ;;
    container)
      case ${1:-} in run | create) return 0 ;; esac
      return 1 ;;
    image)
      case ${1:-} in build) return 0 ;; esac
      return 1 ;;
  esac
  return 1
}

depth=0
recheck() {
  ((depth < 4)) || return 1
  depth=$((depth + 1))
  command_denied "$1"
  local r=$?
  depth=$((depth - 1))
  return $r
}

command_denied() {
  local line
  local -a words
  while IFS= read -r line; do
    IFS=$'\037' read -r -a words <<<"$line"
    ((${#words[@]} > 0)) || continue
    simple_denied "${words[@]}" && return 0
  done <<<"$(split_commands "$1")"
  return 1
}

command_denied "$cmd" || exit 0

run=$root/scripts/app-run.sh
reason="Stoda runs this app only in its own container, so the app's code never runs on this computer, and it does not use the repository's own docker-compose.yml, Dockerfile or other Compose files. Don't run npm, node, npx, the app's tools or docker compose/run/build here. Instead: /stoda:start runs the app, /stoda:logs shows its logs, /stoda:restart restarts it after you add a package. To run a command inside the app's container, use '$run' npm <args> (for example '$run' npm install zod) or '$run' exec <args>. Version checks such as node --version are allowed."
# shellcheck disable=SC2016 # jq's $r, not the shell's
"$jq" -cn --arg r "$reason" \
  '{hookSpecificOutput: {hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: $r}}'
exit 0
