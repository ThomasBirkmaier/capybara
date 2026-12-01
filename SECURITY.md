# Security Policy

Capybara iOS is a **local** app: no account, no server or backend, no telemetry, and no
third-party SDKs. All training data stays on the device in a local SwiftData store.

Data leaves the device only when the athlete explicitly asks for it: calendar events,
a PDF, a FIT file or image through the share sheet, a backup into a folder the athlete
picks, or an export into a folder for planning with Claude. The one network request the
app makes on its own is Apple's map tiles for the map of an imported ride; the route
itself stays on the phone.

## Reporting a vulnerability

Please report it privately through GitHub's private vulnerability reporting:
https://github.com/ThomasBirkmaier/capybara/security/advisories/new

Please don't open a public issue for a vulnerability.

This is a personal project with no formal SLA; reports are read on a best-effort basis.
