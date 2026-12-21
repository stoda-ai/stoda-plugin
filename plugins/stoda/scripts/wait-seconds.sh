#!/usr/bin/env bash
# Waits between two status calls in a skill's loop: creation_status in /stoda:new-app (ADR-035 Decision 10) and
# commit_status in /stoda:ship (STO-2187). Exists so a skill grants one plugin script, never `sleep *`.
#
# One argument (new-app): $1 whole seconds, 1 to 30; anything else waits 10. Prints `waited <n>`.
#
# Two arguments (ship): <seconds> <until>, where <until> is a time in seconds since 1970 (deploy-target.sh's `until`
# line), so the script, not the model's counting, keeps the loop inside its bound.
#   - <seconds> 0 (or 00 and so on; a server may ask for no delay): waits nothing; prints `time-up` once <until> has
#     come, else `go`. Run right before every lookup call.
#   - <seconds> any other whole number (a server's `poll_after_seconds` or `retry_after_seconds`, however large;
#     anything that isn't a whole number counts as 10): sleeps at most 30 seconds a call and never past <until>, reads
#     the clock again when it wakes, then prints one of
#       `time-up`      <until> has come (also printed at once, with no sleep, when it already had), however late the
#                      wake: a delay longer than the time left always ends here, never in an early retry;
#       `wait <rest>`  the delay isn't over: run it again with <rest>, and call nothing in between;
#       `waited <n>`   this call slept <n> and the whole delay is over, and <until> hasn't come.
#   An <until> that isn't ten digits is ignored: the call is the one-argument form's.
# Usage: wait-seconds.sh <seconds> [<until>]
set -euo pipefail
n=${1:-}
until=${2:-}
if (( $# == 2 )) && [[ "$until" =~ ^[1-9][0-9]{9}$ ]]; then
  now=$(date +%s)
  if (( now >= until )); then
    echo time-up
    exit 0
  fi
  if [[ "$n" =~ ^0+$ ]]; then   # 0, 00, ...: no delay, only the check
    echo go
    exit 0
  fi
  if [[ ! "$n" =~ ^[0-9]+$ ]]; then
    n=10
  else
    n=${n#"${n%%[!0]*}"}   # no leading zeros, so it isn't read as octal
    (( ${#n} > 9 )) && n=999999999
    n=${n:-10}
  fi
  left=$(( until - now ))
  s=$n
  (( s > 30 )) && s=30
  (( s > left )) && s=$left
  sleep "$s"
  if (( $(date +%s) >= until )); then
    echo time-up
  elif (( s < n )); then
    echo "wait $(( n - s ))"
  else
    echo "waited $n"
  fi
  exit 0
fi
if [[ $# -ne 1 || ! "$n" =~ ^[0-9]{1,2}$ ]] || (( 10#$n < 1 || 10#$n > 30 )); then n=10; fi
n=$((10#$n))
sleep "$n"
echo "waited $n"
