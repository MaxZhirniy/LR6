#!/usr/bin/env bash
set -euo pipefail

project=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
state="$project/.demo-db"
if ! command -v pg_config >/dev/null; then
    echo 'Установите postgresql, postgresql-client и libpq-dev.' >&2
    exit 1
fi
pgbin=$(pg_config --bindir)
if [[ ! -x "$pgbin/initdb" || ! -x "$pgbin/pg_ctl" ]]; then
    echo 'Не найдены серверные программы PostgreSQL. Установите postgresql.' >&2
    exit 1
fi
if [[ $(id -u) == 0 ]]; then
    echo 'Запускайте demo.sh от обычного пользователя без sudo.' >&2
    exit 1
fi
port=55439

if [[ ${1:-} == stop ]]; then
    if [[ -d "$state/data" ]] && "$pgbin/pg_ctl" -D "$state/data" status >/dev/null; then
        "$pgbin/pg_ctl" -D "$state/data" -m fast -w stop
    fi
    exit 0
fi
if [[ ${1:-} != start && ${1:-} != run && ${1:-} != run-rust ]]; then
    printf '%s\n' 'Использование: ./demo.sh start | ./demo.sh run <номер> <дата> [параметр] | ./demo.sh run-rust <номер> <дата> [параметр] | ./demo.sh stop' >&2
    exit 2
fi

if [[ $1 == run || $1 == run-rust ]]; then
    binary=lr6
    [[ $1 != run-rust ]] || binary=lr6_rust
    if [[ ! -x "$project/$binary" ]]; then
        echo 'Сначала выполните make (C++) или make rust (Rust).' >&2
        exit 1
    fi
fi

umask 077
mkdir -p "$state"
chmod 700 "$state"
exec 9>"$state/lock"
flock 9

export PGHOST="$state" PGPORT="$port" PGUSER=lr6_owner PGDATABASE=lr6_sql
unset PGHOSTADDR PGSERVICE PGOPTIONS
if [[ ! -f "$state/data/PG_VERSION" ]]; then
    "$pgbin/initdb" -D "$state/data" -U lr6_owner -A trust -E UTF8 --locale=C.UTF-8 >/dev/null
fi
if [[ -f "$state/data/PG_VERSION" ]]; then
    stored_version=$(cat "$state/data/PG_VERSION")
    server_version=$("$pgbin/postgres" --version | awk '{print $3}' | cut -d. -f1)
    if [[ "$stored_version" != "$server_version" ]]; then
        echo 'Версия локальной учебной базы не совпадает с версией сервера. Используйте свежую распаковку проекта без .demo-db.' >&2
        exit 1
    fi
fi
if ! "$pgbin/pg_ctl" -D "$state/data" status >/dev/null; then
    "$pgbin/pg_ctl" -D "$state/data" -l "$state/postgres.log" \
        -o "-k '$state' -p $port -c listen_addresses=''" -w start 9>&- >&2
fi
if [[ ! -f "$state/ready" ]]; then
    PGDATABASE=postgres "$pgbin/createuser" lr6_reader
    PGDATABASE=postgres "$pgbin/createdb" "$PGDATABASE"
    "$pgbin/psql" -X -v reader=lr6_reader -f "$project/schema.sql" >&2
    touch "$state/ready"
fi
flock -u 9
if [[ $1 == run || $1 == run-rust ]]; then
    shift
    export PGUSER=lr6_reader
    exec "$project/$binary" "$@"
fi
