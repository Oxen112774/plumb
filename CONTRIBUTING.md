# 贡献指南

感谢你愿意帮 plumb 变得更准。这个项目最缺的不是代码，是**真实机器上的对错反馈**——所以哪怕你只是贴一份 `plumb` 的输出说「这条指错了」，也是高价值贡献。

## 最快上手的三件事

1. **贴一份真机输出**：在一台真实 Linux 上跑 `plumb`（或 `plumb -json > out.json`），对照你已经知道的原因看它说对了没有。指错了就开 issue 附上输出 + `plumb -version` + `uname -a`。
2. **补一片知识树叶子**：`-why` 里没有的内核等待点、判定项、`/proc` 文件名，都可以补。叶子在 `internal/knowledge/` 里，每片必须带来源（内核源码路径或官方文档），并标清可信度（有依据 / 只说方向 / 只知症状）。
3. **翻译知识树叶子**：报告层已经是中英双语，但 `-why` 的 102 片叶子正文还是中文——这是唯一一个**不会 Go 也能帮上忙**的贡献点。

## 开发

```sh
go test ./...      # 全部测试
go vet ./...
gofmt -l .         # 必须无输出
```

演示数据集在 `testdata/demo/`，是一棵假的 `/proc` 树，所以在 Windows / macOS 上也能复现完整判定：

```sh
go run ./cmd/plumb -root testdata/demo/cur -prev-root testdata/demo/prev -d 1s
```

## 改了 README 示例输出之后

README 里的每一段示例输出都是真实捕获，由 `tools/checkreadme.py` 逐行校验。改了行为之后重新抓：

```sh
go run ./cmd/plumb -root testdata/demo/cur -prev-root testdata/demo/prev -d 1s -no-color > demo.txt
go run ./cmd/plumb -voice -root testdata/demo/cur -prev-root testdata/demo/prev -d 1s -no-color > voice.txt
go run ./cmd/plumb -why -no-color > why.txt
go run ./cmd/plumb -why balance_dirty_pages -no-color > why-leaf.txt
python3 tools/checkreadme.py
```

## 提交判定项的规则

plumb 的每一条判定都必须能说清「为什么是这个数」。新增判定请先在 issue 里写明：

- 读哪个文件、哪个字段；
- 判据（阈值是怎么来的，不是拍脑袋）；
- 什么情况下它会错（边界、局限）。

不接受「看起来合理」的阈值——一个会让人照着去改生产环境的结论，必须可复核。

## 三条不做的边界

任何踩到下面任意一条的 PR 都会被拒（详见 [ROADMAP.md](ROADMAP.md)）：

1. 不做常驻 agent，不在服务端开端口；
2. 不在服务端存状态；
3. 图形界面不进入 core（CLI 是本体，GUI/TUI 只是 `-json` 的消费者）。
