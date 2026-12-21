#!/usr/bin/env bash
# Checks every environment variable the app's code reads under src/ (not src/generated/) against .env.example and
# .env, printing names and places only, never a value. One line per finding, sorted:
#   missing-example NAME       no `NAME=` line in .env.example (a commented-out `# NAME=` counts as declared)
#   empty NAME                 a required NAME has no value in .env (env-has-value.sh's rules) or in the dev
#                              service's `environment:` in docker-compose.yml
#   invalid NAME               a required NAME's .env line is one Docker Compose can't read
#   untrimmed NAME <file>:<n>  an optional secret read without .trim()
#   in-compose NAME            a key (see optional secret below) written into docker-compose.yml, which is saved
#   public NAME                a NEXT_PUBLIC_ name, and no other finding for it: `next build` fixes its value into the
#                              page and Stoda's build has no .env, so the deployed page gets nothing, and a key there
#                              is sent to every visitor
#   dynamic <file>:<n>         a note, not a failure: process.env read by a computed name, or spread with `...`
# then `ok` when there was no failure. Exit 0 either way, unless it could not run (exit 2).
# A read is `process.env.NAME`, `process.env?.NAME`, `process.env["NAME"]` or a name destructured from process.env
# (`const { A, B: b } = process.env`). Comment lines and trailing `//` comments are skipped, and so are writes
# (`process.env.NAME = …`, `delete process.env.NAME`).
# Required: in a file that reads NAME, a `throw` statement (up to its closing paren or `;`, at most 6 lines) names
# NAME and says "required", "missing", "not set" or "must be set" (the template's convention is
# `if (!x) throw new Error('X is required')`).
# Optional secret: not required, and its name holds KEY, SECRET, TOKEN, PASSWORD, PASSWD, PWD or CREDENTIAL(S) as a
# word. It passes when every read has .trim() on the same line, or is assigned to a variable that the same file
# trims (`x.trim()` or `x?.trim()`). A switched-off optional secret ships as one space, which only .trim() turns
# back into "off". NODE_ENV and NEXT_RUNTIME are set by Next.js, never by the app, so they are not checked.
# With `names`, prints instead every name read, one per line, sorted, and nothing else.
# Usage: env-inventory.sh [names]
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
# shellcheck source=save-lib.sh source-path=SCRIPTDIR
source "$scripts/save-lib.sh"
# shellcheck source=env-lib.sh source-path=SCRIPTDIR
source "$scripts/env-lib.sh"

mode=${1:-check}
[[ "$mode" =~ ^(check|names)$ ]] || { echo "usage: env-inventory.sh [names]"; exit 2; }
[[ -d src ]] || { echo "error no src folder here"; exit 2; }

# One tab-separated record per finding:
#   read NAME <file> <line> <trimmed 0|1> <variable or empty>
#   dynamic <file> <line>
#   throw <file> <statement text>
scan() {
  awk '
    # The line without a trailing // comment, best effort: quotes are tracked, regex literals are not.
    function code(s,    i, c, q) {
      q = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q != "") {
          if (c == "\\") { i++; continue }
          if (c == q) q = ""
        } else if (c == "\"" || c == "\047" || c == "`") {
          q = c
        } else if (c == "/" && substr(s, i + 1, 1) == "/") {
          return substr(s, 1, i - 1)
        }
      }
      return s
    }
    function flush_throw() {
      if (in_throw) print "throw\t" file "\t" throw_text
      in_throw = 0
    }
    # Adds text t to the open throw statement; closes it at depth 0 after a paren, at a ;, or after 6 lines.
    function add_throw(t,    i, c) {
      throw_text = throw_text " " t
      throw_lines++
      for (i = 1; i <= length(t); i++) {
        c = substr(t, i, 1)
        if (c == "(") { depth++; opened = 1 }
        else if (c == ")") { depth--; if (opened && depth <= 0) { flush_throw(); return } }
        else if (c == ";") { flush_throw(); return }
      }
      if (throw_lines >= 6) flush_throw()
    }
    # Prints a read for each name in a destructuring pattern (the text between { and }).
    function destructured(pattern, line,    n, items, i, item, key, var) {
      n = split(pattern, items, ",")
      for (i = 1; i <= n; i++) {
        item = items[i]
        gsub(/^[ \t]+|[ \t]+$/, "", item)
        if (item == "") continue
        if (item ~ /^\.\.\./) { print "dynamic\t" file "\t" line; continue }
        key = item; sub(/[ \t]*[:=].*$/, "", key)
        var = key
        if (item ~ /^[A-Za-z_$][A-Za-z0-9_$]*[ \t]*:/) { var = item; sub(/^[^:]*:[ \t]*/, "", var); sub(/[ \t]*=.*$/, "", var) }
        if (key ~ /^[A-Z_][A-Z0-9_]*$/) print "read\t" key "\t" file "\t" line "\t0\t" (var ~ /^[A-Za-z_][A-Za-z0-9_]*$/ ? var : "")
        else print "dynamic\t" file "\t" line
      }
    }
    FNR == 1 { flush_throw(); file = FILENAME; delete buf }
    {
      raw = $0
      sub(/\r$/, "", raw)
      if (raw ~ /^[ \t]*(\/\/|\/\*|\*)/) { buf[FNR] = ""; next }
      line = code(raw)
      buf[FNR] = line
      if (in_throw) add_throw(line)
      else if (match(line, /(^|[^A-Za-z0-9_$])throw([^A-Za-z0-9_$]|$)/)) {
        in_throw = 1; throw_text = ""; throw_lines = 0; depth = 0; opened = 0
        add_throw(substr(line, RSTART))
      }
      rest = line
      while ((at = index(rest, "process.env")) > 0) {
        before = substr(rest, 1, at - 1)
        rest = substr(rest, at + 11)
        if (match(rest, /^\??\.[A-Z_][A-Z0-9_]*/)) {
          name = substr(rest, 1, RLENGTH); sub(/^\??\./, "", name)
        } else if (match(rest, /^\[[ \t]*["\047`][A-Z_][A-Z0-9_]*["\047`][ \t]*\]/)) {
          name = substr(rest, 2, RLENGTH - 2); gsub(/[ \t"\047`]/, "", name)
        } else if (before ~ /\}[ \t]*=[ \t]*$/) {
          pattern = before; sub(/\}[ \t]*=[ \t]*$/, "", pattern)
          for (back = FNR - 1; index(pattern, "{") == 0 && back > 0 && back >= FNR - 20; back--) pattern = buf[back] " " pattern
          if (index(pattern, "{") == 0) { print "dynamic\t" file "\t" FNR; continue }
          sub(/^.*\{/, "", pattern)
          destructured(pattern, FNR)
          continue
        } else {
          print "dynamic\t" file "\t" FNR
          continue
        }
        after = substr(rest, RLENGTH + 1)
        if (after ~ /^[ \t]*=([^=]|$)/ || before ~ /delete[ \t]+$/) { rest = after; continue }
        trimmed = (after ~ /^[ \t]*[!?]?\.trim\(\)/ || after ~ /^[ \t]*(\|\||\?\?)[ \t]*(""|\047\047|``)[ \t]*\)[ \t]*\.trim\(\)/)
        var = ""
        if (match(before, /(const|let|var)[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*=[ \t]*$/)) {
          var = substr(before, RSTART); sub(/^(const|let|var)[ \t]+/, "", var); sub(/[ \t]*=[ \t]*$/, "", var)
        }
        print "read\t" name "\t" file "\t" FNR "\t" trimmed "\t" var
        rest = after
      }
    }
    END { flush_throw() }
  ' "$@"
}

# Is NAME ($1) declared in .env.example, as `NAME=`, `export NAME=`, `NAME: …` or a commented-out `# NAME=`?
declared() {
  [[ -f .env.example ]] || return 1
  awk -v name="$1" '
    { sub(/\r$/, ""); sub(/^[ \t]*(#[ \t]*)?/, ""); sub(/^export[ \t]+/, "") }
    index($0, name) == 1 && substr($0, length(name) + 1) ~ /^[ \t]*[=:]/ { found = 1; exit }
    END { exit !found }
  ' < .env.example
}

files=()
while IFS= read -r -d '' path; do
  # A tab or newline in a path would split its records; such a file is left out.
  [[ "$path" != *[[:cntrl:]]* ]] && files+=("$path")
done < <(find src -path src/generated -prune -o -type f \
  \( -name '*.ts' -o -name '*.tsx' -o -name '*.js' -o -name '*.jsx' -o -name '*.mjs' -o -name '*.cjs' \) -print0 | sort -z)
records=
if (( ${#files[@]} > 0 )); then records=$(scan "${files[@]}" 2>/dev/null); fi

throws=$(awk -F'\t' '$1 == "throw" && tolower($3) ~ /required|missing|not set|must be set/ { print $2 "\t" $3 }' <<< "$records")
reads=$(awk -F'\t' '$1 == "read" && $2 != "NODE_ENV" && $2 != "NEXT_RUNTIME"' <<< "$records")
names=$(cut -f2 <<< "$reads" | sed '/^$/d' | sort -u)
if [[ "$mode" == names ]]; then
  [[ -z "$names" ]] || echo "$names"
  exit 0
fi
from_compose=$(compose_env | cut -f1)
secret_name='(^|_)(KEY|SECRET|TOKEN|PASSWORD|PASSWD|PWD|CREDENTIALS?)(_|$)'

# Does a throw statement in a file that reads NAME ($1) name it?
required() {
  local file
  while IFS= read -r file; do
    if awk -F'\t' -v f="$file" '$1 == f { print $2 }' <<< "$throws" \
      | grep -qE "(^|[^A-Za-z0-9_])$1([^A-Za-z0-9_]|$)"; then
      return 0
    fi
  done < <(awk -F'\t' -v n="$1" '$2 == n { print $3 }' <<< "$reads" | sort -u)
  return 1
}

findings=$(
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    if [[ "$name" == NEXT_PUBLIC_* ]]; then echo "public $name"; continue; fi
    declared "$name" || echo "missing-example $name"
    [[ ! "$name" =~ $secret_name ]] || ! grep -qxF "$name" <<< "$from_compose" || echo "in-compose $name"
    if required "$name"; then
      verdict=$("$scripts/env-has-value.sh" "$name" 2>/dev/null) || true
      case $verdict in
        (empty) grep -qxF "$name" <<< "$from_compose" || echo "empty $name" ;;
        (invalid) echo "invalid $name" ;;
      esac
    elif [[ "$name" =~ $secret_name ]]; then
      awk -F'\t' -v n="$name" '$2 == n && $5 == 0 { print $3 "\t" $4 "\t" $6 }' <<< "$reads" \
        | while IFS=$'\t' read -r file line var; do
          if [[ -n "$var" ]] && grep -qE "(^|[^A-Za-z0-9_\$])${var}(\\?)?\\.trim\\(\\)" < "$file"; then continue; fi
          echo "untrimmed $name $(printable "$file"):$line"
        done
    fi
  done <<< "$names"
)
notes=$(awk -F'\t' '$1 == "dynamic" { print $2 "\t" $3 }' <<< "$records" | sort -u -t$'\t' -k1,1 -k2,2n \
  | while IFS=$'\t' read -r file line; do echo "dynamic $(printable "$file"):$line"; done)

[[ -z "$findings" ]] || sort -u <<< "$findings"
[[ -z "$notes" ]] || echo "$notes"
[[ -n "$findings" ]] || echo ok
