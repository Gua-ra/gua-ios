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
Artwork licensed to Gua for its official apps only is restricted: its name, credit and `manifest.json` entry stay public, with `"restricted": true` in `ElementX/Resources/Wallpapers/manifest.json` and `isRestricted` in `ChatArtwork`, but its file lives in the private repository `Gua-ra/gua-licensed-assets`, laid out as `wallpapers/<file>` with the exact bytes the manifest's `sha256` pins.

The TestFlight workflow checks that repository out to `.licensed-store` with a token from a GitHub App that can only read it, and runs [stage-licensed-assets.mjs](stage-licensed-assets.mjs) with `--require`, which copies each restricted file into the git-ignored `ElementX/Resources/Wallpapers/Licensed/` after checking its sha256. That folder ships inside `Wallpapers/` of the app. The workflow uploads only the archive's dSYMs, never the app.

Ordinary CI checks that this holds. [check-licensed-tree.mjs](check-licensed-tree.mjs) fails if a tracked file has the name or the bytes of a restricted file, Git LFS pointers included, or sits in `.licensed-store/` or `ElementX/Resources/Wallpapers/Licensed/`. `ChatArtworkManifestTests` fails if the app the unit tests run in holds a restricted file.

A build without the store, such as a fork, a local build or a test run, needs nothing: the artwork is left out of the gallery and the photo credits, and a chat themed with it shows its fallback preset under that preset's name. Tests and previews never show a restricted artwork, even in a build that holds it. To build with the store locally, run the stage script before building, then run it again without a store and do a clean build to take the file out:

```
GUA_LICENSED_ASSETS_DIR=<store> node Tools/Scripts/stage-licensed-assets.mjs [--require]
node Tools/Scripts/check-licensed-tree.mjs
node --test Tools/Scripts/stage-licensed-assets.test.mjs Tools/Scripts/check-licensed-tree.test.mjs
```

A new restricted artwork needs its entry with `"restricted": true` in gua-android's `tools/wallpapers/photos.json`, a bake with `--licensed`, its file committed to the private store, the new `manifest.json` copied here, and its `ChatArtwork` case listed in `isRestricted`.
