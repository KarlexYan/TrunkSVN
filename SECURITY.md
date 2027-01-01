# Security Policy

## Local-First Architecture

TrunkSVN is a strictly local macOS Subversion client:

- All repository operations execute directly through your local `svn` binary against your own SVN server — no third-party proxy or relay servers are ever used.
- TrunkSVN collects **zero telemetry, analytics, or crash uploads**.
- Credentials are stored in your **macOS Login Keychain** by default (or kept strictly in volatile memory when **Session-Only** mode is enabled in *Settings → Credentials*).
- The only external network request TrunkSVN makes on its own is the optional **GitHub Release update check** (`api.github.com`), which can be disabled anytime in *Settings → General*.
- The embedded `Finder Sync Extension` communicates only with the local TrunkSVN host process over loopback (`127.0.0.1:47621`).

## Reporting a Vulnerability

If you discover a security issue (such as credential handling, command/argument injection, or sandbox escape), please **do not** open a public issue. Instead, report it privately via GitHub Security Advisories on this repository so it can be investigated and patched responsibly.
