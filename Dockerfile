# 所有外部基础层必须由构建工作流传入带 digest 的完整镜像引用。
ARG PG_BASE_IMAGE
ARG PGVECTOR_IMAGE
FROM ${PG_BASE_IMAGE} AS postgres_base

# Dockerfile 不支持在 COPY --from 的镜像引用参数中展开 ARG。
# 因此先用动态 FROM 声明外部层，再由 COPY 按固定 stage alias 复制。
# 新增插件时，先在第一个 FROM 前声明对应的 *_IMAGE ARG，再增加 FROM stage 和下方对应的 COPY。
FROM ${PGVECTOR_IMAGE} AS pglayer_pgvector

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
    mkdir -p /usr/local/share; \
    # PG17 layers use versioned paths (e.g. usr/share/postgresql/17/extension),\
    # while PG18+ layers use share/extension under the isolated layer root.\
    find /tmp/pglayers -type f -name '*.control' -printf '%f\\n' | sed 's/\\.control$//' | sort -u > /usr/local/share/pglayers-extensions.txt; \\
    if [ ! -s /usr/local/share/pglayers-extensions.txt ]; then echo "ERROR: pglayers 层未提供任何扩展 control 文件。" >&2; exit 1; fi; \
    rm -rf /tmp/pglayers