#!/usr/bin/env bash
# Will Aegis accept this repository? Answers before a push, from Aegis's own contract rules (the verbatim copies in
# scripts/contract/) and package.json, with no Docker, no network and nothing run from the app's folder: package.json
# and the app's files are read as data only (jq, grep, find), never with npm or node.
#
# Output: one row per rule, one line each, then a summary line:
#   <pass|warn|fail> <rule-id> <one-line text, with the fix for a warn or fail>
#   result <pass|warn|fail>
# The summary is the worst row: fail if any row failed, else warn if any row warned, else pass.
# Rows, in this order (rows marked * appear only when they apply):
#   package     package.json parses and has a `build` script (Aegis runs `npm install`, then `npm run build`)
#   output      what Aegis will deploy: a Next.js server (warn on output: 'export'), SvelteKit 2 (Stoda supplies the
#               adapter), SvelteKit 3+ (needs @sveltejs/adapter-node imported in the Vite config, outside a comment),
#               anything else warn: Aegis also deploys any build that writes dist/index.html or build/index.html,
#               framework or not, which only running the build shows
#   database    Aegis's detect_database_need verdict; `needed` needs scripts["stoda:boot"]
#   health      Aegis checks / on every app (it must not answer 5xx); a database app with no /api/health route warns,
#               since Aegis asks for one only when the repository's Stoda record declares its own database endpoint
#   jobs        stoda.jobs, when declared, is a JSON array under 16 KB
#   dockerfile* a Dockerfile (Aegis ignores it), naming the system packages it installs
#   compose*    a docker-compose.yml / compose.yml (Aegis ignores it)
#   app-json*   an app.json (Aegis ignores it)
#   engines*    engines.node admits no Node 22 (Aegis runs the app on Node 22)
#   lockfile*   a lockfile other than package-lock.json (Aegis runs npm install)
#   workspaces* package.json declares workspaces
#   viewer      the app reads X-Stoda-Viewer-Email or Cf-Access-Authenticated-User-Email; warn when it reads
#               neither and has its own sign-in
# Exit: 0 when the result is pass or warn, 1 when it is fail, 2 when given an argument (it takes none), 6 outside an
# app (app-root.sh's require_app prints the probe's verdict and the lines to relay, ending in Next:).
# Usage: deploy-check.sh
set -euo pipefail
# shellcheck source=app-root.sh source-path=SCRIPTDIR
source "${BASH_SOURCE[0]%/*}/app-root.sh"

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if (( $# > 0 )); then
  echo "usage: deploy-check.sh   (it takes no arguments)"
  exit 2
fi
require_app
export LC_ALL=C

worst=pass
row() {
  case "$1" in
    fail) worst=fail ;;
    warn) [[ "$worst" == fail ]] || worst=warn ;;
  esac
  # One line per row, whatever a file name or a package.json value holds.
  printf '%s %s %s\n' "$1" "$2" "$(printf '%s' "$3" | tr '\n\r\t' '   ')"
}

# True when package.json declares $1 as a dependency or devDependency.
declares() {
  jq -e --arg d "$1" '((.dependencies // {}) | type == "object" and has($d))
    or ((.devDependencies // {}) | type == "object" and has($d))' package.json >/dev/null 2>&1
}

# Runs shell code $2 after sourcing contract script $1, in a plain sh, as Aegis runs it: sourced into this bash script
# under errexit and pipefail, its `| grep -q` pipelines fail (the upstream command gets SIGPIPE) and a schema-only
# Prisma app reads as indeterminate instead of needed.
contract() {
  sh -c '. "$1"; eval "$2"' sh "$scripts/contract/$1" "$2" 2>/dev/null
}

# The first of the given paths that is a regular file (not a symlink); returns 1 when none is.
first_file() {
  local f
  for f in "$@"; do
    if [[ -f "$f" && ! -L "$f" ]]; then printf '%s' "$f"; return 0; fi
  done
  return 1
}

# A file name as a row shows it: anything but plain path characters becomes `?`.
shown() { printf '%s' "$1" | tr -c 'A-Za-z0-9._/+@-' '?'; }

# True when any of the given files exists (regular, not a symlink) and matches extended regex $1.
config_matches() {
  local pattern=$1 f
  shift
  for f in "$@"; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    grep -Eq "$pattern" "$f" && return 0
  done
  return 1
}

# ---- package: package.json parses and has a build script -------------------------------------------------------
# require_app already proved package.json is one JSON object.
# Only a string is a script npm can run: "build": {} or 1 is none.
build=$(jq -r '(.scripts // {}) | if type == "object" and (.build | type) == "string" then .build else "" end' package.json)
if [[ "$build" =~ [^[:space:]] ]]; then
  row pass package "package.json reads, and it has a build script (Aegis runs npm install, then npm run build)"
else
  row fail package "package.json has no build script, so Aegis can't build the app. Fix: add \"build\" to its \"scripts\" (for Next.js \"next build\", for Vite or SvelteKit \"vite build\")"
fi

# ---- output: what Aegis will deploy ----------------------------------------------------------------------------
# Aegis decides the output after `npm run build` (detect_output.sh's detect_build_output), so before a build this row
# predicts it. The framework predicates run from the contract copy itself: is_next_app, is_sveltekit_app and
# sveltekit_3_or_later (with SVELTEKIT_MAJOR set). The rest mirrors these lines:
#   - detect_output.sh detect_build_output's order: SvelteKit 3+ first (never when Next is declared), then the static
#     conventions dist/index.html and build/index.html, then detect_next (out/index.html for an export, .next/ for a
#     server); a build it can't classify is unsupported;
#   - its SvelteKit 3 refusal, whose ERROR text ($kit3_error) the SvelteKit 3 rows quote word for word;
#   - build_server_artifact.sh's prepare_server_config: Stoda supplies adapter-node only for SvelteKit 2, and
#     "SvelteKit 3 reads no svelte.config.*", so only the Vite config sets a SvelteKit 3 adapter.
# Aegis reads SVELTEKIT_MAJOR from the installed @sveltejs/kit (record_framework, after npm install). Here it comes from
# package-lock.json, else node_modules (read as data), else the first number of package.json's declared range.
kit3_error="SvelteKit 3 build produced no server: set adapter to @sveltejs/adapter-node in the sveltekit({...}) call in your Vite config. Stoda supplies the adapter only for SvelteKit 2."
is_next=; if contract detect_output.sh is_next_app; then is_next=1; fi
is_kit=; if contract detect_output.sh is_sveltekit_app; then is_kit=1; fi
vite_configs=(vite.config.js vite.config.ts vite.config.mjs vite.config.mts vite.config.cjs vite.config.cts)
svelte_configs=(svelte.config.js svelte.config.ts svelte.config.mjs svelte.config.cjs)

kit_major() {
  local v=
  if [[ -f package-lock.json && ! -L package-lock.json ]]; then
    v=$(jq -r '((.packages // {})["node_modules/@sveltejs/kit"].version // (.dependencies // {})["@sveltejs/kit"].version // "") | strings' \
      package-lock.json 2>/dev/null || true)
  fi
  if [[ -z "$v" && -f node_modules/@sveltejs/kit/package.json && ! -L node_modules/@sveltejs/kit/package.json ]]; then
    v=$(jq -r '(.version // "") | strings' node_modules/@sveltejs/kit/package.json 2>/dev/null || true)
  fi
  if [[ -z "$v" ]]; then
    v=$(jq -r '((.dependencies // {})["@sveltejs/kit"] // (.devDependencies // {})["@sveltejs/kit"] // "") | strings' \
      package.json 2>/dev/null || true)
  fi
  # 2 for "2.5.0", "^2.5.0" and ">=2 <3"; nothing for "latest", "*" or a git URL.
  if [[ "$v" =~ ^[^0-9]*([0-9]{1,3})(\.|$|[^0-9]) ]]; then printf '%s' "${BASH_REMATCH[1]}"; fi
}

# Whether one of files "${@:2}" imports @sveltejs/<$1> (an import ... from, a require( or an import( of it) in its
# code: block comments and // comments are removed and each statement (split at ; and line ends) is read on its own,
# so the name in a comment is no import and two imports on one line are two. It can't tell an unused import from a
# used one; callers treat a name it doesn't find imported but that is there (mentioned) as unknown, never as absent.
imports() {
  local name=$1 f
  shift
  for f in "$@"; do
    [[ -f "$f" && ! -L "$f" ]] || continue
    awk 'BEGIN { RS = "\001" } { gsub(/\/\*([^*]|\*+[^*\/])*\*+\//, ""); print }' "$f" 2>/dev/null \
      | sed -E 's#(^|[[:space:]])//.*##' | tr ';' '\n' \
      | grep -E "(from[[:space:]]*['\"]@sveltejs/${name}['\"]|(require|import)[[:space:]]*\\([[:space:]]*['\"]@sveltejs/${name}['\"])" > /dev/null \
      && return 0
  done
  return 1
}

if [[ -n "$is_next" ]]; then
  next_config=$(first_file next.config.js next.config.mjs next.config.ts next.config.cjs next.config.mts || true)
  if [[ -n "$next_config" ]] && grep -Eq "output[\"']?[[:space:]]*:[[:space:]]*[\"'\`]export[\"'\`]" "$next_config"; then
    row warn output "Next.js with output: 'export' in $next_config: Aegis deploys it as a static site (out/), with no API routes, server pages or viewer headers. Fix: remove output: 'export' unless the app is meant to be static"
  else
    row pass output "Next.js app: Aegis builds and runs it as a server (it sets output: 'standalone' itself)"
  fi
elif [[ -n "$is_kit" ]]; then
  major=$(kit_major)
  if [[ -z "$major" ]]; then
    row warn output "SvelteKit app whose version can't be read from package.json; Stoda supplies the adapter for SvelteKit 2 only. Fix: give @sveltejs/kit a version range such as \"^2.0.0\""
  elif ! contract detect_output.sh "SVELTEKIT_MAJOR=$major; sveltekit_3_or_later"; then
    row pass output "SvelteKit $major app: Stoda supplies @sveltejs/adapter-node when it builds"
  else
    server_code=
    if [[ -d src/routes && ! -L src/routes ]]; then
      server_code=$(find src/routes -type f \( -name '+server.*' -o -name '+page.server.*' -o -name '+layout.server.*' \) 2>/dev/null || true)
      server_code=${server_code%%$'\n'*}
    fi
    [[ -n "$server_code" ]] || server_code=$(first_file src/hooks.server.js src/hooks.server.ts || true)
    if imports adapter-node "${vite_configs[@]}"; then
      row pass output "SvelteKit $major app with @sveltejs/adapter-node in its Vite config: Aegis deploys its server"
    elif config_matches '@sveltejs/adapter-node' "${vite_configs[@]}"; then
      row warn output "SvelteKit $major app whose Vite config names @sveltejs/adapter-node, but not in an import I can read (in a comment, say), so I can't tell whether it uses it. $kit3_error"
    elif [[ -n "$server_code" ]] && imports 'adapter-(static|auto)' "${vite_configs[@]}" "${svelte_configs[@]}"; then
      row fail output "SvelteKit $major with adapter-static or adapter-auto and server code ($(shown "$server_code")): Aegis refuses the build. $kit3_error"
    elif config_matches '@sveltejs/adapter-node' "${svelte_configs[@]}"; then
      row warn output "SvelteKit $major sets adapter-node in svelte.config, which SvelteKit 3 doesn't read. $kit3_error"
    else
      row warn output "SvelteKit $major with no @sveltejs/adapter-node in its Vite config: Aegis refuses a SvelteKit 3 build without build/index.js. $kit3_error"
    fi
  fi
elif declares vite || declares react-scripts || declares astro || declares parcel || declares @vue/cli-service; then
  row warn output "Looks like a static site: Aegis deploys it only if npm run build writes dist/index.html or build/index.html, which can't be known before a build. Fix: make sure the build writes one of them"
else
  # Aegis takes any build that writes dist/index.html or build/index.html, framework or not: only the build shows it.
  row warn output "Not Next.js or SvelteKit: Aegis deploys this app only if npm run build writes dist/index.html or build/index.html (a static site), which can't be known before a build. Fix: make sure the build writes one of them, or build the app with Next.js or SvelteKit"
fi

# ---- database: Aegis's detect_database_need --------------------------------------------------------------------
database_need=$("$scripts/database-need.sh") || database_need="indeterminate detection_failed"
read -r database_need database_reason <<< "$database_need" || true
# build_server_artifact.sh's boot_command_b64: a blank stoda:boot declares nothing; "scripts" that isn't an object
# can't be read and fails the build.
boot=$(jq -r '(.scripts // {}) | if type == "object" then (.["stoda:boot"] // "" | tostring) else "" end' package.json)
scripts_type=$(jq -r '(.scripts // {}) | type' package.json)
boot_missing='database app declares no scripts["stoda:boot"]: add "stoda:boot": "prisma migrate deploy" to package.json ("true" if migrated outside Stoda), or "database": "none" to its "stoda" block if no database'
case "$database_need" in
  needed)
    if [[ "$scripts_type" != object ]]; then
      row fail database "boot command could not be read: \"scripts\" in package.json isn't an object. Fix: make \"scripts\" an object with a \"stoda:boot\" entry"
    elif [[ "$boot" =~ [^[:space:]] ]]; then
      row pass database "Needs a PostgreSQL database; Aegis runs scripts[\"stoda:boot\"] before the app starts"
    else
      row fail database "$boot_missing"
    fi
    ;;
  not_needed)
    if jq -e '.stoda.database == "none"' package.json >/dev/null 2>&1; then
      row pass database "No database: package.json says \"stoda\": {\"database\": \"none\"}, which Aegis takes over anything it detects"
    else
      row pass database "No database: Aegis finds no PostgreSQL database declared (by Prisma, Drizzle or node-pg-migrate)"
    fi
    ;;
  *)
    case "$database_reason" in
      conflicting_engine_evidence) why="the app declares PostgreSQL and another database engine at once. Fix: remove the one it doesn't use" ;;
      prisma_schema_unreadable) why="the app uses Prisma but Aegis can't read a database provider from its schema (prisma/, or the path in package.json's \"prisma\".\"schema\"). Fix: set provider = \"postgresql\" in the schema's datasource block, or add \"database\": \"none\" to package.json's \"stoda\" block" ;;
      drizzle_driver_unknown) why="the app uses Drizzle but declares no database driver Aegis knows (pg, postgres, @neondatabase/serverless, mysql2 or better-sqlite3). Fix: add the driver it uses, or add \"database\": \"none\" to package.json's \"stoda\" block" ;;
      *) why="package.json can't be read. Fix: make package.json one valid JSON object" ;;
    esac
    row fail database "Aegis can't tell whether the app needs a database (indeterminate${database_reason:+ $database_reason}): $why"
    ;;
esac

# ---- health ----------------------------------------------------------------------------------------------------
# Aegis's default health gate, as app-run.sh's health wait mirrors it: / answering 200-499 with no viewer, for every
# app. Aegis asks /api/health (200-399) only of a repository whose Stoda record declares its own database endpoint,
# which can't be read from the app's files: a database app without the route warns, it doesn't fail (ADR-035 Decision 3).
if [[ "$database_need" == needed ]]; then
  health=$(first_file app/api/health/route.{ts,js,tsx,jsx,mjs} src/app/api/health/route.{ts,js,tsx,jsx,mjs} \
    src/routes/api/health/+server.{ts,js} pages/api/health.{ts,js} src/pages/api/health.{ts,js} \
    pages/api/health/index.{ts,js} src/pages/api/health/index.{ts,js} || true)
  if [[ -n "$health" ]]; then
    row pass health "Aegis checks the home page: / must not answer with a server error (5xx) to a visitor who isn't signed in. The app also has a health page at /api/health ($health), which must answer 200 once the database is reachable"
  else
    if [[ -n "$is_kit" ]]; then where=src/routes/api/health/+server.ts
    elif [[ -d src/app ]]; then where=src/app/api/health/route.ts
    else where=app/api/health/route.ts; fi
    row warn health "Aegis checks the home page, /, and this database app has no /api/health page, which Aegis requires only when the repository's Stoda record declares its own database endpoint. Fix: add $where answering 200 with {\"status\": \"ok\"}"
  fi
else
  row pass health "No database. Aegis checks the home page: / must not answer with a server error (5xx) to a visitor who isn't signed in"
fi

# ---- jobs: stoda.jobs ------------------------------------------------------------------------------------------
# Mirrors build_server_artifact.sh's jobs_declaration_b64, whose refusal texts these start with: unreadable, not an
# array, over 16 KB (16384 bytes of compact JSON). Every other job rule belongs to Aegis's publish step.
if ! jobs=$(jq -c '.stoda.jobs | select(. != null and . != [])' package.json 2>/dev/null); then
  row fail jobs "job declaration could not be read. Fix: make \"stoda\" in package.json an object whose \"jobs\" is a JSON array"
elif [[ -z "$jobs" ]]; then
  row pass jobs "No scheduled jobs declared (stoda.jobs)"
elif [[ "$jobs" != "["* ]]; then
  row fail jobs "stoda.jobs in package.json must be a JSON array. Fix: write the jobs as a list, [ {...}, {...} ]"
elif (( $(printf '%s' "$jobs" | wc -c) > 16384 )); then
  row fail jobs "stoda.jobs in package.json is over 16 KB. Fix: shorten the job list, or move long commands into a script under jobs/"
else
  row pass jobs "stoda.jobs is a JSON array under 16 KB"
fi

# ---- things Aegis ignores --------------------------------------------------------------------------------------
# The system packages Dockerfile $1 installs: the words after `apt-get install`, `apt install` or `apk add` that are
# not options, continuation lines joined, version pins dropped, each named once.
docker_packages() {
  awk '
    { sub(/\r$/, "") }
    /\\$/ { sub(/\\$/, ""); buf = buf $0 " "; next }
    { print buf $0; buf = "" }
    END { if (buf != "") print buf }
  ' "$1" | awk '
    {
      n = split($0, w, /[[:space:]]+/); on = 0; prev = ""
      for (i = 1; i <= n; i++) {
        t = w[i]; stop = 0
        if (t == "&&" || t == "||" || t == ";" || t == "|") { on = 0; prev = t; continue }
        if (t ~ /;$/) { sub(/;$/, "", t); stop = 1 }
        if (on && t != "" && t !~ /^-/ && t ~ /^[A-Za-z0-9][A-Za-z0-9.+_:=-]*$/) { sub(/[=:].*$/, "", t); print t }
        if ((prev == "apt-get" || prev == "apt") && t == "install") on = 1
        if (prev == "apk" && t == "add") on = 1
        if (stop) on = 0
        prev = t
      }
    }
  ' | awk '!seen[$0]++' | tr '\n' ' '
}

dockerfile=$(first_file Dockerfile dockerfile || true)
if [[ -n "$dockerfile" ]]; then
  packages=$(docker_packages "$dockerfile")
  packages=${packages% }
  if [[ -n "$packages" ]]; then
    row warn dockerfile "Aegis doesn't use the Dockerfile, so the deployed app won't have the system packages it installs: $packages. Fix: drop what the app doesn't need, or use an npm package instead"
  else
    row warn dockerfile "Aegis doesn't use the Dockerfile: nothing it sets up (its start command, settings or files) happens when Stoda deploys. Fix: nothing, unless the app relies on it"
  fi
fi
compose=$(first_file docker-compose.yml docker-compose.yaml compose.yml compose.yaml || true)
if [[ -n "$compose" ]]; then
  row warn compose "Aegis doesn't use $compose: its services (a cache, a queue, a database) don't exist when Stoda deploys, which supplies only a PostgreSQL database. Fix: nothing, unless the app needs another service"
fi
if first_file app.json >/dev/null; then
  row warn app-json "Aegis doesn't read app.json; the app's name and settings come from package.json. Fix: nothing, it can stay or go"
fi

# -1, 0 or 1: version $1 against version $2 (both M.m.p).
vcmp() {
  local -a a b
  local i
  IFS=. read -ra a <<< "$1"
  IFS=. read -ra b <<< "$2"
  for i in 0 1 2; do
    if (( a[i] < b[i] )); then echo -1; return; fi
    if (( a[i] > b[i] )); then echo 1; return; fi
  done
  echo 0
}

# The primitive comparators ("<op> M.m.p", one per line) of one npm range token; `bad` for one it can't read.
expand_comparator() {
  local t=$1 op='' M m p parts=3
  case "$t" in
    "" | "*" | x | X) return 0 ;;
    ">="*) op=">="; t=${t#>=} ;;
    "<="*) op="<="; t=${t#<=} ;;
    ">"*) op=">"; t=${t#>} ;;
    "<"*) op="<"; t=${t#<} ;;
    "^"*) op="^"; t=${t#^} ;;
    "~"*) op="~"; t=${t#\~} ;;
    "="*) op="="; t=${t#=} ;;
  esac
  IFS=. read -r M m p <<< "$t"
  if [[ "$M" == x || "$M" == X || "$M" == "*" ]]; then return 0; fi
  [[ "$M" =~ ^[0-9]{1,4}$ ]] || { echo bad; return 0; }
  if [[ -z "$m" || "$m" == x || "$m" == X || "$m" == "*" ]]; then parts=1; m=0; p=0
  elif [[ -z "$p" || "$p" == x || "$p" == X || "$p" == "*" ]]; then parts=2; p=0; fi
  [[ "$m" =~ ^[0-9]{1,4}$ && "$p" =~ ^[0-9]{1,4}$ ]] || { echo bad; return 0; }
  case "$op" in
    "" | "=")
      if (( parts == 1 )); then printf '>= %s.0.0\n< %s.0.0\n' "$M" "$((M + 1))"
      elif (( parts == 2 )); then printf '>= %s.%s.0\n< %s.%s.0\n' "$M" "$m" "$M" "$((m + 1))"
      else echo "= $M.$m.$p"; fi ;;
    "^")
      echo ">= $M.$m.$p"
      if (( M > 0 || parts == 1 )); then echo "< $((M + 1)).0.0"; else echo "< 0.$((m + 1)).0"; fi ;;
    "~")
      echo ">= $M.$m.$p"
      if (( parts == 1 )); then echo "< $((M + 1)).0.0"; else echo "< $M.$((m + 1)).0"; fi ;;
    ">=") echo ">= $M.$m.$p" ;;
    "<") echo "< $M.$m.$p" ;;
    ">")
      if (( parts == 1 )); then echo ">= $((M + 1)).0.0"
      elif (( parts == 2 )); then echo ">= $M.$((m + 1)).0"
      else echo "> $M.$m.$p"; fi ;;
    "<=")
      if (( parts == 1 )); then echo "< $((M + 1)).0.0"
      elif (( parts == 2 )); then echo "< $M.$((m + 1)).0"
      else echo "<= $M.$m.$p"; fi ;;
  esac
}

# Whether npm range $1 admits some Node 22 version: yes, no or unknown. Reads ||, hyphen ranges, ^ ~ >= > <= < =, the
# x and * wildcards and partial versions, by trying the versions where the answer can change: 22.0.0, 22.999.999 and,
# for every 22.x version the range names, it, its next patch and its next minor.
node22_ok() {
  local range=$1 alt c v cmp op lim ok cands="22.0.0 22.999.999" minor patch
  local -a tokens
  range=$(printf '%s' "$range" | sed -E 's/(>=|<=|>|<|=|\^|~)[[:space:]]+/\1/g; s/(^|[[:space:]=<>^~])v([0-9])/\1\2/g')
  [[ "$range" =~ ^[0-9xX*.\ \<\>=^~\|-]*$ ]] || { echo unknown; return; }
  for v in $(printf '%s\n' "$range" | grep -oE '(^|[^0-9.])22(\.[0-9]+){0,2}' | grep -oE '22(\.[0-9]+){0,2}' || true); do
    IFS=. read -r _ minor patch <<< "$v"
    minor=${minor:-0}
    patch=${patch:-0}
    cands+=" 22.$minor.$patch 22.$minor.$((patch + 1)) 22.$((minor + 1)).0"
  done
  while IFS= read -r alt; do
    alt=$(printf '%s' "$alt" | sed -E 's/([0-9xX*.]+)[[:space:]]+-[[:space:]]+([0-9xX*.]+)/>=\1 <=\2/')
    cmp=
    # Split on spaces without expanding `*` as a file pattern.
    read -ra tokens <<< "$alt"
    for c in ${tokens[@]+"${tokens[@]}"}; do cmp+=$(expand_comparator "$c")$'\n'; done
    [[ "$cmp" != *bad* ]] || { echo unknown; return; }
    for v in $cands; do
      ok=1
      while read -r op lim; do
        [[ -n "$op" ]] || continue
        c=$(vcmp "$v" "$lim")
        case "$op" in
          ">=") (( c >= 0 )) || ok= ;;
          ">") (( c > 0 )) || ok= ;;
          "<=") (( c <= 0 )) || ok= ;;
          "<") (( c < 0 )) || ok= ;;
          "=") (( c == 0 )) || ok= ;;
        esac
      done <<< "$cmp"
      if [[ -n "$ok" ]]; then echo yes; return; fi
    done
  done <<< "${range//||/$'\n'}"
  echo no
}

engines=$(jq -r '(.engines // {}) | if type == "object" then ((.node // "") | strings) else "" end' package.json 2>/dev/null || true)
if [[ -n "$engines" ]]; then
  case "$(node22_ok "$engines")" in
    no) row warn engines "package.json's engines.node (\"$engines\") rules out Node 22, which Aegis runs the app on. Fix: allow 22, for example \">=20\"" ;;
    unknown) row warn engines "package.json's engines.node (\"$(shown "$engines")\") can't be read; Aegis runs the app on Node 22. Fix: write it as a plain range such as \">=20\"" ;;
  esac
fi

others=
for f in yarn.lock pnpm-lock.yaml bun.lockb bun.lock; do
  if [[ -e "$f" ]]; then others+="${others:+, }$f"; fi
done
if [[ -n "$others" ]]; then
  row warn lockfile "Aegis runs npm install, which ignores $others, so the deployed app can get other package versions than this computer. Fix: switch to npm and keep a package-lock.json"
fi
if jq -e 'has("workspaces")' package.json >/dev/null 2>&1; then
  row warn workspaces "package.json declares workspaces: Aegis builds only the top folder's package.json (npm install, npm run build), so packages in other folders may not build. Fix: make the top folder the whole app"
fi

# ---- viewer ----------------------------------------------------------------------------------------------------
# Aegis signs every visitor in and passes their email to the app as X-Stoda-Viewer-Email, and as
# Cf-Access-Authenticated-User-Email for an app moved from its own Cloudflare Access stack (server-entrypoint.mjs).
# The files under the app's folder whose text matches extended regex $1, any letter case, build output, installed
# packages and docs left out; one per line.
source_files() {
  grep -rIil --exclude-dir=node_modules --exclude-dir=.git --exclude-dir=.next --exclude-dir=.svelte-kit \
    --exclude-dir=dist --exclude-dir=build --exclude-dir=out --exclude-dir=.stoda --exclude-dir=.claude \
    --exclude='*.md' --exclude=package-lock.json -E "$1" . 2>/dev/null || true
}
reads=$(source_files 'x-stoda-viewer-email|cf-access-authenticated-user-email')
reads=${reads%%$'\n'*}
reads=${reads#./}
if [[ -n "$reads" ]]; then
  row pass viewer "The app reads the signed-in viewer's email from the header Stoda sets ($(shown "$reads"))"
else
  signin=
  for d in next-auth @auth/core @auth/nextjs @auth/sveltekit lucia better-auth passport @clerk/nextjs bcrypt bcryptjs argon2; do
    if declares "$d"; then signin=$d; break; fi
  done
  if [[ -z "$signin" && -n "$(source_files "type=[\"'{]*password")" ]]; then signin="a password field"; fi
  if [[ -n "$signin" ]]; then
    row warn viewer "The app has its own sign-in ($signin) and doesn't read X-Stoda-Viewer-Email: Stoda already signs visitors in, so they would sign in twice. Fix: take the viewer's email from the X-Stoda-Viewer-Email header instead"
  else
    row pass viewer "The app doesn't read who is signed in (X-Stoda-Viewer-Email): fine unless it needs to know the viewer"
  fi
fi

# ---- HOOK: optional later row "builds in a clean container" (not implemented) ----------------------------------
# A later `build` row would run Aegis's customer step (npm install, the framework config, npm run build,
# detect_build_output) in a throwaway container with no secrets and no network writes, and replace the output row's
# pre-build prediction with the real OUTPUT_TYPE. It would be opt-in (an argument), since it needs Docker and minutes.
# Add it here, before the summary, as `row <pass|fail> build <text>`.

echo "result $worst"
[[ "$worst" != fail ]]
