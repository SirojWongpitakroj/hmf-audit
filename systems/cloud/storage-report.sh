#!/usr/bin/env bash
# Report the storage a database instance holds. Run it ON each database instance
# after an experiment has seeded it. Prints CSV: engine,object,bytes.
#
#   bash systems/cloud/storage-report.sh >storage-$(hostname).csv
#
# PostgreSQL sizes include indexes and TOAST. Cassandra sizes are the live SSTable
# bytes after a flush, per table, before any further compaction.
. "$(dirname "${BASH_SOURCE[0]}")/provision/common.sh"

echo "engine,object,bytes"
running() { sudo docker ps --format '{{.Names}}' | grep -qx "$1"; }

if running fair-postgres; then
    sudo docker exec fair-postgres psql -At -F, -U "$CLOUD_PG_USER" -d "$CLOUD_PG_DB" -c \
        "SELECT 'postgres', schemaname || '.' || relname, pg_total_relation_size(relid)
         FROM pg_catalog.pg_statio_user_tables ORDER BY 2"
fi

if running fair-cassandra; then
    sudo docker exec fair-cassandra nodetool flush
    sudo docker exec fair-cassandra nodetool tablestats |
        awk '/^Keyspace ?:/ {keyspace = $NF}
             /Table:/ {table = $NF}
             /Space used \(live\):/ && keyspace !~ /^system/ {print "cassandra," keyspace "." table "," $NF}'
fi
