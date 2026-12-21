#!/usr/bin/env bash
# The name and email Git puts on every save.
#   suggest              prints `name <GitHub profile name>|name none` and `email none`
#   set <name> <email>   sets both globally: `ok` | `ok unchanged` | `error bad-name` | `error bad-email`
# A name is 1-100 bytes with no control character, quote, $, backtick or backslash, and doesn't start with -.
# Never prints what it was given.
# Usage: git-identity.sh suggest | set <name> <email>
set -euo pipefail

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LC_ALL=C
exec 2>/dev/null
# shellcheck source=setup-lib.sh source-path=SCRIPTDIR
source "$scripts/setup-lib.sh"

bad_char='[[:cntrl:]'"'"'"$`\]'
email_re='^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+([.][A-Za-z0-9-]+)*[.][A-Za-z]{2,}$'

good_name() {
  [[ ${#1} -ge 1 && ${#1} -le 100 && "$1" != -* && "$1" =~ [^[:space:]] ]] && ! [[ "$1" =~ $bad_char ]]
}

good_email() { [[ ${#1} -le 254 && "$1" =~ $email_re ]]; }

case "${1:-} $#" in
  "suggest 1")
    name=""
    login=$(gh_login || true)
    [[ -n "$login" ]] && name=$(bounded "$gh_limit" gh api user -q .name || true)
    if good_name "$name"; then echo "name $name"; else echo "name none"; fi
    # No email domain is known since the client profiles went (ADR-035 Story 5), so no email is suggested.
    echo "email none"
    ;;
  "set 3")
    if ! good_name "$2"; then
      echo "error bad-name"
    elif ! good_email "$3"; then
      echo "error bad-email"
    elif [[ "$(git config --global user.name || true)" == "$2" && "$(git config --global user.email || true)" == "$3" ]]; then
      echo "ok unchanged"
    else
      git config --global user.name "$2"
      git config --global user.email "$3"
      echo ok
    fi
    ;;
  *)
    echo "usage: git-identity.sh suggest | set <name> <email>"
    exit 2
    ;;
esac
