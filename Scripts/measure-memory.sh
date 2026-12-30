#!/bin/bash
# 内存采样脚本：对一个正在运行的 MiscKit 进程采 footprint / RSS / vmmap / heap，
# 产物写到 docs/bench/memory/<时间>-<标签>/，供改动前后逐场景对照。
#
# 用法:
#   Scripts/measure-memory.sh [--label 名称] [--pid PID] [--samples N] [--interval 秒] [--heap] [--dev]
#
#   --pid PID        指定进程；不传时自动找 MiscKit 主进程（加 --dev 只找 dev 包）
#   --samples N      采样次数（默认 3）
#   --interval 秒    两次采样间隔（默认 2）
#   --heap           额外抓一份 heap 前 60 行（默认不开，开销较大）
#   --dev            自动找进程时只认产物目录里的 dev 包
#
# 备注：footprint 与 heap 采样本身会让进程停一下，这是预期行为，不要在高频路径上跑。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="idle"
TARGET_PID=""
SAMPLES=3
INTERVAL=2
WANT_HEAP=0
DEV_ONLY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --label) LABEL="${2:-}"; shift 2 ;;
        --pid) TARGET_PID="${2:-}"; shift 2 ;;
        --samples) SAMPLES="${2:-3}"; shift 2 ;;
        --interval) INTERVAL="${2:-2}"; shift 2 ;;
        --heap) WANT_HEAP=1; shift ;;
        --dev) DEV_ONLY=1; shift ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "未知参数: $1"; exit 2 ;;
    esac
done

if [ -z "$TARGET_PID" ]; then
    if [ "$DEV_ONLY" = "1" ]; then
        TARGET_PID="$(pgrep -f 'product-[^/]*/MiscKit\.app/Contents/MacOS/MiscKit$' | head -1 || true)"
    else
        TARGET_PID="$(pgrep -x MiscKit | head -1 || true)"
    fi
fi
if [ -z "$TARGET_PID" ] || ! kill -0 "$TARGET_PID" 2>/dev/null; then
    echo "找不到运行中的 MiscKit 进程（可用 --pid 指定，或 --dev 只找 dev 包）"
    exit 1
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
SAFE_LABEL="$(printf '%s' "$LABEL" | tr -cd '[:alnum:]_-' )"
OUT="$ROOT/docs/bench/memory/$STAMP-${SAFE_LABEL:-idle}"
# 原始转储（footprint / vmmap / ps / heap）放仓库外：里面有大量 9 位数字和小数计数，
# 会撞上出包前的敏感信息扫描规则；入库的只有 summary.txt。
RAW="${MISCKIT_MEMORY_RAW_DIR:-${TMPDIR:-/tmp}/misckit-memory}/$STAMP-${SAFE_LABEL:-idle}"
mkdir -p "$OUT" "$RAW"

# 家目录替换成 ~，入库的汇总不带个人路径（出包前的 scan-secrets 会拦）
EXEC_PATH="$(ps -o command= -p "$TARGET_PID" | head -1 | sed "s|$HOME|~|g")"
START_EPOCH="$(date +%s)"

footprint_mb() {
    /usr/bin/footprint -p "$TARGET_PID" 2>/dev/null \
        | awk '/Footprint:/ { for (i = 1; i <= NF; i++) if ($i == "Footprint:") { v = $(i + 1); u = $(i + 2); if (u == "GB") v = v * 1024; printf "%d", v; exit } }'
}
rss_mb() {
    local kb
    kb="$(ps -o rss= -p "$TARGET_PID" 2>/dev/null | tr -d ' ')"
    [ -n "$kb" ] && echo $((kb / 1024)) || echo 0
}

MIN_FP=""; MAX_FP=0; SUM_FP=0; MIN_RSS=""; MAX_RSS=0; SUM_RSS=0
for i in $(seq 1 "$SAMPLES"); do
    fp="$(footprint_mb)"; fp="${fp:-0}"
    rss="$(rss_mb)"
    [ -z "$MIN_FP" ] && MIN_FP="$fp"
    [ "$fp" -lt "$MIN_FP" ] && MIN_FP="$fp"
    [ "$fp" -gt "$MAX_FP" ] && MAX_FP="$fp"
    SUM_FP=$((SUM_FP + fp))
    [ -z "$MIN_RSS" ] && MIN_RSS="$rss"
    [ "$rss" -lt "$MIN_RSS" ] && MIN_RSS="$rss"
    [ "$rss" -gt "$MAX_RSS" ] && MAX_RSS="$rss"
    SUM_RSS=$((SUM_RSS + rss))
    echo "sample $i/$SAMPLES: footprint=${fp}MB rss=${rss}MB" >&2
    if [ "$i" -lt "$SAMPLES" ]; then sleep "$INTERVAL"; fi
done

/usr/bin/footprint -p "$TARGET_PID" >"$RAW/footprint.txt" 2>/dev/null || true
/usr/bin/vmmap --summary "$TARGET_PID" >"$RAW/vmmap-summary.txt" 2>/dev/null || true
ps -o pid,ppid,rss,vsz,%mem,etime,command -p "$TARGET_PID" >"$RAW/ps.txt" 2>/dev/null || true
if [ "$WANT_HEAP" = "1" ]; then
    /usr/bin/heap "$TARGET_PID" 2>/dev/null | awk 'NR <= 60 || /MiscKit\.|MiscKitCore\./' >"$RAW/heap.txt" || true
fi

{
    echo "time: $(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "label: $LABEL"
    echo "pid: $TARGET_PID"
    echo "executable: $EXEC_PATH"
    echo "samples: $SAMPLES (interval ${INTERVAL}s, span $(( $(date +%s) - START_EPOCH ))s)"
    echo "footprint_mb: min=$MIN_FP avg=$((SUM_FP / SAMPLES)) max=$MAX_FP"
    echo "rss_mb: min=$MIN_RSS avg=$((SUM_RSS / SAMPLES)) max=$MAX_RSS"
    echo "raw: $RAW"
} >"$OUT/summary.txt"

echo "汇总写入 ${OUT}；原始转储在 ${RAW}"
cat "$OUT/summary.txt"