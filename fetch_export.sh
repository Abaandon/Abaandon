#!/usr/bin/env bash
# 在内网/校园网环境下，把浏览器里"Copy as cURL"的请求变成可续传、可重试的下载。
# 用法：
#   1) Dia 中 F12/⌥⌘I → Network → 触发一次下载 → 右键该请求 → Copy as cURL
#   2) pbpaste | ./fetch_export.sh ~/Downloads/result.bin
# 说明：脚本会自动去掉原有的 -o，统一用你指定的输出文件，并加上断点续传与重试。

set -uo pipefail

OUT="${1:-$HOME/Downloads/export_$(date +%Y%m%d_%H%M%S).bin}"
CMD="$(cat)"

if [[ -z "${CMD// }" ]]; then
  echo "用法：pbpaste | $0 [输出文件路径]"
  echo "请先在浏览器里 Copy as cURL，并复制到剪贴板。"
  exit 1
fi

case "$CMD" in
  curl*) ;;
  *) echo "✗ 粘贴的内容不是 curl 命令（应以 curl 开头）"; exit 1 ;;
esac

# 去掉原有的 -o / --output，避免覆盖脚本指定的输出路径
CMD="$(printf '%s' "$CMD" | perl -pe 's/(^|\s)(-o|--output)[ =](\S+|"[^"]*"|\x27[^\x27]*\x27)//g')"

HDRS="$(mktemp -t fetchhdr)"
trap 'rm -f "$HDRS"' EXIT

echo "== 1/3 探测响应头 =="
# shellcheck disable=SC2086
if ! eval "$CMD -sS -D \"$HDRS\" -o /dev/null --max-time 60"; then
  echo "✗ 请求失败：网络不通、需要 VPN，或 cookie 已过期。"
  echo "  建议先在浏览器里刷新页面，重新登录后重新 Copy as cURL。"
  exit 1
fi

tr -d '\r' < "$HDRS" | grep -iE '^(HTTP/|content-length|content-type|content-disposition|accept-ranges)' || true

CODE="$(tr -d '\r' < "$HDRS" | awk '/^HTTP\//{c=$2} END{print c}')"
CLEN="$(tr -d '\r' < "$HDRS" | awk 'BEGIN{IGNORECASE=1}/^content-length:/{gsub(/[^0-9]/,"",$2); print $2}' | tail -1)"
CTYPE="$(tr -d '\r' < "$HDRS" | awk 'BEGIN{IGNORECASE=1}/^content-type:/{sub(/^[^:]*:[ ]*/,""); print}' | tail -1)"
RANGES="$(tr -d '\r' < "$HDRS" | grep -i '^accept-ranges: *bytes' || true)"

echo
echo "状态码：${CODE:-未知}"
echo "预期大小：${CLEN:-服务器未告知} 字节"
echo "内容类型：${CTYPE:-未知}"
echo "支持续传：$([[ -n $RANGES ]] && echo 是 || echo 否)"

case "$CODE" in
  200|206) ;;
  302|303) echo "✗ 被重定向到登录页，说明会话已失效，请重新登录后再复制请求。"; exit 1 ;;
  401|403) echo "✗ 无权限，Cookie 无效或缺少 Referer。"; exit 1 ;;
  *) echo "✗ 服务器返回 $CODE，请把上面几行发给我分析。"; exit 1 ;;
esac

# 根据 content-type 修正扩展名（仅在输出文件没有扩展名时）
if [[ "$OUT" != *.* && -n "$CTYPE" ]]; then
  case "$CTYPE" in
    *pdf*) OUT="$OUT.pdf" ;;
    *sheet*|*excel*|*spreadsheet*) OUT="$OUT.xlsx" ;;
    *csv*) OUT="$OUT.csv" ;;
    *zip*|*octet-stream*) OUT="$OUT.bin" ;;
  esac
fi

mkdir -p "$(dirname "$OUT")"

echo
echo "== 2/3 开始下载到 $OUT =="
if [[ -n "$RANGES" ]]; then
  echo "检测到支持 Range，使用断点续传（中断后自动接上）"
  # shellcheck disable=SC2086
  eval "$CMD -C - --retry 30 --retry-delay 3 --retry-all-errors -o \"$OUT\" --progress-bar"
else
  echo "服务器不支持断点续传，改为带重试的整段下载"
  for i in 1 2 3 4 5; do
    echo "—— 第 $i 次尝试"
    # shellcheck disable=SC2086
    eval "$CMD --retry 3 --retry-all-errors -o \"$OUT\" --progress-bar"
    SZ=$(stat -f%z "$OUT" 2>/dev/null || echo 0)
    if [[ -n "$CLEN" && "$SZ" -ge "$CLEN" ]]; then
      break
    fi
    echo "本次只得到 $SZ 字节，未达到 $CLEN，稍后重试"
    sleep 3
  done
fi

echo
echo "== 3/3 校验结果 =="
if [[ ! -s "$OUT" ]]; then
  echo "✗ 没有生成有效文件"
  exit 1
fi

SZ=$(stat -f%z "$OUT")
echo "实际大小：$SZ 字节"

# 常见陷阱：把登录页/错误页当成了文件
if head -c 512 "$OUT" | grep -qiE '<html|<!doctype'; then
  echo "✗ 下载到的内容是 HTML 页面（登录页或错误页），不是目标文件。"
  echo "  请检查 Cookie 是否完整、Referer 是否正确。"
  exit 1
fi

if [[ -n "$CLEN" && "$SZ" -lt "$CLEN" ]]; then
  echo "✗ 文件不完整（$SZ / $CLEN 字节），服务器在固定位置截断。"
  echo "  → 这不是客户端能解决的，需要缩小查询范围分批导出，或联系系统管理员查看后端日志。"
  exit 1
fi

echo "✓ 下载完成：$OUT"
