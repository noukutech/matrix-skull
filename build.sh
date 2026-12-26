#!/bin/bash
# Builds, tests, installs and removes the MatrixRain screen saver. Needs only the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

NAME=MatrixRain
BUNDLE_ID=local.hobby.MatrixRain
MIN_MACOS=26.0
PICTURES=build
# Not inside the project: iCloud adds Finder attributes to bundles in Documents, and codesign rejects those.
BUILD="$HOME/Library/Caches/$BUNDLE_ID"
SAVER="$BUILD/$NAME.saver"
INSTALL_DIR="$HOME/Library/Screen Savers"
INSTALLED="$INSTALL_DIR/$NAME.saver"
RECEIPT="$HOME/Library/Application Support/$BUNDLE_ID/installed-code-hash"

# Runs share build output, so allow one at a time. The system drops the lock if a run dies.
if [[ -z "${MATRIXRAIN_LOCKED:-}" ]]; then
    mkdir -p "$BUILD"
    MATRIXRAIN_LOCKED=1 exec lockf -k -t 120 "$BUILD/lock" /bin/bash "./$(basename "$0")" "$@"
fi

# Waits for every background job, then fails if any failed. Never leaves a job writing after the lock is released.
wait_all() {
    local pid status=0
    for pid in "$@"; do wait "$pid" || status=1; done
    return "$status"
}

# universal <output> <swiftc arguments...>
universal() {
    local output=$1 arch pids=()
    shift
    mkdir -p "$BUILD/obj"
    for arch in arm64 x86_64; do
        swiftc -O -wmo -swift-version 6 -warnings-as-errors -target "$arch-apple-macosx$MIN_MACOS" \
            "$@" -o "$BUILD/obj/$(basename "$output")-$arch" &
        pids+=($!)
    done
    wait_all "${pids[@]}"
    lipo -create "$BUILD/obj/$(basename "$output")-"{arm64,x86_64} -output "$output"
}

build() {
    rm -rf "$SAVER"
    mkdir -p "$SAVER/Contents/MacOS"
    cp Info.plist "$SAVER/Contents/Info.plist"
    ditto --noextattr Resources "$SAVER/Contents/Resources"
    universal "$SAVER/Contents/MacOS/$NAME" -module-name "$NAME" -emit-library -Xlinker -bundle Sources/*.swift
    codesign --force --sign - "$SAVER"
    codesign --verify --strict "$SAVER"
    local arch
    for arch in arm64 x86_64; do lipo "$SAVER/Contents/MacOS/$NAME" -verify_arch "$arch"; done
    echo "Built $SAVER ($(lipo -archs "$SAVER/Contents/MacOS/$NAME"))"
}

# Runs in a folder of its own, away from the installed copy.
test_receipt() (
    folder=$(mktemp -d "$BUILD/receipt.XXXXXX")
    trap 'rm -rf "$folder"' EXIT
    INSTALL_DIR="$folder"
    INSTALLED="$folder/$NAME.saver"
    RECEIPT="$folder/receipt"
    fails() { echo "FAIL receipt: $1"; exit 1; }
    ditto "$SAVER" "$folder/staged"
    receipt_for "$folder/staged" > "$RECEIPT"
    move_exactly "$folder/staged" "$INSTALLED"
    (check_installed_is_ours) || fails "the installed copy is known"
    move_exactly "$INSTALLED" "$folder/aside"
    ditto "$folder/aside" "$INSTALLED"
    if (check_installed_is_ours) 2>/dev/null; then fails "an identical copy from someone else is left alone"; fi
    code_hash "$INSTALLED" > "$RECEIPT"
    if (check_installed_is_ours) 2>"$folder/said"; then fails "a receipt without a file number proves nothing"; fi
    grep -q "older version" "$folder/said" || fails "and the message says so"
    receipt_for "$INSTALLED" > "$RECEIPT"
    # Replaced right after the check: it has to come back.
    mkdir -p "$folder/.Trash"
    ditto "$INSTALLED" "$folder/other"
    if (HOME="$folder"
        check_installed_is_ours() { move_exactly "$INSTALLED" "$folder/moved"; move_exactly "$folder/other" "$INSTALLED"; }
        uninstall_saver) 2>/dev/null; then fails "a copy that came after the check is not thrown away"; fi
    [[ -e "$INSTALLED" && -z "$(ls "$folder/.Trash")" ]] || fails "it is put back"
    # And the same when a third copy has taken its place meanwhile.
    receipt_for "$INSTALLED" > "$RECEIPT"
    ditto "$INSTALLED" "$folder/other"
    ditto "$INSTALLED" "$folder/third"
    if (HOME="$folder"
        check_installed_is_ours() { move_exactly "$INSTALLED" "$folder/moved2"; move_exactly "$folder/other" "$INSTALLED"; }
        receipt_for() { move_exactly "$folder/third" "$INSTALLED"; echo "another"; }
        uninstall_saver) 2>/dev/null; then fails "nor when the place is taken again"; fi
    [[ -e "$INSTALLED" && -z "$(ls "$folder/.Trash")" && -e "$(echo "$folder/$NAME moved "*.saver)" ]] || fails "both copies are still there to see"
    # An empty folder at the destination, as the Finder makes one before it copies, survives.
    mkdir "$folder/empty"
    if move_exactly "$INSTALLED" "$folder/empty" 2>/dev/null; then fails "an empty folder is not replaced"; fi
    # Without a Trash the installed copy goes back to its place.
    receipt_for "$INSTALLED" > "$RECEIPT"
    if (HOME="$folder/nowhere"; uninstall_saver) 2>/dev/null; then fails "no Trash"; fi
    (check_installed_is_ours) && [[ -e "$INSTALLED" ]] || fails "it is back when there is no Trash"
    # Interrupted after every single move: a working copy stays installed, with its receipt, and nothing is lost.
    local signal step command before status
    eval "original_$(declare -f move_exactly)"
    for signal in INT TERM HUP; do for step in install:1 install:2 install:3 uninstall:1 uninstall:2; do
        command=${step%:*} before=$(stat -f %i "$INSTALLED") status=0
        rm -rf "$folder/.Trash/"*
        (HOME="$folder" moves=0
            build() { :; }
            move_exactly() {
                # The new receipt counts before the old copy goes.
                [[ "$step" != install:3 || "$moves" != 2 ]] || (check_installed_is_ours) || exit 9
                original_move_exactly "$@" || return
                moves=$((moves + 1))
                [[ "$moves" != "${step#*:}" ]] || /bin/sh -c "kill -$signal \$PPID"
            }
            "${command}_saver") >/dev/null 2>&1 || status=$?
        [[ "$status" == 1 ]] || fails "$signal reaches $step, $status"
        [[ -z "$(find "$folder" -maxdepth 1 -name ".$NAME.*")" && ! -e "$RECEIPT.new" ]] || fails "$step leaves nothing behind after $signal"
        if [[ "$step" == *:1 ]]; then
            [[ "$(stat -f %i "$INSTALLED")" == "$before" ]] || fails "the old copy is back when $step gets $signal"
        else
            [[ "$(stat -f %i "$folder/.Trash/"*.saver)" == "$before" ]] || fails "the old copy is in the Trash when $step gets $signal"
        fi
        if [[ "$step" == uninstall:2 ]]; then
            [[ ! -e "$INSTALLED" ]] || fails "it is gone"
            (HOME="$folder"; build() { :; }; install_saver) >/dev/null || fails "and can be installed again"
        fi
        [[ -e "$INSTALLED" ]] && (check_installed_is_ours) || fails "a known copy is installed when $step gets $signal"
    done; done
    # An update without a Trash succeeds and keeps the old copy, but not as a second screen saver.
    rm -rf "$folder/$NAME moved "*
    before=$(stat -f %i "$INSTALLED")
    (HOME="$folder/nowhere"; build() { :; }; install_saver) >/dev/null 2>&1 || fails "an update works without a Trash"
    [[ "$(stat -f %i "$folder/$NAME old "*)" == "$before" && -z "$(ls -d "$folder/$NAME "*.saver 2>/dev/null)" ]] \
        && (check_installed_is_ours) || fails "the old copy is kept without a Trash"
    # The Mac went off before the receipt of the new copy counted. The next run makes up for that, but only for this copy.
    before=$(cat "$RECEIPT")
    rm -rf "$folder/.Trash/"*
    mv "$RECEIPT" "$RECEIPT.new"
    echo "file 1" > "$RECEIPT"
    (HOME="$folder"; build() { :; }; install_saver) >/dev/null 2>&1 || fails "an interrupted update can go on"
    (check_installed_is_ours) || fails "and its copy is known"
    [[ "$(stat -f "file %i" "$folder/.Trash/"*.saver)" == "$(grep '^file ' <<< "$before")" ]] || fails "the interrupted one is in the Trash"
    cp "$RECEIPT" "$folder/kept-receipt"
    echo "file 1" | tee "$RECEIPT" > "$RECEIPT.new"
    if (HOME="$folder"; build() { :; }; install_saver) >/dev/null 2>&1; then fails "a waiting receipt of another copy does not count"; fi
    rm -f "$RECEIPT.new"
    mv "$folder/kept-receipt" "$RECEIPT"
    # A folder in the place of the receipt would swallow it.
    mv "$RECEIPT" "$folder/kept-receipt"
    original_move_exactly "$INSTALLED" "$folder/kept"
    mkdir "$RECEIPT"
    if (HOME="$folder"; build() { :; }; install_saver) >/dev/null 2>&1; then fails "a folder is no receipt"; fi
    [[ ! -e "$INSTALLED" && -z "$(ls "$RECEIPT")" ]] || fails "nothing is installed without a receipt"
    rmdir "$RECEIPT"
    mv "$folder/kept-receipt" "$RECEIPT"
    original_move_exactly "$folder/kept" "$INSTALLED"
    # A receipt that cannot be written: the old copy goes back, because the new one would not be known.
    before=$(stat -f %i "$INSTALLED") status=0
    rm -rf "$folder/.Trash/"* "$folder/$NAME old "*
    chflags uchg "$RECEIPT"
    (HOME="$folder"; build() { :; }; install_saver) >/dev/null 2>&1 || status=$?
    chflags nouchg "$RECEIPT"
    [[ "$status" == 1 && "$(stat -f %i "$INSTALLED")" == "$before" && -z "$(ls "$folder/.Trash")" \
        && -z "$(find "$folder" -maxdepth 1 -name ".$NAME.*" -o -maxdepth 1 -name "$NAME *")" ]] \
        && (check_installed_is_ours) || fails "an update whose receipt cannot be written changes nothing"
    # A link that takes the place after the check comes back too, also when it leads nowhere from the other folder.
    original_move_exactly "$INSTALLED" "$folder/kept"
    rm -rf "$folder/.Trash/"*
    (HOME="$folder"
        check_installed_is_ours() { ln -s kept "$INSTALLED"; }
        uninstall_saver) >/dev/null 2>&1 && fails "a link is not ours"
    [[ "$(readlink "$INSTALLED")" == kept && -z "$(ls "$folder/.Trash")" ]] || fails "a link is put back"
    rm "$INSTALLED"
    original_move_exactly "$folder/kept" "$INSTALLED"
    # A first install, and something of somebody else appears after the check, or right after the new copy got there.
    original_move_exactly "$INSTALLED" "$folder/kept"
    mv "$RECEIPT" "$folder/kept-receipt"
    for step in 0 1; do
        status=0
        rm -rf "$folder/.Trash/"* "$folder/$NAME moved "* "$folder/new"
        mkdir "$folder/foreign"
        echo "half a copy" > "$folder/foreign/part"
        (HOME="$folder" moves=0
            take() {
                [[ ! -e "$INSTALLED" ]] || original_move_exactly "$INSTALLED" "$folder/new"
                original_move_exactly "$folder/foreign" "$INSTALLED"
            }
            build() { :; }
            [[ "$step" != 0 ]] || eval "$(declare -f check_installed_is_ours | sed '1s/.*/checks()/'); check_installed_is_ours() { checks; [[ -z \"\$STAGED\" ]] || take; }"
            move_exactly() {
                original_move_exactly "$@" || return
                moves=$((moves + 1))
                [[ "$step$moves" != 11 ]] || take
            }
            install_saver) >/dev/null 2>&1 || status=$?
        [[ "$status" == 1 && -f "$INSTALLED/part" && ! -e "$RECEIPT" && -z "$(ls "$folder/.Trash")" ]] \
            || fails "a first install leaves alone what appears after move $step"
        rm -rf "$INSTALLED"
    done
    mv "$folder/kept-receipt" "$RECEIPT"
    original_move_exactly "$folder/kept" "$INSTALLED"
    # Another copy takes the place during an update, before or after the new one got there: the old one stays, beside it.
    local new
    for step in 1 2; do
        receipt_for "$INSTALLED" > "$RECEIPT"
        before=$(stat -f %i "$INSTALLED") status=0
        rm -rf "$folder/.Trash/"* "$folder/$NAME moved "* "$folder/new"
        ditto "$SAVER" "$folder/foreign"
        new=$(stat -f %i "$folder/foreign")
        (HOME="$folder" moves=0
            build() { :; }
            move_exactly() {
                original_move_exactly "$@" || return
                moves=$((moves + 1))
                [[ "$moves" == "$step" ]] || return 0
                [[ ! -e "$INSTALLED" ]] || original_move_exactly "$INSTALLED" "$folder/new"
                original_move_exactly "$folder/foreign" "$INSTALLED"
            }
            install_saver) >/dev/null 2>&1 || status=$?
        [[ "$status" == 1 && "$(stat -f %i "$INSTALLED")" == "$new" && -z "$(ls "$folder/.Trash")" \
            && "$(stat -f %i "$folder/$NAME moved "*.saver)" == "$before" ]] || fails "an update keeps the old copy if the place is taken after move $step"
    done
    receipt_for "$INSTALLED" > "$RECEIPT"
    echo x >> "$INSTALLED/Contents/Resources/skull.map"
    if (check_installed_is_ours) 2>/dev/null; then fails "a changed copy is left alone"; fi
    echo "ok   receipt: only the copy that this script installed is moved away"
)

run_tests() {
    local pids=()
    build & pids+=($!)
    universal "$BUILD/unit-tests" -parse-as-library \
        Sources/{FrameLimiter,RainSettings,RainOptions,Palette,RainScene,RainSimulation,SkullMap,Skull,SkullStyle,Caption,BurnIn,Show}.swift \
        Tests/*Tests.swift & pids+=($!)
    universal "$BUILD/bundle-host" -parse-as-library Tests/*Host.swift & pids+=($!)
    wait_all "${pids[@]}"
    mkdir -p "$PICTURES"
    # Once with Metal and once with the Core Text fallback.
    pids=()
    "$BUILD/unit-tests" & pids+=($!)
    local part
    for part in test options; do
        "$BUILD/bundle-host" "$SAVER" "$part" "$PICTURES" & pids+=($!)
        MATRIXRAIN_METAL_FAULT=unavailable "$BUILD/bundle-host" "$SAVER" "$part" "$PICTURES" & pids+=($!)
    done
    local status=0
    # Not in the background, where bash ignores Ctrl-C.
    test_receipt || status=1
    wait_all "${pids[@]}" || status=1
    # macOS may write the emptied options of a test after that test has removed the file.
    rm -f "$HOME/Library/Preferences/ByHost/$BUNDLE_ID".test-*.plist
    return "$status"
}

# Measures CPU, GPU and memory use at full-screen size, off screen. Takes a number of seconds.
# Starts just before the first skull, so that ten minutes cover more than two rounds.
soak() {
    build
    universal "$BUILD/bundle-host" -parse-as-library Tests/*Host.swift
    "$BUILD/bundle-host" "$SAVER" soak "${1:-600}" 1920 1080 49
}

# Redraws the pictures that System Settings shows in its picker. They are kept in the project.
thumbnails() {
    build
    universal "$BUILD/bundle-host" -parse-as-library Tests/*Host.swift
    "$BUILD/bundle-host" "$SAVER" thumbnail Resources
}

# Computes the pictures of the skull again after a change to its shape. They are kept in the project.
skull() {
    mkdir -p "$BUILD/obj"
    swiftc -O -swift-version 6 -parse-as-library Tools/BakeSkull.swift -o "$BUILD/obj/bake-skull"
    "$BUILD/obj/bake-skull" Resources/skull.map
}

# Saves pictures of every stage of the skull.
show() {
    build
    universal "$BUILD/bundle-host" -parse-as-library Tests/*Host.swift
    mkdir -p "$PICTURES"
    "$BUILD/bundle-host" "$SAVER" show "$PICTURES"
    MATRIXRAIN_METAL_FAULT=unavailable "$BUILD/bundle-host" "$SAVER" show "$PICTURES"
}

# Prints the hashes that identify exactly this signed bundle, one per architecture; fails if it was altered.
code_hash() {
    codesign --verify --strict "$1" 2>/dev/null || return 1
    local arch
    for arch in arm64 x86_64; do codesign -dvvv -a "$arch" "$1" 2>&1 | sed -n "s/^CDHash=/$arch /p"; done
}

# The hashes, and the file number that tells this copy from an identical one. Moving on the same volume keeps it.
receipt_for() {
    code_hash "$1" && stat -f "file %i" "$1"
}

# Whether this is exactly the bundle that the receipt means. What cannot be read matches nothing.
matches() {
    local found
    [[ -f "$2" && ! -L "$1" ]] && found=$(receipt_for "$1") && [[ -n "$found" && "$found" == "$(cat "$2")" ]]
}

# After a power cut the new copy may be in place while its receipt still waits.
recover_receipt() {
    if matches "$INSTALLED" "$RECEIPT.new" && [[ ! -d "$RECEIPT" ]]; then mv -f "$RECEIPT.new" "$RECEIPT"; fi
    local left
    for left in "$INSTALL_DIR/.$NAME.replaced."*; do
        [[ ! -e "$left/$NAME.saver" ]] || echo "An interrupted run left an old copy in $left" >&2
    done
}

# Succeeds if nothing is installed or it is exactly the bundle this script last installed.
check_installed_is_ours() {
    [[ ! -d "$RECEIPT" ]] || { echo "Refusing: $RECEIPT has to be a file. Move that folder away yourself." >&2; exit 1; }
    [[ -e "$INSTALLED" || -L "$INSTALLED" ]] || return 0
    if ! matches "$INSTALLED" "$RECEIPT"; then
        if [[ -f "$RECEIPT" ]] && ! grep -q "^file " "$RECEIPT"; then
            echo "Refusing: the receipt of $INSTALLED is from an older version and does not say which copy it means." >&2
        else
            echo "Refusing: $INSTALLED was not installed by this script, or was changed since." >&2
        fi
        echo "Move it away yourself if you do not need it, then try again." >&2
        exit 1
    fi
}

# Moves a bundle and fails if anything is at the destination, even an empty folder; mv and ditto would merge into it.
# This is renamex_np with RENAME_EXCL, which no command offers. Python comes with the Command Line Tools.
move_exactly() {
    /usr/bin/python3 -I -c '
import ctypes, os, sys
system = ctypes.CDLL(None, use_errno=True)
if system.renamex_np(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 4) != 0:
    sys.exit("Could not move " + sys.argv[1] + " to " + sys.argv[2] + ": " + os.strerror(ctypes.get_errno()))
' "$1" "$2"
}

# Runs whenever the script ends, also after Ctrl-C. Until the new bundle is in place the old one goes back.
STAGED="" ASIDE="" IS_OURS=""
finish() {
    trap '' INT TERM HUP
    # One failure must not keep the rest from being cleaned up.
    set +e
    if matches "$INSTALLED" "$RECEIPT.new" && ! mv -f "$RECEIPT.new" "$RECEIPT"; then
        # Without its receipt the new copy could never be updated or removed, so take it out again.
        echo "The receipt $RECEIPT cannot be written, so the new copy is not installed." >&2
        move_exactly "$INSTALLED" "$STAGED/$NAME.saver"
        if ! matches "$STAGED/$NAME.saver" "$RECEIPT.new"; then
            move_exactly "$STAGED/$NAME.saver" "$INSTALLED"
            echo "Look into $STAGED yourself." >&2
            STAGED=""
        fi
    fi
    rm -f "$RECEIPT.new"
    [[ -z "$STAGED" ]] || rm -rf "$STAGED"
    [[ -n "$ASIDE" ]] || return 0
    local old="$ASIDE/$NAME.saver" beside
    if [[ -e "$old" || -L "$old" ]] && ! { [[ -n "$IS_OURS" ]] && matches "$INSTALLED" "$RECEIPT" && retire_old; } && ! move_exactly "$old" "$INSTALLED"; then
        # Its place is taken. Keep it beside that one, where the Finder and System Settings show it.
        beside="$INSTALL_DIR/$NAME moved $(date +%Y-%m-%d-%H%M%S)-$$.saver"
        move_exactly "$old" "$beside" || beside="$ASIDE"
        echo "The copy from there is now $beside" >&2
    fi
    rmdir "$ASIDE" 2>/dev/null || true
}

# This bash does not run the EXIT trap after every signal.
ends_with_finish() {
    trap finish EXIT
    trap 'exit 1' INT TERM HUP
}

was_replaced() {
    echo "Refusing: somebody else replaced $INSTALLED just now." >&2
    exit 1
}

move_old_aside() {
    check_installed_is_ours
    [[ -e "$INSTALLED" ]] || return 0
    # Somebody may put another copy there after the check, so look again once it cannot be exchanged any more.
    ASIDE=$(mktemp -d "$INSTALL_DIR/.$NAME.replaced.XXXXXX")
    move_exactly "$INSTALLED" "$ASIDE/$NAME.saver" || exit 1
    matches "$ASIDE/$NAME.saver" "$RECEIPT" || was_replaced
    IS_OURS=yes
}

trash_old() {
    local trashed
    trashed="$HOME/.Trash/$NAME $(date +%Y-%m-%d-%H%M%S)-$$.saver"
    move_exactly "$ASIDE/$NAME.saver" "$trashed" && echo "Moved the old copy to $trashed"
}

# After an update. Without a Trash the old copy stays under a name that System Settings does not take for a screen saver.
retire_old() {
    local kept
    trash_old && return 0
    kept="$INSTALL_DIR/$NAME old $(date +%Y-%m-%d-%H%M%S)-$$"
    move_exactly "$ASIDE/$NAME.saver" "$kept" && echo "The old copy is now $kept"
}

install_saver() {
    recover_receipt
    check_installed_is_ours
    build
    mkdir -p "$INSTALL_DIR" "$(dirname "$RECEIPT")"
    ends_with_finish
    # Copy and verify under a hidden name first, so a failed copy never sits at the live path.
    STAGED=$(mktemp -d "$INSTALL_DIR/.$NAME.XXXXXX")
    ditto "$SAVER" "$STAGED/$NAME.saver"
    receipt_for "$STAGED/$NAME.saver" > "$RECEIPT.new"
    move_old_aside
    move_exactly "$STAGED/$NAME.saver" "$INSTALLED" || exit 1
    matches "$INSTALLED" "$RECEIPT.new" || was_replaced
    mv -f "$RECEIPT.new" "$RECEIPT" || exit 1
    echo "Installed $INSTALLED"
    [[ -n "$ASIDE" ]] || return 0
    # If somebody replaced the new copy already, finish keeps the old one.
    matches "$INSTALLED" "$RECEIPT" || was_replaced
    retire_old || exit 1
}

uninstall_saver() {
    recover_receipt
    ends_with_finish
    move_old_aside
    [[ -z "$ASIDE" ]] || trash_old || exit 1
    rm -f "$RECEIPT"
}

# Makes the one file to copy to another Mac out of the installed copy, so that both are the same.
package() {
    recover_receipt
    [[ -e "$INSTALLED" ]] || { echo "Refusing: nothing is installed. Run install first." >&2; exit 1; }
    check_installed_is_ours
    local version work copy
    version=$(plutil -extract CFBundleShortVersionString raw "$INSTALLED/Contents/Info.plist")
    [[ "$version" == "$(plutil -extract CFBundleShortVersionString raw Info.plist)" ]] || {
        echo "Refusing: version $version is installed, but the project has another. Run install first." >&2; exit 1; }
    [[ ! -d "dist/$NAME-$version.zip" ]] || { echo "Refusing: dist/$NAME-$version.zip is a folder." >&2; exit 1; }
    work="$BUILD/package"
    copy="$work/Matrix Rain $version"
    rm -rf "$work"
    mkdir -p "$copy/Font licences" dist
    ditto --noextattr --norsrc "$INSTALLED" "$copy/$NAME.saver"
    cp Packaging/Install.txt "$copy/"
    # A failed command ends the script, so two empty answers cannot pass for the same.
    local packed
    packed=$(code_hash "$copy/$NAME.saver")
    [[ -n "$packed" && "$packed" == "$(grep -v '^file ' "$RECEIPT")" ]] || {
        echo "Refusing: the copy is not what was installed." >&2; exit 1; }
    cp "$copy/$NAME.saver"/Contents/Resources/Fonts/*.txt "$copy/Font licences/"
    zip="dist/.$NAME-$version.$$.zip"
    trap 'rm -f "$zip"' EXIT
    rm -f "$zip"
    ditto -c -k --norsrc --noextattr --keepParent "$copy" "$zip"
    rm -f "dist/$NAME-$version.zip"
    move_exactly "$zip" "dist/$NAME-$version.zip"
    echo "Packed dist/$NAME-$version.zip, $(stat -f %z "dist/$NAME-$version.zip") bytes"
    shasum -a 256 "dist/$NAME-$version.zip"
}

case "${1:-}" in
    build) build ;;
    test) run_tests ;;
    soak) soak "${2:-}" ;;
    thumbnails) thumbnails ;;
    skull) skull ;;
    show) show ;;
    install) install_saver ;;
    uninstall) uninstall_saver ;;
    package) package ;;
    *) echo "usage: $0 build|test|soak [seconds]|thumbnails|skull|show|install|uninstall|package" >&2; exit 2 ;;
esac
