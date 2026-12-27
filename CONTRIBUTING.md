# Contributing

Thank you for helping. Be kind to each other, and keep each pull request to one thing.

## Steps

1. Open an issue first for anything larger than a small fix.
2. Fork the repository and make a branch from `main`.
3. Make the change. Add a test that fails without it, where that is practical.
4. Run `./build.sh test`. Everything has to pass.
5. Open a pull request and say what changes for the person in front of the screen. Add a picture if the look changes.

A maintainer reviews every pull request and merges it.

## Licence of your work

You keep the copyright in what you write. By opening a pull request you agree that it is published under the
[MIT licence](LICENSE) of this project, and you confirm that you may do so. Do not copy code, fonts or pictures whose
licence does not allow it.

New source files start with these two lines:

```swift
// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech) and contributors
// SPDX-License-Identifier: MIT
```

## Commands

Building needs only Apple's Command Line Tools.

```bash
./build.sh build      # universal, ad-hoc signed MatrixSkull.saver
./build.sh test       # unit tests, then runs the bundle, mostly off screen, and saves build/*.png
./build.sh check      # the part of the tests that needs no display; GitHub runs it for pull requests without conflicts
./build.sh soak 600   # measures the CPU, GPU time and memory this saver uses, for a number of seconds
./build.sh show       # saves pictures of every stage of the skull to build/
./build.sh thumbnails # redraws the pictures shown in System Settings
./build.sh skull      # computes Resources/skull.map again after a change to the shape
./build.sh install    # copies it to ~/Library/Screen Savers for the current user
./build.sh uninstall  # moves the installed copy to the Trash
./build.sh package    # packs the installed copy into dist/ as one zip, and prints its SHA-256
```

The tests briefly put tiny windows in the corner of the screen, to check that frames reach the display. They fail while
the screen is locked or asleep, need a Mac with Metal, and take about four minutes.

Bundles are built in `~/Library/Caches/io.github.noukutech.MatrixSkull/`, not in the project, because iCloud adds attributes
to bundles in Documents that make code signing fail.

## Rules for the code

- Write a comment where a decision is not obvious, and say why, not what.
- Everything from outside can be hostile: options, files in the bundle and system messages. `RainOptions` and
  `BundledFiles` check them.
- No network, no other programs, no new permissions, no packages.
- Anything only the tests need belongs behind `TEST_HOOKS`. The released saver must not have it.
- After a change to a font or the skull map, update its line in `Sources/BundledFiles.swift`.
- Keep files under 500 lines where that makes sense.

## Map of the source

| Files in `Sources/` | What they do |
| --- | --- |
| `MatrixSkullView` | The view that macOS loads: starting, stopping, sleep, and the choice of the renderer |
| `RainSimulation`, `RainScene`, `RainSettings` | The rain without any drawing; its three layers with the skull and caption; speeds, sizes and times |
| `Skull`, `SkullMap`, `SkullStyle` | The characters of the skull, its shape from `Resources/skull.map`, and its three styles |
| `Caption`, `CaptionPainter` | The letters and fonts of the caption, and their drawing for both renderers |
| `Palette`, `Show`, `BurnIn` | The colours at a given time, the time that all displays share, and the movements that spare the screen |
| `MetalRainRenderer`, `FrameData`, `DrawableSource`, `GlyphAtlas`, `RainShaders` | Drawing on the GPU |
| `RainRenderer` | Drawing on the CPU whenever Metal does not deliver frames |
| `RainOptions`, `OptionsStore`, `OptionsPanel` | What people can choose, where it is kept, and the sheet for it |
| `BundledFiles` | Checks the size and checksum of the bundled fonts and the skull map before they are used |
| `TestSwitch`, `TestHooks` | What the tests can see and change; not in a released saver |
| `GlyphSet`, `FrameLimiter`, `Displays` | The characters of the rain, the frame rate, and which display sleeps |

`Tools/BakeSkull.swift` holds the shape of the skull. `Tests/*Tests.swift` are unit tests, `Tests/*Host.swift` run the
built bundle.

## Releasing (maintainers)

If the tag `v<version>` already exists for the version in `Info.plist`, released or not, first merge a pull request that
raises `CFBundleShortVersionString` and `CFBundleVersion`. Then work from a fresh clone of `main`, and merge nothing else
until the pre-release is there: GitHub may refuse to tag a commit that is no longer the newest one.

1. Run `./build.sh test`. GitHub only runs `check`, which cannot see what the saver shows on a display.
2. On GitHub, open Actions, Release, press "Run workflow" on `main`, and enter the commit that you tested, from
   `git rev-parse HEAD`. It builds the zip, tags the commit `v<version>`, makes a pre-release with the SHA-256 in the
   notes, and signs a statement that the zip was built from this repository. If it fails on the way, look at the
   releases first. If the pre-release is there with the zip and its checksum, nothing is left to do. Otherwise delete the
   draft, if there is one, and use "Re-run failed jobs" of that same run.
3. Put the SHA-256 on the NoukuTech product page as well, with its version and next to the one of the current release,
   because `Install.txt` tells people to compare them. Two places, because someone who takes over one of them could change
   the zip and the checksum there together.
4. Try it as people get it: download the zip with a browser in a fresh user account, follow `Install.txt`, choose the saver
   in System Settings, and install it once over an earlier version. Then take the pre-release mark away and choose "Set
   as the latest release".

Once, when the repository is made: turn on private vulnerability reporting in its security settings, or the link in
[SECURITY.md](SECURITY.md) does not work. Add an active ruleset for all tags that restricts updates and deletions
but not creations, with an empty bypass list, so that a version stays what it was.
