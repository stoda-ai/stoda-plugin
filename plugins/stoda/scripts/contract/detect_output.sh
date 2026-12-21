# shellcheck shell=sh
# Detect the deployable build output in the current working directory.
#
# Sourced by both build steps, ahead of build_server_artifact.sh, which uses
# its framework predicates, and kept in its own file so the (order-
# sensitive) branching is unit-testable without the surrounding network
# I/O. detect_build_output runs in the build workspace (CWD), reads
# SVELTEKIT_MAJOR (the installed @sveltejs/kit major: record_framework's in
# the customer step, the sveltekit_major token's in the trusted step), and sets:
#   OUTCOME      "succeeded" | "image_build_failed"
#   OUTPUT_TYPE  framework-agnostic axis: static | server | unsupported
#                (recorded in build-metadata.json; read by deploy routing)
#   BUILD_DIR    directory holding the deployable static site; empty
#                unless OUTPUT_TYPE=static (server/unsupported have no
#                static upload — the honest failure moves to deploy)
#   ERROR        human-readable reason when OUTCOME=image_build_failed
#   CAUSE        its stable cause code, set only on that failure
#
# The contract is split into a framework-agnostic axis (static / server /
# unsupported) and pluggable per-framework detectors that map a concrete
# build to the axis. A clean build with no supported deploy path is a
# SUCCESSFUL build classified unsupported — not a build failure; the
# honest failure surfaces later as deploy routing, except the SvelteKit 3
# refusal in detect_build_output. A detector that cannot positively determine
# a server build yields unsupported, never server.
# shellcheck disable=SC2034  # OUTCOME/OUTPUT_TYPE/BUILD_DIR/ERROR/CAUSE are consumed by the sourcing entrypoint.

is_next_app() {
    # True when package.json declares a `next` dependency. Uses grep (not jq)
    # so it runs anywhere a POSIX shell does. The `"next"` + optional-space +
    # `:` anchor matches the exact dependency key and not siblings like
    # `"next-auth"` / `"@next/font"`.
    [ -f package.json ] || return 1
    grep -Eq '"next"[[:space:]]*:' package.json
}

is_sveltekit_app() {
    # True when package.json declares a `@sveltejs/kit` dependency. Anchors
    # the exact dependency key so it does not match siblings like
    # `@sveltejs/adapter-node`.
    [ -f package.json ] || return 1
    grep -Eq '"@sveltejs/kit"[[:space:]]*:' package.json
}

# Next.js detector: classify a Next build present in the CWD and echo the
# framework classification consumed by detect_build_output — one of:
#   static-export  an `output: 'export'` build (emits out/)
#   server         a default `next build` (emits .next/ only)
#   (empty)        not a Next build
detect_next() {
    # Order matters: a Next.js static export (output: 'export') emits BOTH
    # out/ and .next/, so out/ must be matched before the .next/ server-
    # build check — otherwise an exportable site looks server-rendered.
    if [ -f out/index.html ]; then
        echo "static-export"
    elif [ -d .next ]; then
        echo "server"
    fi
}

# Echo "sveltekit-node" for a `@sveltejs/kit` app that emitted adapter-node's
# `build/index.js` server entry; nothing otherwise, never a false `server`.
detect_sveltekit() {
    is_sveltekit_app || return 0
    [ -f build/index.js ] && echo "sveltekit-node"
}

# Print $1 when it is a SvelteKit major: one to three digits, so `-ge` never
# meets a number the shell cannot parse. Prints nothing otherwise.
valid_kit_major() {
    case "$1" in
        [0-9] | [0-9][0-9] | [0-9][0-9][0-9]) printf '%s' "$1" ;;
    esac
    return 0
}

# True for a SvelteKit app, Next not declared, whose SVELTEKIT_MAJOR is 3 or
# later. An unset or malformed major is SvelteKit 2.
sveltekit_3_or_later() {
    is_sveltekit_app || return 1
    if is_next_app; then
        return 1
    fi
    _kit_major="$(valid_kit_major "${SVELTEKIT_MAJOR:-}")"
    [ -n "${_kit_major}" ] && [ "${_kit_major}" -ge 3 ]
}

detect_build_output() {
    # Reached only after `npm run build` succeeded, so the build itself
    # compiled: OUTCOME is "succeeded" for every axis but the SvelteKit 3
    # refusal below. OUTPUT_TYPE defaults to the honest fallback — a build we
    # cannot positively classify is unsupported (indeterminate → unsupported,
    # never server).
    OUTCOME="succeeded"
    OUTPUT_TYPE="unsupported"
    BUILD_DIR=""
    ERROR=""

    # The one build failure decided here, ahead of the static checks: Stoda
    # forces no adapter on SvelteKit 3, so a build with no `build/index.js`
    # server entry, static output included, is refused.
    if sveltekit_3_or_later; then
        if [ -f build/index.js ]; then
            OUTPUT_TYPE="server"
        else
            OUTCOME="image_build_failed"
            ERROR="SvelteKit 3 build produced no server: set adapter to @sveltejs/adapter-node in the sveltekit({...}) call in your Vite config. Stoda supplies the adapter only for SvelteKit 2."
            CAUSE="sveltekit_entry_missing"
        fi
        return
    fi

    # Framework-agnostic static conventions (Vite dist/, CRA build/).
    if [ -f dist/index.html ]; then
        OUTPUT_TYPE="static"
        BUILD_DIR="dist"
        return
    elif [ -f build/index.html ]; then
        OUTPUT_TYPE="static"
        BUILD_DIR="build"
        return
    fi

    # Pluggable per-framework detectors map a concrete build to the axis.
    # MVP ships only the Next detector; more are plain functions like it.
    next_class="$(detect_next)"
    case "${next_class}" in
        static-export)
            OUTPUT_TYPE="static"
            BUILD_DIR="out"
            return
            ;;
        server)
            OUTPUT_TYPE="server"
            return
            ;;
    esac

    # SvelteKit adapter-node maps to the same framework-agnostic `server` axis.
    if [ "$(detect_sveltekit)" = "sveltekit-node" ]; then
        OUTPUT_TYPE="server"
        return
    fi

    # No recognized deployable output: a successful build with no supported
    # deploy path. Classified unsupported; deploy routing reports it.
    OUTPUT_TYPE="unsupported"
}
