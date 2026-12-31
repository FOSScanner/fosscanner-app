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
release. The instructions below document the historical candidate.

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
It is not a new release tag or an assertion of device acceptance. The normal
upstream preparation PR still targets `dev` without importing release-only
version commits.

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
The
`fdroiddata` CI build job uses its `buildserver-trixie` Docker image. A branch
pipeline in an authorized public fork can test the recipe before opening the
inclusion MR. Neither step is necessary to run local metadata checks.
