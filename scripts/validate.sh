#!/usr/bin/env bash
# plumb 真机验证脚本：在真实 Linux /proc 上跑受控场景，产出可追溯证据。
#
# 用法：
#   ./scripts/validate.sh            # 自动构建 plumb 后运行全部场景
#   PLUMB_BIN=./plumb ./scripts/validate.sh   # 用现成二进制
#
# 产物（写到仓库根的 validation/ 下）：
#   validation/report.json     机器可读结果
#   validation/summary.md      可粘进 docs/VALIDATION.md 的摘要
#   validation/<n>_*.txt        每个场景的原始输出
#
# 设计原则：每个场景只做一件事，抓真实输出，不强行判 pass。
# 机器空闲与否会影响某些判定（如 CPU 是否触发 finding），所以 verdict 旁永远附原始片段。

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

OUT="$ROOT/validation"
rm -rf "$OUT"; mkdir -p "$OUT"

# ---- 定位 plumb 二进制 -------------------------------------------------
# 随包附带的预编译二进制（从 Windows 打包时没有 +x），先补可执行位，
# 这样目标机器没装 Go 也能直接跑。
[ -f "$ROOT/plumb" ] && chmod +x "$ROOT/plumb" 2>/dev/null || true
if [ -n "${PLUMB_BIN:-}" ]; then
  PLUMB="$PLUMB_BIN"
elif command -v go >/dev/null 2>&1; then
  echo "[build] go build -o $OUT/plumb ./cmd/plumb"
  go build -o "$OUT/plumb" ./cmd/plumb || { echo "build failed"; exit 1; }
  PLUMB="$OUT/plumb"
elif [ -x "$ROOT/plumb" ]; then
  PLUMB="$ROOT/plumb"
else
  echo "找不到 plumb 二进制，也没有 go。请设置 PLUMB_BIN=..." >&2; exit 1
fi
echo "[plumb] $PLUMB"
"$PLUMB" -version 2>/dev/null | sed 's/^/[version] /'

HOST_CORES=$(nproc 2>/dev/null || echo 1)
KERNEL=$(uname -r)
WHO=$(id -u)
echo "[env] kernel=$KERNEL cores=$HOST_CORES uid=$WHO cgroup_v2=$( [ -f /sys/fs/cgroup/cgroup.controllers ] && echo yes || echo no )"

# ---- 工具函数 ----------------------------------------------------------
REPORT="$OUT/report.json"
SUMMARY="$OUT/summary.md"
printf '[' > "$REPORT"
FIRST=1
N=0

record() {
  # record <name> <verdict> <detail> <evidence_file>
  local name="$1" verdict="$2" detail="$3" ev="$4"
  N=$((N+1))
  local snippet=""
  [ -n "$ev" ] && [ -f "$ev" ] && snippet="$(head -c 2000 "$ev" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n' ' ' | tr -d '\000-\010\013\014\016-\037')"
  [ $FIRST -eq 1 ] || printf ',' >> "$REPORT"; FIRST=0
  printf '{"n":%d,"name":"%s","verdict":"%s","detail":"%s","evidence":"%s"}' \
    "$N" "$name" "$verdict" "$detail" "$snippet" >> "$REPORT"
  printf -- "- [%s] **%s** — %s\n" "$verdict" "$name" "$detail" >> "$SUMMARY"
  printf '[%s] %s: %s\n' "$verdict" "$name" "$detail"
}

have_python3() { command -v python3 >/dev/null 2>&1; }
json_get() {
  # json_get <file> <python-expr-on-d>
  have_python3 || return 1
  python3 -c "import json,sys; d=json.load(open('$1')); print($2)" 2>/dev/null
}

# =======================================================================
# 1. 冒烟：默认报告能跑出来，无 panic，退出码 0
# =======================================================================
EV="$OUT/01_smoke.txt"
"$PLUMB" -no-color > "$EV" 2>&1; rc=$?
if [ $rc -eq 0 ] && [ -s "$EV" ]; then
  record "smoke 默认报告" "ok" "退出码 0，输出 $(wc -l < "$EV") 行" "$EV"
else
  record "smoke 默认报告" "fail" "退出码 $rc" "$EV"
fi

# =======================================================================
# 2. -json 合法 + -d 0 是单次采样（P0-3）
# =======================================================================
EV="$OUT/02_json.txt"
"$PLUMB" -json -no-color > "$EV" 2>&1
if have_python3 && python3 -c "import json; json.load(open('$EV'))" 2>/dev/null; then
  ss=$(json_get "$EV" "d.get('single_sample')")
  record "默认 -json 合法" "ok" "single_sample=$ss" "$EV"
else
  record "默认 -json 合法" "fail" "输出不是合法 JSON" "$EV"
fi

EV="$OUT/03_d0.txt"
"$PLUMB" -d 0 -json -no-color > "$EV" 2>&1
if have_python3; then
  ss=$(json_get "$EV" "d.get('single_sample')")
  iv=$(json_get "$EV" "d.get('interval_ns')")
  if [ "$ss" = "True" ] && [ "$iv" = "0" ]; then
    record "-d 0 单次采样" "ok" "single_sample=$ss interval_ns=$iv" "$EV"
  else
    record "-d 0 单次采样" "fail" "single_sample=$ss interval_ns=$iv" "$EV"
  fi
fi

# =======================================================================
# 3. 版本号
# =======================================================================
EV="$OUT/04_version.txt"
"$PLUMB" -version > "$EV" 2>&1
ver=$(tr -d '[:space:]' < "$EV")
record "版本号" "observed" "输出版本串：$ver" "$EV"

# =======================================================================
# 4. CPU 归因：起受控 burner，看 plumb 是否把它列为 CPU 消耗者
#    （真机关键断言：PID 复用修复后不应出现 > 核数 的 cores）
# =======================================================================
BURNER_COUNT=2
BURNER_PIDS=()
cleanup_burners() { for p in "${BURNER_PIDS[@]:-}"; do kill "$p" 2>/dev/null; done; }
trap 'cleanup_burners' EXIT

for i in $(seq 1 "$BURNER_COUNT"); do
  ( while :; do :; done ) &
  BURNER_PIDS+=("$!")
done
sleep 2   # 让 burner 稳定占用

EV="$OUT/05_cpu_json.txt"
"$PLUMB" -json -no-color > "$EV" 2>&1
EVTXT="$OUT/05_cpu_text.txt"
"$PLUMB" -no-color > "$EVTXT" 2>&1

cleanup_burners

# 检查 burner PID 是否出现在 findings 的 culprits 里（任何区域）
BPIDS_CSV=$(IFS=,; echo "${BURNER_PIDS[*]}")
found_pid=""
if have_python3; then
  found_pid=$(python3 -c "
import json
d=json.load(open('$EV'))
pids=set('''$BPIDS_CSV'''.split(','))
hits=[]
for f in d.get('findings',[]):
    for c in f.get('culprits',[]) or []:
        if str(c.get('pid')) in pids:
            hits.append((f.get('area'), c.get('pid'), c.get('name'), c.get('note')))
print(' | '.join(f'{a}:pid={p}({n}) {t}' for a,p,n,t in hits) if hits else 'NO_HIT')
" 2>/dev/null)
fi
# 文本里是否提到任一 burner PID
txt_hit=""
for p in "${BURNER_PIDS[@]}"; do
  if grep -q "$p" "$EVTXT"; then txt_hit="yes"; break; fi
done
# cores sanity：没有任何 culprit 声称 > HOST_CORES
core_ok=$(python3 -c "
import json,sys
d=json.load(open('$EV'))
bad=[]
for f in d.get('findings',[]):
    for c in f.get('culprits',[]) or []:
        # 从 note 里抓 'X 核' / 'X cores' / last_cpu
        note=str(c.get('note',''))+str(c.get('last_cpu',''))
        import re
        for m in re.findall(r'([0-9]+(?:\.[0-9]+)?)\s*(?:核|cores?)', note):
            try:
                if float(m) > $HOST_CORES+0.5: bad.append((c.get('pid'),m))
            except: pass
print('BAD:'+str(bad) if bad else 'OK')
" 2>/dev/null || echo "skipped")

detail="burner_pids=${BURNER_PIDS[*]} findings_hit=$found_pid text_hit=$txt_hit cores_sanity=$core_ok"
if [ "$found_pid" != "NO_HIT" ] && [ -n "$found_pid" ]; then
  verdict="ok"
elif [ "$txt_hit" = "yes" ]; then
  verdict="ok"
else
  verdict="observed"
fi
record "CPU 归因（burner PID 被识别）" "$verdict" "$detail" "$EVTXT"

# =======================================================================
# 5. cgroup v2 检测
# =======================================================================
EV="$OUT/06_cgroup.txt"
"$PLUMB" -json -no-color > "$EV" 2>&1
if [ -f /sys/fs/cgroup/cgroup.controllers ]; then
  v2=$(json_get "$EV" "(d.get('cgroup') or {}).get('V2')")
  record "cgroup v2 检测" "observed" "宿主机为 cgroup v2，plumb cgroup.V2=$v2" "$EV"
else
  record "cgroup v2 检测" "skipped" "宿主机不是 cgroup v2（/sys/fs/cgroup/cgroup.controllers 不存在）" "$EV"
fi

# =======================================================================
# 6. 内存归因：起受控占内存进程，看是否被识别
# =======================================================================
EV="$OUT/07_mem_json.txt"
if have_python3; then
  python3 -c 'import time; a=bytearray(400*1024*1024); time.sleep(20)' &
  MEMPID=$!
  sleep 3
  "$PLUMB" -json -no-color > "$EV" 2>&1
  kill "$MEMPID" 2>/dev/null; wait "$MEMPID" 2>/dev/null
  hit=$(python3 -c "
import json
d=json.load(open('$EV'))
hit=[]
for f in d.get('findings',[]):
    for c in f.get('culprits',[]) or []:
        if str(c.get('pid'))=='$MEMPID': hit.append(f.get('area'))
print(','.join(hit) if hit else 'NO_HIT')
" 2>/dev/null)
  record "内存归因（占用进程被识别）" "observed" "mempid=$MEMPID 命中区域=$hit（机器空闲时可能不触发 finding，见原始输出）" "$EV"
else
  record "内存归因" "skipped" "无 python3，跳过受控内存占用" "$EV"
fi

# =======================================================================
# 7. 英文模式：不许出现汉字，不许漏出内部 i18n key（P1-1）
# =======================================================================
EV="$OUT/08_en.txt"
"$PLUMB" -lang en -no-color -d 0 > "$EV" 2>&1
if grep -qP '[\x{4e00}-\x{9fff}]' "$EV" 2>/dev/null; then en_cjk="yes"; else en_cjk="no"; fi
if grep -qE '(threads_total|cpu_busy|memory_usage)' "$EV"; then en_key="yes"; else en_key="no"; fi
record "英文模式无汉字/无 key 泄漏" "observed" "含汉字=$en_cjk 含疑似内部key=$en_key" "$EV"

# =======================================================================
# 8. 只读无副作用：在干净临时目录跑，确认不产生文件
# =======================================================================
TMPD=$(mktemp -d)
( cd "$TMPD" && "$PLUMB" -d 0 >/dev/null 2>&1 )
leftover=$(find "$TMPD" -mindepth 1 | wc -l)
rm -rf "$TMPD"
if [ "$leftover" -eq 0 ]; then
  record "只读无副作用" "ok" "干净目录运行后无新增文件" ""
else
  record "只读无副作用" "fail" "新增了 $leftover 个文件" ""
fi

# ---- 收尾 --------------------------------------------------------------
printf ']' >> "$REPORT"
{
  echo "# plumb 真机验证摘要"
  echo ""
  echo "- 内核：\`$KERNEL\`，核数：$HOST_CORES，uid：$WHO"
  echo "- 二进制：\`$PLUMB\`"
  echo "- 生成时间：$(date -Iseconds)"
  echo ""
  echo "## 结果"
  echo ""
  cat "$SUMMARY"
  echo ""
  echo "## 原始证据"
  echo ""
  ls -1 "$OUT"/*.txt | sed "s|$OUT/||; s|^|- \`validation/|" | sed 's|$|`|'
} > "$OUT/SUMMARY.md"
mv "$OUT/SUMMARY.md" "$SUMMARY"

echo ""
echo "=== 完成：证据在 $OUT ==="
echo "报告：$REPORT"
echo "摘要：$SUMMARY"
