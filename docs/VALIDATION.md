# plumb 真机验证记录

> 目的：发布前最后一道质量关——证明 plumb 在**真实 Linux `/proc`** 上行为合理，而不只是在 fixture 上对。
> 原则：每条"已验证"都附可追溯的真实命令输出；做不到的明确标 `pending`，不编造。

**当前状态：✅ 已在真实 Linux 上完成 R1–R7（root 与非 root 各跑一遍），结果一致。**
R8（老内核）/ R9（Docker 容器内）仍为 `pending`，见第 4 节。

**真机环境**：本机 VirtualBox 7.2.22 虚拟机 `CHENG`
- 系统：Ubuntu 24.04.5 LTS，内核 `6.8.0-151-generic`，x86_64
- 资源：5 vCPU / 3.3 GiB 内存，cgroup v2（`/sys/fs/cgroup/cgroup.controllers` 存在）
- 验证方式：宿主机 Windows 交叉编译 `plumb` Linux 二进制 → scp 进 VM → 跑 `scripts/validate.sh`
- 执行用户：`vboxuser`（uid 1000，非 root）与 `root`（sudo）各一遍
- 证据留存：`validation/nonroot/` 与 `validation/root/`（原始输出 + `report.json`）

---

## 1. 真机结果矩阵

状态含义：`ok`=硬断言通过 / `observed`=抓到真实行为、该行为本身正确但非硬断言 / `pending`=未跑。

| # | 场景 | 真机结果（非 root / root 一致） | 状态 |
| - | --- | --- | --- |
| R1 | 默认报告冒烟 | 退出码 0，输出 21 行；空闲机器正确显示 `findings (0) no obvious bottleneck`，不误报 | ✅ `ok` |
| R2 | `-json` 合法 + `-d 0` 单次采样 | `-json` 可被 `python3 -c json.load` 解析；`-d 0` → `single_sample=True`、`interval_ns=0`（**P0-3 真机生效**） | ✅ `ok` |
| R3 | **CPU 归因（关键）** | 起 2 个受控 burner，plumb 指认 `PID 1492 bash using 1.01 cores`（root 跑为 `PID 1821 using 0.99 cores`），并用 `/proc/<pid>/stat` field 39 交叉验证该进程就跑在跑满的核上；`cores_sanity=OK`，无任何进程声称 > 5 核（**P0-2 PID 复用修复真机生效**） | ✅ `ok` |
| R4 | cgroup v2 检测 | `cgroup.V2=true`、`HostCores=5`、PSI `supported=true`（cpu/io/mem 均有 some+full）、`throttle.known=true`、`k8s.in_pod=false`；VM 无配额故 `CPUQuotaCores=0`、`memory_max_kb=0` | ✅ `ok` |
| R5 | 内存归因 | 受控进程占 400MB（≈12%），plumb **正确地不触发**内存 finding——机器无内存压力时不误报，这正是期望行为 | ✅ `observed` |
| R6 | 英文模式干净 | `-lang en` 无汉字、无内部 i18n key（`threads_total` 等）泄漏（**P1-1 真机生效**） | ✅ `ok` |
| R7 | 只读无副作用 | 干净临时目录运行后无新增文件 | ✅ `ok` |
| R10 | 非 root vs root 对照 | 两遍结果**完全一致**：非 root 对同用户进程即可正确归因，root 下无异常、无额外报错 | ✅ `ok` |
| R8 | 老内核兼容 | 缺 `MemAvailable` / 无 cgroup v2 / PSI 缺失时的降级——需老内核机器 | ⏳ `pending` |
| R9 | Docker 容器内 | 容器内 `/proc` + cgroup 配额判定——需在容器里跑 | ⏳ `pending` |

> R3 是最关键的真机断言：证明"plumb 指认的元凶就是真元凶"。已在真机通过。

---

## 2. 真实输出节选（真机，非 root，原文）

**空闲机器（R1，不误报）：**
```
plumb │ CHENG │ Linux 6.8.0-151-generic │ 5 cores │ up 11m
load 0.16 0.10 0.06 | 0.03/core
threads 189 total, none blocked
findings (0)
  +  no obvious bottleneck
memory   10.7% used (359.5 MiB / 3.3 GiB)
pressure cpu some 0.00%   io full 0.00%   mem full 0.00% (this cgroup)
```

**受控 CPU burner（R3，正确指认元凶）：**
```
 ·  one core saturated
    CPU3 is saturated (100%) while the machine average is only 41.4%
    culprit processes
      PID 1492    bash               [vboxuser]
                   using 1.01 cores
    evidence
      plumb              1 of 5 cores are held solid by a single thread; the rest are idle
      /proc/stat         machine busy=41.4% user=40.2% system=1.0%
      /proc/stat         cpu3 busy=100.0% iowait=0.0% steal=0.0%
      /proc/<pid>/stat   PID 1492 last ran on CPU3 (field 39, processor) — it
                         matches the saturated core above, which is what licenses naming it
```

**cgroup v2（R4，真实字段）：**
```json
{ "V2": true, "CPUQuotaCores": 0, "HostCores": 5,
  "memory_max_kb": 0, "memory_current_kb": 40976, "oom_kills": 0,
  "pressure": { "supported": true },
  "throttle": { "periods": 0, "throttled": 0, "known": true },
  "events_local": true }
```

---

## 3. 本机（Windows）已确证的逻辑项

| # | 验证项 | 结果 |
| - | --- | --- |
| 1 | 交叉编译 Linux amd64 | ✅ 11.2 MB ELF，magic `7F454C46` |
| 2 | `go test ./...` / `go vet` / `gofmt -l` | ✅ 全绿 |
| 3 | `-d 0` 单次采样（fixture） | ✅ `single_sample=true / interval_ns=0` |
| 4 | 中文数字不颠倒（P0-1，fixture） | ✅「全机 13 个线程中 3 个」「4 核心中 1 个」 |
| 5 | `-why` 计数 | ✅ 51 / 22 / 13 / 16 |
| 6 | 新增回归测试 | ✅ `TestSameProcessPairsByStarttime` / `TestPIDReuseDoesNotAttributeDeadProcessCounters` / `TestSingleSampleKeepsNominalInterval` |

---

## 4. 仍待覆盖（不阻塞首发，但要如实声明）

- **R8 老内核**（无 PSI / 无 cgroup v2 / 缺 `MemAvailable` 的降级路径）：需要一台老内核机器（如 CentOS 7 / Ubuntu 16.04）再跑 `bash scripts/validate.sh`。
- **R9 Docker 容器内**（容器视角的 `/proc` + cgroup 配额）：`docker run --rm -v $PWD:/w -w /w ubuntu:24.04 bash scripts/validate.sh` 或把二进制放进容器跑。

发布时应写"已在 Ubuntu 24.04（内核 6.8，cgroup v2）真机验证，root/非 root 均通过；老内核与容器场景的覆盖仍在扩大"，而**不是**"已全平台验证"。

---

## 5. 复现命令

在任意 Linux 上（无需 Go，用预编译二进制；有 Go 则自动重编）：
```sh
tar xzf plumb-src.tar.gz && cd plumb-validate   # 或 git clone 后进入仓库根
bash scripts/validate.sh                         # 证据写入 ./validation/
# 以 root 对照：
sudo bash scripts/validate.sh
```
