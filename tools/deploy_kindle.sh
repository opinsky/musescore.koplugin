#!/bin/bash

# Copies the plugin (and optionally .mscz scores) to an e-reader running KOReader
# over SFTP (KOReader's SSH server) with rclone. Needs rclone, ssh and a
# passwordless (key) SSH login to the device.
#
# Usage: tools/deploy_kindle.sh [-y] [--plugin-only] [scores_dir]
#   -y             skip the confirmation after the dry run
#   --plugin-only  copy only the plugin, no scores
#   scores_dir     folder of .mscz files to copy to $KINDLE_SCORES (copied, never
#                  deleted); default $SCORES_DIR. Hidden folders (.mscbackup) and
#                  other files are skipped.
#
# Settings come from the environment or from tools/deploy.conf (not in git; copy
# tools/deploy.conf.example):
#   KINDLE_HOST      device address (required)
#   KINDLE_PORT      SSH port (default 2222, KOReader's default)
#   KINDLE_USER      SSH user (default root)
#   KINDLE_KOREADER  KOReader folder on the device (default /mnt/us/koreader)
#   KINDLE_SCORES    folder for scores on the device (default /mnt/us/documents/MuseScore)
#   SCORES_DIR       local folder of .mscz files (no default)
#
# The plugin folder is mirrored to $KINDLE_KOREADER/plugins/musescore.koplugin (stale
# files there are removed). Restart KOReader afterwards to load the new version.

script_dir=$(cd "$(dirname "$0")" && pwd)
plugin_dir="$script_dir/../musescore.koplugin"
# Local settings; variables already set in the environment win
if [ -f "$script_dir/deploy.conf" ]; then
    env_before=$(export -p)
    # shellcheck source=/dev/null
    . "$script_dir/deploy.conf"
    eval "$env_before"
fi

kindle_host="${KINDLE_HOST:-}"
kindle_port="${KINDLE_PORT:-2222}"
kindle_user="${KINDLE_USER:-root}"
kindle_koreader="${KINDLE_KOREADER:-/mnt/us/koreader}"
kindle_scores="${KINDLE_SCORES:-/mnt/us/documents/MuseScore}"
if [ -z "$kindle_host" ]; then
    echo "Error: set KINDLE_HOST (the device's address) in tools/deploy.conf or the environment." >&2
    exit 1
fi

assume_yes=0
plugin_only=0
while [ $# -gt 0 ]; do
    case "$1" in
        -y) assume_yes=1 ;;
        --plugin-only) plugin_only=1 ;;
        -*) echo "Unknown option: $1" >&2; exit 1 ;;
        *) break ;;
    esac
    shift
done
scores_dir=""
if [ "$plugin_only" -ne 1 ]; then
    scores_dir="${1:-${SCORES_DIR:-}}"
    if [ -z "$scores_dir" ]; then
        echo "Error: give a folder of .mscz files, set SCORES_DIR, or use --plugin-only." >&2
        exit 1
    fi
fi

ssh_cmd="ssh -p $kindle_port -o BatchMode=yes -o ConnectTimeout=5 $kindle_user@$kindle_host"
rclone_opts=(
    --sftp-ssh "$ssh_cmd"
    --sftp-shell-type unix
    --sftp-known-hosts-file "$HOME/.ssh/known_hosts"
    --exclude ".DS_Store"
)
# Scores: only .mscz files, nothing from hidden folders such as .mscbackup
score_filters=(--filter "- .*/**" --filter "+ *.mscz" --filter "- *")

if [ ! -f "$plugin_dir/main.lua" ]; then
    echo "Error: plugin not found at $plugin_dir" >&2
    exit 1
fi
if [ -n "$scores_dir" ] && [ -z "$(find "$scores_dir" -maxdepth 1 -name '*.mscz' -print -quit)" ]; then
    echo "Error: no .mscz files in '$scores_dir'." >&2
    exit 1
fi

port_open() { nc -z -G 2 "$kindle_host" "$kindle_port" >/dev/null 2>&1; }
if ! port_open; then
    echo "Enable SSH on the device ($kindle_host:$kindle_port), then press Enter."
    read -r
    for _ in $(seq 15); do
        port_open && break
        echo "Waiting for SSH on $kindle_host:$kindle_port..."
        sleep 2
    done
    port_open || { echo "Error: SSH port $kindle_port on $kindle_host is not reachable." >&2; exit 1; }
fi
$ssh_cmd true || { echo "Error: passwordless SSH login as $kindle_user@$kindle_host failed." >&2; exit 1; }

plugin_dest=":sftp:$kindle_koreader/plugins/musescore.koplugin"
echo "Dry run:"
rclone sync "$plugin_dir" "$plugin_dest" "${rclone_opts[@]}" --dry-run 2>&1 | grep -E 'Skipped' | sed -E 's/^.*NOTICE: (.*): Skipped (copy|delete).*$/  \2 plugin: \1/'
if [ -n "$scores_dir" ]; then
    rclone copy "$scores_dir" ":sftp:$kindle_scores" "${rclone_opts[@]}" "${score_filters[@]}" --dry-run 2>&1 \
        | grep -E 'Skipped' | sed -E 's/^.*NOTICE: (.*): Skipped (copy).*$/  \2 score: \1/'
fi

if [ "$assume_yes" -ne 1 ]; then
    read -r -p "Apply? [y/N] " answer
    [[ "$answer" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
fi

echo "Installing plugin to $kindle_koreader/plugins/musescore.koplugin ..."
rclone sync "$plugin_dir" "$plugin_dest" "${rclone_opts[@]}" -P || exit 1
# The plugin folder was called mscz.koplugin before 1.0.1; remove that copy
$ssh_cmd "rm -rf '$kindle_koreader/plugins/mscz.koplugin'"
if [ -n "$scores_dir" ]; then
    echo "Copying scores to $kindle_scores ..."
    rclone copy "$scores_dir" ":sftp:$kindle_scores" "${rclone_opts[@]}" "${score_filters[@]}" -P || exit 1
fi
echo "Done. Restart KOReader (top menu > Exit > Restart KOReader) to load the plugin."
