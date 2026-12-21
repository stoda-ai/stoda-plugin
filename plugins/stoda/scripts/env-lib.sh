# Sourced by env-has-value.sh, env-inventory.sh, secret-names.sh, open-env.sh and template-env.sh: the one reader of .env lines, of the names
# .env.example declares and of the dev service's literal settings in docker-compose.yml. Values flow only between these functions and awk, never to
# output. Expects LC_ALL=C.
# shellcheck shell=bash

# Prints awk function definitions, prepended to a program. dotenv_line(s) returns 1 when line s starts an entry that
# sets a name, and sets dotenv_name, dotenv_value (trimmed of the whitespace JavaScript's .trim() removes, Unicode
# spaces included), dotenv_multiline and dotenv_bad: a quote with no closing quote on its line, or a `$` outside
# single quotes, which Docker Compose would read as a variable. A quote left open runs on to the line holding its
# closing quote; those lines belong to the entry (a PEM key, a JSON blob), and are never read as entries of their
# own. Reads `export NAME=`, `NAME: value`, spaces around the separator, quotes, a ` # comment` after an unquoted
# value, CRLF. Call it on every line of a file, in order.
dotenv_awk() {
  cat <<'AWK'
# Where quote q closes in s, or 0. A backslash escapes the character after it, in either kind of quote.
function dotenv_close(s, q,    i, c) {
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "\\") { i++; continue }
    if (c == q) return i
  }
  return 0
}
function dotenv_line(s,    rest, v, q, end, sq, ws) {
  sq = "\047"
  ws = "([ \t\v\f]|\302\240|\341\232\200|\342\200[\200-\212]|\342\200[\250\251\257]|\342\201\237|\343\200\200|\357\273\277)"
  if (FNR == 1) dotenv_open = ""
  if (dotenv_open != "") {
    if (dotenv_close(s, dotenv_open)) dotenv_open = ""
    return 0
  }
  sub(/\r$/, "", s); sub(/^[ \t]+/, "", s); sub(/^export[ \t]+/, "", s)
  if (!match(s, /^[A-Za-z_][A-Za-z0-9_.]*[ \t]*[=:]/)) return 0
  dotenv_name = substr(s, 1, RLENGTH); sub(/[ \t]*[=:]$/, "", dotenv_name)
  rest = substr(s, RLENGTH + 1)
  v = rest
  sub(/^[ \t]+/, "", v)
  q = substr(v, 1, 1)
  dotenv_bad = 0
  dotenv_multiline = 0
  # A curly quote is TextEdit's Smart Quotes, not a quote: Compose would keep it in the value.
  if (index(v, "\342\200\230") == 1 || index(v, "\342\200\234") == 1) dotenv_bad = 1
  if (q == sq || q == "\"") {
    v = substr(v, 2)
    end = dotenv_close(v, q)
    if (end) v = substr(v, 1, end - 1)
    else { dotenv_bad = 1; dotenv_multiline = 1; dotenv_open = q }
    if (q == "\"" && index(v, "$")) dotenv_bad = 1
  } else {
    v = rest
    sub(/[ \t]+#.*$/, "", v)
    if (index(v, "$")) dotenv_bad = 1
  }
  gsub("^" ws "+|" ws "+$", "", v)
  dotenv_value = v
  return 1
}
AWK
}

# Prints each name .env.example declares, as `NAME=`, `export NAME=`, `NAME: …` or a commented-out `# NAME=`.
example_names() {
  [[ -f .env.example ]] || return 0
  awk '
    { sub(/\r$/, ""); sub(/^[ \t]*(#[ \t]*)?/, ""); sub(/^export[ \t]+/, "") }
    match($0, /^[A-Za-z_][A-Za-z0-9_]*[ \t]*[=:]/) { name = substr($0, 1, RLENGTH); sub(/[ \t]*[=:]$/, "", name); print name }
  ' < .env.example
}

# Prints "NAME<tab>value" for each name docker-compose.yml's dev service sets to a literal, non-blank value (no `$`)
# under `environment:`, in either YAML form. For a caller's comparisons only; never print its output.
compose_env() {
  [[ -f docker-compose.yml ]] || return 0
  awk '
    function indent(s) { match(s, /^ */); return RLENGTH }
    {
      sub(/\r$/, "")
      if ($0 ~ /^[ \t]*(#|$)/) next
      ind = indent($0); t = substr($0, ind + 1)
      if (ind == 0) { services = (t ~ /^services:/); svc = -1; dev = 0; env = 0; next }
      if (!services) next
      if (svc < 0) svc = ind
      if (ind == svc) { dev = (t ~ /^dev:[ \t]*$/); env = 0; next }
      if (!dev) next
      if (env && ind <= envind) env = 0
      if (!env) { if (t ~ /^environment:[ \t]*$/) { env = 1; envind = ind }; next }
      if (t ~ /^-[ \t]*/) { sub(/^-[ \t]*/, "", t); split_at = index(t, "=") } else split_at = index(t, ":")
      if (!split_at) next
      key = substr(t, 1, split_at - 1); value = substr(t, split_at + 1)
      gsub(/^[ \t"\047]+|[ \t"\047]+$/, "", key)
      sub(/[ \t]+#.*$/, "", value); gsub(/^[ \t"\047]+|[ \t"\047]+$/, "", value)
      # An interpolation takes its value from somewhere else, maybe the unset .env line itself.
      if (key ~ /^[A-Z_][A-Z0-9_]*$/ && value != "" && index(value, "$") == 0) print key "\t" value
    }
  ' < docker-compose.yml
}

# Exits 0 when ./.env is a regular file with exactly one link, 1 when it is a symbolic link or shares its inode with
# another name (a hard link), 2 when it is missing, 3 when it is anything else. Reads no content: lstat only, through
# perl, so the same check runs with BSD and GNU userlands. In a template app the container can write the folder, and
# either kind of link would send a paste or a write to a file Git saves, or outside the app (ADR-035 Decision 9).
env_file_state() {
  perl -e 'my @s = lstat ".env" or exit 2; exit 1 if -l _; exit 3 unless -f _; exit($s[3] == 1 ? 0 : 1)'
}

# Prints ./.env's content through one descriptor opened without following a link, after checking on that descriptor
# that it is a regular file with one link; exits 7, printing nothing, when it is not. For awk to read as data.
env_read_nofollow() {
  perl -e 'use Fcntl; sysopen(my $f, ".env", O_RDONLY | O_NOFOLLOW) or exit 7; my @s = stat $f;
    exit 7 unless -f _ && $s[3] == 1; local $/; my $c = <$f>; print $c if defined $c'
}

# Appends the line "$1=" to ./.env through one descriptor opened without following a link, after checking on that
# descriptor that it is a regular file with one link (exit 7 when not, writing nothing). Starts a new line first when
# the file doesn't end with one. The file's mode is left as it is.
env_append_nofollow() {
  perl -e 'use Fcntl qw(:DEFAULT :seek); my $n = shift;
    sysopen(my $f, ".env", O_RDWR | O_APPEND | O_NOFOLLOW) or exit 7; my @s = stat $f;
    exit 7 unless -f _ && $s[3] == 1;
    my $nl = "";
    if ($s[7] > 0) { sysseek($f, -1, SEEK_END) or exit 1; my $c = ""; sysread($f, $c, 1); $nl = "\n" if $c ne "\n" }
    defined syswrite($f, $nl . $n . "=\n") or exit 1' "$1"
}
