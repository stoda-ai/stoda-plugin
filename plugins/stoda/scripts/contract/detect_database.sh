# shellcheck shell=sh
# Detect whether the app in the current working directory declares a
# PostgreSQL database of its own.
#
# Sourced by customer-build.sh, in its own file so the rules are unit-testable
# without the surrounding network I/O. detect_database_need runs in the build
# workspace (CWD) and sets:
#   DATABASE_NEED         needed | not_needed | indeterminate
#   DATABASE_NEED_REASON  token naming an indeterminate cause; empty otherwise
#
# Both are recorded in build-metadata.json and read by deploy routing. This is
# a SEPARATE axis from OUTPUT_TYPE, not a widening of it: a server app may or
# may not need a database, and "cannot tell" has no output-type equivalent.
#
# A customer's own `"stoda": {"database": "none"}` in package.json settles the
# answer as not_needed before any detector runs, and wins over detected evidence.
#
# Each detector pairs a DECLARATION with ENGINE EVIDENCE, both read from
# artifacts that state the engine literally, so nothing is evaluated. Only the
# undeterminable middle is refused: evidence that positively reads MySQL or
# SQLite is not_needed and deploys unchanged, because refusing it would regress
# an app that ships today.
#
# The detectors are grep/sed only. The declaration alone is read with jq, as
# `stoda.jobs` is, because grep cannot tie a key to its object.
# shellcheck disable=SC2034  # DATABASE_NEED/DATABASE_NEED_REASON are consumed by customer-build.sh.

# Declarations are matched ANYWHERE in package.json, following is_prisma_app's
# whole-file grep: node-pg-migrate is conventionally `dev: true` — the fact
# build_server_artifact.sh skips the devDependency prune for — so a
# dependencies-scoped rule would never fire. The `"` + optional-space + `:`
# anchor matches the exact dependency key, so "pg" does not match "pg-promise".
_declares() {
    grep -Eq "\"$1\"[[:space:]]*:" package.json
}

# A package.json jq cannot parse declares nothing, so detection runs as without it.
_declares_no_database() {
    jq -e '.stoda.database == "none"' package.json >/dev/null 2>&1
}

# Emit the lines of the given schema file(s) that are not Prisma comments.
# Takes either one file or `-r --include=...` plus a directory, so the caller
# decides the breadth and this decides what counts as a declaration.
_uncommented() {
    grep -hE '^[[:space:]]*[^/[:space:]]' "$@" 2>/dev/null
}

# Echo the value of package.json's `.prisma.schema` pointer, or nothing.
# Legacy Prisma (<=7) accepts a custom schema path here; following a pointer
# inside a file already being read is not "opening a config file" in the sense
# the drizzle.config.*/prisma.config.* exclusion means.
#
# The value is customer-authored and reaches a recursive grep, so it is
# constrained to a repo-relative path: an absolute or `..`-bearing pointer
# would walk outside the checkout, and the walk runs before `npm install` on
# the build Job's clock. Rejected rather than sanitised — a pointer we cannot
# honour verbatim is one whose engine evidence we cannot claim to have read.
_prisma_schema_pointer() {
    _ptr=$(tr -d '\n' < package.json 2>/dev/null | sed -n \
        's/.*"prisma"[[:space:]]*:[[:space:]]*{[^}]*"schema"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
    case "${_ptr}" in
        /* | *..*) return 0 ;;
    esac
    printf '%s' "${_ptr}"
}

# Echo the engine a Prisma app reads, or nothing when Prisma is not declared:
#   postgres | other | conflict | unknown
# `conflict` is two contradicting POSITIVE determinations at the same tier —
# resolved by the lattice, not here, because D3's rule is stated over the whole
# lattice and a detector that picked a winner would hide the contradiction
# before it could be seen.
detect_prisma_need() {
    _declares "prisma" || _declares "@prisma/client" || return 0

    # A driver adapter is checked FIRST because it is the only evidence the
    # v7 driver-adapter layout leaves: that configuration drops the datasource
    # block from the schema entirely, and the engine is then fixed by which
    # adapter the app instantiates. Its own grep, never a widening of
    # is_prisma_app — that anchor excludes these packages deliberately, and
    # widening it would move the devDependency prune it gates.
    _pg_adapter=""
    _other_adapter=""
    if _declares "@prisma/adapter-pg" || _declares "@prisma/adapter-neon"; then
        _pg_adapter="yes"
    fi
    for _adapter in planetscale mariadb better-sqlite3 libsql d1 mssql; do
        if _declares "@prisma/adapter-${_adapter}"; then
            _other_adapter="yes"
            break
        fi
    done
    # Adapter BEATS schema (an adapter app's schema often has no datasource at
    # all), so the tiers are resolved in order and a conflict is only ever
    # within one tier — adapter-vs-adapter or provider-vs-provider.
    if [ -n "${_pg_adapter}" ] && [ -n "${_other_adapter}" ]; then
        echo "conflict"
        return 0
    fi
    if [ -n "${_pg_adapter}" ]; then
        echo "postgres"
        return 0
    fi
    if [ -n "${_other_adapter}" ]; then
        echo "other"
        return 0
    fi

    # Read from the schema root: a *.prisma FILE when the pointer names one —
    # Prisma reads the selected file, so its unreferenced neighbours are not
    # evidence — else every *.prisma under the directory, covering the default
    # single file and the prismaSchemaFolder layout where the datasource block
    # lives in one sibling among several.
    _root="$(_prisma_schema_pointer)"
    [ -n "${_root}" ] || _root="prisma"
    # `grep -r` follows a symlink named on the command line, so a symlinked
    # root escapes the checkout on the DEFAULT path, with no pointer involved
    # and nothing for the pointer guard above to catch. Checked before the
    # file/directory split so it covers a symlinked file target too.
    [ -L "${_root}" ] && { echo "unknown"; return 0; }
    if [ -f "${_root}" ]; then
        set -- "${_root}"
    elif [ -d "${_root}" ]; then
        set -- -r --include='*.prisma' "${_root}"
    else
        echo "unknown"
        return 0
    fi

    # Anchored on the VALUE, not the key: every schema's `generator` block also
    # carries a `provider`, so a bare key match would read prisma-client-js as
    # an engine. `//` opens a Prisma comment and `///` a doc comment, so a
    # provider behind either is history, not a declaration — a commented-out
    # line that still counted would refuse an app whose active datasource is
    # perfectly readable.
    _pg_schema=""
    _other_schema=""
    _uncommented "$@" | grep -Eq '\bprovider[[:space:]]*=[[:space:]]*"postgresql"' && _pg_schema="yes"
    # cockroachdb speaks the Postgres wire protocol but RDS PostgreSQL would not
    # serve its DDL, so it is a need Stoda cannot serve — the same category as
    # MySQL, and it deploys unchanged rather than being refused.
    _uncommented "$@" |
        grep -Eq '\bprovider[[:space:]]*=[[:space:]]*"(mysql|sqlite|sqlserver|mongodb|cockroachdb)"' &&
        _other_schema="yes"
    if [ -n "${_pg_schema}" ] && [ -n "${_other_schema}" ]; then
        echo "conflict"
    elif [ -n "${_pg_schema}" ]; then
        echo "postgres"
    elif [ -n "${_other_schema}" ]; then
        echo "other"
    else
        echo "unknown"
    fi
}

# Echo the engine a Drizzle app reads, or nothing when Drizzle is not declared.
# drizzle-orm is dialect-agnostic; its declared driver is not. No
# drizzle.config.* is read.
detect_drizzle_need() {
    _declares "drizzle-orm" || return 0
    _pg_driver=""
    _other_driver=""
    if _declares "pg" || _declares "postgres" || _declares "@neondatabase/serverless"; then
        _pg_driver="yes"
    fi
    if _declares "mysql2" || _declares "better-sqlite3"; then
        _other_driver="yes"
    fi
    if [ -n "${_pg_driver}" ] && [ -n "${_other_driver}" ]; then
        echo "conflict"
    elif [ -n "${_pg_driver}" ]; then
        echo "postgres"
    elif [ -n "${_other_driver}" ]; then
        echo "other"
    else
        echo "unknown"
    fi
}

# Echo "postgres" when node-pg-migrate is declared. The tool is Postgres-only,
# so it has no other-engine or undeterminable arm.
detect_node_pg_migrate_need() {
    _declares "node-pg-migrate" && echo "postgres"
    return 0
}

detect_database_need() {
    DATABASE_NEED="not_needed"
    DATABASE_NEED_REASON=""

    # An unreadable package.json is the one input every rule depends on;
    # collapsing "could not read" into "not declared" would fail open, which is
    # the direction that ships a crash-looping app. Carries no reason token —
    # routing renders the axis without claiming a cause.
    if [ ! -r package.json ]; then
        DATABASE_NEED="indeterminate"
        return
    fi

    if _declares_no_database; then
        return
    fi

    _prisma="$(detect_prisma_need)"
    _drizzle="$(detect_drizzle_need)"
    _npm="$(detect_node_pg_migrate_need)"

    _postgres=""
    _other=""
    for _verdict in "${_prisma}" "${_drizzle}" "${_npm}"; do
        case "${_verdict}" in
            postgres) _postgres="yes" ;;
            other) _other="yes" ;;
            # A within-detector contradiction is both determinations at once,
            # so it resolves through the same lattice rule as a cross-detector
            # one and reaches the same reason token.
            conflict) _postgres="yes" _other="yes" ;;
        esac
    done

    # needed requires a positive PostgreSQL determination AND no positive
    # non-PostgreSQL one. Two contradicting positives — a schema reading mysql
    # beside a stale node-pg-migrate — is not one detector finding a need and
    # another finding silence; it is the purest case of "the engine cannot be
    # determined", and guessing it into a provisioned instance is the recurring
    # cost R19 forbids.
    if [ -n "${_postgres}" ] && [ -z "${_other}" ]; then
        DATABASE_NEED="needed"
    elif [ -n "${_postgres}" ]; then
        DATABASE_NEED="indeterminate"
        DATABASE_NEED_REASON="conflicting_engine_evidence"
    elif [ "${_prisma}" = "unknown" ]; then
        DATABASE_NEED="indeterminate"
        DATABASE_NEED_REASON="prisma_schema_unreadable"
    elif [ "${_drizzle}" = "unknown" ]; then
        DATABASE_NEED="indeterminate"
        DATABASE_NEED_REASON="drizzle_driver_unknown"
    fi
}
