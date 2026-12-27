# Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
# SPDX-License-Identifier: MIT

# Tests of install, uninstall and package. build.sh reads this file for its test command; it does not run by itself.
# shellcheck shell=bash disable=SC2030,SC2031,SC2034

# Runs in a folder of its own, away from the installed copy.
test_receipt() (
    folder=$(mktemp -d "$BUILD/receipt.XXXXXX") || exit 1
    trap 'rm -rf "$folder"' EXIT
    INSTALL_DIR="$folder"
    INSTALLED="$folder/$NAME.saver"
    # Not beside the copy, as in real life: the disk may write the two folders in any order.
    mkdir "$folder/records"
    RECEIPT="$folder/records/receipt"
    fails() { echo "FAIL receipt: $1"; exit 1; }
    # cd says where it went if it took that from CDPATH.
    mkdir -p "$folder/here/same" "$folder/there/same"
    cp build.sh "$folder/here/same/"
    [[ -z "$(cd "$folder/here" && CDPATH="$folder/there" same/build.sh 2>/dev/null)" ]] || fails "the script stays in its own folder"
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
    eval "original_$(declare -f move_exactly)"
    # A power cut keeps the order of the steps only if the new copy is on the disk before the old one moves.
    (HOME="$folder"
        build() { :; }
        eval "original_$(declare -f persist)"; eval "really_$(declare -f move_exactly)"
        persist() { echo persist >> "$folder/steps"; original_persist "$@"; }
        move_exactly() { echo move >> "$folder/steps"; really_move_exactly "$@"; }
        install_saver) >/dev/null 2>&1 || fails "an update writes its files to the disk"
    [[ "$(head -3 "$folder/steps" | tr '\n' ' ')" == "persist persist move " ]] || fails "and does so before anything moves"
    if (persist "$folder/nowhere/at/all") 2>/dev/null; then fails "what is not there cannot be on the disk"; fi
    local call old home found aside
    if (settle "$folder/nowhere/at/all") 2>/dev/null; then fails "nor can a folder that is not there"; fi
    # A folder that cannot be read is not left out: the update stops, and the old copy stays with its receipt.
    old=$(stat -f %i "$INSTALLED")
    if (HOME="$folder"
        build() { :; }
        ditto() { command ditto "$@" && chmod 0 "$2/Contents/Resources/Fonts"; }
        eval "original_$(declare -f finish)"
        finish() { chmod -R u+rwX "$folder"; original_finish; }
        install_saver) >/dev/null 2>&1; then fails "an update stops at a folder that cannot be read"; fi
    [[ "$(stat -f %i "$INSTALLED")" == "$old" ]] && (check_installed_is_ours) || fails "and the old copy stays"
    # An error of the disk is not hidden by a second try, but a disk without the full flush is no error.
    for call in "EIO 1" "ENOTSUP 0"; do
        found=0
        /usr/bin/python3 -I -c "$FLUSH"'
def refuse(*_): raise OSError(getattr(errno, sys.argv[1]), "refused")
fcntl.fcntl = refuse
flush(sys.argv[2])' "${call% *}" "$folder" 2>/dev/null || found=1
        [[ "$found" == "${call#* }" ]] || fails "a disk that answers ${call% *}"
    done
    # The disk refuses to write a folder, at each place that relies on it: no copy is lost or left without its receipt.
    for call in install:1 install:2 install:3 install:4 uninstall:1; do
        old=$(stat -f %i "$INSTALLED") home="$folder/home-$call"
        mkdir -p "$home/.Trash"
        if (HOME="$home" calls=0
            build() { :; }
            flush_folders() { calls=$((calls + 1)); [[ "$calls" != "${call#*:}" ]]; }
            "${call%:*}_saver") >/dev/null 2>&1; then fails "$call stops when the disk refuses"; fi
        found=$(stat -f %i "$home/.Trash/"* 2>/dev/null || true)
        case "$call" in
            install:1) [[ "$(stat -f %i "$INSTALLED")" == "$old" ]] || fails "nothing moves before its receipt is on the disk" ;;
            install:*) aside=$(echo "$folder/.$NAME.replaced."*)
                [[ -z "$found" && "$(stat -f %i "$aside/$NAME.saver")" == "$old" ]] || fails "$call keeps the old copy until the new one is on the disk"
                [[ "$call" != install:2 ]] || { matches "$INSTALLED" "$RECEIPT.new" && matches "$aside/$NAME.saver" "$RECEIPT"; } \
                    || fails "both receipts stay until the new copy is on the disk"
                # As if the power cut had taken the new copy back: the old one is known and returns.
                if [[ "$call" == install:2 ]]; then original_move_exactly "$INSTALLED" "$home/new"
                else original_move_exactly "$aside/$NAME.saver" "$home/old"; rmdir "$aside"; fi ;;
            uninstall:1) [[ -e "$RECEIPT" && "$found" == "$old" ]] || fails "the receipt stays until the copy is gone for good"
                original_move_exactly "$(echo "$home/.Trash/"*)" "$INSTALLED" ;;
        esac
        (recover_receipt; check_installed_is_ours) >/dev/null 2>&1 && [[ -e "$INSTALLED" ]] || fails "the installed copy is known after $call"
        [[ "$call" != install:2 || "$(stat -f %i "$INSTALLED")" == "$old" ]] || fails "the old copy comes back"
    done
    # Interrupted after every single move: a working copy stays installed, with its receipt, and nothing is lost.
    local signal step command before status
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
    # A link in the place of the waiting receipt is replaced, and what it leads to stays as it is.
    receipt_for "$INSTALLED" > "$RECEIPT"
    rm -rf "$folder/.Trash/"*
    echo "precious" > "$folder/precious"
    for step in precious .Trash; do
        ln -s "$folder/$step" "$RECEIPT.new"
        (HOME="$folder"; build() { :; }; install_saver) >/dev/null 2>&1 || fails "an update with a link to $step in the way works"
        [[ "$(cat "$folder/precious")" == precious && ! -L "$RECEIPT" && ! -e "$RECEIPT.new" && ! -L "$RECEIPT.new" \
            && -z "$(find "$folder" -mindepth 1 -maxdepth 1 -name "receipt.*")" && -z "$(find "$folder/.Trash" -maxdepth 1 -type f)" ]] \
            && (check_installed_is_ours) || fails "a planted link to $step is not followed"
    done
    # A waiting receipt that is only a link to the real one must not take its place, or it would lead to itself.
    receipt_for "$INSTALLED" > "$RECEIPT"
    ln -s "$RECEIPT" "$RECEIPT.new"
    (recover_receipt) >/dev/null 2>&1
    [[ -f "$RECEIPT" && ! -L "$RECEIPT" ]] && (check_installed_is_ours) || fails "a link is no waiting receipt"
    rm -f "$RECEIPT.new"
    # The Mac went off between the two moves of an update: the next run puts the old copy back, but only a known one.
    mkdir "$folder/.$NAME.replaced.test"
    original_move_exactly "$INSTALLED" "$folder/.$NAME.replaced.test/$NAME.saver"
    cp "$RECEIPT" "$folder/kept-receipt"
    echo "file 1" > "$RECEIPT"
    (recover_receipt) >/dev/null 2>&1
    [[ ! -e "$INSTALLED" ]] || fails "an unknown copy is not put back"
    replace_file "$folder/kept-receipt" "$RECEIPT"
    # If it cannot be put back now, it stays where it is and known, so that a later run can.
    for step in install uninstall; do
        if (HOME="$folder"; build() { :; }; move_exactly() { return 1; }; "${step}_saver") >/dev/null 2>&1; then
            fails "$step stops if the old copy cannot be put back"
        fi
        matches "$folder/.$NAME.replaced.test/$NAME.saver" "$RECEIPT" || fails "$step keeps the old copy and its receipt"
    done
    (recover_receipt) >/dev/null 2>&1
    [[ -e "$INSTALLED" && ! -e "$folder/.$NAME.replaced.test" ]] && (check_installed_is_ours) || fails "the old copy is put back after a power cut"
    # The same for a waiting receipt that cannot take its place.
    mv "$RECEIPT" "$RECEIPT.new"
    if (HOME="$folder"; replace_file() { return 1; }; uninstall_saver) >/dev/null 2>&1; then fails "a receipt that has to wait stops"; fi
    matches "$INSTALLED" "$RECEIPT.new" || fails "the waiting receipt is kept"
    mv "$RECEIPT.new" "$RECEIPT"
    # The signature cannot be checked any more once the new copy is in place: the next run still knows that copy.
    rm -rf "$folder/$NAME moved "*
    before=$(stat -f %i "$INSTALLED") status=0
    (HOME="$folder" moves=0
        build() { :; }
        move_exactly() { original_move_exactly "$@" && moves=$((moves + 1)); }
        codesign() { [[ "$moves" -lt 2 ]] && command codesign "$@"; }
        install_saver) >/dev/null 2>&1 || status=$?
    [[ "$status" == 1 && "$(stat -f %i "$INSTALLED")" != "$before" && "$(stat -f %i "$folder/$NAME moved "*.saver)" == "$before" ]] \
        || fails "a copy whose signature cannot be checked stays, and so does the old one"
    (recover_receipt; check_installed_is_ours) >/dev/null 2>&1 || fails "and the next run knows it"
    [[ ! -e "$RECEIPT.new" ]] || fails "by its waiting receipt"
    rm -rf "$folder/$NAME moved "*
    # The receipt cannot be written and the new copy cannot be taken out again: its waiting receipt stays.
    mv "$RECEIPT" "$RECEIPT.new"
    mkdir "$RECEIPT"
    (move_exactly() { return 1; }; finish) >/dev/null 2>&1
    matches "$INSTALLED" "$RECEIPT.new" || fails "the only receipt of the installed copy is kept"
    rmdir "$RECEIPT"
    mv "$RECEIPT.new" "$RECEIPT"
    echo x >> "$INSTALLED/Contents/Resources/skull.map"
    if (check_installed_is_ours) 2>/dev/null; then fails "a changed copy is left alone"; fi
    echo "ok   receipt: only the copy that this script installed is moved away"
)

# Packs a copy in a folder of its own, away from the installed one and from dist.
test_package() (
    # "set -e" does not count in a function whose failure is handled, so look at each step here,
    # and give the packing a bash of its own, where a failed command ends it as it does for people.
    packs() { /bin/bash -euo pipefail -c "$(declare -f); $1 package"; }
    folder=$(mktemp -d "$BUILD/package-test.XXXXXX") || exit 1
    trap 'rm -rf "$folder"' EXIT
    fails() { echo "FAIL package: $1"; exit 1; }
    project=$PWD
    mkdir "$folder/project" && cp -R Info.plist LICENSE Packaging "$folder/project/" || fails "the project is copied"
    export NAME FLUSH BUILD="$folder" INSTALLED="$folder/$NAME.saver" INSTALL_DIR="$folder" RECEIPT="$folder/receipt"
    ditto "$SAVER" "$INSTALLED" && receipt_for "$INSTALLED" > "$RECEIPT" || fails "a copy is installed"
    cd "$folder/project" || fails "the copy opens"
    zip="dist/$NAME-$(plutil -extract CFBundleShortVersionString raw Info.plist).zip"
    packs "" > "$folder/said" || fails "it packs"
    [[ "$(tail -1 "$folder/said")" == "$(cd dist && shasum -a 256 "$(basename "$zip")")" ]] || fails "the checksum is that of the zip"
    mkdir "$folder/unpacked" && ditto -x -k "$zip" "$folder/unpacked" || fails "the zip opens"
    diff -r "$INSTALLED" "$folder/unpacked/"*"/$NAME.saver" >/dev/null || fails "the zip holds the installed copy"
    cmp -s "$project/LICENSE" "$folder/unpacked/"*/Licence.txt || fails "and the licence"
    cmp -s Packaging/Install.txt "$folder/unpacked/"*/Install.txt || fails "and the instructions"
    mkdir "$folder/licences" && cp "$project/Resources/Fonts/"*.txt "$folder/licences/" || fails "the licences are copied"
    diff -r "$folder/licences" "$folder/unpacked/"*"/Font licences" >/dev/null || fails "and the font licences"
    [[ "$(ls -A "$folder/unpacked/"* | wc -l)" -eq 4 ]] || fails "and nothing else"
    # Stopped just before the new zip takes its place: the old one is still there.
    echo "old" > "$zip" || fails "an old zip is there"
    for broken in 'replace_file() { return 1; };' 'ditto() { command ditto "$@" && [[ "$1" != -c ]]; };'; do
        if packs "$broken" >/dev/null 2>&1; then fails "a failed command is an error: $broken"; fi
        [[ "$(cat "$zip")" == old && -z "$(find dist -name ".$NAME.*")" ]] || fails "a failure keeps the old zip and leaves nothing behind"
    done
    rm "$zip"
    echo "precious" > "$folder/precious" && ln -s "$folder/precious" "$zip" || fails "a link is there"
    packs "" >/dev/null || fails "it packs over a link"
    [[ ! -L "$zip" && "$(cat "$folder/precious")" == precious ]] || fails "and does not follow it"
    echo "ok   package: the zip is what is installed, and replaces the old one in one step"
)
