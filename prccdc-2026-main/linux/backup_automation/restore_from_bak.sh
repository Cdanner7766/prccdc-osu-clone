#!/usr/bin/env bash

# Restore files or directories from backups created by backup_lin.sh / initialstate.sh
# Usage: sudo bash restore_from_bak.sh [OPTIONS]
# Run with -h for help.
# living document; update as needed
# last updated: 3-20-2026

set -euo pipefail

BAK_DIR="/bak"
SCRIPT_NAME="$(basename "$0")"

usage() {
    cat <<EOF
Usage: sudo bash $SCRIPT_NAME [OPTION]

Restore from backups created by backup_lin.sh or initialstate.sh.

Options:
  -d <dir>       Backup directory to use (default: /bak)
  -e             Restore /etc from init_etc.tar.gz
  -b             Restore /bin from init_bin.tar.gz
  -H             Restore /home from init_home.tar.gz
  -w             Restore /var/www/html from init_html.tar.gz
  -f <path>      Restore a single file from the most relevant archive
                 Example: -f /etc/ssh/sshd_config
  -p             Restore /etc/passwd, /etc/group from snapshots
  -s             Show a diff of current state vs. backup snapshots
  -h             Show this help message

Examples:
  sudo bash $SCRIPT_NAME -e                        # Restore entire /etc
  sudo bash $SCRIPT_NAME -f /etc/ssh/sshd_config   # Restore one file
  sudo bash $SCRIPT_NAME -s                        # Diff current state vs backup
  sudo bash $SCRIPT_NAME -d /tmp/bak -p            # Use alternate backup dir, restore passwd/group
EOF
}

log()  { echo "[$(date '+%H:%M:%S')] $*"; }
warn() { echo "[$(date '+%H:%M:%S')] WARNING: $*" >&2; }
die()  { echo "[$(date '+%H:%M:%S')] ERROR: $*" >&2; exit 1; }

require_root() {
    [[ $EUID -eq 0 ]] || die "This script must be run as root (sudo)."
}

check_bak_dir() {
    [[ -d "$BAK_DIR" ]] || die "Backup directory not found: $BAK_DIR  (use -d to specify)"
}

restore_archive() {
    local archive="$BAK_DIR/$1"
    local dest="${2:-/}"
    [[ -f "$archive" ]] || die "Archive not found: $archive"
    log "Restoring $archive → $dest"
    tar -xzf "$archive" -C "$dest"
    log "Done."
}

restore_single_file() {
    local target="$1"
    # Strip leading slash for tar path matching
    local tar_path="${target#/}"

    # Pick the right archive based on path prefix
    if [[ "$target" == /etc/* ]]; then
        archive="$BAK_DIR/init_etc.tar.gz"
    elif [[ "$target" == /home/* ]]; then
        archive="$BAK_DIR/init_home.tar.gz"
    elif [[ "$target" == /bin/* ]]; then
        archive="$BAK_DIR/init_bin.tar.gz"
    elif [[ "$target" == /var/www/html/* ]]; then
        archive="$BAK_DIR/init_html.tar.gz"
    else
        die "No archive mapped for path: $target  (supported prefixes: /etc /home /bin /var/www/html)"
    fi

    [[ -f "$archive" ]] || die "Archive not found: $archive"

    log "Restoring $target from $archive"
    # Backup the current file before overwriting
    if [[ -f "$target" ]]; then
        cp -p "$target" "${target}.pre-restore.$(date +%s)"
        log "Saved current file as ${target}.pre-restore.*"
    fi

    tar -xzf "$archive" -C / "$tar_path"
    log "Done: $target restored."
}

restore_passwd_group() {
    local src_passwd="$BAK_DIR/init_passwd"
    local src_group="$BAK_DIR/init_group"

    [[ -f "$src_passwd" ]] || die "init_passwd not found in $BAK_DIR"
    [[ -f "$src_group"  ]] || die "init_group not found in $BAK_DIR"

    log "Backing up current /etc/passwd and /etc/group before overwrite..."
    cp -p /etc/passwd "/etc/passwd.pre-restore.$(date +%s)"
    cp -p /etc/group  "/etc/group.pre-restore.$(date +%s)"

    cp "$src_passwd" /etc/passwd
    cp "$src_group"  /etc/group
    log "Restored /etc/passwd and /etc/group from backup."
}

show_diff() {
    local found_diff=0

    log "=== Diffing current state vs. backup snapshots in $BAK_DIR ==="

    if [[ -f "$BAK_DIR/init_passwd" ]]; then
        echo ""
        echo "--- /etc/passwd changes (backup vs. current) ---"
        diff "$BAK_DIR/init_passwd" /etc/passwd || found_diff=1
    fi

    if [[ -f "$BAK_DIR/init_group" ]]; then
        echo ""
        echo "--- /etc/group changes (backup vs. current) ---"
        diff "$BAK_DIR/init_group" /etc/group || found_diff=1
    fi

    if [[ -f "$BAK_DIR/init_systemctl" ]]; then
        echo ""
        echo "--- systemctl units changes (backup vs. current) ---"
        diff "$BAK_DIR/init_systemctl" <(systemctl list-units 2>/dev/null) || found_diff=1
    fi

    if [[ -f "$BAK_DIR/init_lsmod" ]]; then
        echo ""
        echo "--- lsmod changes (backup vs. current) ---"
        diff "$BAK_DIR/init_lsmod" <(lsmod 2>/dev/null) || found_diff=1
    fi

    if [[ $found_diff -eq 0 ]]; then
        log "No differences found between backup snapshots and current state."
    else
        log "Differences detected — review output above."
    fi
}

# ---- Argument parsing ----

[[ $# -eq 0 ]] && { usage; exit 0; }

DO_ETC=0; DO_BIN=0; DO_HOME=0; DO_HTML=0; DO_PASSWD=0; DO_DIFF=0
SINGLE_FILE=""

while getopts ":d:ebHwf:psh" opt; do
    case $opt in
        d) BAK_DIR="$OPTARG" ;;
        e) DO_ETC=1 ;;
        b) DO_BIN=1 ;;
        H) DO_HOME=1 ;;
        w) DO_HTML=1 ;;
        f) SINGLE_FILE="$OPTARG" ;;
        p) DO_PASSWD=1 ;;
        s) DO_DIFF=1 ;;
        h) usage; exit 0 ;;
        :) die "Option -$OPTARG requires an argument." ;;
        \?) die "Unknown option: -$OPTARG" ;;
    esac
done

require_root
check_bak_dir

[[ $DO_DIFF   -eq 1 ]] && show_diff
[[ $DO_PASSWD -eq 1 ]] && restore_passwd_group
[[ $DO_ETC    -eq 1 ]] && restore_archive "init_etc.tar.gz"
[[ $DO_BIN    -eq 1 ]] && restore_archive "init_bin.tar.gz"
[[ $DO_HOME   -eq 1 ]] && restore_archive "init_home.tar.gz"
[[ $DO_HTML   -eq 1 ]] && restore_archive "init_html.tar.gz"
[[ -n "$SINGLE_FILE"  ]] && restore_single_file "$SINGLE_FILE"
