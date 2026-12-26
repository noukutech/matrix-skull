# Security

Please do not open a public issue for a security problem. Use
[Report a vulnerability](https://github.com/noukutech/matrix-skull/security/advisories/new) instead; only the maintainers
can see it. Only the latest release gets fixes.

## What the saver does and does not do

- It never goes online, starts no other programs and reads only its own files and options.
- It opens only files from its bundle whose size and SHA-256 are known.
- It is signed without an Apple developer identity, so macOS cannot tell who made a copy. Compare the SHA-256 of the
  download before you open it.

## Known limits

- The caption is visible to everybody while the saver runs, also over a locked screen, and is stored as plain text.
- Another program running as you can change the options, replace the saver, or stop its picture with a system message.
  macOS gives a screen saver no means against that.
