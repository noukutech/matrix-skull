# Matrix Skull

A free screen saver for the Mac: glowing characters fall like rain, and out of them a slowly turning skull forms with a
caption below it. A small gift from [NoukuTech](https://github.com/noukutech).

https://github.com/user-attachments/assets/7e64d146-4548-4e69-a9fd-66717805c712

*Video, 30 seconds, with sound: the skull forming out of the green rain. Press play.*

- **Three ways to form.** Falling drops light the skull up, a bright line scans it in like a hologram, or a swarm of
  characters flies together. They take turns in a shuffled order.
- **Your own look.** Speed, density, character size, colours, all times, the styles and the words can be changed.
- **All displays together.** Every display shows the same skull at the same time.
- **Easy on the screen.** Skull, caption and rain move very slowly, to make burn-in on OLED screens less likely.
- **Private.** It never goes online, sends nothing anywhere and starts no other programs.

You need macOS 26 or later, on Apple silicon or Intel.

## Install

There are two ways. Both install it for your user only and need no administrator.

### Download

1. Get `MatrixSkull-<version>.zip` from the [latest release](https://github.com/noukutech/matrix-skull/releases/latest).
   Safari unpacks downloads by itself. To keep the zip, first turn off Safari > Settings > General > Open "safe" files
   after downloading.
2. **Check it before you open it.** Open Terminal, type `shasum -a 256` and a space, drag the zip into the window and
   press Return. Compare the result with the SHA-256 in the release notes, and once Matrix Skull is listed on the
   product page of NoukuTech, also with the one there: whoever takes over one of the two cannot change the other.
   **If any of them differs, stop**, delete the file and [tell us](#report-a-problem).
3. Double-click the zip, then `MatrixSkull.saver`, and install it for this user.
4. Open System Settings > Wallpaper, click Screen Saver, choose Custom, then Other, and pick Matrix Skull.

If the Options button there does nothing, quit System Settings and open it again.

The saver is not notarized by Apple, so macOS will probably block it the first time. `Install.txt` in the zip explains
what to do then: System Settings > Privacy & Security > Open Anyway. A Mac that a company or school manages may not
offer that.

### Clone and build

You need Apple's free Command Line Tools for macOS 26 or later, not the whole of Xcode. `xcode-select --install` gets
them, and Software Update keeps them current.

```bash
git clone https://github.com/noukutech/matrix-skull.git
cd matrix-skull
./build.sh install
```

Then choose it as in step 4 above. To update, run `git pull` and `./build.sh install` again, then log out and back in,
because macOS keeps a loaded screen saver in memory. `./build.sh uninstall` moves it to the Trash.

The script only replaces or removes a copy that it installed itself. If you installed the download before, or if
uninstalling does not work, choose Go > Go to Folder in the Finder, type `~/Library/Screen Savers` and move
`MatrixSkull.saver` to the Trash.

Did you have it under its old name, Matrix Rain? Matrix Skull does not replace that one and starts with its own options.
Choose Matrix Skull, then move `MatrixRain.saver` from the same folder to the Trash.

## Report a problem

Open an [issue](https://github.com/noukutech/matrix-skull/issues/new/choose). Say what you expected, what happened, your
macOS version, your Mac and how many displays you use. Ideas are welcome there too.

Found a security problem? Please report it privately, as [SECURITY.md](SECURITY.md) explains.

## Change something

Fixes and new features are welcome:

1. For anything larger than a small fix, open an issue first, so that nobody works for nothing.
2. Fork the repository and make a branch.
3. Make the change, add a test and run `./build.sh test`.
4. Open a pull request.

Nobody changes `main` directly. [CONTRIBUTING.md](CONTRIBUTING.md) has the details and a map of the source.

## Licence

[MIT](LICENSE), copyright © 2026 Nouku Technologies India Private Limited (NoukuTech). The caption fonts belong to their
authors and keep their own licences; see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

This is an independent project. It has no connection with the film The Matrix or its owners.
