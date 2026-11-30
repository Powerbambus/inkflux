# Security Policy

InkFlux is a hobby project maintained by one person. I take security reports seriously, but I can only offer best-effort handling: there is no bug bounty and no guaranteed response time.

## Supported versions

Only the latest release receives security fixes. Please update before reporting, and check that the problem still exists in the newest version.

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Use one of these private channels:

1. **GitHub private vulnerability reporting** (preferred): go to the *Security* tab of https://github.com/Powerbambus/inkflux and choose *Report a vulnerability*.
2. **Email:** support@heine-studios.de, with "InkFlux security" in the subject.

Please include:

- the InkFlux version and platform (Android, Linux),
- a description of the problem and its impact,
- steps to reproduce, or a proof of concept,
- whether you want to be credited in the fix notes.

## What to expect

- I will try to confirm receipt within 7 days.
- I will tell you whether I consider the report valid, and what I plan to do.
- Fixes ship in a new release. I ask you to keep the details private until a fixed version is available, or for 90 days after your report, whichever comes first.
- If you want, you will be credited in the changelog.

## Scope

In scope:

- the InkFlux app (Android and Linux builds from the official releases),
- the handling of notes, imported and exported files (ONF, PDF) and the local storage,
- the Nextcloud/WebDAV sync, including how credentials are stored and sent.

Out of scope:

- problems in third-party software that InkFlux uses (Flutter, PDFium, pdfrx, Nextcloud itself). Please report those upstream. If InkFlux uses a vulnerable version, tell me and I will update.
- attacks that need a rooted or already compromised device, or physical access to an unlocked device,
- misconfigured servers of the user (for example a Nextcloud without HTTPS),
- denial of service by deliberately huge or broken files, unless it can corrupt existing notes.

## Design notes relevant to security

- Sync credentials are kept in the platform's secure storage (Android Keystore, libsecret on Linux), not in plain files.
- Android's automatic backup is turned off, so notes are not copied to Google's backup.
- InkFlux has no accounts, no analytics and no telemetry. See [PRIVACY.md](PRIVACY.md).
- Release APKs are signed. You can check the signing certificate with `apksigner verify --print-certs`. APKs from F-Droid are signed by F-Droid and have a different signature.
