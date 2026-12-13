# 安全说明

plumb 是一个**只读**的诊断工具。这份文件说清楚它碰什么、不碰什么，以及为什么有时需要 root —— 让你在 `sudo` 一个陌生二进制之前，能自己判断。

## 它读什么

只从内核暴露的只读文件取数，不调用任何外部命令（不 `fork`、不 `exec`）：

- `/proc/stat`、`/proc/meminfo`、`/proc/loadavg`、`/proc/uptime`、`/proc/<pid>/stat`
- `/proc/<pid>/status`、`/proc/<pid>/io`、`/proc/<pid>/cmdline`、`/proc/<pid>/fd/*`
- `/proc/<pid>/task/<tid>/stat`、`/proc/<pid>/task/<tid>/wchan`、`/proc/<pid>/task/<tid>/stack`
- `/proc/pressure/{cpu,memory,io}`、`/proc/net/{snmp,netstat}`
- `/sys/fs/cgroup/`（cgroup v2：`cpu.max`、`cpu.stat`、`memory.max`、`memory.current`、`memory.events[.local]`、`*.pressure`）
- `/etc/passwd`（把 UID 解析成用户名；读不到就显示数字，不报错）

具体字段见 `internal/probe/`。任何一个文件读不到，plumb 会把该项列入报告末尾的「未能测到」，**不会拿 0 凑数**。

## 它不做什么

- **不写任何文件。** 不落盘、不写配置（除非你显式运行 `plumb config` 改自己的 `~/.config/plumb/config.toml`）、不注册服务、不留常驻进程。`-watch` 关掉终端就没了。
- **不启动任何外部进程。** 不调用 `top`/`ps`/`df`/`ss`/`iostat`。
- **默认不联网。** 唯一会联网的是 `-ai`，而且它：
  - 默认关闭，没配 `PLUMB_AI_URL` 会明确报错，不会静默忽略；
  - 每次运行都把目标主机打到 stderr，不藏在文档里；
  - 发给模型的材料**不含命令行参数**（argv 里常有密码和连接串）。
- **不重启、不 kill、不改系统配置、不「介入」。** 所以它永远不说「正在为你处理」——事故里的谎话比冷数字更坏。

## 为什么需要 root

读**别人进程**的 `/proc/<pid>/io`、`/proc/<pid>/fd`、`/proc/<pid>/wchan` 需要 `PTRACE_MODE_READ` 权限，非 root 拿不到。缺这层，plumb 仍然能给出整机判定（CPU、内存、PSI、磁盘、网络），但缺「元凶进程」那一层——也就是最值钱的部分。

普通用户运行是安全的：读不到的项会如实标为「未能测到」，不会静默归零。

## 校验二进制

每个 Release 附带 `checksums.txt`（SHA-256）。下载后核对：

```sh
sha256sum -c checksums.txt
```

二进制用 `go build` 从零可复现（零第三方依赖）：

```sh
git clone https://github.com/Oxen112774/plumb && cd plumb
go build -o plumb ./cmd/plumb
```

## 报告安全问题

如果你发现 plumb 会越权读取、会写入、或在不该联网时联网，请直接发邮件到 **3775864508@qq.com**，或在 GitHub 开 issue。误判（指错元凶）和漏报也欢迎报——这类反馈是这个工具最需要的。
