# Matrix Rain

A native macOS screen saver: film-style falling characters in three depths, drawn on the GPU. Requires macOS 26 or later, Apple silicon or Intel.

Within a minute a slowly turning skull forms in the middle of the screen with a caption below it. It stays for 30 seconds,
and after 30 seconds of rain the next one forms in another way. Once all three ways have had their turn, there is a minute
of rain. Green is the main colour, with slow visits to cyan, amber and red.

The skull forms in three ways, in a shuffled order and never the same one twice in a row: falling drops light it up, a
bright line scans it in like a hologram, or a swarm of characters flies together. All displays show the same one.

The Options button in System Settings changes the rain, the colours, all these times, the styles and the words. The
options are kept separately for each user and Mac.

To spare OLED screens, everything moves very slowly by up to a hundredth of the screen height, each skull comes in a
slightly different place, and the caption gets darker once there was time to read it. The options can turn that off. It
makes ghosts less likely but cannot rule them out; only a display that turns off after a while does that.

The tests briefly put one tiny window in the corner of the screen, to check that frames reach the display. This check
fails while the screen is locked or asleep.

Building needs only the Command Line Tools, not full Xcode.

```bash
./build.sh build      # universal, ad-hoc signed MatrixRain.saver
./build.sh test       # unit tests, then runs the bundle, mostly off screen, and saves build/*.png
./build.sh soak 600   # measures the CPU, GPU time and memory this saver uses, for a number of seconds
./build.sh show       # saves pictures of every stage of the skull to build/
./build.sh thumbnails # redraws the pictures shown in System Settings
./build.sh skull      # computes Resources/skull.map again after a change to the shape
./build.sh install    # copies it to ~/Library/Screen Savers for the current user
./build.sh uninstall  # moves the installed copy to the Trash
./build.sh package    # packs the installed copy into dist/ as one zip for other Macs
```

The bundle is built in `~/Library/Caches/local.hobby.MatrixRain/`, not in the project, because iCloud adds attributes
to bundles in Documents that make code signing fail.

After installing, choose Matrix Rain in System Settings under the screen saver options, in the "Other" group.
If an older version still shows after an update, log out and back in: macOS keeps loaded savers in memory.

## Layout

- `Sources/RainSimulation.swift`: the rain model, with no drawing code
- `Sources/RainScene.swift`: three layers of rain, the skull and the caption, sized for a view and moved on together
- `Sources/RainSettings.swift`: speed, density, colours, character size, glow and all timings of the skull
- `Sources/BurnIn.swift`: the small movements that spare the screen
- `Sources/RainOptions.swift`, `OptionsStore.swift`, `OptionsPanel.swift`: what people can choose, where it is kept, and the
  sheet in which they choose it
- `Sources/Palette.swift`: the colours and the stage of the show at a given time
- `Sources/Skull.swift`, `SkullMap.swift`: the skull's characters, lit through a map from `Resources/skull.map`
- `Sources/SkullStyle.swift`: the order of the three styles, the hologram's rows and the flight of the swarm
- `Sources/Caption.swift`, `CaptionPainter.swift`: the caption's letters and fonts, and its drawing for both renderers
- `Sources/GlyphSet.swift`: the characters and the macOS font they come from
- `Sources/MetalRainRenderer.swift`, `FrameData.swift`, `DrawableSource.swift`, `GlyphAtlas.swift`, `RainShaders.swift`:
  draw on the GPU
- `Sources/RainRenderer.swift`: draws on the CPU, without rain or skull bloom, whenever Metal does not deliver frames
- `Sources/FrameLimiter.swift`: limits the frame rate to 60, or 30 in the small preview
- `Sources/MatrixRainView.swift`: the `ScreenSaverView` that macOS loads
- `Resources/`: thumbnails for System Settings and the skull map; `Resources/Fonts/` holds the caption's fonts from
  [google/fonts](https://github.com/google/fonts), each with its licence; they are only used by the saver, not installed
- `Tools/BakeSkull.swift`: the shape of the skull
- `Tests/`: unit tests and the off-screen bundle host
- `Packaging/Install.txt`: the guide that goes into the zip

The bundle is signed ad hoc and not notarized, so another Mac will probably block it once; the guide says what to do then.
