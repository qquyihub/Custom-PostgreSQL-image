# syntax=docker/dockerfile:1.7

# PostgreSQL 大版本由 GitHub Actions 动态传入，不在这里写死。
ARG PG_MAJOR
FROM postgres:${PG_MAJOR} AS postgres_base

# Dockerfile 不支持在 COPY --from 的镜像引用参数中展开 ARG。
# 因此先用动态 FROM 声明外部层，再由 COPY 按固定 stage alias 复制。
# 新增插件时，在这里增加一个 FROM，在下方增加对应的一条 COPY。
FROM ghcr.io/pglayers/pgx-pgvector:${PG_MAJOR} AS pglayer_pgvector

FROM postgres_base AS final
ARG PG_MAJOR

# 将 pglayers 扩展层复制到独立临时目录，再按 PostgreSQL 版本布局安装。
COPY --from=pglayer_pgvector / /tmp/pglayers/pgvector/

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
    rm -rf /tmp/pglayers