#!/bin/bash
# Render actual native views with mock transport and temporary session storage.
# --theme refined|tahoe|instrument|all picks the expanded panel's design
# (default refined, into build/ui-review; others into build/ui-review-<theme>).
# `all` compiles once and renders every theme at once. Other arguments go to the renderer.
set -euo pipefail
PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$PROJECT_ROOT"
THEMES=(refined)
ARGS=()
while (($#)); do
    if [[ "$1" == --theme ]]; then
        [[ "${2:-}" == all ]] && THEMES=(refined tahoe instrument) || THEMES=("${2:?--theme needs a value}")
        shift 2
    else
        ARGS+=("$1"); shift
    fi
done
xcrun swift build --product NotchCompanion
BIN_PATH="$(xcrun swift build --show-bin-path)"
BUILD_PATH="$PROJECT_ROOT/build/ui-review"
mkdir -p "$BUILD_PATH"
SOURCES=()
for SOURCE in "$PROJECT_ROOT"/Sources/NotchCompanion/*.swift; do
    [[ "$SOURCE" == */Entry.swift ]] || SOURCES+=("$SOURCE")
done
RESOURCE_ACCESSOR="$BIN_PATH/NotchCompanion.build/DerivedSources/resource_bundle_accessor.swift"
if [[ ! -f "$RESOURCE_ACCESSOR" ]]; then
    # Swift 6.3's swiftbuild engine separates intermediates from products.
    RESOURCE_ACCESSOR="$PROJECT_ROOT/.build/out/Intermediates.noindex/NotchCompanion.build/Debug/NotchCompanion-p.build/DerivedSources/resource_bundle_accessor.swift"
fi
# FluidAudio (Parakeet dictation) links from the package build: swiftbuild leaves
# one object per target beside the products, native SwiftPM per-file objects.
FLUID_SOURCES="$PROJECT_ROOT/.build/checkouts/FluidAudio/Sources"
if [[ -f "$BIN_PATH/FluidAudio.o" ]]; then
    FLUID_MODULES="$BIN_PATH"
    FLUID_OBJECTS=("$BIN_PATH/FluidAudio.o" "$BIN_PATH/FastClusterWrapper.o" "$BIN_PATH/MachTaskSelfWrapper.o")
else
    FLUID_MODULES="$BIN_PATH/Modules"
    FLUID_OBJECTS=("$BIN_PATH"/FluidAudio.build/*.o "$BIN_PATH"/FastClusterWrapper.build/*.o "$BIN_PATH"/MachTaskSelfWrapper.build/*.o)
fi
# Batched parallel compile, then link: a single swiftc call takes about four times as long.
OBJECTS="$BUILD_PATH/objects"
rm -rf -- "$OBJECTS"
mkdir -p "$OBJECTS"
(cd "$OBJECTS" && xcrun swiftc -c -enable-batch-mode -j "$(sysctl -n hw.ncpu)" \
    -parse-as-library -module-name NotchCompanion -I "$FLUID_MODULES" \
    -Xcc -I"$FLUID_SOURCES/FastClusterWrapper/include" -Xcc -I"$FLUID_SOURCES/MachTaskSelfWrapper/include" \
    "${SOURCES[@]}" "$RESOURCE_ACCESSOR" \
    "$PROJECT_ROOT/Tests/Fixtures/InterfacePreview.swift")
xcrun swiftc "$OBJECTS"/*.o "${FLUID_OBJECTS[@]}" -lc++ -o "$BUILD_PATH/render"
ditto "$BIN_PATH/NotchCompanion_NotchCompanion.bundle" "$BUILD_PATH/NotchCompanion_NotchCompanion.bundle"
RENDERS=()
# Background renders ignore Ctrl-C, so stop them with the script.
trap 'kill ${RENDERS[@]+"${RENDERS[@]}"} 2>/dev/null || true' EXIT
for THEME in "${THEMES[@]}"; do
    OUTPUT_PATH="$BUILD_PATH"
    [[ "$THEME" == refined ]] || OUTPUT_PATH="$BUILD_PATH-$THEME"
    mkdir -p "$OUTPUT_PATH"
    echo "Rendering $THEME into ${OUTPUT_PATH#"$PROJECT_ROOT"/}"
    "$BUILD_PATH/render" "$OUTPUT_PATH" --theme "$THEME" ${ARGS[@]+"${ARGS[@]}"} &
    RENDERS+=($!)
done
for RENDER in "${RENDERS[@]}"; do wait "$RENDER"; done
