#!/usr/bin/env bash
# Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CACHE="$ROOT/native/.cache"
OUT="$ROOT/native/apple"
WORK="${WORK:-/tmp/foxiptv-apple-frameworks}"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36"

SDL_COMMIT=a8591d9
SDL_SHA256=7009fddd4c608817435471dbb964da401bc7932dee0cbcfe5883df38e94b63e7
MINIMUM_OS=17.0
BUNDLE_PREFIX=com.foxcouncil.foxiptv
ENGINE=FoxIPTVEngine
RIDS=(ios-arm64 iossimulator-arm64 tvos-arm64 tvossimulator-arm64)
FFMPEG_LIBRARIES=(avutil swresample swscale avcodec avformat avfilter)

sdk_of()
{
    case "$1" in
        ios-arm64) echo iphoneos ;;
        iossimulator-arm64) echo iphonesimulator ;;
        tvos-arm64) echo appletvos ;;
        tvossimulator-arm64) echo appletvsimulator ;;
    esac
}

platform_of()
{
    case "$1" in
        ios-arm64) echo iPhoneOS ;;
        iossimulator-arm64) echo iPhoneSimulator ;;
        tvos-arm64) echo AppleTVOS ;;
        tvossimulator-arm64) echo AppleTVSimulator ;;
    esac
}

sha256()
{
    shasum -a 256 "$1" | cut -d' ' -f1
}

make_framework()
{
    local rid="$1" name="$2" binary="$3"
    local folder="$OUT/$rid/$name.framework"

    rm -rf "$folder"
    mkdir -p "$folder"
    cp -L "$binary" "$folder/$name"
    chmod 755 "$folder/$name"

    install_name_tool -id "@rpath/$name.framework/$name" "$folder/$name"

    cat > "$folder/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>$name</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_PREFIX.$name</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleExecutable</key>
    <string>$name</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>$(platform_of "$rid")</string>
    </array>
    <key>MinimumOSVersion</key>
    <string>$MINIMUM_OS</string>
</dict>
</plist>
PLIST
}

privacy_manifest()
{
    local folder="$1" entry
    shift

    {
        cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>NSPrivacyAccessedAPITypes</key>
    <array>
PLIST

        for entry in "$@"; do
            cat <<PLIST
        <dict>
            <key>NSPrivacyAccessedAPIType</key>
            <string>NSPrivacyAccessedAPICategory${entry%%=*}</string>
            <key>NSPrivacyAccessedAPITypeReasons</key>
            <array>
                <string>${entry#*=}</string>
            </array>
        </dict>
PLIST
        done

        cat <<PLIST
    </array>
</dict>
</plist>
PLIST
    } > "$folder/PrivacyInfo.xcprivacy"
}

ffmpeg_frameworks()
{
    local rid="$1" library source old

    if [ ! -d "$ROOT/native/$rid" ]; then
        bash "$ROOT/build/ffmpeg.sh" "$rid"
    fi

    for library in "${FFMPEG_LIBRARIES[@]}"; do
        source="$(ls "$ROOT/native/$rid"/lib$library.[0-9]*.dylib | awk '{ print length($0), $0 }' | sort -n | head -1 | cut -d' ' -f2-)"

        make_framework "$rid" "$library" "$source"

        for old in $(otool -L "$OUT/$rid/$library.framework/$library" | awk '/@rpath\/lib(av|sw)/ { print $1 }'); do
            local needed="$(basename "$old" | sed -E 's/^lib([a-z]+)\..*/\1/')"

            install_name_tool -change "$old" "@rpath/$needed.framework/$needed" "$OUT/$rid/$library.framework/$library"
        done

        case "$library" in
            avformat|avutil) privacy_manifest "$OUT/$rid/$library.framework" FileTimestamp=C617.1 ;;
        esac

        codesign --force --sign - "$OUT/$rid/$library.framework"
    done
}

sdl_without_camera_bluetooth_and_motion()
{
    local config="$WORK/sdl/src/include/build_config/SDL_build_config_ios.h"

    sed -i '' -E \
        -e 's|^#define SDL_CAMERA_DRIVER_COREMEDIA 1|#define SDL_CAMERA_DRIVER_DUMMY 1|' \
        -e 's|^#define SDL_SENSOR_COREMOTION 1|#define SDL_SENSOR_DUMMY 1|' \
        -e 's|^/\*#define SDL_JOYSTICK_HIDAPI 1\*/|#define SDL_HIDAPI_DISABLED 1|' \
        "$config"

    if grep -qE '^#define SDL_(CAMERA_DRIVER_COREMEDIA|SENSOR_COREMOTION)' "$config" || ! grep -q '^#define SDL_HIDAPI_DISABLED 1' "$config"; then
        echo "The SDL configuration has changed: $config" >&2
        exit 1
    fi
}

sdl_framework()
{
    local rid="$1" sdk
    local archive="$CACHE/SDL-$SDL_COMMIT.tar.gz"

    sdk="$(sdk_of "$rid")"

    mkdir -p "$CACHE"

    if [ ! -f "$archive" ]; then
        curl -fsSL -A "$UA" -o "$archive.part" "https://github.com/libsdl-org/SDL/archive/$SDL_COMMIT.tar.gz"
        mv "$archive.part" "$archive"
    fi

    if [ "$(sha256 "$archive")" != "$SDL_SHA256" ]; then
        echo "Checksum mismatch for $archive" >&2
        exit 1
    fi

    if [ ! -d "$WORK/sdl/src" ]; then
        mkdir -p "$WORK/sdl/src"
        tar -xf "$archive" -C "$WORK/sdl/src" --strip-components 1
    fi

    sdl_without_camera_bluetooth_and_motion

    xcodebuild -project "$WORK/sdl/src/Xcode/SDL/SDL.xcodeproj" -target SDL3 -configuration Release -sdk "$sdk" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO IPHONEOS_DEPLOYMENT_TARGET="$MINIMUM_OS" TVOS_DEPLOYMENT_TARGET="$MINIMUM_OS" SYMROOT="$WORK/sdl/out" CONFIG_FRAMEWORK_LDFLAGS=-Wl,-dead_strip_dylibs CODE_SIGNING_ALLOWED=NO "EXCLUDED_SOURCE_FILE_NAMES=*.metal" build > "$WORK/sdl/build-$sdk.log" 2>&1

    rm -rf "$OUT/$rid/SDL3.framework"
    mkdir -p "$OUT/$rid"
    cp -R "$WORK/sdl/out/Release-$sdk/SDL3.framework" "$OUT/$rid/SDL3.framework"
    rm -rf "$OUT/$rid/SDL3.framework/CMake" "$OUT/$rid/SDL3.framework/INSTALL.md" "$OUT/$rid/SDL3.framework/README.md"

    privacy_manifest "$OUT/$rid/SDL3.framework" FileTimestamp=C617.1

    codesign --force --sign - "$OUT/$rid/SDL3.framework"
}

engine_framework()
{
    local rid="$1"
    local folder="$OUT/$rid/$ENGINE.framework"

    dotnet publish "$ROOT/apple/Engine/$ENGINE.csproj" -r "$rid" -c Release -o "$WORK/engine/$rid" > "$WORK/engine-$rid.log" 2>&1

    make_framework "$rid" "$ENGINE" "$WORK/engine/$rid/$ENGINE.dylib"

    install_name_tool -rpath @executable_path @executable_path/Frameworks "$folder/$ENGINE" 2>/dev/null || true

    mkdir -p "$folder/Headers" "$folder/Modules"
    cp "$ROOT/apple/Engine/include/$ENGINE.h" "$folder/Headers/"

    cat > "$folder/Modules/module.modulemap" <<MAP
framework module $ENGINE {
    umbrella header "$ENGINE.h"
    export *
}
MAP

    privacy_manifest "$folder" FileTimestamp=C617.1 SystemBootTime=35F9.1 DiskSpace=E174.1

    codesign --force --sign - "$folder"
}

mkdir -p "$WORK" "$OUT"

for rid in "${RIDS[@]}"; do
    ffmpeg_frameworks "$rid"
    sdl_framework "$rid"
    engine_framework "$rid"

    echo "Frameworks for $rid:"
    ls "$OUT/$rid"
done

for name in "$ENGINE" SDL3 "${FFMPEG_LIBRARIES[@]}"; do
    inputs=()

    for rid in "${RIDS[@]}"; do
        inputs+=(-framework "$OUT/$rid/$name.framework")
    done

    rm -rf "$OUT/$name.xcframework"

    xcodebuild -create-xcframework "${inputs[@]}" -output "$OUT/$name.xcframework" > /dev/null
done

cp "$ROOT/native/${RIDS[0]}/FFMPEG-LICENSE.txt" "$OUT/FFMPEG-LICENSE.txt"

echo "Apple frameworks:"
ls "$OUT"
