# syntax=docker/dockerfile:1.7

# PostgreSQL 大版本由 GitHub Actions 动态传入，不在这里写死。
ARG PG_MAJOR
FROM postgres:${PG_MAJOR} AS postgres_base

# Dockerfile 不支持在 COPY --from 的镜像引用参数中展开 ARG。
# 因此先用动态 FROM 声明外部层，再由 COPY 按固定 stage alias 复制。
# 新增插件时，在这里增加一个 FROM，在下方增加对应的一条 COPY。
FROM ghcr.io/pglayers/pgx-pgvector:${PG_MAJOR} AS pglayer_pgvector
FROM ghcr.io/pglayers/pgx-pg_cron:${PG_MAJOR} AS pglayer_pg_cron
FROM ghcr.io/pglayers/pgx-pg_stat_monitor:${PG_MAJOR} AS pglayer_pg_stat_monitor

FROM postgres_base AS final
ARG PG_MAJOR

# 每个 pglayers 层先复制到独立临时目录，PG18+ 后续可归位到隔离命名空间。
COPY --from=pglayer_pgvector / /tmp/pglayers/pgvector/
COPY --from=pglayer_pg_cron / /tmp/pglayers/pg_cron/
COPY --from=pglayer_pg_stat_monitor / /tmp/pglayers/pg_stat_monitor/

# preload.txt 是 shared_preload_libraries 的唯一维护入口。
COPY preload.txt /tmp/preload.txt

# 初始化 SQL 由官方 postgres entrypoint 在首次初始化数据目录时执行。
COPY init/ /docker-entrypoint-initdb.d/

RUN set -eux; \
    if [ "${PG_MAJOR}" -ge 18 ]; then \
        for source_dir in /tmp/pglayers/*; do \
            [ -d "${source_dir}" ] || continue; \
            extension="${source_dir##*/}"; \
            target_dir="/extensions/${extension}"; \
            mkdir -p "${target_dir}"; \
            if [ -d "${source_dir}/lib" ]; then cp -a "${source_dir}/lib" "${target_dir}/"; fi; \
            if [ -d "${source_dir}/share" ]; then cp -a "${source_dir}/share" "${target_dir}/"; fi; \
            if [ ! -d "${target_dir}/share/extension" ]; then \
                echo "ERROR: ${extension} 层没有 share/extension，无法用于 PG${PG_MAJOR}+ 隔离布局。" >&2; \
                exit 1; \
            fi; \
        done; \
        CONTROL_PATH="$(find /extensions -mindepth 2 -maxdepth 2 -type d -name share -print | sort | paste -sd ':' -)"; \
        LIBRARY_PATH="$(find /extensions -mindepth 2 -maxdepth 2 -type d -name lib -print | sort | paste -sd ':' -)"; \
        if [ -z "${CONTROL_PATH}" ]; then \
            echo "ERROR: 未能扫描到 pglayers 的 share 控制文件目录。" >&2; \
            exit 1; \
        fi; \
        printf "extension_control_path = '%s:\$system'\n" "${CONTROL_PATH}" >> /usr/share/postgresql/postgresql.conf.sample; \
        if [ -n "${LIBRARY_PATH}" ]; then \
            printf "dynamic_library_path = '%s:\$libdir'\n" "${LIBRARY_PATH}" >> /usr/share/postgresql/postgresql.conf.sample; \
        else \
            printf "dynamic_library_path = '\$libdir'\n" >> /usr/share/postgresql/postgresql.conf.sample; \
        fi; \
    else \
        for source_dir in /tmp/pglayers/*; do \
            [ -d "${source_dir}" ] || continue; \
            cp -a "${source_dir}/." /; \
        done; \
    fi; \
    PRELOAD_LIBRARIES="$(tr -d '[:space:]' < /tmp/preload.txt)"; \
    if [ -z "${PRELOAD_LIBRARIES}" ]; then \
        echo "ERROR: preload.txt 不能为空；请填写需要预加载的库名。" >&2; \
        exit 1; \
    fi; \
    printf "shared_preload_libraries = '%s'\n" "${PRELOAD_LIBRARIES}" >> /usr/share/postgresql/postgresql.conf.sample; \
    printf "cron.database_name = 'postgres'\n" >> /usr/share/postgresql/postgresql.conf.sample; \
    printf "cron.host = ''\n" >> /usr/share/postgresql/postgresql.conf.sample; \
    rm -rf /tmp/pglayers /tmp/preload.txt