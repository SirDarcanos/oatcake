#!/bin/sh
# Oatcake installer: downloads the latest release, checks it, puts it in Applications and opens it.
# Run it again any time to upgrade (OATCAKE_REINSTALL=1 reinstalls the same version); installed
# copies also update themselves.
#
#   curl -fsSL https://github.com/a8cteam51/oatcake/releases/latest/download/install.sh | sh
#
# Oatcake isn't notarised. Files curl downloads get no quarantine flag, so macOS doesn't block the
# app the way it blocks a downloaded zip; the checks below stand in for that.
#
# Optional environment:
#   OATCAKE_INSTALL_DIR   folder for Oatcake.app. Default: /Applications or ~/Applications,
#                         whichever it's in already, else /Applications, else ~/Applications
#   OATCAKE_FEED          another latest.json, for trying a release before it's published
#                         (the zip is fetched from beside it)
#   OATCAKE_REINSTALL=1   reinstall even when this version is already there
#
# Checks: the zip's size and SHA-256 against the release's latest.json, that the zip holds just
# Oatcake.app of that version, that the app and its recorder are validly signed with Oatcake's own
# release certificate (named below by its fingerprint, so no other certificate will do), and that
# this Mac can run it. latest.json's own signature is checked by Oatcake's updater; this script
# itself is trusted as GitHub serves it, over HTTPS. Adapted from Loominate's installer
# (github.com/a8cteam51/loominate).
#
# Everything is inside main(), so a download cut off halfway runs nothing.
main() {
    set -eu
    REPO="a8cteam51/oatcake"
    BUNDLE_ID="local.oatcake"
    # The "Oatcake Release" certificate every release is signed with (docs/releasing.md). A new
    # certificate means a new fingerprint here, in the same release.
    CERTIFICATE='certificate leaf = H"1d0c58271ef4c8fff761e1d137e4a4d5b1f28a4d"'
    FEED="${OATCAKE_FEED:-https://github.com/$REPO/releases/latest/download/latest.json}"
    # Only HTTPS, redirects included. A feed for trying a release (OATCAKE_FEED) may be served
    # over plain HTTP on this Mac.
    PROTO='=https'
    [ -z "${OATCAKE_FEED:-}" ] || PROTO='=http,https'

    say() { printf '%s\n' "$*"; }
    die() { printf 'Oatcake installer: %s\n' "$*" >&2; exit 1; }
    plist() { /usr/bin/plutil -extract "$2" raw -o - -- "$1/Contents/Info.plist" 2>/dev/null; }
    json() { /usr/bin/plutil -extract "$2" raw -o - -- "$1" 2>/dev/null; }
    # True when dotted version $1 is at least $2 (major.minor).
    at_least() {
        awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, "."); exit !((x[1] + 0 > y[1] + 0) || (x[1] + 0 == y[1] + 0 && x[2] + 0 >= y[2] + 0)) }'
    }
    # True when dotted version $1 is older than $2, part by part.
    older() {
        awk -v a="$1" -v b="$2" 'BEGIN { n = split(a, x, "."); m = split(b, y, "."); if (m > n) n = m
            for (i = 1; i <= n; i++) if (x[i] + 0 != y[i] + 0) exit !(x[i] + 0 < y[i] + 0); exit 1 }'
    }
    # True when $1 is validly signed, unmodified, and carries identifier $2 and Oatcake's certificate.
    signed_by_oatcake() {
        /usr/bin/codesign --verify --deep --strict -R "=identifier \"$2\" and $CERTIFICATE" "$1" 2>/dev/null
    }

    [ "$(id -u)" -ne 0 ] || die "don't run this with sudo; install as the person who will use Oatcake."
    [ "$(uname -s)" = "Darwin" ] || die "Oatcake is a Mac app."
    [ "$(uname -m)" = "arm64" ] || die "Oatcake needs a Mac with Apple silicon."
    MACOS="$(sw_vers -productVersion)"
    command -v curl >/dev/null || die "curl is missing."

    TMP="$(mktemp -d "${TMPDIR:-/tmp}/oatcake-install.XXXXXX")"
    trap 'rm -rf "$TMP"' EXIT
    # Stopped with Ctrl-C: stop, rather than carry on with the next step.
    trap 'exit 130' INT TERM

    say "Checking the latest Oatcake release..."
    HTTP="$(curl -sSL --proto "$PROTO" -o "$TMP/latest.json" -w '%{http_code}' "$FEED" || true)"
    case "$HTTP" in
        200) ;;
        404) die "no release is available to install yet ($FEED)." ;;
        *) die "couldn't fetch the release information (HTTP ${HTTP:-?} from $FEED)." ;;
    esac
    json "$TMP/latest.json" payload | /usr/bin/base64 -d > "$TMP/payload.json" 2>/dev/null \
        || die "the release information isn't in the expected format."
    VERSION="$(json "$TMP/payload.json" version)"
    MIN_OS="$(json "$TMP/payload.json" minimumSystemVersion)"
    ZIP_NAME="$(json "$TMP/payload.json" zip.name)"
    ZIP_URL="$(json "$TMP/payload.json" zip.url)"
    ZIP_SHA="$(json "$TMP/payload.json" zip.sha256)"
    ZIP_SIZE="$(json "$TMP/payload.json" zip.size)"
    [ "$(json "$TMP/payload.json" bundleID)" = "$BUNDLE_ID" ] || die "the release information describes a different app."
    [ -n "$VERSION" ] && [ -n "$MIN_OS" ] && [ -n "$ZIP_NAME" ] && [ -n "$ZIP_SHA" ] && [ -n "$ZIP_SIZE" ] \
        || die "the release information is incomplete."
    case "$ZIP_NAME" in */* | *' '* | '') die "the release names an unexpected file." ;; esac
    # Nothing from the release information is used until it's the kind of value it should be: a
    # size that isn't a plain number would otherwise be worked out by the shell as it's printed.
    case "$ZIP_SIZE" in *[!0-9]* | 0*) die "the release information has an unexpected size." ;; esac
    case "$VERSION" in *[!0-9.]* | .* | *. | *..*) die "the release information has an unexpected version." ;; esac
    case "$MIN_OS" in *[!0-9.]* | .* | *. | *..*) die "the release information has an unexpected macOS version." ;; esac
    case "$ZIP_SHA" in *[!0-9a-f]*) die "the release information has an unexpected checksum." ;; esac
    [ "${#ZIP_SHA}" = 64 ] || die "the release information has an unexpected checksum."
    if [ -n "${OATCAKE_FEED:-}" ]; then
        ZIP_URL="${FEED%/*}/$ZIP_NAME"
    else
        case "$ZIP_URL" in "https://github.com/$REPO/releases/download/"*) ;; *) die "the release information points somewhere unexpected." ;; esac
    fi
    at_least "$MACOS" "$MIN_OS" || die "Oatcake $VERSION needs macOS $MIN_OS or later; this Mac has $MACOS."

    if [ -n "${OATCAKE_INSTALL_DIR:-}" ]; then
        DEST_DIR="$OATCAKE_INSTALL_DIR"
    elif [ -d /Applications/Oatcake.app ]; then
        DEST_DIR=/Applications
    elif [ -d "$HOME/Applications/Oatcake.app" ]; then
        DEST_DIR="$HOME/Applications"
    elif [ -w /Applications ]; then
        DEST_DIR=/Applications
    else
        DEST_DIR="$HOME/Applications"
    fi
    mkdir -p "$DEST_DIR" 2>/dev/null || die "can't create $DEST_DIR."
    [ -w "$DEST_DIR" ] || die "can't write to $DEST_DIR. Set OATCAKE_INSTALL_DIR to a folder you own."
    DEST="$DEST_DIR/Oatcake.app"

    if [ -d "$DEST" ]; then
        CURRENT="$(plist "$DEST" CFBundleShortVersionString || echo unknown)"
        if [ "$CURRENT" = "$VERSION" ] && [ "${OATCAKE_REINSTALL:-0}" != 1 ]; then
            say "Oatcake $VERSION is already installed in $DEST_DIR."
            /usr/bin/open "$DEST"
            exit 0
        fi
        # Like the app's own updater, this only goes forwards: an older release (a withdrawn one,
        # say) isn't put over a newer one.
        if older "$VERSION" "$CURRENT"; then
            die "Oatcake $CURRENT in $DEST_DIR is newer than $VERSION, the release on offer, so nothing was installed."
        fi
        say "Upgrading Oatcake $CURRENT to $VERSION in $DEST_DIR"
    else
        say "Installing Oatcake $VERSION into $DEST_DIR"
    fi

    say "Downloading $ZIP_NAME ($((ZIP_SIZE / 1000000)) MB)..."
    curl -fL -# --proto "$PROTO" -o "$TMP/$ZIP_NAME" "$ZIP_URL" || die "the download failed ($ZIP_URL)."
    ACTUAL_SIZE="$(/usr/bin/stat -f %z "$TMP/$ZIP_NAME")"
    [ "$ACTUAL_SIZE" = "$ZIP_SIZE" ] || die "the download is $ACTUAL_SIZE bytes, not the $ZIP_SIZE the release promised. Nothing was installed."
    ACTUAL_SHA="$(/usr/bin/shasum -a 256 "$TMP/$ZIP_NAME" | cut -d' ' -f1)"
    [ "$ACTUAL_SHA" = "$ZIP_SHA" ] || die "the download's checksum doesn't match the release. Nothing was installed."

    # ditto keeps the code signatures intact; unzip can break them.
    mkdir "$TMP/unpacked"
    /usr/bin/ditto -x -k "$TMP/$ZIP_NAME" "$TMP/unpacked" || die "couldn't unpack the download."
    NEW="$TMP/unpacked/Oatcake.app"
    [ -d "$NEW" ] || die "the download doesn't contain Oatcake.app."
    [ "$(ls -A "$TMP/unpacked" | wc -l | tr -d ' ')" = 1 ] || die "the download contains more than Oatcake.app."
    /usr/bin/codesign --verify --deep --strict "$NEW" 2>/dev/null || die "the downloaded app's code signature is invalid. Nothing was installed."
    signed_by_oatcake "$NEW" "$BUNDLE_ID" \
        || die "the downloaded app isn't signed with Oatcake's release certificate. Nothing was installed."
    signed_by_oatcake "$NEW/Contents/Resources/OatcakeRecorder.app" "$BUNDLE_ID.recorder" \
        || die "the downloaded app's recorder isn't signed with Oatcake's release certificate. Nothing was installed."
    [ "$(plist "$NEW" CFBundleIdentifier)" = "$BUNDLE_ID" ] || die "the downloaded app isn't Oatcake."
    [ "$(plist "$NEW" CFBundleShortVersionString)" = "$VERSION" ] || die "the downloaded app isn't version $VERSION."
    # curl doesn't set the quarantine flag, but clear it in case the zip arrived another way.
    /usr/bin/xattr -dr com.apple.quarantine "$NEW" 2>/dev/null || true

    if /usr/bin/pgrep -xq oatcake-recorder; then
        die "Oatcake is recording a call. Stop the recording, then run the installer again."
    fi
    if /usr/bin/pgrep -xq Oatcake; then
        say "Quitting Oatcake..."
        /usr/bin/osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
        i=0
        while /usr/bin/pgrep -xq Oatcake && [ "$i" -lt 50 ]; do sleep 0.2; i=$((i + 1)); done
        /usr/bin/pgrep -xq Oatcake && die "Oatcake is still open. Quit it, then run the installer again."
    fi

    # From here to the end of the swap, Ctrl-C waits: stopping half-way would leave no Oatcake.
    trap '' INT TERM
    OLD=""
    if [ -d "$DEST" ]; then
        OLD="$DEST_DIR/.Oatcake-old-$$.app"
        mv "$DEST" "$OLD" || die "couldn't move the installed copy aside."
    fi
    if /usr/bin/ditto "$NEW" "$DEST" && signed_by_oatcake "$DEST" "$BUNDLE_ID"; then
        [ -z "$OLD" ] || rm -rf "$OLD"
    else
        rm -rf "$DEST"
        [ -z "$OLD" ] || mv "$OLD" "$DEST"
        die "installing into $DEST_DIR failed; the previous copy was put back."
    fi
    trap 'exit 130' INT TERM
    touch "$DEST"
    /usr/bin/open "$DEST"

    say ""
    say "Installed Oatcake $VERSION in $DEST_DIR."
    say "The first recording asks for microphone and system-audio permission for Oatcake; allow both."
    say "Summaries are written on this Mac. Oatcake downloads the model for them (3 GB, or 20.5 GB on a Mac with 32 GB of memory or more) during your first call."
    say "Oatcake checks for updates itself from now on (Settings > Updates)."
}

main "$@"
