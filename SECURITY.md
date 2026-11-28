# Security Policy

## Supported versions

| Version | Supported |
|---|---|
| `main` | ✅ |
| older tags | ❌ |

## Reporting a vulnerability

**Please do not open a public issue.** Use GitHub's private reporting instead:
**[Report a vulnerability](https://github.com/VVMarkov24/SWAP/security/advisories/new)**.

Include what you found, how to reproduce it and the impact you expect. We aim to acknowledge reports within 72 hours and to agree a fix and disclosure date with you.

## Threat model (current build)

SWAP currently runs entirely on-device: no server, no accounts, no network calls. The areas most worth scrutiny are:

- **Persistence** — the local JSON store, its schema migration and corrupt-file handling.
- **Handover codes** — 4-digit codes with a 5-attempt lockout per receiver.
- **On-device AI** — prompt-injection via listing text, and whether model output can reference items that do not exist.
- **Allocation integrity** — any path that lets an item or participant end up in two live proposals.
