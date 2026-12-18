# Security Policy

## Security Model

MacBreeze deletes files on your behalf, so it is built to fail safe:

- **Local-first.** No telemetry, analytics, or accounts. The only network traffic is the user-started speed test (`speed.cloudflare.com`, `www.apple.com`).
- **Path guard.** Every deletion goes through `CoreKit.PathSafetyGuard`, which refuses system folders (`/System`, `/usr`, `/bin`…), the home folder itself, and top-level folders such as Desktop, Documents, and Downloads.
- **Trash first.** Large files, duplicates, similar photos, space analyzer, startup items, and uninstall leftovers are moved to the Trash. Smart Scan removes cache and log files directly, limited to what its rules matched.
- **Process isolation.** `MenuBarAgent` and `MainApp` run as the user. Root work is reserved for `PrivilegedHelper`, an on-demand XPC service that accepts only allow-listed paths (`/Library/Caches/`, `/Library/Logs/DiagnosticReports/`, `/var/db/diagnostics/`) plus `/usr/sbin/purge`, and quits after 30 idle seconds.

### Privileged helper

The helper is optional. It is installed only when you click **Install helper** in *Settings & Permissions*, which registers it with `SMAppService.daemon(plistName:)`; macOS then asks you to allow it in *System Settings → General → Login Items*. Until you do, nothing from MacBreeze runs as root. You can remove it from the same page.

- **Only MacBreeze can call it.** Every XPC connection gets a code-signing requirement (`NSXPCConnection.setCodeSigningRequirement`). In signed releases the client must be signed by the same Apple Developer team with the identifier `com.macbreeze.main` or `com.macbreeze.agent`. In ad-hoc local builds, which have no team, those identifiers are pinned to the code hash (cdhash) of the copies inside the same `MacBreeze.app`. Unsigned clients, other apps, and anything the helper cannot verify are refused; if the helper cannot build the requirement, it refuses every connection.
- **No symlink tricks.** The allow-listed folders are writable by administrators, so string checks are not enough. For each path the helper rejects `.` and `..`, resolves the allow-listed folder with `realpath`, checks every component below it with `lstat`, refuses the path if any folder on the way is a symbolic link, and checks the `realpath` result against the allow-list again. It then deletes through file descriptors opened with `O_NOFOLLOW` from `/` down, so a folder swapped for a symlink after the check makes the deletion fail instead of following it. Symlinks inside a deleted folder are removed as links, never followed, and other volumes are not crossed.
- **Freed space** is measured recursively (`FastDirectoryWalker.scanDirectory`) before deletion, minus anything left behind if a deletion fails part-way.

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
