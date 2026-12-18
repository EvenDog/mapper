#!/bin/zsh
# Run offscreen AppKit checks without opening a project or controlling the user's mouse.
set -eu
cd "${0:A:h}/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
target="$(uname -m)-apple-macosx14.0"
for mod in MapperCore MapperRender; do
    swiftc -target "$target" -I "$out" -parse-as-library -swift-version 6 \
        -emit-module -emit-module-path "$out/$mod.swiftmodule" -module-name "$mod" \
        -whole-module-optimization -emit-object Packages/MapperCore/Sources/$mod/*.swift -o "$out/$mod.o"
done
# Keep the extension in the same compilation unit as the private canvas implementation.
sed '/^@main/,/^}/d' MacApp/Sources/MapperMacApp.swift > "$out/AppKeys.swift"
cat MacApp/Sources/PlanCanvas.swift Tests/CanvasChecks.swift > "$out/Canvas.swift"
files=(MacApp/Sources/*.swift)
swiftc -target "$target" -I "$out" -parse-as-library -swift-version 5 "$@" \
    ${${${files:#*MapperMacApp.swift}:#*PlanCanvas.swift}:#*Updater.swift} "$out/AppKeys.swift" "$out/Canvas.swift" "$out"/*.o -o "$out/check"
"$out/check"
