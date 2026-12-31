# Scripts

## Create screen templates
New screen flows are currently using the MVVM-Coordinator pattern. Run [Tools/Scripts/createScreen.sh](Tools/Scripts/createScreen.sh) to create a new screen and all its required dependencies.

Usage:
```
./createScreen.sh Folder MyScreenName
```

After that run `xcodegen` to regenerate the project.  

`createScreen.sh` script will create:

- `Folder` within the `/ElementX/Sources/Screens/`. Files inside will be named `MyScreenNameXxx`.
- `MyScreenNameScreenUITests.swift` within `UITests/Sources`
- `MyScreenNameViewModelTests.swift` within `UnitTests/Sources/Unit`


## Check translations
Gua ships en, pt-BR, es and fr. [check_translations.py](check_translations.py) fails when a pt-BR, es or fr user would see English: a missing or English-identical translation, a permission prompt without a translation, another language in the Xcode project, or (with `--base <sha>`) an English literal added to a SwiftUI text API, an alert or dialog, or a `title:`, `subtitle:`, `message:` or `placeholder:` argument outside previews. CI runs it from `.github/workflows/unit-tests.yml`.

```
Tools/Scripts/check_translations.py --base origin/develop
```

Lines in [translations_baseline.txt](translations_baseline.txt) are accepted without a translation. Add to it only in upstream sync PRs; a line that is no longer needed fails the check. A source line that really needs a literal can end with `// l10n-ignore`.

## Licensed artwork
Some artworks are licensed only for Gua's official apps. Their files are stored in the private repository `Gua-ra/gua-licensed-assets`. They are marked with `"restricted": true` in `manifest.json` and with `isRestricted` in `ChatArtwork`. Their names and credits are public.

- The TestFlight workflow runs [stage-licensed-assets.mjs](stage-licensed-assets.mjs), which verifies the SHA-256 checksums and copies the files to `ElementX/Resources/Wallpapers/Licensed/`. Git ignores this folder.
- Builds without the restricted files omit these artworks from the gallery and render their `fallback_preset` in chats that use them.
- CI fails if a restricted file is committed ([check-licensed-tree.mjs](check-licensed-tree.mjs)) or bundled in the unit test host (`ChatArtworkManifestTests`).

To include the files in a local build:

```
GUA_LICENSED_ASSETS_DIR=<store> node Tools/Scripts/stage-licensed-assets.mjs
```

To remove them, run the script without `GUA_LICENSED_ASSETS_DIR` and do a clean build.

To add a restricted artwork:

1. Follow `tools/wallpapers/README.md` in gua-android. The bake script updates `manifest.json` in this repository.
2. Add a case to `ChatArtwork` and return `true` for it in `isRestricted`.
3. Add the case and the file name to the expected restricted artworks in `ChatArtworkManifestTests`.

To run the tests:

```
node --test Tools/Scripts/stage-licensed-assets.test.mjs Tools/Scripts/check-licensed-tree.test.mjs
```
