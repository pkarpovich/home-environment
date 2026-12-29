#!/bin/bash
set -euo pipefail

dump_dir="${1:?usage: pre-backup.sh <dump-dir>}"
mkdir -p "$dump_dir"

# Each dump is chained with && and its failure is reported, so one dump that
# fails does not skip the others. pipefail makes a dump that fails behind gzip
# a failure, not an empty archive.
failed=0
fail() {
    echo "pre-backup: $1 failed" >&2
    failed=1
}

running() {
    [ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" = true ]
}

dump_postgres() {
    local user
    user="$(docker exec "$1" printenv POSTGRES_USER 2>/dev/null || echo postgres)"
    docker exec "$1" pg_dumpall -U "$user" | gzip > "$dump_dir/$1.sql.gz.tmp" &&
        mv "$dump_dir/$1.sql.gz.tmp" "$dump_dir/$1.sql.gz"
}

dump_gamelog() {
    docker exec gamelog-db sh -c 'MYSQL_PWD="$MARIADB_PASSWORD" mariadb-dump -u "$MARIADB_USER" --single-transaction "$MARIADB_DATABASE"' | gzip > "$dump_dir/gamelog-db.sql.gz.tmp" &&
        mv "$dump_dir/gamelog-db.sql.gz.tmp" "$dump_dir/gamelog-db.sql.gz"
}

# The snapshot API takes POST only since v1.158.
snapshot_victoriametrics() {
    docker exec victoriametrics wget -qO- --post-data= http://127.0.0.1:8428/snapshot/delete_all >/dev/null &&
        docker exec victoriametrics wget -qO- --post-data= http://127.0.0.1:8428/snapshot/create >/dev/null
}

dump_sqlite() {
    local out
    out="$dump_dir/sqlite$(printf %s "$1" | tr / _)"
    sqlite3 "$1" ".backup '$out.tmp'" &&
        mv "$out.tmp" "$out"
}

for c in content-collector-postgres youtube-postgres overcast-postgres pgvector heap-postgres bookorbit-db; do
    running "$c" || continue
    dump_postgres "$c" || fail "$c"
done

if running gamelog-db; then
    dump_gamelog || fail gamelog-db
fi

if running victoriametrics; then
    snapshot_victoriametrics || fail victoriametrics
fi

for db in /home/pi/turtle-hub/.db/*.db /home/pi/magnet-feed-sync/.db/*.db /home/pi/home-environment/volumes/linkding/*.sqlite3 /srv/gitea/gitea/gitea.db /var/lib/docker/volumes/turtle-hub_yotei_data/_data/yotei.db /var/lib/docker/volumes/turtle-hub_esports_data/_data/esports.db; do
    [ -f "$db" ] || continue
    dump_sqlite "$db" || fail "$db"
done

exit "$failed"
