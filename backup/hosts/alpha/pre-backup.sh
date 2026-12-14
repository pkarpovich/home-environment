#!/bin/sh
set -eu

dump_dir="${1:?usage: pre-backup.sh <dump-dir>}"
mkdir -p "$dump_dir"

for c in content-collector-postgres youtube-postgres overcast-postgres pgvector ryot-db heap-postgres bookorbit-db; do
    docker ps --format '{{.Names}}' | grep -qx "$c" || continue
    user="$(docker exec "$c" printenv POSTGRES_USER 2>/dev/null || echo postgres)"
    docker exec "$c" pg_dumpall -U "$user" | gzip > "$dump_dir/$c.sql.gz.tmp"
    mv "$dump_dir/$c.sql.gz.tmp" "$dump_dir/$c.sql.gz"
done

if docker ps --format '{{.Names}}' | grep -qx gamelog-db; then
    docker exec gamelog-db sh -c 'MYSQL_PWD="$MARIADB_PASSWORD" mariadb-dump -u "$MARIADB_USER" --single-transaction "$MARIADB_DATABASE"' | gzip > "$dump_dir/gamelog-db.sql.gz.tmp"
    mv "$dump_dir/gamelog-db.sql.gz.tmp" "$dump_dir/gamelog-db.sql.gz"
fi

if docker ps --format '{{.Names}}' | grep -qx victoriametrics; then
    docker exec victoriametrics wget -qO- --post-data= http://127.0.0.1:8428/snapshot/delete_all >/dev/null
    docker exec victoriametrics wget -qO- --post-data= http://127.0.0.1:8428/snapshot/create >/dev/null
fi

for db in /home/pi/turtle-hub/.db/*.db /home/pi/magnet-feed-sync/.db/*.db /home/pi/home-environment/volumes/linkding/*.sqlite3 /srv/gitea/gitea/gitea.db /var/lib/docker/volumes/turtle-hub_yotei_data/_data/yotei.db; do
    [ -f "$db" ] || continue
    out="$dump_dir/sqlite$(printf %s "$db" | tr / _)"
    sqlite3 "$db" ".backup '$out.tmp'"
    mv "$out.tmp" "$out"
done
