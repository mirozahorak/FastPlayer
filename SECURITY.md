# Security Policy

## Supported versions

Security fixes go into the latest release only. FastPlayer updates are published on the
[Releases](https://github.com/mirozahorak/FastPlayer/releases) page.

## Reporting a vulnerability

Please **do not** open a public issue for a security problem.

Report it privately through GitHub instead: open the repository's **Security** tab and choose
**Report a vulnerability**. Include:

- what you found and why it matters,
- the FastPlayer version (FastPlayer › About FastPlayer) and your macOS version,
- steps or a sample file that reproduce it.

You should get a first answer within a week. Once a fix is released, you are credited in the
release notes unless you would rather not be.

## What is in scope

- Crashes or memory corruption triggered by a media file, playlist or stream FastPlayer opens.
- Anything that lets a file or stream escape the App Sandbox or read files the user did not choose.
- Problems in the signed and notarized builds published on the Releases page.

FastPlayer has no accounts, no analytics and no server of its own. It reads only the files you
open and connects only to the stream addresses you enter (File › Open URL…).
