#!/usr/bin/env bash
# Daily backups, run by the `backup` service in compose.yaml.
#
# Checks once an hour whether today's copy exists and makes it if not, so a
# machine that was off at midnight catches up when it comes back. Each file is
# written under a temporary name and renamed when complete: a file with its real
# name is always whole.
set -uo pipefail
umask 077

DIR=${BACKUP_TARGET:-/backup}
BLOBS=${BLOB_SOURCE:-/data/blobs}
KEEP=${BACKUP_KEEP_DAYS:-14}

say() { printf '{"level":"%s","msg":"backup: %s"}\n' "$1" "$2"; }

run() {
	local db="$DIR/ledger-$1.dump"
	# Database first. Photos are only ever added, so a dump taken before them
	# never names one that is missing.
	if [[ ! -e $db ]]; then
		if pg_dump -Fc -f "$db.partial" && pg_restore -l "$db.partial" >/dev/null; then
			mv "$db.partial" "$db"
			say info "database saved, $(du -h "$db" | cut -f1)"
		else
			rm -f "$db.partial"
			say error 'database dump failed, trying again in an hour'
			return 1
		fi
	fi
	# A photo's name is the hash of its bytes, so one already copied never needs
	# copying again: one growing folder, not a fresh archive every day.
	local rel failed=0
	while IFS= read -r -d '' rel; do
		[[ -e "$DIR/photos/$rel" ]] && continue
		mkdir -p "$DIR/photos/$(dirname "$rel")"
		if cp -p "$BLOBS/$rel" "$DIR/photos/$rel.partial"; then
			mv "$DIR/photos/$rel.partial" "$DIR/photos/$rel"
		else
			rm -f "$DIR/photos/$rel.partial"
			failed=1
		fi
	done < <(cd "$BLOBS" 2>/dev/null && find . -type f ! -name '*.tmp-*' -print0)
	if ((failed)); then
		say error 'some photos could not be copied, trying again in an hour'
		return 1
	fi
	# Old dumps go only after a new one is safely in place.
	find "$DIR" -maxdepth 1 -type f -name 'ledger-*.dump' -mtime "+$KEEP" -delete
}

if [[ ${1:-} == once ]]; then
	run "$(date +%F)"
	exit
fi

trap 'exit 0' TERM INT
while true; do
	run "$(date +%F)"
	sleep 3600 &
	wait $!
done
