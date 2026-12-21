#!/usr/bin/env bash
# 把浏览器留下的 .crdownload / Unconfirmed* 还原成正确格式的文件。
# 用法：
#   ./get_export.sh              # 处理最新一个
#   ./get_export.sh --all        # 处理全部残留
#   ./get_export.sh --extract    # 处理最新一个，且 zip/xlsx 自动解压
#   ./get_export.sh --all --extract

set -uo pipefail

DL="$HOME/Downloads"
DO_ALL=0
DO_EXTRACT=0

for a in "$@"; do
  case "$a" in
    --all) DO_ALL=1 ;;
    --extract) DO_EXTRACT=1 ;;
    *) echo "未知参数：$a"; exit 1 ;;
  esac
done

fsize() {
  stat -f%z "$1" 2>/dev/null || stat -c%s "$1" 2>/dev/null || echo 0
}

sniff() {  # 输出正确的扩展名
  local f="$1" magic ext
  magic=$(head -c 4 "$f" | od -An -tx1 | tr -d ' \n')
  case "$magic" in
    504b0304) ext=zip ;;
    25504446) ext=pdf ;;
    d0cf11e0) ext=xls ;;
    ffd8ff*)  ext=jpg ;;
    89504e47) ext=png ;;
    *)        ext=bin ;;
  esac
  if [ "$ext" = zip ] && unzip -l "$f" 2>/dev/null | grep -q "xl/workbook.xml"; then
    ext=xlsx
  fi
  echo "$ext"
}

extract_zip() {  # $1=压缩包 $2=目标目录
  local src="$1" dst="$2"
  mkdir -p "$dst"
  python3 - "$src" "$dst" <<'PY'
import sys, zipfile, os
src, dst = sys.argv[1], sys.argv[2]
z = zipfile.ZipFile(src)
for i in z.infolist():
    name = i.filename.replace('\\', '/')
    try:
        name = name.encode('cp437').decode('gbk')
    except Exception:
        pass
    p = os.path.join(dst, name)
    os.makedirs(os.path.dirname(p) or dst, exist_ok=True)
    with z.open(i) as f, open(p, 'wb') as o:
        o.write(f.read())
print('  已解压 %d 个文件 -> %s' % (len(z.infolist()), dst))
PY
}

process_one() {
  local f="$1" prev=-1 cur=0 i ext base out
  echo "处理：$f"

  # 等大小不再变化，避免把还在写的文件当成成品
  for i in 1 2 3 4 5 6 7 8 9 10; do
    cur=$(fsize "$f")
    if [ "$cur" = "$prev" ] && [ "$cur" -gt 0 ]; then break; fi
    prev=$cur
    sleep 2
  done

  if [ "$cur" -eq 0 ]; then
    echo "  跳过：文件为空（可能是真正失败的下载）"
    return 1
  fi
  echo "  大小：$cur 字节"

  ext=$(sniff "$f")
  base="export_$(date +%Y%m%d_%H%M%S)"
  out="$DL/$base.$ext"

  # 浏览器可能还占着文件，先复制再删除
  cp "$f" "$out" || { echo "  复制失败"; return 1; }
  rm -f "$f"
  echo "  已还原：$out"

  if [ "$DO_EXTRACT" -eq 1 ] && [ "$ext" = zip ]; then
    extract_zip "$out" "$DL/${base}_files"
  fi
  return 0
}

cd "$DL" || exit 1

if [ "$DO_ALL" -eq 1 ]; then
  found=0
  seen=" "
  for f in "$DL"/*.crdownload "$DL"/Unconfirmed*; do
    [ -e "$f" ] || continue
    case "$seen" in *" $f "*) continue ;; esac
    seen="$seen$f "
    found=1
    process_one "$f"
  done
  [ "$found" -eq 0 ] && echo "没有需要处理的文件"
else
  latest=$(ls -t "$DL"/*.crdownload "$DL"/Unconfirmed* 2>/dev/null | head -1)
  if [ -z "$latest" ]; then
    echo "没有找到 .crdownload 或 Unconfirmed* 文件"
    exit 1
  fi
  process_one "$latest"
fi
