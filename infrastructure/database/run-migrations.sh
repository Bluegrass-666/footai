#!/bin/sh
# 迁移运行器：按 app.schema_migrations 判断已应用版本，已应用则跳过。
#
# 规则（56 号施工设计 §5、openspec change add-migration-runner-and-retention-config）：
#   · 已登记版本 MUST 跳过，MUST NOT 依赖文件自身的幂等写法兜底；
#   · 已登记校验和与当前文件不一致 MUST 拒绝执行，指出文件名；
#   · 校验和为空的既有行（0025 之前的基线迁移）不比对，首次运行后补齐；
#   · 未登记的版本照常执行——旧库里的 0012/0023/0024 由 0025 补登前仍会重放一次。
#
# 输出最后一行固定为 "[migrate] applied=N skipped=M"，供 DB4 门禁解析。
set -eu

PSQL="psql -h postgres -U $POSTGRES_USER -d $POSTGRES_DB -v ON_ERROR_STOP=1"
applied=0
skipped=0

has_table=$($PSQL -tAc "select to_regclass('app.schema_migrations') is not null")

# 旧库在 0025 之前没有 checksum 列；没有列时不做校验和比对。
has_checksum="f"
if [ "$has_table" = "t" ]; then
  n=$($PSQL -tAc "select count(*) from information_schema.columns where table_schema='app' and table_name='schema_migrations' and column_name='checksum'")
  if [ "$n" != "0" ]; then has_checksum="t"; fi
fi

for f in /migrations/*.sql; do
  v=$(basename "$f" | cut -d_ -f1)
  sum=$(sha256sum "$f" | cut -d' ' -f1)

  if [ "$has_table" = "t" ]; then
    exists=$($PSQL -tAc "select count(*) from app.schema_migrations where version='$v'")
    if [ "$exists" != "0" ]; then
      prev=""
      if [ "$has_checksum" = "t" ]; then
        prev=$($PSQL -tAc "select coalesce(checksum,'') from app.schema_migrations where version='$v'")
      fi
      if [ -n "$prev" ] && [ "$prev" != "$sum" ]; then
        echo "[migrate] checksum mismatch: $f" >&2
        echo "[migrate] 已应用的迁移文件被修改，拒绝执行；恢复文件或另立新迁移。" >&2
        exit 1
      fi
      if [ "$has_checksum" = "t" ] && [ -z "$prev" ]; then
        $PSQL -q -c "update app.schema_migrations set checksum='$sum' where version='$v' and checksum is null"
      fi
      skipped=$((skipped + 1))
      continue
    fi
  fi

  echo "-- applying $f"
  $PSQL -q -f "$f"

  # 0001 建表、0025 加列之后，后续文件才具备登记与比对条件。
  if [ "$has_table" != "t" ]; then
    has_table=$($PSQL -tAc "select to_regclass('app.schema_migrations') is not null")
  fi
  if [ "$has_table" = "t" ] && [ "$has_checksum" != "t" ]; then
    n=$($PSQL -tAc "select count(*) from information_schema.columns where table_schema='app' and table_name='schema_migrations' and column_name='checksum'")
    if [ "$n" != "0" ]; then has_checksum="t"; fi
  fi
  if [ "$has_checksum" = "t" ]; then
    $PSQL -q -c "update app.schema_migrations set checksum='$sum' where version='$v' and checksum is null"
  fi
  applied=$((applied + 1))
done

echo "[migrate] applied=$applied skipped=$skipped"
