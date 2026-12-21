Verbatim copies of Aegis's contract rules (aegis `docker/build/detect_database.sh` and `detect_output.sh`), sourced by
app-run.sh, app-context.sh and deploy-check. They are the second copy the one-harness proposal names as a drift risk:
do not edit them here. SOURCE records the Aegis commit they match and each copy's SHA-256.

The check (ADR-035 Story 20) is `scripts/check-contract.sh` at the repository's top:
- `--recorded`, in `just test` and CI: each copy still has SOURCE's SHA-256.
- `<aegis-checkout>` (`just check-contract`, and `just test` when AEGIS_REPO is set): each copy matches Aegis's
  `main`, byte for byte, after a fetch (a failed fetch fails; `--no-fetch` uses the checkout as it is).
- `--refresh <aegis-checkout>`: copies both files from Aegis's `main` and rewrites SOURCE.
