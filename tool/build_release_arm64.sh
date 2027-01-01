#!/usr/bin/env bash
# Run inside the pinned F-Droid buildserver image with /source mounted read-only.
set -euo pipefail
source /etc/profile.d/bsenv.sh
cd "$home_vagrant"
app=com.fosscanner.app
revision=$1
[[ $revision =~ ^[0-9a-f]{40}$ ]]
version=$(awk '$1 == "version:" {print $2}' /source/pubspec.yaml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[1-9][0-9]*$ ]]
code=$((2000 + ${version##*+}))

# Use the same metadata, source patch, scanner and build tools as fdroiddata.
# The checked-in recipe records a candidate; substitute the validated release.
mkdir -p metadata srclibs logs tmp
cp -r /source/contrib/fdroiddata/metadata/"$app" metadata/
sed -e "s/^    commit: .*/    commit: $revision/" \
    -e "s/^  - versionName: .*/  - versionName: ${version%+*}/" \
    -e "s/^    versionCode: .*/    versionCode: $code/" \
    -e "s/^CurrentVersion: .*/CurrentVersion: ${version%+*}/" \
    -e "s/^CurrentVersionCode: .*/CurrentVersionCode: $code/" \
    -e '/^MaintainerNotes: |$/,/^AutoUpdateMode:/ { /^AutoUpdateMode:/!d; }' \
    /source/contrib/fdroiddata/metadata/"$app.yml" > "metadata/$app.yml"
cp /source/contrib/fdroiddata/srclibs/*.yml srclibs/
printf 'RepoType: git\nRepo: https://github.com/flutter/flutter.git\n' > srclibs/flutter.yml
printf 'RepoType: git\nRepo: https://github.com/opencv/opencv.git\n' > srclibs/opencv.yml

# fdroid build --on-server prepares existing srclibs but skips their checkout.
# Fetch the exact revisions from the recipe before handing control to fdroid.
python3 - "metadata/$app.yml" <<'PY'
from pathlib import Path
import subprocess
import sys
import yaml

recipe = yaml.safe_load(Path(sys.argv[1]).read_text())
for spec in recipe["Builds"][0]["srclibs"]:
    name, revision = spec.split("@")
    library = yaml.safe_load(Path("srclibs", name + ".yml").read_text())
    directory = Path("build/srclib", name)
    subprocess.run(["git", "init", "-q", directory], check=True)
    subprocess.run(["git", "-C", directory, "remote", "add", "origin", library["Repo"]], check=True)
    # Flutter derives the SDK version from the release tag in its Git checkout.
    ref = revision
    if name == "flutter":
        tag = "refs/tags/" + Path("/source/.flutter-version").read_text().strip()
        ref = f"{tag}:{tag}"
    subprocess.run(["git", "-C", directory, "fetch", "--depth=1", "origin", ref], check=True)
    if name == "flutter":
        tagged = subprocess.check_output(["git", "-C", directory, "rev-parse", tag + "^{commit}"], text=True)
        if tagged.strip() != revision:
            raise SystemExit("Flutter tag does not match the pinned revision")
    subprocess.run(["git", "-C", directory, "checkout", "-q", "--detach", revision], check=True)
PY

sdkmanager platform-tools 'build-tools;31.0.0'
git init -q "$fdroidserver"
git -C "$fdroidserver" fetch --depth=1 https://gitlab.com/fdroid/fdroidserver.git \
    fc2c86473e66a44fc641f403c338a8b2cccfad88
git -C "$fdroidserver" checkout -q --detach FETCH_HEAD
chown -R vagrant:vagrant "$home_vagrant"
sudo -u vagrant env HOME="$home_vagrant" GRADLE_USER_HOME="$home_vagrant/.gradle" \
    ANDROID_HOME="$ANDROID_HOME" ANDROID_SDK_ROOT="$ANDROID_HOME" \
    PATH="$fdroidserver:$PATH" PYTHONPATH="$fdroidserver:$fdroidserver/examples" \
    "$fdroidserver/fdroid" build --test --on-server --refresh-scanner --scan-binary \
    --no-tarball "$app:$code"
cp "tmp/${app}_$code.apk" /output/unsigned-arm64.apk

# The reference APK is only available after GitHub has signed and published it.
cat >> "metadata/$app.yml" <<'EOF'

Binaries: https://github.com/FOSScanner/fosscanner-app/releases/download/v%v/app-arm64-v8a-release.apk
AllowedAPKSigningKeys: b932b6bcc32585c3ae6e199f3b1ccb5e92fe5ff5ef3feaebff05f858d7a68ff5
EOF
PYTHONPATH="$fdroidserver:$fdroidserver/examples" "$fdroidserver/fdroid" rewritemeta "$app"
cp "metadata/$app.yml" "/output/$app.yml"
