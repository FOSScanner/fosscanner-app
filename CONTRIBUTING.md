# Contributing to FOSScanner

Thanks for considering a contribution. This is a small, privacy-first FOSS
project — issues and PRs of any size are welcome.

## Development setup

Use **Flutter 3.44.0 / Dart 3.12**, matching CI and `.flutter-version`.

```bash
flutter pub get
flutter run

# Checks used by CI
flutter analyze
flutter test
```

### Android permission verification

The verifier uses only Python's standard library:

```bash
python3 -m unittest discover -s test/tool -p '*_test.py'
```

With Flutter's Android SDK configuration (`android/local.properties`) and Gradle
wrapper already initialized, inspect the release manifest without building an
APK or configuring a signing key:

```bash
(cd android && ./gradlew :app:processReleaseManifest)
python3 tool/check_android_permissions.py \
  build/app/intermediates/merged_manifests/release/processReleaseManifest/AndroidManifest.xml
```

This verifies declarations, not device behavior. Camera capture, barcode reading,
gallery import, and sharing still need API 28 and current-API device coverage.
The separate [temporary-document cache review](docs/temporary-document-cache-review.md)
records the unresolved plugin-copy lifetime/ownership work; permission minimization
does not clean up those files.

### Build from source

```bash
# Signed Android APKs; configure your release keystore first
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64

# iOS build check on macOS, without device signing
flutter build ios --no-codesign
```

For Android signing, copy and configure
[`android/key.properties.example`](android/key.properties.example). Keep the
real properties file and keystore out of git; never share signing credentials.

For F-Droid packaging tests only, use a clean checkout **without**
`android/key.properties` or private signing material:

```bash
flutter pub get --enforce-lockfile
ORG_GRADLE_PROJECT_fdroidUnsigned=true flutter build apk --no-pub --release \
  --split-per-abi --target-platform android-arm64
```

This is an unsigned smoke test. The [release workflow](.github/workflows/release.yml)
uses the [F-Droid recipe](contrib/fdroiddata/metadata/com.fosscanner.app.yml)
for ARM64, then signs the result with the existing GitHub release key. Obtainium
downloads those same GitHub APKs. The workflow saves matching metadata with the
release commit and certificate fingerprint for F-Droid review.

See the [F-Droid packaging guide](contrib/fdroiddata/README.md) for the
reproducible build and signature checks.

### Android debug builds with Docker

For a containerized **debug** Android build:

```bash
# Produces ARMv7 and ARM64 debug APKs in ./docker-output/
docker compose run --rm build-apk
```

The Docker service pins a Flutter image and uses the x86_64 Android toolchain.
Apple Silicon uses Docker Desktop emulation; native ARM64 Linux needs amd64
emulation configured. Builds are limited to two CPUs and 4 GiB RAM with no extra
swap; Gradle and OpenCV parallelism are also bounded. Leave at least 4 GiB
available. These limits contain resource use but do not guarantee every build
will finish with that memory budget.

<details>
<summary>Runtime memory limits</summary>

Image admission counts encoded buffers held by pages, pending/active draft
saves, and Undo, counting shared allocations once. Deleting a page may not free
that budget immediately. Editors and PDF export share a processing queue;
export blocks document mutation until generation and sharing finish.

These are admission estimates, not a hard process-memory limit. Decoded image
caches, native OpenCV/OCR allocations, worker copies, and the finished PDF add
memory beyond the estimate. Lower-memory device profiling is still needed.

</details>

## Commit messages: Conventional Commits

This repo's versioning and `CHANGELOG.md` are generated automatically by
[Release Please](https://github.com/googleapis/release-please) from commit
messages on `main`, following [Conventional
Commits](https://www.conventionalcommits.org/). Please prefix commits (or
at minimum, squash-merged PR titles) accordingly:

| Prefix | Effect |
|---|---|
| `fix: ...` | Patch release (bug fixes) |
| `feat: ...` | Minor release (new features) |
| `feat!: ...` or a `BREAKING CHANGE:` footer | Major release |
| `docs:`, `chore:`, `refactor:`, `test:`, `ci:` | No version bump, but recorded |

A commit that doesn't follow this format still merges fine — it just won't
show up correctly in the next automated changelog entry.

Commits should be attributed to their actual human author. Please don't
add `Co-Authored-By` trailers for AI coding assistants.

## Pull requests

- Base your branch on `dev` and open pull requests against `dev`, not
  `main`. `main` only advances when `dev` is deliberately promoted for a
  release — PRs opened against it directly won't be merged there.
- Keep PRs focused — one logical change per PR is easier to review and
  keeps `git bisect` useful.
- CI (`flutter analyze` + `flutter test`) must pass before merge.
- For anything touching `document_processor_native.dart` or the OpenCV
  bindings, please test on a real device or emulator — `flutter_test`'s
  fake-time test binding doesn't reliably exercise the native image
  pipeline.

## Reporting bugs / requesting features

Use the issue templates to report whether a problem occurs on Android or iOS,
plus the Flutter version. That platform report is usually the first thing
needed to reproduce an issue in this codebase.

## Security

See [SECURITY.md](SECURITY.md) for how to report a vulnerability privately
instead of opening a public issue.
