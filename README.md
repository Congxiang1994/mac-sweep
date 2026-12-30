<h1 align="center">🧹 mac-sweep</h1>

<p align="center">
  <strong>macOS 应用残留清理套件 —— 只清缓存与垃圾，不碰你的数据</strong><br>
  纯 Bash · 零依赖 · 只移废纸篓 · 每个目标都有测试兜底
</p>

<p align="center">
  <a href="https://github.com/Congxiang1994/mac-sweep"><img src="https://img.shields.io/badge/platform-macOS-000000?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="platform"></a>
  <a href="https://github.com/Congxiang1994/mac-sweep"><img src="https://img.shields.io/badge/shell-bash%203.2%2B-4EAA25?style=flat-square&amp;logo=gnubash&amp;logoColor=white" alt="shell"></a>
  <a href="https://github.com/Congxiang1994/mac-sweep"><img src="https://img.shields.io/badge/dependencies-0-2EA44F?style=flat-square" alt="dependencies"></a>
  <a href="https://github.com/Congxiang1994/mac-sweep/tree/main/tests"><img src="https://img.shields.io/badge/tests-425%20passed-2EA44F?style=flat-square" alt="tests"></a>
  <a href="https://github.com/Congxiang1994/mac-sweep"><img src="https://img.shields.io/badge/delete-只进废纸篓-1D9E75?style=flat-square" alt="trash only"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-378ADD?style=flat-square" alt="license"></a>
</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.en.md">English</a>
</p>

---

## 这是什么

两支独立的清理脚本，共用同一套交互模型与安全机制：

| 脚本 | 清什么 | 典型收益 |
|---|---|---|
| `cache-sweep.sh` | 各应用与通用低风险缓存 / 日志 / 可重建残留：Chrome、VS Code、Cherry Studio、WPS、WorkBuddy、腾讯会议，以及 DSH 更新缓存、WXWork 容器缓存、语雀安装包残留、微信/华为云会议日志、Homebrew·pnpm·npm·uv 缓存 | 数百 MB ～ 数 GB |
| `orphan-sweep.sh` | 已卸载应用的 `~/Library` 残留、ByHost 孤立偏好、目标缺失的 LaunchAgents（逐条列出） | 视卸载历史而定 |

这些目标之外的数据 —— 配置、账号、文档、记忆、数据库 —— **扫描规则根本不会生成**，不是「生成后再判断」。

## 快速上手

```bash
git clone https://github.com/Congxiang1994/mac-sweep.git
cd mac-sweep

bash cache-sweep.sh              # 扫描 → 列清单 → 你选 → 移入废纸篓
```

不放心？先只看不动：

```bash
bash cache-sweep.sh --scan       # 只出报告，零交互，不改任何文件
```

### 清单怎么选

扫完出现带编号的清单（含每项大小与路径），交互语法全系列一致：

| 输入 | 效果 |
|---|---|
| `yes` / `all` | 全部移入废纸篓 |
| `1 3 5` · `1-4` · `1,3` | 只处理这些编号（每轮重新编号） |
| `pick` | 逐项 y/n 确认 |
| `q` / 回车 | 结束，未处理的项原样不动 |

清完一轮还有剩余会继续问，直到你说结束。

### 筛选与命令行

```bash
bash cache-sweep.sh chrome log              # 只列名字/路径含 chrome 或 log 的项（并集）
bash cache-sweep.sh chrome --and cache      # 交集：同时含两词才算
bash cache-sweep.sh --only chrome,wps       # 逗号连写，等价空格分隔
bash cache-sweep.sh --clean 腾讯会议 --and 日志 --yes  # 只清腾讯会议运行日志，免交互
bash cache-sweep.sh log crash               # 多个关键词 = 并集
bash cache-sweep.sh --clean npx --yes       # 只清 npm npx 缓存，免交互
```

`cache-sweep.sh` 整合了原六支应用专用脚本的标准清理项，不再提供 `--aggressive`：有代价或高风险的项目（PWA 离线数据、VS Code 未保存文件的崩溃恢复备份、孤立工作区状态、腾讯会议未解压资源与 AI 模型、WorkBuddy 插件市场清单等）一律不纳入清理清单。Chrome 临时克隆、DSH 更新缓存、WXWork Cache、语雀 `latest.dmg`、微信/华为云会议日志在对应应用运行时会跳过并提示退出后重跑；Chrome 临时克隆还必须通过 `lsof` 确认无进程占用。

### 孤立文件清理：`orphan-sweep.sh`

`orphan-sweep.sh` 把每条残留路径单独列出，方便逐条挑选，并覆盖两类容易漏掉的孤儿文件：

- `~/Library/Preferences/ByHost/` 下 bundle id 已不属于任何已装 App 的偏好 plist
- `~/Library/LaunchAgents/` 下 `Program` / `ProgramArguments[0]` 指向已不存在路径的失效启动项

已卸载残留沿用同一套已装指纹与白名单（公共库 `residue-common.sh`）。归属不明的目录只计数、不列候选；`Program` 是相对路径、含变量或位于 `/Volumes` 的启动项无法安全判断，直接跳过；`com.apple.*` 永远不碰。

```bash
bash orphan-sweep.sh                     # 扫描 → 清单 → 你选 → 废纸篓
bash orphan-sweep.sh ghost               # 只看名字/路径含 ghost 的项
bash orphan-sweep.sh --min-age 180       # 只看 180 天以上未改动的
bash orphan-sweep.sh --clean ghost --yes # 筛到只剩明确范围才允许免交互
```

## 基本原理

**扫描 → 清单 → 你选 → 废纸篓**。没有守护进程、没有配置文件，每支脚本就是一份写死的「哪里的什么东西可以安全重生成」清单。

三道安全闸，层层独立：

1. **范围闸** —— `--clean` 必须指定范围；`--yes` 必须配合**有判别力**的筛选条件（`/`、`.` 这类会命中一切的平凡词同样被拒），「一句话全清空」被刻意堵死
2. **保护名单硬防线** —— 全系列共用 `sweep-common.sh` 里的 Chromium/Electron 基线名单，各脚本只追加业务项；任何路径 basename 命中（`Cookies`、`Preferences`、`backup`、`OfficeSpace`、`state.vscdb`、`session-store.db`…）直接拒绝入清单。对整目录作为一条清单项加入的场景（如 WPS `cef/cache`）还会**递归检查内部** `Cookies`，扫描规则将来写错也碰不到
3. **废纸篓而非 `rm`** —— 所有删除都是 `mv` 到 `~/.Trash`；同名冲突用递增序号避让，不会被同秒的另一个同名项覆盖，后悔了拖回来即可

其余设计细节：

- **零依赖**：只依赖 macOS 自带 bash 3.2 与 coreutils
- **双 locale 验证**：所有脚本在 `LC_ALL=C` 与 UTF-8 下行为一致（变量引用全部 `${var}`，规避 UTF-8 变量名吞噬坑）
- **运行检测**：应用运行中会提示，清理缓存类通常安全，建议清完重启应用
- **蚊子腿也扫**：`.DS_Store`、`*.wal` journal、`LOG.old` 这类小文件也纳入，但 0 字节文件自动跳过

## 界面：彩色但不影响脚本化

清理脚本共用 `sweep-ui.sh` 一套视觉层，**颜色语义全系列统一**：

| 元素 | 颜色 | 含义 |
|---|---|---|
| 标题 / 分节 | 青 | 结构 |
| 编号 | 绿 | 可以选的项 |
| 大小 | 黄 | 最需要扫一眼的数字 |
| 类别 | 品红 | 分组标题 |
| 成功 | 绿 | 已移入废纸篓 |
| 警告 | 红 | 应用运行中 / 有代价 |
| 旁注 | 蓝 | 补充说明 |

**颜色只在真终端生效**。管道、重定向、`NO_COLOR` 下输出纯文本，`grep`/`diff`/`awk` 照常工作：

```bash
bash cache-sweep.sh --scan                     # 终端里彩色
bash cache-sweep.sh --scan | grep Cache        # 管道里纯文本，无 ANSI 杂音
bash cache-sweep.sh --scan > report.txt        # 重定向到文件也是纯文本
```

控制开关：

```bash
SWEEP_COLOR=always bash cache-sweep.sh    # 强制上色（管道里也上）
SWEEP_COLOR=never  bash cache-sweep.sh    # 强制不上色
NO_COLOR=1          bash cache-sweep.sh    # 业界约定，等价 never
FORCE_COLOR=1       bash cache-sweep.sh    # 强制上色（NO_COLOR 优先于它）
```

版式也统一了：横幅（标题 + 键值表 + 分隔线）、分节标题、编号清单、占用统计、交互提示、结果区，
各脚本长得一样。列对齐按**显示宽度**算（中文占 2 列），所以中英文混排也能对齐。


## 回归测试

```bash
bash tests/test-cache-sweep.sh            # 266 项断言
bash tests/test-orphan-sweep.sh           # 115 项断言
bash tests/test-sweep-ui.sh               # 44 项断言（视觉层）
```

共 **425 项断言，全部通过**。测试全程隔离：在 `/tmp` 构造假 `HOME`、假 Chrome 临时目录与假应用数据，绝不触碰真实数据；对「必须保留」的项（数据库、Cookies、备份、字体、凭据、会议录制、聊天视频）逐一断言存活。

完整用例跑在 `en_US.UTF-8`（真实终端，locale 相关 bug 只在它下面现形），`C` locale 只跑冒烟（变量引用 / 中文路径 / 清理流程）；`orphan-sweep.sh` 的测试用 `SWEEP_APP_DIRS` + `SWEEP_TEST_MODE=1` 把系统 App 指纹换成假目录，避免每次扫上百个系统 App；`cache-sweep.sh` 的测试用 `CACHE_SWEEP_TEST_MODE=1` + `CACHE_SWEEP_RUNNING_APPS=...` 固定应用运行状态，并用 PATH 前置的假 `lsof` 验证占用中的 Chrome 临时克隆不会被清理。测试脚本用绝对路径 `/bin/rm` 真删夹具，删不掉直接 `exit 1`。

## License

MIT
