# Security Policy

## Security Model

MacBreeze deletes files on your behalf, so it is built to fail safe:

- **Local-first.** No telemetry, analytics, or accounts. The only network traffic is the user-started speed test (`speed.cloudflare.com`, `www.apple.com`).
- **Path guard.** Every deletion goes through `CoreKit.PathSafetyGuard`, which refuses system folders (`/System`, `/usr`, `/bin`…), the home folder itself, and top-level folders such as Desktop, Documents, and Downloads.
- **Trash first.** Large files, duplicates, similar photos, space analyzer, startup items, and uninstall leftovers are moved to the Trash. Smart Scan removes cache and log files directly, limited to what its rules matched.
- **Process isolation.** `MenuBarAgent` and `MainApp` run as the user. Root work is reserved for `PrivilegedHelper`, an on-demand XPC service that accepts only allow-listed paths (`/Library/Caches/`, `/Library/Logs/DiagnosticReports/`, `/var/db/diagnostics/`) plus `/usr/sbin/purge`, and quits after 30 idle seconds.

### Known limitations

- The privileged helper is **not installed** by the app yet, so no MacBreeze code runs as root in current builds.
- Before the helper ships, it must check the code signature of each connecting client and refuse paths that pass through symbolic links. Until then, do not install it by hand.

## Supported Versions

| Version | Supported |
| :--- | :--- |
| `0.1.x` (latest) | :white_check_mark: |

## Reporting a Vulnerability

Please **do not open a public issue**. Report privately through GitHub Security Advisories:
repository **Security** tab → **Advisories** → **Report a vulnerability**
(`https://github.com/xmllein/MacBreeze/security/advisories/new`).

Especially relevant: anything that makes MacBreeze delete, move, or overwrite files outside what the user selected; privilege escalation through the helper or XPC; path traversal or symlink tricks in cleanup rules; and leaks of file lists or other personal data.

### What to include

- A description of the issue and its impact.
- MacBreeze version, macOS version, and architecture (`arm64` or `x86_64`).
- Steps to reproduce or a minimal proof of concept.

### Response

- **Acknowledgement** within 3 business days.
- **Fix**: critical and high-severity issues get a patch release first, and are disclosed once users can update.
