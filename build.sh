#!/bin/bash
# Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
# SPDX-License-Identifier: MIT

# Builds, tests, installs and removes the MatrixSkull screen saver. Needs only the Command Line Tools.
set -euo pipefail
# Before any other command: a program with the name of a system tool in a folder of the user must not run instead of it.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
# Nor must CDPATH lead to another folder of the same name.
unset CDPATH
cd "$(dirname "$0")"

# Only soak takes an argument. Anything else is a mistake, so say so before doing something.
[[ $# -le 1 || ( "$1" == soak && $# -eq 2 ) ]] || set -- help
if [[ ! "${1:-}" =~ ^(build|test|check|soak|thumbnails|skull|show|install|uninstall|package)$ ]]; then
    echo "usage: $0 build|test|check|soak [seconds]|thumbnails|skull|show|install|uninstall|package" >&2
    exit 2
fi

NAME=MatrixSkull
BUNDLE_ID=io.github.noukutech.MatrixSkull
MIN_MACOS=26.0
PICTURES=build
# Not inside the project: iCloud adds Finder attributes to bundles in Documents, and codesign rejects those.
BUILD="$HOME/Library/Caches/$BUNDLE_ID"
SAVER="$BUILD/$NAME.saver"
# The same saver with what the test host needs. It is never installed or packed.
TEST_SAVER="$BUILD/test/$NAME.saver"
INSTALL_DIR="$HOME/Library/Screen Savers"
INSTALLED="$INSTALL_DIR/$NAME.saver"
RECEIPT="$HOME/Library/Application Support/$BUNDLE_ID/installed-code-hash"

# Runs share build output, so allow one at a time. The system drops the lock if a run dies.
# This keeps honest runs apart. It does not protect against a program that wants to interfere.
# This script deletes folders in there, and opening a pipe would wait for ever. So nothing may lead somewhere else.
for folder in "$BUILD" "$BUILD/"{test,obj,package}; do
    [[ ! -L "$folder" ]] || { echo "Refusing: $folder is a link." >&2; exit 1; }
done
mkdir -p "$BUILD"
[[ ! -L "$BUILD/lock" ]] && [[ -f "$BUILD/lock" || ! -e "$BUILD/lock" ]] || { echo "Refusing: $BUILD/lock is not a file." >&2; exit 1; }
exec 9>>"$BUILD/lock"
lockf -t 120 9
# What a build left that failed or was interrupted.
rm -rf "$BUILD/obj"

# Waits for every background job, then fails if any failed. Never leaves a job writing after the lock is released.
wait_all() {
    local pid status=0
    for pid in "$@"; do wait "$pid" || status=1; done
    return "$status"
}

# universal <output> <swiftc arguments...>
universal() {
    local output=$1 arch objects pids=()
    shift
    # A folder of its own, because the saver and its test version are built at the same time under one name.
    mkdir -p "$BUILD/obj"
    objects=$(mktemp -d "$BUILD/obj/XXXXXX")
    for arch in arm64 x86_64; do
        swiftc -O -wmo -swift-version 6 -target "$arch-apple-macosx$MIN_MACOS" \
            "$@" -o "$objects/$arch" &
        pids+=($!)
    done
    wait_all "${pids[@]}"
    lipo -create "$objects/"{arm64,x86_64} -output "$output"
    rm -rf "$objects"
}

# bundle <output> <further swiftc arguments...>
bundle() {
    local saver=$1 arch
    shift
    rm -rf "$saver"
    mkdir -p "$saver/Contents/MacOS"
    cp Info.plist "$saver/Contents/Info.plist"
    ditto --noextattr Resources "$saver/Contents/Resources"
    # The licence has to come along with every copy, also when somebody passes on only the saver.
    cp LICENSE "$saver/Contents/Resources/LICENSE.txt"
    universal "$saver/Contents/MacOS/$NAME" "$@" -module-name "$NAME" -emit-library -Xlinker -bundle Sources/*.swift
    codesign --force --sign - "$saver"
    codesign --verify --strict "$saver"
    for arch in arm64 x86_64; do lipo "$saver/Contents/MacOS/$NAME" -verify_arch "$arch"; done
    echo "Built $saver ($(lipo -archs "$saver/Contents/MacOS/$NAME"))"
}

# Warnings do not stop this one: a later compiler may have new ones, and people should still be able to install.
build() { bundle "$SAVER"; }

build_for_tests() { bundle "$TEST_SAVER" -warnings-as-errors -D TEST_HOOKS; }

# Pictures go into the project, so not through a link to somewhere else, neither of the folder nor of a picture.
make_pictures_folder() {
    [[ ! -L "$PICTURES" ]] || { echo "Refusing: $PICTURES is a link." >&2; exit 1; }
    mkdir -p "$PICTURES"
    [[ -z "$(find "$PICTURES" -type l)" ]] || { echo "Refusing: there is a link in $PICTURES." >&2; exit 1; }
}

# "check" leaves out what needs a display: a Mac in a data centre may not show windows as a real one does.
run_tests() {
    source Tests/install-tests.sh
    local pids=() hosts=()
    build & pids+=($!)
    build_for_tests & pids+=($!)
    universal "$BUILD/unit-tests" -warnings-as-errors -parse-as-library \
        Sources/{FrameLimiter,RainSettings,RainOptions,Palette,RainScene,RainSimulation,SkullMap,Skull,SkullStyle,Caption,BurnIn,Show,BundledFiles}.swift \
        Tests/*Tests.swift & pids+=($!)
    universal "$BUILD/bundle-host" -warnings-as-errors -parse-as-library Tests/*Host.swift & pids+=($!)
    wait_all "${pids[@]}"
    if [[ "$1" == check ]]; then
        "$BUILD/unit-tests"
        test_receipt
        test_package
        return
    fi
    make_pictures_folder
    # Once with Metal and once with the Core Text fallback.
    pids=()
    "$BUILD/unit-tests" & pids+=($!)
    local part
    for part in test options; do
        "$BUILD/bundle-host" "$TEST_SAVER" "$part" "$PICTURES" & hosts+=($!)
        MATRIXSKULL_METAL_FAULT=unavailable "$BUILD/bundle-host" "$TEST_SAVER" "$part" "$PICTURES" & hosts+=($!)
    done
    # And the saver that people get, which has no doors for tests.
    "$BUILD/bundle-host" "$SAVER" release "$PICTURES" & hosts+=($!)
    local status=0
    # Not in the background, where bash ignores Ctrl-C.
    test_receipt || status=1
    test_package || status=1
    wait_all "${pids[@]}" "${hosts[@]}" || status=1
    # macOS may write the emptied options of a test after that test has removed the file. Only those of this run.
    local host
    for host in "${hosts[@]}"; do rm -f "$HOME/Library/Preferences/ByHost/$BUNDLE_ID.test-$host"[.-]*plist; done
    return "$status"
}

# Measures CPU, GPU and memory use at full-screen size, off screen. Takes a number of seconds.
# Starts just before the first skull, so that ten minutes cover more than two rounds.
soak() {
    build_for_tests
    universal "$BUILD/bundle-host" -warnings-as-errors -parse-as-library Tests/*Host.swift
    "$BUILD/bundle-host" "$TEST_SAVER" soak "$1" 1920 1080 49
}

# Redraws the pictures that System Settings shows in its picker. They are kept in the project.
thumbnails() {
    [[ ! -L Resources ]] || { echo "Refusing: Resources is a link." >&2; exit 1; }
    build_for_tests
    universal "$BUILD/bundle-host" -warnings-as-errors -parse-as-library Tests/*Host.swift
    "$BUILD/bundle-host" "$TEST_SAVER" thumbnail Resources
}

# Computes the pictures of the skull again after a change to its shape. They are kept in the project.
skull() {
    mkdir -p "$BUILD/obj"
    swiftc -O -swift-version 6 -parse-as-library Tools/BakeSkull.swift -o "$BUILD/obj/bake-skull"
    # In the project, because one step only works within a volume, but not in Resources, where a leftover would get into
    # the saver. MAP is not local, for the trap.
    [[ ! -L Resources ]] || { echo "Refusing: Resources is a link." >&2; exit 1; }
    MAP=$(mktemp .skull.map.XXXXXX)
    trap 'rm -f "$MAP"' EXIT
    trap 'exit 1' INT TERM HUP
    "$BUILD/obj/bake-skull" "$MAP"
    chmod 644 "$MAP"
    replace_file "$MAP" Resources/skull.map
    echo "The saver only reads files that it knows. If size or checksum changed, put them into Sources/BundledFiles.swift:"
    echo "$(stat -f %z Resources/skull.map) bytes, $(shasum -a 256 Resources/skull.map)"
}

# Saves pictures of every stage of the skull.
show() {
    build_for_tests
    universal "$BUILD/bundle-host" -warnings-as-errors -parse-as-library Tests/*Host.swift
    make_pictures_folder
    "$BUILD/bundle-host" "$TEST_SAVER" show "$PICTURES"
    MATRIXSKULL_METAL_FAULT=unavailable "$BUILD/bundle-host" "$TEST_SAVER" show "$PICTURES"
}

# Prints the hashes that identify exactly this signed bundle, one per architecture; fails if it was altered.
code_hash() {
    codesign --verify --strict "$1" 2>/dev/null || return 1
    local arch hash
    for arch in arm64 x86_64; do
        hash=$(codesign -dvvv -a "$arch" "$1" 2>&1 | sed -n "s/^CDHash=/$arch /p")
        [[ -n "$hash" ]] || return 1
        echo "$hash"
    done
}

# The hashes, and the file number that tells this copy from an identical one. Moving on the same volume keeps it.
receipt_for() {
    code_hash "$1" && stat -f "file %i" "$1"
}

# Whether this is exactly the bundle that the receipt means. What cannot be read matches nothing.
matches() {
    local found
    [[ -f "$2" && ! -L "$2" && ! -L "$1" ]] && found=$(receipt_for "$1") && [[ -n "$found" && "$found" == "$(cat "$2")" ]]
}

# After a power cut the new copy may be in place while its receipt still waits.
recover_receipt() {
    # If either cannot be put right, stop: going on could lose the receipt, and with it the only way to know the copy.
    if matches "$INSTALLED" "$RECEIPT.new"; then
        place_receipt && settle "$RECEIPT" || exit 1
    fi
    local left
    for left in "$INSTALL_DIR/.$NAME.replaced."*; do
        # Or the old copy was already moved away and the new one not there yet. Then the old one is the installed one.
        if [[ ! -e "$INSTALLED" && ! -L "$INSTALLED" ]] && matches "$left/$NAME.saver" "$RECEIPT"; then
            move_exactly "$left/$NAME.saver" "$INSTALLED" && settle "$INSTALLED" "$left/$NAME.saver" || exit 1
            echo "Put back the copy of an interrupted run" >&2
            rmdir "$left" || true
        fi
        [[ ! -e "$left/$NAME.saver" ]] || echo "An interrupted run left an old copy in $left" >&2
    done
    # Only told, because another run may be busy with it. Nothing uses such a copy.
    for left in "$INSTALL_DIR/.$NAME."??????; do
        [[ ! -e "$left/$NAME.saver" ]] || echo "An interrupted run left an unused copy in $left; you can delete that folder." >&2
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

# A power cut must not undo a step but keep a later one. So what is moved goes to the disk first, and settle stands before
# every step that relies on an earlier move. Nothing else writes folders to the disk, because an error may be reported
# only once and must reach settle. Not every disk knows F_FULLFSYNC, which also empties the memory of the disk itself;
# any other error of it is a real one, which a second try with fsync could hide.
FLUSH='
import ctypes, errno, fcntl, os, sys
def flush(path):
    file = os.open(path, os.O_RDONLY)
    try:
        try:
            fcntl.fcntl(file, fcntl.F_FULLFSYNC)
        except OSError as error:
            if error.errno not in (errno.ENOTSUP, errno.EINVAL, errno.ENOTTY):
                raise
            os.fsync(file)
    finally:
        os.close(file)
'

# Writes a file, or a folder and everything in it, to the disk.
persist() {
    /usr/bin/python3 -I -c "$FLUSH"'
def stop(error):
    # Otherwise walk leaves out a folder that it cannot read, without a word.
    raise error
try:
    for folder, _, names in os.walk(sys.argv[1], topdown=False, onerror=stop) if os.path.isdir(sys.argv[1]) else []:
        for path in [os.path.join(folder, name) for name in names] + [folder]:
            if not os.path.islink(path):
                file = os.open(path, os.O_RDONLY)
                os.fsync(file)
                os.close(file)
    flush(sys.argv[1])
except OSError as error:
    sys.exit("Could not write " + sys.argv[1] + " to the disk: " + error.strerror)
' "$1"
}

# Makes sure that what was moved to or from these paths stays so after a power cut. Once this failed it fails to the end,
# because a disk may report an error only once and then claim that all is well.
DISK_FAILED=""
settle() {
    [[ -z "$DISK_FAILED" ]] && flush_folders "$@" && return 0
    DISK_FAILED=yes
    return 1
}

flush_folders() {
    /usr/bin/python3 -I -c "$FLUSH"'
try:
    for folder in {os.path.dirname(os.path.abspath(path)) for path in sys.argv[1:]}:
        flush(folder)
except OSError as error:
    sys.exit("Could not write " + folder + " to the disk: " + error.strerror)
' "$@"
}

# Moves a bundle and fails if anything is at the destination, even an empty folder; mv and ditto would merge into it.
# This is renamex_np with RENAME_EXCL, which no command offers. Python comes with the Command Line Tools.
move_exactly() {
    /usr/bin/python3 -I -c "$FLUSH"'
system = ctypes.CDLL(None, use_errno=True)
if system.renamex_np(os.fsencode(sys.argv[1]), os.fsencode(sys.argv[2]), 4) != 0:
    sys.exit("Could not move " + sys.argv[1] + " to " + sys.argv[2] + ": " + os.strerror(ctypes.get_errno()))
' "$1" "$2"
}

# Gives a file its final name in one step. Fails if a folder has that name, where mv would move the file into it,
# and replaces a link instead of following it.
replace_file() {
    /usr/bin/python3 -I -c "$FLUSH"'
try:
    os.rename(sys.argv[1], sys.argv[2])
except OSError as error:
    sys.exit("Could not move " + sys.argv[1] + " to " + sys.argv[2] + ": " + error.strerror)
' "$1" "$2"
}

# From here on the installed copy is the new one. Its receipt must not get to the disk before the copy itself: after a power
# cut the old copy would be there with the receipt of the new one, and nothing would know it.
place_receipt() {
    settle "$INSTALLED" && replace_file "$RECEIPT.new" "$RECEIPT"
}

# Runs whenever the script ends, also after Ctrl-C. Until the new bundle is in place the old one goes back.
STAGED="" ASIDE="" IS_OURS="" PENDING=""
finish() {
    trap '' INT TERM HUP
    # One failure must not keep the rest from being cleaned up.
    set +e
    # If the disk fails, both receipts and both copies stay where they are. The next run can put right what it finds.
    if matches "$INSTALLED" "$RECEIPT.new" && ! place_receipt && [[ -z "$DISK_FAILED" ]]; then
        # Without its receipt the new copy could never be updated or removed, so take it out again.
        echo "The receipt $RECEIPT cannot be written, so the new copy is not installed." >&2
        move_exactly "$INSTALLED" "$STAGED/$NAME.saver"
        if ! matches "$STAGED/$NAME.saver" "$RECEIPT.new"; then
            move_exactly "$STAGED/$NAME.saver" "$INSTALLED"
            echo "Look into $STAGED yourself." >&2
            STAGED=""
        fi
    fi
    # If the new copy is still in place, its waiting receipt is all that knows it. Only the file number counts here:
    # a check of the signature can fail for a moment, and the receipt would be lost for good. The same if a power cut
    # could bring that copy back.
    [[ ! -e "$RECEIPT.new" && ! -L "$RECEIPT.new" ]] || [[ -f "$RECEIPT.new" && ! -L "$RECEIPT.new" && "$(stat -f "file %i" "$INSTALLED" 2>/dev/null)" == "$(grep '^file ' "$RECEIPT.new" 2>/dev/null)" ]] ||
        ! settle "$INSTALLED" || rm -f "$RECEIPT.new"
    [[ -z "$PENDING" ]] || rm -f "$PENDING"
    [[ -z "$STAGED" ]] || rm -rf "$STAGED"
    [[ -n "$ASIDE" ]] || return 0
    local old="$ASIDE/$NAME.saver" beside
    if [[ ! -e "$old" && ! -L "$old" ]] || { [[ -n "$IS_OURS" ]] && matches "$INSTALLED" "$RECEIPT" && retire_old; }; then
        :
    elif [[ -n "$DISK_FAILED" && -e "$INSTALLED" ]]; then
        echo "The disk could not be written, so the old copy is kept in $ASIDE" >&2
    elif ! move_exactly "$old" "$INSTALLED"; then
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
    # The old copy only goes once a power cut cannot take back the new one or its receipt.
    settle "$INSTALLED" "$RECEIPT" || return 1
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
    persist "$STAGED" || exit 1
    # Into a new file first: writing to a name that others can foresee would follow a link that somebody left there.
    PENDING=$(mktemp "$RECEIPT.XXXXXX")
    receipt_for "$STAGED/$NAME.saver" > "$PENDING"
    persist "$PENDING" || exit 1
    replace_file "$PENDING" "$RECEIPT.new" && settle "$RECEIPT.new" || exit 1
    move_old_aside
    move_exactly "$STAGED/$NAME.saver" "$INSTALLED" || exit 1
    matches "$INSTALLED" "$RECEIPT.new" || was_replaced
    place_receipt && settle "$RECEIPT" || exit 1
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
    # The receipt stays, in case an interrupted run left a copy that cannot be seen now. It fits no other copy.
    [[ -n "$ASIDE" ]] || { echo "Nothing is installed."; return 0; }
    trash_old || exit 1
    # Otherwise a power cut could bring back the copy without its receipt.
    settle "$INSTALLED" "$ASIDE/$NAME.saver" "$HOME/.Trash/$NAME" || exit 1
    rm -f "$RECEIPT"
}

# Makes the one file to copy to another Mac out of the installed copy, so that both are the same.
package() {
    recover_receipt
    [[ -e "$INSTALLED" ]] || { echo "Refusing: nothing is installed. Run install first." >&2; exit 1; }
    check_installed_is_ours
    local version work copy packed zip
    version=$(plutil -extract CFBundleShortVersionString raw "$INSTALLED/Contents/Info.plist")
    [[ "$version" == "$(plutil -extract CFBundleShortVersionString raw Info.plist)" ]] || {
        echo "Refusing: version $version is installed, but the project has another. Run install first." >&2; exit 1; }
    [[ ! -L dist ]] || { echo "Refusing: dist is a link." >&2; exit 1; }
    [[ -L "dist/$NAME-$version.zip" || ! -d "dist/$NAME-$version.zip" ]] || {
        echo "Refusing: dist/$NAME-$version.zip is a folder." >&2; exit 1; }
    work="$BUILD/package"
    copy="$work/Matrix Skull $version"
    rm -rf "$work"
    mkdir -p "$copy/Font licences" dist
    ditto --noextattr --norsrc "$INSTALLED" "$copy/$NAME.saver"
    cp Packaging/Install.txt "$copy/"
    cp LICENSE "$copy/Licence.txt"
    # A failed command ends the script, so two empty answers cannot pass for the same.
    packed=$(code_hash "$copy/$NAME.saver")
    [[ -n "$packed" && "$packed" == "$(grep -v '^file ' "$RECEIPT")" ]] || {
        echo "Refusing: the copy is not what was installed." >&2; exit 1; }
    cp "$copy/$NAME.saver"/Contents/Resources/Fonts/*.txt "$copy/Font licences/"
    PACKING=$(mktemp -d "dist/.$NAME.XXXXXX")
    trap 'rm -rf "$PACKING"' EXIT
    trap 'exit 1' INT TERM HUP
    zip="$NAME-$version.zip"
    ditto -c -k --norsrc --noextattr --keepParent "$copy" "$PACKING/$zip"
    # Of the zip that was just made, not of what may be at the final place a moment later.
    packed=$(cd "$PACKING" && shasum -a 256 "$zip")
    persist "$PACKING" || exit 1
    # One step, so that there is always either the old zip or the new one.
    replace_file "$PACKING/$zip" "dist/$zip" || exit 1
    echo "Packed dist/$zip, $(stat -f %z "dist/$zip") bytes. Publish this checksum apart from the zip:"
    echo "$packed"
}

case "${1:-}" in
    build) build ;;
    test | check) run_tests "$1" ;;
    soak) soak "${2-600}" ;;
    thumbnails) thumbnails ;;
    skull) skull ;;
    show) show ;;
    install) install_saver ;;
    uninstall) uninstall_saver ;;
    package) package ;;
esac
