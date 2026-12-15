#!/bin/zsh
set -euo pipefail

project_dir="$(cd -- "$(dirname -- "$0")/.." && pwd)"
swift build --package-path "$project_dir" --scratch-path "$project_dir/.build" --configuration release --product DM7SystemEQ
bin_dir="$(swift build --package-path "$project_dir" --scratch-path "$project_dir/.build" --configuration release --show-bin-path)"
app_bundle="$project_dir/build/DM7 System EQ.app"
# A certificate gives macOS a stable app identity across builds. Ad hoc
# signing ties audio permission to each build's code hash.
signing_identity="${DM7_SIGNING_IDENTITY:--}"

mkdir -p "$app_bundle/Contents/MacOS" "$app_bundle/Contents/Resources"
cp "$bin_dir/DM7SystemEQ" "$app_bundle/Contents/MacOS/DM7SystemEQ"
cp "$project_dir/Info.plist" "$app_bundle/Contents/Info.plist"
copy_resource() {
    local source_path="$1"
    local destination_path="$2"
    if [[ -e "$destination_path" ]]; then chmod u+w "$destination_path"; fi
    cp "$source_path" "$destination_path"
    chmod 644 "$destination_path"
}
resources="$project_dir/Sources/DM7SystemEQ/Resources"
copy_resource "$resources/AlloVariable.ttf" "$app_bundle/Contents/Resources/AlloVariable.ttf"
copy_resource "$resources/OFL.txt" "$app_bundle/Contents/Resources/OFL.txt"
copy_resource "$resources/CoreAudioTapKit-LICENSE" "$app_bundle/Contents/Resources/CoreAudioTapKit-LICENSE"
copy_resource "$resources/yamaha-96.png" "$app_bundle/Contents/Resources/yamaha-96.png"
copy_resource "$resources/AppIcon.icns" "$app_bundle/Contents/Resources/AppIcon.icns"
copy_resource "$resources/DM7Wordmark.svg" "$app_bundle/Contents/Resources/DM7Wordmark.svg"
/usr/bin/codesign --force --timestamp=none --sign "$signing_identity" "$app_bundle"
/usr/bin/codesign --verify --deep --strict "$app_bundle"
print "Built $app_bundle"
