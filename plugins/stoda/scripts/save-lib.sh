# Sourced by save-preflight.sh, save-commit.sh, prototype-lib.sh, app-compose.sh, app-name-sync.sh,
# env-inventory.sh, deploy-check.sh, deploy-target.sh, ship-inventory.sh, doctor-state.sh, app-name.sh, new-app.sh;
# expects LC_ALL=C.
# shellcheck shell=bash

lib_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
secret_patterns=$lib_dir/secret-patterns.txt

# What staged changes are compared against: HEAD, or Git's empty tree before the first commit.
diff_base() {
  if git rev-parse -q --verify HEAD >/dev/null; then echo HEAD; else echo 4b825dc642cb6eb9a060e54bf8d69288fbee4904; fi
}

# A path safe to print: one holding a control character comes out C-quoted.
printable() {
  if [[ "$1" == *[[:cntrl:]]* ]]; then printf '%q\n' "$1"; else printf '%s\n' "$1"; fi
}

# Is any component of relative path $1 a symlink? A write or removal along it could reach outside the app.
symlink_along() {
  local part='' component parts
  IFS=/ read -ra parts <<< "$1"
  for component in "${parts[@]}"; do
    part=${part:+$part/}$component
    if [[ -L "$part" ]]; then return 0; fi
  done
  return 1
}

# Sets variable $1 to stdin's bytes, trailing newlines included; fails when stdin can't be read.
read_bytes() {
  local bytes
  bytes=$(cat && printf x) || return 1
  printf -v "$1" '%s' "${bytes%x}"
}

# Does $1 hold $2 exactly once?
occurs_once() {
  local rest=${1#*"$2"}
  [[ "$rest" != "$1" && "$rest" != *"$2"* ]]
}

# Reads NUL-separated paths on stdin; prints each, one per line.
printable_paths() {
  local path
  while IFS= read -r -d '' path; do printable "$path"; done
}

# Is $1 a .env file: named .env or .env.<anything>, except .env.example?
is_env_path() {
  case ${1##*/} in
    .env.example) return 1 ;;
    .env | .env.?*) return 0 ;;
  esac
  return 1
}

# Reads NUL-separated paths on stdin; prints the .env ones, one per line.
env_paths() {
  local path
  while IFS= read -r -d '' path; do
    if is_env_path "$path"; then printable "$path"; fi
  done
}

# The lowercased <owner>/<repo> at the end of a remote URL in any form and on any host, without .git.
repo_slug() {
  sed -E 's#/+$##; s#\.git$##' <<< "$1" | sed -nE 's#^.*[:/]([^/:]+/[^/:]+)$#\1#p' | tr '[:upper:]' '[:lower:]'
}

# The <owner>/<repo> of a github.com remote URL (https, ssh:// or scp form), as written; nothing for any other host.
github_slug() {
  sed -nE 's#^(https?://([^@/]*@)?(www\.)?|ssh://([^@/]*@)?|[^@/:]+@)github\.com(:[0-9]+)?[:/]+([^/]+/[^/]+)$#\6#p' \
    <<< "${1%%/}" | sed -E 's#\.git$##'
}

# The commit's page for a github.com remote; otherwise the remote URL without any user or token in it.
commit_url() {
  local slug
  slug=$(github_slug "$1")
  if [[ -n "$slug" ]]; then
    echo "https://github.com/$slug/commit/$2"
  else
    sed -E 's#^([a-z+]+://)[^@/]*@#\1#' <<< "$1"
  fi
}

# Reads a -U0 patch (git diff or git log -p) on stdin; prints "<path> (<kind>)" for each added line that matches a
# text pattern, never the line itself.
secret_text_hits() {
  local added scope kind re
  added=$(awk '
    /^diff --git / { header = 1; next }
    header && /^\+\+\+ / { file = substr($0, 5); sub(/^b\//, "", file); next }
    /^@@/ { header = 0; next }
    !header && /^\+/ { print file "\t" substr($0, 2) }
  ')
  [[ -n "$added" ]] || return 0
  while IFS=$'\t' read -r scope kind re; do
    [[ "$scope" == text ]] || continue
    { grep -E -- "$re" <<< "$added" || true; } | cut -f1 | sort -u | while IFS= read -r path; do
      echo "$(printable "$path") ($kind)"
    done
  done < "$secret_patterns"
}

# Reads NUL-separated paths on stdin; prints "<path> (<kind>)" for each whose file name matches a name pattern.
secret_name_hits() {
  tr '\0' '\n' | awk -F'\t' '
    FNR == NR { if ($1 == "name") { re[++n] = $3; kind[n] = $2 } next }
    { name = $0; sub(/.*\//, "", name); for (i = 1; i <= n; i++) if (name ~ re[i]) { print $0 " (" kind[i] ")"; break } }
  ' "$secret_patterns" - | while IFS= read -r line; do printable "$line"; done
}

# Joins the lines of $2 with separator $1.
joined() {
  awk -v sep="$1" 'NR > 1 { printf "%s", sep } { printf "%s", $0 } END { print "" }' <<< "$2"
}

# Is $1 one part of an <owner>/<repo> slug as repo_slug gives it (lowercased)? The one rule deploy-check row 8, row 11,
# doctor and app-name-sync.sh share for reading origin.
slug_part_ok() { [[ "$1" =~ ^[a-z0-9._-]+$ ]]; }

# Is $1 an <owner>/<repo> slug whose two parts pass slug_part_ok?
slug_ok() { [[ "$1" == */* ]] && slug_part_ok "${1%%/*}" && slug_part_ok "${1#*/}"; }

# Is repo name $1 an app repo's name? There is no repo prefix since the client profiles went (ADR-035 Story 5): any
# repo name row 8 accepts is the app's own. The shared template is refused by its owner/name where that matters.
app_repo() {
  slug_part_ok "$1"
}

# Is $1 a valid app name: lowercase letters, digits and hyphens, 3 to 40 characters, no hyphen
# at either end?
app_name_ok() { [[ "$1" =~ ^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$ ]]; }
# The rule app_name_ok checks, in the words the user sees.
app_name_rule() {
  echo "An app name uses only lowercase letters, digits and hyphens (not at the start or end), 3 to 40 characters, like my-crm, pet-finder or invoice-tracker."
}

# Prints stdin with secrets replaced by ***. The one masker: template-compose.sh logs, template-lib.sh's tl_redact,
# app-compose.sh and deploy-check.sh all use it. What it masks:
#   - each complete value of 8+ characters, punctuation or not, from every .env and .env.* (not .env.example) here;
#   - the password of a URL-shaped value (scheme://user:password@…), whatever its length, wherever it appears as
#     :password@;
#   - the parts of a value of 8+ characters in all, since a program prints them line by line: the lines of a multiline
#     one (a PEM key) and the pieces between \n escapes. A part of 8+ characters is masked anywhere. A shorter one is
#     masked only where it is the whole line, apart from blanks and Compose's "dev-1  | " prefix: one letter masked
#     anywhere would garble every message. A short part with no letter or digit (a JSON value's lone brace) stays;
#   - every match of a high-confidence secret shape in secret-patterns.txt (a token that never sat in .env).
# Everything is looked for in the line as it was printed, and the places found are masked together, so masking one
# secret never hides another. The files are read as data by env-lib.sh's dotenv_line, never sourced, and the values
# never reach a command line.
mask_env() {
  local file files=() dotenv shapes
  for file in .env .env.*; do
    # A template app's container could link one to a file outside the app.
    if [[ -n "${stoda_template_root-}" && -L "$file" ]]; then continue; fi
    if [[ "$file" != .env.example && -f "$file" && -r "$file" ]]; then files+=("$file"); fi
  done
  (( ${#files[@]} > 0 )) || files=(/dev/null)
  # shellcheck source=env-lib.sh source-path=SCRIPTDIR
  dotenv=$(source "$lib_dir/env-lib.sh" && dotenv_awk) || return 1
  # sed, not awk, finds the shapes (mawk reads no {20,}), and marks each between the bytes 1 and 2 for awk to read.
  shapes=$(awk -F'\t' '$1 == "text" { gsub(/#/, "\\#", $3); print "s#" $3 "#\001&\002#g" }' "$secret_patterns") || return 1
  [[ -n "$shapes" ]] || return 1
  # Bytes, whatever the caller's locale: the reader's byte ranges are no valid pattern in a UTF-8 one.
  LC_ALL=C tr -d '\001\002' | LC_ALL=C sed -E "$shapes" | LC_ALL=C awk "$dotenv"'
    function part(v) {
      gsub(/^[ \t]+|[ \t]+$/, "", v)
      if (length(v) >= 8) secret[++n] = v
      else if (v ~ /[A-Za-z0-9\200-\377]/) short[v] = 1
    }
    function parts(v,    k, piece, j, t) {
      k = split(v, piece, /(\\r)?\\n|\\r/)
      for (j = 1; j <= k; j++) {
        t = piece[j]; part(t)
        # A program prints \" inside a double-quoted value (JSON) as a plain quote.
        if (gsub(/\\"/, "\"", t)) part(t)
      }
    }
    function finish(    i, t) {
      if (nf > 0 && length(whole) >= 8) {
        secret[++n] = whole
        # A multiline value printed on one line, as JSON writes it.
        t = whole; if (gsub(/\n/, "\\n", t)) secret[++n] = t
        for (i = 1; i <= nf; i++) parts(frag[i])
      }
      if (nf > 0 && match(whole, /^[A-Za-z][A-Za-z0-9+.-]*:\/\/[^\/@:]*:[^\/@]+@/)) {
        t = substr(whole, 1, RLENGTH); sub(/^[^:]*:\/\/[^:]*/, "", t)
        password[++np] = t
      }
      nf = 0; whole = ""
    }
    # Adds the place from byte s to byte e, in order of s.
    function place(s, e,    i) {
      if (e < s) return
      for (i = ++m; i > 1 && from[i - 1] > s; i--) { from[i] = from[i - 1]; to[i] = to[i - 1] }
      from[i] = s; to[i] = e
    }
    # Adds every place v has in s, without edge characters at either end.
    function find(s, v, edge,    at, off) {
      off = 0
      while ((at = index(s, v)) > 0) {
        place(off + at + edge, off + at + length(v) - 1 - edge)
        off += at + length(v) - 1; s = substr(s, at + length(v))
      }
    }
    # Takes the marks out of s, adding each marked place; a blank or part of a character at its end stays.
    function unmark(s,    out, at, c, depth, start) {
      out = ""; depth = 0
      while ((at = match(s, /[\001\002]/)) > 0) {
        c = substr(s, at, 1); out = out substr(s, 1, at - 1); s = substr(s, at + 1)
        if (c == "\001") { if (depth++ == 0) start = length(out) + 1 }
        else if (--depth == 0) marked(out, start, length(out))
      }
      return out s
    }
    function marked(out, start, end) {
      if (substr(out, end, 1) !~ /[!-~]/) end--
      if (substr(out, start, 1) !~ /[!-~]/) start++
      place(start, end)
    }
    FILENAME != "-" {
      if (FNR == 1) finish()
      line = $0; sub(/\r$/, "", line)
      was = (FNR == 1) ? "" : dotenv_open
      if (dotenv_line($0)) {
        finish()
        whole = dotenv_value; nf = 1; frag[1] = dotenv_value
        if (!dotenv_multiline) finish()
      } else if (was != "") {
        end = dotenv_close(line, was)
        p = end ? substr(line, 1, end - 1) : line
        whole = whole "\n" p; frag[++nf] = p
        # A quote that never closes swallows the entries after it: their values are still masked on their own.
        if (match(line, /^[ \t]*(export[ \t]+)?[A-Za-z_][A-Za-z0-9_.]*[ \t]*[=:]/)) {
          v = substr(line, RLENGTH + 1); gsub(/^[ \t"\047]+|[ \t"\047]+$/, "", v)
          if (length(v) >= 8) secret[++n] = v
        }
        if (dotenv_open == "") finish()
      }
      next
    }
    !read_all { finish(); read_all = 1 }
    {
      m = 0; line = unmark($0)
      for (i = 1; i <= n; i++) find(line, secret[i], 0)
      for (i = 1; i <= np; i++) find(line, password[i], 1)
      body = line; skip = 0
      if (match(body, /^[A-Za-z0-9][A-Za-z0-9_.-]* +\| ?/)) { skip = RLENGTH; body = substr(body, RLENGTH + 1) }
      if (match(body, /^[ \t]+/)) { skip += RLENGTH; body = substr(body, RLENGTH + 1) }
      sub(/[ \t\r]+$/, "", body)
      if (body in short) place(skip + 1, skip + length(body))
      out = ""; done = 0
      for (i = 1; i <= m; i++) {
        if (from[i] > done) { out = out substr(line, done + 1, from[i] - done - 1) "***"; done = to[i] }
        else if (to[i] > done) done = to[i]
      }
      print out substr(line, done + 1)
    }
  ' "${files[@]}" - 2>/dev/null
}
