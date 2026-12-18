## Summary

<!-- What does this PR change, and why? -->

## Related Issue

<!-- Closes #123 -->

## Checklist

- [ ] `swift test` passes locally
- [ ] Built and tried with `./scripts/dev-app.sh` (or `make bundle`) on macOS
- [ ] No new compiler warnings (`./scripts/check-warnings.sh build.log`)
- [ ] No network requests, telemetry, or analytics introduced
- [ ] Anything that deletes files goes through `PathSafetyGuard`, prefers the Trash, and has a test that checks what is kept
- [ ] New or changed cleanup rules: tested with a local rule file, and the risk level fits
- [ ] Updated `README*.md`, `CHANGELOG.md`, or `docs/` where users or contributors would notice the change
