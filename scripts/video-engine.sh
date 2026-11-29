#!/bin/sh
set -eu

HERE="$(cd "$(dirname "$0")/.." && pwd -P)"
SOURCES="$HERE/VideoEngine"
BRIDGE="$HERE/MacLensKit/Video/EngineBridge.swift"
NAME=MacLensVideoEngine
FLOOR=13.0
TAG=video-engine
LISTING=https://download.videolan.org/pub/cocoapods/prod/
PIN_FILE=VLCKit-3.0-20260922-1444.tar.xz
PIN_SHA256=d57a80455900e031ec87b08bdc684ba58989f9cec317b04739b2ee6b1d7a1868
MIN_DAYS=14
SHIM_PATHS="VideoEngine MacLensKit/Video/EngineBridge.swift scripts/video-engine.sh"
OUTFILE="${GITHUB_OUTPUT:-/dev/stdout}"

usage() {
    echo "usage: video-engine.sh check" >&2
    echo "       video-engine.sh fetch <file-name> <dest>" >&2
    echo "       video-engine.sh build <tarball-path> <version> <out-dir> <sign-identity>" >&2
    echo "       video-engine.sh smoke <out-dir>" >&2
    echo "       video-engine.sh notarize <pack-dir> <yyyymmdd>" >&2
    echo "       video-engine.sh source <pack-dir> <yyyymmdd> <file-name> <vlckit-commit> <vlc-commit>" >&2
    echo "       video-engine.sh publish <pack-dir> <yyyymmdd> <file-name> <sha256> <libvlc>" >&2
    echo "       video-engine.sh propose <file-name> <dest>" >&2
    echo "       video-engine.sh request <file-name> <listing-date> <size> <sha256> <vlckit-commit> <vlc-commit> <pin-listing-date>" >&2
    echo "       video-engine.sh trial <dir>" >&2
    exit 2
}

fail() {
    echo "video-engine: $1" >&2
    exit 1
}

note() {
    echo "video-engine: $1" >&2
}

emit() {
    printf '%s\n' "$1" >> "$OUTFILE"
}

valid_name() {
    case "$1" in
        *[!A-Za-z0-9._-]*|"") fail "the file name is not a plain name" ;;
        VLCKit-3*.tar.xz) ;;
        *) fail "the file name is not a VLCKit 3 tarball" ;;
    esac
}

valid_sha() {
    case "$1" in
        *[!0-9a-f]*|"") fail "the upstream sha256 is not hex" ;;
    esac
    [ "${#1}" -eq 64 ] || fail "the upstream sha256 is not 64 characters"
}

valid_commit() {
    case "$1" in
        *[!0-9a-f]*|"") fail "a source commit is not hex" ;;
    esac
    [ "${#1}" -ge 7 ] && [ "${#1}" -le 40 ] || fail "a source commit is not 7 to 40 characters"
}

valid_date() {
    case "$1" in
        [0-9][0-9]-[A-Z][a-z][a-z]-[0-9][0-9][0-9][0-9]" "[0-9][0-9]:[0-9][0-9]) ;;
        *) fail "the listing date is not DD-Mon-YYYY HH:MM" ;;
    esac
}

valid_stamp() {
    case "$1" in
        [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
        *) fail "the date stamp is not YYYYMMDD" ;;
    esac
}

source_refs() {
    printf '%s\n' "$1" | sed -n 's/^VLCKit-[0-9][0-9.]*-\([0-9a-f]\{7,40\}\)-\([0-9a-f]\{7,40\}\)\.tar\.xz$/\1 \2/p'
}

day_number() {
    awk -v d="$1" 'BEGIN { y = substr(d, 1, 4) + 0; m = substr(d, 5, 2) + 0; if (m <= 2) { y--; m += 12 }; print int(365.25 * y) + int(30.6001 * (m + 1)) + substr(d, 7, 2) }'
}

shim_hash() {
    FILES="$(cd "$HERE" && git ls-files -- $SHIM_PATHS | LC_ALL=C sort)"
    [ -n "$FILES" ] || fail "no tracked files to hash"
    (cd "$HERE" && printf '%s\n' "$FILES" | while read -r FILE; do shasum -a 256 "$FILE"; done | shasum -a 256 | awk '{ print $1 }')
}

listing_rows() {
    sed -n 's|^<a href="\(VLCKit-3[A-Za-z0-9._-]*\.tar\.xz\)">[^<]*</a> *\([0-9][0-9]-[A-Za-z][A-Za-z][A-Za-z]-[0-9][0-9][0-9][0-9] [0-9][0-9]:[0-9][0-9]\).*$|\1 \2|p' "$1"
}

listing_date() {
    listing_rows "$1" | awk -v file="$2" '$1 == file { print $2 " " $3; exit }'
}

newest_upstream() {
    listing_rows "$1" |
        grep -Ev '^VLCKit-3[0-9.]*[a-z][0-9]' |
        awk 'BEGIN { split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", names, " "); for (i = 1; i <= 12; i++) month[names[i]] = i }
             { split($2, d, "-"); split($3, t, ":"); printf "%04d%02d%02d%s%s %s\n", d[3], month[d[2]], d[1], t[1], t[2], $1 }' |
        LC_ALL=C sort | tail -n 1 | awk '{ print $2 }'
}

compile_flags() {
    echo -sdk "$SDK" -swift-version 6 -strict-concurrency=complete -warnings-as-errors -enable-upcoming-feature MemberImportVisibility -enable-upcoming-feature InferIsolatedConformances -enable-upcoming-feature NonisolatedNonsendingByDefault -O -wmo -module-cache-path "$WORK/modules" -parse-as-library
}

compile_engine() {
    xcrun --sdk macosx swiftc $(compile_flags) -target "$1-apple-macos$FLOOR" -c -module-name "$NAME" -F "$SLICE" "$SOURCES/Engine.swift" "$BRIDGE" -o "$WORK/engine-$1.o"
    xcrun --sdk macosx clang -target "$1-apple-macos$FLOOR" -isysroot "$SDK" -bundle "$WORK/engine-$1.o" -F "$SLICE" -framework VLCKit -L "$SDK/usr/lib/swift" -Wl,-rpath,/usr/lib/swift -o "$WORK/$NAME-$1"
}

compile_host() {
    xcrun --sdk macosx swiftc $(compile_flags) -target "$1-apple-macos$FLOOR" -module-name MacLensSmokeHost "$SOURCES/SmokeHost.swift" "$BRIDGE" -o "$WORK/SmokeHost-$1"
}

check_archs() {
    case "$(xcrun --sdk macosx lipo -archs "$1")" in
        "x86_64 arm64"|"arm64 x86_64") ;;
        *) fail "$1 does not hold both slices" ;;
    esac
}

check_floor() {
    for ARCH in arm64 x86_64; do
        MIN="$(xcrun --sdk macosx vtool -arch "$ARCH" -show-build "$1" | awk '$1 == "minos" || $1 == "version" { print $2; exit }')"
        [ -n "$MIN" ] || fail "$1 $ARCH names no minimum macOS"
        [ "$(printf '%s\n%s\n' "$MIN" "$FLOOR" | sort -t. -k1,1n -k2,2n | tail -n 1)" = "$FLOOR" ] || fail "$1 $ARCH needs macOS $MIN"
    done
}

check_links() {
    for ARCH in arm64 x86_64; do
        BAD="$(xcrun --sdk macosx otool -arch "$ARCH" -L "$1" | tail -n +2 | awk '{ print $1 }' | grep -vE '^(/System/|/usr/lib/|@loader_path/\.\./Frameworks/VLCKit\.framework/Versions/A/VLCKit$)' || true)"
        [ -z "$BAD" ] || fail "$1 $ARCH links outside the system: $BAD"
    done
}

build() {
    [ "$#" -eq 4 ] || usage
    TARBALL="$1"
    VERSION="$2"
    OUT="$3"
    IDENTITY="$4"
    [ -f "$TARBALL" ] || fail "no tarball at $TARBALL"

    SDK="$(xcrun --sdk macosx --show-sdk-path)"
    WORK="$OUT/work"
    BUNDLE="$OUT/$NAME.bundle"
    rm -rf "$WORK" "$BUNDLE" "$OUT/SmokeHost"
    mkdir -p "$WORK/vlckit"

    /usr/bin/tar -xJf "$TARBALL" -C "$WORK/vlckit" --strip-components 1 "VLCKit - binary package/COPYING.txt" "VLCKit - binary package/VLCKit.xcframework/macos-arm64_x86_64"
    SLICE="$WORK/vlckit/VLCKit.xcframework/macos-arm64_x86_64"
    [ -d "$SLICE/VLCKit.framework" ] || fail "the tarball holds no macOS slice"

    for ARCH in arm64 x86_64; do
        compile_engine "$ARCH"
        compile_host "$ARCH"
    done

    mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Frameworks" "$BUNDLE/Contents/Resources"
    xcrun --sdk macosx lipo -create "$WORK/$NAME-arm64" "$WORK/$NAME-x86_64" -output "$BUNDLE/Contents/MacOS/$NAME"
    xcrun --sdk macosx lipo -create "$WORK/SmokeHost-arm64" "$WORK/SmokeHost-x86_64" -output "$OUT/SmokeHost"
    cp "$SOURCES/Info.plist" "$BUNDLE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$BUNDLE/Contents/Info.plist"
    cp "$SOURCES/NOTICES.txt" "$BUNDLE/Contents/Resources/NOTICES.txt"
    cp "$WORK/vlckit/COPYING.txt" "$BUNDLE/Contents/Resources/COPYING"

    FRAMEWORK="$BUNDLE/Contents/Frameworks/VLCKit.framework"
    /usr/bin/ditto "$SLICE/VLCKit.framework" "$FRAMEWORK"
    rm -rf "$FRAMEWORK/Headers" "$FRAMEWORK/PrivateHeaders" "$FRAMEWORK/Modules" "$FRAMEWORK/Versions/A/Headers" "$FRAMEWORK/Versions/A/PrivateHeaders" "$FRAMEWORK/Versions/A/Modules"

    if [ "$IDENTITY" = - ]; then set --; else set -- --options runtime --timestamp; fi
    codesign --force "$@" --sign "$IDENTITY" "$FRAMEWORK" >/dev/null 2>&1 || fail "sign VLCKit.framework: failed"
    codesign --force "$@" --sign "$IDENTITY" "$BUNDLE" >/dev/null 2>&1 || fail "sign $NAME.bundle: failed"
    codesign --force "$@" --sign "$IDENTITY" "$OUT/SmokeHost" >/dev/null 2>&1 || fail "sign SmokeHost: failed"

    for BINARY in "$BUNDLE/Contents/MacOS/$NAME" "$FRAMEWORK/Versions/A/VLCKit" "$OUT/SmokeHost"; do
        check_archs "$BINARY"
        check_floor "$BINARY"
        check_links "$BINARY"
    done
    [ -z "$(find "$BUNDLE" -name '*.dylib')" ] || fail "the bundle holds a dylib"
    codesign --verify --deep --strict "$BUNDLE" || fail "the bundle's signature does not verify"
    rm -rf "$WORK"
    echo "video-engine: built $BUNDLE, version $VERSION"
}

check() {
    [ "$#" -eq 0 ] || usage
    [ -n "${GITHUB_OUTPUT:-}" ] || fail "GITHUB_OUTPUT is not set"
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT

    HAVE=0
    STATUS="$(curl --proto '=https' --proto-redir '=https' --silent --show-error --location --output "$TMP/manifest.json" --write-out '%{http_code}' "https://github.com/${GITHUB_REPOSITORY:?}/releases/download/$TAG/manifest.json")" || fail "the manifest could not be requested"
    case "$STATUS" in
        200) HAVE=1 ;;
        404) ;;
        *) fail "the manifest request answered HTTP $STATUS" ;;
    esac
    if [ "$HAVE" -eq 1 ]; then
        if OLD_BUILD="$(jq -er '.build' "$TMP/manifest.json" 2>/dev/null)" && OLD_UPSTREAM="$(jq -er '.upstream' "$TMP/manifest.json" 2>/dev/null)" && OLD_SHIM="$(jq -er '.shimHash' "$TMP/manifest.json" 2>/dev/null)"; then
            case "$OLD_BUILD" in
                [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) ;;
                *) HAVE=0 ;;
            esac
        else
            HAVE=0
        fi
        if [ "$HAVE" -eq 0 ]; then
            note "the manifest is unreadable, so this counts as a first publish"
        fi
    else
        note "no manifest yet, so this is a first publish"
    fi

    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --output "$TMP/listing.html" "$LISTING" || fail "the VideoLAN listing could not be read"
    NEWEST="$(newest_upstream "$TMP/listing.html")"
    [ -n "$NEWEST" ] || fail "the VideoLAN listing holds no VLCKit 3 tarball this script can read"
    if [ "$NEWEST" = "$PIN_FILE" ]; then
        emit newer=
    else
        note "a newer VLCKit is available: $NEWEST; update the pin in scripts/video-engine.sh"
        emit newer="$NEWEST"
    fi
    grep -qF "href=\"$PIN_FILE\"" "$TMP/listing.html" || fail "the pinned file $PIN_FILE is not in the VideoLAN listing"
    FILE="$PIN_FILE"

    TODAY="$(date -u +%Y%m%d)"
    if [ "$HAVE" -eq 1 ] && [ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ]; then
        AGE=$(( $(day_number "$TODAY") - $(day_number "$OLD_BUILD") ))
        if [ "$AGE" -lt "$MIN_DAYS" ]; then
            note "the manifest is $AGE days old, under $MIN_DAYS days, so nothing is built"
            emit build=false
            emit file=
            return 0
        fi
    fi

    SHIM="$(shim_hash)"
    note "upstream $FILE, shim $SHIM"

    if [ "$HAVE" -eq 0 ]; then
        REASON="the first package"
    elif [ "$FILE" != "$OLD_UPSTREAM" ]; then
        REASON="the upstream file changed from $OLD_UPSTREAM"
    elif [ "$SHIM" != "$OLD_SHIM" ]; then
        REASON="the wrapper source changed"
    else
        note "nothing changed since the last package"
        emit build=false
        emit file="$FILE"
        return 0
    fi
    note "building: $REASON"
    emit build=true
    emit file="$FILE"
    emit stamp="$TODAY"
}

api() {
    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location "https://code.videolan.org/api/v4/projects/$1"
}

resolve_source() {
    REFS="$(source_refs "$1")"
    if [ -n "$REFS" ]; then
        printf '%s\n' "$REFS"
        return 0
    fi
    PARTS="$(printf '%s\n' "$1" | sed -n 's/^VLCKit-\([0-9][0-9]*\.[0-9][0-9]*\)-\([0-9]\{4\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)-[0-9]\{4\}\.tar\.xz$/\1 \2-\3-\4/p')"
    [ -n "$PARTS" ] || fail "$1 names no VLCKit and VLC commits and is not a dated snapshot, so its source cannot be found"
    BRANCH="${PARTS% *}"
    DAY="${PARTS#* }"
    BINARY="$(mktemp -d)"
    trap 'rm -rf "$BINARY"' EXIT
    tar -xJf "$2" -C "$BINARY" --strip-components 1 "VLCKit - binary package/VLCKit.xcframework/macos-arm64_x86_64/VLCKit.framework/Versions/A/VLCKit"
    CHANGESET="$(strings -a "$BINARY/VLCKit.xcframework/macos-arm64_x86_64/VLCKit.framework/Versions/A/VLCKit" | grep -E '^[0-9]+\.[0-9]+\.[0-9]+-[0-9]+-g[0-9a-f]+$' | head -n 1)"
    [ -n "$CHANGESET" ] || fail "the VLCKit binary holds no libvlc changeset"
    TAGNAME="${CHANGESET%%-*}"
    COUNT="${CHANGESET#*-}"
    COUNT="${COUNT%%-*}"
    FROM="$(jq -rn --arg d "$DAY" '($d + "T00:00:00Z" | fromdateiso8601) - 86400 | todateiso8601')"
    UNTIL="$(jq -rn --arg d "$DAY" '($d + "T00:00:00Z" | fromdateiso8601) + 172800 | todateiso8601')"
    WINDOW="$(api "videolan%2FVLCKit/repository/commits?ref_name=$BRANCH&since=$FROM&until=$UNTIL&per_page=100")"
    BEFORE="$(api "videolan%2FVLCKit/repository/commits?ref_name=$BRANCH&until=$FROM&per_page=1")"
    CANDIDATES="$(printf '%s\n%s\n' "$WINDOW" "$BEFORE" | jq -r '.[].id' | sort -u)"
    FOUND=""
    MATCHES=0
    for COMMIT in $CANDIDATES; do
        HASH="$(api "videolan%2FVLCKit/repository/files/buildMobileVLCKit.sh/raw?ref=$COMMIT" | sed -n 's/^TESTEDHASH="\([0-9a-f]\{7,40\}\)".*$/\1/p')"
        PATCHES="$(api "videolan%2FVLCKit/repository/tree?path=libvlc/patches&ref=$COMMIT&per_page=100" | jq '[.[] | select(.name | endswith(".patch"))] | length')"
        SINCE_TAG="$(api "videolan%2Fvlc/repository/compare?from=$TAGNAME&to=$HASH" | jq '.commits | length')"
        if [ -n "$HASH" ] && [ -n "$PATCHES" ] && [ -n "$SINCE_TAG" ] && [ $((PATCHES + SINCE_TAG)) -eq "$COUNT" ]; then
            FOUND="$COMMIT $HASH"
            MATCHES=$((MATCHES + 1))
        fi
    done
    [ "$MATCHES" -eq 1 ] || fail "the snapshot's source commits are not unique: $MATCHES candidates match the changeset $CHANGESET"
    note "the snapshot matches changeset $CHANGESET at VLCKit and VLC commits $FOUND"
    printf '%s\n' "$FOUND"
}

fetch() {
    [ "$#" -eq 2 ] || usage
    [ "$1" = "$PIN_FILE" ] || fail "$1 is not the pinned file $PIN_FILE"
    curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --output "$2" "$LISTING$1" || fail "$1 could not be downloaded"
    SHA="$(shasum -a 256 "$2" | awk '{ print $1 }')"
    [ "$SHA" = "$PIN_SHA256" ] || { rm -f "$2"; fail "$1 has sha256 $SHA, not the pinned $PIN_SHA256"; }
    REFS="$(resolve_source "$1" "$2")"
    emit "sha256=$SHA"
    emit "kit=${REFS% *}"
    emit "vlc=${REFS#* }"
}

play_smoke() {
    LOG="$1/smoke.log"
    "$1/SmokeHost" "$1/$NAME.bundle" --no-screen > "$LOG" 2>&1 || { cat "$LOG" >&2; fail "SmokeHost failed"; }
    cat "$LOG"
    LIBVLC="$(sed -n 's/^LOAD ok version=\([0-9][0-9.]*\).*$/\1/p' "$LOG")"
    [ -n "$LIBVLC" ] || fail "SmokeHost printed no libVLC version"
    emit "libvlc=$LIBVLC"
}

smoke() {
    [ "$#" -eq 1 ] || usage
    play_smoke "$1"
    REQ="$(sed -n 's/^ *static let requirement = #"\(.*\)"#$/\1/p' "$HERE/MacLensKit/Video/EngineVerifier.swift")"
    [ -n "$REQ" ] || fail "no engine requirement in MacLensKit/Video/EngineVerifier.swift"
    codesign --verify --deep --strict --test-requirement="=$REQ" "$1/$NAME.bundle" || fail "the bundle does not meet the app's signing requirement"
    OU="$(printf '%s\n' "$REQ" | sed -n 's/.*\(certificate leaf\[subject\.OU\] = "[A-Z0-9]\{10\}"\).*/\1/p')"
    [ -n "$OU" ] || fail "no Team ID clause in the engine requirement"
    FOUND=0
    for ITEM in "$1/$NAME.bundle/Contents/Frameworks"/*.framework "$1/$NAME.bundle/Contents/Frameworks"/*.dylib; do
        [ -e "$ITEM" ] || continue
        codesign --verify --strict --test-requirement="=anchor apple generic and $OU" "$ITEM" || fail "${ITEM##*/} is not signed by the engine's team"
        FOUND=$((FOUND + 1))
    done
    [ "$FOUND" -gt 0 ] || fail "the engine bundle holds no framework to check"
    note "$FOUND nested item(s) signed by the engine's team"
}

notarize() {
    [ "$#" -eq 2 ] || usage
    PACK="$1"
    STAMP="$2"
    valid_stamp "$STAMP"
    BUNDLE="$PACK/$NAME.bundle"
    [ -d "$BUNDLE" ] || fail "no bundle in the pack folder"
    : "${NOTARY_KEYCHAIN:?}"

    /usr/bin/ditto -c -k --keepParent "$BUNDLE" "$PACK/notarize.zip"
    RESULT="$(xcrun notarytool submit "$PACK/notarize.zip" --keychain-profile macLens --keychain "$NOTARY_KEYCHAIN" --wait --timeout 60m --output-format json 2>/dev/null || true)"
    STATUS="$(printf '%s' "$RESULT" | jq -r '.status // empty' 2>/dev/null || true)"
    ID="$(printf '%s' "$RESULT" | jq -r '.id // empty' 2>/dev/null || true)"
    note "notary engine: status ${STATUS:-Unknown}; id ${ID:-none}"
    if [ "$STATUS" != Accepted ] || [ -z "$ID" ]; then
        if [ -n "$ID" ]; then xcrun notarytool log "$ID" --keychain-profile macLens --keychain "$NOTARY_KEYCHAIN" || true; fi
        fail "notary: stopped; inspect the submission before any new upload"
    fi
    xcrun stapler staple "$BUNDLE" >/dev/null || fail "staple engine: failed"
    xcrun stapler validate "$BUNDLE" >/dev/null || fail "validate engine: failed"
    rm -f "$PACK/notarize.zip"
    /usr/bin/ditto -c -k --keepParent "$BUNDLE" "$PACK/$NAME-$STAMP.zip"
    note "notarized, stapled and zipped $NAME-$STAMP.zip"
}

source_archive() {
    [ "$#" -eq 5 ] || usage
    PACK="$1"
    STAMP="$2"
    UPSTREAM="$3"
    KIT="$4"
    VLC="$5"
    valid_stamp "$STAMP"
    valid_name "$UPSTREAM"
    for REF in "$KIT" "$VLC"; do
        case "$REF" in
            *[!0-9a-f]*|"") fail "a source commit is not hex" ;;
        esac
    done
    DIR="$PACK/source/$NAME-$STAMP-source"
    rm -rf "$PACK/source"
    mkdir -p "$DIR"
    (cd "$HERE" && git ls-files -- $SHIM_PATHS | tar -cf - -T -) | tar -xf - -C "$DIR"
    curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --output "$DIR/VLCKit-$KIT.tar.gz" "https://code.videolan.org/videolan/VLCKit/-/archive/$KIT/VLCKit-$KIT.tar.gz" || fail "the VLCKit source at $KIT could not be fetched"
    curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --output "$DIR/vlc-$VLC.tar.gz" "https://code.videolan.org/videolan/vlc/-/archive/$VLC/vlc-$VLC.tar.gz" || fail "the VLC source at $VLC could not be fetched"
    cat > "$DIR/SOURCES.txt" <<EOF
MacLens Video Engine $STAMP: source

This archive holds the source of the package published beside it.

The wrapper: VideoEngine, MacLensKit/Video/EngineBridge.swift and scripts/video-engine.sh in this folder. GPL-3.0 or later.
VLCKit: VLCKit-$KIT.tar.gz, from https://code.videolan.org/videolan/VLCKit at commit $KIT.
VLC: vlc-$VLC.tar.gz, from https://code.videolan.org/videolan/vlc at commit $VLC.
The binary: $UPSTREAM, from $LISTING.

Libraries that VLC builds from other projects are not in this archive. NOTICES.txt in the package makes a written offer for them.
EOF
    tar -cJf "$PACK/$NAME-$STAMP-source.tar.xz" -C "$PACK/source" "$NAME-$STAMP-source"
    rm -rf "$PACK/source"
    note "wrote $NAME-$STAMP-source.tar.xz"
}

publish() {
    [ "$#" -eq 5 ] || usage
    PACK="$1"
    STAMP="$2"
    UPSTREAM="$3"
    UPSTREAM_SHA="$4"
    LIBVLC="$5"
    valid_stamp "$STAMP"
    valid_name "$UPSTREAM"
    valid_sha "$UPSTREAM_SHA"
    case "$LIBVLC" in
        *[!0-9.]*|"") fail "the libVLC version is not a dotted number" ;;
    esac
    ZIP="$NAME-$STAMP.zip"
    SOURCE="$NAME-$STAMP-source.tar.xz"
    BUNDLE="$PACK/$NAME.bundle"
    for ITEM in "$PACK/$ZIP" "$PACK/$SOURCE" "$BUNDLE/Contents/Info.plist"; do
        [ -e "$ITEM" ] || fail "$ITEM is missing"
    done
    API="$(/usr/libexec/PlistBuddy -c 'Print :MacLensEngineAPI' "$BUNDLE/Contents/Info.plist")"
    VERSION="$(printf '%s' "$STAMP" | sed 's/^\(....\)\(..\)\(..\)$/\1.\2.\3/')"
    SHIM="$(shim_hash)"
    jq -nc \
        --arg version "$VERSION" --argjson build "$STAMP" --argjson api "$API" --arg file "$ZIP" \
        --argjson size "$(wc -c < "$PACK/$ZIP" | tr -d ' ')" \
        --arg sha256 "$(shasum -a 256 "$PACK/$ZIP" | awk '{ print $1 }')" \
        --argjson installed "$(du -sk "$BUNDLE" | awk '{ print $1 * 1024 }')" \
        --arg floor "$FLOOR" --arg upstream "$UPSTREAM" --arg upstreamSHA256 "$UPSTREAM_SHA" \
        --arg libvlc "$LIBVLC" --arg shim "$SHIM" \
        '{schema: 1, version: $version, build: $build, api: $api, file: $file, size: $size, sha256: $sha256, installedSize: $installed, minimumMacOS: $floor, upstream: $upstream, upstreamSHA256: $upstreamSHA256, libvlc: $libvlc, shimHash: $shim}' > "$PACK/manifest.json"
    note "manifest: $(cat "$PACK/manifest.json")"

    printf '%s\n' "The video engine that MacLens downloads in Settings. This is not an app release." "Each package is a signed, notarized zip with its source archive beside it. manifest.json names the current package." > "$PACK/notes.txt"

    if gh release view "$TAG" > /dev/null 2>&1; then
        gh release edit "$TAG" --prerelease=false --latest=false
    else
        gh release create "$TAG" --latest=false --title "MacLens Video Engine" --notes-file "$PACK/notes.txt"
    fi
    LATEST="$(gh release list --limit 1000 --json tagName,isLatest --jq ".[] | select(.tagName == \"$TAG\") | .isLatest")"
    note "the $TAG release has isLatest $LATEST"
    [ "$LATEST" = false ] || fail "the $TAG release is marked Latest or cannot be found"
    gh release upload "$TAG" "$PACK/$ZIP" "$PACK/$SOURCE"
    gh release upload "$TAG" "$PACK/manifest.json" --clobber
}

propose() {
    [ "$#" -eq 2 ] || usage
    valid_name "$1"
    [ "$1" != "$PIN_FILE" ] || fail "$1 is already the pinned file"
    [ -n "${GITHUB_OUTPUT:-}" ] || fail "GITHUB_OUTPUT is not set"
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --output "$TMP/listing.html" "$LISTING" || fail "the VideoLAN listing could not be read"
    [ "$(newest_upstream "$TMP/listing.html")" = "$1" ] || fail "$1 is not the newest VLCKit 3 file in the VideoLAN listing"
    DATE="$(listing_date "$TMP/listing.html" "$1")"
    PIN_DATE="$(listing_date "$TMP/listing.html" "$PIN_FILE")"
    curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --output "$2" "$LISTING$1" || fail "$1 could not be downloaded"
    SIZE="$(wc -c < "$2" | tr -d ' ')"
    SHA="$(shasum -a 256 "$2" | awk '{ print $1 }')"
    REFS="$(resolve_source "$1" "$2")"
    KIT="${REFS% *}"
    VLC="${REFS#* }"
    valid_commit "$KIT"
    valid_commit "$VLC"
    note "proposing $1, listed $DATE, $SIZE bytes, sha256 $SHA"
    emit "file=$1"
    emit "date=$DATE"
    emit "size=$SIZE"
    emit "sha256=$SHA"
    emit "kit=$KIT"
    emit "vlc=$VLC"
    emit "pin_date=$PIN_DATE"
}

request_body() {
    cat <<EOF
VideoLAN lists a newer VLCKit 3 for the Mac than the pin.

| | Pinned now | Proposed |
|---|---|---|
| File | \`$PIN_FILE\` | \`$NEW_FILE\` |
| Listing date | ${PIN_DATE:-no longer listed} | $NEW_DATE |
| Size in bytes | | $SIZE |
| sha256 | \`$PIN_SHA256\` | \`$SHA\` |
| VLCKit commit | | [$KIT](https://code.videolan.org/videolan/VLCKit/-/commit/$KIT) |
| VLC commit | | [$VLC](https://code.videolan.org/videolan/vlc/-/commit/$VLC) |

VideoLAN publishes no checksum. The sha256 is from this run's own download. The source commits come from the libvlc changeset inside the binary.

The check on this pull request builds this file unsigned and plays a test clip with no screen. It shows that the file loads, decodes and stops cleanly. It does not show the picture on a screen.

Merge to ship this VLCKit in the next video engine, or close to stay on the pinned file. The merge starts the signed build; it waits until $MIN_DAYS days have passed since the last engine, and Run workflow on main skips the wait. If the Actions tab says this workflow is disabled, enable it before merging.
EOF
}

request() {
    [ "$#" -eq 7 ] || usage
    NEW_FILE="$1"
    NEW_DATE="$2"
    SIZE="$3"
    SHA="$4"
    KIT="$5"
    VLC="$6"
    PIN_DATE="$7"
    valid_name "$NEW_FILE"
    [ "$NEW_FILE" != "$PIN_FILE" ] || fail "$NEW_FILE is already the pinned file"
    valid_date "$NEW_DATE"
    [ -z "$PIN_DATE" ] || valid_date "$PIN_DATE"
    case "$SIZE" in
        *[!0-9]*|"") fail "the size is not a number" ;;
    esac
    valid_sha "$SHA"
    valid_commit "$KIT"
    valid_commit "$VLC"
    REPO="${GH_REPO:?}"
    BOT="${BOT_LOGIN:?}"
    BRANCH=video-engine-pin
    TITLE="Move the VLCKit pin to $NEW_FILE"
    DIR="${RUNNER_TEMP:?}/pin"
    rm -rf "$DIR"
    mkdir -p "$DIR"

    gh api "repos/$REPO/pulls?state=all&head=${REPO%%/*}:$BRANCH&per_page=100" > "$DIR/pulls.json"
    jq --arg repo "$REPO" --arg bot "$BOT" '[.[] | select(.head.repo.full_name == $repo and .user.login == $bot)]' "$DIR/pulls.json" > "$DIR/mine.json"
    if [ "$(jq --arg title "$TITLE" 'any(.[]; .state == "closed" and .merged_at == null and .title == $title)' "$DIR/mine.json")" = true ]; then
        note "the owner closed the pull request for $NEW_FILE without merging, so the pin stays"
        return 0
    fi
    OPEN="$(jq -r '[.[] | select(.state == "open")][0].number // empty' "$DIR/mine.json")"

    if [ -n "$OPEN" ]; then
        gh api -H 'Accept: application/vnd.github.raw+json' "repos/$REPO/contents/scripts/video-engine.sh?ref=$BRANCH" > "$DIR/base.sh"
        PARENT="$(gh api "repos/$REPO/git/ref/heads/$BRANCH" --jq .object.sha)"
    else
        cp "$HERE/scripts/video-engine.sh" "$DIR/base.sh"
        PARENT="${GITHUB_SHA:?}"
    fi
    sed -e "11s/^PIN_FILE=.*/PIN_FILE=$NEW_FILE/" -e "12s/^PIN_SHA256=.*/PIN_SHA256=$SHA/" "$DIR/base.sh" > "$DIR/video-engine.sh"
    sed '11,12d' "$DIR/base.sh" > "$DIR/rest.base"
    sed '11,12d' "$DIR/video-engine.sh" > "$DIR/rest.new"
    if ! cmp -s "$DIR/rest.base" "$DIR/rest.new" || [ "$(sed -n '11,12p' "$DIR/video-engine.sh")" != "$(printf 'PIN_FILE=%s\nPIN_SHA256=%s' "$NEW_FILE" "$SHA")" ]; then
        fail "the pin is not on lines 11 and 12 of scripts/video-engine.sh"
    fi
    if cmp -s "$DIR/base.sh" "$DIR/video-engine.sh"; then
        note "pull request $OPEN already proposes $NEW_FILE, so nothing changes"
        return 0
    fi

    TREE="$(gh api "repos/$REPO/git/commits/$PARENT" --jq .tree.sha)"
    TREE="$(jq -n --arg base "$TREE" --rawfile content "$DIR/video-engine.sh" '{base_tree: $base, tree: [{path: "scripts/video-engine.sh", mode: "100755", type: "blob", content: $content}]}' | gh api --method POST "repos/$REPO/git/trees" --input - --jq .sha)"
    COMMIT="$(jq -n --arg message "$TITLE" --arg tree "$TREE" --arg parent "$PARENT" '{message: $message, tree: $tree, parents: [$parent]}' | gh api --method POST "repos/$REPO/git/commits" --input - --jq .sha)"
    if [ -n "$OPEN" ]; then
        jq -n --arg sha "$COMMIT" '{sha: $sha, force: false}' | gh api --method PATCH "repos/$REPO/git/refs/heads/$BRANCH" --input - > /dev/null
    else
        if gh api "repos/$REPO/git/ref/heads/$BRANCH" > /dev/null 2>&1; then
            gh api --method DELETE "repos/$REPO/git/refs/heads/$BRANCH" > /dev/null
        fi
        jq -n --arg ref "refs/heads/$BRANCH" --arg sha "$COMMIT" '{ref: $ref, sha: $sha}' | gh api --method POST "repos/$REPO/git/refs" --input - > /dev/null
    fi

    request_body > "$DIR/body.md"
    if [ -n "$OPEN" ]; then
        jq -n --arg title "$TITLE" --rawfile body "$DIR/body.md" '{title: $title, body: $body}' | gh api --method PATCH "repos/$REPO/pulls/$OPEN" --input - > /dev/null
        note "updated pull request $OPEN for $NEW_FILE"
    else
        jq -n --arg title "$TITLE" --rawfile body "$DIR/body.md" --arg head "$BRANCH" '{title: $title, body: $body, head: $head, base: "main"}' | gh api --method POST "repos/$REPO/pulls" --input - > /dev/null
        note "opened a pull request for $NEW_FILE"
    fi
}

trial() {
    [ "$#" -eq 1 ] || usage
    mkdir -p "$1"
    fetch "$PIN_FILE" "$1/vlckit.tar.xz"
    build "$1/vlckit.tar.xz" "$(date -u +%Y.%m.%d)" "$1/out" -
    play_smoke "$1/out"
}

COMMAND="${1:-}"
[ "$#" -gt 0 ] && shift
case "$COMMAND" in
    check) check "$@" ;;
    fetch) fetch "$@" ;;
    build) build "$@" ;;
    smoke) smoke "$@" ;;
    notarize) notarize "$@" ;;
    source) source_archive "$@" ;;
    publish) publish "$@" ;;
    propose) propose "$@" ;;
    request) request "$@" ;;
    trial) trial "$@" ;;
    *) usage ;;
esac
