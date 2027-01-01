# F-Droid packaging draft

These files describe the original v1.6.0 candidate. For a new release, use the
`fdroid-metadata` artifact from the [release workflow](../../.github/workflows/release.yml)
with the patch and srclibs from that same tag. The [ARM64 build script](../../tool/build_release_arm64.sh)
sets the actual release commit and version, builds the unsigned APK, and adds
the signed GitHub reference and certificate fingerprint to the review metadata.
The original v1.6.0 APK cannot serve as that reference.

The [original request](https://gitlab.com/fdroid/fdroiddata/-/merge_requests/61941)
was closed under the six-month maintenance policy. Use the
[resubmission draft](submission.md) to prepare a fresh review with a current
release.

## Verify a published ARM64 APK

Start from a clean checkout of the release tag without signing credentials. Download its signed
`app-arm64-v8a-release.apk` to a separate directory and set `signed` to the
absolute path. Use the image pinned by the tag's
[ARM64 workflow](../../.github/workflows/arm64-build.yml). The build fetches
the pinned sources and runs the F-Droid scanner. No signing key is needed.

```bash
set -euo pipefail
output=$(mktemp -d)
image=$(awk '/registry.gitlab.com\/fdroid\/fdroidserver@sha256:/ {print $1}' .github/workflows/arm64-build.yml)
docker run --rm -v "$PWD:/source:ro" -v "$output:/output" -v "$signed:/signed.apk:ro" \
  --entrypoint bash "$image" -ec '
    source /etc/profile.d/bsenv.sh
    bash /source/tool/build_release_arm64.sh "$1"
    python3 - <<PY
import sys
sys.path.insert(0, "/home/vagrant/fdroidserver/fdroidserver")
import apksigcopier
apksigcopier.do_copy(
    "/signed.apk", "/output/unsigned-arm64.apk", "/output/reconstructed.apk",
    v1_only=None, exclude=apksigcopier.exclude_meta,
)
PY
    "$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --print-certs /output/reconstructed.apk
    cmp /signed.apk /output/reconstructed.apk
  ' verify "$(git rev-parse HEAD)"
sha256sum "$signed" "$output/reconstructed.apk"
```

Compare the certificate with `AllowedAPKSigningKeys` in the generated YAML.
The signature check and byte comparison must both pass. Retain the output
and build log with the release revision. F-Droid still needs its own build.

### Local verification of v1.6.3

On December 31, 2026, a clean build of
[v1.6.3](https://github.com/FOSScanner/fosscanner-app/releases/tag/v1.6.3)
at `606ecd21e371c5e79f238a5f477b2eeda219b10b` passed the F-Droid source
and binary scans for `com.fosscanner.app:2014`. The unsigned ARM64 APK
passed the 16 KiB alignment check. Copying the published signature with
`apksigcopier` produced a valid APK that matched the GitHub download byte
for byte. The certificate matched the release metadata.

| Input or result | SHA-256 |
| --- | --- |
| Buildserver image | `dee12d536b891127ee984a699ce6542486f652b740f9f8ed56a9fa5b9c8a2bf2` |
| Unsigned ARM64 APK | `a54c9dce9c958f0a4b2e7da4a79c1295c55fa3f5809fd310104a17facfe1d273` |
| Reconstructed and published ARM64 APKs | `a8ab236a4f646d6db55bdeba4963e56363d222b43f84aee8a02fd07c37bd284c` |
| Signing certificate | `b932b6bcc32585c3ae6e199f3b1ccb5e92fe5ff5ef3feaebff05f858d7a68ff5` |

## Historical v1.6.0 candidate

For testing the original candidate, copy `metadata/` and
`srclibs/` into a disposable, current `fdroiddata` checkout; reuse its existing
`flutter` and `opencv` srclibs. From that checkout:

```sh
fdroid rewritemeta --list com.fosscanner.app
fdroid lint com.fosscanner.app
fdroid build --test --server com.fosscanner.app:2011
```

The first two commands check metadata, not builder compatibility. The last
requires a configured F-Droid build server; retain its source scan and build
logs. Run `fdroid scanner --exit-code /path/to/output.apk` on its output. No
upstream keystore or debug signing should be used.

**Source selection:** the recipe pins public packaging-candidate commit
`d6b11d09611ed5ee94ad7932a5c588e018e67778` on
`build/fdroid-v1.6.0-candidate`. It is based on immutable v1.6.0 and includes the
unsigned-build option, corrected store metadata and native attribution fix.
The source revision was a packaging candidate for review.

**Why the patch:** the recipe patch removes the JitPack repository/dependency
and selects the `standard` (non-OpenMP) OCR library from source. OpenCV and KleidiCV are supplied as extracted sources,
not as prebuilt libraries or a network download by the Flutter native hook.
The ARM64 split adds 2000 to the pubspec build number. OpenCV records the pinned
source revision and omits the build timestamp and host kernel version. Automatic recipe updates
are disabled because new Flutter and native versions need their own input audit.

**Source scanning:** exclusions apply to identified OpenCV samples/tests and
Leptonica fuzzer corpora, not production libraries. Nine locked pub packages
also ship unused example Gradle scripts containing dynamically constructed Maven
URLs. A cold Flutter tool bootstrap additionally resolves `analyzer` 10.1.0
(example executable) and `archive` 3.6.1 (sample ZIP and test resources). The
recipe removes those example scripts and fixtures, not either package’s `lib/`
code. Recheck the paths when changing versions. There are no `scanignore` or
`scandelete` rules.

See the [candidate validation](../../docs/releases/fdroid-attribution-fix.md)
and [preflight history](../../docs/releases/fdroid-preflight.md) for what was
actually exercised locally. The complete local CI-image F-Droid build and
artifact checks passed for the pinned candidate. Subsequent
[device acceptance](../../docs/releases/fdroid-device-acceptance.md) covers a
throwaway-signed copy on Android 16, with evidence types and the monitor-photo
OCR limitation retained. This is not official F-Droid-signature acceptance.
The [packaging refresh](../../docs/releases/fdroid-packaging-refresh.md) records
current metadata checks and a refreshed scan of the existing unsigned APK;
it is not a new complete build. A hosted fdroiddata pipeline, inclusion review,
F-Droid signing and official signed-device acceptance remain separate gates.

For a first inclusion, use the upstream [contribution guide](https://gitlab.com/fdroid/fdroiddata/-/blob/master/CONTRIBUTING.md)
and [new-app MR checklist](https://gitlab.com/fdroid/fdroiddata/-/blob/master/.gitlab/merge_request_templates/Default.md).
The `fdroiddata` CI build job uses its `buildserver-trixie` Docker image. A branch
pipeline in an authorized public fork can test the recipe before opening the
inclusion MR. Neither step is necessary to run local metadata checks.
