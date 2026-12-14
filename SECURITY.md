# Security

If you find a security problem in Kwotabar, please **don't open a public issue**. Report it privately instead: on the repository's **Security** tab, click **Report a vulnerability**. Only the maintainer can see it.

Things that count as security problems include:

- Kwotabar reading, storing, logging or sending your password, cookies or tokens.
- Kwotabar sending anything to claude.ai other than its two read-only GET requests, or asking Codex for anything other than your rate limits.
- Kwotabar sending information about you anywhere else.

How Kwotabar is meant to handle your data is described in the [Privacy](README.md#privacy) section of the README.

Kwotabar for macOS is signed with a Developer ID certificate and notarized by Apple. Only download it from this repository's Releases page.
